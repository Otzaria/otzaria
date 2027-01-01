import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_event.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/indexing/models/index_check_scope.dart';
import 'package:otzaria/indexing/models/indexing_run_diagnostics.dart';
import 'package:otzaria/indexing/models/indexing_run_result.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/indexing/services/release_index_builder_cli.dart';
import 'package:otzaria/indexing/utils/pending_reindex_store.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/book_facet.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/seforim/app_seforim_db.dart';
import 'package:otzaria/search/seforim/library_index_job.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria/semantic_search/engine/keyed_semantic_backend.dart';
import 'package:otzaria/semantic_search/models/semantic_result_item.dart';
import 'package:otzaria/semantic_search/models/semantic_search_request.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tabs/models/semantic_search_tab.dart';
import 'package:otzaria/widgets/feedback/indexing_warning.dart';
import 'package:otzaria_search/otzaria_search.dart' as se;
import 'package:otzaria_search/seforim_db.dart'
    show IndexBuildCancelled, noteIdBase;
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' show Database;

import '../../support/search_engine_test_init.dart';
import '../../support/small_seforim_library.dart';

const _books = 4;

/// ספר אישי, שהטקסט שלו אינו בקובץ.
class _PersonalBook extends TextBook {
  _PersonalBook(Category shelf)
    : super(id: 7, title: bookTitle, source: BookSource.user, category: shelf);

  static const bookTitle = 'ספר אישי', word = 'מילהאישית';

  @override
  Future<String> get text async => word;
}

class _FullDriveRepository extends IndexingRepository {
  _FullDriveRepository(super.provider);

  @override
  Future<int> indexDriveFreeBytes() async => 0;
}

/// עדכון ספרייה שמתחיל אחרי שהריצה בדקה שהמסד פתוח, ולפני שפתחה את המנוע.
class _UpdateStartsRepository extends IndexingRepository {
  _UpdateStartsRepository(super.provider);

  @override
  Future<void> prepareIndexingResources([
    IndexingRunDiagnosticsCollector? diagnostics,
  ]) async {
    await SqliteDataProvider.instance.closeForExternalWrite();
    await super.prepareIndexingResources(diagnostics);
  }
}

