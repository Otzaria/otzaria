import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/models/search_configuration.dart'
    show SearchMode;
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/seforim/app_seforim_db.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria/search/seforim/seforim_search_engine_operations.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria_search/seforim_db.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../support/search_engine_test_init.dart';

/// בקשת חיפוש של האפליקציה מול המנוע האמיתי, על ספרייה קטנה: מה נמצא, כמו
/// באוצריא 7.6.2.
void main() async {
  final ready = await tryInitSearchEngine();
  if (!ready) {
    test('engine requests', () {}, skip: searchEngineSkipReason);
    return;
  }

  const gateway = SearchEngineGateway();
  late Directory dir;
  late SeforimLibrary library;
  late SeforimSearchEngineOperations engine;

  // צורות רבות של מילה אחת: יותר מברירת המחדל של המנוע (2,000)
  final forms = [
    for (final a in _letters)
      for (final b in _letters)
        for (final c in _letters.take(5)) 'זרח$a$b$c',
  ];
  final lines = <String>[
    '<h1>פרק ראשון</h1>',
    'פתחו חכמים בענין קריאה', // הביטוי ממשיך לשורה הבאה
    'מרובה בכל יום ויום',
    'קשר של חבל ארוך',
    'ונתן על יד ימינו',
    'וזה קשר יד שמאל',
    'הניח תפילין בבוקר',
    'קריאת שמע בזמנה',
    'שמע את קריאת המגילה',
    'קריאת ההלל ואחריה שמע',
    'מאימתי קורין את הלכות שמע בערבין',
    'ותנן מאימתי מתחיל זמן שמע',
    'משה דיבר אל אהרן אחיו הגדול הכהן',
    'משה דיבר אל אהרן הכהן',
    ...forms,
  ];

  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    dir = await Directory.systemTemp.createTemp('engine-request-');
    final dbPath = '${dir.path}/seforim.db';
    final db = sqlite3.sqlite3.open(dbPath)
      ..execute(
        'CREATE TABLE category (id INTEGER PRIMARY KEY, parentId INTEGER, '
        'title TEXT, level INTEGER, orderIndex INTEGER)',
      )
      ..execute(
        'CREATE TABLE book (id INTEGER PRIMARY KEY, categoryId INTEGER, '
        'title TEXT, orderIndex INTEGER, contentHash INTEGER)',
      )
      ..execute(
        'CREATE TABLE line (id INTEGER PRIMARY KEY, bookId INTEGER, '
        'lineIndex INTEGER, content, heRef TEXT, tocEntryId INTEGER)',
      )
      ..execute('CREATE TABLE tocText (id INTEGER PRIMARY KEY, text TEXT)')
      ..execute(
        'CREATE TABLE tocEntry (id INTEGER PRIMARY KEY, parentId INTEGER, '
        'textId INTEGER)',
      )
      ..execute("INSERT INTO category VALUES (1, NULL, 'תיקייה', 0, 1)")
      ..execute("INSERT INTO book VALUES (1, 1, 'ספר', 1, 1)");
    final insert = db.prepare('INSERT INTO line VALUES (?, 1, ?, ?, ?, 1)');
    db.execute('BEGIN');
    for (final (i, line) in lines.indexed) {
      insert.execute([i + 1, i, line, 'שורה $i']);
    }
    db.execute('COMMIT');
    insert.close();
    db.close();

    final index = '${dir.path}/index';
    await SeforimLibrary.buildOrUpdateIndex(
      appSeforimOpener(dbPath),
      index,
      options: SeforimBackend.indexOptions,
    ).drain<void>();
    library = await SeforimLibrary.open(
      index,
      source: AppSeforimDb(dbPath, openAppSeforimConnection),
      opener: appSeforimOpener(dbPath),
      closeSource: true,
    );
    engine = SeforimSearchEngineOperations(
      library,
      BookCatalog({
        1: CatalogBook(TextBook(id: 1, title: 'ספר'), 'id:1', ['/תיקייה/ספר']),
      }),
      'test',
    );
  });

  tearDownAll(() async {
    await library.close();
    try {
      await dir.delete(recursive: true);
    } on FileSystemException {
      // Windows may still hold the index files briefly.
    }
  });

  SearchEngineRequest request(
    String query, {
    SearchMode mode = SearchMode.advanced,
  }) => SearchEngineRequest(
    query: query,
    facets: const ['/'],
    limit: 100,
    order: ResultsOrder.catalogue,
    searchMode: mode,
  );

  Future<List<int>> linesOf(SearchEngineRequest r) async => [
    for (final hit in await gateway.search(engine, r)) hit.segment.toInt(),
  ];

  group('המשך הביטוי לשורה הבאה', () {
    test('מילים בסדרן: כן, גם כ-regex של מילים', () async {
      for (final r in [
        request('קריאה מרובה', mode: SearchMode.exact),
        request('קריאה מרובה'),
        request('/קריאה מרובה/'),
      ]) {
        final hits = await gateway.search(engine, r);
        expect(hits.map((h) => h.segment.toInt()), [1], reason: r.query);
        expect(hits.single.continuesToNextLine, isTrue);
      }
    });

    test('בלי סדר, באותה פסקה, התאמה חלקית, מקורב וניקוד: לא', () async {
      final r = request('קריאה מרובה');
      for (final (name, other) in [
        ('any order', r.copyWith(anyOrder: true, distance: 3)),
        ('paragraph', r.copyWith(scope: SearchScope.sameParagraph)),
        (
          'at least',
          r.copyWith(wordMatchMode: WordMatchMode.atLeast, wordMatchCount: 2),
        ),
        ('fuzzy', r.copyWith(searchMode: SearchMode.fuzzy)),
        (
          'nikud',
          r.copyWith(
            searchOptions: {
              'קריאה_0': {'ניקוד': true},
            },
          ),
        ),
      ]) {
        expect(await linesOf(other), isEmpty, reason: name);
      }
    });

    test('גם מילה עם אלפי צורות', () async {
      for (final option in ['חלק ממילה', 'קידומות', 'סיומות']) {
        final r = request('קריאה מרובה').copyWith(
          searchOptions: {
            'מרובה_1': {option: true},
          },
        );
        expect(await linesOf(r), [1], reason: option);
      }
      expect(await linesOf(request(r'/קריאה מרו.*/')), [1]);
      expect(await linesOf(request('/קריאה? מרוב[הת]/')), [1]);
    });

    test('ביטוי שהתבקש בתוך שורה אחת נשאר בה', () async {
      final r = request('קריאה מרובה', mode: SearchMode.exact);
      expect(await engine.searchInlineExact(r), isEmpty);
    });
  });

  group('חלופה של כמה מילים', () {
    test('היא ביטוי במקום המילה, ולא כל מילה לבדה', () async {
      final r = request('תפילין').copyWith(
        alternativeWords: {
          0: ['קשר יד'],
        },
      );
      expect(await linesOf(r), [5, 6]);
    });

    test('בחיפוש בלי סדר היא אינה מוסיפה תוצאות', () async {
      final r = request('הניח תפילין').copyWith(
        anyOrder: true,
        distance: 2,
        alternativeWords: {
          1: ['קשר יד', 'בבוקר'],
        },
      );
      expect(await linesOf(r), [6]);
    });
  });

  group('חיפוש /…/', () {
    test('מילים אחדות הן ביטוי רצוף, גם עם \\s+ ביניהן', () async {
      expect(await linesOf(request('/קריאת שמע/')), [7]);
      expect(await linesOf(request(r'/קריאת\s+שמע/')), [7]);
    });

    test('טווח הפסקה של החיפוש המתקדם אינו חל עליו', () async {
      final r = request('/קריאת שמע/');
      expect(
        await linesOf(r.copyWith(scope: SearchScope.sameSection)),
        [7],
      );
    });

    test('ביטוי של שורה רץ בכל הספרייה, ומדווח על התקדמות', () async {
      final r = request(r'/^מאימתי.*שמע/');
      final updates = await engine
          .searchUserRegexStream(r, chunkSize: 50)
          .toList();
      final hits = [for (final u in updates) ...u.results];
      expect(hits.map((h) => h.segment.toInt()), [10]);
      expect(
        [for (final u in updates) ...u.matchRanges].single.ranges,
        isNotEmpty,
      );
      expect(updates.last.done, isTrue);
      expect(updates.last.totalCount, 1);
      expect(updates.last.truncated, isFalse);
      expect(updates.every((u) => u.progressTotal > 0), isTrue);
      expect((await engine.countUserRegex(r)).count, 1);
      expect((await engine.countByBookUserRegex(r)).counts, {'id:1': 1});
    });

    test('ביטול עוצר אותו', () async {
      final r = request(r'/^.+ .+$/').copyWith(cancelRequestId: 71);
      expect(
        await linesOf(r.copyWith(cancelRequestId: 70)),
        hasLength(greaterThan(5)),
      );
      final updates = await engine
          .searchUserRegexStream(r, chunkSize: 1)
          .asyncMap((u) async {
            await engine.cancelLexicalSearch(71);
            return u;
          })
          .toList();
      expect([for (final u in updates) ...u.results], hasLength(1));
      expect(updates.any((u) => u.done), isFalse);
    });
  });

  test('מרווח ידני בין המילים השליליות', () async {
    final r = request('משה').copyWith(
      negativeQuery: 'אהרן הכהן',
      negativeCustomSpacing: {'0-1': '2'},
    );
    expect(await linesOf(r), isEmpty);
    expect(await linesOf(r.copyWith(negativeCustomSpacing: const {})), [12]);
  });

  test('כל צורות המילה נספרות, גם מעל 2,000', () async {
    final r = request('זרח').copyWith(
      searchOptions: {
        'זרח_0': {'סיומות': true},
      },
    );
    final page = await engine.searchAndCountAdvanced(r);
    expect(page.totalCount, forms.length);
    expect(page.truncated, isFalse);
  });
}

const _letters = [
  'א', 'ב', 'ג', 'ד', 'ה', 'ו', 'ז', 'ח', 'ט', 'י', 'כ', //
  'ל', 'מ', 'נ', 'ס', 'ע', 'פ', 'צ', 'ק', 'ר', 'ש', 'ת',
];
