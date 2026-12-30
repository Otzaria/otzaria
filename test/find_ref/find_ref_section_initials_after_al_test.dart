import 'package:flutter_test/flutter_test.dart';

import '../book_aliases/support/alias_rules_fixture.dart';
import 'support/seeded_reference_library.dart';

/// issue #8138 (השאלה השנייה): "שיעורי רבי דוד פוברסקי ב"ק" הציג "סימן קב"
/// בשיעורים על בבא מציעא, ו"חידושי הלכות מהר"ם חריף ב"ק" — "סימן קב" בכתובות.
/// בכותרות האלה אין "מסכת" לפני שם המסכת ("... על בבא קמא"), ולכן ראשי התיבות
/// "בק" — שכלל `section` של הספרייה גוזר מהם את הכינוי "שיעורי רבי דוד פוברסקי
/// בק" — לא נבלעו בשם (#8181 מכיר רק "על מסכת" / "על משנה") ונקראו כסימן קב.

// --- נתוני אמת מ-seforim.db (v44): לספרים אלו אין שורות ב-book_acronym ---

const _poverskyBavaKamma = (
  id: 8156,
  title: 'שיעורי רבי דוד פוברסקי על בבא קמא',
  acronyms: <String>[],
);

const _poverskyBavaMetzia = (
  id: 8155,
  title: 'שיעורי רבי דוד פוברסקי על בבא מציעא',
  acronyms: <String>[],
);

const _poverskyPesachim = (
  id: 8163,
  title: 'שיעורי רבי דוד פוברסקי על פסחים',
  acronyms: <String>[],
);

const _poverskyAvodaZara = (
  id: 9999,
  title: 'שיעורי רבי דוד פוברסקי על עבודה זרה',
  acronyms: <String>[],
);

const _simanKav = {'reference': 'סימן ק"ב', 'segment': 5, 'level': 2};
const _simanAyinZayin = {'reference': 'סימן ע"ז', 'segment': 6, 'level': 2};