/// חיי האינדקס דרך האפליקציה: פתיחה, בנייה, עדכון ספרייה, עצירה ואיפוס.
void main() {
  final backend = SeforimBackend.instance;
  late TantivyDataProvider provider;
  late SmallSeforimLibrary library;
  late IndexingRepository repository;
  late bool engine;
  setUpAll(() async => engine = await tryInitSearchEngine());
  setUp(() async {
    if (!engine) return;
    library = await SmallSeforimLibrary.create(books: _books);
    // the test configuration replaces the provider with one of no backend
    provider = TantivyDataProvider.instance = TantivyDataProvider.forTesting(
      open: false,
      loadIndexed: () async =>
          (await backend.indexWriter()).getIndexedFilePaths(),
    );
    await provider.reopenIndex();
    repository = IndexingRepository(provider);
  });
  tearDown(() async {
    if (!engine) return;
    repository.resumeIndexing();
    await library.dispose();
  });

  Future<IndexingRunResult> index({
    List<(int, int)>? progress,
    void Function()? onFinalizing,
  }) async {
    final result = await repository.runIndexing(
      library.library,
      onProgress: (done, total) => progress?.add((done, total)),
      onFinalizing: onFinalizing,
    );
    // הריצה אינה מחכה למיזוג הקבצים שאחריה
    if (result.completed) await backend.buildLibraryIndex();
    return result;
  }

  /// השורות שנמצאו, לפי ספר ושורה, אחרי בדיקה שהטקסט הוא של אותה שורה במסד.
  Future<Set<(int, int)>> found(String query) async {
    final results = await library.search(query);
    final lines = library.lines();
    return {
      for (final r in results)
        () {
          final at = (int.parse(r.filePath.substring(3)), r.segment.toInt());
          expect(lines[at], contains(query), reason: '$at');
          return at;
        }(),
    };
  }

  Set<(int, int)> linesOf(Iterable<int> books) => {
    for (final book in books)
      for (var i = 0; i < 5; i++) (book, i),
  };

  List<Object?> running() => [
    for (final phase
        in (backend.collectDiagnostics()['load'] as Map)['active'] as List)
      (phase as Map)['phase'],
  ];

  test('a regex finds the line of a rare word among many', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    String word(int n) => [
      for (var i = 0; i < 8; i++, n ~/= 10) String.fromCharCode(0x5D0 + n % 10),
    ].join();
    library.edit(
      (db) => SmallSeforimLibrary.writeBook(db, 3, [
        for (var i = 0; i < 510; i++)
          [for (var j = 0; j < 100; j++) word(i * 100 + j)].join(' '),
        'סוף ${word(1)}${word(2)}',
      ]),
    );
    await index();
    final updates = await (await backend.operations())
        .searchUserRegexStream(
          const SearchEngineRequest(
            query: '/סוף [א-ת]{8,}/',
            facets: ['/'],
            limit: 10,
          ),
          chunkSize: 10,
        )
        .toList();
    final results = [for (final u in updates) ...u.results];
    expect(results.map((r) => (r.filePath, r.segment.toInt())), [
      ('id:3', 510),
    ]);
    expect(updates.any((u) => u.truncated), isFalse);
  });

  test('a first run opens at once, and the indexing run builds', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    expect(await found('שורה'), isEmpty);
    expect(await repository.hasUnindexedBooks(library.library), isTrue);

    final progress = <(int, int)>[];
    final result = await index(progress: progress);
    expect(result.completed, isTrue);
    // the first and the last book, and between them at most one per interval
    final done = [
      for (final (book, _) in progress.takeWhile((p) => p.$2 == _books)) book,
    ];
    expect(done.first, 0);
    expect(done.last, _books - 1);
    expect(done, [...done]..sort());
    expect(await found('שורה'), linesOf([1, 2, 3, 4]));
    expect(await repository.hasUnindexedBooks(library.library), isFalse);

    // פתיחה נוספת לא כותבת דבר
    await backend.close();
    final files = library.indexFiles();
    expect(await found('שורה'), linesOf([1, 2, 3, 4]));
    await backend.buildLibraryIndex();
    expect(library.indexFiles(), files);
  });

  test('every book is searched before the files are merged', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    await found('שורה');
    final searched = Completer<Set<(int, int)>>();
    var merged = false;
    final build = backend.buildLibraryIndex(
      onSearchable: () {
        expect(merged, isFalse);
        expect(backend.needsLibraryBuild, isFalse);
        searched.complete(found('שורה'));
      },
    );
    unawaited(build.then((_) => merged = true));
    expect(await searched.future, linesOf([1, 2, 3, 4]));
    await build;
    expect(await found('שורה'), linesOf([1, 2, 3, 4]));
  });

  test('a library closed as its build ends stays closed', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    Future<void>? closed;
    void close() {
      if (backend.progress.value == null) closed ??= backend.close();
    }

    addTearDown(() => backend.progress.removeListener(close));
    final build = backend.buildLibraryIndex(
      // מכאן החיווי הוא של המיזוג, והוא נגמר איתו
      onSearchable: () => backend.progress.addListener(close),
    );
    await build.then<void>((_) {}, onError: (_) {});
    expect(closed, isNotNull);
    await closed;
    expect(provider.collectDiagnostics(), containsPair('library', 'closed'));
    expect(await found('שורה'), linesOf([1, 2, 3, 4]));
    expect(backend.needsLibraryBuild, isFalse);
  });

  test('a build that another program finished ends', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    expect(await found('שורה'), isEmpty);
    expect(backend.needsLibraryBuild, isTrue);
    LibraryIndexJob.runHere(
      dbPath: library.dbPath,
      dir: library.libraryIndex,
      options: SeforimBackend.indexOptions,
      order: const [1, 2, 3, 4],
    );
    await backend.buildLibraryIndex().timeout(const Duration(seconds: 20));
    expect(await found('שורה'), linesOf([1, 2, 3, 4]));
  });

  test('nothing is opened before the main window is shown', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    await index();
    await backend.close();
    final shown = Completer<void>();
    SeforimBackend.startupGate = () => shown.future;
    addTearDown(() => SeforimBackend.startupGate = () => Future.value());

    // בלי המסד הפתיחה הייתה נכשלת כבר בבדיקה הראשונה שלה
    final away = File(library.dbPath).renameSync('${library.dbPath}.away');
    final search = found('שורה');
    await pumpEventQueue();
    expect(running(), ['initialize', 'startupGate']);
    expect(SeforimBackend.nativeBuildIfLoaded, isNull);

    away.renameSync(library.dbPath);
    shown.complete();
    expect(await search, linesOf([1, 2, 3, 4]));
    expect(running(), isEmpty);
    expect(SeforimBackend.nativeBuildIfLoaded, contains('git_sha'));
  });

  test('a search waits while the index folder is replaced', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    await index();
    final folder = Directory(library.libraryIndex);
    late final Future<Set<(int, int)>> search;
    await backend.withIndexClosed(() async {
      final away = folder.renameSync('${folder.path}.away');
      search = found('שורה');
      await pumpEventQueue();
      expect(running(), ['initialize', 'indexReplace']);
      away.renameSync(folder.path);
    });
    expect(await search, linesOf([1, 2, 3, 4]));
  });

  test('an index released for a replace opens only when reopened', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    await index();
    await provider.dispose();
    final folder = Directory(library.libraryIndex);
    final away = folder.renameSync('${folder.path}.away');
    final search = found('שורה');
    await pumpEventQueue();
    expect(running(), ['initialize', 'indexReplace']);

    away.renameSync(folder.path);
    expect(await provider.reopenIndex(force: true), isTrue);
    expect(await search, linesOf([1, 2, 3, 4]));
  });

  test('an open does not look for the notes of all books', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    library.edit(
      (db) => db.execute(
        'CREATE TABLE line_note (lineId INTEGER NOT NULL, '
        'noteIndex INTEGER NOT NULL, charPos INTEGER NOT NULL, '
        'hasMarker INTEGER NOT NULL, body TEXT NOT NULL, '
        'PRIMARY KEY (lineId, noteIndex)) WITHOUT ROWID; '
        "INSERT INTO line_note SELECT min(id), 0, 0, 0, 'הערה' FROM line;",
      ),
    );
    final source = await openAppSeforimDataSource();
    addTearDown(source.close);
    expect(source.hasNotes, isTrue);
    expect(source.bookTitles().keys, {for (var i = 1; i <= _books; i++) i});
  });

  test('a report says what the index needs, without paths', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    Map<String, Object?> report() => provider.collectDiagnostics();
    expect(report(), containsPair('libraryIndex', 'needsBuild'));
    expect(report(), containsPair('booksToWrite', _books));
    await index();
    expect(report(), containsPair('library', 'open'));
    expect(report(), containsPair('libraryIndex', 'current'));
    expect(report(), containsPair('indexedBooksRead', 'loaded'));
    expect(report(), containsPair('libraryBooks', _books));
    expect(
      ((report()['load'] as Map)['last'] as Map).keys,
      containsAll(['catalogue', 'checkIndex', 'openIndex', 'openUserIndex']),
    );
    await SqliteDataProvider.instance.closeForExternalWrite();
    expect(report(), containsPair('library', 'closed'));
    expect(report(), containsPair('heldForWrite', true));
    await SqliteDataProvider.instance.reopenAfterExternalWrite();
    expect(
      jsonEncode(report()),
      isNot(contains(p.basename(library.root.path))),
    );
  });

  test('a build that was stopped is offered and finished again', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    repository.pauseIndexing();
    final run = index();
    repository.cancelIndexing();
    expect((await run).cancelled, isTrue);
    expect(await repository.hasUnindexedBooks(library.library), isTrue);

    expect((await index()).completed, isTrue);
    expect(await found('שורה'), linesOf([1, 2, 3, 4]));
  });

  test('what a stopped build wrote is searched, and only it', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    await backend.close();
    expect(
      () => LibraryIndexJob.runHere(
        dbPath: library.dbPath,
        dir: library.libraryIndex,
        options: SeforimBackend.indexOptions,
        order: const [1, 2, 3, 4],
        buildLinesPerCommit: 1,
        onBook: (job, progress) => progress.done == 2 ? job.cancel() : null,
      ),
      throwsA(isA<IndexBuildCancelled>()),
    );
    await provider.reopenIndex(force: true);
    final written = {
      for (final key in provider.indexedFilePaths) int.parse(key.substring(3)),
    };
    expect(written, isNotEmpty);
    expect(written.length, lessThan(_books));
    expect(await found('שורה'), linesOf(written));
    expect(await repository.hasUnindexedBooks(library.library), isTrue);

    final progress = <(int, int)>[];
    await index(progress: progress);
    expect(progress.first, (written.length, _books));
    expect(await found('שורה'), linesOf([1, 2, 3, 4]));
  });

  test('the books a running build wrote are searched', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    const books = 60;
    library.edit((db) {
      for (var id = _books + 1; id <= books; id++) {
        SmallSeforimLibrary.writeBook(db, id, [
          for (var i = 0; i < 5; i++) 'שורה $i של ספר$id',
        ]);
      }
    });
    await library.loadLibrary();
    final linesPerCommit = LibraryIndexJob.buildLinesPerCommit;
    LibraryIndexJob.buildLinesPerCommit = 1;
    addTearDown(() => LibraryIndexJob.buildLinesPerCommit = linesPerCommit);
    bool blocked() => isSearchBlockedByMissingIndex(
      providerInitialized: provider.isInitialized.value,
    );
    expect(blocked(), isTrue);

    var paused = false;
    final run = repository.runIndexing(
      library.library,
      onProgress: (_, _) {
        if (!paused) repository.pauseIndexing();
        paused = true;
      },
    );
    final waited = Stopwatch()..start();
    while (blocked() && waited.elapsed < const Duration(seconds: 10)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(blocked(), isFalse);
    expect(provider.isIndexing.value, isTrue);
    expect(backend.needsLibraryBuild, isTrue);
    expect(provider.indexedFilePaths.length, lessThan(books));
    expect(
      await found('שורה'),
      containsAll(
        linesOf([
          for (final key in provider.indexedFilePaths)
            int.parse(key.substring(3)),
        ]),
      ),
    );

    repository.resumeIndexing();
    expect((await run).completed, isTrue);
    await backend.buildLibraryIndex();
    expect(
      await found('שורה'),
      linesOf([for (var id = 1; id <= books; id++) id]),
    );
  });

  test(
    'a library update: search goes on, without the lines that changed',
    () async {
      if (!engine) return markTestSkipped(searchEngineSkipReason);
      await index();
      backend.libraryBuildPaused = true;
      await library.update((db) {
        SmallSeforimLibrary.writeBook(db, 2, ['פתיחה', 'שורה אחרת']);
        SmallSeforimLibrary.writeBook(db, 5, ['שורה בספר חדש'], order: 0);
      });
      expect(await found('שורה'), linesOf([1, 3, 4]));
      expect(backend.needsLibraryBuild, isFalse);
      // חיפוש בתוך הספר שהשתנה: אין תוצאות, ולא תוצאות מכל הספרייה
      final (_, catalog) = await backend.library();
      expect(
        await library.search('שורה', facets: [catalog.byId[2]!.facets.first]),
        isEmpty,
      );

      backend.libraryBuildPaused = false;
      await backend.buildLibraryIndex();
      expect(await found('שורה'), {
        (5, 0),
        (2, 1),
        ...linesOf([1, 3, 4]),
      });
      expect(
        (await library.search('שורה')).first.filePath,
        'id:5',
        reason: 'the new book is the first of the library',
      );
    },
  );

  test(
    'book.unlisted 2: out of every search, and the index stays whole',
    () async {
      if (!engine) return markTestSkipped(searchEngineSkipReason);
      await index();
      Future<void> unlist(Map<int, int> levels) async {
        await library.update((db) {
          if (db
              .select('PRAGMA table_info(book)')
              .every((column) => column['name'] != 'unlisted')) {
            db.execute(
              'ALTER TABLE book ADD COLUMN unlisted INTEGER NOT NULL DEFAULT 0',
            );
          }
          db.execute('UPDATE book SET unlisted = 0');
          for (final MapEntry(key: id, value: level) in levels.entries) {
            db.execute('UPDATE book SET unlisted = ? WHERE id = ?', [
              level,
              id,
            ]);
          }
        });
        await backend.operations();
        expect(backend.collectDiagnostics(), containsPair('booksToWrite', 0));
        expect(backend.needsLibraryBuild, isFalse);
      }

      Future<void> searchable(Iterable<int> books) async {
        final keys = {for (final id in books) 'id:$id'};
        final engine = await backend.operations();
        const request = SearchEngineRequest(
          query: 'שורה',
          facets: ['/'],
          limit: 100,
          order: ResultsOrder.catalogue,
        );
        expect(await found('שורה'), linesOf(books));
        expect(await engine.countExact(request), books.length * 5);
        expect((await engine.countByBookExact(request)).keys.toSet(), keys);
        expect(
          [
            for (final f in await engine.getFacetCountsExact(
              request,
              facetPrefix: '/',
            ))
              if (f.path == '/מדף') f.count.toInt(),
          ],
          [books.length * 5],
        );
        expect(
          (await engine.countByBookUserRegex(request.copyWith(query: '/שור./')))
              .counts
              .keys
              .toSet(),
          keys,
        );
        expect(
          await AppKeyedSemanticHost().booksFor(const ['/']),
          books.length == _books
              ? isNull
              : [
                  for (final id in books) ...[id, noteIdBase + id],
                ],
        );
      }

      await searchable([1, 2, 3, 4]);
      await unlist({2: 1, 3: 2});
      await searchable([1, 2, 4]);
      Future<Set<(int, int)>> foundIn(String facet) async => {
        for (final r in await library.search('שורה', facets: [facet]))
          (int.parse(r.filePath.substring(3)), r.segment.toInt()),
      };
      final (_, catalog) = await backend.library();
      expect(await foundIn('/מדף'), linesOf([1, 2, 4]));
      // היקף שנשמר לפני שהספר ירד מהחיפוש נוקב בו במפורש
      final ownFacet = catalog.byId[3]!.facets.first;
      expect(await foundIn(ownFacet), isEmpty);

      // הספר הפתוח עצמו נקרא בחיפוש שבתוכו, גם במצב החכם
      for (final insideBook in [false, true]) {
        final tab = SemanticSearchTab(
          options: SemanticQueryOptions(query: 'שורה', facets: [ownFacet]),
          lockedBookFacet: insideBook ? ownFacet : null,
        );
        addTearDown(tab.dispose);
        final SemanticQueryOptions(:facets, insideBook: inside) = tab.options;
        final host = AppKeyedSemanticHost();
        final books = insideBook ? [3, noteIdBase + 3] : isEmpty;
        expect(await host.booksFor(facets, insideBook: inside), books);
        final fullText = await host.fullText(
          SemanticSearchRequest(
            query: 'שורה',
            facets: facets,
            insideBook: inside,
          ),
        );
        expect(fullText!.books, books);
      }
      final inBook = SearchEngineRequest(
        query: 'שורה',
        facets: const [],
        lineRanges: const [BookLineRange(filePath: 'id:3', start: 1, end: 3)],
        limit: 100,
        order: ResultsOrder.catalogue,
      );
      final operations = await backend.operations();
      for (final results in [
        await operations.searchExact(inBook),
        await operations.searchSmartLexical(inBook),
      ]) {
        expect(results.map((r) => (r.filePath, r.segment.toInt())), [
          ('id:3', 1),
          ('id:3', 2),
        ]);
      }

      // הריצה והניקוי שאחרי עדכון ספרייה אינם נוגעים בו, ואינדקס מוכן תקין
      await index();
      expect(await repository.hasUnindexedBooks(library.library), isFalse);
      expect(
        await repository.dropOrphanedIndexEntries(
          library.library,
          customFolders: const [],
        ),
        0,
      );
      await searchable([1, 2, 4]);
      await backend.close();
      ReleaseIndexBuilderCli.verifyIndexComplete(
        library.libraryIndex,
        library.dbPath,
        libraryBooks: [for (var id = 1; id <= _books; id++) 'id:$id'],
        log: (_) {},
      );

      await unlist({2: 2});
      await searchable([1, 3, 4]);
      await unlist({});
      await searchable([1, 2, 3, 4]);
    },
  );

  test('the update behind the searches keeps the resource choice', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    await index();
    for (final economy in [true, false]) {
      await Settings.setValue(
        SettingsRepository.keyIndexingResourceMode,
        economy ? 'economy' : 'normal',
      );
      backend.economyIndexing = !economy;
      await library.update((db) {
        SmallSeforimLibrary.writeBook(db, 2, ['פתיחה', 'שורה $economy']);
      });
      await found('שורה');
      while (backend.needsLibraryUpdate ||
          backend.collectDiagnostics()['libraryJob'] != null ||
          backend.economyIndexing != economy) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(await found('שורה $economy'), {(2, 1)});
    }
  });

  test('with updates off the index waits until the user asks', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    await index();
    expect(backend.leavesOutBooksOf, isNull);
    await Settings.setValue(SettingsRepository.keyAutoUpdateIndex, false);
    await library.update((db) {
      SmallSeforimLibrary.writeBook(db, 2, ['פתיחה', 'שורה אחרת']);
    });
    void waits() {
      expect(backend.collectDiagnostics()['libraryJob'], isNull);
      expect(backend.needsLibraryUpdate, isTrue);
      expect(backend.leavesOutBooksOf, isNotNull);
    }

    expect(await found('שורה'), linesOf([1, 3, 4]));
    waits();
    expect(await repository.hasUnindexedBooks(library.library), isTrue);

    // גם אחרי הפעלה מחדש
    await backend.close();
    expect(await found('שורה'), linesOf([1, 3, 4]));
    waits();

    // עצירה משאירה את העדכון ממתין
    repository.pauseIndexing();
    final stopped = index();
    repository.cancelIndexing();
    expect((await stopped).cancelled, isTrue);
    expect(await found('שורה'), linesOf([1, 3, 4]));
    waits();

    // הריצה מסתיימת כשהספרים כבר בחיפוש, ומציגה התקדמות
    final progress = <(int, int)>[];
    final result = await repository.runIndexing(
      library.library,
      onProgress: (done, total) => progress.add((done, total)),
    );
    expect(result.completed, isTrue);
    expect(progress.first, (0, 1));
    expect(await found('שורה'), {
      (2, 1),
      ...linesOf([1, 3, 4]),
    });
    await backend.buildLibraryIndex();
    expect(backend.leavesOutBooksOf, isNull);
    expect(await repository.hasUnindexedBooks(library.library), isFalse);

    // הבקשה הייתה לעדכון אחד
    await library.update((db) {
      SmallSeforimLibrary.writeBook(db, 3, ['פתיחה', 'שורה אחרת']);
    });
    expect(await found('שורה'), {
      (2, 1),
      ...linesOf([1, 4]),
    });
    waits();
  });

  test(
    'a stop of the user stops also the update behind the searches',
    () async {
      if (!engine) return markTestSkipped(searchEngineSkipReason);
      await index();
      repository.pauseIndexing();
      await library.update((db) {
        SmallSeforimLibrary.writeBook(db, 2, ['פתיחה', 'שורה אחרת']);
      });
      expect(await found('שורה'), linesOf([1, 3, 4]));
      expect(backend.collectDiagnostics()['libraryJob'], 'update');

      final bloc = IndexingBloc(repository);
      addTearDown(bloc.close);
      bloc.add(CancelIndexing());
      await bloc.stream.firstWhere((state) => state is IndexingStopped);
      while (!backend.needsLibraryUpdate) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(await found('שורה'), linesOf([1, 3, 4]));
      expect(backend.collectDiagnostics()['libraryJob'], isNull);
      expect(await repository.hasUnindexedBooks(library.library), isTrue);

      expect((await index()).completed, isTrue);
      expect(await found('אחרת'), {(2, 1)});
    },
  );

  test('an update that failed is reported, and offered again', () async {
    if (!engine || Platform.isWindows) {
      return markTestSkipped(engine ? 'file modes' : searchEngineSkipReason);
    }
    await index();
    await Settings.setValue(SettingsRepository.keyAutoUpdateIndex, false);
    await library.update((db) {
      SmallSeforimLibrary.writeBook(db, 2, ['פתיחה', 'שורה אחרת']);
    });
    await found('שורה');
    await Process.run('chmod', ['555', library.libraryIndex]);
    addTearDown(() => Process.run('chmod', ['755', library.libraryIndex]));
    await expectLater(index(), throwsA(anything));
    expect(backend.leavesOutBooksOf, isNotNull);
    expect(await repository.hasUnindexedBooks(library.library), isTrue);

    await Process.run('chmod', ['755', library.libraryIndex]);
    expect((await index()).completed, isTrue);
    expect(await found('אחרת'), {(2, 1)});
  });

  test('the relevance order follows the base books of the database', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    await index();
    Future<Set<int>> baseBooks() async => (await backend.operations())
        .options(
          const SearchEngineRequest(
            query: 'שורה',
            facets: ['/'],
            limit: 10,
            order: ResultsOrder.relevance,
          ),
        )
        .baseBooks
        .toSet();
    void setBase(Database db, int id) => db
      ..execute('UPDATE book SET isBaseBook = 0')
      ..execute('UPDATE book SET isBaseBook = 1 WHERE id = ?', [id]);

    await library.update((db) => setBase(db, 2));
    expect(await baseBooks(), {2});
    await library.update((db) => setBase(db, 3));
    expect(await baseBooks(), {3});
    // תוכנה אחרת כתבה, והספרייה נשארה פתוחה
    await backend.buildLibraryIndex();
    library.edit((db) => setBase(db, 4));
    expect(await baseBooks(), {4});
  });

  test(
    'a database another program replaced is noticed by the next search',
    () async {
      if (!engine) return markTestSkipped(searchEngineSkipReason);
      await index();
      expect(await found('שורה'), linesOf([1, 2, 3, 4]));
      backend.libraryBuildPaused = true;
      // אותם מזהי שורות, במקומות אחרים בספר
      library.edit(
        (db) => SmallSeforimLibrary.writeBook(db, 3, [
          'פתיחה',
          for (var i = 0; i < 5; i++) 'שורה $i של ספר3',
        ]),
      );
      expect(await found('שורה'), linesOf([1, 2, 4]));

      backend.libraryBuildPaused = false;
      await backend.buildLibraryIndex();
      expect(await found('שורה'), {
        ...linesOf([1, 2, 4]),
        for (var i = 1; i < 6; i++) (3, i),
      });
    },
  );

  test('a refresh of the library does not stop its first build', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    repository.pauseIndexing();
    final run = index();
    await library.loadLibrary();
    await backend.closeIfMoved();
    repository.resumeIndexing();
    expect((await run).completed, isTrue);
    expect(await found('שורה'), linesOf([1, 2, 3, 4]));
  });

  test(
    'another library in the settings is searched by its own lines',
    () async {
      if (!engine) return markTestSkipped(searchEngineSkipReason);
      await index();
      expect(await found('שורה'), linesOf([1, 2, 3, 4]));
      await library.switchTo('other', (db) {
        SmallSeforimLibrary.writeBook(db, 2, ['פתיחה', 'שורה של ספרייה אחרת']);
      });
      expect(await found('שורה'), isEmpty);
      expect(backend.needsLibraryBuild, isTrue);
      await index();
      expect(await found('שורה'), {(2, 1)});
    },
  );

  test('changed books are remembered while the database is written', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    await index();
    final books = library.library.getIndexableBooks();
    await SqliteDataProvider.instance.closeForExternalWrite();
    try {
      await repository.rememberChangedBooks([books[0]]);
      final run = await repository.runIndexing(
        library.library,
        books: const [],
        changedBooks: [books[1]],
        check: IndexCheckScope.books([books[2]]),
        onProgress: (_, _) {},
      );
      expect(run.cancelled, isTrue);
    } finally {
      await SqliteDataProvider.instance.reopenAfterExternalWrite();
    }
    final kept = await PendingReindexStore.forIndex(
      provider.activeIndexPath,
    )!.read();
    expect(kept.keys, {'id:1', 'id:2'});
    expect(kept.checkKeys, {'id:3'});
  });

  test(
    'a run the library update catches before the engine opens stops',
    () async {
      if (!engine) return markTestSkipped(searchEngineSkipReason);
      final racing = _UpdateStartsRepository(provider);
      final books = library.library.getIndexableBooks();
      try {
        final run = await racing.runIndexing(
          library.library,
          changedBooks: [books[1]],
          onProgress: (_, _) {},
        );
        expect(run.cancelled, isTrue);
      } finally {
        await SqliteDataProvider.instance.reopenAfterExternalWrite();
      }
      final kept = await PendingReindexStore.forIndex(
        provider.activeIndexPath,
      )!.read();
      expect(kept.keys, {'id:2'});
      await index();
      expect(await found('שורה'), linesOf([1, 2, 3, 4]));
    },
  );

  test(
    'an external write during a running build preserves pending work',
    () async {
      if (!engine) return markTestSkipped(searchEngineSkipReason);
      repository.pauseIndexing();
      final books = library.library.getIndexableBooks();
      final run = repository.runIndexing(
        library.library,
        changedBooks: [books[1]],
        check: IndexCheckScope.library,
        onProgress: (_, _) {},
      );
      var settled = false;
      run.whenComplete(() => settled = true).ignore();
      while (!settled &&
          backend.collectDiagnostics()['libraryJob'] != 'build') {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(settled, isFalse, reason: 'build never started');
      try {
        await SqliteDataProvider.instance.closeForExternalWrite();
        expect((await run).cancelled, isTrue);
        PendingReindexStore.resetMemoryForTesting();
        final kept = await PendingReindexStore.forIndex(
          provider.activeIndexPath,
        )!.read();
        expect(kept.keys, {'id:2'});
        expect(kept.checkLibrary, isTrue);
      } finally {
        await SqliteDataProvider.instance.reopenAfterExternalWrite();
      }
    },
  );

  test('an update while the first build runs is built too', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    repository.pauseIndexing();
    var ended = false;
    final run = index().whenComplete(() => ended = true);
    run.ignore(); // The result is awaited below, including an early failure.
    // the update comes while the build runs: before the build opened the
    // engine, the open refuses a database that is held for the write
    while (!ended && backend.collectDiagnostics()['libraryJob'] != 'build') {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    if (ended) {
      await run;
      fail('The first build ended before the library update could start.');
    }
    await library.update(
      (db) => SmallSeforimLibrary.writeBook(db, 1, ['שורה אחרת']),
    );
    repository.resumeIndexing();
    await run;
    await index();
    expect(await found('שורה'), {
      (1, 0),
      ...linesOf([2, 3, 4]),
    });
    expect(backend.needsLibraryBuild, isFalse);
  });

  test(
    'search works after the database connection was closed for a refresh',
    () async {
      if (!engine) return markTestSkipped(searchEngineSkipReason);
      await index();
      await SqliteDataProvider.instance.dispose();
      await SqliteDataProvider.instance.initialize();
      expect(await found('שורה'), linesOf([1, 2, 3, 4]));
    },
  );

  test('the exit of the app does not wait for the engine', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    await index();
    final replaced = Completer<void>();
    final busy = backend.replaceMagicDictionary(() => replaced.future);
    var closed = false;
    unawaited(backend.close().then((_) => closed = true));
    try {
      await SqliteDataProvider.instance
          .dispose(forAppExit: true)
          .timeout(const Duration(seconds: 10));
      expect(closed, isFalse, reason: 'the engine is still busy');
    } finally {
      replaced.complete();
      await busy;
    }
    await expectLater(library.search('שורה'), throwsStateError);
    expect(SqliteDataProvider.instance.isInitialized, isFalse);

    backend.releaseExternalWriteHold(reopened: false);
    await SqliteDataProvider.instance.initialize();
    expect(await found('שורה'), linesOf([1, 2, 3, 4]));
  });

  test('an index that crashed two launches as it opened is deleted', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    await index();
    backend.takeUserIndexRebuilt();
    final [libraryMark, userMark] = [
      for (final name in [
        SeforimBackend.libraryIndexFolder,
        SeforimBackend.userIndexFolder,
      ])
        File(p.join(library.indexRoot, '$name.opening')),
    ];

    await backend.close();
    libraryMark.writeAsStringSync('1');
    userMark.writeAsStringSync('1');
    expect(await found('שורה'), linesOf([1, 2, 3, 4]));
    expect(backend.takeUserIndexRebuilt(), isFalse);
    expect([libraryMark, userMark].any((m) => m.existsSync()), isFalse);

    await backend.close();
    userMark.writeAsStringSync('2');
    expect(await found('שורה'), linesOf([1, 2, 3, 4]));
    expect(backend.takeUserIndexRebuilt(), isTrue);
    expect(userMark.existsSync(), isFalse);

    await backend.close();
    libraryMark.writeAsStringSync('2');
    expect(await found('שורה'), isEmpty);
    expect(libraryMark.existsSync(), isFalse);
    await index();
    expect(await found('שורה'), linesOf([1, 2, 3, 4]));
  });

  test('an open that failed is tried again', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    await index();
    await backend.close();
    final database = File(library.dbPath);
    final away = database.renameSync('${library.dbPath}.away');
    // בלי seforim.db: "אין ספרייה", שהחיפוש מציג כך ולא כשגיאה (nolib0101).
    await expectLater(
      library.search('שורה'),
      throwsA(isA<LibraryMissingError>()),
    );
    away.renameSync(library.dbPath);
    expect(await found('שורה'), linesOf([1, 2, 3, 4]));
  });

  test(
    'a damaged index of the personal documents does not stop search',
    () async {
      if (!engine) return markTestSkipped(searchEngineSkipReason);
      await index();
      backend.takeUserIndexRebuilt();
      for (final name in ['meta.json', 'schema_spec.json']) {
        await backend.close();
        File(
          p.join(library.indexRoot, SeforimBackend.userIndexFolder, name),
        ).writeAsStringSync('{');
        expect(await found('שורה'), linesOf([1, 2, 3, 4]));
        expect(backend.takeUserIndexRebuilt(), isTrue, reason: name);
      }
    },
  );

  test('a user index of another layout is made anew, once', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    final layout = File(
      p.join(
        library.indexRoot,
        SeforimBackend.userIndexFolder,
        'otzaria_layout',
      ),
    );
    final current = layout.readAsStringSync();
    backend.takeUserIndexRebuilt();
    for (final change in [
      () => layout.writeAsStringSync('tantivy0/1'),
      layout.deleteSync,
    ]) {
      await backend.close();
      change();
      await backend.operations();
      expect(backend.takeUserIndexRebuilt(), isTrue);
      expect(layout.readAsStringSync(), current);
      await index();
      await backend.close();
      await backend.operations();
      expect(backend.takeUserIndexRebuilt(), isFalse);
    }
  });

  test('documents a new user index lost are fed until all are in', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    library.personal.add(_PersonalBook.new);
    await library.loadLibrary();
    await index();
    await backend.close();
    File(
      p.join(
        library.indexRoot,
        SeforimBackend.userIndexFolder,
        'otzaria_layout',
      ),
    ).writeAsStringSync('tantivy0/1');

    /// מה שהפעלה חדשה של התוכנה מזינה מחדש.
    Future<List<String>> toFeed() async {
      await provider.reopenIndex(force: true);
      return [
        for (final book in repository.unindexedUserDocumentsAfterRebuild(
          library.library,
        ))
          book.title,
      ];
    }

    expect(await toFeed(), [_PersonalBook.bookTitle]);
    expect(await toFeed(), [_PersonalBook.bookTitle]);
    await repository.runIndexing(
      library.library,
      books: [library.library.getIndexableBooks().first],
      onProgress: (_, _) {},
    );
    expect(await toFeed(), [_PersonalBook.bookTitle]);

    await index();
    expect(await toFeed(), isEmpty);
    expect(await library.search(_PersonalBook.word), hasLength(1));
  });

  test('a damaged library index is built again', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    await index();
    for (final name in ['meta.json', 'schema_spec.json']) {
      await backend.close();
      File(p.join(library.libraryIndex, name)).writeAsStringSync('{');
      expect(await found('שורה'), isEmpty, reason: name);
      expect(await repository.hasUnindexedBooks(library.library), isTrue);
      await index();
      expect(await found('שורה'), linesOf([1, 2, 3, 4]));
    }
  });

  test('an index folder that cannot be written stops the run only', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    await backend.close();
    Directory(library.indexRoot).deleteSync(recursive: true);
    final blocker = File(library.indexRoot)..writeAsStringSync('not a folder');
    expect(await repository.hasUnindexedBooks(library.library), isTrue);
    expect((await index()).completed, isFalse);

    blocker.deleteSync();
    expect((await index()).completed, isTrue);
    expect(await found('שורה'), linesOf([1, 2, 3, 4]));
  });

  test('clearing the index removes it, and the next run builds it', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    await index();
    expect(await repository.clearIndex(), isTrue);
    expect(await found('שורה'), isEmpty);
    expect(await repository.hasUnindexedBooks(library.library), isTrue);
    await index();
    expect(await found('שורה'), linesOf([1, 2, 3, 4]));
  });

  test('clearing removes also what a later start could take up', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    final unused = p.join(library.root.path, 'data', 'index');
    expect(await AppPaths.getStaleDefaultIndexPaths(), [unused]);
    for (final name in [
      p.join('library', 'meta.json'),
      p.join('user', 'meta.json'),
      'meta.json',
      '.managed.json',
      AppPaths.prebuiltIndexMarkerFileName,
      'notes.txt',
    ]) {
      File(p.join(unused, name)).createSync(recursive: true);
    }
    final beside = [
      for (final suffix in ['corrupted_1700000000000', 'new_1700000000000'])
        Directory('${library.indexRoot}_$suffix')..createSync(),
    ];
    final other = Directory('${library.indexRoot}_new_books')..createSync();

    expect(await repository.clearIndex(), isTrue);
    expect(
      [for (final e in Directory(unused).listSync()) p.basename(e.path)],
      ['notes.txt'],
    );
    expect(beside.any((dir) => dir.existsSync()), isFalse);
    expect(other.existsSync(), isTrue);
  });

  test('an index that could not be removed has to be reset again', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    if (Platform.isWindows) return markTestSkipped('chmod');
    await index();
    Future<void> allow(String mode) async => expect(
      (await Process.run('chmod', [mode, library.libraryIndex])).exitCode,
      0,
    );
    await allow('500');
    try {
      await expectLater(
        repository.clearIndex(),
        throwsA(isA<FileSystemException>()),
      );
    } finally {
      await allow('700');
    }
    expect(provider.indexResetFailed.value, isTrue);
    expect(await repository.requiresManualReindex(library.library), isTrue);

    expect(await repository.clearIndex(), isTrue);
    expect(provider.indexResetFailed.value, isFalse);
    await index();
    expect(await found('שורה'), linesOf([1, 2, 3, 4]));
  });

  test(
    'the index of the previous engine is removed only when a build fits',
    () async {
      if (!engine) return markTestSkipped(searchEngineSkipReason);
      final old = [
        for (final name in [
          'meta.json',
          '.managed.json',
          '${'a' * 32}.store',
        ])
          File(p.join(library.indexRoot, name)),
      ];
      for (final file in old) {
        file.writeAsStringSync('0' * 100);
      }
      final needed = SeforimBackend.libraryBuildBytes(
        File(library.dbPath).lengthSync(),
      );
      final built = Directory(library.libraryIndex)
          .listSync()
          .whereType<File>()
          .fold(0, (sum, f) => sum + f.lengthSync());

      final short = needed - built - 300 - 1;
      expect(await backend.makeRoomForLibraryBuild(short), isFalse);
      expect(old.every((f) => f.existsSync()), isTrue);

      expect(await backend.makeRoomForLibraryBuild(short + 1), isTrue);
      expect(old.any((f) => f.existsSync()), isFalse);
    },
  );

  test('the index of the previous engine leaves when ours is ready', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    final old = [
      for (final name in ['meta.json', '.managed.json', '${'a' * 32}.store'])
        File(p.join(library.indexRoot, name)),
    ];
    void put() => [for (final file in old) file.writeAsStringSync('0')];
    Future<void> settled() async {
      for (var i = 0; i < 50 && old.any((f) => f.existsSync()); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    // בלי אינדקס מוכן הוא נשאר לגרסה שקוראת אותו
    put();
    await found('שורה');
    await settled();
    expect(old.every((f) => f.existsSync()), isTrue);

    await index();
    await backend.close();
    put();
    expect(await found('שורה'), linesOf([1, 2, 3, 4]));
    await settled();
    expect(old.any((f) => f.existsSync()), isFalse);
  });

  test('an index the user had that this version cannot read is lost', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    Future<bool> lost() async {
      await backend.close();
      await found('שורה');
      return repository.lostLibraryIndex();
    }

    expect(await lost(), isFalse, reason: 'there was none');

    final old = [
      for (final name in ['meta.json', '.managed.json'])
        File(p.join(library.indexRoot, name))..writeAsStringSync('0'),
    ];
    expect(await lost(), isTrue);
    expect(await lost(), isTrue, reason: 'until it is built');
    await index();
    expect(old.any((f) => f.existsSync()), isFalse);
    expect(await lost(), isFalse);

    await backend.close();
    File(p.join(library.libraryIndex, 'meta.json')).writeAsStringSync('{}');
    expect(await lost(), isTrue);
    expect(await lost(), isTrue, reason: 'until it is built');
    await index();
    expect(await lost(), isFalse);
    expect(await found('שורה'), linesOf([1, 2, 3, 4]));
  });

  test('lines of one text are one result while books share places', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    const same = 'חכמה שתיים באותו נוסח בשני הספרים', last = 'חכמה ארבע';
    library.edit((db) {
      SmallSeforimLibrary.writeBook(db, 1, ['חכמה אחת', same]);
      SmallSeforimLibrary.writeBook(db, 2, [same, last]);
    });
    await library.loadLibrary();
    await index();
    await backend.close();
    // כך עדכון כותב ספר לפני שהוא מסדר מחדש את המקומות
    final open = se.SeforimIndex.open(library.libraryIndex, noMerge: true);
    final payload = open.info().payload;
    open.openWriter(heapBytes: 30000000, threads: 1)
      ..deleteBook(2)
      ..addAll([
        for (final (i, text) in [same, last].indexed)
          se.LineDocument(
            lineId: SmallSeforimLibrary.lineId(2, i),
            position: 1 + i,
            bookId: 2,
            text: text,
          ),
      ])
      ..commit(payload)
      ..close();
    open.close();

    final grouped = await (await backend.operations()).searchAndCountExact(
      const SearchEngineRequest(
        query: 'חכמה',
        facets: ['/'],
        limit: 50,
        order: ResultsOrder.catalogue,
        grouping: ResultGrouping.identicalText,
      ),
    );
    expect(
      [for (final r in grouped.results) (r.filePath, r.segment.toInt())],
      [('id:1', 0), ('id:1', 1), ('id:2', 1)],
    );
  });

  test(
    'personal documents are indexed when the library does not fit',
    () async {
      if (!engine) return markTestSkipped(searchEngineSkipReason);
      library.personal.add(_PersonalBook.new);
      await library.loadLibrary();
      final run = await _FullDriveRepository(
        provider,
      ).runIndexing(library.library, onProgress: (_, _) {});
      expect(run.cancelled, isTrue);
      expect(run.indexedBooks, 1);
      expect(backend.needsLibraryBuild, isTrue);
      expect(await found('שורה'), isEmpty);
      expect(await library.search(_PersonalBook.word), hasLength(1));

      expect((await index()).indexedBooks, 0);
      expect(await found('שורה'), linesOf([1, 2, 3, 4]));
    },
  );

  test('a PDF of a library book leaves the book its place', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    PdfBook pdf(Category shelf, int id, {String? externalLibraryId}) => PdfBook(
      id: id,
      externalLibraryId: externalLibraryId,
      title: SmallSeforimLibrary.titleOf(id),
      path: '/pdf/$id.pdf',
      category: shelf,
    );
    library.personal.addAll([
      (shelf) => pdf(
        shelf,
        1,
        externalLibraryId: DatabaseConstants.talmudBavliPdfExternalLibraryId(
          SmallSeforimLibrary.titleOf(1),
        ),
      ),
      (shelf) => pdf(shelf, 2),
    ]);
    await library.loadLibrary();
    await index();

    final text = library.library.getAllBooks().first;
    final facet = BookFacet.buildFacetPath(
      title: text.title,
      topics: text.topics,
      bookId: text.id,
      source: text.source,
      categoryPath: text.category?.path,
    );
    for (final facets in [
      ['/'],
      [facet],
    ]) {
      final hits = await library.search('שורה', facets: facets);
      expect(
        {for (final hit in hits) hit.filePath},
        {
          'id:1',
          if (facets.single == '/') ...['id:2', 'id:3', 'id:4'],
        },
      );
    }
    expect(
      await (await backend.indexWriter()).getIndexedFilePaths(),
      containsAll(['id:1', 'id:2', 'id:3', 'id:4']),
    );
    final (_, catalog) = await backend.library();
    expect(catalog.byKey['/pdf/2.pdf']?.book, isA<PdfBook>());
  });

  test('a book outside the library tree is found as itself', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    Future<void> load() async {
      await library.loadLibrary();
      library.library.offTreeBooks = [
        _PersonalBook(library.library.subCategories.first),
      ];
    }

    await load();
    await index();
    Future<void> check() async {
      final hit = (await library.search(_PersonalBook.word)).single;
      expect(
        (hit.title, hit.filePath),
        (_PersonalBook.bookTitle, BookIdentity.userBookKey(7)),
      );
    }

    await check();
    // גם אחרי שהקטלוג נקרא מחדש
    await backend.close();
    await load();
    await check();
  });

  test('an index that came with the library is opened as it is', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    await index();
    await backend.close();
    final shipped = Directory(library.libraryIndex).renameSync(
      p.join(library.root.path, 'shipped'),
    );
    await repository.clearIndex();
    await backend.close();
    Directory(library.libraryIndex).deleteSync(recursive: true);
    shipped.renameSync(library.libraryIndex);

    final files = library.indexFiles();
    expect(await found('שורה'), linesOf([1, 2, 3, 4]));
    expect(backend.needsLibraryBuild, isFalse);
    await backend.buildLibraryIndex();
    expect(library.indexFiles(), files);

    // המסד נפרס או הועתק, וקיבל זמן שינוי אחר: שום ספר לא נכתב שוב
    await backend.close();
    File(library.dbPath).setLastModifiedSync(DateTime(2020));
    expect(await found('שורה'), linesOf([1, 2, 3, 4]));
    await backend.buildLibraryIndex();
    expect(
      library.indexFiles()..removeWhere((name, _) => name.endsWith('.json')),
      {...files}..removeWhere((name, _) => name.endsWith('.json')),
    );

    // של מסד אחר: אינו משמש כמו שהוא
    await backend.close();
    library.edit((db) {
      for (var id = 1; id <= _books; id++) {
        SmallSeforimLibrary.writeBook(db, id, ['פתיחה', 'שורה $id']);
      }
    });
    expect(await found('שורה'), isEmpty);
    expect(backend.needsLibraryBuild, isTrue);
    await index();
    expect(await found('שורה'), {for (var id = 1; id <= _books; id++) (id, 1)});
  });

  test('the fingerprint of the database is the one of the engine', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    final source = LibraryIndexSource(library.dbPath, const []);
    addTearDown(source.close);
    expect(libraryFingerprint(library.dbPath), source.fingerprint());
  });
}
