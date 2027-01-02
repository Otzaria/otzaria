import "dart:async";

import "package:flutter/services.dart";
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart'
    show SuperListView;
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_event.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/view/book_preview_panel.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/semantic_search/repository/semantic_search_repository.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/search_feedback/search_feedback_api.dart';
import 'package:otzaria/search_feedback/semantic_search_strings.dart';
import 'package:otzaria/semantic_search/bloc/semantic_results_bloc.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_result_item.dart';
import 'package:otzaria/semantic_search/view/widgets/semantic_result_card.dart';
import 'package:otzaria/semantic_search/services/semantic_dwell_binding.dart';
import 'package:otzaria/semantic_search/services/semantic_dwell_tracker.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/view/full_text_settings_widgets.dart';
import 'package:otzaria/search/view/search_results_layout.dart';
import 'package:otzaria/search/view/search_navigation_tree.dart';
import 'package:otzaria/search/utils/index_freshness_warner.dart';
import 'package:otzaria/semantic_search/view/semantic_search_results_screen.dart';
import 'package:otzaria/semantic_search/view/widgets/semantic_facet_filtering.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/semantic_search_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_types.dart'
    show SemanticResultSource, SemanticSearchResult, MergedSibling;
import 'package:otzaria/search/models/search_engine_types.dart'
    show TextStatus, ResultsOrder;

import '../test_helpers/memory_cache_provider.dart';
import 'semantic_test_support.dart' show FakeBackend, FakeSettingsStore;
import 'semantic_ui_test_support.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  final events = <SettingsEvent>[];

  @override
  void add(SettingsEvent event) => events.add(event);
}

class _MockLibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

class _MockNavigationBloc extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {}

