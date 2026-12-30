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

part 'semantic_results_display_cases.dart';
part 'semantic_results_open_cases.dart';
part 'semantic_results_preview_cases.dart';
part 'semantic_results_scope_cases.dart';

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

Future<
  ({
    RecordingRecorder recorder,
    _RecordingTabsBloc tabs,
    SemanticSearchTab tab,
    FakeResultsSource source,
  })
>
_pumpScreen(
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

// issue #6080: אזור תוצאות צר במסך רחב (רשימת כרטיסיות וחלונית ניווט).
Future<void> useWideScreen(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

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

  _displayTests();

  _openResultTests();

  _previewPaneTests();

  _scopeFilterTests();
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
