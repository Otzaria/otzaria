import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';

import 'support/seeded_reference_library.dart';

/// התאמת ספר לפי ראשי-תיבות ב"איתור מקורות" — במיוחד שאילתה שהיא *תחילית*
/// של ראש-תיבות ארוך יותר. רץ על מסלול ההתאמה האמיתי; ראו
/// [seeded_reference_library.dart].

// --- נתוני אמת מ-seforim.db (ראשי-התיבות בסדר הטעינה: ORDER BY term) ---

const _rambamTefila = (
  id: 302,
  title: 'משנה תורה, הלכות תפילה וברכת כהנים',
  acronyms: [
    'משנ"ת',
    'משנ"ת הלכות תפילה וברכת כהנים',
    'משנ"ת תפילה וברכת כהנים',
    'רמב"ם',
    'רמב"ם הל\' תפילה וברכת כהנים',
    'רמב"ם הלכות תפילה וברכת כהנים',
    'רמב"ם תפילה וברכת כהנים',
    'תפילה וברכת כהנים',
  ],
);

const _rambamSederTefila = (
  id: 307,
  title: 'משנה תורה, סדר התפילה',
  acronyms: [
    'משנ"ת הלכות תפילה',
    'משנ"ת תפילה',
    'משנה תורה הלכות תפילה',
    'רמב"ם',
    'רמב"ם הל\' תפילה',
    'רמב"ם הלכות תפילה',
    'רמב"ם תפילה',
  ],
);

const _tur = (
  id: 380,
  title: 'טור',
  acronyms: [
    'ארבעה טורים',
    'הטור',
    'טור אבן העזר',
    'טור אה"ע',
    'טור או"ח',
    'טור חו"מ',
    'טור חושן משפט',
    'טור יו"ד',
    'טור יורה דעה',
  ],
);

const _rashiBereshit = (
  id: 3695,
  title: 'רש"י על בראשית',
  acronyms: ['רש"י', 'רש"י על ספר בראשית', 'רשי על בראשית'],
);

const _rashiBereshitRabba = (
  id: 3113,
  title: 'רש"י על בראשית רבה',
  acronyms: ['רש"י בראשית רבה', 'רשי על בראשית רבה'],
);

// אין לו כינוי "רמב"ם" לבדו ולא "רמב"ם מאכלות" — רק השם המלא של ההלכות.
const _rambamMaachalot = (
  id: 323,
  title: 'משנה תורה, הלכות מאכלות אסורות',
  acronyms: [
    'יד החזקה',
    'יד החזקה הלכות מאכלות אסורות',
    'יד החזקה מאכלות אסורות',
    'משנ"ת הלכות מאכלות אסורות',
    'משנ"ת מאכלות אסורות',
    'משנה תורה מאכלות אסורות',
    'משנת הל\' מאכלות אסורות',
    'משנתורה הלכות מאכלות אסורות',
    'רמב"ם הל\' מאכלות אסורות',
    'רמב"ם הלכות מאכלות אסורות',
    'רמב"ם מאכלות אסורות',
  ],
);

/// לכל מסכת יש בספרייה "רמב"ם על משנה X" — כותרת שמתחילה ב"רמב"ם".
const _mishnaTractates =
    'ברכות, פאה, דמאי, כלאים, שביעית, תרומות, מעשרות, מעשר שני, חלה, ערלה, '
    'ביכורים, שבת, עירובין, פסחים, שקלים, יומא, סוכה, ביצה, ראש השנה, תענית, '
    'מגילה, מועד קטן, חגיגה, יבמות, כתובות, נדרים, נזיר, סוטה, גיטין, קידושין, '
    'בבא קמא, בבא מציעא, בבא בתרא, סנהדרין, מכות, שבועות, עדיות, עבודה זרה, '
    'אבות, הוריות, זבחים, מנחות, חולין, בכורות, ערכין, תמורה, כריתות, מעילה, '
    'תמיד, מדות, קינים, כלים, אהלות, נגעים, פרה, טהרות, מקואות, נדה, מכשירין, '
    'זבים, טבול יום, ידים, עוקצים';

