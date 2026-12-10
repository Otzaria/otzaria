import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart' show when;
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/printing/view/printing_screen.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/utils/search_results_print_builder.dart';
import 'package:otzaria/search/view/search_results_export.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_engine_exports.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdfrx/pdfrx.dart';
// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../helpers/printing_raster_idle.dart';
import '../test_helpers/capture_file_saves.dart';
import '../test_helpers/memory_cache_provider.dart';
import 'search_results_export_test_support.dart';

void main() {
  final originalPdfiumPath = Pdfrx.pdfiumModulePath;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  late Directory printTemp;
  setUpAll(() async {
    printTemp = await Directory.systemTemp.createTemp('otzaria_search_print_');
    final module = Platform.isWindows
        ? 'pdfium.dll'
        : Platform.isMacOS
        ? 'libpdfium_dart.dylib'
        : 'libpdfium.so';
    Pdfrx.pdfiumModulePath = File(
      'build/native_assets/${Platform.operatingSystem}/$module',
    ).absolute.path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, (_) async => printTemp.path);
  });
  tearDownAll(() async {
    Pdfrx.pdfiumModulePath = originalPdfiumPath;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, null);
    if (await printTemp.exists()) await printTemp.delete(recursive: true);
  });

  setUp(() async {
    expect(AppPaths.debugProfileDataRootPath, contains('otzaria_test_data_'));
    await Settings.init(cacheProvider: MemoryCacheProvider());
    FileSystemData.instance = _FileSystem();
    DataRepository.instance.library = Future.value(
      Library(categories: [])
        ..books.addAll([
          for (var i = 1; i <= 3; i++)
            TextBook(id: i, title: 'ספר $i', source: BookSource.user),
        ]),
    );
  });

  tearDown(() {
    DataRepository.instance.invalidateLibraryCache();
    BookProtectionRepository.instance.debugReset();
  });

  Future<ExportTestRepository> open(
    WidgetTester tester, {
    double width = 1200,
    double height = 800,
    double textScale = 1.3,
    List<SearchResult>? sourceResults,
    List<Book>? books,
    Map<int, int> levels = const {},
    List<Book> offTreeBooks = const [],
    Stream<TabsState> tabChanges = const Stream.empty(),
  }) async {
    final results =
        sourceResults ??
        [
          for (var i = 1; i <= 3; i++) exportResult(i, filePath: 'uid:$i'),
        ];
    final repository = ExportTestRepository(
      (request) async => results
          .skip(request.offset)
          .take(request.limit)
          .toList(growable: false),
    );
    final search = (await tester.runAsync(() async {
      if (books != null) {
        DataRepository.instance.library = Future.value(
          Library(categories: [])
            ..books.addAll(books)
            ..offTreeBooks = offTreeBooks,
        );
        BookProtectionRepository.instance.debugRepositoryFor = (_) async =>
            _ProtectionRepository([...books, ...offTreeBooks], levels);
      }
      final search = SearchBloc(
        repository: repository,
        initialConfiguration: const SearchConfiguration(numResults: 1),
      );
      search.add(UpdateSearchQuery('תוכן'));
      await _until(() => repository.streams.isNotEmpty);
      repository.streams.single.add(
        SearchSnapshotUpdate(
          'print-action-snapshot',
          SearchStreamUpdate(
            totalCount: results.length,
            results: [results.first],
            truncated: false,
          ),
        ),
      );
      await repository.streams.single.close();
      await _until(() => search.canExportResults);
      expect(search.state.totalResults, results.length);
      for (final result in results) {
        final resolved = await search.resolveBookForIndexedPath(
          result.filePath,
          indexedTitle: result.title,
        );
        expect(resolved.book?.title, result.title);
      }
      return search;
    }))!;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await drainPrintingRasterQueue(tester);
      await tester.runAsync(() async {
        final closing = search.close();
        for (final stream in repository.streams) {
          await stream.close();
        }
        await closing;
      });
    });

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, height);
    addTearDown(tester.view.reset);
    final settings = _SettingsBloc();
    whenListen(
      settings,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial(),
    );
    addTearDown(settings.close);
    final tab = SearchingTab('חיפוש', '', searchBloc: search);
    final tabs = _TabsBloc();
    whenListen(
      tabs,
      tabChanges,
      initialState: TabsState(tabs: [tab], currentTabIndex: 0),
    );
    when(() => tabs.isClosed).thenReturn(false);
    addTearDown(tabs.close);
    await tester.pumpWidget(
      RepositoryProvider<SettingsRepository>.value(
        value: _SettingsRepository(),
        child: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<TabsBloc>.value(value: tabs),
          ],
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(textScale),
              ),
              child: SettingsTextScope(
                language: SettingsLanguage.hebrew,
                child: Directionality(
                  textDirection: TextDirection.rtl,
                  child: child!,
                ),
              ),
            ),
            home: Scaffold(
              body: LayoutBuilder(
                builder: (_, constraints) => Center(
                  child: SearchResultsExportAction(
                    key: ValueKey(constraints.maxWidth < 600),
                    tab: tab,
                    compact: constraints.maxWidth < 600,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(SearchResultsExportAction));
    await tester.pumpAndSettle();
    expect(repository.pages, isEmpty);
    return repository;
  }

  for (final width in [360.0, 1200.0]) {
    testWidgets('הדפסה אוספת גם תוצאות שאינן בעמוד המוצג ברוחב $width', (
      tester,
    ) async {
      final repository = await open(tester, width: width);
      expect(find.text('הדפסה'), findsOneWidget);
      await tester.tap(find.text('הדפסה'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('אסוף תוצאות'));
      await _pumpUntil(
        tester,
        () => find.text('פתח מסך הדפסה').evaluate().isNotEmpty,
      );
      expect(find.text('נאספו 3 מתוך 3 תוצאות'), findsOneWidget);
      expect(repository.pages.single.expectedSnapshot, 'print-action-snapshot');
      expect(repository.pages.single.grouping, isNull);
      expect(find.text('שמור TXT'), findsNothing);
      expect(find.text('העתק תוצאות'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('מסלול ההעתקה הקיים אוסף את כל התוצאות כברירת מחדל', (
    tester,
  ) async {
    final repository = await open(tester);
    expect(find.text('העתק ושמור'), findsOneWidget);
    await tester.tap(find.text('אסוף תוצאות'));
    await _pumpUntil(
      tester,
      () => find.text('העתק תוצאות').evaluate().isNotEmpty,
    );
    expect(find.text('נאספו 3 מתוך 3 תוצאות'), findsOneWidget);
    expect(find.text('שמור TXT'), findsOneWidget);
    expect(repository.pages, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  Future<PrintingScreen> collectAndOpenPrint(
    WidgetTester tester, {
    bool partial = false,
  }) async {
    await tester.tap(find.text('הדפסה'));
    await tester.pump();
    await tester.tap(find.text('אסוף תוצאות'));
    final label = partial ? 'פתח פלט חלקי להדפסה' : 'פתח מסך הדפסה';
    await _pumpUntil(tester, () => find.text(label).evaluate().isNotEmpty);
    await tester.tap(find.text(label));
    await _pumpUntil(
      tester,
      () => find.byType(PrintingScreen).evaluate().isNotEmpty,
    );
    await tester.pump(const Duration(milliseconds: 400));
    return tester.widget<PrintingScreen>(find.byType(PrintingScreen));
  }

  testWidgets('שינוי רוחב שומר בעלות והחלפת טאב סוגרת את מסך ההדפסה', (
    tester,
  ) async {
    final tabChanges = StreamController<TabsState>.broadcast();
    addTearDown(tabChanges.close);
    await open(
      tester,
      width: 1600,
      height: 1200,
      textScale: 0.5,
      tabChanges: tabChanges.stream,
    );
    tester.view.physicalSize = const Size(360, 800);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey(true), skipOffstage: false),
      findsOneWidget,
    );
    tester.view.physicalSize = const Size(1600, 1200);
    await tester.pumpAndSettle();
    await collectAndOpenPrint(tester);

    tabChanges.add(TabsState.initial());
    await tester.pumpAndSettle();
    expect(find.byType(PrintingScreen), findsNothing);
    final action = tester.widget<ActionButton>(
      find.widgetWithText(ActionButton, 'פתח מסך הדפסה'),
    );
    expect(action.onPressed, isNotNull);
    action.onPressed!.call();
    await tester.pump();
    expect(find.byType(PrintingScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('רמה 0 פותחת PDF אמיתי ו־Word עם השאילתה וכל המקורות', (
    tester,
  ) async {
    final picker = _Picker();
    captureFileSaves(picker, (bytes) => picker.bytes = bytes);
    await Settings.setValue<int>('key-print-destination', 1);
    await open(tester, width: 1600, height: 1200, textScale: 0.5);
    final screen = await collectAndOpenPrint(tester);
    expect(_destinationLabels(tester), ['הדפס', 'שמור ל-PDF', 'שמור ל-Word']);
    expect(screen.protection!.effectiveLevel, 0);
    final pdf = await _readPrintPdf(tester);
    for (final text in [
      'שאילתה',
      'תוכן 1',
      'תוכן 2',
      'תוכן 3',
      'ספר 1',
      'סימן 3',
    ]) {
      expect(pdf.text, contains(text));
    }
    await tester.tap(find.text('שמירה'));
    await _pumpUntil(tester, () => picker.bytes != null);
    final archive = ZipDecoder().decodeBytes(picker.bytes!);
    final xml = utf8.decode(
      archive.findFile('word/document.xml')!.content as List<int>,
    );
    expect(xml, contains('תוכן 3'));
    expect(xml, contains('ספר 1'));
    expect(xml, contains('שאילתה'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('רמה 1 מאומתת לפי הספר ומציעה PDF והדפסה בלבד', (tester) async {
    await Settings.setValue<int>('key-print-destination', 1);
    await open(
      tester,
      width: 1600,
      height: 1200,
      textScale: 0.5,
      books: [TextBook(id: 1, title: 'ספר מוגן')],
      levels: {1: 1},
      sourceResults: List.generate(
        3,
        (index) => _bookResult(index, 'ראשוןלהדפסה'),
      ),
    );
    final screen = await collectAndOpenPrint(tester);
    expect(screen.protection!.effectiveLevel, 1);
    expect(_destinationLabels(tester), ['הדפס', 'שמור ל-PDF']);
    final pdf = await _readPrintPdf(tester);
    expect(pdf.text, contains('ראשוןלהדפסה'));
    expect(pdf.text, contains('ספר מוגן'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('רמה 2 מדפיסה 40 קטעים ומסמנת פלט חלקי בתוך ה־PDF', (
    tester,
  ) async {
    await Settings.setValue<int>('key-print-destination', 1);
    await open(
      tester,
      width: 1600,
      height: 1200,
      textScale: 0.5,
      books: [TextBook(id: 1, title: 'ספר מוגן')],
      levels: {1: 2},
      sourceResults: List.generate(
        42,
        (index) => _bookResult(
          index,
          index == 39
              ? 'הכלולבסוף'
              : index >= 40
              ? 'הקטעשהושמט'
              : 'תוכן מקור',
        ),
      ),
    );
    final screen = await collectAndOpenPrint(tester, partial: true);
    expect(screen.protection!.effectiveLevel, 2);
    expect(_destinationLabels(tester), ['הדפס']);
    expect(
      screen.prebuiltBlocks!.where((block) => block.text == 'הכלולבסוף'),
      hasLength(1),
    );
    final pdf = await _readPrintPdf(tester);
    expect(pdf.text, contains('הכלולבסוף'));
    expect(pdf.text, isNot(contains('הקטעשהושמט')));
    expect(pdf.text, contains('פלט חלקי'));
    expect(pdf.text, contains('מגבלת ההדפסה'));
    await tester.tap(find.text('ביטול'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(PrintingScreen), findsNothing);
    expect(find.text('נאספו 40 מתוך 42 תוצאות'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('גרסה חלופית בשם זהה שומרת את הגנת מזהה הספר שלה', (
    tester,
  ) async {
    await open(
      tester,
      width: 1600,
      height: 1200,
      textScale: 0.5,
      books: [TextBook(id: 1, title: 'ספר מוגן')],
      offTreeBooks: [
        TextBook(id: 2, title: 'ספר מוגן', versionTitle: 'alternate'),
      ],
      levels: {2: 2},
      sourceResults: [
        _bookResult(0, 'מתוך הגרסה המוגנת', filePath: 'id:2'),
      ],
    );
    final screen = await collectAndOpenPrint(tester);
    expect(screen.protection!.effectiveLevel, 2);
    expect(_destinationLabels(tester), ['הדפס']);
    expect(screen.prebuiltBlocks!.last.text, 'מתוך הגרסה המוגנת');
  });

  testWidgets('כשל בקריאת מדיניות לא מציע פתיחה של מסמך ריק', (tester) async {
    await open(
      tester,
      books: [TextBook(id: 1, title: 'ספר מוגן')],
      sourceResults: [_bookResult(0, 'לא ייצא')],
    );
    BookProtectionRepository.instance.debugRepositoryFor = (_) async =>
        throw StateError('policy unavailable');
    await tester.tap(find.text('הדפסה'));
    await tester.pump();
    await tester.tap(find.text('אסוף תוצאות'));
    await _pumpUntil(
      tester,
      () => find.text('פתח פלט חלקי להדפסה').evaluate().isNotEmpty,
    );
    final action = tester.widget<ActionButton>(
      find.widgetWithText(ActionButton, 'פתח פלט חלקי להדפסה'),
    );
    expect(action.onPressed, isNull);
    expect(find.text('נאספו 0 מתוך 1 תוצאות'), findsOneWidget);
    expect(find.byType(PrintingScreen), findsNothing);
  });

  testWidgets('PDF סמוך לתקרת הקלט נוצר עם כותרות ובלי המופע החורג', (
    tester,
  ) async {
    final text = List.filled(45, 'שלום עולם תוכן לבדיקה ').join();
    await open(
      tester,
      width: 1600,
      height: 1200,
      textScale: 0.5,
      books: [TextBook(id: 1, title: 'ספר מוגן')],
      sourceResults: List.generate(
        400,
        (index) => _bookResult(index, '$text סיום$index'),
      ),
    );
    final screen = await collectAndOpenPrint(tester, partial: true);
    final characters = screen.prebuiltBlocks!.fold(
      screen.documentTitle!.length,
      (count, block) => count + block.text.length,
    );
    expect(
      characters,
      lessThanOrEqualTo(SearchResultsPrintBuilder.maxCharacters),
    );
    expect(
      characters,
      greaterThan(SearchResultsPrintBuilder.maxCharacters - 4000),
    );
    final stopwatch = Stopwatch()..start();
    final pdf = await _readPrintPdf(tester, readAllPages: false);
    stopwatch.stop();
    expect(pdf.pages, greaterThan(1));
    expect(pdf.text, contains('סיום'));
    debugPrint(
      'PRINT_BUDGET_SMOKE characters=$characters pages=${pdf.pages} bytes=${pdf.bytes} elapsed_ms=${stopwatch.elapsedMilliseconds}',
    );
    expect(tester.takeException(), isNull);
  });
}

Future<void> _pumpUntil(WidgetTester tester, bool Function() predicate) async {
  for (var i = 0; i < 100 && !predicate(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(
    predicate(),
    isTrue,
    reason: tester
        .widgetList<Text>(find.byType(Text))
        .map((text) => text.data)
        .join(' | '),
  );
}

Future<void> _until(bool Function() predicate) async {
  for (var i = 0; i < 100 && !predicate(); i++) {
    await pumpEventQueue();
  }
  expect(predicate(), isTrue);
}

class _TabsBloc extends MockBloc<TabsEvent, TabsState> implements TabsBloc {}

class _SettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _SettingsRepository extends Fake implements SettingsRepository {
  @override
  bool hasProtectedModePassword() => false;
}

class _ProtectionRepository extends Fake implements SeforimRepository {
  _ProtectionRepository(this.books, this.levels);
  final List<Book> books;
  final Map<int, int> levels;

  @override
  Future<BookProtectionTables> getBookProtectionTables() async => (
    levels: levels,
    banners: <int, String>{},
    booksByTitle: <String, List<({int id, int? categoryId})>>{
      for (final title in books.map((book) => book.title).toSet())
        title: [
          for (final book in books.where((book) => book.title == title))
            (id: book.id!, categoryId: book.categoryId),
        ],
    },
  );
}

SearchResult _bookResult(
  int segment,
  String text, {
  String filePath = 'id:1',
}) => SearchResult(
  id: BigInt.from(segment),
  title: 'ספר מוגן',
  reference: 'סימן $segment',
  text: text,
  segment: BigInt.from(segment),
  isPdf: false,
  filePath: filePath,
  mergedCount: 1,
  merged: const [],
  textStatus: TextStatus.ok,
  continuesToNextLine: false,
);

List<String> _destinationLabels(WidgetTester tester) {
  final field = tester
      .widgetList<AppDropdownField<dynamic>>(
        find.byWidgetPredicate((widget) => widget is AppDropdownField<dynamic>),
      )
      .firstWhere(
        (field) => field.entries.any((entry) => entry.label == 'הדפס'),
      );
  return field.entries.map((entry) => entry.label).toList();
}

Future<({String text, int pages, int bytes})> _readPrintPdf(
  WidgetTester tester, {
  bool readAllPages = true,
}) async {
  final dynamic state = tester.state(find.byType(PrintingScreen));
  final result = await _settlePrinting(tester, () async {
    final bytes =
        await (state.createPdf(PdfPageFormat.a4) as Future<Uint8List>);
    final document = await PdfDocument.openData(bytes);
    try {
      final pages = readAllPages ? document.pages : [document.pages.last];
      final text = <String>[];
      for (final page in pages) {
        text.add((await page.loadText())!.fullText);
      }
      return (
        text: text.join(' ').replaceAll(RegExp(r'\s+'), ' '),
        pages: document.pages.length,
        bytes: bytes.length,
      );
    } finally {
      await document.dispose();
    }
  }());
  return result;
}

Future<T> _settlePrinting<T>(WidgetTester tester, Future<T> future) async {
  var done = false;
  late T value;
  Object? failure;
  StackTrace? failureStack;
  unawaited(
    future.then<void>(
      (result) {
        value = result;
        done = true;
      },
      onError: (Object error, StackTrace stack) {
        failure = error;
        failureStack = stack;
        done = true;
      },
    ),
  );
  for (var i = 0; i < 400 && !done; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
  }
  expect(
    done,
    isTrue,
    reason: 'The requested native printing operation did not finish.',
  );
  if (failure != null) Error.throwWithStackTrace(failure!, failureStack!);
  return value;
}

class _Picker extends FilePickerPlatform with MockPlatformInterfaceMixin {
  Uint8List? bytes;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileSaving,
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    this.bytes = bytes;
    return null;
  }
}

class _FileSystem extends Fake implements FileSystemData {
  @override
  Future<Library> getLibrary({bool sharePendingReaderMetadata = false}) async =>
      Library(categories: []);

  @override
  Future<bool> isTanachBook(
    String title, {
    int? categoryId,
    String? fileType,
  }) async => false;
}