void main() {
  setUp(() => seededAliasRules = fixtureAliasRules());
  tearDown(resetSeededLibrary);

  for (final query in [
    'שיעורי רבי דוד פוברסקי ב"ק',
    'שיעורי רבי דוד פוברסקי בק',
  ]) {
    test('"$query" — השיעורים על בבא קמא, בלי "סימן קב"', () async {
      seedLibrary(const [
        _poverskyBavaMetzia,
        _poverskyPesachim,
        _poverskyBavaKamma,
      ]);
      final results = await buildFindRefRepo(
        tocEntries: const {
          8155: [_simanKav],
          8163: [_simanKav],
          8156: [_simanKav],
        },
      ).findRefs(query);

      expect(results, isNotEmpty);
      expect(results.first.title, _poverskyBavaKamma.title);
      expect(
        results.where((r) => r.reference.endsWith('סימן ק"ב')),
        isEmpty,
        reason: results.map((r) => r.reference).join(' | '),
      );
    });
  }

  test('"שיעורי רבי דוד פוברסקי ע"ז" — השיעורים על עבודה זרה', () async {
    seedLibrary(const [_poverskyPesachim, _poverskyAvodaZara]);
    final results = await buildFindRefRepo(
      tocEntries: const {
        8163: [_simanAyinZayin],
        9999: [_simanAyinZayin],
      },
    ).findRefs('שיעורי רבי דוד פוברסקי ע"ז');

    expect(results, isNotEmpty);
    expect(results.first.title, _poverskyAvodaZara.title);
    expect(
      results.where((r) => r.reference.endsWith('סימן ע"ז')),
      isEmpty,
      reason: results.map((r) => r.reference).join(' | '),
    );
  });

  test('"שיעורי רבי דוד פוברסקי ב"ק קב" — סימן קב בבבא קמא', () async {
    seedLibrary(const [_poverskyBavaMetzia, _poverskyBavaKamma]);
    final results = await buildFindRefRepo(
      tocEntries: const {
        8155: [_simanKav],
        8156: [_simanKav],
      },
    ).findRefs('שיעורי רבי דוד פוברסקי ב"ק קב');

    expect(results, isNotEmpty);
    expect(results.first.title, _poverskyBavaKamma.title);
    expect(results.first.reference, endsWith('סימן ק"ב'));
  });

  test(
    '"שיעורי רבי דוד פוברסקי פסחים קב" — סימן קב בפסחים עדיין נמצא',
    () async {
      seedLibrary(const [_poverskyPesachim, _poverskyBavaKamma]);
      final results = await buildFindRefRepo(
        tocEntries: const {
          8163: [_simanKav],
        },
      ).findRefs('שיעורי רבי דוד פוברסקי פסחים קב');

      expect(results, isNotEmpty);
      expect(results.first.title, _poverskyPesachim.title);
      expect(results.first.reference, endsWith('סימן ק"ב'));
    },
  );

  // "עז" הוא ראשי התיבות של "מאירי על עבודה זרה", אבל השאילתה נוקבת בשבת.
  test('"מאירי שבת עז" — דף עז בשבת, גם כשיש מאירי על עבודה זרה', () async {
    seedLibrary(const [
      (id: 6000, title: 'מאירי על שבת', acronyms: <String>[]),
      (id: 6001, title: 'מאירי על עבודה זרה', acronyms: <String>[]),
    ]);
    final results = await buildFindRefRepo(
      tocEntries: const {
        6000: [
          {'reference': 'דף עז.', 'segment': 7, 'level': 2},
        ],
      },
    ).findRefs('מאירי שבת עז');

    expect(results, isNotEmpty);
    expect(results.first.title, 'מאירי על שבת');
    expect(results.first.reference, 'דף עז.');
  });

  test('"פסקי תוספות ע"ז עז" — הראשון שם המסכת, השני הסימן', () async {
    seedLibrary(const [
      (id: 6010, title: 'פסקי תוספות על עבודה זרה', acronyms: <String>[]),
    ]);
    final results = await buildFindRefRepo(
      tocEntries: const {
        6010: [
          {'reference': 'פירוש עז', 'segment': 7, 'level': 2},
        ],
      },
    ).findRefs('פסקי תוספות ע"ז עז');

    expect(results, isNotEmpty);
    expect(
      results.first.reference,
      endsWith('פירוש עז'),
      reason: results.map((r) => r.reference).join(' | '),
    );
  });

  // מסכת שנקראה בשמה לפני "עז" — עז הוא דף, גם בספר שאינו "על" מסכת.
  test('"מרדכי עירובין עז" — דף עז בעירובין, גם כשיש מרדכי על ע"ז', () async {
    seedLibrary(const [
      (id: 6020, title: 'יגיעות מרדכי חלק ב', acronyms: <String>[]),
      (id: 6021, title: 'מרדכי על עבודה זרה', acronyms: <String>[]),
      (id: 105, title: 'עירובין', acronyms: <String>[]),
    ]);
    final results = await buildFindRefRepo(
      tocEntries: const {
        6020: [
          {'reference': 'מסכת עירובין דף עז.', 'segment': 7, 'level': 2},
        ],
      },
    ).findRefs('מרדכי עירובין עז');

    expect(
      results.map((r) => r.reference),
      contains(endsWith('מסכת עירובין דף עז.')),
    );
  });

  for (final locator in ['סימן', 'סי׳']) {
    test('$locator מפורש אינו נקרא כקיצור מסכת', () async {
      seedLibrary(const [
        (
          id: 8143,
          title: 'חידושי הלכות מהר״ם חריף על בבא קמא',
          acronyms: <String>[],
        ),
        (
          id: 8146,
          title: 'חידושי הלכות מהר״ם חריף על כתובות',
          acronyms: <String>[],
        ),
      ]);
      final results = await buildFindRefRepo(
        tocEntries: const {
          8146: [
            {
              'reference': 'סימן קב - מכרה שוה מנה במאתים או איפכא',
              'segment': 1,
              'level': 2,
            },
          ],
        },
      ).findRefs('מהר״ם חריף $locator ב״ק');

      expect(
        results.where((r) => r.bookId == 8146).map((r) => r.reference),
        contains(contains('סימן קב - מכרה')),
      );
    });
  }

  // --- 8437: מילות שם המסכת נספרו פעמיים ---

  // "רא"ש" נבלע במילה "ראש" של "על ראש השנה", ו"ר"ה" שוב כראשי התיבות של אותה
  // מסכת — כך כל פירוש על ראש השנה "התאים" לשאילתה, והרא"ש נדחק מהרשימה.
  for (final query in ['רא"ש ר"ה', 'רא"ש רה', 'הרא"ש ר"ה']) {
    test('"$query" — פסקי הרא"ש על ראש השנה בלבד', () async {
      seedLibrary(const [
        (
          id: 2158,
          title: 'רש"י על ראש השנה',
          acronyms: ['רש"י ראש השנה', 'רשי'],
        ),
        (
          id: 1904,
          title: 'תוספות על ראש השנה',
          acronyms: ['תוס על ראש השנה', 'תוספות ר"ה', 'תוספות ראש השנה'],
        ),
        (
          id: 519,
          title: 'רמב"ם על משנה ראש השנה',
          acronyms: ['רמבם על משנה', 'רמבם ראש השנה'],
        ),
        (
          id: 2032,
          title: 'פסקי הרא"ש על ראש השנה',
          acronyms: ['הראש', 'פסקי הראש ראש השנה', 'רא"ש על ראש השנה'],
        ),
      ]);
      final results = await buildFindRefRepo().findRefs(query);

      expect(
        results.map((r) => r.title).toSet(),
        {'פסקי הרא"ש על ראש השנה'},
      );
    });
  }

  // ראשי התיבות של חלק בשולחן ערוך ("... על אורח חיים") אינם מונעים מספר
  // שאינו "על" ספר לחפש את החלק בתוכן העניינים שלו, כמו לפני #8138.
  test('"יוסף או"ח" — בית יוסף אורח חיים נשאר', () async {
    seedLibrary(const [
      (id: 3900, title: 'בית יוסף', acronyms: ['ב"י']),
      (id: 8459, title: 'ברכי יוסף על אורח חיים', acronyms: <String>[]),
    ]);
    final results = await buildFindRefRepo(
      tocEntries: const {
        3900: [
          {'reference': 'אורח חיים', 'segment': 1, 'level': 1},
        ],
      },
    ).findRefs('יוסף או"ח');

    expect(
      results.map((r) => '${r.title} ${r.reference}'),
      contains('בית יוסף אורח חיים'),
      reason: results.map((r) => r.reference).join(' | '),
    );
  });

  test('"יעקב חו"מ" — ברית יעקב חושן משפט נשאר', () async {
    seedLibrary(const [
      (id: 6240, title: 'ברית יעקב חלק א', acronyms: ['ברית יעקב א']),
      (id: 8458, title: 'בית יעקב על חושן משפט', acronyms: <String>[]),
    ]);
    final results = await buildFindRefRepo(
      tocEntries: const {
        6240: [
          {'reference': 'חושן משפט', 'segment': 1, 'level': 1},
        ],
      },
    ).findRefs('יעקב חו"מ');

    expect(
      results.map((r) => '${r.title} ${r.reference}'),
      contains('ברית יעקב חלק א חושן משפט'),
      reason: results.map((r) => r.reference).join(' | '),
    );
  });

  // חיבור על מסכת אחרת עדיין אינו קורא את "ע"ז" כדף עז (#8138).
  test('"רא"ש ע"ז" — פסקי הרא"ש על עבודה זרה, לא דף עז בנדרים', () async {
    seedLibrary(const [
      (
        id: 2222,
        title: 'פירוש הרא"ש על נדרים',
        acronyms: ['רא"ש נדרים', 'רא"ש על נדרים'],
      ),
      (
        id: 2046,
        title: 'פסקי הרא"ש על עבודה זרה',
        acronyms: ['פסקי הראש עז', 'רא"ש על עבודה זרה'],
      ),
    ]);
    final results = await buildFindRefRepo(
      tocEntries: const {
        2222: [
          {'reference': 'דף עז.', 'segment': 7, 'level': 2},
        ],
      },
    ).findRefs('רא"ש ע"ז');

    expect(results, isNotEmpty);
    expect(results.first.title, 'פסקי הרא"ש על עבודה זרה');
    expect(
      results.where((r) => r.reference.endsWith('דף עז.')),
      isEmpty,
      reason: results.map((r) => r.reference).join(' | '),
    );
  });

  // "ראש" נמצא בתוך "לראש השנה" ולא נבלע בשם; "ב"ק" אחריו אינו פרק במחזור.
  test('"רא"ש ב"ק" — בלי "מחזור אשכנז לראש השנה"', () async {
    seedLibrary(const [
      (
        id: 2045,
        title: 'פסקי הרא"ש על בבא קמא',
        acronyms: ['פסקי הראש על בק', 'רא"ש', 'רא"ש על בבא קמא'],
      ),
      (id: 7000, title: 'מחזור אשכנז לראש השנה', acronyms: <String>[]),
    ]);
    final results = await buildFindRefRepo(
      tocEntries: const {
        7000: [
          {
            'reference': 'תפילת מנחה לערב ראש השנה',
            'segment': 1,
            'level': 2,
            'partialMatch': true,
          },
        ],
      },
    ).findRefs('רא"ש ב"ק');

    expect(
      results.map((r) => r.title).toSet(),
      {'פסקי הרא"ש על בבא קמא'},
      reason: results.map((r) => r.reference).join(' | '),
    );
  });

  // 8437s: מילה שהכותרת לא בלעה ("רי"ד", "כתב יד") אינה הופכת את ראשי התיבות
  // של מסכת אחרת לדף. רק שם של ספר בספרייה ("עירובין") עושה זאת.
  const tosafotRid = (
    id: 2113,
    title: 'תוספות הרי"ד על בבא קמא',
    acronyms: ['ריד ב"ק', 'תוספות ריד ב"ק', 'תוספות ריד על בק'],
  );
  const piskeiTosafotShabbat = (
    id: 2060,
    title: 'פסקי תוספות על שבת',
    acronyms: ['פסקי תוספות שבת'],
  );
  for (final (query, toc) in [
    ('התוספות רי"ד ב"ק', 'פירוש ריד'),
    ('התוספות ר"י הזקן ב"ק', 'פירוש רי'),
  ]) {
    test('"$query" — בלי "$toc" בפסקי תוספות על שבת', () async {
      seedLibrary(const [tosafotRid, piskeiTosafotShabbat]);
      final results = await buildFindRefRepo(
        tocEntries: {
          2060: [
            {'reference': toc, 'segment': 428, 'level': 2},
          ],
        },
      ).findRefs(query);

      expect(
        results.where((r) => r.title == piskeiTosafotShabbat.title),
        isEmpty,
        reason: results.map((r) => r.reference).join(' | '),
      );
    });
  }

  test('"רא"ש כתב יד ר"ה" — בלי "ראש דוד, כי תבוא"', () async {
    seedLibrary(const [
      (
        id: 2032,
        title: 'פסקי הרא"ש על ראש השנה',
        acronyms: ['פסקי הראש על רה', 'רא"ש על ראש השנה'],
      ),
      (id: 3309, title: 'ראש דוד', acronyms: ['רד']),
    ]);
    final results = await buildFindRefRepo(
      tocEntries: const {
        3309: [
          {'reference': 'כי תבוא', 'segment': 1664, 'level': 2},
        ],
      },
    ).findRefs('רא"ש כתב יד ר"ה');

    expect(
      results.where((r) => r.title == 'ראש דוד'),
      isEmpty,
      reason: results.map((r) => r.reference).join(' | '),
    );
  });
}