class _RecordingTabsBloc extends Bloc<TabsEvent, TabsState>
    implements TabsBloc {
  _RecordingTabsBloc() : super(TabsState.initial()) {
    on<TabsEvent>((event, emit) {
      if (event is OpenOrFocusTab) opened.add(event);
    });
  }

  final List<OpenOrFocusTab> opened = [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PendingSnapshotSource extends FakeResultsSource {
  _PendingSnapshotSource() : super(items: [resultItem(1)]);

  final snapshot = Completer<SemanticEngineSnapshot>();

  @override
  Future<SemanticEngineSnapshot> engineSnapshot() => snapshot.future;
}

class _RecordingIndexingBloc extends Bloc<IndexingEvent, IndexingState>
    implements IndexingBloc {
  _RecordingIndexingBloc() : super(IndexingInitial()) {
    on<IndexingEvent>((event, emit) {
      if (event is DeferIndexing) deferred.add(event);
    });
  }

  final List<DeferIndexing> deferred = [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _WarnerProvider implements TantivyDataProvider {
  @override
  final indexedBooksAvailabilityChanges = ValueNotifier<int>(0);
  @override
  int indexedFilePathsGeneration = 0;

  @override
  final ValueNotifier<bool> isIndexing = ValueNotifier(false);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

SemanticResultItem _engineItem(
  int n,
  TextStatus textStatus, {
  SemanticResultSource source = SemanticResultSource.lexical,
  String snippetHtml = 'טקסט שהשתנה',
  bool isPdf = false,
}) => SemanticResultItem.fromEngine(
  SemanticSearchResult(
    title: 'ספר $n',
    reference: 'ספר $n, א',
    snippetHtml: snippetHtml,
    isHighlighted: textStatus == TextStatus.ok,
    id: BigInt.from(n),
    segment: BigInt.from(n),
    isPdf: isPdf,
    filePath: isPdf ? '/preview-test.pdf' : 'id:$n',
    mergedCount: 1,
    merged: const [],
    fusedScore: 0.01,
    source: source,
    needsHydration: false,
    textStatus: textStatus,
    matchedWindow: 0,
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  tearDown(SemanticDwellBinding.resetForTesting);

  setUp(() {
    final library = Library(categories: const []);
    for (var i = 1; i <= 35; i++) {
      library.books.add(TextBook(id: i, title: 'ספר $i'));
    }
    DataRepository.instance.library = Future.value(library);
  });

  Future<
    ({
      RecordingRecorder recorder,
      _RecordingTabsBloc tabs,
      SemanticSearchTab tab,
      FakeResultsSource source,
    })
  >
  pumpScreen(
    WidgetTester tester, {
    String query = 'כבוד אב',
    bool runOnFirstShow = true,
    bool preview = false,
    bool? replaceHolyNames,
    utils.HolyNameStyle? holyNameStyle,
    FakeResultsSource? injectedSource,
    SemanticQueryOptions? initialOptions,
    String? lockedBookFacet,
    Library? library,
    Stream<LibraryState> libraryStates = const Stream.empty(),
    double? paneWidth,
    Size screenSize = const Size(700, 900),
    ValueListenable<Size>? screenSizes,
    ValueListenable<double?>? paneWidths,
    bool platformSupported = true,
    IndexingBloc? indexingBloc,
    SemanticSearchRepository? semanticRepository,
    SettingsLanguage language = SettingsLanguage.hebrew,
  }) async {
    if (library != null) {
      DataRepository.instance.library = Future.value(library);
    }
    final recorder = RecordingRecorder();
    final items = [
      resultItem(1, source: SemanticResultSource.both),
      resultItem(2, source: SemanticResultSource.semantic, html: 'בלי סימון'),
      resultItem(3, source: SemanticResultSource.lexical),
      for (var i = 4; i <= 35; i++) resultItem(i),
    ];
    final source = injectedSource ?? FakeResultsSource(items: items);
    final tab = SemanticSearchTab(
      runOnFirstShow: runOnFirstShow,
      options: initialOptions ?? SemanticQueryOptions(query: query),
      lockedBookFacet: lockedBookFacet,
      createResultsBloc: (_) =>
          buildResultsBloc(source: source, recorder: recorder),
    );
    final settings = _MockSettingsBloc();
    whenListen(
      settings,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial().copyWith(
        searchShowPreview: preview,
        replaceHolyNames: replaceHolyNames,
        holyNameStyle: holyNameStyle,
      ),
    );
    final navigation = _MockNavigationBloc();
    whenListen(
      navigation,
      const Stream<NavigationState>.empty(),
      initialState: const NavigationState(currentScreen: Screen.search),
    );
    final tabs = _RecordingTabsBloc();
    final libraryBloc = _MockLibraryBloc();
    whenListen(
      libraryBloc,
      libraryStates,
      initialState: LibraryState(library: library),
    );
    addTearDown(() async {
      await libraryBloc.close();
      tab.dispose();
      await settings.close();
      await navigation.close();
      await tabs.close();
    });

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<TabsBloc>.value(value: tabs),
          BlocProvider<NavigationBloc>.value(value: navigation),
          BlocProvider<LibraryBloc>.value(value: libraryBloc),
          if (indexingBloc != null)
            BlocProvider<IndexingBloc>.value(value: indexingBloc),
        ],
        child: MaterialApp(
          builder: (context, child) =>
              SettingsTextScope(language: language, child: child!),
          home: ValueListenableBuilder<Size>(
            valueListenable: screenSizes ?? ValueNotifier(screenSize),
            builder: (context, screenSize, child) => MediaQuery(
              data: MediaQueryData(size: screenSize),
              child: child!,
            ),
            child: Align(
              child: ValueListenableBuilder<double?>(
                valueListenable: paneWidths ?? ValueNotifier(paneWidth),
                builder: (context, paneWidth, child) =>
                    SizedBox(width: paneWidth, child: child),
                child: SemanticSearchResultsScreen(
                  tab: tab,
                  platformSupported: platformSupported,
                  semanticRepository: semanticRepository,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    return (recorder: recorder, tabs: tabs, tab: tab, source: source);
  }

  testWidgets('ספירות החיפוש מתעדכנות כשהספר עובר קטגוריה בספרייה', (
    tester,
  ) async {
    Library libraryWithBook(String categoryPath) => Library(categories: [])
      ..books.add(TextBook(id: 1, title: 'ספר 1', categoryPath: categoryPath));

    final libraryStates = StreamController<LibraryState>();
    addTearDown(libraryStates.close);
    final harness = await pumpScreen(
      tester,
      library: libraryWithBook('/הלכה'),
      libraryStates: libraryStates.stream,
      injectedSource: FakeResultsSource(items: [resultItem(1)]),
    );
    final items = harness.tab.resultsBloc.state.items;
    Map<String, int> counts() => tester
        .widget<SemanticFacetFiltering>(
          find.byType(SemanticFacetFiltering, skipOffstage: false),
        )
        .facetCounts;

    expect(counts(), {'/': 1, '/הלכה': 1, '/הלכה/id:1': 1});

    libraryStates.add(LibraryState(library: libraryWithBook('/משנה')));
    await settle(tester);

    expect(harness.tab.resultsBloc.state.items, same(items));
    expect(counts(), {'/': 1, '/משנה': 1, '/משנה/id:1': 1});
  });

  testWidgets('תקרת המועמדים מוצגת גם במיון דורות בחלונית צרה', (tester) async {
    final source = FakeResultsSource(total: 3)..candidateWindowTruncated = true;
    final setup = await pumpScreen(
      tester,
      paneWidth: 360,
      injectedSource: source,
      initialOptions: const SemanticQueryOptions(
        query: 'הלכות שבת',
        order: ResultsOrder.generation,
      ),
    );
    final banner = find.byKey(
      const ValueKey('semantic-candidate-limit-banner'),
    );
    expect(banner, findsOneWidget);
    expect(find.textContaining('10,000'), findsOneWidget);
    expect(tester.getSize(banner).width, lessThanOrEqualTo(360));
    expect(tester.takeException(), isNull);

    source.candidateWindowTruncated = false;
    setup.tab.submit(setup.tab.options.copyWith(query: 'היקף מצומצם'));
    await settle(tester);
    expect(banner, findsNothing);
    expect(setup.tab.options.order, ResultsOrder.generation);
  });

  testWidgets('restart replaces the list and returns its scroll to zero', (
    tester,
  ) async {
    final source = FakeResultsSource(total: 100);
    final setup = await pumpScreen(tester, injectedSource: source);
    final list = find.byType(SuperListView);
    await tester.drag(list, const Offset(0, -2000));
    await settle(tester);
    final scroll = tester.state<ScrollableState>(
      find.descendant(of: list, matching: find.byType(Scrollable)).first,
    );
    expect(scroll.position.pixels, greaterThan(0));
    source.restartContinuation = true;
    final oldSearchId = setup.tab.resultsBloc.state.searchId;
    setup.tab.resultsBloc.add(const SemanticMoreResultsRequested());
    await settle(tester);
    expect(setup.tab.resultsBloc.state.searchId, greaterThan(oldSearchId));
    expect(setup.tab.resultsBloc.state.items, hasLength(30));
    expect(scroll.position.pixels, 0);
  });

  testWidgets('בזמן הטעינה מוצג השלב הנוכחי (issue #3825)', (tester) async {
    final source = FakeResultsSource(total: 3)
      ..prepareGate = Completer<void>()
      ..gate = Completer<void>();
    await pumpScreen(tester, injectedSource: source);
    final stage = find.byKey(const ValueKey('semantic-results-stage'));
    expect(tester.widget<LoadingIndicator>(stage).message, 'מכין את החיפוש...');

    source.prepareGate!.complete();
    await settle(tester);
    expect(tester.widget<LoadingIndicator>(stage).message, 'מחפש בספרייה...');

    source.gate!.complete();
    await settle(tester);
    expect(stage, findsNothing);
  });

  testWidgets('הכרטיסים מציגים את תווית המקור', (tester) async {
    await pumpScreen(tester);

    expect(find.text(kSemanticSourceBothLabel), findsWidgets);
    expect(find.text(kSemanticSourceSemanticLabel), findsOneWidget);
    expect(find.text(kSemanticSourceLexicalLabel), findsOneWidget);
  });

  testWidgets('חיפוש לפי עניין בלבד אינו מסמן כל כרטיס כהתאמה לפי עניין '
      '(issue #6608)', (tester) async {
    await pumpScreen(
      tester,
      initialOptions: const SemanticQueryOptions(
        query: 'כבוד אב',
        includeLexical: false,
      ),
      injectedSource: FakeResultsSource(
        items: [
          for (var i = 1; i <= 3; i++)
            resultItem(i, source: SemanticResultSource.semantic),
        ],
      ),
    );

    expect(find.byType(SemanticResultCard), findsNWidgets(3));
    expect(find.text(kSemanticSourceSemanticLabel), findsNothing);
  });

  testWidgets('כותרת הכרטיס מקבלת את הרוחב שהתווית לא תופסת, לא חצי שורה', (
    tester,
  ) async {
    // חלון רחב: התווית קצרה מחצי השורה, וזה המצב שבו חלוקה 50/50 קוטעת.
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpScreen(tester);

    final firstCard = find.byType(SemanticResultCard).first;
    final card = tester.widget<SemanticResultCard>(firstCard);
    final title = find.descendant(
      of: firstCard,
      matching: find.text(card.titleText),
    );
    final label = find.descendant(
      of: firstCard,
      matching: find.byType(SemanticSourceLabel),
    );
    final row = find.ancestor(of: title, matching: find.byType(Row)).first;

    final titleWidth = tester.getSize(title).width;
    final rowWidth = tester.getSize(row).width;
    final labelWidth = tester.getSize(label).width;

    expect(
      titleWidth,
      closeTo(rowWidth - labelWidth - AppTokens.spaceSM, 0.5),
      reason: 'הכותרת ממלאת את כל מה שנשאר בשורה, גם כשהתווית קצרה',
    );
  });

  testWidgets('תוצאה חכמה עבשָה מפעילה אזהרה בלי תווית התאמה (issue #3410)', (
    tester,
  ) async {
    final warner = IndexFreshnessWarner.instance;
    final provider = _WarnerProvider();
    final checkedBooks = <String>[];
    final notifications = <String>[];
    warner
      ..resetForTesting()
      ..providerResolver = (() => provider)
      ..debugIndexHash = ((_) async => BigInt.one)
      ..debugBookVerifier = (book, _) async {
        checkedBooks.add(book.title);
        return false;
      }
      ..debugNotifier = notifications.add;
    addTearDown(() {
      warner.resetForTesting();
      provider.isIndexing.dispose();
    });
    await pumpScreen(
      tester,
      injectedSource: FakeResultsSource(
        items: [
          _engineItem(1, TextStatus.stale),
          _engineItem(1, TextStatus.stale, snippetHtml: ''),
          _engineItem(2, TextStatus.ok),
        ],
      ),
    );
    expect(checkedBooks, ['ספר 1']);
    expect(notifications, [LibraryMessages.searchResultContentDrifted]);
    expect(find.text(kSemanticSourceLexicalLabel), findsOneWidget);
  });

  testWidgets('אימות תוצאה חכמה מוסר דריפט לאינדוקס גם מתוך בדיקה משותפת', (
    tester,
  ) async {
    final warner = IndexFreshnessWarner.instance;
    final provider = _WarnerProvider();
    final indexing = _RecordingIndexingBloc();
    final verifier = Completer<bool>();
    final checks = <String>[];
    warner
      ..resetForTesting()
      ..providerResolver = (() => provider)
      ..debugIndexHash = ((_) async => BigInt.one)
      ..debugNotifier = (_) {}
      ..debugBookVerifier = (book, _) {
        checks.add(book.title);
        return verifier.future;
      };
    addTearDown(() async {
      if (!verifier.isCompleted) verifier.complete(true);
      warner.resetForTesting();
      provider.isIndexing.dispose();
      await indexing.close();
    });
    final library = Library(categories: const [])
      ..books.add(TextBook(id: 1, title: 'ספר 1'));
    DataRepository.instance.library = Future.value(library);
    final existing = warner.warnIfContentDrifted(library.books.first);
    await pumpScreen(
      tester,
      indexingBloc: indexing,
      injectedSource: FakeResultsSource(
        items: [_engineItem(1, TextStatus.stale)],
      ),
    );
    expect(checks, ['ספר 1']);
    expect(indexing.deferred, isEmpty);
    verifier.complete(false);
    await settle(tester);
    await existing;
    expect(indexing.deferred, hasLength(1));
    expect(indexing.deferred.single.changedBooks.single.title, 'ספר 1');
    await warner.warnIfContentDrifted(
      library.books.first,
      indexingBloc: indexing,
    );
    expect(checks, ['ספר 1']);
    expect(indexing.deferred, hasLength(1));
  });

  test('קטע שהשתנה אינו נשלח להדגשה סמנטית (issue #3410)', () {
    expect(
      _engineItem(
        1,
        TextStatus.stale,
        source: SemanticResultSource.semantic,
      ).wantsPassageHighlight,
      isFalse,
    );
    expect(
      _engineItem(
        1,
        TextStatus.ok,
        source: SemanticResultSource.semantic,
      ).wantsPassageHighlight,
      isTrue,
    );
  });

  testWidgets('בדיקת טריות בעמוד הבא מחכה לקודמת, בלי לחסום תוצאות', (
    tester,
  ) async {
    final warner = IndexFreshnessWarner.instance;
    final provider = _WarnerProvider();
    final firstCheck = Completer<bool>();
    final checkedBooks = <String>[];
    warner
      ..resetForTesting()
      ..providerResolver = (() => provider)
      ..debugIndexHash = ((_) async => BigInt.one)
      ..debugBookVerifier = (book, _) {
        checkedBooks.add(book.title);
        return checkedBooks.length == 1
            ? firstCheck.future
            : Future.value(true);
      };
    addTearDown(() {
      if (!firstCheck.isCompleted) firstCheck.complete(true);
      warner.resetForTesting();
      provider.isIndexing.dispose();
    });
    final harness = await pumpScreen(
      tester,
      injectedSource: FakeResultsSource(
        items: [
          for (var n = 1; n <= 31; n++)
            _engineItem(
              n,
              n == 1 || n == 31 ? TextStatus.stale : TextStatus.ok,
            ),
        ],
      ),
    );
    expect(harness.tab.resultsBloc.state.items, hasLength(30));
    harness.tab.resultsBloc.add(const SemanticMoreResultsRequested());
    await settle(tester);
    expect(harness.tab.resultsBloc.state.items, hasLength(31));
    expect(checkedBooks, ['ספר 1']);
    firstCheck.complete(true);
    await settle(tester);
    expect(checkedBooks, ['ספר 1', 'ספר 31']);
  });

  testWidgets('כשל בפתרון ספר לבדיקת טריות אינו מפיל את מסך התוצאות', (
    tester,
  ) async {
    final previousLibrary = DataRepository.instance.library;
    final pendingLibrary = Completer<Library>();
    DataRepository.instance.library = pendingLibrary.future;
    addTearDown(() {
      if (!pendingLibrary.isCompleted) {
        pendingLibrary.complete(Library(categories: const []));
      }
      DataRepository.instance.library = previousLibrary;
    });
    final harness = await pumpScreen(
      tester,
      injectedSource: FakeResultsSource(
        items: [_engineItem(1, TextStatus.stale)],
      ),
    );
    pendingLibrary.completeError(StateError('library reload failed'));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(harness.tab.resultsBloc.state.status, SemanticResultsStatus.loaded);
    expect(find.byKey(const ValueKey('semantic-result-0')), findsOneWidget);
  });

  testWidgets('קטע לפי עניין מסומן ברקע בהיר, בלי הדגשה מודגשת', (
    tester,
  ) async {
    final items = [
      resultItem(1),
      resultItem(2, source: SemanticResultSource.semantic, html: 'בלי סימון'),
    ];
    final source = FakeResultsSource(items: items)
      ..highlighter = (items, _) async => markAll(items);
    await pumpScreen(tester, injectedSource: source);

    final card = tester.widget<SemanticResultCard>(
      find.byKey(const ValueKey('semantic-result-1')),
    );
    final spans = card.snippetSpans.whereType<TextSpan>().toList();
    final mark = spans.singleWhere((s) => s.text == 'הקטע הקרוב 2');
    final plain = spans.singleWhere((s) => s.text == 'לפני ');
    final context = tester.element(find.byType(SemanticResultCard).first);
    expect(
      mark.style?.backgroundColor,
      AppSurfaces.semanticPassageHighlight(Theme.of(context).colorScheme),
    );
    expect(mark.style?.fontWeight, plain.style?.fontWeight);
    expect(mark.style?.fontSize, plain.style?.fontSize);
    expect(mark.style?.color, plain.style?.color);
    // התאמה מילולית אינה מסומנת לפי עניין.
    expect(source.highlightCalls.single.items, [items[1]]);
  });

  testWidgets('סימון והצבעה בונים רק את הכרטיסים, לא את מסגרת המסך', (
    tester,
  ) async {
    final gate = Completer<void>();
    final items = [
      resultItem(1),
      resultItem(2, source: SemanticResultSource.semantic, html: 'בלי סימון'),
    ];
    final source = FakeResultsSource(items: items)
      ..highlighter = (items, _) async {
        await gate.future;
        return markAll(items);
      };
    await pumpScreen(tester, injectedSource: source);
    final layout = tester.widget(find.byType(SearchResultsLayout));

    gate.complete();
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('semantic-like-1')));
    await settle(tester);

    expect(
      identical(tester.widget(find.byType(SearchResultsLayout)), layout),
      isTrue,
    );
    final card = tester.widget<SemanticResultCard>(
      find.byKey(const ValueKey('semantic-result-1')),
    );
    expect(
      card.snippetSpans.whereType<TextSpan>().map((s) => s.text),
      contains('הקטע הקרוב 2'),
    );
    expect(
      tester
          .widget<SemanticResultCard>(
            find.byKey(const ValueKey('semantic-result-0')),
          )
          .vote,
      SearchFeedbackVote.like,
    );
  });

  test('מסגרת המסך נבנית מחדש על כל שינוי אחר', () {
    final base = SemanticResultsState(
      status: SemanticResultsStatus.loaded,
      items: [resultItem(1)],
    );
    expect(
      semanticLayoutNeedsRebuild(
        base,
        base.copyWith(
          passageHighlights: {0: '<mark>א</mark>'},
          votes: {0: SearchFeedbackVote.like},
        ),
      ),
      isFalse,
    );
    expect(
      semanticLayoutNeedsRebuild(
        base,
        base.copyWith(items: [resultItem(1), resultItem(2)]),
      ),
      isTrue,
    );
    expect(
      semanticLayoutNeedsRebuild(base, base.copyWith(isDebugPreview: true)),
      isTrue,
    );
    expect(
      semanticLayoutNeedsRebuild(
        base,
        base.copyWith(status: SemanticResultsStatus.loading),
      ),
      isTrue,
    );
  });

  testWidgets('העתקה מעתיקה את הקטע המוצג, גם כשהוא מסומן', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final items = [
      resultItem(1),
      resultItem(2, source: SemanticResultSource.semantic, html: 'בלי סימון'),
    ];
    final source = FakeResultsSource(items: items)
      ..highlighter = (items, _) async => markAll(items);
    await pumpScreen(tester, injectedSource: source);

    tester
        .widget<SemanticResultCard>(
          find.byKey(const ValueKey('semantic-result-1')),
        )
        .onCopy();
    await settle(tester);

    expect(copied, contains('לפני הקטע הקרוב 2 אחרי'));
    expect(copied, isNot(contains('בלי סימון')));
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('כרטיס חכם מציג ומעתיק תווית הערה עם התאמה בתוכה', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final source = FakeResultsSource(
      items: [
        resultItem(
          1,
          source: SemanticResultSource.lexical,
          html:
              'גוף <otzaria-note-marker>12</otzaria-note-marker> '
              '<otzaria-note><font>מפורשת</font></otzaria-note> סוף',
        ),
      ],
    );
    await pumpScreen(tester, injectedSource: source);
    final card = tester.widget<SemanticResultCard>(
      find.byKey(const ValueKey('semantic-result-0')),
    );
    final spans = card.snippetSpans.cast<TextSpan>();
    expect(spans.map((span) => span.text).join(), 'גוף 12 [הערה: מפורשת] סוף');
    final highlighted = spans.singleWhere(
      (span) => span.style?.fontWeight == FontWeight.bold,
    );
    expect(highlighted.text, 'מפורשת');
    expect(highlighted.style!.fontStyle, FontStyle.italic);
    card.onCopy();
    await settle(tester);
    expect(copied, 'גוף 12 [הערה: מפורשת] סוף');
    await tester.pump(const Duration(seconds: 7));
  });

  group('העתקה מחליפה שמות קודש לפי ההגדרה (issue #3954)', () {
    // השם בן ארבע האותיות נבנה מקודי תווים, כדי שלא ייכתב בקובץ.
    final name = String.fromCharCodes(const [0x05D9, 0x05D4, 0x05D5, 0x05D4]);
    final vocalized = String.fromCharCodes(const [
      0x05D9, 0x05B0, 0x05D4, 0x05D5, 0x05B8, 0x05D4, //
    ]);
    final split =
        '<font color="red">${name.substring(0, 2)}</font>${name.substring(2)}';

    for (final (style, expected) in <(utils.HolyNameStyle?, String)>[
      (null, name),
      (utils.HolyNameStyle.kufKuf, 'יקוק'),
      (utils.HolyNameStyle.hehApostrophe, "ה'"),
      (utils.HolyNameStyle.doubleYod, 'יי'),
      (utils.HolyNameStyle.daletDalet, 'ידוד'),
    ]) {
      testWidgets(style?.name ?? 'החלפה כבויה', (tester) async {
        final copied = <String?>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copied.add((call.arguments as Map)['text'] as String?);
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );
        final items = [
          resultItem(1, html: 'ברוך $name לעולם'),
          resultItem(2, html: 'ברוך $vocalized לעולם'),
          resultItem(3, html: 'ברוך $split לעולם'),
          resultItem(4, source: SemanticResultSource.semantic, html: 'בלי'),
        ];
        // הרביעי מוצג מהקטע שסומן לפי עניין, לא מהגזיר.
        final source = FakeResultsSource(items: items)
          ..highlighter = (items, _) async => markAll([
            for (final item in items)
              if (item.segment == 4) item,
          ], clause: name);
        await pumpScreen(
          tester,
          injectedSource: source,
          replaceHolyNames: style != null,
          holyNameStyle: style,
        );

        for (var index = 0; index < items.length; index++) {
          tester
              .widget<SemanticResultCard>(
                find.byKey(ValueKey('semantic-result-$index')),
              )
              .onCopy();
          await settle(tester);
        }

        expect(copied, hasLength(items.length));
        for (final text in copied) {
          final letters = utils.removeVolwels(text!);
          expect(letters, contains(expected));
          if (style != null) expect(letters, isNot(contains(name)));
        }
        await tester.pump(const Duration(seconds: 7));
      });
    }
  });

  for (final (language, likeLabel, dislikeLabel) in [
    (
      SettingsLanguage.hebrew,
      'תוצאה רלוונטית לשאלה',
      'תוצאה לא רלוונטית לשאלה.\nהעדפת תוצאה קדומה יותר אינה סיבה לסימון שלילי.',
    ),
    (
      SettingsLanguage.english,
      'Relevant to the query',
      'Not relevant to the query.\nPreferring an earlier result is not a reason for a negative vote.',
    ),
  ]) {
    testWidgets('משוב מציין רלוונטיות ולא העדפת מקור — ${language.code}', (
      tester,
    ) async {
      final harness = await pumpScreen(tester, language: language);
      final like = find.byKey(const ValueKey('semantic-like-1'));
      final dislike = find.byKey(const ValueKey('semantic-dislike-2'));

      expect(
        find.descendant(of: like, matching: find.byTooltip(likeLabel)),
        findsOneWidget,
      );
      final dislikeTooltip = find.descendant(
        of: dislike,
        matching: find.byTooltip(dislikeLabel),
      );
      expect(dislikeTooltip, findsOneWidget);
      await tester.longPress(dislike);
      await tester.pumpAndSettle();
      expect(find.text(dislikeLabel), findsOneWidget);
      expect(harness.recorder.votes, isEmpty);
      Tooltip.dismissAllToolTips();
      await tester.pumpAndSettle();

      await tester.tap(like);
      await settle(tester);
      await tester.tap(like);
      await settle(tester);
      await tester.tap(dislike);
      await settle(tester);

      expect(harness.recorder.votes.map((vote) => vote.vote), [
        SearchFeedbackVote.like,
        SearchFeedbackVote.cleared,
        SearchFeedbackVote.dislike,
      ]);
      expect(harness.recorder.votes.last.result.rank, 2);
    });
  }

  testWidgets(
    'פתיחה: התאמה לפי עניין בלבד מחפשת את המילים בספר, במקום התוצאה (issue #2508)',
    (tester) async {
      final harness = await pumpScreen(tester);

      await tester.tap(find.text('ספר 1, א'));
      await settle(tester);
      await tester.tap(find.text('ספר 2, א'));
      await settle(tester);

      final opened = harness.tabs.opened.map((e) => e.tab as TextBookTab);
      expect(opened.map((tab) => tab.searchText), ['כבוד אב', 'כבוד אב']);
      final semanticOnly = opened.last;
      expect(semanticOnly.index, 2);
      expect(semanticOnly.searchMode, SearchMode.fuzzy);
      expect(semanticOnly.searchDistance, kSmartSearchFuzzyMaxDistance);
      expect(semanticOnly.matchPolicy, SearchMatchPolicy.smart);
      // הקטע אינו התאמה מילולית; שורות התוצאה נקבעות בחיפוש בספר.
      expect(semanticOnly.initialSearchResultLines, isNull);
      expect(opened.first.initialSearchResultLines, {1});
      expect(harness.recorder.opens.map((open) => open.via), [
        SearchFeedbackOpenVia.click,
        SearchFeedbackOpenVia.click,
      ]);
      SemanticDwellBinding.resetForTesting();
    },
  );

  testWidgets('פתיחה: תוצאה מילולית מחפשת בספר במצב שבו נמצאה (issue #1874)', (
    tester,
  ) async {
    final harness = await pumpScreen(tester);

    await tester.tap(find.text('ספר 3, א'));
    await settle(tester);

    final opened = harness.tabs.opened.single.tab as TextBookTab;
    expect(opened.searchMode, SearchMode.fuzzy);
    expect(opened.searchDistance, kSmartSearchFuzzyMaxDistance);
    expect(opened.matchPolicy, SearchMatchPolicy.smart);
    SemanticDwellBinding.resetForTesting();
  });

  testWidgets('פתיחה ברקע ובאחים מעבירה את כוונת הציטוט', (tester) async {
    const query = '"ברא אלהים" ארץ';
    final harness = await pumpScreen(tester, query: query);
    final card = tester.widget<SemanticResultCard>(
      find.byKey(const ValueKey('semantic-result-2')),
    );
    card.onOpenInBackground();
    card.onOpenSiblingInBackground(
      MergedSibling(
        title: 'ספר 3',
        reference: 'ספר 3, א',
        id: BigInt.from(3),
        segment: BigInt.from(3),
        isPdf: false,
        filePath: 'id:3',
      ),
    );
    await settle(tester);
    expect(harness.tabs.opened, hasLength(2));
    for (final event in harness.tabs.opened) {
      final tab = event.tab as TextBookTab;
      expect(tab.searchText, query);
      expect(tab.matchPolicy, SearchMatchPolicy.smart);
      expect(event.inBackground, isTrue);
    }
    SemanticDwellBinding.resetForTesting();
  });

  testWidgets('התצוגה המקדימה ופתיחה ממנה שומרות כוונת ציטוט', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const query = '"ברא אלהים" ארץ';
    final harness = await pumpScreen(tester, query: query, preview: true);
    tester
        .widget<SemanticResultCard>(
          find.byKey(const ValueKey('semantic-result-2')),
        )
        .onTap();
    await settle(tester);
    final panel = tester.widget<BookPreviewPanel>(
      find.byType(BookPreviewPanel),
    );
    expect(panel.searchText, query);
    expect(panel.matchPolicy, SearchMatchPolicy.smart);
    panel.onOpenInReader!(0);
    await settle(tester);
    expect(
      (harness.tabs.opened.single.tab as TextBookTab).matchPolicy,
      SearchMatchPolicy.smart,
    );
    SemanticDwellBinding.resetForTesting();
  });

  testWidgets('תצוגה מקדימה של התאמה לפי עניין בלבד מדגישה את מילות החיפוש', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final harness = await pumpScreen(tester, preview: true);
    tester
        .widget<SemanticResultCard>(
          find.byKey(const ValueKey('semantic-result-1')),
        )
        .onTap();
    await settle(tester);
    final panel = tester.widget<BookPreviewPanel>(
      find.byType(BookPreviewPanel),
    );
    expect(panel.searchText, 'כבוד אב');
    expect(panel.initialTextIndex, 2);
    expect(panel.initialTextIsSearchResult, isFalse);
    panel.onOpenInReader!(0);
    await settle(tester);
    final opened = harness.tabs.opened.single.tab as TextBookTab;
    expect(opened.searchText, 'כבוד אב');
    expect(opened.initialSearchResultLines, isNull);
    SemanticDwellBinding.resetForTesting();
  });

  testWidgets('גלילה לסוף טוענת עמוד ורושמת results_shown עם ההיסט', (
    tester,
  ) async {
    final harness = await pumpScreen(tester);

    // גלילה לסוף הרשימה טוענת את העמוד הבא, כמו "טען תוצאות נוספות".
    for (var i = 0; i < 4; i++) {
      await tester.drag(find.byType(SuperListView), const Offset(0, -3000));
      await settle(tester);
    }

    expect(harness.recorder.shown.map((page) => page.offset), [0, 30]);
    expect(harness.recorder.searches, hasLength(1));
  });

  testWidgets('כרטיסייה משוחזרת אינה מחפשת ואינה רושמת עד לחיצה', (
    tester,
  ) async {
    final harness = await pumpScreen(tester, runOnFirstShow: false);

    expect(harness.recorder.total, 0);
    expect(find.text('ספר 1, א'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('semantic-results-rerun')));
    await settle(tester);

    expect(find.text('ספר 1, א'), findsOneWidget);
    expect(harness.recorder.searches, hasLength(1));
  });
  // issue #6080: אזור תוצאות צר במסך רחב (רשימת כרטיסיות וחלונית ניווט).
  Future<void> useWideScreen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  for (final width in const [220.0, 360.0]) {
    testWidgets(
      'אזור ברוחב $width במסך רחב: לחיצה מציגה תצוגה מקדימה צפה, ו-Escape חוזר לתוצאות (issue #6080)',
      (tester) async {
        await useWideScreen(tester);
        final harness = await pumpScreen(
          tester,
          preview: true,
          paneWidth: width,
          screenSize: const Size(1400, 900),
        );

        await tester.tap(find.text('ספר 1, א'));
        await settle(tester);

        expect(harness.tab.previewTarget.value, isNotNull);
        expect(harness.tabs.opened, isEmpty);
        expect(find.byType(BookPreviewPanel), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(tester);

        expect(harness.tab.previewTarget.value, isNull);
        expect(harness.tabs.opened, isEmpty);
        expect(
          find.descendant(
            of: find.byType(SemanticSearchResultsScreen),
            matching: find.byWidget(
              FocusManager.instance.primaryFocus!.context!.widget,
            ),
          ),
          findsWidgets,
          reason: 'הפוקוס נשאר בתוצאות',
        );
        SemanticDwellBinding.resetForTesting();
      },
    );
  }

  testWidgets(
    'אזור ברוחב 799 במסך רחב: לחיצה מציגה תצוגה מקדימה ולא פותחת ספר (issue #6080)',
    (tester) async {
      await useWideScreen(tester);
      final harness = await pumpScreen(
        tester,
        preview: true,
        paneWidth: 799,
        screenSize: const Size(1400, 900),
      );

      await tester.tap(find.text('ספר 1, א'));
      await settle(tester);

      expect(harness.tab.previewTarget.value, isNotNull);
      expect(harness.tabs.opened, isEmpty);
      expect(find.byType(BookPreviewPanel), findsOneWidget);
      SemanticDwellBinding.resetForTesting();
    },
  );

  // בטלפון (מסך צר מ-600, כמו בספרייה) לחיצה אחת ממשיכה לפתוח את הספר.
  for (final width in const [360.0, 599.0]) {
    testWidgets('במסך טלפון ברוחב $width לחיצה פותחת את הספר (issue #6080)', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final harness = await pumpScreen(
        tester,
        preview: true,
        screenSize: Size(width, 900),
      );

      await tester.tap(find.text('ספר 1, א'));
      await settle(tester);

      expect(harness.tabs.opened, hasLength(1));
      expect(harness.tab.previewTarget.value, isNull);
      expect(find.byType(BookPreviewPanel), findsNothing);
      expect(tester.takeException(), isNull);
      SemanticDwellBinding.resetForTesting();
    });
  }

  // Y-PLONI ב-#6727: Escape אינו סוגר אחרי שינוי רוחב מפריסה מוצמדת לשכבה.
  testWidgets(
    'תצוגה מוצמדת שהפכה לשכבה בצמצום: Escape סוגר וחוזר לתוצאות (issue #6080)',
    (tester) async {
      await useWideScreen(tester);
      final paneWidths = ValueNotifier<double?>(1200);
      addTearDown(paneWidths.dispose);
      final harness = await pumpScreen(
        tester,
        preview: true,
        paneWidths: paneWidths,
        screenSize: const Size(1400, 900),
      );
      await tester.tap(find.text('ספר 1, א'));
      await settle(tester);
      expect(harness.tab.previewTarget.value, isNotNull);
      // מוצמדת: התצוגה לצד התוצאות ואינה מכסה אותן.
      expect(
        tester
            .getRect(find.byType(BookPreviewPanel))
            .overlaps(tester.getRect(find.text('ספר 1, א'))),
        isFalse,
      );

      paneWidths.value = 360;
      await settle(tester);
      expect(harness.tab.previewTarget.value, isNotNull);
      expect(find.byType(BookPreviewPanel), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);

      expect(harness.tab.previewTarget.value, isNull);
      expect(harness.tabs.opened, isEmpty);
      final focused = FocusManager.instance.primaryFocus?.context?.widget;
      expect(focused, isNotNull);
      expect(
        find.descendant(
          of: find.byType(SemanticSearchResultsScreen),
          matching: find.byWidget(focused!),
        ),
        findsWidgets,
        reason: 'הפוקוס חוזר לתוצאות',
      );
      expect(
        find.descendant(
          of: find.byType(BookPreviewPanel),
          matching: find.byWidget(focused),
        ),
        findsNothing,
      );
      SemanticDwellBinding.resetForTesting();
    },
  );

  // Y-PLONI ב-#6727: בקשת איתור מושהית פותחת תצוגה אחרי שהרוחב ירד מתחת לסף
  // וחזר אליו.
  testWidgets(
    'בקשת תצוגה מושהית מתבטלת כשהמסך יורד מתחת ל-600 וחוזר (issue #6080)',
    (tester) async {
      await useWideScreen(tester);
      final screenSizes = ValueNotifier(const Size(1400, 900));
      addTearDown(screenSizes.dispose);
      final library = Library(categories: const [])
        ..books.add(TextBook(id: 1, title: 'ספר 1'));
      final harness = await pumpScreen(
        tester,
        preview: true,
        library: library,
        paneWidth: 799,
        screenSizes: screenSizes,
      );
      final pending = Completer<Library>();
      addTearDown(() {
        if (!pending.isCompleted) pending.complete(library);
      });
      DataRepository.instance.library = pending.future;

      await tester.tap(find.text('ספר 1, א'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(harness.tab.previewTarget.value, isNull);

      screenSizes.value = const Size(500, 900);
      await settle(tester);
      screenSizes.value = const Size(1400, 900);
      await settle(tester);

      pending.complete(library);
      await settle(tester);

      expect(
        harness.tab.previewTarget.value,
        isNull,
        reason: 'בקשה שהתחילה לפני מעבר הסף אינה פותחת תצוגה אחריו',
      );
      expect(find.byType(BookPreviewPanel), findsNothing);
      expect(harness.tabs.opened, isEmpty);
      SemanticDwellBinding.resetForTesting();
    },
  );

  testWidgets('תצוגה מקדימה מושהית מתבטלת כשהחיפוש מתחלף', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final oldItems = [resultItem(1), resultItem(2)];
    final source = FakeResultsSource(items: oldItems);
    final harness = await pumpScreen(
      tester,
      preview: true,
      injectedSource: source,
    );
    final pending = Completer<Library>();
    DataRepository.instance.library = pending.future;
    await tester.tap(find.text('ספר 1, א'));
    await tester.pump(const Duration(milliseconds: 350));
    oldItems[0] = resultItem(3);
    harness.tab.submit(const SemanticQueryOptions(query: 'שאילתה חדשה'));
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.query, 'שאילתה חדשה');
    expect(harness.tab.previewTarget.value, isNull);
    final library = Library(categories: const []);
    library.books.addAll([
      TextBook(id: 1, title: 'ספר 1'),
      TextBook(id: 3, title: 'ספר 3'),
    ]);
    pending.complete(library);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    expect(
      harness.tab.previewTarget.value,
      isNull,
      reason: 'A preview requested before the new search must be invalidated',
    );
    SemanticDwellBinding.resetForTesting();
  });

  for (final isPdf in [false, true]) {
    testWidgets('X סוגר תוצאה חכמה בלי לכבות תצוגה מקדימה (PDF: $isPdf)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final library = Library(categories: const [])
        ..books.add(
          isPdf
              ? PdfBook(title: 'ספר 1', path: '/preview-test.pdf')
              : TextBook(id: 1, title: 'ספר 1'),
        );
      final harness = await pumpScreen(
        tester,
        preview: true,
        library: library,
        injectedSource: FakeResultsSource(
          items: [_engineItem(1, TextStatus.ok, isPdf: isPdf)],
        ),
      );
      final settings =
          tester
                  .element(find.byType(SemanticSearchResultsScreen))
                  .read<SettingsBloc>()
              as _MockSettingsBloc;
      void openPreview() => tester
          .widget<SemanticResultCard>(
            find.byKey(const ValueKey('semantic-result-0')),
          )
          .onTap();

      openPreview();
      await settle(tester);
      expect(harness.tab.previewTarget.value?.isPdf, isPdf);
      await tester.tap(find.byTooltip('סגור תצוגה מקדימה'));
      await settle(tester);

      expect(harness.tab.previewTarget.value, isNull);
      expect(settings.state.searchShowPreview, isTrue);
      expect(settings.events, isEmpty);
      expect(harness.tabs.opened, isEmpty);

      openPreview();
      await settle(tester);
      expect(harness.tab.previewTarget.value?.isPdf, isPdf);
      expect(find.byTooltip('סגור תצוגה מקדימה'), findsOneWidget);
    });
  }

  testWidgets('X מבטל תצוגה מקדימה חכמה שעדיין ממתינה לפתרון הספר', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final library = Library(categories: const [])
      ..books.addAll([
        TextBook(id: 1, title: 'ספר 1'),
        TextBook(id: 2, title: 'ספר 2'),
      ]);
    final harness = await pumpScreen(
      tester,
      preview: true,
      library: library,
      injectedSource: FakeResultsSource(items: [resultItem(1), resultItem(2)]),
    );
    tester
        .widget<SemanticResultCard>(
          find.byKey(const ValueKey('semantic-result-0')),
        )
        .onTap();
    await settle(tester);
    final initialTarget = harness.tab.previewTarget.value;
    expect(initialTarget, isNotNull);
    final pending = Completer<Library>();
    addTearDown(() {
      if (!pending.isCompleted) pending.complete(library);
    });
    DataRepository.instance.library = pending.future;
    tester
        .widget<SemanticResultCard>(
          find.byKey(const ValueKey('semantic-result-1')),
        )
        .onTap();
    await tester.pump();
    expect(harness.tab.previewTarget.value, same(initialTarget));

    await tester.tap(find.byTooltip('סגור תצוגה מקדימה'));
    await tester.pump();
    pending.complete(library);
    await settle(tester);

    expect(harness.tab.previewTarget.value, isNull);
    expect(harness.recorder.opens, hasLength(1));
    expect(harness.tabs.opened, isEmpty);
  });

  testWidgets('לחיצה על תוצאה באמצע הרשימה משאירה אותה במקומה (issue #6716)', (
    tester,
  ) async {
    const height = 900.0;
    tester.view.physicalSize = const Size(1280, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    // קטע ארוך — ברוחב המצומצם שליד התצוגה המקדימה הכרטיס מתארך.
    final longHtml = List.filled(
      6,
      'ידע תדע כי גר יהיה זרעך בארץ לא להם ועבדום וענו אותם ארבע מאות שנה',
    ).join(' ');
    final library = Library(categories: const []);
    for (var i = 1; i <= 20; i++) {
      library.books.add(TextBook(id: i, title: 'ספר $i'));
    }
    final harness = await pumpScreen(
      tester,
      preview: true,
      library: library,
      injectedSource: FakeResultsSource(
        items: [for (var i = 1; i <= 20; i++) resultItem(i, html: longHtml)],
      ),
    );
    harness.tab.isLeftPaneOpen.value = false;
    await tester.pumpAndSettle();

    final title = find.text('ספר 7, א');
    final card = find.byKey(const ValueKey('semantic-result-6'));
    final list = tester.widget<SuperListView>(
      find.ancestor(
        of: find.byKey(const ValueKey('semantic-result-0')),
        matching: find.byType(SuperListView),
      ),
    );
    unawaited(list.listController!.jumpToIndex(6, offset: 220));
    await tester.pumpAndSettle();
    final before = tester.getRect(card);
    void expectInPlace() {
      expect(tester.getTopLeft(card).dy, closeTo(before.top, 2));
      expect(tester.getRect(title).bottom, lessThanOrEqualTo(height));
      expect(title.hitTestable(), findsOneWidget);
    }

    await tester.tap(title.hitTestable());
    await settle(tester);
    await tester.pumpAndSettle();
    expect(harness.tab.previewTarget.value?.filePath, 'id:7');
    expect(tester.getSize(card).width, lessThan(before.width));
    expect(tester.getSize(card).height, greaterThan(before.height));
    expectInPlace();

    final eye = find.byTooltip('הסתר תצוגה מקדימה');
    final settings =
        tester.element(eye).read<SettingsBloc>() as _MockSettingsBloc;
    await tester.tap(eye);
    await settle(tester);
    await tester.pumpAndSettle();
    expect(harness.tab.previewTarget.value, isNull);
    expect(settings.events, contains(const UpdateSearchShowPreview(false)));
    expect(tester.getSize(card).width, closeTo(before.width, 1));
    expectInPlace();
  });

  testWidgets('מעבר לספר אחר בזמן הכנת המשוב מסיים את העיון בספר שנפתח', (
    tester,
  ) async {
    final source = _PendingSnapshotSource();
    final harness = await pumpScreen(tester, injectedSource: source);
    final context = tester.element(find.byType(SemanticSearchResultsScreen));
    final tracker = SemanticDwellBinding.of(
      harness.tabs,
      context.read<NavigationBloc>(),
    ).tracker;
    final otherTab = Object();
    void observe(Object active, List<Object> open) {
      tracker.observe(
        SemanticDwellObservation(
          activePane: active,
          openPanes: open,
          showsTabs: true,
        ),
      );
    }

    observe(harness.tab, [harness.tab, otherTab]);
    await tester.tap(find.text('ספר 1, א'));
    await settle(tester);
    final opened = harness.tabs.opened.single.tab;
    observe(opened, [harness.tab, opened, otherTab]);
    observe(otherTab, [harness.tab, opened, otherTab]);
    expect(harness.recorder.opens, isEmpty);

    source.snapshot.complete(const SemanticEngineSnapshot(state: 'ready'));
    await settle(tester);

    expect(harness.recorder.opens, hasLength(1));
    expect(
      harness.recorder.dwells.map((dwell) => dwell.end),
      [SearchFeedbackDwellEnd.tabSwitched],
    );
  });

  testWidgets('פתיחה מושהית אינה מיוחסת לתוצאה מהחיפוש החדש', (tester) async {
    final items = [resultItem(1), resultItem(2)];
    final source = FakeResultsSource(items: items);
    final harness = await pumpScreen(tester, injectedSource: source);
    final pending = Completer<Library>();
    DataRepository.instance.library = pending.future;
    await tester.tap(find.text('ספר 1, א'));
    await tester.pump();
    items[0] = resultItem(3);
    harness.tab.submit(const SemanticQueryOptions(query: 'שאילתה חדשה'));
    await settle(tester);
    expect(harness.tab.resultsBloc.state.items.first.id, BigInt.from(3));
    final library = Library(categories: const []);
    for (var i = 1; i <= 3; i++) {
      library.books.add(TextBook(id: i, title: 'ספר $i'));
    }
    pending.complete(library);
    await settle(tester);
    expect((harness.tabs.opened.single.tab as TextBookTab).book.title, 'ספר 1');
    expect(harness.recorder.opens.single.result.title, 'ספר 1');
    SemanticDwellBinding.resetForTesting();
  });

  testWidgets('כשל עמוד נוסף מוצג ומאפשר ניסיון חוזר בלי בקשות אוטומטיות', (
    tester,
  ) async {
    final harness = await pumpScreen(tester);
    harness.source.error = StateError('injected page failure');
    for (var i = 0; i < 4; i++) {
      await tester.drag(find.byType(SuperListView), const Offset(0, -3000));
      await settle(tester);
    }
    expect(harness.tab.resultsBloc.state.message, isNotNull);
    expect(
      find.text(
        harness.tab.resultsBloc.state.message!.replaceAll(
          '{name}',
          kSemanticSearchModeName,
        ),
      ),
      findsWidgets,
      reason: 'A loaded list must show its subsequent page failure',
    );
    expect(harness.source.fetches, hasLength(2));
    harness.source.error = null;
    await tester.tap(find.byKey(const ValueKey('semantic-results-more')));
    await settle(tester);
    expect(harness.tab.resultsBloc.state.items, hasLength(35));
    expect(harness.tab.resultsBloc.state.message, isNull);
    expect(
      find.byKey(const ValueKey('semantic-results-page-error')),
      findsNothing,
    );
    expect(harness.source.fetches, hasLength(3));
    expect(harness.recorder.shown.map((page) => page.offset), [0, 30]);
  });
  testWidgets('רשימה גדולה בונה רק כרטיסים הנראים במסך', (tester) async {
    final harness = await pumpScreen(
      tester,
      injectedSource: FakeResultsSource(total: 10000),
    );
    expect(harness.tab.resultsBloc.state.items, hasLength(30));
    final rendered = find.byType(SemanticResultCard).evaluate().length;
    expect(rendered, inInclusiveRange(1, 29));
    expect(harness.source.fetches, hasLength(1));
  });

  testWidgets('חלונית desktop ברוחב 300 מציגה את הכרטיסים ללא גלישה', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final loader = FontLoader('Roboto')
      ..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'));
    await loader.load();
    await pumpScreen(tester, paneWidth: 300);
    expect(find.byType(SemanticResultCard), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('הסרגל מציג את מספר התוצאות שמוצגות כעת', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await pumpScreen(tester);
    expect(find.text('מוצגות כעת 30 תוצאות'), findsOneWidget);
    expect(
      tester.widget<SearchTermsDisplay>(find.byType(SearchTermsDisplay)).query,
      'כבוד אב',
    );
    expect(find.textContaining('כבוד', findRichText: true), findsWidgets);
    expect(find.byKey(const ValueKey('semantic-results-query')), findsNothing);
  });

  testWidgets('צמצום מהעץ מחפש בקטגוריה בלי לשנות את ההיקף השמור', (
    tester,
  ) async {
    final harness = await pumpScreen(tester);
    SemanticFacetFiltering tree() =>
        tester.widget(find.byType(SemanticFacetFiltering, skipOffstage: false));

    tree().onSetFacet('/הלכה/id:1');
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, ['/הלכה/id:1']);
    expect(harness.tab.options.facets, ['/']);
    expect(tree().selectedFacets, ['/הלכה/id:1']);

    tree().onToggleDimension('/era/ראשונים');
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, [
      '/era/ראשונים',
      '/הלכה/id:1',
    ]);

    tree().onClearAll();
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, ['/']);
    expect(harness.recorder.searches.last.query, 'כבוד אב');
  });

  testWidgets('נקה סינון מחזיר לכל הספרייה גם כשההיקף השמור מצומצם (#7174)', (
    tester,
  ) async {
    final harness = await pumpScreen(
      tester,
      initialOptions: const SemanticQueryOptions(
        query: 'כבוד אב',
        facets: ['/הלכה/id:1'],
      ),
    );
    SemanticFacetFiltering tree() =>
        tester.widget(find.byType(SemanticFacetFiltering, skipOffstage: false));
    expect(tree().selectedFacets, ['/הלכה/id:1']);

    tree().onClearAll();
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, ['/']);
    expect(tree().selectedFacets, ['/']);
    expect(harness.tab.options.facets, ['/הלכה/id:1']);
  });

  testWidgets('לחיצה על שורש העץ חוזרת להיקף השמור (#7174)', (
    tester,
  ) async {
    final harness = await pumpScreen(
      tester,
      initialOptions: const SemanticQueryOptions(
        query: 'כבוד אב',
        facets: ['/הלכה/id:1'],
      ),
    );
    SemanticFacetFiltering tree() =>
        tester.widget(find.byType(SemanticFacetFiltering, skipOffstage: false));

    tree().onSetFacet('/');
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, ['/הלכה/id:1']);
    expect(harness.tab.options.facets, ['/הלכה/id:1']);
  });

  testWidgets('ביטול הבחירה האחרונה חוזר להיקף השמור (#7174)', (tester) async {
    final harness = await pumpScreen(
      tester,
      initialOptions: const SemanticQueryOptions(
        query: 'כבוד אב',
        facets: ['/הלכה'],
      ),
    );
    SemanticFacetFiltering tree() =>
        tester.widget(find.byType(SemanticFacetFiltering, skipOffstage: false));

    tree().onSetFacet('/הלכה/id:1');
    await settle(tester);
    tree().onToggleFacet('/הלכה/id:1');
    await settle(tester);

    expect(harness.tab.resultsBloc.state.options!.facets, ['/הלכה']);
    expect(harness.tab.options.facets, ['/הלכה']);
  });

  testWidgets('צמצום לספר אישי נשמר בחיפוש משולב (issue #2538)', (
    tester,
  ) async {
    final harness = await pumpScreen(tester);
    SemanticFacetFiltering tree() =>
        tester.widget(find.byType(SemanticFacetFiltering, skipOffstage: false));
    tree().onSetFacet('/ספרים אישיים/uid:4');
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, [
      '/ספרים אישיים/uid:4',
    ]);
    expect(tree().selectedFacets, ['/ספרים אישיים/uid:4']);
    tree().onToggleDimension('/era/ראשונים');
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, [
      '/era/ראשונים',
      '/ספרים אישיים/uid:4',
    ]);
  });

  testWidgets('צמצום בחיפוש חכם בלבד ממתין לספרים המכוסים (issue #1963)', (
    tester,
  ) async {
    final personal = TextBook(id: 4, title: 'חידושים', source: BookSource.user);
    final uncovered = TextBook(id: 1, title: 'ספר 1');
    Category category(String title, Book book) => Category(
      title: title,
      description: '',
      shortDescription: '',
      order: 0,
      subCategories: const [],
      books: [book],
      parent: null,
    );
    final library = Library(
      categories: [
        category('ספרים אישיים', personal),
        category('הלכה', uncovered),
      ],
    );
    String facetOf(Book book) =>
        FacetHelper.buildBookFacet(FacetHelper.resolveCategoryPath(book), book);
    final repository = _LateCoverageRepository({'uid:4'});
    final harness = await pumpScreen(
      tester,
      library: library,
      initialOptions: const SemanticQueryOptions(
        query: 'כבוד אב',
        includeLexical: false,
      ),
      semanticRepository: repository,
    );
    SemanticFacetFiltering tree() =>
        tester.widget(find.byType(SemanticFacetFiltering, skipOffstage: false));

    tree().onSetFacet(facetOf(personal));
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, [facetOf(personal)]);

    tree().onSetFacet(facetOf(uncovered));
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, [facetOf(personal)]);

    final searchId = harness.tab.resultsBloc.state.searchId;
    repository.gate = Completer<void>();
    tree().onSetFacet('/הלכה');
    tree().onSetFacet('/ספרים אישיים');
    repository.gate!.complete();
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, ['/ספרים אישיים']);
    expect(harness.tab.resultsBloc.state.searchId, searchId + 1);

    repository.gate = Completer<void>();
    tree().onSetFacet(facetOf(personal));
    tree().onSetFacet('/');
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, ['/']);
    repository.gate!.complete();
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, ['/']);
  });

  testWidgets('קטגוריית אב וספר אחר אינם מרחיבים חיפוש מתוך ספר', (
    tester,
  ) async {
    const bookFacet = '/הלכה/id:1';
    final harness = await pumpScreen(
      tester,
      initialOptions: const SemanticQueryOptions(
        query: 'כבוד אב',
        facets: [bookFacet],
      ),
      lockedBookFacet: bookFacet,
    );
    SemanticFacetFiltering tree() =>
        tester.widget(find.byType(SemanticFacetFiltering, skipOffstage: false));

    tree().onSetFacet('/הלכה');
    tree().onToggleFacet('/הלכה/id:2');
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, [bookFacet]);

    tree().onToggleDimension('/era/ראשונים');
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, [
      '/era/ראשונים',
      bookFacet,
    ]);

    tree().onClearAll();
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.facets, [bookFacet]);
  });

  testWidgets('עץ חכם מסתיר חברי היקף בלי תוצאות (issue #2702)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await (FontLoader(
      'Roboto',
    )..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'))).load();
    final library = Library(
      categories: [
        Category(
          title: 'קבוצה',
          description: '',
          shortDescription: '',
          order: 0,
          subCategories: const [],
          books: [
            TextBook(id: 1, title: 'ספר 1', categoryPath: '/קבוצה'),
            TextBook(id: 2, title: 'ספר 2', categoryPath: '/קבוצה'),
          ],
          parent: null,
        ),
      ],
    );
    final harness = await pumpScreen(
      tester,
      library: library,
      injectedSource: FakeResultsSource(items: [resultItem(1)]),
      initialOptions: const SemanticQueryOptions(
        query: 'טקסט לחיפוש',
        facets: ['/קבוצה/id:1', '/קבוצה/id:2'],
      ),
    );
    harness.tab.isLeftPaneOpen.value = true;
    await settle(tester);
    final tree = find.byType(SearchNavigationTree);
    expect(
      find.descendant(of: tree, matching: find.text('ספר 1')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: tree, matching: find.text('ספר 2')),
      findsNothing,
    );

    final requests = harness.source.fetches.length;
    final items = harness.tab.resultsBloc.state.items;
    tester.widget<SearchNavigationTree>(tree).onToggleExpand('/קבוצה', true);
    await settle(tester);
    tester.widget<SearchNavigationTree>(tree).onToggleExpand('/קבוצה', false);
    await settle(tester);
    expect(harness.source.fetches, hasLength(requests));
    expect(harness.tab.resultsBloc.state.items, same(items));
  });

  testWidgets('כרטיסיית מחשב ששוחזרה במכשיר לא נתמך אינה מריצה חיפוש', (
    tester,
  ) async {
    final harness = await pumpScreen(tester, platformSupported: false);
    expect(find.byKey(const ValueKey('semantic-results-query')), findsNothing);
    expect(find.text('החיפוש אינו זמין כרגע'), findsOneWidget);
    expect(harness.source.fetches, isEmpty);
    expect(harness.recorder.total, 0);
  });

  group('מקלדת ברשימת התוצאות', () {
    /// הדירוג של הכרטיס שבפוקוס; null כשהפוקוס על הרשימה או על פקד בכרטיס.
    int? focusedRank() {
      final context = FocusManager.instance.primaryFocus?.context;
      if (context == null ||
          context.findAncestorWidgetOfExactType<IconButton>() != null) {
        return null;
      }
      return context.findAncestorWidgetOfExactType<SemanticResultCard>()?.rank;
    }

    Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await settle(tester);
    }

    Future<void> focusCard(WidgetTester tester, int rank) async {
      Focus.of(tester.element(find.text('ספר $rank, א'))).requestFocus();
      await tester.pump();
      expect(focusedRank(), rank);
    }

    void expectCardInView(WidgetTester tester, int rank) {
      final list = tester.getRect(find.byType(SuperListView));
      final title = tester.getRect(find.text('ספר $rank, א'));
      expect(title.top, greaterThanOrEqualTo(list.top), reason: 'ספר $rank');
      expect(title.bottom, lessThanOrEqualTo(list.bottom));
    }

    /// פוקוס ברשימה בלי לחיצה, כמו אחרי מעבר אל הכרטיסייה.
    Future<void> focusList(WidgetTester tester) async {
      Focus.of(tester.element(find.byType(SuperListView))).requestFocus();
      await tester.pump();
      expect(focusedRank(), isNull);
    }

    testWidgets('חיצים, Home ו-End מעבירים את הפוקוס בין תוצאות', (
      tester,
    ) async {
      final setup = await pumpScreen(tester);
      await focusList(tester);

      for (var rank = 1; rank <= 12; rank++) {
        await press(tester, LogicalKeyboardKey.arrowDown);
        expect(focusedRank(), rank);
        expectCardInView(tester, rank);
      }
      for (var rank = 11; rank >= 1; rank--) {
        await press(tester, LogicalKeyboardKey.arrowUp);
        expect(focusedRank(), rank);
        expectCardInView(tester, rank);
      }
      final loaded = setup.tab.resultsBloc.state.items.length;
      await press(tester, LogicalKeyboardKey.end);
      expect(focusedRank(), loaded);
      expectCardInView(tester, loaded);
      await press(tester, LogicalKeyboardKey.home);
      expect(focusedRank(), 1);
      expectCardInView(tester, 1);
      expect(setup.tab.previewTarget.value, isNull);
    });

    testWidgets('החזקת חץ ממשיכה לדפדף', (tester) async {
      await pumpScreen(tester);
      await focusCard(tester, 1);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      await settle(tester);
      expect(focusedRank(), 4);
    });

    testWidgets('PageDown ו-PageUp גוללים מסך', (tester) async {
      await pumpScreen(tester);
      await focusList(tester);
      final position = tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(SuperListView),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      await press(tester, LogicalKeyboardKey.pageDown);
      expect(position.pixels, closeTo(position.viewportDimension * 0.8, 1));
      await press(tester, LogicalKeyboardKey.pageUp);
      expect(position.pixels, 0);
    });

    testWidgets('חץ מטה בסוף הרשימה טוען תוצאות נוספות', (tester) async {
      final setup = await pumpScreen(tester);
      await focusCard(tester, 1);
      await press(tester, LogicalKeyboardKey.end);
      for (var i = 0; i < 8; i++) {
        await press(tester, LogicalKeyboardKey.arrowDown);
      }
      expect(setup.tab.resultsBloc.state.items, hasLength(35));
      expect(focusedRank(), 35);
      expectCardInView(tester, 35);
    });

    testWidgets('בלי תצוגה מקדימה Enter פותח את הספר, גם בלוח הספרות', (
      tester,
    ) async {
      final setup = await pumpScreen(tester);
      await focusCard(tester, 2);
      await press(tester, LogicalKeyboardKey.enter);
      expect(setup.tabs.opened, hasLength(1));
      await press(tester, LogicalKeyboardKey.numpadEnter);
      expect(setup.tabs.opened, hasLength(2));
      expect(
        setup.recorder.opens.map((open) => open.via),
        everyElement(SearchFeedbackOpenVia.keyboard),
      );
      SemanticDwellBinding.resetForTesting();
    });

    testWidgets('Enter מציג, חיצים מחליפים את התצוגה, ו-Enter נוסף פותח', (
      tester,
    ) async {
      await useWideScreen(tester);
      final setup = await pumpScreen(
        tester,
        preview: true,
        screenSize: const Size(1400, 900),
      );
      await focusCard(tester, 1);
      await press(tester, LogicalKeyboardKey.enter);
      expect(setup.tab.previewTarget.value?.segment, 1);
      expect(setup.tabs.opened, isEmpty);

      for (var i = 2; i <= 9; i++) {
        await press(tester, LogicalKeyboardKey.arrowDown);
        expect(setup.tab.previewTarget.value?.segment, i);
        expectCardInView(tester, i);
      }
      await press(tester, LogicalKeyboardKey.home);
      expect(setup.tab.previewTarget.value?.segment, 1);
      await press(tester, LogicalKeyboardKey.home);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(
        setup.tab.previewTarget.value?.segment,
        1,
        reason: 'בקצה הרשימה התצוגה אינה נסגרת',
      );

      await press(tester, LogicalKeyboardKey.numpadEnter);
      expect(setup.tabs.opened, hasLength(1));
      SemanticDwellBinding.resetForTesting();
    });

    testWidgets('תצוגה מקדימה שהתעכבה לא חוטפת פוקוס שעבר למקום אחר', (
      tester,
    ) async {
      await useWideScreen(tester);
      final library = Library(categories: const [])
        ..books.addAll([
          TextBook(id: 1, title: 'ספר 1'),
          TextBook(id: 2, title: 'ספר 2'),
        ]);
      final setup = await pumpScreen(
        tester,
        preview: true,
        library: library,
        screenSize: const Size(1400, 900),
        injectedSource: FakeResultsSource(
          items: [resultItem(1), resultItem(2)],
        ),
      );
      final pending = Completer<Library>();
      DataRepository.instance.library = pending.future;
      await focusCard(tester, 1);
      await press(tester, LogicalKeyboardKey.enter);
      expect(setup.tab.previewTarget.value, isNull);
      final field = tester
          .state<EditableTextState>(find.byType(EditableText).first)
          .widget
          .focusNode;
      field.requestFocus();
      await tester.pump();

      pending.complete(library);
      await settle(tester);
      expect(setup.tab.previewTarget.value?.segment, 1);
      expect(field.hasPrimaryFocus, isTrue);
    });

    testWidgets('Enter ורווח על כפתורי הכרטיס מפעילים את הכפתור', (
      tester,
    ) async {
      final setup = await pumpScreen(tester);
      for (final (key, vote) in [
        ('semantic-like-1', SearchFeedbackVote.like),
        ('semantic-dislike-1', SearchFeedbackVote.dislike),
      ]) {
        for (final trigger in [
          LogicalKeyboardKey.enter,
          LogicalKeyboardKey.numpadEnter,
          LogicalKeyboardKey.space,
        ]) {
          final button = find.descendant(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(Icon),
          );
          Focus.of(tester.element(button)).requestFocus();
          await tester.pump();
          final before = setup.tab.resultsBloc.state.votes[0];
          await press(tester, trigger);
          expect(
            setup.tab.resultsBloc.state.votes[0],
            before == vote ? isNull : vote,
          );
        }
      }
      expect(setup.tabs.opened, isEmpty);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedRank(), 2, reason: 'חץ מכפתור ממשיך לתוצאה הבאה');
    });

    for (final modifier in [
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.shiftLeft,
      LogicalKeyboardKey.altLeft,
      LogicalKeyboardKey.metaLeft,
    ]) {
      testWidgets('${modifier.keyLabel}: צירוף אינו מדפדף ואינו פותח', (
        tester,
      ) async {
        final setup = await pumpScreen(tester);
        await focusCard(tester, 2);
        await tester.sendKeyDownEvent(modifier);
        for (final key in [LogicalKeyboardKey.end, LogicalKeyboardKey.enter]) {
          await tester.sendKeyEvent(key);
        }
        await tester.sendKeyUpEvent(modifier);
        await settle(tester);
        expect(focusedRank(), 2);
        expect(setup.tabs.opened, isEmpty);
      });
    }
  });
}

/// מחכה לעבודה האסינכרונית האמיתית (פענוח הספר) ולפריימים שאחריה.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// מאגר שהספרים המכוסים בו לא חושבו עדיין, ונטענים רק לפי בקשה.
class _LateCoverageRepository extends SemanticSearchRepository {
  _LateCoverageRepository(this.covered)
    : super(
        backend: FakeBackend(),
        consent: () => FakeConsentStore(),
        settings: FakeSettingsStore(),
      );

  final Set<String> covered;
  Completer<void>? gate;

  @override
  Set<String>? get coveredBookFilePaths => null;

  @override
  Future<Set<String>?> loadCoveredBookFilePaths() async {
    await gate?.future;
    return covered;
  }
}
