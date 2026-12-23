import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/indexing/models/index_check_scope.dart';
import 'package:otzaria/indexing/models/indexing_run_result.dart';
import 'package:otzaria/indexing/models/pdf_indexing_progress.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/library_line_source.dart';
import 'package:otzaria/search/magic_dictionary_downloader.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../support/search_engine_test_init.dart';

class _Files extends Fake implements FileSystemData {
  _Files(this.next);
  Library next;
  @override
  String libraryPath = '.';
  @override
  Future<Library> getLibrary({bool sharePendingReaderMetadata = false}) async =>
      next;
}

class _EmptyHiddenStore extends HiddenLibraryStore {
  const _EmptyHiddenStore();
  @override
  HiddenLibrarySelection load() => const HiddenLibrarySelection();
}

/// מנוע אמיתי, ופתיחה מחדש כמו ב-[TantivyDataProvider]: שחרור ה-writer,
/// dispose, מנוע חדש על אותה תיקייה וקריאת רשימת הספרים ממנו.
class _ReopeningIndex extends Fake implements TantivyDataProvider {
  _ReopeningIndex(this.value, this.path);
  SearchEngine value;
  final String path;
  int reopens = 0;
  @override
  final Set<String> indexedFilePaths = {};
  @override
  final ValueNotifier<bool> isIndexing = ValueNotifier(false);
  @override
  String? get activeIndexPath => path;
  @override
  bool isEconomyIndexing = false;
  @override
  Future<void> setEconomyIndexing(bool enabled) async {
    await value.setEconomyIndexing(enabled: enabled);
    isEconomyIndexing = enabled;
  }

  @override
  Future<bool> indexedBooksReady() async => true;
  @override
  bool get requiresManualReindex => false;
  @override
  bool get isTempFallback => false;
  @override
  Future<SearchEngine> get engine async => value;
  @override
  Future<bool> reopenIndex({bool force = false}) async {
    reopens++;
    final old = value;
    await old.closeIndexWriter();
    old.dispose();
    value = await SearchEngine.newInstance(path: path);
    indexedFilePaths
      ..clear()
      ..addAll(await value.getIndexedFilePaths());
    return true;
  }
}

class _SlowRepository extends IndexingRepository {
  _SlowRepository(super.provider, {this.beforeLoad})
    : super(hiddenStore: const _EmptyHiddenStore());

  final Future<void> Function(int loaded)? beforeLoad;
  int loads = 0;
  final results = <IndexingRunResult>[];

  @override
  Future<
    ({
      Uint8List? bytes,
      String? text,
      int? libraryDbBookId,
      int? userBooksDbBookId,
      int? attachedDbBookId,
      Uint32List? dataUriLines,
    })
  >
  loadTextBookSource(TextBook book) async {
    loads++;
    await beforeLoad?.call(loads);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    return (
      bytes: null,
      text: 'שלום ${book.title}\nעולם',
      libraryDbBookId: null,
      userBooksDbBookId: null,
      attachedDbBookId: null,
      dataUriLines: null,
    );
  }

  @override
  Future<IndexingRunResult> runIndexing(
    Library library, {
    List<Book>? books,
    List<Book> changedBooks = const [],
    IndexCheckScope check = IndexCheckScope.none,
    bool includePdfBooks = true,
    void Function(int processed, int total)? onScanProgress,
    void Function(int total)? onWorkListReady,
    void Function(PdfIndexingProgress? progress)? onPdfProgress,
    void Function()? onActualIndexingStarted,
    required void Function(int processed, int total) onProgress,
    void Function()? onFinalizing,
  }) async {
    final result = await super.runIndexing(
      library,
      books: books,
      changedBooks: changedBooks,
      check: check,
      includePdfBooks: includePdfBooks,
      onScanProgress: onScanProgress,
      onWorkListReady: onWorkListReady,
      onPdfProgress: onPdfProgress,
      onActualIndexingStarted: onActualIndexingStarted,
      onProgress: onProgress,
      onFinalizing: onFinalizing,
    );
    results.add(result);
    return result;
  }
}

Library _attachedLibrary(int count) {
  final library = Library(categories: []);
  final category = Category(
    title: 'מצורף',
    description: '',
    shortDescription: '',
    order: 0,
    subCategories: [],
    books: [],
    parent: library,
  );
  library.subCategories.add(category);
  for (var i = 1; i <= count; i++) {
    category.books.add(
      TextBook(
        id: i,
        title: 'ספר $i',
        category: category,
        source: BookSource.attached('mine'),
      ),
    );
  }
  return library;
}

