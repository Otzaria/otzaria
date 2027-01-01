import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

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
import 'package:otzaria/search/magic_dictionary_downloader.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../support/search_engine_test_init.dart';
import '../../support/small_seforim_library.dart';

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

/// האינדקס האמיתי של האפליקציה, עם ספירה של הפתיחות מחדש.
class _CountingIndex extends TantivyDataProvider {
  _CountingIndex()
    : super.forTesting(
        loadIndexed: () async =>
            (await SeforimBackend.instance.indexWriter()).getIndexedFilePaths(),
      );

  int reopens = 0;

  @override
  Future<bool> reopenIndex({bool force = false}) {
    reopens++;
    return super.reopenIndex(force: force);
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

Future<void> main() async {
  final nativeAvailable = await tryInitSearchEngine();
  TestWidgetsFlutterBinding.ensureInitialized();

  late SmallSeforimLibrary small;
  late _CountingIndex provider;
  late Library library;
  late List<Book> attached;
  late LibraryBloc libraryBloc;

  setUp(() async {
    if (!nativeAvailable) return;
    small = await SmallSeforimLibrary.create(books: 1);
    small.personal.addAll([
      for (var i = 1; i <= 30; i++)
        (shelf) => TextBook(
          id: i,
          title: 'מצורף $i',
          category: shelf,
          source: BookSource.attached('mine'),
        ),
    ]);
    await small.loadLibrary();
    library = small.library;
    attached = [
      for (final book in library.getIndexableBooks())
        if (book.source == BookSource.attached('mine')) book,
    ];
    final previousIndex = TantivyDataProvider.instance;
    final previousFiles = FileSystemData.instance;
    provider = _CountingIndex();
    // לא דרך reopenIndex: פתיחה מחדש בתוך 5 שניות ממנה מדולגת
    await provider.indexedBooksReady();
    TantivyDataProvider.instance = provider;
    final files = _Files(library);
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
      await small.dispose();
    });
  });

  Future<List<String>> written() async => [
    for (final path
        in await (await SeforimBackend.instance.indexWriter())
            .getIndexedFilePaths())
      if (!path.startsWith('id:')) path,
  ];

  Future<void> refresh(int id) async {
    final done = libraryBloc.stream.firstWhere(
      (s) => s.completedRefreshRequestIds?.contains(id) ?? false,
    );
    libraryBloc.add(
      RefreshLibrary(requestIds: {id}, changedAttachedSlugs: const {'mine'}),
    );
    await done;
  }

  test('רענון ספרייה באמצע ריצת אינדוקס אינו משליך את מה שנכתב, '
      'והריצה הבאה אינה כותבת שוב את אותם ספרים (#8045)', () async {
    final repository = _SlowRepository(provider);
    final books = attached;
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
    // בריצת הבדיקה המנוע בונה את הספר היחיד של הספרייה; ספרי המסד המצורף
    // לא נכתבים שוב.
    expect(
      [for (final r in repository.results.skip(1)) r.indexedBooks],
      [0, 1],
      reason: 'ספרים שכבר נכתבו נכתבים שוב',
    );
    expect(await written(), hasLength(30));
  }, skip: nativeAvailable ? false : searchEngineSkipReason);

  test('רענון כשאין ריצת אינדוקס פותח את האינדקס מחדש', () async {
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
      books: attached,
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
    expect(await written(), hasLength(1));
    expect(provider.reopens, 0);
  }, skip: nativeAvailable ? false : searchEngineSkipReason);

  test(
    'החלפת מילון מורפולוגי משחררת את הקובץ ומשמרת כתיבה שטרם נחתמה',
    () async {
      final dictionaryPath = await AppPaths.getMagicDictionaryPath();
      await File(dictionaryPath).parent.create(recursive: true);
      final staged = File('$dictionaryPath.next');
      for (final path in [dictionaryPath, staged.path]) {
        sqlite3.open(path)
          ..execute('''
      CREATE TABLE base (id INTEGER PRIMARY KEY, value TEXT NOT NULL UNIQUE);
      CREATE TABLE surface (id INTEGER PRIMARY KEY, value TEXT NOT NULL UNIQUE, base_id INTEGER NOT NULL, notes TEXT);
      CREATE TABLE variant (id INTEGER PRIMARY KEY, value TEXT NOT NULL UNIQUE);
      CREATE TABLE surface_variant (surface_id INTEGER NOT NULL, variant_id INTEGER NOT NULL, PRIMARY KEY (surface_id, variant_id));
    ''')
          ..close();
      }
      final backend = SeforimBackend.instance;
      await backend.close();
      await backend.operations();
      provider.isIndexing.value = true;
      final writer = await backend.indexWriter();
      expect(backend.magicDictionary, isNotNull);
      await writer.addTextBookBytes(
        title: 'ספר',
        topics: '/בדיקה',
        filePath: 'ספר אישי',
        text: utf8.encode('שלום עולם'),
        textStorage: TextStorage.inIndex,
      );
      await provider.replaceMagicDictionaryDetached(() async {
        expect(backend.magicDictionary, isNull);
        await MagicDictionaryDownloader.replaceDownloadedFile(
          staged,
          dictionaryPath,
        );
      });
      expect(backend.magicDictionary, isNotNull);
      await writer.commit();
      expect(await written(), ['ספר אישי']);
    },
    skip: nativeAvailable ? false : searchEngineSkipReason,
  );
}
