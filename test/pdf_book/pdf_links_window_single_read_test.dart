import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:material_ui/material_ui.dart' as mui;
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/file_system_library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/pdf_book/view/pdf_book_screen.dart';
import 'package:otzaria/pdf_book/view/pdf_commentary_panel.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import '../helpers/seforim_fixture_db.dart';
import '../test_helpers/memory_cache_provider.dart';
import '../test_helpers/pdf_document_dispose.dart';
import '../test_helpers/stub_settings_bloc.dart';

/// מחזיק כל קריאה עד שהבדיקה משחררת אותה, וסופר את הקריאות.
class _HeldLinksRepository extends TextBookRepository {
  _HeldLinksRepository() : super(fileSystem: FileSystemData.instance);

  final windows = <(int, int)>[];
  final _held = <Completer<List<Link>>>[];

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) {
    windows.add((startIndex, endIndex));
    final held = Completer<List<Link>>();
    _held.add(held);
    return held.future;
  }

  void releaseAll([List<Link> links = const []]) {
    for (final held in _held) {
      if (!held.isCompleted) held.complete(List.of(links));
    }
  }
}

class _PdfTabsRepository implements TabsRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #loadTabs) return [];
    if (invocation.memberName == #loadCurrentTabIndex) return 0;
    return Future<void>.value();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  final provider = DatabaseLibraryProvider.instance;
  final previousDataRoot = AppPaths.cachedDataRootPath;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    tempDir = await Directory.systemTemp.createTemp('otzaria_pdf_links_once');
    final libraryPath = p.join(tempDir.path, 'library');
    Directory(libraryPath).createSync();
    final officialPath = p.join(
      libraryPath,
      DatabaseConstants.databaseFileName,
    );
    File(
      SeforimFixtureDb.create(
        Directory(libraryPath),
        SeforimFixtureVariant.full,
      ),
    ).renameSync(officialPath);
    SeforimFixtureDb.fillLineRef(officialPath);
    await provider.sqliteProvider.dispose();
    provider.clearCache();
    await UserBooksDatabaseHolder.instance.close();
    AppPaths.debugOverrideDataRootPath(p.join(tempDir.path, 'data_root'));
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryPath,
      libraryPath,
    );
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryFolderName,
      '',
    );
    await Settings.setValue<String>(SettingsRepository.keyDbEffectivePath, '');
    CommentaryService.clearEraCache();
  });

  tearDown(() async {
    CommentaryService.clearEraCache();
    LibraryProviderManager.instance.resetForTesting();
    FileSystemLibraryProvider.instance.resetForTesting();
    provider.clearCache();
    await provider.sqliteProvider.dispose();
    await UserBooksDatabaseHolder.instance.close();
    AppPaths.debugOverrideDataRootPath(previousDataRoot);
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  testWidgets('פתיחת PDF קוראת את חלון הקישורים הראשון פעם אחת', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => tempDir.path);
    final previousLibrary = await tester.runAsync(
      () async =>
          (value: DataRepository.instance.cachedLibraryFutureForTesting),
    );
    addTearDown(() {
      if (previousLibrary!.value == null) {
        DataRepository.instance.invalidateLibraryCache();
      } else {
        DataRepository.instance.library = previousLibrary.value!;
      }
    });
    final modulePath = Pdfrx.pdfiumModulePath;
    final moduleName = Platform.isWindows
        ? 'pdfium.dll'
        : Platform.isMacOS
        ? 'libpdfium_dart.dylib'
        : 'libpdfium.so';
    Pdfrx.pdfiumModulePath = File(
      'build/native_assets/${Platform.operatingSystem}/$moduleName',
    ).absolute.path;
    addTearDown(() {
      Pdfrx.pdfiumModulePath = modulePath;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });
    late TextBook book;
    final file = File(p.join(tempDir.path, 'book.pdf'));
    await tester.runAsync(() async {
      provider.clearCache();
      await provider.initialize();
      final catalog = LibraryProviderManager.instance.buildLibraryCatalog(
        {},
        p.join(tempDir.path, 'library'),
      );
      DataRepository.instance.library = catalog;
      book = (await catalog).getAllBooks().whereType<TextBook>().firstWhere(
        (b) => b.title == SeforimFixtureIds.bereshitTitle,
      );
      await pdfrxFlutterInitialize();
      final pdf = pw.Document();
      for (var page = 0; page < 115; page++) {
        pdf.addPage(pw.Page(build: (_) => pw.Text('page ${page + 1}')));
      }
      await file.writeAsBytes(await pdf.save());
    });
    final tab = PdfBookTab(
      pageNumber: 1,
      book: PdfBook(
        title: book.title,
        path: file.path,
        categoryId: book.categoryId,
      ),
    );
    final tabs = TabsBloc(repository: _PdfTabsRepository());
    // ignore: invalid_use_of_visible_for_testing_member
    tabs.emit(TabsState(tabs: [tab], currentTabIndex: 0));
    final settings = StubSettingsBloc();
    final tour = TourCubit();
    addTearDown(tabs.close);
    addTearDown(settings.close);
    addTearDown(tour.close);
    final links = _HeldLinksRepository();

    Future<void> pumpWhile(
      bool Function() condition, {
      int rounds = 200,
    }) async {
      for (var attempt = 0; attempt < rounds && condition(); attempt++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          mui.DefaultMaterialLocalizations.delegate,
        ],
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<TabsBloc>.value(value: tabs),
            BlocProvider<TourCubit>.value(value: tour),
          ],
          child: PdfBookScreen(tab: tab, linksRepository: links),
        ),
      ),
    );
    // שני מסלולי הפתיחה (ה-outline והכותרות) מגיעים לחלון בזמן שהקריאה
    // הראשונה עדיין בדרך.
    await pumpWhile(
      () => !tab.pdfViewerController.isReady || links.windows.isEmpty,
    );
    expect(links.windows, isNotEmpty);
    await pumpWhile(() => links.windows.length < 2, rounds: 100);
    expect(links.windows, hasLength(1));
    // מסלול הפתיחה השני ממתין לאותה קריאה, ולכן הטעינה עדיין מסומנת.
    expect(tab.linksLoadingNotifier.value, isTrue);

    final document = tab.pdfViewerController.document;
    links.releaseAll();
    await pumpWhile(() => tab.linksLoadingNotifier.value);
    expect(tab.linksLoadingNotifier.value, isFalse);
    expect(tab.linkSourceBook?.title, book.title);
    expect(links.windows, hasLength(1));

    tab.toggleCommentatorsPaneNotifier.value++;
    final panel = find.byType(PdfCommentaryPanel);
    await pumpWhile(() => panel.evaluate().isEmpty);
    expect(tester.widget<PdfCommentaryPanel>(panel).linksCount, 0);

    Future<void> goToPage(int pageNumber) async {
      unawaited(
        tab.pdfViewerController.goToPage(
          pageNumber: pageNumber,
          duration: Duration.zero,
        ),
      );
      await pumpWhile(() => tab.currentTextLineNumber != pageNumber);
      expect(tab.currentTextLineNumber, pageNumber);
    }

    // העמוד הראשון מפעיל טעינה מוקדמת. העמוד הבא מחוץ לחלון
    // הישן, אבל בתוך החלון שבטעינה.
    await goToPage(60);
    expect(links.windows, [(0, 150), (0, 209)]);
    await goToPage(110);
    expect(links.windows, [(0, 150), (0, 209)]);
    expect(tester.widget<PdfCommentaryPanel>(panel).linksCount, 0);

    links.releaseAll([
      Link(
        heRef: 'בראשית',
        index1: 155,
        path2: 'רש״י על בראשית',
        index2: 1,
        connectionType: 'commentary',
      ),
    ]);
    await pumpWhile(() => tab.links.isEmpty);
    await tester.pump();
    expect(tab.links, hasLength(1));
    expect(tester.widget<PdfCommentaryPanel>(panel).linksCount, 1);

    await tester.pumpWidget(const SizedBox.shrink());
    await disposePdfDocument(tester, document);
    await tester.pump(const Duration(milliseconds: 200));
  });
}