Future<void> main() async {
  final nativeAvailable = await tryInitSearchEngine();
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late _ReopeningIndex provider;
  late Library library;
  late LibraryBloc libraryBloc;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    directory = await Directory.systemTemp.createTemp('refresh_during_index_');
    provider = _ReopeningIndex(
      await SearchEngine.newInstance(path: directory.path),
      directory.path,
    );
    final previousIndex = TantivyDataProvider.instance;
    final previousFiles = FileSystemData.instance;
    TantivyDataProvider.instance = provider;
    library = _attachedLibrary(30);
    final files = _Files(_attachedLibrary(30));
    FileSystemData.instance = files;
    final repository = DataRepository(fileSystemData: files)
      ..library = Future.value(library)
      ..localHebrewBooks = Future.value(const []);
    libraryBloc = LibraryBloc(
      hiddenStore: const _EmptyHiddenStore(),
      repository: repository,
    );
    addTearDown(() async {
      await libraryBloc.close();
      TantivyDataProvider.instance = previousIndex;
      FileSystemData.instance = previousFiles;
      provider.value.dispose();
      await directory.delete(recursive: true);
    });
  });

  Future<void> refresh(int id) async {
    final done = libraryBloc.stream.firstWhere(
      (s) => s.completedRefreshRequestIds?.contains(id) ?? false,
    );
    libraryBloc.add(
      RefreshLibrary(requestIds: {id}, changedAttachedSlugs: const {'mine'}),
    );
    await done;
  }

  test(
    'רענון ספרייה באמצע ריצת אינדוקס אינו משליך את מה שנכתב, '
    'והריצה הבאה אינה כותבת שוב את אותם ספרים (#8045)',
    () async {
      final repository = _SlowRepository(provider);
      final books = library.getIndexableBooks();
      Future<IndexingRunResult> run({
        List<Book>? books,
        IndexCheckScope check = IndexCheckScope.none,
      }) => repository.runIndexing(
        library,
        books: books,
        check: check,
        onProgress: (_, _) {},
      );

      final first = run(books: books);
      while (repository.loads < 15) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      // מסד מצורף שהשתנה (או כל רענון אחר) בזמן שהריצה כותבת.
      await refresh(1);
      await first;
      // מה ש-IndexingBloc מריץ אחריה, לפי הסדר: אותם ספרים, ובדיקת המסד.
      await run(books: books);
      await run(check: IndexCheckScope.books(books));

      expect(repository.results, hasLength(3));
      expect(repository.results.first.indexedBooks, 30);
      expect(
        [for (final r in repository.results.skip(1)) r.indexedBooks],
        [0, 0],
        reason: 'ספרים שכבר נכתבו נכתבים שוב',
      );
      expect(await provider.value.getIndexedFilePaths(), hasLength(30));
    },
    skip: nativeAvailable ? false : searchEngineSkipReason,
  );

  test('רענון כשאין ריצת אינדוקס פותח את המנוע מחדש, כמו קודם', () async {
    await refresh(2);
    expect(provider.reopens, 1);
  }, skip: nativeAvailable ? false : searchEngineSkipReason);

  test('רענון בזמן ניקוז ביטול מאפשר לשמור את הספר שנכתב', () async {
    final loadingSecond = Completer<void>();
    final releaseLoad = Completer<void>();
    final repository = _SlowRepository(
      provider,
      beforeLoad: (loaded) async {
        if (loaded != 2) return;
        loadingSecond.complete();
        await releaseLoad.future;
      },
    );
    final run = repository.runIndexing(
      library,
      books: library.getIndexableBooks(),
      onProgress: (_, _) {},
    );
    await Future.any([loadingSecond.future, run]);
    try {
      expect(loadingSecond.isCompleted, isTrue);
      repository.cancelIndexing();
      await refresh(3);
    } finally {
      releaseLoad.complete();
    }
    expect((await run).cancelled, isTrue);
    expect(await provider.value.getIndexedFilePaths(), hasLength(1));
    expect(provider.reopens, 0);
  }, skip: nativeAvailable ? false : searchEngineSkipReason);

  test(
    'החלפת מילון מורפולוגי משחררת את הקובץ ומשמרת כתיבה שטרם נחתמה',
    () async {
      await Settings.setValue(
        SettingsRepository.keyLibraryPath,
        directory.path,
      );
      expect(await LibraryLineSource.ensureHostSqlite(), isTrue);
      final dictionaryPath = await AppPaths.getMagicDictionaryPath();
      final staged = File('$dictionaryPath.next');
      final dictionary = sqlite3.open(dictionaryPath);
      dictionary.execute('''
      CREATE TABLE base (id INTEGER PRIMARY KEY, value TEXT NOT NULL UNIQUE);
      CREATE TABLE surface (id INTEGER PRIMARY KEY, value TEXT NOT NULL UNIQUE, base_id INTEGER NOT NULL, notes TEXT);
      CREATE TABLE variant (id INTEGER PRIMARY KEY, value TEXT NOT NULL UNIQUE);
      CREATE TABLE surface_variant (surface_id INTEGER NOT NULL, variant_id INTEGER NOT NULL, PRIMARY KEY (surface_id, variant_id));
    ''');
      dictionary.close();
      await File(dictionaryPath).copy(staged.path);
      sqlite3.open(staged.path)
        ..execute("INSERT INTO base VALUES (1, 'שלום')")
        ..close();

      final engine = provider.value;
      addTearDown(engine.closeIndexWriter);
      final realProvider = TantivyDataProvider.forTesting(Future.value(engine))
        ..isIndexing.value = true;
      expect(await engine.setMagicDictionaryPath(path: dictionaryPath), isTrue);
      await engine.addDocument(
        ordinal: 0,
        title: 'ספר',
        reference: '',
        topics: '/בדיקה',
        text: 'שלום עולם',
        segment: BigInt.zero,
        isPdf: false,
        filePath: 'id:1',
      );
      await realProvider.replaceMagicDictionaryDetached(() async {
        expect(await engine.hasMagicDictionary(), isFalse);
        await MagicDictionaryDownloader.replaceDownloadedFile(
          staged,
          dictionaryPath,
        );
      });
      expect(await engine.hasMagicDictionary(), isTrue);
      await engine.commit();
      expect(await engine.getIndexedFilePaths(), ['id:1']);
    },
    skip: nativeAvailable ? false : searchEngineSkipReason,
  );
}