void main() {
  tearDown(resetSeededLibrary);

  group('findRefs — כתיב מלא וחסר (issue #1310)', () {
    test('"רמב״ם תפלה" מחזיר גם את הלכות תפילה, לא רק את סדר התפילה', () async {
      // ל"סדר התפילה" יש כינוי בכתיב חסר ("רמב״ם תפלה"), ולהלכות תפילה רק
      // כינויים בכתיב מלא — ולכן הכתיב החסר החזיר את הספר הלא נכון לבדו.
      seedLibrary(const [_rambamTefila, _rambamSederTefila]);
      final titles = (await buildFindRefRepo().findRefs(
        'רמב״ם תפלה',
      )).map((r) => r.title).toList();

      expect(titles, contains('משנה תורה, הלכות תפילה וברכת כהנים'));
    });

    test('"חדושי" מוצא ספר שכתוב "חידושי", ולהיפך', () async {
      seedLibrary(const [
        (id: 9001, title: 'חידושי הלכות', acronyms: []),
        (id: 9002, title: 'חדושי אגדות', acronyms: []),
      ]);
      final repo = buildFindRefRepo();
      expect(
        (await repo.findRefs('חדושי')).map((r) => r.title),
        contains('חידושי הלכות'),
      );
      expect(
        (await buildFindRefRepo().findRefs('חידושי')).map((r) => r.title),
        contains('חדושי אגדות'),
      );
    });

    test(
      'אותה מילה אחרי טעינה מחדש של הספרייה מוצאת את הספרים החדשים',
      () async {
        // מסננת אוצר-המילים ממטמנת את הספרים לכל מילת שאילתה. מטמון ששרד
        // טעינה מחדש היה משבית את ההתאמה המקורבת בשקט.
        seedLibrary(const [(id: 9001, title: 'חידושי הלכות', acronyms: [])]);
        expect(
          (await buildFindRefRepo().findRefs('חדושי')).map((r) => r.title),
          contains('חידושי הלכות'),
        );

        resetSeededLibrary();
        seedLibrary(const [(id: 9002, title: 'חידושי אגדות', acronyms: [])]);
        expect(
          (await buildFindRefRepo().findRefs('חדושי')).map((r) => r.title),
          contains('חידושי אגדות'),
        );
      },
    );
  });

  group('findRefs — ראש-תיבות שהוא תחילית של ראש-תיבות ארוך יותר', () {
    test('"רמב״ם תפילה" מחזיר גם את הלכות תפילה וברכת כהנים וגם את סדר '
        'התפילה', () async {
      // הבאג המדווח: ל"משנה תורה, סדר התפילה" יש ראש-תיבות *מדויק* "רמב"ם תפילה"
      // (rank 3), ולכן החיפוש נעצר עליו; "משנה תורה, הלכות תפילה וברכת כהנים"
      // הותאם רק כתחילית של "רמב"ם תפילה וברכת כהנים" (rank 4) ונזרק כליל.
      seedLibrary(const [_rambamTefila, _rambamSederTefila]);
      final results = await buildFindRefRepo().findRefs('רמב״ם תפילה');
      final titles = results.map((r) => r.title).toList();

      expect(titles, contains('משנה תורה, הלכות תפילה וברכת כהנים'));
      expect(titles, contains('משנה תורה, סדר התפילה'));
    });

    test('גרשיים יוניקוד (״) וגרשיים ASCII (") מחזירים אותן תוצאות', () async {
      seedLibrary(const [_rambamTefila, _rambamSederTefila]);
      final unicode = await buildFindRefRepo().findRefs('רמב״ם תפילה');
      final ascii = await buildFindRefRepo().findRefs('רמב"ם תפילה');

      expect(
        ascii.map((r) => r.reference).toList(),
        unicode.map((r) => r.reference).toList(),
      );
    });

    test('כל ספרי "חידושי רע"א" מוחזרים, לא רק זה שיש לו ראש-התיבות '
        'המדויק', () async {
      // ל"על מסכת תענית" יש ראש-תיבות מדויק "חידושי רע"א"; לשאר הספרים יש רק
      // ראשי-תיבות ארוכים יותר שהשאילתה היא תחילית שלהם.
      seedLibrary(const [
        (
          id: 2661,
          title: 'חידושי רבי עקיבא איגר על מסכת תענית',
          acronyms: [
            'חידושי רבי עקיבא איגר תענית',
            'חידושי רע"א',
            'חידושי רע"א על תענית',
            'חידושי רעא על מסכת תענית',
          ],
        ),
        (
          id: 2667,
          title: 'חידושי רבי עקיבא איגר על מסכת ראש השנה',
          acronyms: [
            'חידושי רע"א ראש השנה',
            'חידושי רעא על מסכת ראש השנה',
            'חידושי רעא על ראש השנה',
          ],
        ),
        (
          id: 4429,
          title: 'חידושי רבי עקיבא איגר על משנה תורה, הלכות יסודי התורה',
          acronyms: [
            'חידושי רבי עקיבא איגר יסודי התורה',
            'חידושי רעא על משנה תורה, הלכות יסודי התורה',
          ],
        ),
      ]);

      final titles = (await buildFindRefRepo().findRefs(
        'חידושי רע"א',
      )).map((r) => r.title).toSet();

      expect(titles, contains('חידושי רבי עקיבא איגר על מסכת תענית'));
      expect(titles, contains('חידושי רבי עקיבא איגר על מסכת ראש השנה'));
      expect(
        titles,
        contains('חידושי רבי עקיבא איגר על משנה תורה, הלכות יסודי התורה'),
      );
    });

    test('"רש"י בראשית" לא מוסתר ע"י "רש"י על בראשית רבה"', () async {
      // ל"בראשית רבה" יש ראש-תיבות "רש"י בראשית רבה" שהשאילתה היא תחילית שלו
      // וזנבו ("רבה") הוא מילת-כותרת. הקבלה שלו אסור לה לעצור את החיפוש בשלב
      // הזה — "רש"י על בראשית" נמצא רק בשלב של טוקן אחד ("רש"י" + "בראשית"
      // מהכותרת), והיה נעלם.
      seedLibrary(const [_rashiBereshit, _rashiBereshitRabba]);
      final titles = (await buildFindRefRepo().findRefs(
        'רש"י בראשית',
      )).map((r) => r.title).toList();

      expect(titles, contains('רש"י על בראשית'));
      expect(titles, contains('רש"י על בראשית רבה'));
    });

    test(
      '"טור חושן" עדיין יורד לכותרות הפנימיות ולא הופך לתוצאת-ספר',
      () async {
        // "טור חושן" הוא תחילית של ראש-התיבות "טור חושן משפט", אבל "משפט" אינה
        // מילה בכותרת "טור" — כלומר ההמשך הוא כותרת פנימית. אם הספר היה מוחזר
        // כתוצאת-ספר, ה-reference הקצר ("טור") היה גם *חוסם* את התוצאה הפנימית
        // ב-suppressDeeperVariants.
        seedLibrary(const [_tur]);
        final seen = <List<String>?>[];
        final results = await buildFindRefRepo(
          tocQueryTokensSeen: seen,
          tocEntries: const {
            380: [
              {'reference': 'טור חושן משפט', 'segment': 5, 'level': 1},
            ],
          },
        ).findRefs('טור חושן');

        expect(
          seen.any((t) => t != null && t.length == 1 && t.first == 'חושן'),
          isTrue,
          reason: 'ה-TOC חייב להיחפש לפי טוקן הסעיף "חושן"',
        );
        expect(results.map((r) => r.reference), contains('טור חושן משפט'));
        expect(
          results.map((r) => r.reference),
          isNot(contains('טור')),
          reason: 'תוצאת-ספר קצרה הייתה חוסמת את התוצאה הפנימית',
        );
      },
    );

    test('"טור אורח חיים יב" — שם החלק המלא מגיע לחיפוש ה-TOC', () async {
      // ל"אורח חיים" אין ראש-תיבות מאוית ב-DB (רק "טור או״ח"), ולכן השאילתה
      // יורדת ל-"טור" בלבד ושתי מילות החלק נשארות לחיפוש הפנימי.
      seedLibrary(const [_tur]);
      final seen = <List<String>?>[];
      await buildFindRefRepo(
        tocQueryTokensSeen: seen,
      ).findRefs('טור אורח חיים יב');

      expect(
        seen.any((t) => listEquals(t, const ['אורח', 'חיים', 'יב'])),
        isTrue,
      );
    });

    test('"טור יורה דעה יב" — שם החלק מגיע לחיפוש ה-TOC ולא נבלע', () async {
      // "טור יורה דעה" הוא ראש-תיבות *מלא* של הספר "טור" (rank 3), אבל
      // "יורה דעה" הוא חלק פנימי שלו. בליעת שלושת הטוקנים השאירה רק "יב",
      // שנחפש משורש ה-TOC (שם יושבים שמות החלקים) ולכן לא נמצא כלל.
      seedLibrary(const [_tur]);
      final seen = <List<String>?>[];
      await buildFindRefRepo(
        tocQueryTokensSeen: seen,
      ).findRefs('טור יורה דעה יב');

      expect(
        seen.any((t) => listEquals(t, const ['יורה', 'דעה', 'יב'])),
        isTrue,
        reason: 'ה-TOC חייב להיחפש עם שם החלק, לא רק עם "יב"',
      );
    });

    test('"טור יו״ד יב" — ראש-התיבות של החלק מגיע לחיפוש ה-TOC', () async {
      seedLibrary(const [_tur]);
      final seen = <List<String>?>[];
      await buildFindRefRepo(tocQueryTokensSeen: seen).findRefs('טור יו"ד יב');

      expect(
        seen.any((t) => listEquals(t, const ['יוד', 'יב'])),
        isTrue,
        reason: '"יו״ד" מזהה את החלק "יורה דעה" ולכן חייב להישלח ל-TOC',
      );
    });

    test('ראש-תיבות שכולו שם הספר אינו מוסיף טוקני-חלק', () async {
      // "שוע אוח" מזהה את *כותרת* הספר במלואה — אין כאן חלק פנימי, ולכן
      // חיפוש ה-TOC נשאר על טוקן הסימן בלבד.
      seedLibrary(const [
        (
          id: 2,
          title: 'שולחן ערוך אורח חיים',
          acronyms: ['שו"ע או"ח', 'שו"ע'],
        ),
      ]);
      final seen = <List<String>?>[];
      await buildFindRefRepo(tocQueryTokensSeen: seen).findRefs('שו"ע או"ח יב');

      expect(seen, isNotEmpty);
      for (final tokens in seen) {
        expect(tokens, equals(const ['יב']));
      }
    });

    test(
      'שאילתת מילה אחת ("רמב"ם") מחזירה את כל הספרים בלי חיפוש TOC',
      () async {
        seedLibrary(const [_rambamTefila, _rambamSederTefila]);
        final seen = <List<String>?>[];
        final titles = (await buildFindRefRepo(
          tocQueryTokensSeen: seen,
        ).findRefs('רמב"ם')).map((r) => r.title).toSet();

        expect(titles, contains('משנה תורה, הלכות תפילה וברכת כהנים'));
        expect(titles, contains('משנה תורה, סדר התפילה'));
        expect(seen, isEmpty);
      },
    );
  });

  group('"רמב"ם" עם שם הלכות חלקי ומיקום (issue #3933)', () {
    // "רמב"ם מאכלות" הוא תחילית של הכינוי "רמב"ם מאכלות אסורות", בלי ספר אחר
    // שמזוהה באותו אורך. "רמב"ם" לבדו תופס גם את ספרי "רמב"ם על משנה".
    for (final query in [
      'רמב"ם מאכלות א',
      'רמב״ם מאכלות א',
      'רמבם מאכלות א',
      'רמב"ם הל\' מאכלות א',
    ]) {
      test('"$query" מחזיר את הלכות מאכלות אסורות פרק א', () async {
        seedLibrary([
          for (final (i, tractate) in _mishnaTractates.split(', ').indexed)
            (
              id: 5000 + i,
              title: 'רמב"ם על משנה $tractate',
              acronyms: const <String>[],
            ),
          _rambamMaachalot,
        ]);
        final seen = <List<String>?>[];
        final results = await buildFindRefRepo(
          tocQueryTokensSeen: seen,
          tocEntries: const {
            323: [
              {
                'reference': 'משנה תורה, הלכות מאכלות אסורות פרק א',
                'segment': 3,
                'level': 2,
              },
            ],
          },
        ).findRefs(query);

        expect(
          results.map((r) => r.reference).firstOrNull,
          'משנה תורה, הלכות מאכלות אסורות פרק א',
        );
        expect(
          seen,
          contains(equals(const ['א'])),
          reason: 'ה-TOC של הספר נחפש לפי המיקום בלבד',
        );
      });
    }
  });

  group('מילה אחרונה קטועה בכינוי (issue #4933)', () {
    for (final (part, truncated) in [
      ('אבן העזר', 'אבן העז'),
      ('חושן משפט', 'חושן משפ'),
      ('יורה דעה', 'יורה דע'),
    ]) {
      test('"טור $truncated א" שומר את החלק לחיפוש הפנימי', () async {
        seedLibrary(const [_tur]);
        final hit = ReferenceBooksCache.instance
            .search('טור $truncated')
            .single;
        expect(hit.acronymTailIsTitleWords, isFalse);
        expect(hit.acronymLastWordTruncated, isFalse);

        final seen = <List<String>?>[];
        final repo = buildFindRefRepo(
          tocQueryTokensSeen: seen,
          tocEntries: {
            380: [
              {
                'reference': 'טור $part סימן א',
                'segment': 100 + part.length,
                'level': 2,
              },
            ],
          },
        );
        for (final section in [truncated, part]) {
          final results = await repo.findRefs('טור $section א');
          expect(
            results.map((r) => r.reference),
            ['טור $part סימן א'],
            reason: section,
          );
        }
        expect(seen, contains(equals([...truncated.split(' '), 'א'])));
      });

      test('"טור $truncated א א" אינו מאבד את החלק במפתח השורה', () async {
        seedLibrary(const [_tur]);
        final keys = <String>[];
        final repo = FindRefRepository(
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          getTocEntriesForReference: (id, title, {queryTokens}) async =>
              const [],
          getAltTocEntriesForReference: (id, title, {queryTokens}) async =>
              const [],
          getAllAltTocFlatEntries: () async => const [],
          getCategoryPath: (_) async => 'ספרייה',
          resolveLineRefs: (bookIds, key) async {
            keys.add(key);
            return {};
          },
        );
        addTearDown(repo.disposeForTesting);
        await repo.findRefs('טור $truncated א א');

        expect(keys, ['$truncated א א']);
      });
    }

    // הכותרת כתובה ב-״ והכינוי ב-", ולכן הספר נמצא רק דרך הכינוי.
    const rashbaEruvin = (
      id: 2466,
      title: 'רשב״א על עירובין',
      acronyms: ['רשב"א או"ע', 'רשב"א עירובין', 'רשב"א על או"ע'],
    );
    const rashbaBerachot = (
      id: 2460,
      title: 'רשב״א על ברכות',
      acronyms: ['רשב"א ברכות'],
    );

    for (final query in ['רשב"א עירובי', 'רשב"א עירו']) {
      test('"$query" מחזיר את רשב״א על עירובין', () async {
        seedLibrary(const [rashbaBerachot, rashbaEruvin]);
        final results = await buildFindRefRepo().findRefs(query);

        expect(results.map((r) => r.title).firstOrNull, 'רשב״א על עירובין');
      });
    }

    test('"רשב"א עירובי כ" — המיקום שאחרי המילה הקטועה מגיע ל-TOC', () async {
      seedLibrary(const [rashbaBerachot, rashbaEruvin]);
      final seen = <List<String>?>[];
      final results = await buildFindRefRepo(
        tocQueryTokensSeen: seen,
        tocEntries: const {
          2466: [
            {'reference': 'רשב״א על עירובין כ', 'segment': 9, 'level': 1},
          ],
        },
      ).findRefs('רשב"א עירובי כ');

      expect(
        results.map((r) => r.reference).firstOrNull,
        'רשב״א על עירובין כ',
      );
      expect(seen, contains(equals(const ['כ'])));
    });

    test('כינוי מדויק גובר על מילה קטועה — "רמב"ם נזיר"', () async {
      seedLibrary(const [
        (
          id: 327,
          title: 'משנה תורה, הלכות נזירות',
          acronyms: ['רמב"ם הלכות נזירות', 'רמב"ם נזירות'],
        ),
        (
          id: 530,
          title: 'רמב"ם על משנה נזיר',
          acronyms: ['רמבם נזיר', 'רמבם על נזיר'],
        ),
      ]);
      final titles = (await buildFindRefRepo().findRefs(
        'רמב"ם נזיר',
      )).map((r) => r.title).toList();

      expect(titles, [
        'רמב"ם על משנה נזיר',
        'משנה תורה, הלכות נזירות',
      ], reason: 'הכינוי המדויק קודם, והמילה הקטועה ("נזיר" ל"נזירות") אחריו');
    });

    for (final query in ['רמב"ם תפיל', 'רמב"ם תפי']) {
      test('"$query" מציע את שני ספרי התפילה, הלכות תפילה ראשון', () async {
        seedLibrary(const [_rambamTefila, _rambamSederTefila]);
        final titles = (await buildFindRefRepo().findRefs(
          query,
        )).map((r) => r.title).toList();

        expect(titles.take(2), [
          'משנה תורה, הלכות תפילה וברכת כהנים',
          'משנה תורה, סדר התפילה',
        ]);
      });
    }

    test('כינוי שאינו מזהה ספר אינו חוסם השלמה — "רמב"ם עירו"', () async {
      seedLibrary(const [
        (
          id: 309,
          title: 'משנה תורה, הלכות עירובין',
          acronyms: ['רמב"ם הלכות עירובין', 'רמב"ם עירובין'],
        ),
        (
          id: 518,
          title: 'רמב"ם על משנה עירובין',
          acronyms: ['רמב"ם משנה עירובין', 'רמב"ם עירוב-עירובין'],
        ),
      ]);
      final titles = (await buildFindRefRepo().findRefs(
        'רמב"ם עירו',
      )).map((r) => r.title).toList();

      expect(titles, contains('משנה תורה, הלכות עירובין'));
    });

    // issue #5077
    test(
      'קטיעה ששרדה מדורגת ככינוי מדויק — "תוס גיטי" כמו "תוס גיטין"',
      () async {
        seedLibrary(const [
          (
            id: 206,
            title: 'תוספתא גיטין',
            acronyms: ['תוספתא על גיטין', 'תוספתא מסכת גיטין'],
          ),
          (
            id: 1917,
            title: 'תוספות על גיטין',
            acronyms: ["תוס' גיטין", 'תוספות גיטין'],
          ),
        ]);
        final repo = buildFindRefRepo();
        for (final query in ["תוס' גיטין", "תוס' גיטי"]) {
          final titles = (await repo.findRefs(
            query,
          )).map((r) => r.title).toList();
          expect(titles.firstOrNull, 'תוספות על גיטין', reason: query);
        }
      },
    );

    test('מספר עברי אינו מילה קטועה — "ר"ן נד" נשאר דף נ"ד', () {
      seedLibrary(const [
        (id: 2700, title: 'ר"ן על נדרים', acronyms: ['ר"ן נדרים']),
      ]);
      final hit = ReferenceBooksCache.instance.search('ר"ן נד').single;

      expect(hit.matchRank, 4);
      expect(hit.acronymTailIsTitleWords, isFalse);
    });

    test('אות בודדת אינה מילה קטועה', () {
      seedLibrary(const [
        (id: 2466, title: 'חידושי הרשב"א', acronyms: ['רשב"א עירובין']),
      ]);
      final hit = ReferenceBooksCache.instance.search('רשב"א ע').single;

      expect(hit.matchRank, 4);
      expect(hit.acronymTailIsTitleWords, isFalse);
    });
  });

  group('ReferenceBooksCache.search — דירוג התאמת ראשי תיבות', () {
    test('ראש-תיבות מדויק מקבל rank 3', () {
      seedLibrary(const [_rambamSederTefila]);
      final hit = ReferenceBooksCache.instance.search('רמב"ם תפילה').single;

      expect(hit.bookId, 307);
      expect(hit.matchRank, 3);
    });

    test('שאילתה בת תו אחד עדיין מתאימה לפי ראש-תיבות', () {
      // מסננת הביגרמים אינה חלה על שאילתה קצרה מ-2 תווים, ולולאת הביטויים
      // ב-findRefs יורדת עד טוקן בודד — אסור שהמסננת תחסום אותו.
      seedLibrary(const [
        (id: 401, title: 'שולחן ערוך אורח חיים', acronyms: ['ק']),
      ]);
      final hit = ReferenceBooksCache.instance.search('ק').single;

      expect(hit.bookId, 401);
      expect(hit.matchRank, 3);
    });

    test('תחילית שכל זנבה מילות-כותרת → rank 4 עם '
        'acronymTailIsTitleWords', () async {
      seedLibrary(const [_rambamTefila]);
      final hit = ReferenceBooksCache.instance.search('רמב"ם תפילה').single;

      expect(hit.matchRank, 4);
      expect(
        hit.matchedTerm,
        normalizeForFindRefMatch('רמב"ם תפילה וברכת כהנים'),
      );
      expect(hit.acronymTailIsTitleWords, isTrue);
    });

    test('תחילית שזנבה כותרת פנימית → rank 4 בלי '
        'acronymTailIsTitleWords', () {
      seedLibrary(const [_tur]);
      final hit = ReferenceBooksCache.instance.search('טור חושן').single;

      expect(hit.matchRank, 4);
      expect(hit.acronymTailIsTitleWords, isFalse);
    });

    test('מילה קטועה שאחריה מילות כותרת — "רמב"ם תפיל" מזהה את '
        '"רמב"ם תפילה וברכת כהנים"', () {
      seedLibrary(const [_rambamTefila]);
      final hit = ReferenceBooksCache.instance.search('רמב"ם תפיל').single;

      expect(hit.acronymTailIsTitleWords, isTrue);
      expect(hit.acronymLastWordTruncated, isTrue);
    });

    test('מונח "contains" שנסרק ראשון אינו מקבע rank 5 ומונע את התאמת '
        'התחילית', () {
      // ל"הלכות יסודי התורה" יש גם ראש-תיבות עם ו' החיבור ("ורמב"ם יסודי
      // התורה") שנסרק ראשון ורק *מכיל* את השאילתה, וגם "רמב"ם יסודי התורה"
      // שהוא תחילית אמיתית שלה.
      seedLibrary(const [
        (
          id: 296,
          title: 'משנה תורה, הלכות יסודי התורה',
          acronyms: [
            'ורמב"ם הלכות יסודי התורה',
            'ורמב"ם יסודי התורה',
            'רמב"ם הל\' יסודי התורה',
            'רמב"ם הלכות יסודי התורה',
            'רמב"ם יסודי התורה',
          ],
        ),
      ]);
      final hit = ReferenceBooksCache.instance.search('רמב"ם יסודי').single;

      expect(hit.matchRank, 4);
      expect(hit.acronymTailIsTitleWords, isTrue);
    });
  });

  group('פרשה ששמה גם שם ספר (issue #2431)', () {
    const zohar = (
      id: 3025,
      title: 'ספר הזהר',
      acronyms: ['הזהר', 'הזוהר', 'זהר', 'זוהר', 'ספר הזוהר'],
    );
    const azharot = (
      id: 1343,
      title: 'אזהרות לרבי שלמה אבן גבירול',
      acronyms: ['אזהרות רש"בג', 'רשבג', 'שלמה אבן גבירול'],
    );
    const shemot = (id: 2, title: 'שמות', acronyms: <String>[]);

    Future<List<String>> referencesFor(String query) async {
      // נתיבי הקטגוריה האמיתיים: "אזהרות" ו"שמות" במדורים שונים בספרייה.
      seedLibrary(
        const [zohar, azharot, shemot],
        categoryPaths: const {
          3025: 'קבלה, זהר',
          1343: 'סדר התפילה, פיוטים',
          2: 'תנ״ך, תורה',
        },
      );
      final repo = buildFindRefRepo(
        tocEntries: {
          for (final book in [zohar, azharot])
            book.id: [
              {'reference': '${book.title} שמות', 'segment': 5, 'level': 1},
            ],
        },
      );
      return [for (final r in await repo.findRefs(query)) r.reference];
    }

    for (final query in ['זהר שמות', 'זוהר שמות']) {
      test('"$query" יורד לפרשה בספר הזהר', () async {
        final references = await referencesFor(query);

        expect(references, contains('ספר הזהר שמות'));
        expect(
          references,
          isNot(contains('אזהרות לרבי שלמה אבן גבירול שמות')),
          reason: '"זהר" מוכל בכותרת אבל אינו כינוי שלה — המגן נשאר',
        );
      });
    }

    test('התאמה לפי כותרת מסמנת כינוי מדויק בלי לשנות את הדירוג', () {
      seedLibrary(const [zohar, azharot]);
      final hits = {
        for (final hit in ReferenceBooksCache.instance.search('זהר'))
          hit.bookId: hit,
      };

      expect(hits[zohar.id]!.matchRank, 2);
      expect(hits[zohar.id]!.isExactAlias, isTrue);
      expect(hits[azharot.id]!.isExactAlias, isFalse);
    });
  });

  group('"על" בין שם המפרש למסכת (issue #5599)', () {
    // נתוני אמת מ-SeforimAcronymizer: לבבא קמא יש רק "רשבא על בק".
    const rashbaBavaKama = (
      id: 2470,
      title: 'רשב"א על בבא קמא',
      acronyms: ['רשב"א', 'רשבא בבא קמא', 'רשבא על בק'],
    );
    const rashbaBavaMetzia = (
      id: 2471,
      title: 'רשב"א על בבא מציעא',
      acronyms: ['רשב"א', 'רשבא ב"מ', 'רשבא על ב"מ', 'רשבא בבא מציעא'],
    );
    const rashbaBavaBatra = (
      id: 2472,
      title: 'רשב"א על בבא בתרא',
      acronyms: ['רשב"א', 'רשבא ב"ב', 'רשבא על בב'],
    );
    const books = [rashbaBavaKama, rashbaBavaMetzia, rashbaBavaBatra];

    for (final (query, title) in [
      ('רשב"א בק', 'רשב"א על בבא קמא'),
      ('רשב"א ב"ק', 'רשב"א על בבא קמא'),
      ('רשב"א בב', 'רשב"א על בבא בתרא'),
      ('רשב"א במ', 'רשב"א על בבא מציעא'),
    ]) {
      test('"$query" מזהה את $title ככינוי מדויק', () async {
        seedLibrary(books);
        // בלי כינוי מדויק הספר נמצא כאן רק בהתאמה מקורבת, שבספרייה המלאה מפסידה.
        final hit = ReferenceBooksCache.instance
            .search(query)
            .firstWhere((h) => h.title == title);
        expect(hit.matchRank, 3);

        final results = await buildFindRefRepo().findRefs(query);
        expect(results.map((r) => r.title).firstOrNull, title);
      });
    }

    test('"על" בשאילתה מאתר כינוי שנשמר בלעדיו', () {
      seedLibrary(const [
        (
          id: 2480,
          title: 'חידושי הריטב"א מסכת קידושין',
          acronyms: ['ריטב"א קידושין'],
        ),
      ]);
      final hit = ReferenceBooksCache.instance
          .search('ריטב"א על קידושין')
          .single;

      expect(hit.matchRank, 3);
    });

    test('"על" בתחילת הכינוי היא חלק מהשם', () {
      seedLibrary(const [
        (id: 2481, title: 'פירוש על התורה', acronyms: ['על התורה']),
      ]);
      final hit = ReferenceBooksCache.instance.search('התורה').single;

      expect(hit.matchRank, isNot(3));
    });

    for (final (query, direct, relaxed) in [
      (
        'מהרש"א על שבועות',
        (
          id: 2847,
          title: 'מהרש"א - חידושי אגדות על שבועות',
          acronyms: ['מהרשא על שבועות'],
        ),
        (
          id: 2935,
          title: 'מהרש"א - חדושי הלכות על בבא קמא',
          acronyms: ['מהרשא שבועות'],
        ),
      ),
      (
        'רידב"ז על סנהדרין',
        (
          id: 1611,
          title: 'חידושי רידב"ז על תלמוד ירושלמי סנהדרין',
          acronyms: ['רידבז על סנהדרין'],
        ),
        (
          id: 1595,
          title: 'חידושי רידב"ז על תלמוד ירושלמי שבת',
          acronyms: ['רידבז סנהדרין'],
        ),
      ),
      (
        'תוספות על ב"ק',
        (
          id: 1925,
          title: 'תוספות על בבא קמא',
          acronyms: ['תוספות בק', 'תוספות על בק'],
        ),
        (id: 2076, title: 'פסקי תוספות על בבא קמא', acronyms: ['תוספות בק']),
      ),
    ]) {
      test('"$query" מעדיף את הכינוי המפורש על ההתאמה בלי "על"', () async {
        seedLibrary([relaxed, direct]);
        final hits = ReferenceBooksCache.instance.search(query, limit: 1);
        expect(hits.single.bookId, direct.id);
        final allHits = ReferenceBooksCache.instance.search(query);
        expect(
          allHits
              .where((hit) => hit.matchesExactAlias)
              .map((hit) => hit.bookId),
          [direct.id],
        );
        final results = await buildFindRefRepo().findRefs(query);
        expect(results.first.bookId, direct.id);
      });
    }

    test('שאילתה שמסתיימת ב"על" יכולה להתאים כתחילית מילולית', () {
      seedLibrary(const [
        (
          id: 831,
          title: 'תוספות רבי עקיבא איגר על משנה יומא',
          acronyms: ['רעקא על יומא'],
        ),
      ]);
      final hits = ReferenceBooksCache.instance.search('רעק"א על');
      expect(hits.single.matchRank, 4);
    });
  });
}
