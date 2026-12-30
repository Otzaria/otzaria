import 'dart:async';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_event.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart' hide UpdateSearchQuery;
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/view/tantivy_full_text_search.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/search/models/search_engine_types.dart'
    show SearchStreamUpdate;
import 'package:path/path.dart' as p;

import '../test_helpers/memory_cache_provider.dart';
import 'recording_search_engine.dart';

class _TabsBloc extends MockBloc<TabsEvent, TabsState> implements TabsBloc {}

class _NavigationBloc extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {}

class _IndexingBloc extends MockBloc<IndexingEvent, IndexingState>
    implements IndexingBloc {}

class _LibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

class _HistoryBloc extends MockBloc<HistoryEvent, HistoryState>
    implements HistoryBloc {}

class _EmptyBookIndex extends Fake implements TantivyDataProvider {
  @override
  final indexedBooksAvailabilityChanges = ValueNotifier<int>(0);
  @override
  final ValueNotifier<bool> isInitialized = ValueNotifier(true);
  @override
  final ValueNotifier<bool> indexResetFailed = ValueNotifier(false);
  @override
  final ValueNotifier<bool> isIndexingDeferred = ValueNotifier(false);
  @override
  final Set<String> indexedFilePaths = {};

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #countByBook) {
      return Future<Map<String, int>>.value(const {});
    }
    return super.noSuchMethod(invocation);
  }

  @override
  Future<void> dispose() async {
    isInitialized.dispose();
    indexResetFailed.dispose();
    isIndexingDeferred.dispose();
    indexedBooksAvailabilityChanges.dispose();
  }
}

class _CountingSearchRepository extends SearchRepository {
  _CountingSearchRepository({required super.engineProvider});

  int streamCalls = 0;

  @override
  Stream<SearchStreamUpdate> searchTextsStreamWithCounts(
    SearchEngineRequest request, {
    int chunkSize = 50,
  }) {
    streamCalls++;
    return super.searchTextsStreamWithCounts(request, chunkSize: chunkSize);
  }
}

class _ObservedSearchBloc extends SearchBloc {
  _ObservedSearchBloc({
    required super.initialConfiguration,
    required super.repository,
    required this.onClose,
  });

  final void Function(Future<void>) onClose;

  @override
  Future<void> close() {
    final pending = super.close();
    onClose(pending);
    return pending;
  }
}

void tracePersonalNotesHost(String milestone) {
  if (Platform.environment['ISSUE2167_TRACE_HOST'] == '1') {
    debugPrintSynchronously(
      'notes-host: ${DateTime.now().toUtc().toIso8601String()} $milestone',
    );
  }
}

Future<T> boundedPersonalNotesHostStep<T>(
  String label,
  Future<T> Function() action,
) async {
  tracePersonalNotesHost('$label:start');
  final completion = Completer<T>();
  // A real timer still reports the stalled step when FakeAsync is not pumped.
  final timer = Zone.root.createTimer(const Duration(seconds: 20), () {
    tracePersonalNotesHost('$label:timeout');
    if (!completion.isCompleted) {
      completion.completeError(TimeoutException('notes-host: $label'));
    }
  });
  try {
    unawaited(
      Future<T>.sync(action).then(
        (value) {
          if (!completion.isCompleted) completion.complete(value);
        },
        onError: (Object error, StackTrace stack) {
          if (!completion.isCompleted) {
            completion.completeError(error, stack);
          }
        },
      ),
    );
    final value = await completion.future;
    tracePersonalNotesHost('$label:done');
    return value;
  } finally {
    timer.cancel();
  }
}

