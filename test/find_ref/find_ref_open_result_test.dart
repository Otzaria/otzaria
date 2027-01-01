import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/find_ref/find_ref_preference_store.dart';
import 'package:otzaria/find_ref/bloc/find_ref_bloc.dart';
import 'package:otzaria/find_ref/repository/db_commentator_entry.dart';
import 'package:otzaria/find_ref/repository/db_reference_result.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/find_ref/view/find_ref_panel.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/history_repository.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/navigation_repository.dart';
import 'package:otzaria/navigation/side_panels/side_panels_controller.dart';
import 'package:otzaria/plugins/models/plugin_library_book_provider.dart';
import 'package:otzaria/plugins/services/plugin_find_ref_service.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/commentators_tab.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:provider/provider.dart';

import '../helpers/memory_settings_cache.dart';
import '../support/side_panel_harness.dart';
import '../helpers/inline_worker_mutation.dart';

class _FakeRepository implements FindRefRepository {
  _FakeRepository(
    this.results, {
    this.commentators = const [],
    this.searchTime = Duration.zero,
    this.respectHiddenLibrary = false,
  });

  List<DbReferenceResult> results;
  final List<DbCommentatorEntry> commentators;

  /// משך האיתור, כמו ב-worker של האפליקציה.
  final Duration searchTime;
  int commentatorRequests = 0;

  /// הספרים שנרשמו בהעדפות האישיות: מפתח הספר וכותרתו.
  final List<String> recordedOpens = [];

  /// השאילתה שנמסרה עם כל רישום.
  final List<String?> recordedQueries = [];

  @override
  Future<void> recordFindRefOpen({
    required BookSource source,
    required int? bookId,
    required String title,
    bool isPdf = false,
    String filePath = '',
    DbReferenceResult? openedFrom,
    String? query,
  }) async {
    final key = FindRefPreferences.bookKey(
      source: source,
      bookId: bookId,
      isPdf: isPdf,
      filePath: filePath,
    );
    final from = openedFrom == null ? '' : ' <- ${openedFrom.reference}';
    recordedOpens.add('$key $title$from');
    recordedQueries.add(query);
  }

  @override
  final bool respectHiddenLibrary;

  @override
  Stream<void> get userBooksChanges => const Stream.empty();

  @override
  void cancelPendingSearch() {}

  @override
  Future<List<DbReferenceResult>> findRefs(
    String ref, {
    bool includePersonalBooks = false,
    FindRefPreferences? preferences,
  }) async {
    preferencesCalls.add(preferences);
    if (searchTime > Duration.zero) await Future<void>.delayed(searchTime);
    return results;
  }

  /// ההעדפות שהועברו לכל איתור; null = סדר שאינו מותאם אישית.
  final List<FindRefPreferences?> preferencesCalls = [];

  @override
  Future<List<DbCommentatorEntry>> getCommentatorsForResult(
    DbReferenceResult ref,
  ) async {
    commentatorRequests++;
    return commentators;
  }

  @override
  Future<void> prewarmGlobalAltToc() async {}

  @override
  Future<void> prewarmDeathYears() async {}

