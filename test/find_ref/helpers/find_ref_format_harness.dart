import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/cache_database_holder.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/find_ref/bloc/find_ref_bloc.dart';
import 'package:otzaria/find_ref/find_ref_preference_store.dart';
import 'package:otzaria/find_ref/repository/db_commentator_entry.dart';
import 'package:otzaria/find_ref/repository/db_reference_result.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/history_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/navigation_repository.dart';
import 'package:otzaria/navigation/side_panels/side_panels_controller.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/utils/file/page_converter.dart';
import 'package:provider/provider.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../support/golden_fonts.dart';
import '../../support/side_panel_harness.dart';
import '../../helpers/inline_worker_mutation.dart';

typedef FormatPair = ({TextBook text, PdfBook pdf, Category category});

FormatPair formatPair({
  String title = 'בראשית',
  int id = 101,
  BookSource source = BookSource.official,
  bool bavli = false,
}) {
  final category = Category(
    title: bavli ? 'תלמוד בבלי' : 'תנ"ך',
    description: '',
    shortDescription: '',
    order: 0,
    subCategories: [],
    books: [],
    parent: null,
  );
  final text = TextBook(
    id: id,
    title: title,
    category: category,
    categoryId: id,
    source: source,
  );
  final pdf = PdfBook(
    id: id + 1000,
    title: title,
    path: '/find-ref-format/${source.wireKey}/$title.pdf',
    category: category,
    source: source,
  );
  category.books.addAll([text, pdf]);
  return (text: text, pdf: pdf, category: category);
}

DbReferenceResult formatRef(
  FormatPair pair, {
  bool pdf = false,
  bool bookOnly = false,
  int? position,
}) => DbReferenceResult(
  title: pair.text.title,
  reference: bookOnly ? pair.text.title : '${pair.text.title} פרק ב',
  segment: position ?? (bookOnly ? (pdf ? 1 : 0) : (pdf ? 7 : 20)),
  bookId: pdf ? pair.pdf.id! : pair.text.id!,
  source: pair.text.source,
  isPdf: pdf,
  filePath: pdf ? pair.pdf.path : '',
  bookPath: pair.category.title,
);

const formatAnchors = <({int page, String ref})>[
  (page: 1, ref: 'פרק א'),
  (page: 7, ref: 'פרק ב'),
  (page: 12, ref: 'פרק ג'),
];

class CountingFormatLibrary extends Library {
  CountingFormatLibrary({required super.categories});
  int companionLookups = 0;
  int titleIndexBuilds = 0;
  int companionTreeScans = 0;

  @override
  List<Book> getCompanionBooks(
    Book book,
    Type companionType, {
    Map<String, List<Book>>? byTitle,
  }) {
    if (byTitle == null) companionTreeScans++;
    return super.getCompanionBooks(book, companionType, byTitle: byTitle);
  }

  @override
  Book? getUnambiguousCompanionBook(
    Book book,
    Type companionType, {
    Map<String, List<Book>>? byTitle,
  }) {
    companionLookups++;
    return super.getUnambiguousCompanionBook(
      book,
      companionType,
      byTitle: byTitle,
    );
  }

  @override
  Map<String, List<Book>> booksByNormalizedTitle() {
    titleIndexBuilds++;
    return super.booksByNormalizedTitle();
  }
}

