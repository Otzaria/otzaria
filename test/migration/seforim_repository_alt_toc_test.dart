// בדיקות ל-SeforimRepository.getAltTocEntriesForReference — החיפוש ה**שטוח**
// בכותרות-המשנה (AltToc).
//
// רקע: כותרות-המשנה ב"טור" יושבות תחת שם החלק ("חושן משפט" → "הלכות הלואה").
// שם החלק נבלע לרוב בזיהוי שם הספר, ולכן חיפוש היררכי משורש החלק לא היה מגיע
// לכותרות-המשנה. החיפוש השטוח מאתר ערך לפי כל טוקני השאילתה בנתיב המלא, עם
// תנאי "הטוקן האחרון בעלה" שמונע הצפה.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/find_ref/repository/find_ref_db_isolate.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/models/category.dart';
import 'package:path/path.dart' as path;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late MyDatabase database;
  late SeforimRepository repository;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('alt-toc-test-');
    database = MyDatabase.withPath(path.join(tempDir.path, 'test.db'));
    repository = SeforimRepository(database);
    await repository.ensureInitialized();
  });

  tearDown(() async {
    database.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  /// בונה ספר "טור" עם מבנה AltToc דו-רמתי:
  ///   חלק "חושן משפט" → "הלכות הלואה", "הלכות דיינים"
  ///   חלק "אורח חיים" → "הלכות ציצית"
  /// מחזיר את bookId.
  Future<int> buildTurWithAltToc() async {
    final catId = await repository.insertCategory(
      const Category(title: 'הלכה', parentId: null, level: 0),
    );
    final bookId = await repository.insertExternalContentBook(
      categoryId: catId,
      title: 'טור',
      filePath: '/tmp/tur.txt',
      fileType: 'txt',
      fileSize: 0,
      lastModified: 0,
      isPersonal: false,
    );

    final db = await database.database;

    Future<int> tocText(String text) async {
      db.execute('INSERT INTO tocText (text) VALUES (?)', [text]);
      return db.lastInsertRowId;
    }

    db.execute(
      "INSERT INTO alt_toc_structure (bookId, key, title) VALUES (?, 'Tur', 'Tur')",
      [bookId],
    );
    final structureId = db.lastInsertRowId;

    Future<int> altEntry({
      required int textId,
      required int level,
      int? parentId,
    }) async {
      db.execute(
        'INSERT INTO alt_toc_entry (structureId, parentId, textId, level) '
        'VALUES (?, ?, ?, ?)',
        [structureId, parentId, textId, level],
      );
      return db.lastInsertRowId;
    }

    final hoshen = await altEntry(textId: await tocText('חושן משפט'), level: 0);
    final orach = await altEntry(textId: await tocText('אורח חיים'), level: 0);
    await altEntry(
      textId: await tocText('הלכות הלואה'),
      level: 1,
      parentId: hoshen,
    );
    await altEntry(
      textId: await tocText('הלכות דיינים'),
      level: 1,
      parentId: hoshen,
    );
    await altEntry(
      textId: await tocText('הלכות ציצית'),
      level: 1,
      parentId: orach,
    );

    return bookId;
  }

  /// מסכת שפרקיה בתוכן החלופי ידועים בשמם בלבד; [numbers] ממלא את
  /// alt_toc_entry_number כמו בספרייה.
  Future<int> buildTractate({required bool numbers}) async {
    final catId = await repository.insertCategory(
      const Category(title: 'תלמוד בבלי', parentId: null, level: 0),
    );
    final bookId = await repository.insertExternalContentBook(
      categoryId: catId,
      title: 'ברכות',
      filePath: '/tmp/berakhot.txt',
      fileType: 'txt',
      fileSize: 0,
      lastModified: 0,
      isPersonal: false,
    );
    final db = await database.database;
    if (numbers) {
      db.execute(
        'CREATE TABLE IF NOT EXISTS alt_toc_entry_number '
        '(altTocEntryId INTEGER PRIMARY KEY NOT NULL, number INTEGER NOT NULL)',
      );
    }
    db.execute(
      "INSERT INTO alt_toc_structure (bookId, key, title) "
      "VALUES (?, 'Chapters', 'Berakhot')",
      [bookId],
    );
    final structureId = db.lastInsertRowId;
    const names = ['מאימתי', 'היה קורא', 'מי שמתו', 'תפלת השחר'];
    for (var i = 0; i < names.length; i++) {
      db.execute('INSERT INTO tocText (text) VALUES (?)', [names[i]]);
      db.execute(
        'INSERT INTO alt_toc_entry (structureId, parentId, textId, level) '
        'VALUES (?, NULL, ?, 0)',
        [structureId, db.lastInsertRowId],
      );
      if (numbers) {
        db.execute('INSERT INTO alt_toc_entry_number VALUES (?, ?)', [
          db.lastInsertRowId,
          i + 1,
        ]);
      }
    }
    final chapterId =
        db.select(
              'SELECT id FROM alt_toc_entry WHERE structureId = ? ORDER BY id LIMIT 1',
              [structureId],
            ).first['id']
            as int;
    for (final heading in ['דף ב', 'פסוק ב', 'סימן ב']) {
      db.execute('INSERT INTO tocText (text) VALUES (?)', [heading]);
      db.execute(
        'INSERT INTO alt_toc_entry (structureId, parentId, textId, level) '
        'VALUES (?, ?, ?, 1)',
        [structureId, chapterId, db.lastInsertRowId],
      );
    }
    return bookId;
  }

  group('מספר פרק מהספרייה (alt_toc_entry_number)', () {
    Future<List<Object?>> refs(int bookId, List<String> tokens) async => [
      for (final r in await repository.getAltTocEntriesForReference(
        bookId,
        'ברכות',
        queryTokens: tokens,
      ))
        r['reference'],
    ];

    Future<void> expectChapters(int bookId) async {
      expect(await refs(bookId, ['פרק', 'ג']), ['מי שמתו']);
      expect(await refs(bookId, ['פרק', 'א']), ['מאימתי']);
      expect(await refs(bookId, ['מי', 'שמתו']), ['מי שמתו']);
      expect(await refs(bookId, ['פרק', 'ה']), isEmpty);
      final row = (await repository.getAltTocEntriesForReference(
        bookId,
        'ברכות',
        queryTokens: const ['מי', 'שמתו'],
      )).single;
      expect(row['chapter'], 3);
    }

    test('"פרק ג" מגיע לפרק השלישי לפי שמו', () async {
      await expectChapters(await buildTractate(numbers: true));
    });

    test('גם דרך האינדקס השטוח של כל הספרים', () async {
      final bookId = await buildTractate(numbers: true);
      final build = repository.beginAltTocFlatIndex();
      while (!await build.step()) {}
      final index = build.index;
      final i = [
        for (var i = 0; i < index.length; i++)
          if (index.textOf(i) == 'מי שמתו') i,
      ].single;
      // בחיפוש הגלובלי "מי שמתו" נשאר בן שתי מילים.
      expect(index.refTokenCountOf(i), 2);
      repository.attachAltTocIndex(index);
      await expectChapters(bookId);
    });

    test('מספר פרק לא משמש כמספר דף, פסוק או סימן', () async {
      final bookId = await buildTractate(numbers: true);
      final build = repository.beginAltTocFlatIndex();
      while (!await build.step()) {}
      final index = build.index;

      for (final unit in ['דף', 'פסוק', 'סימן']) {
        final query = ['מאימתי', unit, 'א', 'ב'];
        expect(matchAltTocFlatIndex(index, query), isEmpty, reason: '$query');
      }
      expect(matchAltTocFlatIndex(index, ['מאימתי', 'א']), isEmpty);
      expect(
        matchAltTocFlatIndex(
          index,
          ['פרק', 'ג', 'מאימתי', 'פסוק', 'ב'],
        ),
        isEmpty,
      );
      expect(
        matchAltTocFlatIndex(index, [
          'פרק',
          'א',
          'פסוק',
          'ב',
        ]).map(index.referenceOf),
        ['מאימתי פסוק ב'],
      );
      expect(matchAltTocFlatIndex(index, ['פרק', 'א', 'פסוק', 'א']), isEmpty);

      for (final useIndex in [false, true]) {
        if (useIndex) repository.attachAltTocIndex(index);
        expect(await refs(bookId, ['א']), isEmpty);
        expect(await refs(bookId, ['מאימתי', 'א']), isEmpty);
        for (final unit in ['דף', 'פסוק', 'סימן']) {
          expect(await refs(bookId, [unit, 'א']), isEmpty);
          expect(
            await refs(bookId, ['פרק', 'א', unit, 'ב']),
            ['מאימתי $unit ב'],
          );
        }
      }
    });

    test('החיפוש הגלובלי המקומי והאינדקס מסכימים על פרק ועל טקסט', () async {
      await buildTractate(numbers: true);
      final build = repository.beginAltTocFlatIndex();
      while (!await build.step()) {}
      final index = build.index;
      final finder = FindRefRepository(
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) =>
            const <ReferenceBookHit>[],
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
        getAllAltTocFlatEntries: repository.getAllAltTocFlatEntries,
      );
      addTearDown(finder.disposeForTesting);

      for (final (tokens, expected) in [
        (['ברכות', 'פרק', 'ג'], ['מי שמתו']),
        (['מי', 'שמתו'], ['מי שמתו']),
        (['מי', 'שמתו', 'ג'], <String>[]),
      ]) {
        expect(
          matchAltTocFlatIndex(index, tokens).map(index.referenceOf),
          expected,
        );
        expect(
          (await finder.findRefs(tokens.join(' ')))
              .where((result) => result.isAltToc)
              .map((result) => result.reference),
          [for (final ref in expected) 'ברכות $ref'],
        );
      }
    });

    test('טבלת מספרים מסכמה אחרת אינה משביתה כותרות חלופיות', () async {
      final bookId = await buildTractate(numbers: false);
      final db = await database.database;
      db.execute('CREATE TABLE alt_toc_entry_number (id INTEGER PRIMARY KEY)');
      expect(await refs(bookId, ['מי', 'שמתו']), ['מי שמתו']);
      final build = repository.beginAltTocFlatIndex();
      while (!await build.step()) {}
      repository.attachAltTocIndex(build.index);
      expect(await refs(bookId, ['מי', 'שמתו']), ['מי שמתו']);
    });

    test('בלי הטבלה, "פרק ג" אינו מנחש לפי מיקום', () async {
      final bookId = await buildTractate(numbers: false);
      expect(await refs(bookId, ['פרק', 'ג']), isEmpty);
      expect(await refs(bookId, ['מי', 'שמתו']), ['מי שמתו']);
    });
  });

  group('SeforimRepository.getAltTocEntriesForReference (flat)', () {
    test('כותרת-משנה נמצאת גם בלי שם החלק — "הלכות הלואה"', () async {
      final bookId = await buildTurWithAltToc();

      final results = await repository.getAltTocEntriesForReference(
        bookId,
        'טור',
        queryTokens: const ['הלכות', 'הלואה'],
      );

      expect(
        results.map((r) => r['reference']),
        equals(['חושן משפט הלכות הלואה']),
      );
    });

    test('מילה ייחודית של כותרת-המשנה לבדה — "ציצית"', () async {
      final bookId = await buildTurWithAltToc();

      final results = await repository.getAltTocEntriesForReference(
        bookId,
        'טור',
        queryTokens: const ['ציצית'],
      );

      expect(
        results.map((r) => r['reference']),
        equals(['אורח חיים הלכות ציצית']),
      );
    });

    test(
      'אנטי-הצפה: שם החלק לבדו מחזיר את החלק, לא את כל הכותרות שתחתיו',
      () async {
        final bookId = await buildTurWithAltToc();

        final results = await repository.getAltTocEntriesForReference(
          bookId,
          'טור',
          queryTokens: const ['חושן'],
        );

        // רק החלק "חושן משפט" — לא "הלכות הלואה"/"הלכות דיינים" שתחתיו.
        expect(results.map((r) => r['reference']), equals(['חושן משפט']));
      },
    );

    test('שאילתה רב-מילתית מלאה (חלק + כותרת) — מאותרת', () async {
      final bookId = await buildTurWithAltToc();

      final results = await repository.getAltTocEntriesForReference(
        bookId,
        'טור',
        queryTokens: const ['חושן', 'משפט', 'הלכות', 'דיינים'],
      );

      expect(
        results.map((r) => r['reference']),
        equals(['חושן משפט הלכות דיינים']),
      );
    });

    test('queryTokens ריק/null מחזיר ריק', () async {
      final bookId = await buildTurWithAltToc();

      expect(
        await repository.getAltTocEntriesForReference(bookId, 'טור'),
        isEmpty,
      );
      expect(
        await repository.getAltTocEntriesForReference(
          bookId,
          'טור',
          queryTokens: const [],
        ),
        isEmpty,
      );
    });
  });

  group('AltToc פר-ספר מתוך הקאש הגלובלי', () {
    Future<void> attachGlobalIndex() async {
      final build = repository.beginAltTocFlatIndex();
      while (!await build.step()) {}
      repository.attachAltTocIndex(build.index);
    }

    const queries = [
      ['הלכות', 'הלואה'],
      ['ציצית'],
      ['חושן'],
      ['חושן', 'משפט', 'הלכות', 'דיינים'],
    ];

    test('מחזיר בדיוק את מה שהבנייה הפר-ספר מחזירה', () async {
      final bookId = await buildTurWithAltToc();
      final perBook = [
        for (final q in queries)
          await repository.getAltTocEntriesForReference(
            bookId,
            'טור',
            queryTokens: q,
          ),
      ];

      await attachGlobalIndex();

      for (var i = 0; i < queries.length; i++) {
        expect(
          await repository.getAltTocEntriesForReference(
            bookId,
            'טור',
            queryTokens: queries[i],
          ),
          perBook[i],
          reason: '${queries[i]}',
        );
      }
    });

    test('אחרי החיבור הספר נקרא מהקאש ולא מהמסד', () async {
      final bookId = await buildTurWithAltToc();
      await attachGlobalIndex();

      final db = await database.database;
      db.execute("INSERT INTO tocText (text) VALUES ('הלכות שבת')");
      db.execute(
        'INSERT INTO alt_toc_entry (structureId, parentId, textId, level) '
        'SELECT id, NULL, ?, 0 FROM alt_toc_structure LIMIT 1',
        [db.lastInsertRowId],
      );

      expect(
        await repository.getAltTocEntriesForReference(
          bookId,
          'טור',
          queryTokens: const ['שבת'],
        ),
        isEmpty,
      );
    });
  });

  // issue #5748 — "טור או"ח שח ו": לטור אין כינוי "טור אורח חיים", והחלק מגיע
  // בראשי תיבות.
  group('ראשי תיבות של החלק בסעיפי השולחן ערוך שבטור', () {
    Future<int> buildTurSeifim() async {
      final catId = await repository.insertCategory(
        const Category(title: 'הלכה', parentId: null, level: 0),
      );
      final bookId = await repository.insertExternalContentBook(
        categoryId: catId,
        title: 'טור',
        filePath: '/tmp/tur.txt',
        fileType: 'txt',
        fileSize: 0,
        lastModified: 0,
        isPersonal: false,
      );
      final db = await database.database;
      db.execute(
        'INSERT INTO alt_toc_structure (bookId, key, title) '
        "VALUES (?, 'ShulchanArukhSeifim', 'סעיפי שולחן ערוך')",
        [bookId],
      );
      final structureId = db.lastInsertRowId;
      int? add(String text, int level, int? parentId) {
        db.execute('INSERT OR IGNORE INTO tocText (text) VALUES (?)', [text]);
        final textId = db.select('SELECT id FROM tocText WHERE text = ?', [
          text,
        ]).single['id'];
        db.execute(
          'INSERT INTO alt_toc_entry (structureId, parentId, textId, level) '
          'VALUES (?, ?, ?, ?)',
          [structureId, parentId, textId, level],
        );
        return db.lastInsertRowId;
      }

      for (final part in ['אורח חיים', 'חושן משפט']) {
        final root = add(part, 0, null);
        add('סעיף ו', 2, add('סימן שח', 1, root));
        add('סעיף א', 2, add('סימן א', 1, root));
        add('סעיף א', 2, add('סימן ב', 1, root));
      }
      return bookId;
    }

    Future<List<Object?>> references(int bookId, List<String> tokens) async =>
        (await repository.getAltTocEntriesForReference(
          bookId,
          'טור',
          queryTokens: tokens,
        )).map((r) => r['reference']).toList();

    for (final withIndex in [false, true]) {
      test(withIndex ? 'מהקאש הגלובלי' : 'מהבנייה הפר-ספר', () async {
        final bookId = await buildTurSeifim();
        if (withIndex) {
          final build = repository.beginAltTocFlatIndex();
          while (!await build.step()) {}
          repository.attachAltTocIndex(build.index);
        }

        expect(await references(bookId, ['אוח', 'שח', 'ו']), [
          'אורח חיים סימן שח סעיף ו',
        ]);
        expect(await references(bookId, ['שח', 'ו']), hasLength(2));
        for (final tokens in [
          ['אוח', 'א', 'א'],
          ['אוח', 'סימן', 'א', 'סעיף', 'א'],
          ['אורח', 'חיים', 'א', 'א'],
        ]) {
          expect(await references(bookId, tokens), [
            'אורח חיים סימן א סעיף א',
          ]);
        }
      });
    }
  });
}
