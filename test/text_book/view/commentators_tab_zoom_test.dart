import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/tabs/models/commentators_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/commentary_list_base.dart';
import 'package:otzaria/text_book/view/commentators_tab_screen.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';
import '../../unit/mocks/mock_settings_repository.mocks.dart';

TextBookLoaded _loaded(TextBook book) => TextBookLoaded(
  book: book,
  showLeftPane: false,
  content: const ['שורה א', 'שורה ב'],
  fontSize: 25,
  showSplitView: false,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const [],
  visibleLinks: const [],
  linksByLine: const {},
  tableOfContents: const [],
  removeNikud: false,
  visibleIndices: const [0],
  selectedIndex: 0,
  searchText: '',
);

void main() {
  late Directory root;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    root = await Directory.systemTemp.createTemp('commentary_zoom_');
    AppPaths.debugOverrideDataRootPath(root.path);
  });

  tearDown(() async {
    await PerBookSettings.settle();
    AppPaths.debugOverrideDataRootPath(null);
    await root.delete(recursive: true);
  });

  for (final perBook in [false, true]) {
    testWidgets('הזום מקומי ונשמר לספר רק כשהשמירה מופעלת: $perBook', (
      tester,
    ) async {
      final fixture = _FontFixture(tester, perBook: perBook);
      addTearDown(fixture.close);
      await tester.runAsync(
        () => TextBookPerBookSettings.mutate(
          fixture.book,
          (_) => TextBookPerBookSettings(
            fontSize: 35,
            commentatorsFontSize: 30,
            lineHeight: 2,
          ),
        ),
      );
      await fixture.show(0);
      expect(fixture.shownSize, 22);

      await fixture.zoom(larger: true);
      await fixture.zoom(larger: true);
      expect(fixture.shownSize, 28);
      expect(fixture.state(0).commentatorsFontSize, 28);
      expect(fixture.state(1).commentatorsFontSize, isNull);
      expect(fixture.sourceState(0).commentatorsFontSize, isNull);
      expect(fixture.sourceState(0).fontSize, 25);
      expect(fixture.settings.state.commentatorsFontSize, 22);
      expect(fixture.globalWrites, isEmpty);
      await _finishCleanup(tester, PerBookSettings.settle());
      final saved = (await tester.runAsync(
        () => TextBookPerBookSettings.load(fixture.book),
      ))!;
      expect(saved.commentatorsFontSize, perBook ? 28 : 30);
      expect(saved.fontSize, 35);
      expect(saved.lineHeight, 2);

      await fixture.show(1);
      expect(fixture.shownSize, 22);
      await fixture.zoom(larger: false);
      expect(fixture.shownSize, 19);
      expect(fixture.state(0).commentatorsFontSize, 28);
      await fixture.show(0);
      expect(fixture.shownSize, 28);
      expect(fixture.globalWrites, isEmpty);
    });
  }

  testWidgets('שינוי ברירת המחדל מחליף זום מקומי בכל כרטיסייה פתוחה', (
    tester,
  ) async {
    final fixture = _FontFixture(tester);
    addTearDown(fixture.close);
    await fixture.show(0);
    await fixture.zoom(larger: true);
    await fixture.show(1);
    await fixture.zoom(larger: false);
    expect(fixture.state(0).commentatorsFontSize, 25);
    expect(fixture.state(1).commentatorsFontSize, 19);

    fixture.settings.emit(fixture.settings.state.copyWith(lineHeight: 2));
    await tester.pump();
    expect(fixture.state(0).commentatorsFontSize, 25);
    expect(fixture.state(1).commentatorsFontSize, 19);

    fixture.settings.emit(
      fixture.settings.state.copyWith(commentatorsFontSize: 29),
    );
    await tester.pump();
    await tester.pump();
    expect(fixture.state(0).commentatorsFontSize, 29);
    expect(fixture.state(1).commentatorsFontSize, 29);
    expect(fixture.shownSize, 29);
    await fixture.show(0);
    expect(fixture.shownSize, 29);
    expect(fixture.globalWrites, isEmpty);
  });

  testWidgets('הזום נעצר בגבולות וחזרה לברירת המחדל מסירה התאמה שמורה', (
    tester,
  ) async {
    final fixture = _FontFixture(tester, perBook: true);
    addTearDown(fixture.close);
    await fixture.show(0);
    fixture.books[0].emit(fixture.state(0).copyWith(commentatorsFontSize: 39));
    await tester.pump();
    await fixture.zoom(larger: true);
    expect(fixture.shownSize, 40);
    await fixture.zoom(larger: true);
    expect(fixture.shownSize, 40);

    fixture.books[0].emit(fixture.state(0).copyWith(commentatorsFontSize: 11));
    await tester.pump();
    await fixture.zoom(larger: false);
    expect(fixture.shownSize, 10);
    await fixture.zoom(larger: false);
    expect(fixture.shownSize, 10);

    fixture.books[0].emit(fixture.state(0).copyWith(commentatorsFontSize: 25));
    await tester.pump();
    await fixture.zoom(larger: false);
    expect(fixture.shownSize, 22);
    await _finishCleanup(tester, PerBookSettings.settle());
    final saved = await tester.runAsync(
      () => TextBookPerBookSettings.load(fixture.book),
    );
    expect(saved?.commentatorsFontSize, isNull);
    expect(fixture.globalWrites, isEmpty);
  });

  testWidgets('זום חסר השפעה בגבול משמר את ההעדפה ששמר טאב אחר', (
    tester,
  ) async {
    final fixture = _FontFixture(tester, perBook: true);
    addTearDown(fixture.close);
    await fixture.show(0);
    fixture.books[0].emit(fixture.state(0).copyWith(commentatorsFontSize: 40));
    await fixture.show(1);
    await fixture.zoom(larger: true);
    expect(fixture.shownSize, 25);

    await fixture.show(0);
    await fixture.zoom(larger: true);
    expect(fixture.shownSize, 40);
    await _finishCleanup(tester, PerBookSettings.settle());
    final saved = await tester.runAsync(
      () => TextBookPerBookSettings.load(fixture.book),
    );
    expect(saved?.commentatorsFontSize, 25);
  });

  testWidgets('קיצור איפוס זום מחזיר את ברירת המחדל ומנקה את השמירה', (
    tester,
  ) async {
    final fixture = _FontFixture(tester, perBook: true);
    addTearDown(fixture.close);
    fixture.settings.emit(
      fixture.settings.state.copyWith(commentatorsFontSize: 23),
    );
    await fixture.show(0);
    fixture.books[0].emit(fixture.state(0).copyWith(commentatorsFontSize: 37));
    fixture.books[1].emit(fixture.state(1).copyWith(commentatorsFontSize: 19));
    await tester.runAsync(
      () => TextBookPerBookSettings.mutate(
        fixture.book,
        (_) => TextBookPerBookSettings(commentatorsFontSize: 37, lineHeight: 2),
      ),
    );
    await tester.pump();
    final modifier = ShortcutHelper.usesMacModifiers
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit0);
    await tester.sendKeyUpEvent(modifier);
    await tester.pump();
    expect(fixture.shownSize, 23);
    expect(fixture.state(1).commentatorsFontSize, 19);
    expect(fixture.globalWrites, isEmpty);
    await _finishCleanup(tester, PerBookSettings.settle());
    final saved = await tester.runAsync(
      () => TextBookPerBookSettings.load(fixture.book),
    );
    expect(saved?.commentatorsFontSize, isNull);
    expect(saved?.lineHeight, 2);
  });

  testWidgets('קיצור חלונית הניווט פותח וסוגר אותה בכרטיסיית המפרשים '
      '(issue #2678)', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final book = TextBook(title: 'חולין');
    final tabBloc = StubTextBookBloc(_loaded(book));
    final sourceTab = TextBookTab(book: book, index: 0);
    final tab = CommentatorsTab(sourceTab: sourceTab, blocOverride: tabBloc)
      ..applyBookSelection = false;
    final settings = SettingsBloc(repository: MockSettingsRepository());
    final notes = StubPersonalNotesBloc();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      final closedBook = tabBloc.stream.drain<void>();
      tab.dispose();
      sourceTab.dispose();
      await _finishCleanup(
        tester,
        Future.wait([
          closedBook,
          settings.close(),
          notes.close(),
          PerBookSettings.settle(),
        ]),
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
          ],
          child: Scaffold(
            body: CommentatorsTabScreen(tab: tab, openBookCallback: (_) {}),
          ),
        ),
      ),
    );
    await tester.pump();
    bool paneOpen() =>
        tester.widget<NavSidePanel>(find.byType(NavSidePanel)).isOpen;
    // בלי מפרשים הרשימה פותחת את לשונית הבחירה, ולכן נבדק היפוך המצב.
    final initial = paneOpen();
    final modifier = ShortcutHelper.usesMacModifiers
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    for (final expected in [!initial, initial]) {
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(modifier);
      await tester.pump();
      expect(paneOpen(), expected);
    }
  });

  testWidgets('אפשר לסגור את חלונית הניווט במפרשי טקסט אחרי הקטנת החלון', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final book = TextBook(title: 'חולין');
    final tabBloc = StubTextBookBloc(
      _loaded(
        book,
      ).copyWith(tableOfContents: [TocEntry(text: 'פרק א', index: 0)]),
    );
    final sourceTab = TextBookTab(book: book, index: 0);
    final tab = CommentatorsTab(sourceTab: sourceTab, blocOverride: tabBloc)
      ..applyBookSelection = false
      ..selectedCommentators = const [];
    final settings = SettingsBloc(repository: MockSettingsRepository());
    final notes = StubPersonalNotesBloc();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      final closedBook = tabBloc.stream.drain<void>();
      tab.dispose();
      sourceTab.dispose();
      await _finishCleanup(
        tester,
        Future.wait([
          closedBook,
          settings.close(),
          notes.close(),
          PerBookSettings.settle(),
        ]),
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
          ],
          child: Scaffold(
            body: CommentatorsTabScreen(tab: tab, openBookCallback: (_) {}),
          ),
        ),
      ),
    );
    await tester.pump();
    if (!tester.widget<NavSidePanel>(find.byType(NavSidePanel)).isOpen) {
      await tester.tap(find.byType(NavPanelToggleButton));
      await tester.pumpAndSettle();
    }
    tester.view.physicalSize = const Size(700, 900);
    await tester.pumpAndSettle();
    // מסך צר סוגר את החלונית; הכפתור פותח אותה מעל התוכן וסוגר שוב.
    expect(
      tester.widget<NavSidePanel>(find.byType(NavSidePanel)).isOpen,
      isFalse,
    );
    await tester.tap(find.byType(NavPanelToggleButton));
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavSidePanel>(find.byType(NavSidePanel)).isOpen,
      isTrue,
    );
    await tester.tap(find.byType(NavPanelToggleButton));
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavSidePanel>(find.byType(NavSidePanel)).isOpen,
      isFalse,
    );
  });

  testWidgets('חיפוש הכותרות קבוע ומתמקד בפתיחה ובחזרה ללשונית הניווט', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final book = TextBook(title: 'ספר בדיקה');
    final loaded = _loaded(
      book,
    ).copyWith(tableOfContents: [TocEntry(text: 'כותרת א', index: 0)]);
    final tabBloc = StubTextBookBloc(loaded);
    final sourceTab = TextBookTab(book: book, index: 0);
    final tab = CommentatorsTab(sourceTab: sourceTab, blocOverride: tabBloc)
      ..applyBookSelection = false
      ..selectedCommentators = const [];
    final settings = SettingsBloc(repository: MockSettingsRepository());
    final notes = StubPersonalNotesBloc();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      final closedBook = tabBloc.stream.drain<void>();
      tab.dispose();
      sourceTab.dispose();
      await _finishCleanup(
        tester,
        Future.wait([
          closedBook,
          settings.close(),
          notes.close(),
          PerBookSettings.settle(),
        ]),
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
          ],
          child: Scaffold(
            body: CommentatorsTabScreen(tab: tab, openBookCallback: (_) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(NavPanelToggleButton));
    await tester.pumpAndSettle();
    final navigationField = find.widgetWithText(TextField, 'איתור כותרת...');
    EditableText field() => tester.widget<EditableText>(
      find.descendant(of: navigationField, matching: find.byType(EditableText)),
    );
    expect(navigationField, findsOneWidget);
    expect(field().focusNode.hasFocus, isTrue);
    await tester.enterText(navigationField, 'כותרת');
    await tester.tap(
      find.descendant(
        of: find.byType(NavPanelTabHeader),
        matching: find.text('חיפוש'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('ניווט'));
    await tester.pumpAndSettle();
    expect(field().focusNode.hasFocus, isTrue);
    expect(field().controller.text, 'כותרת');
    await tester.tap(find.byType(NavPanelToggleButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(NavPanelToggleButton));
    await tester.pumpAndSettle();
    expect(field().focusNode.hasFocus, isTrue);
    expect(field().controller.text, 'כותרת');
  });
}

class _FontFixture {
  _FontFixture(this.tester, {bool perBook = false}) {
    final repository = MockSettingsRepository();
    when(repository.updateCommentatorsFontSize(any))
        .thenAnswer((invocation) async {
          globalWrites.add(invocation.positionalArguments.single as double);
        });
    settings = SettingsBloc(repository: repository);
    settings.emit(settings.state.copyWith(enablePerBookSettings: perBook));
    for (var i = 0; i < 2; i++) {
      final source = TextBookTab(
        book: book,
        index: 0,
        blocOverride: _bookBloc(),
      );
      sources.add(source);
      final bloc = _bookBloc();
      books.add(bloc);
      tabs.add(
        CommentatorsTab(sourceTab: source, blocOverride: bloc)
          ..applyBookSelection = false
          ..selectedCommentators = const [],
      );
    }
  }

  final WidgetTester tester;
  final book = TextBook(title: 'חולין');
  final sources = <TextBookTab>[];
  final tabs = <CommentatorsTab>[];
  final books = <TextBookBloc>[];
  final globalWrites = <double>[];
  final notes = StubPersonalNotesBloc();
  late final SettingsBloc settings;

  TextBookBloc _bookBloc() => TextBookBloc(
    repository: _Repository(),
    initialState: TextBookInitial.named(book, 0, false, const []),
  )..emit(_loaded(book));

  TextBookLoaded state(int index) => books[index].state as TextBookLoaded;
  TextBookLoaded sourceState(int index) =>
      sources[index].blocState as TextBookLoaded;

  double get shownSize => tester
      .widget<CommentaryListBase>(find.byType(CommentaryListBase))
      .fontSize;

  Future<void> show(int active) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
          ],
          child: Scaffold(
            body: IndexedStack(
              index: active,
              children: [
                for (final tab in tabs)
                  CommentatorsTabScreen(
                    key: ObjectKey(tab),
                    tab: tab,
                    openBookCallback: (_) {},
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> zoom({required bool larger}) async {
    await tester.tap(
      find
          .byTooltip(
            larger ? 'הגדל את גודל הטקסט' : 'הקטן את גודל הטקסט',
          )
          .first,
    );
    await tester.pump();
    await tester.pump();
  }

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox.shrink());
    final closedBooks = [
      for (final bloc in books) bloc.stream.drain<void>(),
      for (final source in sources) source.bloc.stream.drain<void>(),
    ];
    for (final tab in tabs) {
      tab.dispose();
    }
    for (final source in sources) {
      source.dispose();
    }
    await _finishCleanup(
      tester,
      Future.wait([
        ...closedBooks,
        settings.close(),
        notes.close(),
        PerBookSettings.settle(),
      ]),
    );
    tester.view.reset();
  }
}

class _Repository extends TextBookRepository {
  _Repository() : super(fileSystem: FileSystemData.instance);

  @override
  Future<String> getBookContent(TextBook book) async => 'שורה א\nשורה ב';

  @override
  Future<List<TocEntry>> getTableOfContents(TextBook book) async => const [];

  @override
  Future<List<String>> getAvailableCommentators(TextBook book) async =>
      const [];
}

Future<void> _finishCleanup<T>(
  WidgetTester tester,
  Future<T> pending,
) async {
  var done = false;
  Object? error;
  StackTrace? stack;
  pending.then<void>(
    (_) {
      done = true;
    },
    onError: (Object value, StackTrace trace) {
      error = value;
      stack = trace;
      done = true;
    },
  );
  for (var i = 0; i < 500 && !done; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
    await tester.pump(Duration.zero);
  }
  expect(done, isTrue, reason: 'commentary tab fixture did not close');
  if (error != null) Error.throwWithStackTrace(error!, stack!);
}
