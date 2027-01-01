import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/indexing/services/release_index_builder_cli.dart';
import 'package:otzaria/search/seforim/library_index_job.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:path/path.dart' as p;
import 'package:otzaria_search/otzaria_search.dart';
import 'package:otzaria_search/seforim_db.dart'
    show IndexBuildProgress, IndexBuildStage;
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../../helpers/seforim_fixture_db.dart';
import '../../support/search_engine_test_init.dart';

Future<void> main() async {
  final engineReady = await tryInitSearchEngine();
  late StringBuffer out;
  late StringBuffer err;
  late Directory tmp;

  setUp(() {
    out = StringBuffer();
    err = StringBuffer();
    tmp = Directory.systemTemp.createTempSync('release_index_cli');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('missing arguments are a usage error', () async {
    final code = await ReleaseIndexBuilderCli.run(
      ['--library', 'x'],
      out: out,
      err: err,
    );
    expect(code, ReleaseIndexBuilderCliExitCode.usageError);
    expect(err.toString(), isNotEmpty);
  });

  test('--help prints usage and succeeds', () async {
    final code = await ReleaseIndexBuilderCli.run(
      ['--help'],
      out: out,
      err: err,
    );
    expect(code, ReleaseIndexBuilderCliExitCode.success);
    expect(out.toString(), contains('build-release-index'));
  });

  test('a failed build exits 1', () async {
    final code = await ReleaseIndexBuilderCli.run(
      ['--library=a', '--index=b', '--data=c'],
      out: out,
      err: err,
      build: (config, log) async => throw StateError('boom'),
    );
    expect(code, ReleaseIndexBuilderCliExitCode.buildFailed);
    expect(err.toString(), contains('boom'));
  });

  test('the build gets absolute paths and succeeds', () async {
    ReleaseIndexBuilderConfig? seen;
    final code = await ReleaseIndexBuilderCli.run(
      ['--library', 'a', '--index', 'b', '--data', 'c'],
      out: out,
      err: err,
      build: (config, log) async => seen = config,
    );
    expect(code, ReleaseIndexBuilderCliExitCode.success);
    expect(p.isAbsolute(seen!.indexPath), isTrue);
  });

  test('the progress log keeps a line per 500 books when the job sends '
      'fewer counts', () {
    // the job sends a count at most every 100ms, so a multiple of 500 rarely
    // comes; a line goes at the first count of each 500
    final lineOf = releaseProgressLines();
    const indexing = IndexBuildStage.indexing;
    final lines = [
      ?lineOf(const IndexBuildProgress(IndexBuildStage.updating, 0, 0)),
      for (final done in [0, 1, 137, 499, 503, 777, 1001, 1499, 1502, 2000])
        ?lineOf(IndexBuildProgress(indexing, done, 2001)),
      ?lineOf(const IndexBuildProgress(IndexBuildStage.merging, 0, 0)),
    ];
    expect(lines, [
      'updating 0/0',
      'indexing 0/2001',
      'indexing 503/2001',
      'indexing 1001/2001',
      'indexing 1502/2001',
      'indexing 2000/2001',
      'merging 0/0',
    ]);

    // a count for every book: the same lines as before, at 0, 500, 1000
    final everyBook = releaseProgressLines();
    expect(
      [
        for (var done = 0; done < 1200; done++)
          ?everyBook(IndexBuildProgress(indexing, done, 1200)),
      ],
      ['indexing 0/1200', 'indexing 500/1200', 'indexing 1000/1200'],
    );
  });

  test('index meta carries what the release pipeline checks', () {
    ReleaseIndexBuilderCli.writeIndexMeta(
      tmp.path,
      const IndexInfo(
        numLines: 1,
        positions: true,
        keepMarks: false,
        textParts: true,
      ),
    );
    final meta = jsonDecode(
      File(
        p.join(tmp.path, ReleaseIndexBuilderCli.indexMetaFileName),
      ).readAsStringSync(),
    );
    expect(meta, {
      'format': indexFormat,
      'schema_version': indexSchemaVersion,
      'engine_version': SeforimIndex.nativeVersion,
      'line_text_version': 4,
      'options': {'positions': true, 'keepMarks': false, 'textParts': true},
    });
  }, skip: engineReady ? false : searchEngineSkipReason);

  test('an empty library index is rejected', () {
    expect(
      () => ReleaseIndexBuilderCli.verifyReleaseIndex(tmp.path),
      throwsStateError,
    );
  });

  group('line-count completeness', () {
    void check({
      Map<int, int> lines = const {1: 7, 2: 3},
      int indexed = 10,
      required String? payload,
    }) => ReleaseIndexBuilderCli.checkLineCounts(
      lines: lines,
      indexed: indexed,
      payload: payload,
    );
    const state =
        '"db":"x","order":"a","line_ids":{},"format":"$indexSchemaVersion"';
    const books = '$state,"books":{"1":[5,7,0],"2":[6,3,0]}';

    test('equal counts pass', () {
      check(payload: '{"lines":10,$books}');
    });
    test('fewer indexed lines fail', () {
      expect(
        () => check(indexed: 9, payload: '{"lines":10,$books}'),
        throwsStateError,
      );
    });
    test('a build that fed fewer lines fails', () {
      expect(() => check(payload: '{"lines":9,$books}'), throwsStateError);
    });
    test('no payload or an empty catalogue fails', () {
      expect(() => check(payload: null), throwsStateError);
      expect(
        () => check(lines: {}, indexed: 0, payload: '{"lines":0}'),
        throwsStateError,
      );
    });
    test('a missing or different book record fails', () {
      for (final record in [
        '{"lines":10}',
        '{"lines":10,$state}',
        '{"lines":10,${books.replaceFirst('"db":"x"', '"db":""')}}',
        '{"lines":10,${books.replaceFirst(indexSchemaVersion, 'other')}}',
        '{"lines":10,${books.replaceFirst('line_ids', 'other')}}',
        '{"lines":10,$state,"books":{"1":[5,7,0]}}',
        '{"lines":10,$state,"books":{"1":[5,7,0],"2":[6,2,0]}}',
        '{"lines":10,$state,"books":{"1":[5,7,0],"3":[6,3,0]}}',
      ]) {
        expect(() => check(payload: record), throwsStateError);
      }
    });
  });

  group('a real build', () {
    late String library;
    late String database;
    late String index;
    final previousDataRoot = AppPaths.cachedDataRootPath;

    void sql(String statement, [List<Object?> args = const []]) {
      final db = sqlite3.sqlite3.open(database);
      try {
        db.execute(statement, args);
      } finally {
        db.close();
      }
    }

    setUp(() {
      library = p.join(tmp.path, 'library');
      index = p.join(tmp.path, 'index');
      Directory(library).createSync();
      database = p.join(library, DatabaseConstants.databaseFileName);
      File(
        SeforimFixtureDb.create(tmp, SeforimFixtureVariant.full),
      ).renameSync(database);
      sql('ALTER TABLE book ADD COLUMN contentHash INTEGER NOT NULL DEFAULT 0');
      sql('UPDATE book SET contentHash = id + 100');
      sql(
        'CREATE TABLE line_note (lineId INTEGER NOT NULL, '
        'noteIndex INTEGER NOT NULL, charPos INTEGER NOT NULL, '
        'hasMarker INTEGER NOT NULL, body TEXT NOT NULL, '
        'PRIMARY KEY (lineId, noteIndex)) WITHOUT ROWID',
      );
      sql(
        "INSERT INTO line_note VALUES (1, 0, 3, 0, 'הערהראשונה'), "
        "(1, 1, 5, 0, 'הערהשנייה'), (4, 0, 2, 0, 'הערהשלישית')",
      );
    });
    tearDown(() async {
      DatabaseLibraryProvider.instance.clearCache();
      await DatabaseLibraryProvider.instance.sqliteProvider.dispose();
      // סגירת המסד מחזיקה את המנוע סגור עד לפתיחה הבאה
      SeforimBackend.instance.releaseExternalWriteHold(reopened: false);
      AppPaths.debugOverrideDataRootPath(previousDataRoot);
    });

    Future<int> run() => ReleaseIndexBuilderCli.run(
      [
        ...['--library', library],
        ...['--index', index],
        ...['--data', p.join(tmp.path, 'data')],
      ],
      out: out,
      err: err,
    );

    test('footnotes do not count as lines, and the output is what the '
        'pipeline reads', () async {
      expect(await run(), 0, reason: '$err');
      expect(
        out.toString(),
        matches(RegExp(r'^נמצאו 2 ספרים', multiLine: true)),
      );
      expect(out.toString(), contains('2 ספרים, 5 שורות ו-3 הערות שוליים'));
      expect(Directory(p.join(index, 'user')).existsSync(), isFalse);
      expect(
        File(
          p.join(index, ReleaseIndexBuilderCli.indexMetaFileName),
        ).existsSync(),
        isTrue,
      );

      // אצל המשתמש תאריך המסד שונה: האינדקס מתאים כמות שהוא
      File(database).setLastModifiedSync(DateTime(2020));
      final libraryIndex = p.join(index, 'library');
      final needs = await prepareLibraryIndex(
        database,
        libraryIndex,
        SeforimBackend.indexOptions,
        const [],
      );
      expect(needs.build, isFalse);
      expect(needs.toWrite, isEmpty);
      final built = SeforimIndex.open(libraryIndex);
      addTearDown(built.close);
      final hits = built.count(SearchOptions(terms: [WordSpec('הערהשנייה')]));
      expect(hits.byBook, {1: 1}, reason: 'a footnote is part of its line');
    });

    test('a database newer than this version is refused by name', () async {
      sql("INSERT INTO schema_meta VALUES ('db_schema_version', '99')");
      expect(await run(), 1);
      expect(err.toString(), contains('בסכמה 99'));
      expect(Directory(p.join(index, 'library')).existsSync(), isFalse);
    });

    group('verifyIndexComplete', () {
      late String built;
      setUp(() {
        built = p.join(tmp.path, 'built');
        LibraryIndexJob.runHere(
          dbPath: database,
          dir: built,
          options: SeforimBackend.indexOptions,
          order: const [2, 1],
        );
      });

      void verify([List<String> books = const ['id:1', 'id:2']]) =>
          ReleaseIndexBuilderCli.verifyIndexComplete(
            built,
            database,
            libraryBooks: books,
            log: out.writeln,
          );
      Matcher fails(String text) => throwsA(
        isA<StateError>().having((e) => e.message, 'message', contains(text)),
      );

      test('a whole index passes', () => verify());
      test('a library book that is not in the database fails', () {
        expect(() => verify(['id:1', 'id:3']), fails('id:3'));
      });
      test('an index whose last merge did not end fails', () {
        final index = SeforimIndex.open(built, noMerge: true);
        index.recordBackgroundMerge(null);
        index.close();
        expect(() => verify(), fails('מיזוג'));
      });
      test('a book recorded with another content hash fails', () {
        sql('UPDATE book SET contentHash = 5 WHERE id = 2');
        expect(() => verify(), fails('רישום הספרים'));
      });
      test('a line that is not in the index fails', () {
        sql(
          "INSERT INTO line (id, bookId, lineIndex, content) "
          "VALUES (6, 2, 2, 'חדשה')",
        );
        expect(() => verify(), fails('{2: 1}'));
      });
      test('a line indexed under another book fails', () {
        sql('UPDATE line SET bookId = 1 WHERE id = 5');
        expect(() => verify(), fails('{1: 1}'));
      });
      test('an indexed line that is not in the database fails', () {
        sql('DELETE FROM line_note WHERE lineId = 4');
        sql('DELETE FROM line WHERE id = 4');
        expect(() => verify(), fails('במסד 4 שורות'));
      });
      test('a footnote that cannot be read fails', () {
        sql("UPDATE line_note SET body = x'00ff' WHERE lineId = 4");
        expect(() => verify(), fails('רק 2 מתוך 3'));
      });
      test('a footnote of a line that does not exist fails', () {
        sql("INSERT INTO line_note VALUES (77, 0, 0, 0, 'יתומה')");
        expect(() => verify(), fails('רק 3 מתוך 4'));
      });
    });
  }, skip: engineReady ? false : searchEngineSkipReason);
}