class _TocProvider implements LibraryProvider {
  @override
  Future<List<TocEntry>?> getBookToc(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async => [
    TocEntry(text: 'פרק א', index: 0),
    TocEntry(text: 'פרק ב', index: 20),
    TocEntry(text: 'פרק ג', index: 40),
  ];

  @override
  String get providerId => 'find-ref-format-test';
  @override
  bool get isInitialized => true;
  @override
  Future<bool> hasBook(String title, int categoryId, String fileType) async =>
      true;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _References implements FindRefRepository {
  _References(this.results);
  final List<DbReferenceResult> results;

  @override
  bool get respectHiddenLibrary => false;
  @override
  Stream<void> get userBooksChanges => const Stream.empty();
  @override
  void cancelPendingSearch() {}
  @override
  Future<List<DbReferenceResult>> findRefs(
    String query, {
    bool includePersonalBooks = false,
    FindRefPreferences? preferences,
  }) async => results;
  @override
  Future<List<DbCommentatorEntry>> getCommentatorsForResult(
    DbReferenceResult ref,
  ) async => const [];
  @override
  Future<void> prewarmGlobalAltToc() async {}
  @override
  Future<void> prewarmDeathYears() async {}
  @override
  Future<void> recordFindRefOpen({
    required BookSource source,
    required int? bookId,
    required String title,
    bool isPdf = false,
    String filePath = '',
    DbReferenceResult? openedFrom,
    String? query,
  }) async {}
  @override
  void dispose() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TabsRepository implements TabsRepository {
  @override
  List<OpenedTab> loadTabs({bool newRuntime = false}) => [];
  @override
  Future<void> flushPendingWrites() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FormatTabsBloc extends TabsBloc {
  FormatTabsBloc() : super(repository: _TabsRepository());
  final opens = <OpenOrFocusTab>[];

  @override
  void add(TabsEvent event) {
    if (event is OpenOrFocusTab) opens.add(event);
  }
}

class _HistoryRepository extends HistoryRepository
    with InlineWorkerMutation<Bookmark> {
  _HistoryRepository(this.entries);
  final List<Bookmark> entries;
  @override
  Future<List<Bookmark>> load() async => entries;
  @override
  Future<List<Bookmark>> mutate(
    List<Bookmark> Function(List<Bookmark>) apply,
  ) async => apply(entries);
}

class _NavigationRepository implements NavigationRepository {
  @override
  Future<bool> checkLibraryIsEmpty() async => false;
  @override
  Future<void> refreshLibrary() async {}
}

class _NavigationBloc extends NavigationBloc {
  _NavigationBloc()
    : super(
        repository: _NavigationRepository(),
        tabsRepository: _TabsRepository(),
      );
  @override
  void add(NavigationEvent event) {}
}

void formatTestWidgets(
  String description,
  WidgetTesterCallback callback, {
  TestVariant<Object?> variant = const DefaultTestVariant(),
}) {
  testWidgets(description, (tester) async {
    // רישום בגוף הבדיקה, לפני כל פעולה שלה: גם כשל מוקדם או בדיקה ללא host
    // סוגרים פעם אחת, לאחר teardown של ה-host ולפני binding.postTest.
    addTearDown(_closeFormatCache);
    await callback(tester);
  }, variant: variant);
}

Future<void> setUpFormatTests() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  await loadGoldenFonts();
  final androidFamily = Typography.material2021(
    platform: TargetPlatform.android,
  ).black.bodyMedium!.fontFamily!;
  await (FontLoader(androidFamily)..addFont(
        rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'),
      ))
      .load();
}

Future<void> resetFormatTest() async {
  await Settings.init(cacheProvider: MemorySettingsCache());
  final previousLibrary = DataRepository.instance.cachedLibraryFutureForTesting;
  final previousRoot = AppPaths.cachedDataRootPath;
  final directory = await Directory.systemTemp.createTemp('find_ref_format_');
  AppPaths.debugOverrideDataRootPath(directory.path);
  pdfAnchorsReaderForTesting = (_) async => formatAnchors;
  addTearDown(() async {
    pdfAnchorsReaderForTesting = null;
    LibraryProviderManager.instance.resetForTesting();
    AppPaths.debugOverrideDataRootPath(previousRoot);
    if (previousLibrary == null) {
      DataRepository.instance.invalidateLibraryCache();
    } else {
      DataRepository.instance.library = previousLibrary;
    }
    await _deleteTempDirectory(directory);
  });
}

// On Windows the sqlite file can stay locked for a moment after close.
Future<void> _deleteTempDirectory(Directory directory) async {
  for (var attempt = 0; attempt < 5; attempt++) {
    try {
      await directory.delete(recursive: true);
      return;
    } on FileSystemException {
      if (attempt == 4) return;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}

Future<void> _closeFormatCache() async {
  final binding = TestWidgetsFlutterBinding.instance;
  if (!binding.inTest) {
    fail('FindRef format cache must close before binding.postTest');
  }
  await _drainFormatCleanup(CacheDatabaseHolder.instance.close());
}

Future<void> _drainFormatCleanup(Future<void> pending) async {
  // האתחול עשוי להתחיל בתוך FakeAsync; runAsync לבדו אינו מקדם את תורו.
  // מחכים לאותו close, כולל שגיאתו, ומקדמים גם IO אמיתי וגם את תור הבדיקה.
  final binding = TestWidgetsFlutterBinding.instance;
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
  final watch = Stopwatch()..start();
  while (!done) {
    if (watch.elapsed > const Duration(seconds: 20)) {
      fail('FindRef format cache close did not complete within 20 seconds');
    }
    await binding.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1)),
    );
    await binding.pump(const Duration(milliseconds: 20));
  }
  if (failure != null) {
    Error.throwWithStackTrace(failure!, failureStack!);
  }
}

const formatCaptureKey = ValueKey('find-ref-format-capture');

Future<FormatTabsBloc> showFormatResults(
  WidgetTester tester, {
  required List<DbReferenceResult> results,
  required Library library,
  List<Bookmark> history = const [],
  Size size = const Size(1200, 800),
  String appearance = 'light',
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  DataRepository.instance.library = Future.value(library);
  final provider = _TocProvider();
  LibraryProviderManager.instance.seedMappingsForTesting(
    mapping: {
      for (final book in library.getAllBooks().whereType<TextBook>())
        BookCompositeKey.fromBook(book)!: provider,
    },
    providers: [provider],
  );
  resetTestSidePanels();
  addTearDown(resetTestSidePanels);
  final focus = FocusRepository();
  focus.findRefSearchController.clear();
  final findRef = FindRefBloc(findRefRepository: _References(results));
  final tabs = FormatTabsBloc();
  final navigation = _NavigationBloc();
  late HistoryBloc historyBloc;
  await tester.runAsync(() async {
    historyBloc = HistoryBloc(_HistoryRepository(history));
    await historyBloc.stream.firstWhere(
      (state) => state.history.length == history.length,
    );
  });
  addTearDown(() async {
    UiSnack.hide();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await Future.wait([
        findRef.close(),
        tabs.close(),
        navigation.close(),
        historyBloc.close(),
      ]);
    });
    for (final event in tabs.opens) {
      event.tab.dispose();
    }
    focus.findRefSearchController.clear();
  });
  final scheme = AppThemeData.createColorScheme(
    appearance == 'white' ? AppSeedColors.white : AppSeedColors.blue,
    appearance == 'dark' ? Brightness.dark : Brightness.light,
  );
  final theme = appearance == 'dark'
      ? AppThemeData.dark(scheme, compactMenuMode: false)
      : AppThemeData.light(
          scheme,
          compactMenuMode: false,
          variant: appearance == 'white'
              ? AppThemeVariant.white
              : AppThemeVariant.standard,
        );
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<FocusRepository>.value(value: focus),
        BlocProvider<FindRefBloc>.value(value: findRef),
        BlocProvider<TabsBloc>.value(value: tabs),
        BlocProvider<NavigationBloc>.value(value: navigation),
        BlocProvider<HistoryBloc>.value(value: historyBloc),
      ],
      child: MaterialApp(
        navigatorKey: AppWindowKeys.current.navigator,
        locale: const Locale('he', 'IL'),
        supportedLocales: const [Locale('he', 'IL')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: theme,
        builder: (context, child) => RepaintBoundary(
          key: formatCaptureKey,
          child: MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
        ),
        home: SidePanelTestArea(
          child: TextButton(
            onPressed: () => testSidePanels.open(SidePanel.findRef),
            child: const Text('פתח איתור'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('פתח איתור'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField), 'בר');
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
  return tabs;
}

Future<void> pumpFormatUntil(WidgetTester tester, bool Function() done) async {
  // הגבול בזמן אמת ולא במספר סבבים: במעבד עמוס 100 סבבים (כשנייה) לא הספיקו.
  final waited = Stopwatch()..start();
  while (!done() && waited.elapsed < const Duration(seconds: 20)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue, reason: 'הפעולה לא הסתיימה בגבול ההמתנה');
}
