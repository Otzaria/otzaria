import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' show FontFeature;

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/migration/database/line_content_codec.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/tzurat_hadaf/repository/integrated_page_database.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_fonts.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:otzaria/tzurat_hadaf/utils/fixed_page_source_index.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../support/zstd_test_lib.dart';
import 'integrated_page_test_support.dart';

/// רושם את השאילתות על טבלת העמודים.
class _RecordingConnection extends IntegratedConnection {
  _RecordingConnection(super.db);

  final pageQueries = <String>{};

  @override
  ResultSet select(String sql, [List<Object?> parameters = const []]) {
    if (sql.contains('fixed_page_page')) pageQueries.add(sql);
    return super.select(sql, parameters);
  }
}

// אם קריאת גופן שולחת את אינדקס העמודים ל־isolate, השליחה תיכשל.
class _LocalTract extends DafTract {
  _LocalTract(this.port) : super('local', 0, 0);
  final ReceivePort port;
}

void main() {
  late IntegratedPageFixture fixture;
  setUp(() {
    fixture = IntegratedPageFixture();
  });
  tearDown(() {
    fixture.close();
  });

  test(
    'nested runtime reset cannot release an external library write hold',
    () async {
      await TalmudDafRepository.holdForLibraryWrite();
      try {
        await TalmudDafRepository.withLibraryReadHold(() async {
          expect(TalmudDafRepository.libraryWriting, isTrue);
        });
        expect(TalmudDafRepository.libraryWriting, isTrue);
      } finally {
        TalmudDafRepository.resumeAfterLibraryWrite();
      }
      expect(TalmudDafRepository.libraryWriting, isFalse);
    },
  );

  test('failed runtime-reset callback releases its temporary hold', () async {
    await expectLater(
      TalmudDafRepository.withLibraryReadHold(() async {
        throw StateError('reset failed');
      }),
      throwsStateError,
    );
    expect(TalmudDafRepository.libraryWriting, isFalse);
  });

  test(
    'library write drains in-flight page reads and retires cached readers',
    () async {
      final repository = await TalmudDafRepository.acquire(fixture.path);
      final ref = repository.pages(repository.tracts.first.name).first;
      final loading = repository.load(ref);
      final rejected = expectLater(loading, throwsStateError);
      await TalmudDafRepository.holdForLibraryWrite();
      try {
        await rejected;
        expect(repository.isClosed, isTrue);
        await expectLater(
          TalmudDafRepository.acquire(fixture.path),
          throwsA(isA<TalmudDafMissingDataException>()),
        );
      } finally {
        TalmudDafRepository.resumeAfterLibraryWrite();
        await repository.release();
      }
      final fresh = await TalmudDafRepository.acquire(fixture.path);
      try {
        expect(identical(fresh, repository), isFalse);
        expect((await fresh.load(ref)).page, ref.page);
      } finally {
        await fresh.release();
      }
    },
  );

  test('integrated reader supports overlapping page loads', () async {
    final repository = await TalmudDafRepository.acquire(fixture.path);
    addTearDown(repository.release);
    final ref = repository.pages(repository.tracts.first.name).first;

    final pages = await Future.wait([
      repository.load(ref),
      repository.load(ref),
    ]);
    expect(pages.map((page) => page.page), [ref.page, ref.page]);
  });

  test('runtime reset drains reads from an already released reader', () async {
    final repository = await TalmudDafRepository.acquire(fixture.path);
    final ref = repository.pages(repository.tracts.first.name).first;
    var settled = false;
    final rejected = expectLater(
      repository.load(ref).whenComplete(() => settled = true),
      throwsStateError,
    );
    await repository.release();

    await TalmudDafRepository.withLibraryReadHold(() async {
      expect(settled, isTrue);
    });
    await rejected;
  });

  test('legacy library without fixed-page tables has no integrated index', () {
    final path = '${fixture.directory.path}/legacy.db';
    final db = sqlite3.open(path);
    db.execute('CREATE TABLE book(id INTEGER PRIMARY KEY)');
    db.dispose();
    expect(readIntegratedPageIndex(path), isNull);
  });

  test(
    'official Rambam, Kesef Mishneh and future source share one indexed page',
    () {
      final index = fixture.index;
      expect(index.tracts, hasLength(1));
      final refs = index.pages.values.single;
      final sourceIndex = FixedPageSourceIndex(index.coverage, refs);
      for (final source in integratedTestSources) {
        final book = TextBook(
          id: source.$1,
          title: source.$2,
          categoryPath: 'מקור כללי',
        );
        expect(sourceIndex.forBook(book).single.page, refs.single);
      }
      final page = fixture.load(refs.single);
      expect(page.tract, refs.single.tract);
      expect(page.page, 'א');
      expect(index.coverage.verify(page), hasLength(3));
    },
  );

  test('volume identity cannot collide across editions', () {
    fixture.edition('future-edition');
    final index = fixture.index;
    expect(index.tracts, hasLength(2));
    expect(index.pages.keys.toSet(), hasLength(2));
    expect(index.hashes, hasLength(2));
    for (final entry in index.pages.entries) {
      expect(fixture.load(entry.value.single).tract, entry.key);
    }
  });

  test('an edition pinned to Frank Ruehl is drawn in it', () {
    fixture.edition(
      'mishna-berura',
      fonts: {'FrankRuehlCLM-Medium.ttf': 'digest'},
    );
    final faces = fixture.index.squareFaces;
    expect(
      faces[jsonEncode(['mishna-berura', 'הלכות תשובה'])],
      DafSquareFace.frankRuehl,
    );
    expect(faces[jsonEncode(['rambam', 'הלכות תשובה'])], isNull);
  });

  test('page ordinals determine volume page order', () {
    fixture.page(page: 'ג', ordinal: 2);
    fixture.page(page: 'ב', ordinal: 1);
    expect(fixture.index.pages.values.single.map((p) => p.page), [
      'א',
      'ב',
      'ג',
    ]);
  });

  test('unsupported edition format is excluded', () {
    fixture.db.execute('UPDATE fixed_page_edition SET formatVersion=3');
    expect(fixture.index.pages, isEmpty);
  });

  test('an edition is shown only when this renderer is new enough', () {
    final fontData = Uint8List.fromList([1, 2, 3]);
    fixture.font('Face', fontData);
    final fontSha = sha256.convert(fontData).toString();
    final ref = fixture.ref;
    final hash = fixture.index.hashes.values.single;
    for (final version in ['0.9.0', kDafRendererVersion, '0.10.0-beta']) {
      fixture.setRequiredRenderer(version);
      expect(fixture.index.pages, isNotEmpty, reason: version);
      expect(fixture.index.fonts, isNotEmpty, reason: version);
      expect(
        loadIntegratedFont(fixture.path, 'rambam', 'Face', fontSha),
        fontData,
      );
    }
    final parts = kDafRendererVersion.split('.').map(int.parse).toList();
    final next = [parts[0], parts[1], parts[2] + 1].join('.');
    for (final Object? version in [
      next,
      '1.0.0',
      'abc',
      '0.10',
      3,
      null,
    ]) {
      fixture.setRequiredRenderer(version);
      expect(fixture.index.pages, isEmpty, reason: '$version');
      expect(fixture.index.fonts, isEmpty, reason: '$version');
      expect(
        () => fixture.load(ref, expectedHash: hash),
        throwsStateError,
        reason: '$version',
      );
      expect(
        () => loadIntegratedFont(fixture.path, 'rambam', 'Face', fontSha),
        throwsStateError,
      );
    }
  });

  test('loading a page or font checks only its own edition', () {
    final fontData = Uint8List.fromList([1, 2, 3]);
    fixture.font('Face', fontData);
    final fontSha = sha256.convert(fontData).toString();
    final ref = fixture.ref;
    final hash = fixture.index.hashes.values.single;
    fixture.db.execute(
      "INSERT INTO fixed_page_edition VALUES('broken','broken',1,'{not json','input-1','input-1')",
    );
    fixture.db.execute(
      "INSERT INTO fixed_page_dependency VALUES('broken',101,'1010')",
    );
    expect(fixture.load(ref, expectedHash: hash).page, ref.page);
    expect(
      loadIntegratedFont(fixture.path, 'rambam', 'Face', fontSha),
      fontData,
    );
  });

  test('unsupported payload format fails when page is loaded', () {
    final payload = fixture.payload()..['v'] = 3;
    final data = jsonEncode(payload);
    fixture.db.execute('UPDATE fixed_page_page SET payload=?,payloadSha256=?', [
      data,
      DafSourceCoverage.textHash(data),
    ]);
    expect(
      () => fixture.load(fixture.ref),
      throwsA(isA<DafVersionException>()),
    );
  });

  group('source books', () {
    Set<(int, String)> fromIndex() => {
      for (final runs in fixture.index.coverage.pages.values)
        for (final run in runs)
          if (run.source != null) (run.source!.bookId, run.source!.title),
    };

    test('match the sources the page index covers', () {
      expect(fixture.sourceBooks, {
        for (final source in integratedTestSources) (source.$1, source.$2),
      });
      expect(fixture.sourceBooks, fromIndex());
    });

    test('a recipe book on no page is not a source book', () {
      fixture.db.execute("INSERT INTO book VALUES(104,'ספר בלי עמוד',1040)");
      fixture.db.execute(
        "INSERT INTO fixed_page_dependency VALUES('rambam',104,'1040')",
      );
      fixture.db.execute(
        "UPDATE fixed_page_edition SET recipeJson=json_set(recipeJson,'\$.books',json('[101,102,103,104]'))",
      );
      expect(fixture.index.pages, isNotEmpty);
      final books = fixture.sourceBooks;
      expect(books.map((book) => book.$1), isNot(contains(104)));
      expect(books, fromIndex());
    });

    test('a run without a source and a stale edition add nothing', () {
      final coverage = fixture.coverage()
        ..add({
          'element': 0,
          'run': 99,
          'textSha256': 'unrestricted',
          'reviewedUnrestricted': true,
          'source': null,
        });
      fixture.db.execute('UPDATE fixed_page_page SET coverageJson=?', [
        jsonEncode(coverage),
      ]);
      fixture.db.execute(
        "INSERT INTO book VALUES(104,'ספר במהדורה מיושנת',1040)",
      );
      fixture.db.execute(
        "INSERT INTO fixed_page_edition VALUES('stale','stale',1,'{}','new','old')",
      );
      fixture.db.execute(
        "INSERT INTO fixed_page_page VALUES('stale','כרך','א',0,'{}','x',?)",
        [
          jsonEncode([
            {
              'source': {'bookId': 104, 'title': 'ספר במהדורה מיושנת'},
            },
          ]),
        ],
      );
      expect(fixture.sourceBooks, {
        for (final source in integratedTestSources) (source.$1, source.$2),
      });
    });

    test('a stale edition or a library without editions has none', () {
      fixture.db.execute('UPDATE fixed_page_edition SET builtInputHash=NULL');
      expect(fixture.sourceBooks, isEmpty);
      fixture.db.execute('DROP TABLE fixed_page_font');
      fixture.db.execute('DROP TABLE fixed_page_page');
      fixture.db.execute('DROP TABLE fixed_page_dependency');
      fixture.db.execute('DROP TABLE fixed_page_edition');
      expect(fixture.sourceBooks, isEmpty);
    });
  });

  group('page order', () {
    // האינדקס נוסף לסכמה מאוחר יותר, ולכן יש ספריות בלעדיו.
    for (final indexed in [false, true]) {
      test(
        'is by volume and ordinal, ${indexed ? 'with' : 'without'} the index',
        () {
          if (indexed) fixture.readOrderIndex();
          for (final (page, ordinal) in [('ד', 3), ('ב', 1), ('ג', 2)]) {
            fixture.page(page: page, ordinal: ordinal);
          }
          for (final (page, ordinal) in [('ב', 0), ('א', 1)]) {
            fixture.page(volume: 'הלכות אבל', page: page, ordinal: ordinal);
          }
          final index = fixture.index;
          expect(index.invalidEditions, isEmpty);
          expect(
            {
              for (final MapEntry(:key, :value) in index.pages.entries)
                (jsonDecode(key) as List).last: [
                  for (final ref in value) (ref.page, ref.ord),
                ],
            },
            {
              'הלכות אבל': [('ב', 0), ('א', 1)],
              integratedTestVolume: [('א', 0), ('ב', 1), ('ג', 2), ('ד', 3)],
            },
          );
          expect(
            index.pages.keys.map((key) => (jsonDecode(key) as List).last),
            ['הלכות אבל', integratedTestVolume],
          );
        },
      );
    }

    test('is read from the indexes alone, without the page contents', () {
      fixture.readOrderIndex();
      final db = _RecordingConnection(fixture.db);
      expect(readIntegratedIndexFrom(db)!.pages, isNotEmpty);
      expect(db.pageQueries, isNotEmpty);
      for (final sql in db.pageQueries) {
        final plan = [
          for (final row in fixture.db.select('EXPLAIN QUERY PLAN $sql', [
            'rambam',
          ]))
            row['detail'] as String,
        ].where((step) => step.startsWith(RegExp('SEARCH|SCAN')));
        expect(plan, isNotEmpty, reason: sql);
        expect(plan, everyElement(contains('COVERING INDEX')), reason: sql);
      }
    });
  });

  group('a malformed edition hides only itself', () {
    final zstd = openZstdForTests();
    const good = {'rambam'};
    final volume = integratedTestVolume;

    /// מוסיף את המהדורה `broken`, שספר 104 מופיע רק בעמודיה, וקודמת בסדר לשאר.
    void addBroken({int format = 1}) {
      fixture.db.execute("INSERT INTO book VALUES(104,'ספר פגום',1040)");
      fixture.edition('broken', format: format);
      fixture.page(edition: 'broken', page: 'ב', ordinal: 1, format: format);
      fixture.db.execute(
        "UPDATE fixed_page_edition SET recipeJson=json_set(recipeJson,'\$.books',json('[101,102,103,104]')) WHERE id='broken'",
      );
      fixture.db.execute(
        "INSERT INTO fixed_page_dependency VALUES('broken',104,'1040')",
      );
      final coverage = fixture.coverage(format: format);
      final added = coverage.first;
      ((added['source'] ?? added) as Map)
        ..['bookId'] = 104
        ..['title'] = 'ספר פגום';
      fixture.db.execute(
        "UPDATE fixed_page_page SET coverageJson=? WHERE editionId='broken'",
        [jsonEncode(coverage)],
      );
    }

    Set<String> editions() => {
      for (final tract in fixture.index.pages.keys)
        (jsonDecode(tract) as List).first as String,
    };

    /// שתי הקריאות מסכימות: המהדורה הפגומה מוסתרת בשתיהן, והשאר נשארות.
    void expectOnlyBrokenHidden(String reason) {
      final index = fixture.index;
      final books = readIntegratedSourceBooks(fixture.path);
      expect(editions(), good, reason: reason);
      expect(index.invalidEditions.keys, ['broken'], reason: reason);
      expect(books.invalidEditions, index.invalidEditions, reason: reason);
      expect(books.books, {
        for (final source in integratedTestSources) (source.$1, source.$2),
      }, reason: reason);
      expect(
        fixture.load(index.pages[jsonEncode(['rambam', volume])]!.single).page,
        'א',
      );
    }

    test('two valid editions are both offered', () {
      addBroken();
      expect(editions(), {...good, 'broken'});
      expect(fixture.sourceBooks, contains((104, 'ספר פגום')));
      expect(fixture.index.invalidEditions, isEmpty);
      expect(readIntegratedSourceBooks(fixture.path).invalidEditions, isEmpty);
    });

    test('a recipe that is not JSON or has no book list', () {
      addBroken();
      final font = Uint8List.fromList([1, 2, 3]);
      fixture.font('Face', font);
      fixture.font('Face', font, edition: 'broken');
      for (final recipe in ['{oops', '', '[]', '7', '{"books":7}']) {
        fixture.db.execute(
          "UPDATE fixed_page_edition SET recipeJson=? WHERE id='broken'",
          [recipe],
        );
        expectOnlyBrokenHidden(recipe);
        expect(fixture.index.fonts.keys, [
          jsonEncode(['rambam', volume]),
        ]);
      }
    });

    test('invalid edition title or page volume hides only that edition', () {
      addBroken();
      fixture.db.execute(
        "UPDATE fixed_page_edition SET title=x'41' WHERE id='broken'",
      );
      expectOnlyBrokenHidden('title is a blob');
      fixture.db.execute(
        "UPDATE fixed_page_edition SET title='כותרת' WHERE id='broken'",
      );
      fixture.db.execute(
        "UPDATE fixed_page_page SET volume=x'41' WHERE editionId='broken'",
      );
      expectOnlyBrokenHidden('volume is a blob');
      fixture.db.execute(
        "UPDATE fixed_page_page SET volume=? WHERE editionId='broken'",
        [volume],
      );
      // עמוד יחיד בכרך: המספר שלו תקין, ורק סוג העמודה פוסל.
      fixture.db.execute(
        "UPDATE fixed_page_page SET volume=x'41',ordinal=0 WHERE editionId='broken' AND page='ב'",
      );
      expectOnlyBrokenHidden('the volume of one page is a blob');
      fixture.db.execute(
        "UPDATE fixed_page_page SET volume=?,ordinal=1 WHERE editionId='broken' AND page='ב'",
        [volume],
      );
      expect(fixture.index.invalidEditions, isEmpty);
      fixture.db.execute(
        "UPDATE fixed_page_page SET page=x'41' WHERE editionId='broken' AND ordinal=1",
      );
      expectOnlyBrokenHidden('page is a blob');
    });

    for (final column in ['page', 'volume']) {
      test('invalid UTF-8 in $column hides only that edition', () {
        addBroken();
        fixture.readOrderIndex();
        fixture.db.execute(
          "UPDATE fixed_page_page SET $column=CAST(x'ff' AS TEXT) "
          "WHERE editionId='broken' AND ordinal=0",
        );

        expectOnlyBrokenHidden('invalid UTF-8 in $column');
        final reader = IntegratedConnection.open(
          fixture.path,
          persistent: true,
        );
        addTearDown(reader.close);
        final index = reader.read(() => readIntegratedIndexFrom(reader))!;
        expect(index.editions.keys.toSet(), good);
        expect(index.invalidEditions.keys, ['broken']);

        // כשאין מהדורה נוספת אחריה, הכשל עדיין משחרר את נעילת הקריאה.
        fixture.db.execute(
          "UPDATE fixed_page_edition SET builtInputHash='stale' WHERE id='rambam'",
        );
        final brokenOnly = reader.read(() => readIntegratedIndexFrom(reader))!;
        expect(brokenOnly.editions, isEmpty);
        expect(brokenOnly.invalidEditions.keys, ['broken']);
        fixture.db.execute(
          "UPDATE fixed_page_edition SET builtInputHash=inputHash WHERE id='rambam'",
        );
      });
    }

    test('a gap, a duplicate or a late start in page order', () {
      addBroken();
      for (final update in ['ordinal=2 WHERE ordinal=1', 'ordinal=0']) {
        fixture.db.execute(
          "UPDATE fixed_page_page SET $update${update.contains('WHERE') ? ' AND' : ' WHERE'} editionId='broken'",
        );
        expectOnlyBrokenHidden(update);
      }
      fixture.db.execute(
        "DELETE FROM fixed_page_page WHERE editionId='broken' AND page='ב'",
      );
      fixture.db.execute(
        "UPDATE fixed_page_page SET ordinal=1 WHERE editionId='broken'",
      );
      expectOnlyBrokenHidden('starts at 1');
    });

    for (final format in [1, 2]) {
      test('coverage both readers reject in format $format', () {
        addBroken(format: format);
        void store(Object? coverage) => fixture.db.execute(
          "UPDATE fixed_page_page SET coverageJson=? WHERE editionId='broken' AND page='ב'",
          [coverage],
        );
        for (final raw in [
          'x',
          '',
          '7',
          'null',
          '{}',
          '[7]',
          '[null]',
          '[[]]',
          '[{}]',
          // מחרוזת שאינה JSON אינה מפילה את השאילתה.
          '["x"]',
          '[""]',
        ]) {
          store(raw);
          expectOnlyBrokenHidden(raw);
        }
        store(Uint8List.fromList(utf8.encode('[]')));
        expectOnlyBrokenHidden('blob');

        // כל שדה נדרש, בלעדיו ובכל סוג זר.
        final template = fixture.coverage(format: format);
        final sourceKeys = IntegratedPageFixture.sourceKeys;
        for (final (key, inSource) in [
          if (format == 1)
            for (final key in ['element', 'run', 'textSha256']) (key, false),
          for (final key in sourceKeys) (key, true),
        ]) {
          for (final bad in [
            null,
            true,
            1.5,
            <int>[],
            <String, int>{},
            'text',
            5,
          ]) {
            final coverage = jsonDecode(jsonEncode(template)) as List;
            final entry = coverage.last as Map;
            final owner = inSource && format == 1
                ? entry['source'] as Map
                : entry;
            if (bad.runtimeType == owner[key].runtimeType) continue;
            owner[key] = bad;
            store(jsonEncode(coverage));
            expectOnlyBrokenHidden('$key=$bad');
            owner.remove(key);
            store(jsonEncode(coverage));
            expectOnlyBrokenHidden('without $key');
          }
        }
        for (final key in [
          if (format == 1) ...['element', 'run'],
          'bookId',
          'firstLine',
          'lastLine',
        ]) {
          store(
            jsonEncode(template).replaceFirst(
              RegExp('"$key":\\d+'),
              '"$key":99999999999999999999',
            ),
          );
          expectOnlyBrokenHidden('$key over 64 bits');
        }
        if (format == 1) {
          store('[{"element":0,"run":0,"textSha256":"x","source":5}]');
          expectOnlyBrokenHidden('source is not an object');
        }
      }, skip: format == 2 && zstd == null ? 'libzstd אינו זמין' : null);
    }

    test('an edition for a newer renderer is never parsed', () {
      addBroken();
      fixture.db.execute(
        "UPDATE fixed_page_edition SET recipeJson=json_set(recipeJson,'\$.reviewedArtifact.requiredRenderer','99.0.0') WHERE id='broken'",
      );
      fixture.db.execute(
        "UPDATE fixed_page_page SET coverageJson='unknown',ordinal=ordinal+5 WHERE editionId='broken'",
      );
      expect(editions(), good);
      expect(fixture.sourceBooks, hasLength(3));
      // זו אינה תקלה, ולכן אינה נרשמת ביומן.
      expect(fixture.index.invalidEditions, isEmpty);
      expect(readIntegratedSourceBooks(fixture.path).invalidEditions, isEmpty);
    });

    test('a malformed edition that is not current is not reported', () {
      addBroken();
      fixture.db.execute(
        "UPDATE fixed_page_edition SET recipeJson='{oops',builtInputHash='old' WHERE id='broken'",
      );
      expect(editions(), good);
      expect(fixture.index.invalidEditions, isEmpty);
    });

    test('a real database error is still thrown', () {
      fixture.db.execute('BEGIN EXCLUSIVE');
      expect(() => fixture.index, throwsA(isA<SqliteException>()));
      expect(() => fixture.sourceBooks, throwsA(isA<SqliteException>()));
      fixture.db.execute('ROLLBACK');

      final damaged = '${fixture.directory.path}/damaged.db';
      fixture.db.execute('VACUUM INTO ?', [damaged]);
      final bytes = File(damaged).readAsBytesSync();
      File(damaged).writeAsBytesSync(
        bytes..fillRange(4096, bytes.length, 0xff),
      );
      expect(
        () => readIntegratedPageIndex(damaged),
        throwsA(isA<SqliteException>()),
      );
      expect(
        () => readIntegratedSourceBooks(damaged),
        throwsA(isA<SqliteException>()),
      );
    });
  });

  test('stale or unbuilt edition is excluded', () {
    fixture.db.execute('UPDATE fixed_page_edition SET builtInputHash=NULL');
    expect(fixture.index.pages, isEmpty);
    fixture.db.execute("UPDATE fixed_page_edition SET builtInputHash='old'");
    expect(fixture.index.pages, isEmpty);
  });

  test('source content change or unknown hash excludes edition', () {
    for (final hash in [0, 999]) {
      fixture.db.execute('UPDATE book SET contentHash=? WHERE id=102', [hash]);
      expect(fixture.index.pages, isEmpty);
    }
  });

  test('missing source dependency excludes whole edition', () {
    fixture.db.execute('DELETE FROM fixed_page_dependency WHERE bookId=102');
    expect(fixture.index.pages, isEmpty);
  });

  test('deleted source cannot expose edition after dependency cascades', () {
    fixture.db.execute('DELETE FROM book WHERE id=102');
    expect(fixture.index.pages, isEmpty);
  });

  test('same dependency count with different identities is rejected', () {
    fixture.db.execute("INSERT INTO book VALUES(104,'אחר',1040)");
    fixture.db.execute(
      "UPDATE fixed_page_dependency SET bookId=104,contentHash='1040' WHERE bookId=102",
    );
    expect(fixture.index.pages, isEmpty);
  });

  test(
    'tampered payload bytes fail even when stored digest was not updated',
    () {
      final ref = fixture.ref;
      fixture.db.execute(
        "UPDATE fixed_page_page SET payload=replace(payload,'כל מצות שבתורה','טקסט שהוחלף')",
      );
      expect(() => fixture.load(ref), throwsStateError);
    },
  );

  test('captured digest rejects replacement page after index acquisition', () {
    final index = fixture.index;
    final ref = index.pages.values.single.single;
    final hash = index.hashes.values.single;
    final data = jsonEncode(fixture.payload()..['boldEm'] = 1.1);
    fixture.db.execute('UPDATE fixed_page_page SET payload=?,payloadSha256=?', [
      data,
      DafSourceCoverage.textHash(data),
    ]);
    expect(() => fixture.load(ref, expectedHash: hash), throwsStateError);
  });

  test('payload volume and page must match indexed identity', () {
    final data = jsonEncode(fixture.payload(volume: 'כרך זר'));
    fixture.db.execute('UPDATE fixed_page_page SET payload=?,payloadSha256=?', [
      data,
      DafSourceCoverage.textHash(data),
    ]);
    expect(() => fixture.load(fixture.ref), throwsStateError);
  });

  test('stale input after index acquisition fails at load', () {
    final index = fixture.index;
    final ref = index.pages.values.single.single;
    fixture.db.execute("UPDATE fixed_page_edition SET inputHash='next'");
    expect(
      () => fixture.load(ref, expectedHash: index.hashes.values.single),
      throwsStateError,
    );
  });

  test('source content change after index acquisition fails at load', () {
    final index = fixture.index;
    final ref = index.pages.values.single.single;
    fixture.db.execute('UPDATE book SET contentHash=999 WHERE id=102');
    expect(
      () => fixture.load(ref, expectedHash: index.hashes.values.single),
      throwsStateError,
    );
  });

  test('missing dependency after index acquisition fails at load', () {
    final index = fixture.index;
    final ref = index.pages.values.single.single;
    fixture.db.execute('DELETE FROM fixed_page_dependency WHERE bookId=102');
    expect(
      () => fixture.load(ref, expectedHash: index.hashes.values.single),
      throwsStateError,
    );
  });

  test('incomplete coverage fails at load', () {
    final coverage = fixture.coverage()..removeLast();
    fixture.db.execute('UPDATE fixed_page_page SET coverageJson=?', [
      jsonEncode(coverage),
    ]);
    expect(() => fixture.load(fixture.ref), throwsStateError);
  });

  test('duplicate coverage fails at load', () {
    final coverage = fixture.coverage();
    coverage.add(coverage.first);
    fixture.db.execute('UPDATE fixed_page_page SET coverageJson=?', [
      jsonEncode(coverage),
    ]);
    expect(() => fixture.load(fixture.ref), throwsStateError);
  });

  test('coverage hash must match actual displayed text at load', () {
    final coverage = fixture.coverage();
    coverage.first['textSha256'] = 'wrong';
    fixture.db.execute('UPDATE fixed_page_page SET coverageJson=?', [
      jsonEncode(coverage),
    ]);
    expect(() => fixture.load(fixture.ref), throwsStateError);
  });

  group('format 2: compressed page with anchored runs', () {
    final zstd = openZstdForTests();
    setUpAll(() {
      if (zstd != null) LineContentCodec.openLibrary = () => zstd;
    });
    setUp(() {
      fixture.db.execute('DELETE FROM fixed_page_edition');
      fixture.edition('anchored', format: 2);
    });

    /// מחליף את העמוד בפורמט 2: [edit] משנה את ה-JSON, והחתימה מחושבת מחדש.
    void storePayload(
      void Function(Map<String, dynamic> payload) edit, {
      Uint8List? dictionary,
    }) {
      final payload = jsonDecode(jsonEncode(fixture.payload(format: 2)));
      edit(payload as Map<String, dynamic>);
      final data = utf8.encode(jsonEncode(payload));
      fixture.db.execute(
        'UPDATE fixed_page_page SET payload=?,payloadSha256=?',
        [
          fixture.frame(data, dictionary: dictionary),
          sha256.convert(data).toString(),
        ],
      );
    }

    List<dynamic> runs(Map<String, dynamic> payload) =>
        ((payload['els'] as List).single as Map)['runs'] as List;

    void storeCoverage(List<Map<String, Object?>> coverage) =>
        fixture.db.execute('UPDATE fixed_page_page SET coverageJson=?', [
          jsonEncode(coverage),
        ]);

    test('is listed, and its page loads with anchors and sources', () {
      final index = fixture.index;
      final ref = index.pages.values.single.single;
      final sourceIndex = FixedPageSourceIndex(index.coverage, [ref]);
      for (final source in integratedTestSources) {
        final book = TextBook(
          id: source.$1,
          title: source.$2,
          categoryPath: 'מקור כללי',
        );
        expect(sourceIndex.forBook(book).single.page, ref);
      }
      final page = fixture.load(ref);
      expect(page.sourceDetails.map((s) => s.title), [
        for (final source in integratedTestSources) source.$2,
      ]);
      final element = page.elements.single;
      expect(element.runs[1].source?.sourceIndex, 1);
      final records = index.coverage.verify(page);
      expect(records.map((r) => r.source?.bookId), [101, 102, 103, null, null]);
      expect(
        records.map((r) => r.textSha256),
        element.runs.map((run) => DafSourceCoverage.textHash(run.text)),
      );
      expect(records.last.reviewedUnrestricted, isTrue);
    });

    test('format 1 and format 2 editions are listed together', () {
      fixture.edition('rambam');
      final index = fixture.index;
      expect(index.pages, hasLength(2));
      for (final refs in index.pages.values) {
        final page = fixture.load(refs.single);
        expect(index.coverage.verify(page), isNotEmpty);
      }
    });

    test('a changed frame fails its captured hash', () {
      final hash = fixture.index.hashes.values.single;
      final ref = fixture.ref;
      storePayload((payload) => payload['w'] = 601);
      fixture.db.execute('UPDATE fixed_page_page SET payloadSha256=?', [hash]);
      expect(() => fixture.load(ref, expectedHash: hash), throwsStateError);
    });

    test('a frame of a dictionary missing from zstd_dict is rejected', () {
      final dictionary = Uint8List.fromList(
        IntegratedPageFixture.lineDictionary,
      );
      // מזהה המילון בבתים 4-7, אחרי ה-magic.
      dictionary[4] ^= 1;
      storePayload((_) {}, dictionary: dictionary);
      expect(() => fixture.load(fixture.ref), throwsFormatException);
    });

    test('a payload whose type does not match its format is rejected', () {
      final data = jsonEncode(fixture.payload(format: 2));
      fixture.db.execute('UPDATE fixed_page_page SET payload=?', [data]);
      expect(() => fixture.load(fixture.ref), throwsStateError);
    });

    test('an anchor outside the page sources is rejected', () {
      storePayload(
        (payload) => ((payload['srcs'] as List)[0] as Map)['lineIndex'] = 1,
      );
      expect(() => fixture.load(fixture.ref), throwsStateError);
    });

    test('an unused source range is rejected', () {
      final coverage = fixture.coverage(format: 2);
      coverage.add({...coverage.first, 'firstLine': 2, 'lastLine': 2});
      storeCoverage(coverage);
      expect(() => fixture.load(fixture.ref), throwsStateError);
    });

    test('a matched source with an invalid book ID is rejected', () {
      final coverage = fixture.coverage(format: 2);
      coverage.first['bookId'] = 0;
      storeCoverage(coverage);
      expect(() => fixture.load(fixture.ref), throwsStateError);
    });

    test('overlapping ranges of one book are rejected', () {
      final coverage = fixture.coverage(format: 2);
      coverage.add({...coverage.first});
      storeCoverage(coverage);
      expect(
        () => fixture.load(fixture.ref),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'Ambiguous covered sources',
          ),
        ),
      );
    });

    test('two books with one title on a page are rejected', () {
      final coverage = fixture.coverage(format: 2);
      coverage[1]['title'] = coverage[0]['title'];
      storeCoverage(coverage);
      expect(() => fixture.load(fixture.ref), throwsStateError);
    });

    test('a malformed run classification is rejected', () {
      for (final edit in <void Function(List<dynamic>)>[
        (runs) => (runs[0] as List).removeLast(),
        (runs) => (runs[3] as List).add(null),
        (runs) => (runs[0] as List)[2] = [0, 0, 2],
        (runs) => (runs[0] as List)[2] = [0, 0],
        (runs) => (runs[0] as List)[2] = [0, -1, 3],
        (runs) => (runs[0] as List)[2] = [7, 0, 3],
      ]) {
        storePayload((payload) => edit(runs(payload)));
        expect(() => fixture.load(fixture.ref), throwsStateError);
      }
    });

    test('a page with differing anchors and targets loads (0.11.0)', () {
      storePayload((payload) {
        (payload['srcs'] as List).add({'ref': 'סימן א', 'title': 'ספר יעד'});
        final list = runs(payload);
        // הדפוס במילה אחת במקום שלוש של המקור, ותוספת לפני המילה הראשונה.
        list[0] = [
          'ראשי',
          ['lead'],
          [0, 0, 3, 1],
          3,
        ];
        list.insert(1, [
          ' נוסף',
          <String>[],
          [1, 0, 0, 1],
        ]);
        list.add([
          'א',
          ['mk'],
          null,
          3,
        ]);
      });
      fixture.setRequiredRenderer('0.11.0');
      final index = fixture.index;
      final page = fixture.load(index.pages.values.single.single);
      final list = page.elements.single.runs;
      expect(list.first.source?.toJson(), [0, 0, 3, 1]);
      expect(list[1].source?.sourceWords, 0);
      expect(page.sourceDetails[list.last.target!].title, 'ספר יעד');
      // ספר היעד אינו בכיסוי, ואינו נחשב חסר או מיותר.
      final records = index.coverage.verify(page);
      expect(records.map((r) => r.source?.bookId), [
        101,
        102,
        102,
        103,
        null,
        null,
        null,
      ]);
      expect(
        FixedPageSourceIndex(
          index.coverage,
          index.pages.values.single,
        ).forBook(TextBook(id: 104, title: 'ספר יעד', categoryPath: 'מקור')),
        isEmpty,
      );
    });

    test('a target source that the coverage lists is extraneous', () {
      storePayload((payload) {
        (payload['srcs'] as List).add({
          'ref': 'סימן א',
          'title': 'ספר יעד',
          'lineIndex': 0,
        });
        (runs(payload)[4] as List).add(3);
      });
      expect(fixture.load(fixture.ref).elements.single.runs[4].target, 3);
      storeCoverage([
        ...fixture.coverage(format: 2),
        {
          ...fixture.coverage(format: 2).first,
          'bookId': 104,
          'title': 'ספר יעד',
        },
      ]);
      expect(() => fixture.load(fixture.ref), throwsStateError);
    });

    test('an anchored source without a line is rejected', () {
      storePayload(
        (payload) => ((payload['srcs'] as List)[0] as Map).remove('lineIndex'),
      );
      expect(() => fixture.load(fixture.ref), throwsStateError);
    });
  }, skip: openZstdForTests() == null ? 'libzstd אינו זמין' : null);

  group('edition fonts in the database', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    setUp(TalmudDafFontLoader.debugReset);
    tearDown(TalmudDafFontLoader.debugReset);

    Future<Uint8List> asset(String name) async => (await rootBundle.load(
      'packages/otzaria_mekorot/$name',
    )).buffer.asUint8List();
    String sha(Uint8List data) => sha256.convert(data).toString();
    final tract = jsonEncode(['rambam', 'הלכות תשובה']);

    DafPage pageNaming(String face) => DafPage.fromJson({
      'v': 1,
      'tract': tract,
      'page': 'א',
      'w': 600,
      'h': 900,
      'boldEm': 1.0,
      'leadEm': 1.0,
      'fonts': {'rashi': face},
      'els': const [],
    });

    Future<Uint8List> read(String edition, String name, String hash) async =>
        loadIntegratedFont(fixture.path, edition, name, hash);

    Set<String> missing(TalmudDafFontSet set, String face) =>
        DafStyle(fonts: set.fonts, faces: set.faces).missingFaces(
          pageNaming(face),
        );

    test('a face the app lacks resolves from the edition', () async {
      final regular = await asset('Mekorot-Regular.ttf');
      final bold = await asset('Mekorot-Bold.ttf');
      fixture.font('Mekorot-Medium', regular, boldName: 'Mekorot-Bold');
      fixture.font('Mekorot-Bold', bold);
      final fonts = fixture.index.fonts[tract]!;
      expect(fonts['Mekorot-Medium']!.boldSha256, sha(bold));

      final reads = <String>[];
      Future<Uint8List> counted(String e, String n, String h) {
        reads.add(n);
        return read(e, n, h);
      }

      final base = await TalmudDafFontLoader.load();
      final set = await TalmudDafFontLoader.withEditionFaces(
        base,
        fonts,
        counted,
      );
      final face = set.faces['Mekorot-Medium']!;
      final style = DafStyle(fonts: set.fonts, faces: set.faces);
      expect(style.fontsFor(pageNaming('Mekorot-Medium')).rashi, face.family);
      expect(style.missingFaces(pageNaming('Mekorot-Medium')), isEmpty);
      // The bold file is also a font of its own name, from the edition's bytes.
      final own = set.faces['Mekorot-Bold']!;
      expect(own, isNot(base.faces['Mekorot-Bold']));
      expect(own.family, isNot(face.family));
      expect(TalmudDafFontLoader.registeredFaces(own.family), [bold]);
      expect(TalmudDafFontLoader.registeredFaces(face.family), [regular, bold]);

      final again = await TalmudDafFontLoader.withEditionFaces(
        base,
        fonts,
        counted,
      );
      expect(again.faces['Mekorot-Medium'], face);
      expect(reads, unorderedEquals(['Mekorot-Medium', 'Mekorot-Bold']));
    });

    test('one file listed as a bold and under a second name loads under '
        'both', () async {
      final bold = await asset('Mekorot-Bold.ttf');
      fixture.font(
        'Text',
        await asset('Mekorot-Regular.ttf'),
        boldName: 'Text-Bold',
      );
      fixture.font('Text-Bold', bold);
      fixture.font('Label', bold);
      final reads = <String>[];
      final set = await TalmudDafFontLoader.withEditionFaces(
        await TalmudDafFontLoader.load(),
        fixture.index.fonts[tract]!,
        (e, n, h) {
          reads.add(h);
          return read(e, n, h);
        },
      );
      for (final name in ['Text', 'Text-Bold', 'Label']) {
        expect(missing(set, name), isEmpty, reason: name);
      }
      final label = set.faces['Label']!.family;
      expect(TalmudDafFontLoader.registeredFaces(label), [bold]);
      expect(set.faces['Text-Bold']!.family, label);
      expect(reads, hasLength(2));
    });

    test('page faces resolve to the fonts the edition carries', () async {
      final title = (await rootBundle.load(
        'fonts/tzurat_hadaf/RommVilna-Regular.ttf',
      )).buffer.asUint8List();
      final rashi = await asset('Mekorot-Light.ttf');
      final vilna = (await rootBundle.load(
        TalmudDafFontLoader.squareAssets.last,
      )).buffer.asUint8List();
      fixture.font('RommVilna-Title', title, extension: 'otf');
      fixture.font('Mekorot-Rashi', rashi);
      fixture.font('OTVilna-Bold', vilna, extension: 'otf');
      final base = await TalmudDafFontLoader.load();
      final set = await TalmudDafFontLoader.withEditionFaces(
        base,
        fixture.index.fonts[tract]!,
        read,
      );
      final page = DafPage.fromJson({
        'v': 1,
        'tract': tract,
        'page': 'א',
        'w': 600,
        'h': 900,
        'boldEm': 1.0,
        'leadEm': 1.0,
        'faces': {
          'heading': {'font': 'RommVilna-Title', 'size': 0.9},
          'notes': {
            'font': 'Mekorot-Rashi',
            'size': 1.1,
            'features': {'salt': 1},
          },
        },
        'fonts': {'title': 'heading', 'rashi': 'notes'},
        'els': const [],
      });
      DafStyle style(TalmudDafFontSet set) =>
          DafStyle(fonts: set.fonts, faces: set.faces);
      expect(style(base).missingFaces(page), {
        'RommVilna-Title',
        'Mekorot-Rashi',
      });
      expect(style(set).missingFaces(page), isEmpty);
      final fonts = style(set).fontsFor(page);
      expect(TalmudDafFontLoader.registeredFaces(fonts.title), [title]);
      expect(TalmudDafFontLoader.registeredFaces(fonts.rashi), [rashi]);
      expect((fonts.titleSizeAdjust, fonts.rashiSizeAdjust), (0.9, 1.1));
      expect(fonts.features(DafFontRole.rashi), const [FontFeature('salt', 1)]);
      // An embedded built-in font keeps the built-in scale and baseline.
      final embedded = set.faces['OTVilna-Bold']!;
      final builtIn = base.faces['OTVilna-Bold']!;
      expect(embedded.family, isNot(builtIn.family));
      expect(embedded.sizeAdjust, builtIn.sizeAdjust);
      expect(embedded.baseline, builtIn.baseline);
    });

    test('two editions with different files of one name stay apart', () async {
      fixture.edition('other');
      fixture.font('Mekorot-Medium', await asset('Mekorot-Regular.ttf'));
      fixture.font(
        'Mekorot-Medium',
        await asset('Mekorot-Light.ttf'),
        edition: 'other',
      );
      final index = fixture.index;
      final base = await TalmudDafFontLoader.load();
      final faces = [
        for (final edition in ['rambam', 'other'])
          (await TalmudDafFontLoader.withEditionFaces(
            base,
            index.fonts[jsonEncode([edition, 'הלכות תשובה'])]!,
            read,
          )).faces['Mekorot-Medium']!,
      ];
      expect(faces.first.family, isNot(faces.last.family));
    });

    test('concurrent loads of an edition read each file once', () async {
      fixture.font('Mekorot-Medium', await asset('Mekorot-Regular.ttf'));
      final fonts = fixture.index.fonts[tract]!;
      final gate = Completer<void>();
      var reads = 0;
      Future<Uint8List> gated(String e, String n, String h) async {
        reads++;
        await gate.future;
        return read(e, n, h);
      }

      final base = await TalmudDafFontLoader.load();
      final both = Future.wait([
        TalmudDafFontLoader.withEditionFaces(base, fonts, gated),
        TalmudDafFontLoader.withEditionFaces(base, fonts, gated),
      ]);
      gate.complete();
      final sets = await both;
      expect(reads, 1);
      expect(sets.first.faces['Mekorot-Medium'], isNotNull);
      expect(
        sets.last.faces['Mekorot-Medium'],
        sets.first.faces['Mekorot-Medium'],
      );
    });

    test('a failed read is retried by the next load', () async {
      fixture.font('Mekorot-Medium', await asset('Mekorot-Regular.ttf'));
      final fonts = fixture.index.fonts[tract]!;
      var fail = true;
      Future<Uint8List> flaky(String e, String n, String h) async {
        if (fail) throw StateError('library busy');
        return read(e, n, h);
      }

      final base = await TalmudDafFontLoader.load();
      final failed = await TalmudDafFontLoader.withEditionFaces(
        base,
        fonts,
        flaky,
      );
      expect(missing(failed, 'Mekorot-Medium'), {'Mekorot-Medium'});
      fail = false;
      final retried = await TalmudDafFontLoader.withEditionFaces(
        base,
        fonts,
        flaky,
      );
      expect(missing(retried, 'Mekorot-Medium'), isEmpty);
    });

    test('a font whose bytes do not match its hash is rejected', () async {
      final regular = await asset('Mekorot-Regular.ttf');
      fixture.font('Mekorot-Medium', regular, sha: 'a' * 64);
      final font = fixture.index.fonts[tract]!['Mekorot-Medium']!;
      expect(
        () =>
            loadIntegratedFont(fixture.path, 'rambam', font.name, font.sha256),
        throwsStateError,
      );

      final base = await TalmudDafFontLoader.load();
      final set = await TalmudDafFontLoader.withEditionFaces(base, {
        font.name: font,
      }, read);
      expect(set.faces.containsKey('Mekorot-Medium'), isFalse);
      expect(set.fallbackFaces, isEmpty);
      final style = DafStyle(fonts: set.fonts, faces: set.faces);
      final page = pageNaming('Mekorot-Medium');
      expect(style.missingFaces(page), {'Mekorot-Medium'});
      expect(style.fontsFor(page).rashi, TalmudDafFontLoader.rashiFamily);
    });

    test('a file with a valid hash that is not a font is missing', () async {
      fixture.font('Mekorot-Medium', Uint8List.fromList(utf8.encode('text')));
      final base = await TalmudDafFontLoader.load();
      final set = await TalmudDafFontLoader.withEditionFaces(
        base,
        fixture.index.fonts[tract]!,
        read,
      );
      expect(missing(set, 'Mekorot-Medium'), {'Mekorot-Medium'});
    });

    test('a row whose hash the recipe does not pin is not served', () async {
      final regular = await asset('Mekorot-Regular.ttf');
      fixture.font('Mekorot-Medium', regular, pin: 'b' * 64);
      expect(fixture.index.fonts, isEmpty);
      expect(
        () => loadIntegratedFont(
          fixture.path,
          'rambam',
          'Mekorot-Medium',
          sha(regular),
        ),
        throwsStateError,
      );
      final base = await TalmudDafFontLoader.load();
      final set = await TalmudDafFontLoader.withEditionFaces(
        base,
        fixture.index.fonts[tract] ?? const {},
        read,
      );
      expect(missing(set, 'Mekorot-Medium'), {'Mekorot-Medium'});
    });

    test('a face whose bold file is not pinned is not registered', () async {
      fixture.font(
        'Mekorot-Medium',
        await asset('Mekorot-Regular.ttf'),
        boldName: 'Mekorot-Bold',
      );
      fixture.font(
        'Mekorot-Bold',
        await asset('Mekorot-Bold.ttf'),
        pin: 'c' * 64,
      );
      final fonts = fixture.index.fonts[tract]!;
      expect(fonts.keys, ['Mekorot-Medium']);
      expect(fonts['Mekorot-Medium']!.boldSha256, isNull);
    });

    test('a face whose bold file is missing is not registered', () async {
      fixture.font(
        'Mekorot-Medium',
        await asset('Mekorot-Regular.ttf'),
        boldName: 'Mekorot-Bold',
      );
      final fonts = fixture.index.fonts[tract]!;
      expect(fonts['Mekorot-Medium']!.boldSha256, isNull);
      final base = await TalmudDafFontLoader.load();
      final set = await TalmudDafFontLoader.withEditionFaces(
        base,
        fonts,
        read,
      );
      expect(set.faces.containsKey('Mekorot-Medium'), isFalse);
    });

    test('an edition font wins over the built-in face of its name', () async {
      final light = await asset('Mekorot-Light.ttf');
      fixture.font('Mekorot-Regular', light);
      final base = await TalmudDafFontLoader.load();
      final set = await TalmudDafFontLoader.withEditionFaces(
        base,
        fixture.index.fonts[tract]!,
        read,
      );
      final face = set.faces['Mekorot-Regular']!;
      expect(face, isNot(base.faces['Mekorot-Regular']));
      expect(face.family, contains(sha(light)));
    });

    void useTemporaryLog() {
      final root = Directory.systemTemp.createTempSync('daf-font-log-');
      AppPaths.debugOverrideDataRootPath(root.path);
      addTearDown(() async {
        await ErrorLogFile.flushPending();
        AppPaths.debugOverrideDataRootPath(null);
        root.deleteSync(recursive: true);
      });
    }

    test(
      'a failed edition font shows the built-in face and is logged',
      () async {
        useTemporaryLog();
        fixture.font(
          'Mekorot-Regular',
          await asset('Mekorot-Light.ttf'),
          sha: 'a' * 64,
        );
        final base = await TalmudDafFontLoader.load();
        final set = await TalmudDafFontLoader.withEditionFaces(
          base,
          fixture.index.fonts[tract]!,
          read,
        );
        expect(set.faces['Mekorot-Regular'], base.faces['Mekorot-Regular']);
        expect(
          set.faces['Mekorot-Regular']!.family,
          'TzuratHadafMekorotRegular',
        );
        expect(set.fallbackFaces, {'Mekorot-Regular'});
        await ErrorLogFile.flushPending();
        expect(
          File(ErrorLogFile.resolvePath()).readAsStringSync(),
          allOf(
            contains('edition fonts shown in built-in faces'),
            contains('Mekorot-Regular'),
          ),
        );
      },
    );

    test(
      'Vilna keeps its size and baseline when shared under two names',
      () async {
        const vilna = TalmudDafFontLoader.vilnaFaceName;
        final bytes = (await rootBundle.load(
          TalmudDafFontLoader.squareAssets.first,
        )).buffer.asUint8List();
        fixture.font('Alias', bytes, extension: 'otf');
        fixture.font(vilna, bytes, extension: 'otf');
        final base = await TalmudDafFontLoader.load();
        var reads = 0;
        final set = await TalmudDafFontLoader.withEditionFaces(
          base,
          fixture.index.fonts[tract]!,
          (e, n, h) {
            reads++;
            return read(e, n, h);
          },
        );
        final face = set.faces[vilna]!;
        expect(reads, 1);
        expect(face.family, set.faces['Alias']!.family);
        expect(face.family, isNot(base.faces[vilna]!.family));
        expect(face.sizeAdjust, base.faces[vilna]!.sizeAdjust);
        expect(face.baseline, base.faces[vilna]!.baseline);
        expect(set.faces['Alias']!.sizeAdjust, 1.0);
      },
    );

    test(
      'a truncated pinned font with metrics keeps the built-in face',
      () async {
        final bytes = await asset('Mekorot-Light.ttf');
        useTemporaryLog();
        final partial = Uint8List.sublistView(bytes, 0, 1024);
        expect(TalmudDafFontLoader.metricsOf(partial), isNotNull);
        fixture.font('Mekorot-Regular', partial);
        final base = await TalmudDafFontLoader.load();
        final set = await TalmudDafFontLoader.withEditionFaces(
          base,
          fixture.index.fonts[tract]!,
          read,
        );
        expect(
          set.faces['Mekorot-Regular'],
          same(base.faces['Mekorot-Regular']),
        );
        expect(set.fallbackFaces, {'Mekorot-Regular'});
      },
    );

    test('an edition font pinned as .otf is served', () async {
      fixture.font(
        'Mekorot-Medium',
        await asset('Mekorot-Regular.ttf'),
        extension: 'otf',
      );
      final base = await TalmudDafFontLoader.load();
      final set = await TalmudDafFontLoader.withEditionFaces(
        base,
        fixture.index.fonts[tract]!,
        read,
      );
      expect(missing(set, 'Mekorot-Medium'), isEmpty);
    });

    test('an edition without fonts keeps the bundled set', () async {
      expect(fixture.index.fonts, isEmpty);
      final base = await TalmudDafFontLoader.load();
      final set = await TalmudDafFontLoader.withEditionFaces(
        base,
        const {},
        (_, _, _) => fail('nothing to read'),
      );
      expect(identical(set, base), isTrue);
    });

    test(
      'the repository reads edition fonts through the library hold',
      () async {
        fixture.font('Mekorot-Medium', await asset('Mekorot-Regular.ttf'));
        final repository = await TalmudDafRepository.acquire(fixture.path);
        try {
          final base = await TalmudDafFontLoader.load();
          final set = await TalmudDafFontLoader.withEditionFaces(
            base,
            repository.editionFonts(tract),
            repository.readEditionFont,
          );
          expect(missing(set, 'Mekorot-Medium'), isEmpty);

          final font = repository.editionFonts(tract)['Mekorot-Medium']!;
          await TalmudDafRepository.withLibraryReadHold(() async {
            expect(
              () =>
                  repository.readEditionFont('rambam', font.name, font.sha256),
              throwsStateError,
            );
          });
        } finally {
          await repository.release();
        }
      },
    );

    test(
      'reading a font does not copy the page index to the isolate',
      () async {
        final bytes = await asset('Mekorot-Regular.ttf');
        fixture.font('Mekorot-Medium', bytes);
        final repository = await TalmudDafRepository.acquire(fixture.path);
        try {
          final port = ReceivePort();
          addTearDown(port.close);
          repository.tracts.add(_LocalTract(port));
          final font = repository.editionFonts(tract)['Mekorot-Medium']!;
          final data = await repository.readEditionFont(
            font.editionId,
            font.name,
            font.sha256,
          );
          expect(data, bytes);
        } finally {
          await repository.release();
        }
      },
    );

    test('a library write waits for an in-flight font read', () async {
      fixture.font('Mekorot-Medium', await asset('Mekorot-Regular.ttf'));
      final repository = await TalmudDafRepository.acquire(fixture.path);
      final font = repository.editionFonts(tract)['Mekorot-Medium']!;
      var settled = false;
      final reading = repository
          .readEditionFont('rambam', font.name, font.sha256)
          .whenComplete(() => settled = true);
      await TalmudDafRepository.holdForLibraryWrite();
      try {
        expect(settled, isTrue);
        await reading;
      } finally {
        TalmudDafRepository.resumeAfterLibraryWrite();
        await repository.release();
      }
    });

    test('a library without the font table reads as before', () {
      fixture.db.execute('DROP TABLE fixed_page_font');
      final index = fixture.index;
      expect(index.fonts, isEmpty);
      expect(index.pages, hasLength(1));
      expect(fixture.load(fixture.ref).page, 'א');
    });

    test('fonts of an edition that is not ready are not listed', () async {
      fixture.font('Mekorot-Medium', await asset('Mekorot-Regular.ttf'));
      fixture.db.execute("UPDATE fixed_page_edition SET builtInputHash='old'");
      expect(fixture.index.fonts, isEmpty);
    });
  });
}
