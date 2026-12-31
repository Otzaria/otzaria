import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/migration/database/line_content_codec.dart';
import 'package:otzaria/search/seforim/library_index_job.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria_search/otzaria_search.dart';
import 'package:otzaria_search/seforim_db.dart' show IndexBuildCancelled;
import 'package:path/path.dart' as p;

import '../../support/search_engine_test_init.dart';
import '../../support/small_seforim_library.dart';
import '../../support/zstd_test_lib.dart';

const _books = 6;
const _order = [1, 2, 3, 4, 5, 6];

/// העבודה עצמה, על ה-isolate של הבדיקה: כל עצירה ושינוי נופלים בין שני ספרים
/// ידועים.
void main() {
  late SmallSeforimLibrary library;
  late bool engine;
  setUpAll(() async => engine = await tryInitSearchEngine());
  setUp(() async {
    if (engine) library = await SmallSeforimLibrary.create(books: _books);
  });
  tearDown(() async {
    if (engine) await library.dispose();
  });

  Future<LibraryIndexNeeds> needs([List<int> order = _order]) =>
      prepareLibraryIndex(
        library.dbPath,
        library.libraryIndex,
        SeforimBackend.indexOptions,
        order,
      );

  /// הספרים שהעבודה קראה, בסדר הקריאה, לפי המונה שלה.
  List<(int, int)> run({
    List<int> order = _order,
    void Function(LibraryIndexJob job, int done)? onBook,
  }) {
    final seen = <(int, int)>[];
    LibraryIndexJob.runHere(
      dbPath: library.dbPath,
      dir: library.libraryIndex,
      options: SeforimBackend.indexOptions,
      order: order,
      buildLinesPerCommit: 1,
      onBook: (job, progress) {
        seen.add((progress.done, progress.total));
        onBook?.call(job, progress.done);
      },
    );
    return seen;
  }

  Map<String, dynamic> payload() {
    final index = SeforimIndex.openReadOnly(library.libraryIndex);
    try {
      return jsonDecode(index.info().payload!) as Map<String, dynamic>;
    } finally {
      index.close();
    }
  }

  /// רישום של תוכנה אחרת באותו אינדקס.
  void writePayload(Map<String, dynamic> payload) {
    final index = SeforimIndex.open(library.libraryIndex, noMerge: true);
    index.openWriter(heapBytes: 30000000, threads: 1)
      ..commit(jsonEncode(payload))
      ..close();
    index.close();
  }

  /// מזהי השורות באינדקס, בסדר הקטלוג.
  List<int> lineIds([String query = 'שורה']) {
    final index = SeforimIndex.openReadOnly(library.libraryIndex);
    try {
      final session = index.search(
        SearchOptions(terms: [WordSpec(query)]),
      );
      final ids = [for (final h in session.hits(0, 1000)) h.lineId];
      session.close();
      return ids;
    } finally {
      index.close();
    }
  }

  List<int> linesOf(Iterable<int> books) => [
    for (final book in books)
      for (var i = 0; i < 5; i++) SmallSeforimLibrary.lineId(book, i),
  ];

  test(
    'a library without an index gets an empty one that needs a build',
    () async {
      if (!engine) return markTestSkipped(searchEngineSkipReason);
      final before = await needs();
      expect(before.build, isTrue);
      expect(before.staleBooks, isEmpty);
      expect(lineIds(), isEmpty);

      expect(run(), [for (var i = 0; i < _books; i++) (i, _books)]);
      expect(lineIds(), linesOf(_order));
      final after = await needs();
      expect((after.build, after.update), (false, false));
    },
  );

  test('a build that stopped goes on from the books it wrote', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    await needs();
    expect(
      () => run(onBook: (job, done) => done == 3 ? job.cancel() : null),
      throwsA(isA<IndexBuildCancelled>()),
    );
    final stopped = await needs();
    expect(stopped.build, isTrue);
    expect(stopped.toWrite, hasLength(lessThan(_books)));
    // מה שנכתב כבר נמצא בחיפוש, ורק הוא
    final written = _order.where((b) => !stopped.toWrite.contains(b)).toList();
    expect(lineIds(), linesOf(written));

    expect(run().first, (written.length, _books));
    expect(lineIds(), linesOf(_order));
    expect((await needs()).build, isFalse);
  });

  test(
    'a database that changes under the build is never recorded as built',
    () async {
      if (!engine) return markTestSkipped(searchEngineSkipReason);
      await needs();
      expect(
        () => run(
          onBook: (job, done) {
            if (done != 3) return;
            library.edit(
              (db) =>
                  SmallSeforimLibrary.writeBook(db, 1, ['שורה חדשה', 'עוד']),
            );
          },
        ),
        throwsA(isA<LibraryDatabaseChanged>()),
      );
      final left = await needs();
      expect(left.build, isTrue);
      expect(left.staleBooks, {1});

      run();
      expect(lineIds('חדשה'), [SmallSeforimLibrary.lineId(1, 0)]);
      expect(lineIds(), [
        SmallSeforimLibrary.lineId(1, 0),
        ...linesOf([2, 3, 4, 5, 6]),
      ]);
    },
  );

  test('only the changed, new and removed books are written', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    await needs();
    run();
    library.edit((db) {
      SmallSeforimLibrary.writeBook(db, 2, ['שורה אחרת']);
      SmallSeforimLibrary.writeBook(db, 9, ['שורה נוספת'], order: 9);
      db
        ..execute('DELETE FROM line WHERE bookId = 4')
        ..execute('DELETE FROM book WHERE id = 4');
    });
    final changed = await needs();
    expect((changed.build, changed.update), (false, true));
    expect(changed.staleBooks, {2, 4});
    expect(changed.toWrite, {2, 9});

    expect(run(), [(0, 2), (1, 2)]);
    expect(lineIds(), [
      ...linesOf([1]),
      SmallSeforimLibrary.lineId(2, 0),
      ...linesOf([3, 5, 6]),
      SmallSeforimLibrary.lineId(9, 0),
    ]);
    expect((await needs()).update, isFalse);
  });

  test('a book whose lines only got other ids is written again', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    await needs();
    run();
    // אותו טקסט ואותה חתימת תוכן; רק מזהי השורות זזו
    library.edit(
      (db) => db.execute('UPDATE line SET id = id + 500 WHERE bookId = 3'),
    );
    final changed = await needs();
    expect(changed.staleBooks, {3});

    // קטיעה אחרי שהמזהים החדשים נרשמו אינה משכיחה את הספר
    expect(
      () => run(onBook: (job, _) => throw const _Killed()),
      throwsA(isA<_Killed>()),
    );
    expect((await needs()).staleBooks, {3});

    expect(run(), [(0, 1)]);
    expect(lineIds(), [
      ...linesOf([1, 2]),
      for (final id in linesOf([3])) id + 500,
      ...linesOf([4, 5, 6]),
    ]);
    expect((await needs()).update, isFalse);
  });

  test(
    'another program that updated the index did not check line ids',
    () async {
      if (!engine) return markTestSkipped(searchEngineSkipReason);
      await needs();
      run();
      library.edit(
        (db) => db.execute('UPDATE line SET id = id + 500 WHERE bookId = 3'),
      );
      writePayload(payload()..['db'] = libraryFingerprint(library.dbPath));

      expect((await needs()).staleBooks, {3});
      run();
      expect(lineIds().toSet(), {
        ...linesOf([1, 2, 4, 5, 6]),
        for (final id in linesOf([3])) id + 500,
      });
      expect((await needs()).update, isFalse);
    },
  );

  test('another book order writes no book', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    await needs();
    run();
    const reversed = [6, 5, 4, 3, 2, 1];
    final changed = await needs(reversed);
    expect((changed.build, changed.update), (false, true));
    expect(changed.staleBooks, isEmpty);

    expect(run(order: reversed), isEmpty);
    expect(lineIds(), linesOf(reversed));
    expect((await needs(reversed)).update, isFalse);
  });

  test(
    'a row that cannot be read is an empty line, read again after a change',
    () async {
      if (!engine) return markTestSkipped(searchEngineSkipReason);
      final zstd = openZstdForTests();
      if (zstd == null) return markTestSkipped('no libzstd');
      final openLibrary = LineContentCodec.openLibrary;
      LineContentCodec.openLibrary = () => zstd;
      addTearDown(() => LineContentCodec.openLibrary = openLibrary);
      final damaged = SmallSeforimLibrary.lineId(2, 1);
      library.edit(
        (db) => db
          ..execute(
            'CREATE TABLE zstd_dict (id INTEGER PRIMARY KEY, dict BLOB)',
          )
          ..execute('INSERT INTO zstd_dict VALUES (1, ?)', [
            File(
              'test/fixtures/line_content_codec/dict.zdict',
            ).readAsBytesSync(),
          ])
          ..execute('UPDATE line SET content = ? WHERE id = ?', [
            Uint8List.fromList([1, 2, 3]),
            damaged,
          ]),
      );
      await needs();
      run();
      expect(lineIds(), linesOf(_order)..remove(damaged));
      expect((await needs()).update, isFalse);

      library.edit(
        (db) => db.execute('UPDATE line SET content = ? WHERE id = ?', [
          'שורה שתוקנה',
          damaged,
        ]),
      );
      expect((await needs()).staleBooks, {2});
      run();
      expect(lineIds(), linesOf(_order));
    },
  );

  test('a book with too many damaged rows is not recorded as built', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    library.edit((db) {
      SmallSeforimLibrary.writeBook(db, 2, List.filled(150, 'שורה'));
      db.execute('UPDATE line SET content = ? WHERE bookId = 2', [
        Uint8List.fromList([1, 2, 3]),
      ]);
    });
    await needs();
    expect(run, throwsFormatException);
    final left = await needs();
    expect(left.build, isTrue);
    expect(left.toWrite, contains(2));
  });

  test(
    'a database without content hashes is indexed, and again when it changes',
    () async {
      if (!engine) return markTestSkipped(searchEngineSkipReason);
      library.edit(
        (db) => db.execute('ALTER TABLE book DROP COLUMN contentHash'),
      );
      await needs();
      run();
      expect(lineIds(), linesOf(_order));
      expect((await needs()).update, isFalse);

      library.edit(
        (db) => db.execute("UPDATE line SET content = 'חדשה' WHERE id = 1000"),
      );
      expect((await needs()).staleBooks, _order.toSet());
      run();
      expect(lineIds('חדשה'), [1000]);
    },
  );

  test('damaged index files are replaced by an empty index', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    for (final damage in <void Function(File meta)>[
      (meta) => meta.writeAsStringSync('{'),
      (meta) => meta.deleteSync(),
    ]) {
      await needs();
      run();
      damage(File(p.join(library.libraryIndex, 'meta.json')));
      expect((await needs()).build, isTrue);
      expect(lineIds(), isEmpty);
    }
  });

  test('a ready index of the same database is used as it is', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    await needs();
    run();
    final before = payload();
    final shipped = Directory(library.libraryIndex);
    final moved = shipped.renameSync(p.join(library.indexRoot, 'shipped'));
    moved.renameSync(library.libraryIndex);
    final files = {
      for (final f in Directory(library.libraryIndex).listSync())
        f.path: f.statSync().modified,
    };
    final ready = await needs();
    expect((ready.build, ready.update), (false, false));
    expect(run(), isEmpty);
    expect(payload(), before);
    for (final MapEntry(:key, :value) in files.entries) {
      if (key.endsWith('.lock')) continue;
      expect(File(key).statSync().modified, value, reason: key);
    }
  });

  test('a downloaded library, with another date: no book is written', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    await needs();
    run();
    final before = payload();
    final segments = library.indexFiles()..remove('meta.json');
    File(library.dbPath).setLastModifiedSync(DateTime.utc(2020));

    final downloaded = await needs();
    expect((downloaded.build, downloaded.update), (false, true));
    expect(downloaded.staleBooks, isEmpty);
    expect(run(), isEmpty);
    expect(payload()['books'], before['books']);
    expect(payload()['order'], before['order']);
    expect(library.indexFiles()..remove('meta.json'), segments);
    expect((await needs()).update, isFalse);
  });

  test('an index without the record of its books is built again', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    await needs();
    run();
    writePayload(payload()..remove('books'));

    expect((await needs()).build, isTrue);
    expect(lineIds(), isEmpty);
    run();
    expect(lineIds(), linesOf(_order));
  });

  test('an index of another format of the engine is built again', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    await needs();
    run();
    writePayload(payload()..['format'] = 'tantivy0');

    expect((await needs()).build, isTrue);
    expect(lineIds(), isEmpty);
    run();
    expect(lineIds(), linesOf(_order));
    expect(payload()['format'], indexSchemaVersion);
  });

  test('a build sends the first and the last book, not every book', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    final interval = LibraryIndexJob.progressInterval;
    LibraryIndexJob.progressInterval = const Duration(hours: 1);
    addTearDown(() => LibraryIndexJob.progressInterval = interval);
    await needs();
    final counted = <(int, int)>[];
    await LibraryIndexJob.start(
      dbPath: library.dbPath,
      dir: library.libraryIndex,
      options: SeforimBackend.indexOptions,
      order: _order,
      build: true,
      onProgress: (p) {
        if (p.total > 0) counted.add((p.done, p.total));
      },
    ).done;
    expect(counted, [(0, _books), (_books - 1, _books)]);
    expect(lineIds(), linesOf(_order));
  });
}

class _Killed implements Exception {
  const _Killed();
}
