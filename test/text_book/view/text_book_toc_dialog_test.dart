import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/text_book/view/toc_expansion_settings.dart';
import 'package:otzaria/text_book/view/widgets/text_book_toc_dialog.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria/widgets/misc/expanding_chevron.dart';

import '../../support/search_engine_test_init.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

class _RecordingBloc extends StubTextBookBloc {
  _RecordingBloc(super.initialState);

  final events = <TextBookEvent>[];

  @override
  void add(TextBookEvent event) {
    events.add(event);
    super.add(event);
  }
}

List<TocEntry> _toc() {
  final root = TocEntry(text: 'ספר בדיקה', index: 0, level: 1);
  final first = TocEntry(text: 'חלק א', index: 10, level: 2, parent: root);
  final second = TocEntry(text: 'חלק ב', index: 100, level: 2, parent: root);
  first.children.add(
    TocEntry(text: 'פרק א', index: 20, level: 3, parent: first),
  );
  second.children.add(
    TocEntry(text: 'פרק א', index: 110, level: 3, parent: second),
  );
  root.children.addAll([first, second]);
  return [root];
}

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final engineReady = await tryInitSearchEngine();
  late _RecordingBloc bloc;
  late LineScrollController lines;
  late BuildContext sourceContext;
  late FocusNode sourceFocus;
  late List<int> destinations;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    FocusRepository().resetForTesting();
  });

  tearDown(() {
    FocusRepository().resetForTesting();
  });

  void testPicker(
    String description,
    WidgetTesterCallback callback, {
    bool skip = false,
    TargetPlatform platform = TargetPlatform.windows,
  }) => testWidgets(
    description,
    callback,
    skip: skip,
    variant: TargetPlatformVariant({platform}),
  );

  Future<void> pumpPicker(
    WidgetTester tester, {
    bool showLeftPane = false,
    bool expandSecondBranch = true,
    List<TocEntry>? tableOfContents,
    int activeIndex = 20,
    Future<void> Function(int)? onNavigate,
    Size size = const Size(900, 900),
    ThemeData? theme,
    TextScaler textScaler = TextScaler.noScaling,
  }) async {
    destinations = [];
    bloc = _RecordingBloc(
      TextBookLoaded(
        book: TextBook(title: 'ספר בדיקה'),
        showLeftPane: showLeftPane,
        content: List.filled(150, 'שורה'),
        fontSize: 18,
        showSplitView: false,
        activeCommentators: const [],
        commentatorGroups: const [],
        availableCommentators: const [],
        links: const [],
        visibleLinks: const [],
        linksByLine: const {},
        tableOfContents: tableOfContents ?? _toc(),
        removeNikud: false,
        visibleIndices: [activeIndex],
        selectedIndex: activeIndex,
        searchText: '',
        currentTitle: 'חלק א, פרק א',
      ),
    );
    lines = LineScrollController()
      ..externalNavigator = (line) {
        destinations.add(line);
        return onNavigate?.call(line) ?? Future.value();
      };
    sourceFocus = FocusNode();
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      sourceFocus.dispose();
      lines.dispose();
      await bloc.close();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        locale: const Locale('he', 'IL'),
        supportedLocales: const [Locale('he', 'IL')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: textScaler),
          child: child!,
        ),
        // במכוון מתחת ל-Navigator: הבורר חייב לקבל את bloc ספר המקור במפורש.
        home: BlocProvider<TextBookBloc>.value(
          value: bloc,
          child: Builder(
            builder: (context) {
              sourceContext = context;
              return Scaffold(
                body: TextButton(
                  focusNode: sourceFocus,
                  onPressed: () => showTextBookTocDialog(
                    context: context,
                    lines: lines,
                  ),
                  child: const Text('מיקום הספר'),
                ),
              );
            },
          ),
        ),
      ),
    );
    sourceFocus.requestFocus();
    await tester.pump();
    await tester.tap(find.text('מיקום הספר'));
    await tester.pumpAndSettle();
    final secondBranch = find.ancestor(
      of: find.text('חלק ב'),
      matching: find.byType(NavTreeTile),
    );
    if (expandSecondBranch &&
        !tester.widget<NavTreeTile>(secondBranch).isExpanded) {
      await tester.tap(
        find.descendant(
          of: secondBranch,
          matching: find.byType(ExpandingChevron),
        ),
      );
      await tester.pumpAndSettle();
    }
    expect(destinations, isEmpty);
  }

  void expectSourcePaneUnchanged(bool shown) {
    expect((bloc.state as TextBookLoaded).showLeftPane, shown);
    expect(bloc.events.whereType<ToggleLeftPane>(), isEmpty);
  }

  testPicker('פתיחת הבורר כשהחלונית סגורה גוללת לכותרת רחוקה', (tester) async {
    await pumpPicker(
      tester,
      expandSecondBranch: false,
      activeIndex: 45,
      tableOfContents: List.generate(
        50,
        (index) => TocEntry(text: 'פרק $index', index: index),
      ),
    );
    final active = find.text('פרק 45').hitTestable();
    expect(active, findsOneWidget);
    expect(
      tester
          .widget<NavTreeTile>(
            find.ancestor(of: active, matching: find.byType(NavTreeTile)),
          )
          .isSelected,
      isTrue,
    );
    expect(destinations, isEmpty);
    expectSourcePaneUnchanged(false);
  });

  testPicker('פתיחת הבורר כשהחלונית סגורה חושפת ילד בענף מכווץ ורחוק', (
    tester,
  ) async {
    await TocExpansionSettings.saveLevel(1);
    final root = TocEntry(text: 'ספר בדיקה', index: 0);
    for (var index = 0; index < 50; index++) {
      final branch = TocEntry(
        text: 'ענף $index',
        index: index * 3 + 1,
        level: 2,
        parent: root,
      );
      branch.children.add(
        TocEntry(
          text: 'ילד $index',
          index: index * 3 + 2,
          level: 3,
          parent: branch,
        ),
      );
      root.children.add(branch);
    }
    await pumpPicker(
      tester,
      expandSecondBranch: false,
      tableOfContents: [root],
      activeIndex: 137,
    );
    final active = find.text('ילד 45').hitTestable();
    expect(active, findsOneWidget);
    expect(
      tester
          .widget<NavTreeTile>(
            find.ancestor(of: active, matching: find.byType(NavTreeTile)),
          )
          .isSelected,
      isTrue,
    );
    expect(find.text('ילד 44'), findsNothing);
    expect(destinations, isEmpty);
    expectSourcePaneUnchanged(false);
  });

  for (final platform in [
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.android,
  ]) {
    for (final paneShown in [false, true]) {
      testPicker(
        '${platform.name}: בחירה בענף הנכון ממתינה לניווט ושומרת חלונית=$paneShown',
        (tester) async {
          final navigation = Completer<void>();
          await pumpPicker(
            tester,
            showLeftPane: paneShown,
            onNavigate: (_) => navigation.future,
          );
          final rows = tester.widgetList<NavTreeTile>(find.byType(NavTreeTile));
          expect(
            rows.where((row) => row.isSelected).map((row) => row.title),
            ['פרק א'],
          );
          expect(find.text('פרק א'), findsNWidgets(2));
          await tester.tap(find.text('פרק א').last);
          await tester.pump(const Duration(seconds: 1));
          expect(destinations, [110]);
          expect(find.byType(AppDialogFrame), findsOneWidget);
          expectSourcePaneUnchanged(paneShown);

          navigation.complete();
          await tester.pumpAndSettle();
          expect(find.byType(AppDialogFrame), findsNothing);
          expectSourcePaneUnchanged(paneShown);
          expect(tester.takeException(), isNull);
        },
        platform: platform,
      );
    }
  }

  testPicker(
    'תוצאות חיפוש מזהות את הענף המלא ומנווטות לאינדקס המקור',
    (tester) async {
      await pumpPicker(tester, expandSecondBranch: false);
      final field = tester.widget<EditableText>(find.byType(EditableText));
      expect(field.focusNode.hasFocus, isTrue);
      await tester.enterText(find.byType(TextField), 'פרק א');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      final secondBranch = find.byWidgetPredicate(
        (widget) =>
            widget is NavTreeTile &&
            widget.title.contains('חלק ב') &&
            widget.title.endsWith('פרק א'),
      );
      expect(secondBranch, findsOneWidget);
      await tester.tap(secondBranch);
      await tester.pumpAndSettle();
      expect(destinations, [110]);
      expect(find.byType(AppDialogFrame), findsNothing);
    },
    skip: !engineReady,
  );

  for (final cancel in ['button', 'escape', 'barrier']) {
    testPicker('ביטול דרך $cancel אינו מנווט ומשחזר פוקוס', (tester) async {
      await pumpPicker(tester);
      if (cancel == 'button') {
        // Enter על ביטול נשאר פעולת ביטול, ולא פתיחת תוצאת החיפוש.
        Focus.of(tester.element(find.text('ביטול'))).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      } else if (cancel == 'escape') {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      } else {
        await tester.tapAt(const Offset(5, 5));
      }
      await tester.pumpAndSettle();
      expect(find.byType(AppDialogFrame), findsNothing);
      expect(destinations, isEmpty);
      expect(sourceFocus.hasFocus, isTrue);
      expectSourcePaneUnchanged(false);
    });
  }

  testPicker('השלמת ניווט קודם אינה סוגרת בזמן שהבחירה האחרונה ממתינה', (
    tester,
  ) async {
    final first = Completer<void>();
    final last = Completer<void>();
    await pumpPicker(
      tester,
      onNavigate: (line) => line == 20 ? first.future : last.future,
    );
    await tester.tap(find.text('פרק א').first);
    await tester.pump();
    await tester.tap(find.text('פרק א').last);
    await tester.pump();
    expect(destinations, [20, 110]);

    first.complete();
    await tester.pumpAndSettle();
    expect(find.byType(AppDialogFrame), findsOneWidget);
    last.complete();
    await tester.pumpAndSettle();
    expect(find.byType(AppDialogFrame), findsNothing);
  });

  testPicker('תוצאה מאוחרת לאחר ביטול אינה סוגרת בורר חדש', (tester) async {
    final navigation = Completer<void>();
    await pumpPicker(tester, onNavigate: (_) => navigation.future);
    await tester.tap(find.text('פרק א').last);
    await tester.pump();
    await tester.tap(find.text('ביטול'));
    await tester.pump();
    // הבורר הישן עדיין ב-animation היציאה כשנפתח בורר חדש.
    unawaited(showTextBookTocDialog(context: sourceContext, lines: lines));
    await tester.pump();
    navigation.complete();
    await tester.pumpAndSettle();
    expect(find.byType(AppDialogFrame), findsOneWidget);
    await tester.tap(find.text('ביטול'));
    await tester.pumpAndSettle();
    expect(find.text('מיקום הספר'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testPicker('סיום ניווט סוגר רק את הבורר גם כשנתיב אחר נמצא מעליו', (
    tester,
  ) async {
    final navigation = Completer<void>();
    await pumpPicker(tester, onNavigate: (_) => navigation.future);
    await tester.tap(find.text('פרק א').last);
    await tester.pump();
    final navigator = Navigator.of(sourceContext);
    unawaited(
      navigator.push<void>(
        MaterialPageRoute(
          builder: (_) => const Scaffold(body: Text('נתיב אחר')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    navigation.complete();
    await tester.pumpAndSettle();
    expect(find.text('נתיב אחר'), findsOneWidget);
    expect(find.byType(AppDialogFrame, skipOffstage: false), findsNothing);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.text('מיקום הספר'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
