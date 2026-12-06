import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_event.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/splited_view/splited_view_screen.dart';
import 'package:otzaria/text_book/view/tabbed_commentary_panel.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/tour/bloc/tour_state.dart';
import 'package:otzaria/tour/models/live_tip.dart';
import 'package:otzaria/widgets/navigation/panel_tab_header.dart';

import '../../goldens/golden_harness.dart';
import '../../support/golden_fonts.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_tabs_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(loadGoldenFonts);

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  Future<_ReaderHarness> createHarness(
    WidgetTester tester, {
    bool? savedPaneOpen,
    bool defaultOpen = false,
    List<String> commentators = const ['ראשונים'],
    List<String>? activeCommentators,
    TextBookTab? restoredTab,
  }) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final harness = _ReaderHarness(
      restoredTab ??
          _savedTab(
            paneOpen: savedPaneOpen,
            commentators: commentators,
          ),
      defaultOpen: defaultOpen,
      activeCommentators: activeCommentators,
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await harness.dispose();
    });
    return harness;
  }

  for (final open in [false, true]) {
    testWidgets('שחזור מצב פאנל $open גובר על ברירת המחדל ההפוכה', (
      tester,
    ) async {
      final harness = await createHarness(
        tester,
        savedPaneOpen: open,
        defaultOpen: !open,
      );
      await harness.pump(tester);

      if (open) await _captureRestoredPane(tester);

      expect(
        find.byType(PanelOpenHandle),
        open ? findsNothing : findsOneWidget,
      );
      if (open) {
        expect(
          tester
              .widget<TabbedCommentaryPanel>(find.byType(TabbedCommentaryPanel))
              .initialTabIndex,
          kCommentaryTabIndex,
        );
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('טעינת מפרשים מאוחרת מכבדת מצב שמור $open', (tester) async {
      final harness = await createHarness(
        tester,
        savedPaneOpen: open,
        defaultOpen: !open,
        activeCommentators: const [],
      );
      await harness.pump(tester);
      expect(
        find.byType(PanelOpenHandle),
        open ? findsNothing : findsOneWidget,
      );

      harness.bloc.emitState(
        (harness.bloc.state as TextBookLoaded).copyWith(
          activeCommentators: const ['ראשונים'],
          commentatorsLoaded: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byType(PanelOpenHandle),
        open ? findsNothing : findsOneWidget,
      );
      expect(harness.tab.toJson()['commentaryPaneOpen'], open);
    });

    testWidgets('מעבר למפרשים מתחת ובחזרה משמר מצב פאנל $open', (
      tester,
    ) async {
      final harness = await createHarness(
        tester,
        savedPaneOpen: open,
      );
      await harness.pump(tester);
      await harness.pump(tester, showSplitView: false);

      expect(find.byType(PanelOpenHandle), findsOneWidget);
      expect(harness.tab.toJson()['commentaryPaneOpen'], open);

      await harness.pump(tester);
      expect(
        find.byType(PanelOpenHandle),
        open ? findsNothing : findsOneWidget,
      );
      expect(harness.tab.toJson()['commentaryPaneOpen'], open);
    });
  }

  for (final defaultOpen in [false, true]) {
    testWidgets('שמירה ישנה ללא השדה משתמשת בהגדרה $defaultOpen', (
      tester,
    ) async {
      final harness = await createHarness(
        tester,
        defaultOpen: defaultOpen,
      );
      await harness.pump(tester);

      expect(
        find.byType(PanelOpenHandle),
        defaultOpen ? findsNothing : findsOneWidget,
      );
    });
  }

  testWidgets('פאנל שנשמר פתוח משוחזר גם עם בחירת מפרשים ריקה', (tester) async {
    final harness = await createHarness(
      tester,
      savedPaneOpen: true,
      commentators: const [],
    );
    await harness.pump(tester);

    expect(find.byType(PanelOpenHandle), findsNothing);
    expect(find.byType(TabbedCommentaryPanel), findsOneWidget);
  });

  testWidgets('פתיחה וסגירה ידניות נשמרות בשחזור הבא של הכרטיסייה', (
    tester,
  ) async {
    final first = await createHarness(tester);
    await first.pump(tester);
    first.tab.toggleCommentatorsPaneNotifier.value++;
    await tester.pumpAndSettle();
    expect(first.tab.toJson()['commentaryPaneOpen'], isTrue);

    final second = await createHarness(
      tester,
      restoredTab: TextBookTab.fromJson(first.tab.toJson()),
    );
    await second.pump(tester);
    expect(find.byType(PanelOpenHandle), findsNothing);
    second.tab.toggleCommentatorsPaneNotifier.value++;
    await tester.pumpAndSettle();
    expect(second.tab.toJson()['commentaryPaneOpen'], isFalse);

    final third = await createHarness(
      tester,
      restoredTab: TextBookTab.fromJson(second.tab.toJson()),
      defaultOpen: true,
    );
    await third.pump(tester);
    expect(find.byType(PanelOpenHandle), findsOneWidget);
  });

  testWidgets('סגירה ידנית לפני הגעת המפרשים אינה נדרסת בפתיחה אוטומטית', (
    tester,
  ) async {
    final harness = await createHarness(
      tester,
      defaultOpen: true,
      activeCommentators: const [],
    );
    await harness.pump(tester);
    harness.tab.toggleCommentatorsPaneNotifier.value++;
    await tester.pumpAndSettle();
    harness.tab.toggleCommentatorsPaneNotifier.value++;
    await tester.pumpAndSettle();

    harness.bloc.emitState(
      (harness.bloc.state as TextBookLoaded).copyWith(
        activeCommentators: const ['ראשונים'],
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PanelOpenHandle), findsOneWidget);
    expect(harness.tab.toJson()['commentaryPaneOpen'], isFalse);
  });

  testWidgets('פתיחת חלונית במצב מפרשים מתחת אינה משנה את זיכרון מצב הצד', (
    tester,
  ) async {
    final harness = await createHarness(tester, savedPaneOpen: true);
    await harness.pump(tester, showSplitView: false);
    expect(find.byType(PanelOpenHandle), findsOneWidget);

    harness.tab.toggleCommentatorsPaneNotifier.value++;
    await tester.pumpAndSettle();
    harness.tab.toggleCommentatorsPaneNotifier.value++;
    await tester.pumpAndSettle();

    expect(harness.tab.toJson()['commentaryPaneOpen'], isTrue);
    await harness.pump(tester);
    expect(find.byType(PanelOpenHandle), findsNothing);
  });

  testWidgets('בקשת פתיחה מפורשת גוברת על מצב סגור שנשמר', (tester) async {
    final harness = await createHarness(tester, savedPaneOpen: false);
    await harness.pump(tester, initialTabIndex: kNotesTabIndex);

    expect(find.byType(PanelOpenHandle), findsNothing);
    expect(
      tester
          .widget<TabbedCommentaryPanel>(find.byType(TabbedCommentaryPanel))
          .initialTabIndex,
      kNotesTabIndex,
    );
    expect(harness.tab.toJson()['commentaryPaneOpen'], isTrue);
  });

  testWidgets('הצג את כל המפרשים פותח חלונית שנשמרה סגורה (#4993)', (
    tester,
  ) async {
    final harness = await createHarness(
      tester,
      savedPaneOpen: false,
      activeCommentators: const [],
    );
    await harness.pump(tester);
    final handle = find.byType(PanelOpenHandle);
    expect(handle, findsOneWidget);

    for (var request = 0; request < 2; request++) {
      harness.tab.commentaryPaneRequest.value = true;
      await tester.pumpAndSettle();
      expect(handle, findsNothing);
      expect(harness.tab.commentaryPaneRequest.value, isFalse);
      expect(harness.tab.commentaryPaneOpen, isTrue);

      harness.tab.toggleCommentatorsPaneNotifier.value++;
      await tester.pumpAndSettle();
      expect(handle, findsOneWidget);
      expect(harness.tab.commentaryPaneOpen, isFalse);
    }
  });

  testWidgets('בקשת הערות ממצב מפרשים מתחת נשארת פתוחה במעבר לצד (#4560)', (
    tester,
  ) async {
    final harness = await createHarness(tester, savedPaneOpen: false);
    await harness.pump(tester, showSplitView: false);
    await harness.pump(
      tester,
      showSplitView: false,
      initialTabIndex: kNotesTabIndex,
    );
    expect(find.byType(PanelOpenHandle), findsNothing);

    await harness.pump(tester, initialTabIndex: kNotesTabIndex);
    expect(find.byType(PanelOpenHandle), findsNothing);
    expect(
      tester
          .widget<TabbedCommentaryPanel>(find.byType(TabbedCommentaryPanel))
          .initialTabIndex,
      kNotesTabIndex,
    );
    expect(harness.tab.toJson()['commentaryPaneOpen'], isTrue);
  });

  testWidgets('סגירה ידנית נשמרת עד בקשת פתיחה מפורשת חדשה', (tester) async {
    final harness = await createHarness(tester, savedPaneOpen: false);
    await harness.pump(tester);
    await harness.pump(tester, initialTabIndex: kNotesTabIndex);
    expect(find.byType(PanelOpenHandle), findsNothing);

    harness.tab.toggleCommentatorsPaneNotifier.value++;
    await tester.pumpAndSettle();
    await harness.pump(tester, initialTabIndex: kNotesTabIndex);
    await harness.pump(tester);
    expect(find.byType(PanelOpenHandle), findsOneWidget);
    expect(harness.tab.toJson()['commentaryPaneOpen'], isFalse);

    await harness.pump(tester, initialTabIndex: kCommentaryTabIndex);
    expect(find.byType(PanelOpenHandle), findsNothing);
    expect(harness.tab.toJson()['commentaryPaneOpen'], isTrue);
  });

  testWidgets('החלפת כרטיסייה באותו מסך משחזרת את הפאנל ומחליפה מאזינים', (
    tester,
  ) async {
    final open = await createHarness(tester, savedPaneOpen: true);
    final closed = await createHarness(
      tester,
      savedPaneOpen: false,
      defaultOpen: true,
    );
    await open.pump(tester);
    expect(find.byType(PanelOpenHandle), findsNothing);

    await closed.pump(tester);
    expect(find.byType(PanelOpenHandle), findsOneWidget);
    open.tab.toggleCommentatorsPaneNotifier.value++;
    await tester.pumpAndSettle();
    expect(find.byType(PanelOpenHandle), findsOneWidget);

    closed.tab.toggleCommentatorsPaneNotifier.value++;
    await tester.pumpAndSettle();
    expect(find.byType(PanelOpenHandle), findsNothing);
    expect(closed.tab.toJson()['commentaryPaneOpen'], isTrue);
  });
}

TextBookTab _savedTab({
  required bool? paneOpen,
  required List<String> commentators,
}) {
  final original = TextBookTab(
    book: TextBook(title: 'ספר בדיקה'),
    index: 0,
    commentators: commentators,
    splitedView: true,
  );
  final json = original.toJson();
  original.dispose();
  if (paneOpen != null) json['commentaryPaneOpen'] = paneOpen;
  return TextBookTab.fromJson(json);
}

Future<void> _captureRestoredPane(WidgetTester tester) async {
  final phase = Platform.environment['ISSUE4560_CAPTURE'];
  if (phase == null) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('commentary-restore-capture')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('docs/screenshots/issue-4560/$phase.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

class _ReaderHarness {
  _ReaderHarness(
    this.tab, {
    required bool defaultOpen,
    List<String>? activeCommentators,
  }) : bloc = EmittingStubTextBookBloc(
         _loadedState(tab, activeCommentators ?? tab.commentators ?? []),
       ),
       settings = StubSettingsBloc(
         SettingsState.initial().copyWith(defaultCommentaryOpen: defaultOpen),
       ),
       tabs = StubTabsBloc(TabsState(tabs: [tab], currentTabIndex: 0));

  final TextBookTab tab;
  final EmittingStubTextBookBloc bloc;
  final StubSettingsBloc settings;
  final StubTabsBloc tabs;
  final notes = _TestPersonalNotesBloc();
  final tour = _TestTourCubit();

  Future<void> pump(
    WidgetTester tester, {
    bool showSplitView = true,
    int? initialTabIndex,
  }) async {
    final state = bloc.state as TextBookLoaded;
    if (state.showSplitView != showSplitView) {
      bloc.emitState(state.copyWith(showSplitView: showSplitView));
    }
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: bloc),
          BlocProvider<PersonalNotesBloc>.value(value: notes),
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<TabsBloc>.value(value: tabs),
          BlocProvider<TourCubit>.value(value: tour),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: goldenTheme(Brightness.light),
          builder: (context, child) => RepaintBoundary(
            key: const ValueKey('commentary-restore-capture'),
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.3),
              ),
              child: Directionality(
                textDirection: TextDirection.rtl,
                child: child!,
              ),
            ),
          ),
          home: Scaffold(
            body: SplitedViewScreen(
              content: const ['פסקה א', 'פסקה ב'],
              openBookCallback: (_) {},
              searchTextController: TextEditingValue.empty,
              openLeftPaneTab: (_, {searchText}) {},
              tab: tab,
              showSplitView: showSplitView,
              initialTabIndex: initialTabIndex,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> dispose() async {
    await bloc.close();
    await notes.close();
    await settings.close();
    await tabs.close();
    await tour.close();
    tab.dispose();
  }
}

TextBookLoaded _loadedState(TextBookTab tab, List<String> commentators) =>
    TextBookLoaded(
      book: tab.book,
      showLeftPane: false,
      content: const ['פסקה א', 'פסקה ב'],
      fontSize: 18,
      showSplitView: true,
      activeCommentators: commentators,
      commentatorGroups: const [],
      availableCommentators: const ['חז"ל', 'ראשונים', 'אחרונים'],
      commentatorsLoaded: true,
      links: const <Link>[],
      visibleLinks: const <Link>[],
      linksByLine: const {},
      tableOfContents: const [],
      removeNikud: false,
      removePunctuation: false,
      visibleIndices: const [0],
      selectedIndex: 0,
      searchText: '',
      currentTitle: 'פרק א',
      searchMode: SearchMode.exact,
    );

class _TestPersonalNotesBloc
    extends Bloc<PersonalNotesEvent, PersonalNotesState>
    implements PersonalNotesBloc {
  _TestPersonalNotesBloc() : super(const PersonalNotesState.initial()) {
    on<PersonalNotesEvent>((event, emit) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestTourCubit extends Cubit<TourState> implements TourCubit {
  _TestTourCubit() : super(const TourState.inactive());

  @override
  Future<void> recordInteraction(TourInteraction interaction) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
