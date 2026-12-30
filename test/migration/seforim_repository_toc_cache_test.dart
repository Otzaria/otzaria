// Regression tests for SeforimRepository.getTocEntriesForReference + הקאש שלו.
//
// השיפור: SQL רץ פעם אחת לכל bookId; סינון לפי queryTokens עובד in-memory על
// טוקנים מנורמלים מראש. הבדיקות מאמתות שהחוזה (תוצאות) נשמר ושהקאש לא
// פוגע בעקביות לאורך מספר קריאות.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/models/category.dart';
import 'package:otzaria/migration/models/line.dart';
import 'package:otzaria/migration/models/toc_entry.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';
import 'package:path/path.dart' as path;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late MyDatabase database;
  late SeforimRepository repository;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('toc-cache-test-');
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

  // ── helpers ──────────────────────────────────────────────────────────────

  Future<int> createCategory() => repository.insertCategory(
    const Category(title: 'קטגוריה', parentId: null, level: 0),
  );

  Future<int> createBook(int categoryId, String title) =>
      repository.insertExternalContentBook(
        categoryId: categoryId,
        title: title,
        filePath: '/tmp/$title.txt',
        fileType: 'txt',
        fileSize: 0,
        lastModified: 0,
        isPersonal: true,
      );

  Future<void> insertLines(int bookId, List<String> contents) async {
    for (int i = 0; i < contents.length; i++) {
      await repository.insertLine(
        Line(id: 0, bookId: bookId, lineIndex: i, content: contents[i]),
      );
    }
  }

  Future<int> insertToc({
    required int bookId,
    required int lineIndex,
    required String text,
    required int level,
    int? parentId,
  }) => repository.insertTocEntry(
    TocEntry(
      id: 0,
      bookId: bookId,
      parentId: parentId,
      text: text,
      level: level,
      lineIndex: lineIndex,
      lineId: null,
      isLastChild: true,
      hasChildren: false,
    ),
  );

  /// יוצר ספר בסיסי עם שורות + ערכי TOC ומחזיר את bookId.
  /// מבנה TOC לדוגמה:
  /// level 1: "פרק א" (lineIndex 0)
  /// level 2: "פסוק א" (lineIndex 0, parent=פרק א)
  /// level 2: "פסוק ב" (lineIndex 1, parent=פרק א)
  /// level 1: "פרק ב" (lineIndex 2)
  Future<int> buildSampleBook(String title) async {
    final catId = await createCategory();
    final bookId = await createBook(catId, title);
    await insertLines(bookId, ['l0', 'l1', 'l2', 'l3']);

    final pereqA = await insertToc(
      bookId: bookId,
      lineIndex: 0,
      text: 'פרק א',
      level: 1,
    );
    await insertToc(
      bookId: bookId,
      lineIndex: 0,
      text: 'פסוק א',
      level: 2,
      parentId: pereqA,
    );
    await insertToc(
      bookId: bookId,
      lineIndex: 1,
      text: 'פסוק ב',
      level: 2,
      parentId: pereqA,
    );
    await insertToc(bookId: bookId, lineIndex: 2, text: 'פרק ב', level: 1);

    await repository.updateTocEntryLineIdsByLineIndex(bookId);
    return bookId;
  }

  // ── tests ─────────────────────────────────────────────────────────────────

  group('SeforimRepository.getTocEntriesForReference', () {
    test(
      'ללא queryTokens — מחזיר את כל ערכי TOC מסודרים לפי segment',
      () async {
        final bookId = await buildSampleBook('בראשית');

        final results = await repository.getTocEntriesForReference(
          bookId,
          'בראשית',
        );

        // 4 ערכים (פרק א, פסוק א, פסוק ב, פרק ב) — level 0 לא מוכנס בכלל.
        expect(results, hasLength(4));
        expect(results.map((r) => r['reference']).toList(), [
          'בראשית פרק א',
          'בראשית פרק א פסוק א',
          'בראשית פרק א פסוק ב',
          'בראשית פרק ב',
        ]);

        // המיון לפי segment (lineIndex).
        expect(results.map((r) => r['segment']).toList(), [0, 0, 1, 2]);
      },
    );

    test('queryTokens מסנן ברמת טוקן שלם (לא substring)', () async {
      final bookId = await buildSampleBook('בראשית');

      // "א" — טוקן שלם — אמור לתפוס "פרק א" ו"פסוק א" אבל לא "פרק ב".
      final results = await repository.getTocEntriesForReference(
        bookId,
        'בראשית',
        queryTokens: ['א'],
      );

      final refs = results.map((r) => r['reference']).toList();
      expect(refs, contains('בראשית פרק א'));
      expect(refs, isNot(contains('בראשית פרק ב')));
    });

    test('סינון רמה רדודה — level 1 ניצח את level 2 כשגם הוא תואם', () async {
      final bookId = await buildSampleBook('בראשית');

      // "א" תואם גם ל-"פרק א" (level 1) וגם ל-"פסוק א" (level 2).
      // הסינון אמור לשמר רק את level 1.
      final results = await repository.getTocEntriesForReference(
        bookId,
        'בראשית',
        queryTokens: ['א'],
      );

      expect(results, hasLength(1));
      expect(results.first['level'], equals(1));
      expect(results.first['reference'], equals('בראשית פרק א'));
    });

    test('ספר ללא TOC מחזיר רשימה ריקה', () async {
      final catId = await createCategory();
      final bookId = await createBook(catId, 'ספר ריק');
      await insertLines(bookId, ['שורה אחת']);
      // לא מוסיפים tocEntry.

      final results = await repository.getTocEntriesForReference(
        bookId,
        'ספר ריק',
      );

      expect(results, isEmpty);
    });

    test('queryTokens ריק שווה ערך ל-null — מחזיר את כל הערכים', () async {
      final bookId = await buildSampleBook('בראשית');

      final withNull = await repository.getTocEntriesForReference(
        bookId,
        'בראשית',
      );
      final withEmpty = await repository.getTocEntriesForReference(
        bookId,
        'בראשית',
        queryTokens: const [],
      );

      expect(withEmpty.length, equals(withNull.length));
    });

    // ── הקאש ────────────────────────────────────────────────────────────────

    test('קריאה חוזרת עם queryTokens שונים מחזירה תוצאות עקביות', () async {
      final bookId = await buildSampleBook('בראשית');

      // קריאה ראשונה — בלי סינון.
      final all = await repository.getTocEntriesForReference(bookId, 'בראשית');
      expect(all, hasLength(4));

      // קריאה שנייה — עם סינון. אם הקאש הראשון "צרך" את הנתונים, השנייה
      // אמורה עדיין לעבוד.
      final filtered = await repository.getTocEntriesForReference(
        bookId,
        'בראשית',
        queryTokens: ['ב'],
      );
      // "ב" תופס "פרק ב" (level 1) ו"פסוק ב" (level 2) — אבל min-level שומר רק level 1.
      expect(filtered, hasLength(1));
      expect(filtered.first['reference'], equals('בראשית פרק ב'));

      // קריאה שלישית — חוזרים לבלי סינון. הקאש לא אמור להיות פגום.
      final allAgain = await repository.getTocEntriesForReference(
        bookId,
        'בראשית',
      );
      expect(allAgain, hasLength(4));
      expect(
        allAgain.map((r) => r['reference']).toList(),
        equals(all.map((r) => r['reference']).toList()),
      );
    });

    test('הקאש לא מערבב בין ספרים שונים (bookId שונה)', () async {
      final bookA = await buildSampleBook('בראשית');
      final bookB = await buildSampleBook('שמות');

      final aResults = await repository.getTocEntriesForReference(
        bookA,
        'בראשית',
      );
      final bResults = await repository.getTocEntriesForReference(
        bookB,
        'שמות',
      );

      expect(
        aResults.every((r) => (r['reference'] as String).startsWith('בראשית')),
        isTrue,
      );
      expect(
        bResults.every((r) => (r['reference'] as String).startsWith('שמות')),
        isTrue,
      );
    });

    test(
      'הקאש משתמש ב-normalizeForFindRefMatch — סינון "א" לא תופס "יא"',
      () async {
        final catId = await createCategory();
        final bookId = await createBook(catId, 'ירמיהו');
        await insertLines(bookId, ['l0', 'l1']);
        await insertToc(bookId: bookId, lineIndex: 0, text: 'פרק יא', level: 1);
        await insertToc(bookId: bookId, lineIndex: 1, text: 'פרק א', level: 1);
        await repository.updateTocEntryLineIdsByLineIndex(bookId);

        final results = await repository.getTocEntriesForReference(
          bookId,
          'ירמיהו',
          queryTokens: ['א'],
        );

        // צריך לקבל רק את "פרק א", לא את "פרק יא".
        expect(results, hasLength(1));
        expect(results.first['reference'], equals('ירמיהו פרק א'));
      },
    );
  });

  // ── invalidation: מוטציות אחרי קריאה ראשונה ──────────────────────────────

  group('SeforimRepository — invalidation של קאש TOC אחרי מוטציה', () {
    test('insertTocEntry מבטל את הקאש של הספר — ערך חדש נראה מיד', () async {
      final bookId = await buildSampleBook('בראשית');

      // קריאה ראשונה — מאחסנת snapshot בקאש.
      final before = await repository.getTocEntriesForReference(
        bookId,
        'בראשית',
      );
      expect(before, hasLength(4));

      // מוטציה: מוסיפים פרק חדש.
      await insertLines(bookId, ['l4']);
      await insertToc(bookId: bookId, lineIndex: 3, text: 'פרק ג', level: 1);
      await repository.updateTocEntryLineIdsByLineIndex(bookId);

      // קריאה שנייה — הקאש חייב להיות מבוטל.
      final after = await repository.getTocEntriesForReference(
        bookId,
        'בראשית',
      );
      expect(
        after,
        hasLength(5),
        reason: 'הערך החדש חייב להופיע מיד אחרי insertTocEntry',
      );
      expect(
        after.map((r) => r['reference']).toList(),
        contains('בראשית פרק ג'),
      );
    });

    test(
      'deleteBookTocEntries מבטל את הקאש — תוצאות ריקות אחרי המחיקה',
      () async {
        final bookId = await buildSampleBook('בראשית');

        // קריאה ראשונה — מאחסנת snapshot בקאש.
        final before = await repository.getTocEntriesForReference(
          bookId,
          'בראשית',
        );
        expect(before, hasLength(4));

        // מוטציה: מוחקים את כל TOC של הספר.
        await repository.deleteBookTocEntries(bookId);

        // קריאה שנייה — אחרי מחיקה, ה-TOC ריק.
        final after = await repository.getTocEntriesForReference(
          bookId,
          'בראשית',
        );
        expect(
          after,
          isEmpty,
          reason: 'אחרי delete אין TOC — הרשימה חייבת להיות ריקה',
        );
      },
    );

    test('clearBookContent (דרך deleteBookTocEntries) מבטל את הקאש', () async {
      final bookId = await buildSampleBook('בראשית');

      final before = await repository.getTocEntriesForReference(
        bookId,
        'בראשית',
      );
      expect(before, hasLength(4));

      await repository.clearBookContent(bookId);

      final after = await repository.getTocEntriesForReference(
        bookId,
        'בראשית',
      );
      expect(after, isEmpty, reason: 'clearBookContent → TOC ריק, אין ערכים');
    });

    test('updateTocEntryLineIdsByLineIndex מבטל את הקאש של הספר', () async {
      final catId = await createCategory();
      final bookId = await createBook(catId, 'ספר');
      await insertLines(bookId, ['l0', 'l1']);
      await insertToc(bookId: bookId, lineIndex: 0, text: 'פרק א', level: 1);

      // קריאה ראשונה — לפני updateTocEntryLineIdsByLineIndex (אין lineId).
      // כאן segment ייקח את הערך מ-COALESCE(l.lineIndex, t.lineId).
      final before = await repository.getTocEntriesForReference(bookId, 'ספר');
      expect(before, hasLength(1));

      // עכשיו מבצעים את ה-update הגלובלי — חייב לבטל את הקאש.
      await repository.updateTocEntryLineIdsByLineIndex(bookId);

      final after = await repository.getTocEntriesForReference(bookId, 'ספר');
      // עדיין רשומה אחת, אבל הקאש נבנה מחדש (ה-segment עכשיו תואם
      // ל-lineIndex דרך ה-JOIN על line).
      expect(after, hasLength(1));
      expect(after.first['segment'], equals(0));
    });

    // ── חיפוש היררכי ────────────────────────────────────────────────────────

    group('SeforimRepository — חיפוש היררכי', () {
      // buildSampleBook מייצר:
      //   level 1: "פרק א" (lineIndex 0), "פרק ב" (lineIndex 2)
      //   level 2: "פסוק א" (lineIndex 0, parent=פרק א)
      //   level 2: "פסוק ב" (lineIndex 1, parent=פרק א)

      test('שני טוקנים — פרק ופסוק', () async {
        final bookId = await buildSampleBook('בראשית');

        // "א ב" → פרק א, פסוק ב
        final results = await repository.getTocEntriesForReference(
          bookId,
          'בראשית',
          queryTokens: ['א', 'ב'],
        );

        expect(results, hasLength(1));
        expect(results.first['reference'], equals('בראשית פרק א פסוק ב'));
        expect(results.first['level'], equals(2));
      });

      test('טוקן חוזר — פרק א פסוק א (לא מחזיר false-positive)', () async {
        final bookId = await buildSampleBook('בראשית');

        // "א א" → פרק א, פסוק א — לא "פרק ב פסוק א" שאינו קיים כאן
        final results = await repository.getTocEntriesForReference(
          bookId,
          'בראשית',
          queryTokens: ['א', 'א'],
        );

        expect(results, hasLength(1));
        expect(results.first['reference'], equals('בראשית פרק א פסוק א'));
      });

      test('ירידה לרמה 2 כשרמה 1 לא מכילה את הטוקן', () async {
        final bookId = await buildSampleBook('בראשית');

        // "א פסוק" → רמה 1 "פרק א" → ירידה לילדים; "פסוק" מופיע שם
        final results = await repository.getTocEntriesForReference(
          bookId,
          'בראשית',
          queryTokens: ['א', 'פסוק'],
        );

        // שני הפסוקים של פרק א ("פסוק א" ו"פסוק ב") תואמים
        expect(results.map((r) => r['level']).toSet(), equals({2}));
        expect(results.length, greaterThanOrEqualTo(1));
      });

      test('טוקן שאינו קיים כלל — מחזיר רשימה ריקה', () async {
        final bookId = await buildSampleBook('בראשית');

        final results = await repository.getTocEntriesForReference(
          bookId,
          'בראשית',
          queryTokens: ['קלז'],
        );

        expect(results, isEmpty);
      });
    });

    // ── נתיב אבות שלם לרמה 3 ────────────────────────────────────────────────

    group('SeforimRepository — נתיב אבות מלא לרמה 3', () {
      // ספר דוגמה: סימן → סעיף → ס"ק
      Future<int> buildDeepBook(String title) async {
        final catId = await createCategory();
        final bookId = await createBook(catId, title);
        await insertLines(bookId, ['l0', 'l1', 'l2', 'l3', 'l4']);

        // level 1: "סימן יב"
        final simanId = await insertToc(
          bookId: bookId,
          lineIndex: 0,
          text: 'סימן יב',
          level: 1,
        );

        // level 2: "סעיף א" + "סעיף ב" תחת "סימן יב"
        final seifAId = await insertToc(
          bookId: bookId,
          lineIndex: 0,
          text: 'סעיף א',
          level: 2,
          parentId: simanId,
        );
        await insertToc(
          bookId: bookId,
          lineIndex: 2,
          text: 'סעיף ב',
          level: 2,
          parentId: simanId,
        );

        // level 3: "סק א" + "סק ב" + "סק ג" תחת "סעיף א"
        await insertToc(
          bookId: bookId,
          lineIndex: 0,
          text: 'סק א',
          level: 3,
          parentId: seifAId,
        );
        await insertToc(
          bookId: bookId,
          lineIndex: 1,
          text: 'סק ב',
          level: 3,
          parentId: seifAId,
        );
        await insertToc(
          bookId: bookId,
          lineIndex: 2,
          text: 'סק ג',
          level: 3,
          parentId: seifAId,
        );

        await repository.updateTocEntryLineIdsByLineIndex(bookId);
        return bookId;
      }

      test('reference של רמה 3 כולל את כל נתיב האבות', () async {
        final bookId = await buildDeepBook('משנה ברורה');

        final all = await repository.getTocEntriesForReference(
          bookId,
          'משנה ברורה',
        );

        final level3Refs = all
            .where((r) => r['level'] == 3)
            .map((r) => r['reference']);
        expect(level3Refs, contains('משנה ברורה סימן יב סעיף א סק ג'));
      });

      test('חיפוש ["יב", "סק", "ג"] מגיע ל-ס"ק ג דרך דילוג על סעיף', () async {
        final bookId = await buildDeepBook('משנה ברורה');

        final results = await repository.getTocEntriesForReference(
          bookId,
          'משנה ברורה',
          queryTokens: ['יב', 'סק', 'ג'],
        );

        expect(results, hasLength(1));
        expect(
          results.first['reference'],
          equals('משנה ברורה סימן יב סעיף א סק ג'),
        );
        expect(results.first['level'], equals(3));
      });

      test('חיפוש ["יב", "ב"] מוצא סעיף ב ישירות', () async {
        final bookId = await buildDeepBook('משנה ברורה');

        final results = await repository.getTocEntriesForReference(
          bookId,
          'משנה ברורה',
          queryTokens: ['יב', 'ב'],
        );

        expect(results, hasLength(1));
        expect(results.first['reference'], equals('משנה ברורה סימן יב סעיף ב'));
        expect(results.first['level'], equals(2));
      });
    });

    // ── טרנספוזיציה של אותיות עבריות ────────────────────────────────────────

    group('SeforimRepository — טרנספוזיציה עברית', () {
      Future<int> buildTractateBook(String title) async {
        final catId = await createCategory();
        final bookId = await createBook(catId, title);
        await insertLines(bookId, List.generate(80, (i) => 'l$i'));

        // דפים: לט (39) ו-מ (40)
        await insertToc(bookId: bookId, lineIndex: 38, text: 'דף לט', level: 1);
        await insertToc(bookId: bookId, lineIndex: 40, text: 'דף מ', level: 1);

        await repository.updateTocEntryLineIdsByLineIndex(bookId);
        return bookId;
      }

      test('חיפוש "לט" מוצא "דף לט" ישירות', () async {
        final bookId = await buildTractateBook('שבת');

        final results = await repository.getTocEntriesForReference(
          bookId,
          'שבת',
          queryTokens: ['לט'],
        );

        expect(results, hasLength(1));
        expect(results.first['reference'], equals('שבת דף לט'));
      });

      test('חיפוש "טל" (טרנספוזיציה של לט) מוצא "דף לט"', () async {
        final bookId = await buildTractateBook('שבת');

        final results = await repository.getTocEntriesForReference(
          bookId,
          'שבת',
          queryTokens: ['טל'],
        );

        expect(
          results,
          hasLength(1),
          reason: '"טל" הוא טרנספוזיציה של "לט" — חייב למצוא את הדף',
        );
        expect(results.first['reference'], equals('שבת דף לט'));
      });
    });

    // issue #2707 — ציטוט שו"ת "סי' מז" מול כותרות "שאלה מז".
    group('SeforimRepository — שם חלופי למילת מבנה', () {
      Future<int> buildResponsaBook(
        String title,
        List<String> headings, {
        String? category,
      }) async {
        final catId = category == null
            ? await createCategory()
            : await repository.insertCategory(
                Category(title: category, parentId: null, level: 0),
              );
        final bookId = await createBook(catId, title);
        await insertLines(
          bookId,
          List.generate(headings.length + 1, (i) => 'l$i'),
        );
        final root = await insertToc(
          bookId: bookId,
          lineIndex: 0,
          text: title,
          level: 1,
        );
        for (var i = 0; i < headings.length; i++) {
          await insertToc(
            bookId: bookId,
            lineIndex: i + 1,
            text: headings[i],
            level: 2,
            parentId: root,
          );
        }
        await repository.updateTocEntryLineIdsByLineIndex(bookId);
        return bookId;
      }

      for (final keyword in ['סימן', 'סי']) {
        test('"$keyword מז" מוצא את "שאלה מז"', () async {
          final bookId = await buildResponsaBook('פנים מאירות חלק א', [
            'שאלה א',
            'שאלה מז',
          ]);
          final results = await repository.getTocEntriesForReference(
            bookId,
            'פנים מאירות חלק א',
            queryTokens: [keyword, 'מז'],
          );
          expect(results.map((r) => r['reference']), [
            'פנים מאירות חלק א שאלה מז',
          ]);
        });
      }

      test('"סימן ה" מוצא את "תשובה ה"', () async {
        final bookId = await buildResponsaBook('תשובות', [
          'תשובה א',
          'תשובה ה',
        ]);
        final results = await repository.getTocEntriesForReference(
          bookId,
          'תשובות',
          queryTokens: ['סימן', 'ה'],
        );
        expect(results.map((r) => r['reference']), ['תשובות תשובה ה']);
      });

      test('כותרת "סימן" מילולית קודמת ל"תשובה" באותו ספר', () async {
        final bookId = await buildResponsaBook('תשובות', [
          'תשובה ה',
          'סימן ה',
        ]);
        final results = await repository.getTocEntriesForReference(
          bookId,
          'תשובות',
          queryTokens: ['סימן', 'ה'],
        );
        expect(results.map((r) => r['reference']), ['תשובות סימן ה']);
      });

      // issue #8486 — שו"ת הרשב"א חלק א קורא לתשובות "סימן", ושאר החלקים "תשובה".
      Future<List<Object?>> refsFor(
        int bookId,
        String title,
        List<String> tokens, {
        bool alias = true,
      }) async => (await repository.getTocEntriesForReference(
        bookId,
        title,
        queryTokens: tokens,
        responsaUnitAlias: alias,
      )).map((r) => r['reference']).toList();

      for (final keyword in ['תשובה', 'שאלה']) {
        test('"$keyword קלג" מוצא את "סימן קלג" בשו"ת (#8486)', () async {
          final bookId = await buildResponsaBook('שות הרשבא חלק א', [
            'סימן א',
            'סימן קלג',
          ], category: 'שו״ת');
          expect(await refsFor(bookId, 'שות הרשבא חלק א', [keyword, 'קלג']), [
            'שות הרשבא חלק א סימן קלג',
          ]);
        });
      }

      test('חלופת סימן אינה מחפשת במפתחות או בהגהות', () async {
        const title = 'שו"ת לדוגמה';
        final bookId = await buildResponsaBook(title, [
          'סימן ד',
          'לוח המפתחות',
          'הגהות לשו"ע',
        ], category: 'שו״ת');
        // מוסיפים סימן זהה בשני חיבורים נלווים, תחת כותרות שונות.
        final db = await database.database;
        final parents = db.select(
          'SELECT id FROM tocEntry WHERE bookId = ? AND level = 2 ORDER BY id',
          [bookId],
        );
        for (final parent in parents.skip(1)) {
          await insertToc(
            bookId: bookId,
            lineIndex: 1,
            text: 'סימן ד',
            level: 3,
            parentId: parent['id'] as int,
          );
        }
        await repository.updateTocEntryLineIdsByLineIndex(bookId);
        expect(await refsFor(bookId, title, ['לוח', 'המפתחות', 'סימן', 'ד']), [
          '$title לוח המפתחות סימן ד',
        ]);
        expect(await refsFor(bookId, title, ['תשובה', 'ד']), ['$title סימן ד']);
      });

      test('המילה תשובה בתוך נושא הסימן אינה כותרת של תשובה', () async {
        const title = 'שו"ת לדוגמה';
        final bookId = await buildResponsaBook(title, [
          'סימן א',
          'סימן ב - בדיני בעלי תשובה',
        ], category: 'שו״ת');
        expect(await refsFor(bookId, title, ['תשובה', 'א']), ['$title סימן א']);
      });

      test('חלופת סימן משתלבת עם כתיבי אלפים', () async {
        const title = 'שו"ת לדוגמה';
        final bookId = await buildResponsaBook(title, [
          'סימן תתרכה',
        ], category: 'שו״ת');
        expect(await refsFor(bookId, title, ['תשובה', 'אלף', 'כה']), [
          '$title סימן תתרכה',
        ]);
      });

      test('בלי שם ספר מלא לפני "תשובה" אין חלופה (#8486)', () async {
        final bookId = await buildResponsaBook('עמק יהושע חלק א', [
          'סימן א',
        ], category: 'שו״ת');
        expect(
          await refsFor(bookId, 'עמק יהושע חלק א', [
            'שאלה',
            'א',
          ], alias: false),
          isEmpty,
        );
      });

      test(
        'ספר שיש בו כותרות "שאלה"/"תשובה" משלו: "סימן" שבו אינו חלופה (#8486)',
        () async {
          final bookId = await buildResponsaBook('משכנות יעקב', [
            'פד שאלה',
            'הגהות סימן פד',
          ], category: 'שו״ת');
          expect(
            await refsFor(bookId, 'משכנות יעקב', ['תשובה', 'פד']),
            isEmpty,
          );
        },
      );

      test('שורות החלופה מסומנות, ושורה מילולית אינה מסומנת (#8486)', () async {
        final bookId = await buildResponsaBook('שות הרשבא חלק א', [
          'סימן קלג',
        ], category: 'שו״ת');
        final literal = await buildResponsaBook('שות הרשבא חלק ד', [
          'תשובה קלג',
        ], category: 'שו״ת');
        Future<List<Object?>> marks(int id, String title) async => [
          for (final r in await repository.getTocEntriesForReference(
            id,
            title,
            queryTokens: const ['תשובה', 'קלג'],
            responsaUnitAlias: true,
          ))
            r['unitAlias'],
        ];
        expect(await marks(bookId, 'שות הרשבא חלק א'), [true]);
        expect(await marks(literal, 'שות הרשבא חלק ד'), [null]);
      });

      test('כותרת "תשובה" מילולית קודמת ל"סימן" באותו ספר (#8486)', () async {
        final bookId = await buildResponsaBook('תשובות', [
          'סימן ה',
          'תשובה ה',
        ], category: 'שו״ת');
        expect(await refsFor(bookId, 'תשובות', ['תשובה', 'ה']), [
          'תשובות תשובה ה',
        ]);
      });

      test(
        '"תשובה" שאחריה מילה ולא מספר אינה מחליפה את "סימן" (#8486)',
        () async {
          final bookId = await buildResponsaBook('ספר', [
            'סימן א',
          ], category: 'שו״ת');
          expect(
            await refsFor(bookId, 'ספר', ['תשובה', 'סימן', 'א']),
            isNot(contains('ספר סימן א')),
          );
        },
      );

      test('"תשובה ה" אינו מחליף "סימן ה" בספר שאינו שו"ת (#8486)', () async {
        final bookId = await buildResponsaBook('טור', [
          'סימן א',
          'סימן ה',
        ], category: 'הלכה');
        expect(await refsFor(bookId, 'טור', ['תשובה', 'ה']), isEmpty);
      });

      // issue #4893 — אותה רמה נקראת "כלל" בציטוט ו"שער" בספר.
      test('"כלל לה" מוצא את "שער לה"', () async {
        final bookId = await buildResponsaBook('איסור והיתר', [
          'שער א',
          'שער לה',
        ]);
        final results = await repository.getTocEntriesForReference(
          bookId,
          'איסור והיתר',
          queryTokens: ['כלל', 'לה'],
        );
        expect(results.map((r) => r['reference']), ['איסור והיתר שער לה']);
      });

      test('"סק ב" מוצא את "סעיף ב"', () async {
        final bookId = await buildResponsaBook('שפתי כהן', [
          'סעיף א',
          'סעיף ב',
        ]);
        final results = await repository.getTocEntriesForReference(
          bookId,
          'שפתי כהן',
          queryTokens: ['סק', 'ב'],
        );
        expect(results.map((r) => r['reference']), ['שפתי כהן סעיף ב']);
      });

      test('מילת מבנה מילולית קודמת לחלופית', () async {
        final bookId = await buildResponsaBook('ספר', ['כלל ה', 'שער ה']);
        final results = await repository.getTocEntriesForReference(
          bookId,
          'ספר',
          queryTokens: ['שער', 'ה'],
        );
        expect(results.map((r) => r['reference']), ['ספר שער ה']);
      });

      test('"הלכה ב" אינו "פרק ב" — פרק אינו שם חלופי', () async {
        final bookId = await buildResponsaBook('הלכות שבת', [
          'פרק א',
          'פרק ב',
        ]);
        final results = await repository.getTocEntriesForReference(
          bookId,
          'הלכות שבת',
          queryTokens: ['הלכה', 'ב'],
        );
        expect(
          results.map((r) => r['reference']),
          isNot(contains('הלכות שבת פרק ב')),
        );
      });

      Future<int> buildSimanBook(
        String title,
        List<(int, String)> seifim,
      ) async {
        final catId = await createCategory();
        final bookId = await createBook(catId, title);
        await insertLines(bookId, List.generate(12, (i) => 'l$i'));
        final siman = await insertToc(
          bookId: bookId,
          lineIndex: 0,
          text: 'סימן כה',
          level: 1,
        );
        for (final (lineIndex, text) in seifim) {
          await insertToc(
            bookId: bookId,
            lineIndex: lineIndex,
            text: text,
            level: 2,
            parentId: siman,
          );
        }
        await repository.updateTocEntryLineIdsByLineIndex(bookId);
        return bookId;
      }

      test('"סק ב" אינו נקרא כ"קס" (160)', () async {
        final bookId = await buildSimanBook('כף החיים', [
          (1, 'סעיף קטן ב'),
          (3, 'סעיף קטן קס'),
        ]);
        final results = await repository.getTocEntriesForReference(
          bookId,
          'כף החיים',
          queryTokens: ['סימן', 'כה', 'סק', 'ב'],
        );
        expect(results.map((r) => r['reference']), [
          'כף החיים סימן כה סעיף קטן ב',
        ]);
      });

      test('"סימן כה סק ב" מוצא את "סעיף ב" תחת הסימן', () async {
        final bookId = await buildSimanBook('שפתי כהן', [
          (1, 'סעיף א'),
          (3, 'סעיף ב'),
        ]);
        final results = await repository.getTocEntriesForReference(
          bookId,
          'שפתי כהן',
          queryTokens: ['סימן', 'כה', 'סק', 'ב'],
        );
        expect(results.map((r) => r['reference']), [
          'שפתי כהן סימן כה סעיף ב',
        ]);
      });

      test('"שאלה" אינה חלופה למילת מבנה שאינה "סימן"', () async {
        final bookId = await buildResponsaBook('תשובות', ['שאלה ה']);
        final results = await repository.getTocEntriesForReference(
          bookId,
          'תשובות',
          queryTokens: ['כלל', 'ה'],
        );
        expect(
          results.map((r) => r['reference']),
          isNot(contains('תשובות שאלה ה')),
        );
      });

      test('"תשובה" בשם הספר אינה מחליפה את "סימן"', () async {
        final catId = await createCategory();
        final bookId = await createBook(catId, 'שערי תשובה');
        await insertLines(bookId, ['l0', 'l1']);
        final root = await insertToc(
          bookId: bookId,
          lineIndex: 0,
          text: 'שערי תשובה',
          level: 0,
        );
        await insertToc(
          bookId: bookId,
          lineIndex: 1,
          text: 'פרק א',
          level: 1,
          parentId: root,
        );
        await repository.updateTocEntryLineIdsByLineIndex(bookId);
        final results = await repository.getTocEntriesForReference(
          bookId,
          'שערי תשובה',
          queryTokens: ['סימן', 'א'],
        );
        expect(results, isEmpty);
      });

      test('"סימן" אחרי "הלכות תשובה" אינו נבלע כחזרה על "תשובה"', () async {
        final catId = await createCategory();
        final bookId = await createBook(catId, 'משנה תורה');
        await insertLines(bookId, ['l0', 'l1']);
        final hilchot = await insertToc(
          bookId: bookId,
          lineIndex: 0,
          text: 'הלכות תשובה',
          level: 1,
        );
        await insertToc(
          bookId: bookId,
          lineIndex: 1,
          text: 'פרק א',
          level: 2,
          parentId: hilchot,
        );
        await repository.updateTocEntryLineIdsByLineIndex(bookId);
        final results = await repository.getTocEntriesForReference(
          bookId,
          'משנה תורה',
          queryTokens: ['הלכות', 'תשובה', 'סימן', 'א'],
        );
        expect(
          results.map((r) => r['reference']),
          isNot(contains('משנה תורה הלכות תשובה פרק א')),
        );
      });

      for (final (headings, expected) in [
        (['תשובה ה'], ['תשובה ה']),
        (['תשובה ה', 'סימן ה'], ['סימן ה']),
      ]) {
        test('AltToc: "סימן ה" מול $headings', () async {
          final bookId = await buildResponsaBook('תשובות', ['תשובה א']);
          final db = await database.database;
          db.execute(
            'INSERT INTO alt_toc_structure (bookId, key, title, heTitle) '
            'VALUES (?, ?, ?, ?)',
            [bookId, 'Topic', 'Topic', 'נושאים'],
          );
          final structureId = db.lastInsertRowId;
          final lineId =
              db.select('SELECT id FROM line WHERE bookId = ? LIMIT 1', [
                    bookId,
                  ]).first['id']
                  as int;
          for (final heading in headings) {
            db.execute('INSERT INTO tocText (text) VALUES (?)', [heading]);
            db.execute(
              'INSERT INTO alt_toc_entry (structureId, parentId, textId, '
              'level, lineId, isLastChild, hasChildren) '
              'VALUES (?, NULL, ?, 1, ?, 1, 0)',
              [structureId, db.lastInsertRowId, lineId],
            );
          }
          final results = await repository.getAltTocEntriesForReference(
            bookId,
            'תשובות',
            queryTokens: ['סימן', 'ה'],
          );
          expect(
            results.map((r) => r['reference']),
            expected,
          );
        });
      }
    });

    test('הקאש מבוטל לספר ספציפי בלבד — שאר הספרים נשארים cached', () async {
      final bookA = await buildSampleBook('בראשית');
      final bookB = await buildSampleBook('שמות');

      // אחסון בקאש לשני הספרים.
      final aBefore = await repository.getTocEntriesForReference(
        bookA,
        'בראשית',
      );
      final bBefore = await repository.getTocEntriesForReference(bookB, 'שמות');
      expect(aBefore, hasLength(4));
      expect(bBefore, hasLength(4));

      // מוטציה רק ב-bookA.
      await repository.deleteBookTocEntries(bookA);

      // bookA — אחרי delete, TOC ריק (cache invalidated).
      final aAfter = await repository.getTocEntriesForReference(
        bookA,
        'בראשית',
      );
      expect(aAfter, isEmpty);

      // bookB — נשאר זהה (לא הושפע).
      final bAfter = await repository.getTocEntriesForReference(bookB, 'שמות');
      expect(bAfter, hasLength(4));
      expect(
        bAfter.map((r) => r['reference']).toList(),
        equals(bBefore.map((r) => r['reference']).toList()),
      );
    });
  });

  // ── Fallback שטוח לכותרת עמוקה כשאין alt_toc ("הזוהר המתורגם דף לו") ────────
  group('SeforimRepository — fallback שטוח ל-TOC עמוק בלי alt_toc', () {
    // מבנה זהה ל"הזוהר המתורגם": ספר(L1) → פרשה(L2) → דף(L3), ללא alt_toc.
    Future<int> buildBuriedDafBook(String title) async {
      final catId = await createCategory();
      final bookId = await createBook(catId, title);
      await insertLines(bookId, ['l0', 'l1', 'l2', 'l3']);

      final bookNode = await insertToc(
        bookId: bookId,
        lineIndex: 0,
        text: title,
        level: 1,
      );
      final parsha = await insertToc(
        bookId: bookId,
        lineIndex: 0,
        text: 'פרשת בראשית',
        level: 2,
        parentId: bookNode,
      );
      await insertToc(
        bookId: bookId,
        lineIndex: 1,
        text: 'דף לו עמוד א',
        level: 3,
        parentId: parsha,
      );
      await insertToc(
        bookId: bookId,
        lineIndex: 2,
        text: 'דף לז עמוד א',
        level: 3,
        parentId: parsha,
      );

      await repository.updateTocEntryLineIdsByLineIndex(bookId);
      return bookId;
    }

    test('טוקן בודד "לו" מגיע ל"דף לו" העמוק כש-alt_toc חסר', () async {
      final bookId = await buildBuriedDafBook('הזוהר המתורגם בראשית');

      final results = await repository.getTocEntriesForReference(
        bookId,
        'הזוהר המתורגם בראשית',
        queryTokens: ['לו'],
      );

      // רק "דף לו" — ולא "דף לז" — מאשר שאין הצפה (ההגנה: הטוקן בעלה).
      expect(results, hasLength(1));
      expect(results.first['reference'], contains('דף לו עמוד א'));
      expect(results.first['reference'], isNot(contains('דף לז')));
      expect(results.first['level'], equals(3));
    });

    test(
      'כש-ההיררכי מצליח ה-fallback לא נכנס — אין הזרקת "דף" מיותרת',
      () async {
        final bookId = await buildBuriedDafBook('הזוהר המתורגם בראשית');

        // "בראשית" חוזר על שם הספר ולכן מכוון לכותרת שתחתיו, וה-fallback נדלג.
        // אסור שיופיעו ערכי ה"דף" העמוקים.
        final results = await repository.getTocEntriesForReference(
          bookId,
          'הזוהר המתורגם בראשית',
          queryTokens: ['בראשית'],
        );

        expect(results.map((r) => (r['reference'], r['level'])), [
          ('הזוהר המתורגם בראשית פרשת בראשית', 2),
        ]);
        expect(
          results.every((r) => !(r['reference'] as String).contains('דף')),
          isTrue,
        );
      },
    );
  });

  // ── ציטוט-דף: "ב" בודד לא תופס את צד ע"ב של כל דף במסכת ──────────────────
  group('SeforimRepository — ציטוט דף (התאמה מיקומית של עמוד)', () {
    // מסכת גמרא רגילה: דפים ברמה 1 עם סימון עמוד "." (ע"א) ו-":" (ע"ב).
    Future<int> buildGemaraBook(String title) async {
      final catId = await createCategory();
      final bookId = await createBook(catId, title);
      await insertLines(bookId, List.generate(6, (i) => 'l$i'));

      const dapim = ['דף ב.', 'דף ב:', 'דף ג.', 'דף ג:', 'דף ד.', 'דף ד:'];
      for (var i = 0; i < dapim.length; i++) {
        await insertToc(bookId: bookId, lineIndex: i, text: dapim[i], level: 1);
      }
      await repository.updateTocEntryLineIdsByLineIndex(bookId);
      return bookId;
    }

    test('"ב" בודד מחזיר רק את שני צדי דף ב — לא את ע"ב של כל דף', () async {
      final bookId = await buildGemaraBook('כריתות');

      final results = await repository.getTocEntriesForReference(
        bookId,
        'כריתות',
        queryTokens: ['ב'],
      );

      final refs = results.map((r) => r['reference']).toSet();
      expect(refs, equals({'כריתות דף ב.', 'כריתות דף ב:'}));
    });

    test('"ב ב" מחזיר רק דף ב ע"ב', () async {
      final bookId = await buildGemaraBook('כריתות');

      final results = await repository.getTocEntriesForReference(
        bookId,
        'כריתות',
        queryTokens: ['ב', 'ב'],
      );

      expect(results, hasLength(1));
      expect(results.first['reference'], equals('כריתות דף ב:'));
    });

    test('"ב א" מחזיר רק דף ב ע"א', () async {
      final bookId = await buildGemaraBook('כריתות');

      final results = await repository.getTocEntriesForReference(
        bookId,
        'כריתות',
        queryTokens: ['ב', 'א'],
      );

      expect(results, hasLength(1));
      expect(results.first['reference'], equals('כריתות דף ב.'));
    });

    test('אות שאינה עמוד ("ג") ממשיכה להחזיר את שני צדי הדף', () async {
      final bookId = await buildGemaraBook('כריתות');

      final results = await repository.getTocEntriesForReference(
        bookId,
        'כריתות',
        queryTokens: ['ג'],
      );

      final refs = results.map((r) => r['reference']).toSet();
      expect(refs, equals({'כריתות דף ג.', 'כריתות דף ג:'}));
    });

    test(
      'פירוש דליל שאין בו דף ב — מחזיר ריק ולא מציף את דפי צד ע"ב',
      () async {
        final catId = await createCategory();
        final bookId = await createBook(catId, 'חידושי אגדות על כריתות');
        await insertLines(bookId, List.generate(3, (i) => 'l$i'));
        // פירוש שמתחיל בדף ה' — אין בו דף ב'. כל הדפים בצד ע"ב (":").
        for (var i = 0; i < 3; i++) {
          await insertToc(
            bookId: bookId,
            lineIndex: i,
            text: ['דף ה:', 'דף ו:', 'דף ז:'][i],
            level: 1,
          );
        }
        await repository.updateTocEntryLineIdsByLineIndex(bookId);

        final results = await repository.getTocEntriesForReference(
          bookId,
          'חידושי אגדות על כריתות',
          queryTokens: ['ב'],
        );

        expect(results, isEmpty);
      },
    );

    /// ספר(L1) → [parent](L2) → [headings](L3), כמו פירושים על מסכת.
    Future<int> buildNestedDafBook(
      String title,
      List<String> headings, {
      String parent = 'פרק א',
    }) async {
      final catId = await createCategory();
      final bookId = await createBook(catId, title);
      await insertLines(
        bookId,
        List.generate(headings.length + 1, (i) => 'l$i'),
      );
      final bookNode = await insertToc(
        bookId: bookId,
        lineIndex: 0,
        text: title,
        level: 1,
      );
      final parentNode = await insertToc(
        bookId: bookId,
        lineIndex: 0,
        text: parent,
        level: 2,
        parentId: bookNode,
      );
      for (var i = 0; i < headings.length; i++) {
        await insertToc(
          bookId: bookId,
          lineIndex: i + 1,
          text: headings[i],
          level: 3,
          parentId: parentNode,
        );
      }
      await repository.updateTocEntryLineIdsByLineIndex(bookId);
      return bookId;
    }

    Future<Set<Object?>> refsFor(int bookId, String title, String query) async {
      final results = await repository.getTocEntriesForReference(
        bookId,
        title,
        queryTokens: normalizeForFindRefMatch(query).split(' '),
      );
      return results.map((r) => r['reference']).toSet();
    }

    test('כותרת "דף ב ע"ב" תואמת ל-"דף ב:"', () async {
      const title = 'ראשון לציון על סוכה';
      final bookId = await buildNestedDafBook(title, [
        'דף ב ע"ב',
        'דף ג ע"א',
        'דף ג ע"ב',
      ]);

      expect(await refsFor(bookId, title, 'דף ב:'), {
        '$title פרק א דף ב ע"ב',
      });
      expect(await refsFor(bookId, title, 'דף ג.'), {
        '$title פרק א דף ג ע"א',
      });
    });

    test('כותרת "ב." בלי "דף" בספר דפים תואמת ל-"דף ב."', () async {
      const title = 'ציון לנפש חיה על פסחים';
      final bookId = await buildNestedDafBook(title, [
        'ב.',
        'ב:',
        'ג.',
        'יב.',
      ], parent: 'פסחים');

      expect(await refsFor(bookId, title, 'דף ב.'), {
        '$title פסחים ב.',
      });
      expect(await refsFor(bookId, title, 'דף ב'), {
        '$title פסחים ב.',
        '$title פסחים ב:',
      });
    });

    test('כותרת "תלמוד ב." תואמת ל-"דף ב."', () async {
      final catId = await createCategory();
      const title = 'מאירי על ברכות';
      final bookId = await createBook(catId, title);
      const headings = ['הקדמה', 'תלמוד ב.', 'תלמוד ב:', 'תלמוד ג.'];
      await insertLines(bookId, List.generate(headings.length, (i) => 'l$i'));
      for (var i = 0; i < headings.length; i++) {
        await insertToc(
          bookId: bookId,
          lineIndex: i,
          text: headings[i],
          level: 1,
        );
      }
      await repository.updateTocEntryLineIdsByLineIndex(bookId);

      expect(await refsFor(bookId, title, 'דף ב.'), {'$title תלמוד ב.'});
    });

    test('סעיפים ממוספרים ("א.", "ב.") אינם כותרות דף', () async {
      const title = 'ספר סעיפים';
      final bookId = await buildNestedDafBook(title, ['א.', 'ב.', 'ג.']);

      expect(await refsFor(bookId, title, 'דף ב'), isEmpty);
    });
  });

  // ── כותרת רב-מילים ברמה עליונה ("טור" → "אורח חיים" → "סימן יב") ──────────

  group('כותרת חלק רב-מילים', () {
    /// מבנה ה-TOC של "טור": חלקים ברמה 1, סימנים ברמה 2 תחתיהם.
    Future<int> buildTur() async {
      final catId = await createCategory();
      final bookId = await createBook(catId, 'טור');
      await insertLines(bookId, List.generate(12, (i) => 'l$i'));

      var line = 0;
      for (final part in ['אורח חיים', 'יורה דעה']) {
        final partId = await insertToc(
          bookId: bookId,
          lineIndex: line++,
          text: part,
          level: 1,
        );
        for (final siman in ['א', 'יב']) {
          await insertToc(
            bookId: bookId,
            lineIndex: line++,
            text: 'סימן $siman',
            level: 2,
            parentId: partId,
          );
        }
      }
      await repository.updateTocEntryLineIdsByLineIndex(bookId);
      return bookId;
    }

    Future<Set<String>> refsFor(int bookId, List<String> tokens) async {
      final results = await repository.getTocEntriesForReference(
        bookId,
        'טור',
        queryTokens: tokens,
      );
      return results.map((r) => r['reference'] as String).toSet();
    }

    test('מילה שנייה של הכותרת אינה מפילה את שאר השאילתה', () async {
      // "חיים" כבר נבלע בהתאמת "אורח חיים" ואין לו התאמה בין הסימנים; בעבר
      // הוא עצר את הסריקה ו-"יב" נזרק, כך שהתוצאה הייתה תחילת "אורח חיים".
      final bookId = await buildTur();

      expect(
        await refsFor(bookId, ['אורח', 'חיים', 'יב']),
        equals({'טור אורח חיים סימן יב'}),
      );
      expect(
        await refsFor(bookId, ['יורה', 'דעה', 'יב']),
        equals({'טור יורה דעה סימן יב'}),
      );
    });

    test('ראשי-תיבות של שם החלק ("יו״ד" ← "יורה דעה")', () async {
      final bookId = await buildTur();

      expect(
        await refsFor(bookId, ['אוח', 'יב']),
        equals({'טור אורח חיים סימן יב'}),
      );
      expect(
        await refsFor(bookId, ['יוד', 'יב']),
        equals({'טור יורה דעה סימן יב'}),
      );
    });

    test('התאמה מילולית קודמת לראשי-תיבות', () async {
      // "אורח" הוא גם תחילית לגיטימית של "אורח חיים" — ההתאמה המילולית
      // מכריעה, וראשי-התיבות אינם מרחיבים את התוצאה לחלק השני.
      final bookId = await buildTur();

      expect(
        await refsFor(bookId, ['אורח', 'יב']),
        equals({'טור אורח חיים סימן יב'}),
      );
    });
  });

  // issue #1200 — "בית יוסף סימן ה": הסימן יושב מתחת לחלקי הטור (אורח חיים,
  // יורה דעה...), והחיפוש ההיררכי נעצר ברמת החלקים. ה-fallback השטוח שהיה
  // מציל את זה מנוטרל לספרים עם alt_toc — ובית יוסף הוא כזה.
  group('ציטוט שמדלג על רמת ביניים (issue #1200)', () {
    Future<int> buildTurLikeBook({
      required bool withAltToc,
      String targetHeading = 'סימן ה',
      String? decoyChildHeading,
    }) async {
      final catId = await createCategory();
      final bookId = await createBook(catId, 'בית יוסף');
      await insertLines(bookId, ['l0', 'l1', 'l2', 'l3']);
      final orach = await insertToc(
        bookId: bookId,
        lineIndex: 0,
        text: 'אורח חיים',
        level: 1,
      );
      final simanD = await insertToc(
        bookId: bookId,
        lineIndex: 0,
        text: 'סימן ד',
        level: 2,
        parentId: orach,
      );
      await insertToc(
        bookId: bookId,
        lineIndex: 1,
        text: targetHeading,
        level: 2,
        parentId: orach,
      );
      final yoreh = await insertToc(
        bookId: bookId,
        lineIndex: 2,
        text: 'יורה דעה',
        level: 1,
      );
      await insertToc(
        bookId: bookId,
        lineIndex: 3,
        text: targetHeading,
        level: 2,
        parentId: yoreh,
      );
      if (decoyChildHeading != null) {
        await insertToc(
          bookId: bookId,
          lineIndex: 0,
          text: decoyChildHeading,
          level: 3,
          parentId: simanD,
        );
      }
      await repository.updateTocEntryLineIdsByLineIndex(bookId);
      if (withAltToc) {
        final db = await database.database;
        db.execute(
          'INSERT INTO alt_toc_structure (bookId, key, title, heTitle) '
          'VALUES (?, ?, ?, ?)',
          [bookId, 'Topic', 'Topic', 'נושאים'],
        );
        final structureId = db.lastInsertRowId;
        final lineId =
            db.select('SELECT id FROM line WHERE bookId = ? LIMIT 1', [
                  bookId,
                ]).first['id']
                as int;
        db.execute('INSERT INTO tocText (text) VALUES (?)', ['הלכות ציצית']);
        db.execute(
          'INSERT INTO alt_toc_entry '
          '(structureId, parentId, textId, level, lineId, isLastChild, hasChildren) '
          'VALUES (?, NULL, ?, 1, ?, 1, 0)',
          [structureId, db.lastInsertRowId, lineId],
        );
      }
      return bookId;
    }

    test('בלי alt_toc — "סימן ה" נמצא בשני החלקים (fallback שטוח)', () async {
      final bookId = await buildTurLikeBook(withAltToc: false);
      final results = await repository.getTocEntriesForReference(
        bookId,
        'בית יוסף',
        queryTokens: ['סימן', 'ה'],
      );
      expect(results.map((r) => r['reference']), [
        'בית יוסף אורח חיים סימן ה',
        'בית יוסף יורה דעה סימן ה',
      ]);
    });

    test(
      'עם alt_toc — "סימן ה" נמצא בשני החלקים גם בלי לציין את החלק',
      () async {
        final bookId = await buildTurLikeBook(withAltToc: true);
        final results = await repository.getTocEntriesForReference(
          bookId,
          'בית יוסף',
          queryTokens: ['סימן', 'ה'],
        );
        expect(
          results.map((r) => r['reference']),
          ['בית יוסף אורח חיים סימן ה', 'בית יוסף יורה דעה סימן ה'],
          reason: 'הציטוט מדלג על רמת החלק — כמו "בית יוסף אורח חיים סימן ה" שכן עובד',
        );
      },
    );

    test('עם alt_toc — הנתיב המלא ממשיך לעבוד', () async {
      final bookId = await buildTurLikeBook(withAltToc: true);
      final results = await repository.getTocEntriesForReference(
        bookId,
        'בית יוסף',
        queryTokens: ['אורח', 'חיים', 'סימן', 'ה'],
      );
      expect(results.map((r) => r['reference']), ['בית יוסף אורח חיים סימן ה']);
    });

    test('עם alt_toc — לא מחזיר תת-כותרת שמכילה רק את הטוקן האחרון', () async {
      final bookId = await buildTurLikeBook(
        withAltToc: true,
        decoyChildHeading: 'סעיף קטן ה',
      );
      final results = await repository.getTocEntriesForReference(
        bookId,
        'בית יוסף',
        queryTokens: ['סימן', 'ה'],
      );

      expect(results.map((r) => r['reference']), [
        'בית יוסף אורח חיים סימן ה',
        'בית יוסף יורה דעה סימן ה',
      ]);
    });

    test('עם alt_toc — "פרק א" אינו מזוהה בטעות כציטוט דף', () async {
      final bookId = await buildTurLikeBook(
        withAltToc: true,
        targetHeading: 'פרק א',
      );
      final results = await repository.getTocEntriesForReference(
        bookId,
        'בית יוסף',
        queryTokens: ['פרק', 'א'],
      );

      expect(results.map((r) => r['reference']), [
        'בית יוסף אורח חיים פרק א',
        'בית יוסף יורה דעה פרק א',
      ]);
    });

    test('עם alt_toc — ציטוט דף מפורש נשאר מחוץ ל-fallback', () async {
      final bookId = await buildTurLikeBook(
        withAltToc: true,
        targetHeading: 'דף ב',
      );
      final results = await repository.getTocEntriesForReference(
        bookId,
        'בית יוסף',
        queryTokens: ['דף', 'ב'],
      );

      expect(results, isEmpty);
    });

    // issue #1359 — "בית יוסף תקיב": מספר סימן לבד, בלי "סימן" ובלי החלק.
    test('עם alt_toc — מספר סימן בודד נמצא בחלק שבו הוא קיים', () async {
      final bookId = await buildTurLikeBook(withAltToc: true);
      final results = await repository.getTocEntriesForReference(
        bookId,
        'בית יוסף',
        queryTokens: ['ד'],
      );
      expect(results.map((r) => r['reference']), ['בית יוסף אורח חיים סימן ד']);
    });

    test('עם alt_toc — מספר סימן בודד מחזיר את כל החלקים לבחירה', () async {
      final bookId = await buildTurLikeBook(withAltToc: true);
      final results = await repository.getTocEntriesForReference(
        bookId,
        'בית יוסף',
        queryTokens: ['ה'],
      );
      expect(results.map((r) => r['reference']), [
        'בית יוסף אורח חיים סימן ה',
        'בית יוסף יורה דעה סימן ה',
      ]);
    });

    test(
      'עם alt_toc — טוקן בודד שה-alt_toc מוצא נשאר מחוץ ל-fallback',
      () async {
        final bookId = await buildTurLikeBook(
          withAltToc: true,
          decoyChildHeading: 'ציצית',
        );
        final results = await repository.getTocEntriesForReference(
          bookId,
          'בית יוסף',
          queryTokens: ['ציצית'],
        );
        expect(results, isEmpty);
      },
    );
  });

  group('תקרת קאש ה-TOC (LRU לפי מספר ערכים)', () {
    Future<List<int>> buildBooks(int count) async => [
      for (var i = 0; i < count; i++) await buildSampleBook('ספר $i'),
    ];

    test('מפנה את הספר שלא נקרא זמן רב ביותר', () async {
      final lru = SeforimRepository(database, tocCacheMaxEntries: 8);
      final [a, b, c] = await buildBooks(3);
      await lru.getTocEntriesForReference(a, 'ספר 0');
      await lru.getTocEntriesForReference(b, 'ספר 1');
      expect(lru.debugTocCacheEntryCount, 8);

      // קריאה חוזרת ל-a הופכת את b לישן ביותר.
      await lru.getTocEntriesForReference(a, 'ספר 0');
      await lru.getTocEntriesForReference(c, 'ספר 2');

      expect(lru.debugTocCachedBookIds, [a, c]);
      expect(lru.debugTocCacheEntryCount, 8);
      expect(
        await lru.getTocEntriesForReference(b, 'ספר 1'),
        hasLength(4),
        reason: 'ספר שפונה נבנה מחדש מהמסד',
      );
      expect(lru.debugTocCachedBookIds, [c, b]);
    });

    test('ספר שגדול מהתקרה לבדו נשמר', () async {
      final lru = SeforimRepository(database, tocCacheMaxEntries: 2);
      final [a, b] = await buildBooks(2);
      await lru.getTocEntriesForReference(a, 'ספר 0');
      expect(lru.debugTocCachedBookIds, [a]);
      await lru.getTocEntriesForReference(b, 'ספר 1');
      expect(lru.debugTocCachedBookIds, [b]);
      expect(lru.debugTocCacheEntryCount, 4);
    });
  });

  group('מספר סודר וכתיב מקובל בכותרות', () {
    Future<int> buildFlatBook(String title, List<String> headings) async {
      final bookId = await createBook(await createCategory(), title);
      await insertLines(bookId, [for (final h in headings) 'l $h']);
      for (var i = 0; i < headings.length; i++) {
        await insertToc(
          bookId: bookId,
          lineIndex: i,
          text: headings[i],
          level: 1,
        );
      }
      await repository.updateTocEntryLineIdsByLineIndex(bookId);
      return bookId;
    }

    Future<List<String>> refsFor(
      int bookId,
      String title,
      List<String> tokens, {
      bool completeOnly = true,
    }) async => [
      for (final r in await repository.getTocEntriesForReference(
        bookId,
        title,
        queryTokens: tokens,
      ))
        if (!completeOnly || r['partialMatch'] != true)
          r['reference'] as String,
    ];

    test('"חלק ראשון" נתפסת גם ב"א" וב"חלק א"', () async {
      const title = 'משפטי שבועות';
      final bookId = await buildFlatBook(title, [
        'פתח דבר',
        'מבוא',
        'חלק ראשון',
        'חלק שני',
        'הוספות',
      ]);
      for (final tokens in [
        ['א'],
        ['חלק', 'א'],
        ['חלק', 'ראשון'],
      ]) {
        expect(await refsFor(bookId, title, tokens), [
          '$title חלק ראשון',
        ], reason: '$tokens');
      }
      expect(await refsFor(bookId, title, ['חלק', 'ב']), ['$title חלק שני']);
    });

    test('"שער א" במשפטי שבועות מגיע ל"חלק ראשון" (#5697)', () async {
      for (final title in ['משפטי שבועות', 'משפטי שבועות (נוסח כתב היד)']) {
        final bookId = await buildFlatBook(title, [
          'פתח דבר',
          'חלק ראשון',
          'חלק שני',
        ]);
        expect(await refsFor(bookId, title, ['שער', 'א']), [
          '$title חלק ראשון',
        ], reason: title);
        expect(await refsFor(bookId, title, ['שער', 'ב']), [
          '$title חלק שני',
        ], reason: title);
        expect(await refsFor(bookId, title, ['חלק', 'א']), [
          '$title חלק ראשון',
        ], reason: title);
        expect(await refsFor(bookId, title, ['שער', 'ג']), isEmpty);
      }
    });

    // issue #7694: בתורת הבית הכותרות הן "הבית השביעי" / "השער השלישי", עם
    // ה' הידיעה גם במילת היחידה, ולכן "ז ג" ו"שער שלישי" לא נמצאו.
    test(
      'מילת יחידה עם ה\' הידיעה ("השער השלישי") נתפסת באותיות (#7694)',
      () async {
        const title = 'תורת הבית הארוך';
        final bookId = await createBook(await createCategory(), title);
        await insertLines(bookId, ['l0', 'l1', 'l2', 'l3', 'l4']);
        var line = 0;
        for (final house in ['הבית הראשון', 'הבית השביעי']) {
          final parent = await insertToc(
            bookId: bookId,
            lineIndex: line,
            text: house,
            level: 1,
          );
          for (final gate in ['השער הראשון', 'השער השני', 'השער השלישי']) {
            if (house == 'הבית הראשון' && gate == 'השער השלישי') continue;
            await insertToc(
              bookId: bookId,
              lineIndex: line++,
              text: gate,
              level: 2,
              parentId: parent,
            );
          }
        }
        await repository.updateTocEntryLineIdsByLineIndex(bookId);

        const target = '$title הבית השביעי השער השלישי';
        const queries = [
          'ז ג',
          'בית ז שער ג',
          'בית שביעי שער שלישי',
          'הבית השביעי השער השלישי',
        ];
        expect(
          {
            for (final query in queries)
              query: await refsFor(bookId, title, query.split(' ')),
          },
          {
            for (final query in queries) query: [target],
          },
        );
        expect(await refsFor(bookId, title, ['א', 'ג']), isEmpty);
      },
    );

    test('"שער" אינו מתאים ל"חלק" בספר בלי כינוי', () async {
      const title = 'ספר אחר';
      final bookId = await buildFlatBook(title, ['חלק ראשון', 'חלק שני']);
      expect(await refsFor(bookId, title, ['שער', 'א']), isEmpty);
    });

    test('אות בשם ספר עם מספר סודר אינה מספקת מיקום', () async {
      const title = 'ספר חלק ראשון ב';
      final bookId = await createBook(await createCategory(), title);
      await insertLines(bookId, ['מבוא', 'סימן ג']);
      final intro = await insertToc(
        bookId: bookId,
        lineIndex: 0,
        text: 'מבוא',
        level: 1,
      );
      await insertToc(
        bookId: bookId,
        lineIndex: 1,
        text: 'סימן ג',
        level: 2,
        parentId: intro,
      );
      await repository.updateTocEntryLineIdsByLineIndex(bookId);
      expect(await refsFor(bookId, title, ['ב', 'ג']), isEmpty);
    });

    test('מילה סודרת שייכת לשער שצוין גם כשהיא מופיעה בילד', () async {
      const title = 'ספר בדיקה';
      final bookId = await createBook(await createCategory(), title);
      await insertLines(bookId, ['שער ראשון', 'חלק ראשון']);
      final gate = await insertToc(
        bookId: bookId,
        lineIndex: 0,
        text: 'שער ראשון',
        level: 1,
      );
      await insertToc(
        bookId: bookId,
        lineIndex: 1,
        text: 'חלק ראשון',
        level: 2,
        parentId: gate,
      );
      await repository.updateTocEntryLineIdsByLineIndex(bookId);
      expect(await refsFor(bookId, title, ['שער', 'ראשון']), [
        '$title שער ראשון',
      ]);
    });

    test('צורה מילולית קודמת למספר בתוכן העניינים של אותו ספר', () async {
      const title = 'לישרים תהילה';
      final bookId = await buildFlatBook(title, ['חלק ב', 'חלק ג', 'חלק שני']);
      expect(await refsFor(bookId, title, ['חלק', 'שני']), [
        '$title חלק שני',
      ]);
      expect(await refsFor(bookId, title, ['חלק', 'ב']), ['$title חלק ב']);
      expect(await refsFor(bookId, title, ['חלק', 'שלישי']), [
        '$title חלק ג',
      ]);
      expect(await refsFor(bookId, title, ['חלק', 'רביעי']), isEmpty);
    });

    test('כותרת שורש שזהה לשם הספר אינה מספקת מספר מיקום', () async {
      const title = 'פרק ראשון - מסעי יהודה';
      final bookId = await buildFlatBook(title, [title]);
      expect(await refsFor(bookId, title, ['א']), isEmpty);
    });

    test('מספר סודר בתוכן חלופי, לפני ואחרי בניית האינדקס', () async {
      const title = 'לישרים תהילה';
      final bookId = await buildFlatBook(title, ['חלק ב', 'חלק ג', 'חלק שני']);
      final db = await database.database;
      db.execute(
        'INSERT INTO alt_toc_structure (bookId, key, title) '
        "VALUES (?, 'Topic', 'Topic')",
        [bookId],
      );
      db.execute(
        'INSERT INTO alt_toc_entry (structureId, textId, level, lineId) '
        'SELECT ?, textId, level, lineId FROM tocEntry WHERE bookId = ?',
        [db.lastInsertRowId, bookId],
      );

      Future<List<Object?>> refs(List<String> tokens) async =>
          (await repository.getAltTocEntriesForReference(
            bookId,
            title,
            queryTokens: tokens,
          )).map((row) => row['reference']).toList();
      Future<void> checkMatches() async {
        expect(await refs(['חלק', 'שני']), ['חלק שני']);
        expect(await refs(['חלק', 'שלישי']), ['חלק ג']);
        expect(await refs(['חלק', 'רביעי']), isEmpty);
      }

      await checkMatches();
      final build = repository.beginAltTocFlatIndex();
      while (!await build.step()) {}
      repository.attachAltTocIndex(build.index);
      await checkMatches();
    });

    test('"פרשת שמיני" אינה נמצאת ב"ח"', () async {
      const title = 'ויקרא';
      final bookId = await buildFlatBook(title, ['פרשת צו', 'פרשת שמיני']);
      expect(
        await refsFor(bookId, title, ['ח'], completeOnly: false),
        isNot(contains('$title פרשת שמיני')),
      );
    });

    test('"פב" מגיע ל"פרק שני"', () async {
      const title = 'ספר בדיקה';
      final bookId = await buildFlatBook(title, ['פרק ראשון', 'פרק שני']);
      expect(await refsFor(bookId, title, ['פב']), ['$title פרק שני']);
    });

    test('"סימן ז״ך" וטו״ב נמצאים במספר הרגיל', () async {
      const title = 'ברכי יוסף';
      final bookId = await buildFlatBook(title, [
        'סימן טז',
        'סימן טו״ב',
        'סימן כו',
        'סימן ז״ך',
      ]);
      expect(await refsFor(bookId, title, ['כז']), ['$title סימן ז״ך']);
      expect(await refsFor(bookId, title, ['כו']), ['$title סימן כו']);
      expect(await refsFor(bookId, title, ['יז']), ['$title סימן טו״ב']);
    });

    test('מספר שנגזר ממספר סודר אינו מציף התאמה למספר ככתבו', () async {
      const title = 'מנורת המאור';
      final bookId = await buildFlatBook(title, [
        'הקדמה [א]',
        'חלק ראשון',
        'חלק שני',
      ]);
      expect(await refsFor(bookId, title, ['א']), ['$title הקדמה [א]']);
      expect(await refsFor(bookId, title, ['חלק', 'א']), [
        '$title חלק ראשון',
      ]);
    });
  });
}