Future<void> waitForPersonalNotesUi(
  WidgetTester tester,
  bool Function() ready, {
  String reason = 'Personal-notes search did not settle',
}) async {
  final watch = Stopwatch()..start();
  while (!ready()) {
    if (watch.elapsed > const Duration(seconds: 20)) fail(reason);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  await tester.pump();
}

Future<void> _drainPersonalNotesFuture<T>(
  WidgetTester tester,
  Future<T> pending,
) async {
  var done = false;
  Object? failure;
  StackTrace? failureStack;
  unawaited(
    pending.then<void>(
      (_) => done = true,
      onError: (Object error, StackTrace stack) {
        failure = error;
        failureStack = stack;
        done = true;
      },
    ),
  );
  await waitForPersonalNotesUi(tester, () => done);
  if (failure != null) Error.throwWithStackTrace(failure!, failureStack!);
}

PersonalNote searchFixtureNote(
  String id,
  String text, {
  String book = PersonalNote.generalBookId,
  int? line,
}) => PersonalNote(
  id: id,
  bookId: book,
  lineNumber: line,
  lastKnownLineNumber: line,
  status: line == null ? PersonalNoteStatus.book : PersonalNoteStatus.located,
  content: text,
  contentPlain: text,
  contentFormat: PersonalNoteContentFormat.plain,
  createdAt: DateTime.utc(2025),
  updatedAt: DateTime.utc(2026),
);

/// Uses the real global screen, SearchBloc and note database. Only the book
/// engine and window ownership blocs are isolated; no library indexing runs.
/// This host also compiles on the stage1 baseline for a genuine before image.
class PersonalNotesSearchHost {
  final database = PersonalNotesDatabase.instance;
  final engine = RecordingSearchEngine();
  final _index = _EmptyBookIndex();
  final boundaryKey = GlobalKey();
  late Directory root;
  late SearchBloc search;
  late SettingsBloc settings;
  late SearchingTab tab;
  late SettingsRepository settingsRepository;
  late _TabsBloc _tabs;
  late _NavigationBloc _navigation;
  late _IndexingBloc _indexing;
  late _LibraryBloc _library;
  late _HistoryBloc _history;
  late _CountingSearchRepository _books;
  bool _mounted = false;
  Future<void>? _searchClose;
  int _searchCloseCalls = 0;

  int get bookSearchCalls => _books.streamCalls;

  Future<void> initialize() async {
    tracePersonalNotesHost('initialize:start');
    // גם באנר האינדקס וספירות ה-facets פונים לספק הגלובלי.
    TantivyDataProvider.instance = _index;
    expect(
      AppPaths.debugProfileDataRootPath,
      startsWith(p.join(Directory.systemTemp.path, 'otzaria_test_data_')),
    );
    await database.close();
    await Settings.init(cacheProvider: MemoryCacheProvider());
    root = await Directory.systemTemp.createTemp('notes_full_search_');
    AppPaths.debugOverrideDataRootPath(root.path);
    final databases = p.join(root.path, 'databases');
    await Settings.setValue(SettingsRepository.keyDatabasesPath, databases);
    await Settings.setValue(
      SettingsRepository.keyLibraryPath,
      p.join(root.path, 'library'),
    );
    expect(await AppPaths.getDataRootPath(), root.path);
    expect(await AppPaths.getDatabasesPath(), databases);
    expect(
      await AppPaths.resolveNotesDbPath('personal_notes.db'),
      p.join(databases, 'personal_notes.db'),
    );
    await database.database;
    tracePersonalNotesHost('initialize:done');
  }

  Future<void> mount(
    WidgetTester tester, {
    double width = 1200,
    String palette = 'light',
    String initialQuery = '',
    SearchConfiguration configuration = const SearchConfiguration(),
  }) => boundedPersonalNotesHostStep(
    'mount',
    () => _mount(
      tester,
      width: width,
      palette: palette,
      initialQuery: initialQuery,
      configuration: configuration,
    ),
  );

  Future<void> _mount(
    WidgetTester tester, {
    required double width,
    required String palette,
    required String initialQuery,
    required SearchConfiguration configuration,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 900);
    settingsRepository = SettingsRepository();
    settings = SettingsBloc(repository: settingsRepository);
    _books = _CountingSearchRepository(engineProvider: () async => engine);
    search = _ObservedSearchBloc(
      initialConfiguration: configuration,
      repository: _books,
      onClose: (pending) {
        _searchClose = pending;
        _searchCloseCalls++;
      },
    );
    tab = SearchingTab('חיפוש', initialQuery, searchBloc: search);
    tab.isLeftPaneOpen.value = false;
    _tabs = _TabsBloc();
    _navigation = _NavigationBloc();
    _indexing = _IndexingBloc();
    _library = _LibraryBloc();
    _history = _HistoryBloc();
    final category = Category(
      title: 'מדף',
      description: '',
      shortDescription: '',
      order: 0,
      books: [],
      subCategories: [],
      parent: null,
    );
    final other = Category(
      title: 'מדף אחר',
      description: '',
      shortDescription: '',
      order: 1,
      books: [],
      subCategories: [],
      parent: null,
    );
    final library = Library(categories: [category, other]);
    category.parent = library;
    other.parent = library;
    category.books = [TextBook(title: 'ספר לימוד', category: category)];
    other.books = [TextBook(title: 'ספר אחר', category: other)];
    DataRepository.instance.library = Future.value(library);
    whenListen(
      _tabs,
      const Stream<TabsState>.empty(),
      initialState: TabsState(
        tabs: [tab],
        currentTabIndex: 0,
        rawActivePane: tab,
      ),
    );
    whenListen(
      _navigation,
      const Stream<NavigationState>.empty(),
      initialState: const NavigationState(currentScreen: Screen.search),
    );
    whenListen(
      _indexing,
      const Stream<IndexingState>.empty(),
      initialState: IndexingInitial(),
    );
    whenListen(
      _library,
      const Stream<LibraryState>.empty(),
      initialState: LibraryState(library: library),
    );
    whenListen(
      _history,
      const Stream<HistoryState>.empty(),
      initialState: HistoryLoaded([]),
    );
    final brightness = palette == 'dark' ? Brightness.dark : Brightness.light;
    final seed = palette == 'white'
        ? AppSeedColors.white
        : AppSeedColors.defaultLight;
    final scheme = AppThemeData.createColorScheme(seed, brightness);
    final variant = palette == 'white'
        ? AppThemeVariant.white
        : AppThemeVariant.standard;
    final compact = settings.state.compactMenuModeFor(
      isSmallWindow: width < 600,
    );
    final theme = brightness == Brightness.dark
        ? AppThemeData.dark(scheme, compactMenuMode: compact, variant: variant)
        : AppThemeData.light(
            scheme,
            compactMenuMode: compact,
            variant: variant,
          );
    _mounted = true;
    tracePersonalNotesHost('mount:pumpWidget:start');
    await tester.pumpWidget(
      RepositoryProvider<SettingsRepository>.value(
        value: settingsRepository,
        child: MultiBlocProvider(
          providers: [
            BlocProvider<SearchBloc>.value(value: search),
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<TabsBloc>.value(value: _tabs),
            BlocProvider<NavigationBloc>.value(value: _navigation),
            BlocProvider<IndexingBloc>.value(value: _indexing),
            BlocProvider<LibraryBloc>.value(value: _library),
            BlocProvider<HistoryBloc>.value(value: _history),
          ],
          child: MaterialApp(
            navigatorKey: navigatorKey,
            theme: theme,
            locale: const Locale('he', 'IL'),
            supportedLocales: const [Locale('he', 'IL')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            builder: (context, child) => Directionality(
              textDirection: TextDirection.rtl,
              child: MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(1.3)),
                child: child!,
              ),
            ),
            home: RepaintBoundary(
              key: boundaryKey,
              child: Scaffold(body: TantivyFullTextSearch(tab: tab)),
            ),
          ),
        ),
      ),
    );
    tracePersonalNotesHost('mount:pumpWidget:done');
    await tester.pump();
    tracePersonalNotesHost('mount:pump:done');
  }

  Future<void> applyQuery(WidgetTester tester, UpdateSearchQuery event) async {
    tab.queryController.text = event.query;
    search.add(event);
    await waitForPersonalNotesUi(
      tester,
      () =>
          search.state.searchQuery == event.query &&
          !search.state.isLoading &&
          engine.lastRequest?.query == event.query,
    );
  }

  Future<void> dispose(WidgetTester tester) => boundedPersonalNotesHostStep(
    'dispose',
    () => _dispose(tester),
  );

  Future<void> _dispose(WidgetTester tester) async {
    UiSnack.hide();
    if (_mounted) {
      tracePersonalNotesHost('dispose:unmount:start');
      await tester.pumpWidget(const SizedBox.shrink());
      tracePersonalNotesHost('dispose:unmount:done');
      tracePersonalNotesHost('dispose:database:start');
      await _drainPersonalNotesFuture(tester, database.close());
      tracePersonalNotesHost('dispose:database:done');
      tracePersonalNotesHost('dispose:tab:start');
      tab.dispose();
      tracePersonalNotesHost('dispose:search:start');
      expect(_searchCloseCalls, 1);
      expect(_searchClose, isNotNull);
      await _drainPersonalNotesFuture(tester, _searchClose!);
      expect(search.isClosed, isTrue);
      tracePersonalNotesHost('dispose:settings:start');
      await _drainPersonalNotesFuture(tester, settings.close());
      tracePersonalNotesHost('dispose:mocks:start');
      await _drainPersonalNotesFuture(tester, _tabs.close());
      await _drainPersonalNotesFuture(tester, _navigation.close());
      await _drainPersonalNotesFuture(tester, _indexing.close());
      await _drainPersonalNotesFuture(tester, _library.close());
      await _drainPersonalNotesFuture(tester, _history.close());
      tester.view.reset();
    } else {
      tracePersonalNotesHost('dispose:unmountedDatabase:start');
      await _drainPersonalNotesFuture(tester, database.close());
    }
    await _index.dispose();
    tracePersonalNotesHost('dispose:root:start');
    AppPaths.debugOverrideDataRootPath(null);
    await _drainPersonalNotesFuture(
      tester,
      Settings.setValue(SettingsRepository.keyDatabasesPath, ''),
    );
    await _drainPersonalNotesFuture(tester, root.delete(recursive: true));
    tracePersonalNotesHost('dispose:root:done');
  }
}