  @override
  void dispose() {}

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeTabsRepository implements TabsRepository {
  @override
  List<OpenedTab> loadTabs({bool newRuntime = false}) => [];
  @override
  Future<void> flushPendingWrites() async {}
  @override
  Future<void> saveTabs(List<OpenedTab> tabs, int currentTabIndex) async {}
  @override
  Future<void> saveCurrentTabIndex(
    List<OpenedTab> tabs,
    int currentTabIndex,
  ) async {}
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _CapturingTabsBloc extends TabsBloc {
  _CapturingTabsBloc(this._openTabs, {required this.processEvents})
    : super(repository: _FakeTabsRepository());

  final List<TabsEvent> events = [];
  final List<OpenedTab> _openTabs;
  final bool processEvents;

  @override
  TabsState get state => _openTabs.isEmpty
      ? super.state
      : TabsState(tabs: _openTabs, currentTabIndex: 0);

  @override
  void add(TabsEvent event) {
    events.add(event);
    if (processEvents) super.add(event);
  }

  OpenOrFocusTab get openEvent => events.whereType<OpenOrFocusTab>().single;
}

class _FakeHistoryRepository extends HistoryRepository
    with InlineWorkerMutation<Bookmark> {
  _FakeHistoryRepository(this._items);

  final List<Bookmark> _items;

  @override
  Future<List<Bookmark>> load() async => _items;

  @override
  Future<List<Bookmark>> mutate(
    List<Bookmark> Function(List<Bookmark> current) apply,
  ) async => apply(const []);
}

class _FakeNavigationRepository implements NavigationRepository {
  @override
  Future<bool> checkLibraryIsEmpty() async => false;
  @override
  Future<void> refreshLibrary() async {}
}

class _FakeNavigationBloc extends NavigationBloc {
  _FakeNavigationBloc()
    : super(
        repository: _FakeNavigationRepository(),
        tabsRepository: _FakeTabsRepository(),
      );

  final List<NavigationEvent> events = [];

  @override
  void add(NavigationEvent event) => events.add(event);
}

Library _libraryWith(List<Book> books) {
  final library = Library(categories: []);
  final category = Category(
    title: 'תנ"ך',
    description: '',
    shortDescription: '',
    order: 0,
    subCategories: [],
    books: [],
    parent: library,
  );
  library.subCategories.add(category);
  category.books.addAll(books);
  return library;
}

Future<OpenedTab> _openResult(
  WidgetTester tester, {
  required DbReferenceResult result,
  required Library library,
  List<Bookmark> history = const [],
  DbCommentatorEntry? commentator,
}) async => (await _openResultEvent(
  tester,
  result: result,
  library: library,
  history: history,
  commentator: commentator,
)).tab;

/// פותח את החלונית, מקליד ולוחץ על [reference] (או על [commentator] מתפריט
/// המפרשים שלו); מחזיר את אירוע הפתיחה.
Future<OpenOrFocusTab> _openResultEvent(
  WidgetTester tester, {
  required DbReferenceResult result,
  required Library library,
  List<Bookmark> history = const [],
  DbCommentatorEntry? commentator,
  bool enterBeforeResults = false,
  _FakeRepository? repository,
}) async {
  final tabsBloc = await _showPanelWithResults(
    tester,
    result: result,
    library: library,
    history: history,
    commentator: commentator,
    repository: repository,
  );
  if (enterBeforeResults) {
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    return tabsBloc.openEvent;
  }
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
  if (commentator != null) {
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('הצג מפרשים זמינים'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(commentator.title));
  } else {
    await tester.tap(find.text(result.reference));
  }
  await tester.pumpAndSettle();
  return tabsBloc.openEvent;
}

/// פותח את החלונית ומקליד שאילתה; התוצאות מוצגות אחרי ה-debounce.
Future<_CapturingTabsBloc> _showPanelWithResults(
  WidgetTester tester, {
  required DbReferenceResult result,
  required Library library,
  _FakeNavigationBloc? navigation,
  List<Bookmark> history = const [],
  DbCommentatorEntry? commentator,
  _FakeRepository? repository,
  List<OpenedTab> openTabs = const [],
  bool processTabEvents = false,
  PluginFindRefService? externalService,
}) async {
  final previousLibrary = DataRepository.instance.cachedLibraryFutureForTesting;
  DataRepository.instance.library = Future.value(library);
  addTearDown(() {
    if (previousLibrary == null) {
      DataRepository.instance.invalidateLibraryCache();
    } else {
      DataRepository.instance.library = previousLibrary;
    }
  });
  resetTestSidePanels();
  addTearDown(resetTestSidePanels);
  FocusRepository().findRefSearchController.clear();
  final bloc = FindRefBloc(
    findRefRepository:
        repository ?? _FakeRepository([result], commentators: [?commentator]),
    externalService: externalService,
  );
  final tabsBloc = _CapturingTabsBloc(
    openTabs,
    processEvents: processTabEvents,
  );
  final navigationBloc = navigation ?? _FakeNavigationBloc();
  late HistoryBloc historyBloc;
  await tester.runAsync(() async {
    historyBloc = HistoryBloc(_FakeHistoryRepository(history));
    await historyBloc.stream.firstWhere(
      (s) => s.history.length == history.length,
    );
  });
  addTearDown(bloc.close);
  addTearDown(tabsBloc.close);
  addTearDown(navigationBloc.close);
  addTearDown(historyBloc.close);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<FocusRepository>.value(value: FocusRepository()),
        BlocProvider<FindRefBloc>.value(value: bloc),
        BlocProvider<TabsBloc>.value(value: tabsBloc),
        BlocProvider<HistoryBloc>.value(value: historyBloc),
        BlocProvider<NavigationBloc>.value(value: navigationBloc),
      ],
      child: MaterialApp(
        locale: const Locale('he', 'IL'),
        home: SidePanelTestArea(
          child: TextButton(
            onPressed: () => testSidePanels.open(SidePanel.findRef),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField), 'שאילתה');
  return tabsBloc;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  group('פתיחת כמה תוצאות', () {
    const results = [
      DbReferenceResult(
        title: 'בראשית',
        reference: 'בראשית פרק א',
        segment: 3,
        bookId: 1,
      ),
      DbReferenceResult(
        title: 'בראשית',
        reference: 'בראשית פרק ב',
        segment: 8,
        bookId: 1,
      ),
      DbReferenceResult(
        title: 'בראשית',
        reference: 'בראשית פרק ג',
        segment: 18,
        bookId: 1,
      ),
    ];

    Future<void> modifiedClick(
      WidgetTester tester,
      LogicalKeyboardKey modifier,
      DbReferenceResult result,
    ) async {
      final row = find.text(result.reference);
      await tester.ensureVisible(row);
      await tester.sendKeyDownEvent(modifier);
      await tester.tap(row);
      await tester.sendKeyUpEvent(modifier);
      await tester.pump();
    }

    Future<void> selectFirstTwo(WidgetTester tester) async {
      await modifiedClick(tester, LogicalKeyboardKey.shiftLeft, results[0]);
      expect(find.text('ספר אחד נבחר'), findsOneWidget);
      await modifiedClick(tester, LogicalKeyboardKey.controlLeft, results[1]);
      expect(find.text('2 ספרים נבחרו'), findsOneWidget);
    }

    testWidgets('בחירה נשמרת וניתנת לפתיחה מתוצאות שמורות באיתור חוזר', (
      tester,
    ) async {
      final repository = _FakeRepository(results);
      final navigation = _FakeNavigationBloc();
      final library = _libraryWith([TextBook(id: 1, title: 'בראשית')]);
      final tabs = await _showPanelWithResults(
        tester,
        result: results.first,
        library: library,
        repository: repository,
        navigation: navigation,
        processTabEvents: true,
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('סגור'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(repository.preferencesCalls, hasLength(1));

      await selectFirstTwo(tester);

      final libraryGate = Completer<Library>();
      DataRepository.instance.library = libraryGate.future;
      final submit = tester
          .widget<TextField>(find.byType(TextField))
          .onSubmitted!;
      await tester.testTextInput.receiveAction(TextInputAction.done);
      submit('שאילתה');
      await tester.pump();
      expect(tabs.events, isEmpty);
      libraryGate.complete(library);
      await tester.pumpAndSettle();

      expect(find.byType(FindRefPanel), findsNothing);
      expect(tabs.state.tabs.whereType<TextBookTab>().map((tab) => tab.index), [
        3,
        8,
      ]);
      expect(navigation.events.whereType<NavigateToScreen>(), hasLength(1));
      expect(repository.recordedOpens, hasLength(1));
    });

    testWidgets('פתיחה מאיתור חדש שומרת שני מיקומים באותו ספר בכרטיסיות', (
      tester,
    ) async {
      final tabs = await _showPanelWithResults(
        tester,
        result: results.first,
        library: _libraryWith([TextBook(id: 1, title: 'בראשית')]),
        repository: _FakeRepository(results),
        processTabEvents: true,
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      await selectFirstTwo(tester);
      await tester.tap(find.text('פתח נבחרים'));
      await tester.pumpAndSettle();

      expect(tabs.state.tabs.whereType<TextBookTab>().map((tab) => tab.index), [
        3,
        8,
      ]);
      expect(
        tabs.state.tabs.whereType<TextBookTab>().map(
          (tab) => tab.linkSelectedLine,
        ),
        [3, 8],
      );
    });

    testWidgets('הגדרת PDF ישנה אינה משנה פתיחת כמה תוצאות בבלי', (
      tester,
    ) async {
      await Settings.setValue<String>('key-talmud-bavli-open-format', 'pdf');
      addTearDown(
        () => Settings.setValue<String>('key-talmud-bavli-open-format', 'text'),
      );
      const bavliResults = [
        DbReferenceResult(
          title: 'ברכות',
          reference: 'ברכות דף ב',
          segment: 3,
          bookId: 3,
        ),
        DbReferenceResult(
          title: 'ברכות',
          reference: 'ברכות דף ג',
          segment: 8,
          bookId: 3,
        ),
      ];
      final library = Library(categories: []);
      final bavliRoot = Category(
        title: 'תלמוד בבלי',
        description: '',
        shortDescription: '',
        order: 0,
        subCategories: [],
        books: [],
        parent: library,
      );
      library.subCategories.add(bavliRoot);
      final seder = Category(
        title: 'סדר זרעים',
        description: '',
        shortDescription: '',
        order: 0,
        subCategories: [],
        books: [],
        parent: bavliRoot,
      );
      bavliRoot.subCategories.add(seder);
      seder.books.add(TextBook(id: 3, title: 'ברכות', category: seder));
      bavliRoot.books.add(
        PdfBook(
          title: 'ברכות',
          path: r'C:\books\תלמוד בבלי\ברכות.pdf',
          category: bavliRoot,
        ),
      );
      final tabs = await _showPanelWithResults(
        tester,
        result: bavliResults.first,
        library: library,
        repository: _FakeRepository(bavliResults),
        processTabEvents: true,
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(find.text('2 ספרים נבחרו'), findsOneWidget);
      await tester.tap(find.text('פתח נבחרים'));
      await tester.pumpAndSettle();

      final textTabs = tabs.state.tabs.whereType<TextBookTab>();
      expect(textTabs.map((tab) => tab.linkSelectedLine), [3, 8]);
    });

    testWidgets('סגירת החלונית בזמן פתרון היעד מבטלת את הפתיחה', (
      tester,
    ) async {
      final library = _libraryWith([TextBook(id: 1, title: 'בראשית')]);
      final tabs = await _showPanelWithResults(
        tester,
        result: results.first,
        library: library,
        repository: _FakeRepository(results),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      await modifiedClick(tester, LogicalKeyboardKey.shiftLeft, results.first);
      expect(find.text('ספר אחד נבחר'), findsOneWidget);

      final libraryGate = Completer<Library>();
      DataRepository.instance.library = libraryGate.future;
      await tester.tap(find.text('פתח נבחרים'));
      await tester.tap(find.byTooltip('סגור'));
      libraryGate.complete(library);
      await tester.pumpAndSettle();

      expect(tabs.events, isEmpty);
      expect(find.text('open'), findsOneWidget);
      expect(find.byType(FindRefPanel), findsNothing);
    });

    testWidgets('החלפת השאילתה מבטלת בחירה גם לפני בניית הפריים', (
      tester,
    ) async {
      final tabs = await _showPanelWithResults(
        tester,
        result: results.first,
        library: _libraryWith([TextBook(id: 1, title: 'בראשית')]),
        repository: _FakeRepository(results),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      await modifiedClick(tester, LogicalKeyboardKey.controlLeft, results[1]);
      final open = find.text('פתח נבחרים');
      expect(open, findsOneWidget);
      FocusRepository().findRefSearchController.text = 'שאילתה אחרת';
      await tester.tap(open);
      await tester.pumpAndSettle();

      expect(open, findsNothing);
      expect(tabs.events, isEmpty);
      expect(find.byType(FindRefPanel), findsOneWidget);
    });

    testWidgets('בחירה מהמקלדת ו-Esc משאירים את השאילתה בפוקוס', (
      tester,
    ) async {
      final tabs = await _showPanelWithResults(
        tester,
        result: results.first,
        library: _libraryWith([TextBook(id: 1, title: 'בראשית')]),
        repository: _FakeRepository(results),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(find.text('ספר אחד נבחר'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(find.text('2 ספרים נבחרו'), findsOneWidget);

      final focus = FocusRepository();
      expect(focus.findRefSearchFocusNode.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(focus.findRefSearchFocusNode.hasFocus, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.byType(FindRefPanel), findsOneWidget);
      expect(find.text('פתח נבחרים'), findsNothing);
      expect(tabs.events, isEmpty);
      expect(focus.findRefSearchController.text, 'שאילתה');
      expect(focus.findRefSearchFocusNode.hasFocus, isTrue);
    });
  });

  testWidgets('מפרש שהיעד שלו בשורה 0 נפתח בה ולא במיקום מההיסטוריה', (
    tester,
  ) async {
    final source = TextBook(id: 1, title: 'בראשית');
    final rashi = TextBook(id: 81, title: 'רש"י על בראשית');
    final tab = await _openResult(
      tester,
      library: _libraryWith([source, rashi]),
      history: [Bookmark(ref: 'רש"י על בראשית', book: rashi, index: 40)],
      result: const DbReferenceResult(
        title: 'בראשית',
        reference: 'בראשית פרק א',
        segment: 0,
        bookId: 1,
      ),
      commentator: const DbCommentatorEntry(
        title: 'רש"י על בראשית',
        bookId: 81,
        targetSegment: 0,
      ),
    );

    expect((tab as TextBookTab).index, 0);
  });

  testWidgets('מפרש ללא יעד מוגדר נפתח בתחילת הספר ולא במיקום מההיסטוריה', (
    tester,
  ) async {
    final source = TextBook(id: 1, title: 'בראשית');
    final rashi = TextBook(id: 81, title: 'רש"י על בראשית');
    final tab = await _openResult(
      tester,
      library: _libraryWith([source, rashi]),
      history: [Bookmark(ref: 'רש"י על בראשית', book: rashi, index: 40)],
      result: const DbReferenceResult(
        title: 'בראשית',
        reference: 'בראשית פרק א',
        segment: 0,
        bookId: 1,
      ),
      commentator: const DbCommentatorEntry(
        title: 'רש"י על בראשית',
        bookId: 81,
        targetSegment: null,
      ),
    );

    expect((tab as TextBookTab).index, 0);
  });

  testWidgets('תוצאה בשורה 0 שומרת את המפרשים מההיסטוריה', (tester) async {
    final book = TextBook(id: 1, title: 'בראשית');
    final tab = await _openResult(
      tester,
      library: _libraryWith([book]),
      history: [
        Bookmark(
          ref: 'בראשית',
          book: book,
          index: 40,
          commentatorsToShow: const ['מפרש'],
        ),
      ],
      result: const DbReferenceResult(
        title: 'בראשית',
        reference: 'בראשית פרק א',
        segment: 0,
        bookId: 1,
      ),
    );

    expect((tab as TextBookTab).index, 0);
    expect(tab.commentators, ['מפרש']);
  });

  testWidgets('הגדרת PDF ישנה אינה משנה מפרשים ויעד בשורה 0', (tester) async {
    await Settings.setValue<String>('key-talmud-bavli-open-format', 'pdf');
    addTearDown(
      () => Settings.setValue<String>('key-talmud-bavli-open-format', 'text'),
    );
    final library = Library(categories: []);
    final bavliRoot = Category(
      title: 'תלמוד בבלי',
      description: '',
      shortDescription: '',
      order: 0,
      subCategories: [],
      books: [],
      parent: library,
    );
    library.subCategories.add(bavliRoot);
    final seder = Category(
      title: 'סדר זרעים',
      description: '',
      shortDescription: '',
      order: 0,
      subCategories: [],
      books: [],
      parent: bavliRoot,
    );
    bavliRoot.subCategories.add(seder);
    final text = TextBook(id: 3, title: 'ברכות', category: seder);
    seder.books.add(text);
    bavliRoot.books.add(
      PdfBook(
        title: 'ברכות',
        path: r'C:\books\תלמוד בבלי\ברכות.pdf',
        category: bavliRoot,
      ),
    );

    final tab = await _openResult(
      tester,
      library: library,
      history: [
        Bookmark(
          ref: 'ברכות',
          book: text,
          index: 40,
          commentatorsToShow: const ['מפרש'],
        ),
      ],
      result: const DbReferenceResult(
        title: 'ברכות',
        reference: 'ברכות דף ב',
        segment: 0,
        bookId: 3,
      ),
    );

    final fallback = tab as TextBookTab;
    expect(fallback.index, 0);
    expect(fallback.commentators, ['מפרש']);
    // #5905: גם בטאב הטקסט החלופי היעד נבחר.
    expect(fallback.linkSelectedLine, 0);
  });

  // #2696: Enter שממתין לתוצאות פותח באותו פריים שהרשימה נבנית לראשונה;
  // טעינת מפרשים לחלונית שנסגרה מתחרה בטעינת הספר.
  testWidgets('Enter לפני התוצאות פותח בלי לטעון מפרשים לחלונית שנסגרה', (
    tester,
  ) async {
    final book = TextBook(id: 1, title: 'ברכות');
    const result = DbReferenceResult(
      title: 'ברכות',
      reference: 'ברכות יג ב',
      segment: 5,
      bookId: 1,
    );
    final repository = _FakeRepository([result]);
    final event = await _openResultEvent(
      tester,
      library: _libraryWith([book]),
      result: result,
      repository: repository,
      enterBeforeResults: true,
    );

    expect((event.tab as TextBookTab).index, 5);
    expect(repository.commentatorRequests, 0);
  });

  testWidgets('תוצאות מוצגות טוענות מפרשים לפני הפתיחה', (tester) async {
    final book = TextBook(id: 1, title: 'ברכות');
    const result = DbReferenceResult(
      title: 'ברכות',
      reference: 'ברכות יג ב',
      segment: 5,
      bookId: 1,
    );
    final repository = _FakeRepository([result]);
    await _openResultEvent(
      tester,
      library: _libraryWith([book]),
      result: result,
      repository: repository,
    );

    expect(repository.commentatorRequests, 1);
  });

  // #2587: בספר שכבר פתוח בטאב, מיקום מפורש חייב לגלול אותו ולא רק למקד.
  testWidgets('תוצאה עם מיקום מבקשת ניווט בטאב קיים', (tester) async {
    final book = TextBook(id: 1, title: 'שולחן ערוך, אורח חיים');
    final event = await _openResultEvent(
      tester,
      library: _libraryWith([book]),
      result: const DbReferenceResult(
        title: 'שולחן ערוך, אורח חיים',
        reference: 'שולחן ערוך, אורח חיים סימן א סעיף ג',
        segment: 12,
        bookId: 1,
      ),
    );

    expect(event.navigateToPositionIfReused, isTrue);
    expect(event.reuseOnlyAtSameLocation, isTrue);
    expect((event.tab as TextBookTab).index, 12);
  });

  // #5748: כל סעיפי סימן שח בשורה אחת — הטאב יודע לאיזה סמן בתוכה לגלול.
  group('תוצאת תוכן עניינים חלופי שהיא סמן בתוך שורה', () {
    testWidgets('הטאב נושא את ההפניה, בלי הדגשה ובלי היסטוריה', (tester) async {
      final book = TextBook(id: 1, title: 'טור, אורח חיים');
      final event = await _openResultEvent(
        tester,
        library: _libraryWith([book]),
        history: [Bookmark(ref: 'טור', book: book, index: 40)],
        result: const DbReferenceResult(
          title: 'טור, אורח חיים',
          reference: 'טור, אורח חיים סימן שח סעיף ו',
          segment: 30,
          bookId: 1,
          isAltToc: true,
        ),
      );

      final tab = event.tab as TextBookTab;
      expect(tab.index, 30);
      expect(tab.markerReference, 'טור, אורח חיים סימן שח סעיף ו');
      expect(tab.highlightText, isEmpty);
      expect(tab.permanentHighlightLine, isNull);
      expect(event.navigateToPositionIfReused, isTrue);
      expect(event.reuseOnlyAtSameLocation, isTrue);
    });

    testWidgets('תוצאה רגילה אינה נושאת הפניה', (tester) async {
      final book = TextBook(id: 1, title: 'טור, אורח חיים');
      final tab = await _openResult(
        tester,
        library: _libraryWith([book]),
        result: const DbReferenceResult(
          title: 'טור, אורח חיים',
          reference: 'טור, אורח חיים סימן שח',
          segment: 30,
          bookId: 1,
        ),
      );

      expect((tab as TextBookTab).markerReference, isNull);
    });
  });

  testWidgets('תוצאת ספר בלבד ממקדת טאב קיים בלי לגלול אותו', (tester) async {
    final book = TextBook(id: 1, title: 'בראשית');
    final event = await _openResultEvent(
      tester,
      library: _libraryWith([book]),
      result: const DbReferenceResult(
        title: 'בראשית',
        reference: 'בראשית',
        segment: 0,
        bookId: 1,
      ),
    );

    expect(event.navigateToPositionIfReused, isFalse);
  });

  testWidgets('מפרש מתפריט המפרשים מבקש ניווט בטאב קיים', (tester) async {
    final source = TextBook(id: 1, title: 'בראשית');
    final rashi = TextBook(id: 81, title: 'רש"י על בראשית');
    final event = await _openResultEvent(
      tester,
      library: _libraryWith([source, rashi]),
      result: const DbReferenceResult(
        title: 'בראשית',
        reference: 'בראשית פרק א',
        segment: 0,
        bookId: 1,
      ),
      commentator: const DbCommentatorEntry(
        title: 'רש"י על בראשית',
        bookId: 81,
        targetSegment: 5,
      ),
    );

    expect(event.navigateToPositionIfReused, isTrue);
    expect(event.reuseOnlyAtSameLocation, isTrue);
  });

  // issue #7060: מתפריט המפרשים אפשר לפתוח את כל המפרשים באותו מקום.
  testWidgets('הפריט הנעוץ בתפריט המפרשים פותח כרטיסיית מפרשים במקום התוצאה', (
    tester,
  ) async {
    final source = TextBook(id: 1, title: 'בראשית');
    final rashi = TextBook(id: 81, title: 'רש"י על בראשית');
    final tabsBloc = await _showPanelWithResults(
      tester,
      library: _libraryWith([source, rashi]),
      result: const DbReferenceResult(
        title: 'בראשית',
        reference: 'בראשית פרק א',
        segment: 5,
        bookId: 1,
      ),
      commentator: const DbCommentatorEntry(
        title: 'רש"י על בראשית',
        bookId: 81,
        targetSegment: 12,
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('הצג מפרשים זמינים'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('פתח כרטיסיית מפרשים'));
    await tester.pumpAndSettle();

    final tab = tabsBloc.openEvent.tab;
    expect(tab, isA<CommentatorsTab>());
    tab as CommentatorsTab;
    expect(tab.sourceTab.book.title, 'בראשית');
    expect(tab.startIndex, 5);
    // כל המפרשים, לא הבחירה האחרונה שנשמרה לספר.
    expect(tab.selectedCommentators, isNull);
    expect(tab.applyBookSelection, isFalse);
    addTearDown(tab.dispose);
  });

  testWidgets('תוצאת PDF נפתחת עם הספר מהעץ ולא עם עותק לפי נתיב', (
    tester,
  ) async {
    final pdf = PdfBook(id: 5, title: 'ספר סרוק', path: r'C:\books\scan.pdf');
    final tab = await _openResult(
      tester,
      library: _libraryWith([pdf]),
      result: const DbReferenceResult(
        title: 'ספר סרוק',
        reference: 'ספר סרוק פרק ב',
        segment: 7,
        isPdf: true,
        filePath: r'C:\books\scan.pdf',
      ),
    );

    expect((tab as PdfBookTab).book, same(pdf));
    expect(tab.pageNumber, 7);
  });

  testWidgets('PDF שאינו בעץ נפתח לפי הנתיב', (tester) async {
    final tab = await _openResult(
      tester,
      library: _libraryWith([]),
      result: const DbReferenceResult(
        title: 'ספר סרוק',
        reference: 'ספר סרוק פרק ב',
        segment: 7,
        isPdf: true,
        filePath: r'C:\books\scan.pdf',
      ),
    );

    expect((tab as PdfBookTab).book.path, r'C:\books\scan.pdf');
    expect(tab.book.id, isNull);
  });

  group('סדר מותאם בפתיחת החלונית', () {
    const result = DbReferenceResult(
      title: 'בראשית',
      reference: 'בראשית פרק א',
      segment: 0,
      bookId: 1,
    );
    setUp(() async {
      await FindRefPreferenceStore.setEnabled(true);
      FindRefPreferenceStore.clear();
      FindRefPreferenceStore.recordOpen((key: 'o|1', title: 'בראשית'));
    });

    tearDown(FindRefPreferenceStore.clear);

    testWidgets('פתיחה חוזרת מרעננת סדר מותאם רק אם ההעדפות אופסו מאז', (
      tester,
    ) async {
      final repository = _FakeRepository([result]);
      await _showPanelWithResults(
        tester,
        result: result,
        library: _libraryWith([TextBook(id: 1, title: 'בראשית')]),
        repository: repository,
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(repository.preferencesCalls.single, isNotNull);

      Future<void> reopen() async {
        testSidePanels.close();
        await tester.pumpAndSettle();
        await tester.tap(find.text('open'));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
      }

      // בלי שינוי בהעדפות הרשימה המוצגת נשארת, בלי איתור חוזר.
      await reopen();
      expect(repository.preferencesCalls, hasLength(1));

      testSidePanels.close();
      await tester.pumpAndSettle();
      FindRefPreferenceStore.clear();
      await tester.tap(find.text('open'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(repository.preferencesCalls, hasLength(2));
      expect(repository.preferencesCalls.last, isNull);
      expect(find.text(result.reference), findsOneWidget);
    });
  });

  // issue #8038: בפתיחה חוזרת של האיתור התוצאות הקודמות נעלמו ונטענו שוב
  // (הבהוב). האיתור עצמו רץ שוב בכל פתיחה; רק הרשימה הקודמת נשארת מוצגת, ואינה
  // נפתחת, עד שמגיעות התוצאות החדשות.
  group('פתיחה חוזרת של החלונית בלי הבהוב (#8038)', () {
    const result = DbReferenceResult(
      title: 'בראשית',
      reference: 'בראשית פרק א',
      segment: 0,
      bookId: 1,
    );
    const first = PluginLibraryBookProvider(
      pluginId: 'barilan',
      id: 'refs',
      provider: 'barilanrefs',
      title: 'בר אילן',
      referenceSearch: true,
    );
    const second = PluginLibraryBookProvider(
      pluginId: 'other',
      id: 'refs',
      provider: 'otherrefs',
      title: 'אחר',
      referenceSearch: true,
    );
    String hitOf(String pluginId) => 'בראשית א ב — $pluginId';
    late List<PluginLibraryBookProvider> providers;
    late Map<String, int> requests;
    late Set<String> unavailable;
    late PluginFindRefService service;

    setUp(() {
      providers = [first];
      requests = {};
      unavailable = {};
      service = PluginFindRefService.forTesting(
        providers: () => providers,
        // ספק זמין עונה מיד, כמו תוסף מהיר.
        dispatch: (pluginId, topic, data) async {
          if (topic != PluginFindRefService.requestTopic) return;
          requests[pluginId] = (requests[pluginId] ?? 0) + 1;
          if (unavailable.contains(pluginId)) throw StateError('no runtime');
          Timer.run(
            () => service.respond(
              pluginId,
              data['requestId'] as String,
              results: [
                {'reference': hitOf(pluginId), 'choiceIndex': 0},
              ],
            ),
          );
        },
      );
    });

    tearDown(FindRefPreferenceStore.clear);

    Future<void> close(WidgetTester tester) async {
      testSidePanels.close();
      await tester.pumpAndSettle();
    }

    /// פותח שוב; החלונית בונה את התוכן רק בפריים שאחרי הפתיחה.
    Future<void> reopen(WidgetTester tester) async {
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump();
      expect(find.byType(FindRefPanel), findsOneWidget);
    }

    /// פותח שוב ומחזיר מה הוצג בכל פריים עד שכל האיתורים הסתיימו
    /// ("-" = השורה חסרה).
    Future<List<String>> reopenFrames(
      WidgetTester tester,
      List<String> rows,
    ) async {
      await reopen(tester);
      String frame() => [
        for (final row in rows) find.text(row).evaluate().isEmpty ? '-' : row,
      ].join(' + ');
      final frames = <String>[frame()];
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        frames.add(frame());
      }
      await tester.pumpAndSettle();
      frames.add(frame());
      return frames;
    }

    Future<_FakeRepository> showResults(
      WidgetTester tester, {
      List<DbReferenceResult> results = const [result],
      bool withProvider = true,
    }) async {
      final repository = _FakeRepository(
        results,
        searchTime: const Duration(milliseconds: 300),
      );
      await _showPanelWithResults(
        tester,
        result: result,
        library: _libraryWith([TextBook(id: 1, title: 'בראשית')]),
        repository: repository,
        externalService: withProvider ? service : null,
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      return repository;
    }

    for (final withProvider in [true, false]) {
      testWidgets('הרשימה נשארת מוצגת בכל פריים של הרענון '
          '(${withProvider ? 'עם ספק' : 'בלי ספק, הסדר הנלמד השתנה'})', (
        tester,
      ) async {
        await FindRefPreferenceStore.setEnabled(true);
        FindRefPreferenceStore.clear();
        final repository = await showResults(
          tester,
          withProvider: withProvider,
        );
        expect(find.text(result.reference), findsOneWidget);
        await close(tester);
        // פתיחת תוצאה מעדכנת את הסדר הנלמד (#5168).
        if (!withProvider) {
          FindRefPreferenceStore.recordOpen((key: 'o|1', title: 'בראשית'));
        }

        final rows = [result.reference, if (withProvider) hitOf('barilan')];
        final frames = await reopenFrames(tester, rows);

        expect(frames.toSet(), {rows.join(' + ')});
        expect(repository.preferencesCalls, hasLength(2));
        if (withProvider) {
          expect(requests['barilan'], 2);
          expect(find.text(hitOf('barilan')), findsOneWidget);
        }
      });
    }

    testWidgets('ספק שהוסר באמצע הרענון: אף תוצאה שלו לא נשארת', (
      tester,
    ) async {
      await FindRefPreferenceStore.setEnabled(true);
      FindRefPreferenceStore.clear();
      await showResults(tester);
      expect(find.text(hitOf('barilan')), findsOneWidget);
      await close(tester);
      FindRefPreferenceStore.recordOpen((key: 'o|1', title: 'בראשית'));

      await reopen(tester);
      await tester.pump(const Duration(milliseconds: 100));
      // הספק מוסר בזמן שהאיתור המקומי מרענן את הסדר הנלמד.
      providers = [];
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(find.text(result.reference), findsOneWidget);
      expect(find.text(hitOf('barilan')), findsNothing);
    });

    testWidgets('Enter מיד אחרי פתיחה חוזרת לא פותח תוצאה של ספק שהוסר', (
      tester,
    ) async {
      await showResults(tester, results: const []);
      expect(find.text(hitOf('barilan')), findsOneWidget);
      await close(tester);
      providers = [];

      await reopen(tester);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(find.byType(FindRefPanel), findsOneWidget);
      expect(find.text(hitOf('barilan')), findsNothing);
    });

    testWidgets('סגירה בזמן האיתור המקומי: שום בקשה לא נשלחת לספק', (
      tester,
    ) async {
      final repository = _FakeRepository([
        result,
      ], searchTime: const Duration(seconds: 1));
      await _showPanelWithResults(
        tester,
        result: result,
        library: _libraryWith([TextBook(id: 1, title: 'בראשית')]),
        repository: repository,
        externalService: service,
      );
      // אחרי ה-debounce: המצב FindRefLoading, האיתור המקומי עוד רץ.
      await tester.pump(const Duration(milliseconds: 400));
      expect(repository.preferencesCalls, hasLength(1));
      await close(tester);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      expect(requests, isEmpty);
    });

    testWidgets('איתור שבוטל מרוענן גם אם הוסר ספק שלא ענה', (tester) async {
      unavailable = {'barilan'};
      final repository = await showResults(tester);
      expect(repository.preferencesCalls, hasLength(1));
      expect(find.text(hitOf('barilan')), findsNothing);
      await close(tester);
      providers = [];

      await reopen(tester);
      await tester.pump(const Duration(milliseconds: 100));
      final row = find.ancestor(
        of: find.text(result.reference),
        matching: find.byType(ListTile),
      );
      final refreshingRows = tester.widgetList<ListTile>(row).toList();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(refreshingRows, hasLength(1));
      expect(refreshingRows.single.onTap, isNull);
      expect(repository.preferencesCalls, hasLength(2));
      expect(tester.widget<ListTile>(row).onTap, isNotNull);
    });

    testWidgets('שינוי הסתרה אחרי ביטול אינו מציג את הרשימה הישנה', (
      tester,
    ) async {
      const store = HiddenLibraryStore();
      await store.save(const HiddenLibrarySelection());
      addTearDown(() => store.save(const HiddenLibrarySelection()));
      final repository = _FakeRepository(
        [result],
        searchTime: const Duration(milliseconds: 300),
        respectHiddenLibrary: true,
      );
      await _showPanelWithResults(
        tester,
        result: result,
        library: _libraryWith([TextBook(id: 1, title: 'בראשית')]),
        repository: repository,
        externalService: service,
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text(result.reference), findsOneWidget);
      await close(tester);
      await store.save(
        const HiddenLibrarySelection(bookKeys: {'o__x__בראשית'}),
      );
      repository.results = const [];

      await reopen(tester);
      await tester.pump(const Duration(milliseconds: 100));
      final rowsDuringRefresh = find.text(result.reference).evaluate().length;
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(rowsDuringRefresh, 0);
      expect(repository.preferencesCalls, hasLength(2));
      expect(find.text(result.reference), findsNothing);
    });

    testWidgets('ספק שלא ענה נשאל שוב גם כשספק אחר כבר ענה', (tester) async {
      providers = [first, second];
      unavailable = {'other'};
      await showResults(tester);
      expect(find.text(hitOf('barilan')), findsOneWidget);
      expect(find.text(hitOf('other')), findsNothing);
      await close(tester);
      unavailable = {};

      await reopen(tester);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(requests['other'], 2);
      expect(find.text(hitOf('other')), findsOneWidget);
      expect(find.text(hitOf('barilan')), findsOneWidget);
    });
  });

  group('רישום בהעדפות האישיות', () {
    const result = DbReferenceResult(
      title: 'בראשית',
      reference: 'בראשית פרק א',
      segment: 0,
      bookId: 1,
    );
    const rashiEntry = DbCommentatorEntry(
      title: 'רש"י על בראשית',
      bookId: 81,
      targetSegment: 5,
    );

    testWidgets('פתיחת תוצאה רושמת את ספר התוצאה', (tester) async {
      final repository = _FakeRepository([result]);
      await _openResultEvent(
        tester,
        library: _libraryWith([TextBook(id: 1, title: 'בראשית')]),
        result: result,
        repository: repository,
      );

      expect(repository.recordedOpens, ['o|1 בראשית']);
      expect(repository.recordedQueries, ['שאילתה']);
    });

    testWidgets('רישום פתיחה ממתינה שומר את השאילתה של התוצאה', (tester) async {
      final library = _libraryWith([TextBook(id: 1, title: 'בראשית')]);
      final repository = _FakeRepository([result]);
      final tabs = await _showPanelWithResults(
        tester,
        result: result,
        library: library,
        repository: repository,
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      final libraryGate = Completer<Library>();
      DataRepository.instance.library = libraryGate.future;
      await tester.tap(find.text(result.reference));
      await tester.pump();
      expect(tabs.events, isEmpty);
      await tester.enterText(find.byType(TextField), 'שאילתה חדשה');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      libraryGate.complete(library);
      await tester.pumpAndSettle();
      expect(tabs.openEvent.tab, isA<TextBookTab>());
      expect(repository.recordedQueries, ['שאילתה']);
    });

    testWidgets('פתיחת מפרש מהתפריט רושמת את המפרש יחד עם שורת התוצאה שלו', (
      tester,
    ) async {
      final repository = _FakeRepository([result], commentators: [rashiEntry]);
      await _openResultEvent(
        tester,
        library: _libraryWith([
          TextBook(id: 1, title: 'בראשית'),
          TextBook(id: 81, title: 'רש"י על בראשית'),
        ]),
        result: result,
        commentator: rashiEntry,
        repository: repository,
      );

      expect(repository.recordedOpens, ['o|81 רש"י על בראשית <- בראשית פרק א']);
      expect(repository.recordedQueries, ['שאילתה']);
    });

    testWidgets('PDF מהדיסק נרשם לפי הנתיב', (tester) async {
      const pdf = DbReferenceResult(
        title: 'סריקה',
        reference: 'סריקה',
        segment: 0,
        isPdf: true,
        filePath: r'C:\books\scan.pdf',
      );
      final repository = _FakeRepository([pdf]);
      await _openResultEvent(
        tester,
        library: _libraryWith([]),
        result: pdf,
        repository: repository,
      );

      expect(repository.recordedOpens, [r'f|C:\books\scan.pdf סריקה']);
    });

    testWidgets('מעבר לכרטיסייה הפתוחה נרשם גם הוא', (tester) async {
      final repository = _FakeRepository([result]);
      await _showPanelWithResults(
        tester,
        result: result,
        library: _libraryWith([TextBook(id: 1, title: 'בראשית')]),
        repository: repository,
        openTabs: [
          TextBookTab(book: TextBook(id: 1, title: 'בראשית'), index: 5),
        ],
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(repository.recordedOpens, isEmpty);

      await tester.tap(find.byTooltip('עבור לכרטיסייה הפתוחה'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(repository.recordedOpens, ['o|1 בראשית']);
    });

    testWidgets('הצגת תוצאות בלי פתיחה אינה רושמת דבר', (tester) async {
      final repository = _FakeRepository([result]);
      await _showPanelWithResults(
        tester,
        result: result,
        library: _libraryWith([TextBook(id: 1, title: 'בראשית')]),
        repository: repository,
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.text(result.reference), findsOneWidget);
      expect(repository.recordedOpens, isEmpty);
    });
  });

  group('כפתור "עבור לכרטיסייה הפתוחה"', () {
    const result = DbReferenceResult(
      title: 'בראשית',
      reference: 'בראשית פרק ב',
      segment: 30,
      bookId: 1,
    );
    const tooltip = 'עבור לכרטיסייה הפתוחה';

    testWidgets('עובר לכרטיסייה בלי לפתוח או להזיז את הספר', (tester) async {
      final book = TextBook(id: 1, title: 'בראשית');
      final tabsBloc = await _showPanelWithResults(
        tester,
        result: result,
        library: _libraryWith([book]),
        openTabs: [
          PdfBookTab(
            book: PdfBook(title: 'אחר', path: '/a.pdf'),
            pageNumber: 1,
          ),
          TextBookTab(book: TextBook(id: 1, title: 'בראשית'), index: 5),
        ],
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip(tooltip));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.byType(FindRefPanel), findsNothing);
      expect(tabsBloc.events.whereType<OpenOrFocusTab>(), isEmpty);
      final focus = tabsBloc.events.whereType<SetCurrentTab>().single;
      expect(focus.index, 1);
    });

    testWidgets('בכרטיסייה משולבת מפעיל את החלונית ועובר למסך הקריאה', (
      tester,
    ) async {
      final pane = TextBookTab(
        book: TextBook(id: 1, title: 'בראשית'),
        index: 0,
      );
      final navigation = _FakeNavigationBloc();
      final tabsBloc = await _showPanelWithResults(
        tester,
        result: result,
        library: _libraryWith([TextBook(id: 1, title: 'בראשית')]),
        navigation: navigation,
        openTabs: [
          CombinedTab(
            rightTab: TextBookTab(
              book: TextBook(id: 2, title: 'שמות'),
              index: 0,
            ),
            leftTab: pane,
          ),
        ],
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip(tooltip));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      final focus = tabsBloc.events.whereType<SetCurrentTab>().single;
      expect(focus.index, 0);
      expect(focus.pane, same(pane));
      expect(
        navigation.events.whereType<NavigateToScreen>().single.screen,
        Screen.reading,
      );
    });

    testWidgets('ספר PDF פתוח מזוהה לפי הנתיב', (tester) async {
      await _showPanelWithResults(
        tester,
        result: const DbReferenceResult(
          title: 'ספר סרוק',
          reference: 'ספר סרוק עמוד 3',
          segment: 3,
          isPdf: true,
          filePath: '/lib/scan.pdf',
        ),
        library: _libraryWith([
          PdfBook(title: 'ספר סרוק', path: '/lib/scan.pdf'),
        ]),
        openTabs: [
          PdfBookTab(
            book: PdfBook(title: 'שם אחר', path: '/lib/scan.pdf'),
            pageNumber: 9,
          ),
        ],
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.byTooltip(tooltip), findsOneWidget);
    });

    testWidgets('אינו מוצג כשהספר אינו פתוח', (tester) async {
      await _showPanelWithResults(
        tester,
        result: result,
        library: _libraryWith([TextBook(id: 1, title: 'בראשית')]),
        openTabs: [TextBookTab(book: TextBook(id: 2, title: 'שמות'), index: 0)],
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.text(result.reference), findsOneWidget);
      expect(find.byTooltip(tooltip), findsNothing);
    });
  });

  // #5905: היעד נבחר כמו בלחיצה עליו (הפס בצד, המפרשים עוברים אליו).
  group('פתיחה מאיתור בוחרת את קטע היעד', () {
    testWidgets('תוצאה עם מיקום בוחרת את הקטע', (tester) async {
      final book = TextBook(id: 1, title: 'משלי');
      final tab = await _openResult(
        tester,
        library: _libraryWith([book]),
        result: const DbReferenceResult(
          title: 'משלי',
          reference: 'משלי פרק כד, כו',
          segment: 30,
          bookId: 1,
        ),
      );

      expect((tab as TextBookTab).linkSelectedLine, 30);
    });

    testWidgets('תוצאה בשורה 0 בוחרת אותה', (tester) async {
      final book = TextBook(id: 1, title: 'בראשית');
      final tab = await _openResult(
        tester,
        library: _libraryWith([book]),
        history: [Bookmark(ref: 'בראשית', book: book, index: 40)],
        result: const DbReferenceResult(
          title: 'בראשית',
          reference: 'בראשית פרק א',
          segment: 0,
          bookId: 1,
        ),
      );

      expect((tab as TextBookTab).linkSelectedLine, 0);
    });

    testWidgets('תוצאת ספר בלבד אינה בוחרת דבר', (tester) async {
      final book = TextBook(id: 1, title: 'בראשית');
      final tab = await _openResult(
        tester,
        library: _libraryWith([book]),
        history: [Bookmark(ref: 'בראשית', book: book, index: 40)],
        result: const DbReferenceResult(
          title: 'בראשית',
          reference: 'בראשית',
          segment: 0,
          bookId: 1,
        ),
      );

      expect((tab as TextBookTab).index, 40);
      expect(tab.linkSelectedLine, isNull);
    });

    testWidgets('מפרש מהתפריט בוחר את קטע היעד שלו', (tester) async {
      final source = TextBook(id: 1, title: 'בראשית');
      final rashi = TextBook(id: 81, title: 'רש"י על בראשית');
      final tab = await _openResult(
        tester,
        library: _libraryWith([source, rashi]),
        result: const DbReferenceResult(
          title: 'בראשית',
          reference: 'בראשית פרק א',
          segment: 0,
          bookId: 1,
        ),
        commentator: const DbCommentatorEntry(
          title: 'רש"י על בראשית',
          bookId: 81,
          targetSegment: 5,
        ),
      );

      expect((tab as TextBookTab).linkSelectedLine, 5);
    });

    testWidgets('מפרש ללא יעד מוגדר אינו בוחר דבר', (tester) async {
      final source = TextBook(id: 1, title: 'בראשית');
      final rashi = TextBook(id: 81, title: 'רש"י על בראשית');
      final tab = await _openResult(
        tester,
        library: _libraryWith([source, rashi]),
        result: const DbReferenceResult(
          title: 'בראשית',
          reference: 'בראשית פרק א',
          segment: 0,
          bookId: 1,
        ),
        commentator: const DbCommentatorEntry(
          title: 'רש"י על בראשית',
          bookId: 81,
          targetSegment: null,
        ),
      );

      expect((tab as TextBookTab).linkSelectedLine, isNull);
    });
  });
}
