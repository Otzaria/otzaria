import 'package:flutter_test/flutter_test.dart';

import 'support/seeded_reference_library.dart';

/// issue #8181: "רעק"א על ב"ק" הציג את "דף קב" בחידושי רעק"א על שבת ועל
/// כתובות, ולא את החיבור על בבא קמא. "רעק"א" הוא כינוי של כל החיבורים, ו"ב"ק"
/// (ראשי התיבות של "בבא קמא" שבסוף שם הספר) נשאר לחיפוש ה-TOC ונקרא שם הפוך
/// כדף קב. "רעק"א על בבא קמא" כבר מוצא את הספר.

// --- נתוני אמת מ-seforim.db (v44), בלי הכינויים שאינם נוגעים לשאילתות ---

const _eigerShabbat = (
  id: 2668,
  title: 'חידושי רבי עקיבא איגר על מסכת שבת',
  acronyms: ['רעק"א', 'רעק"א על שבת', 'רעק"א שבת'],
);

const _eigerKetubot = (
  id: 2672,
  title: 'חידושי רבי עקיבא איגר על מסכת כתובות',
  acronyms: ['רעא', 'רעקא', 'רעקא על כתובות'],
);

const _eigerBavaKamma = (
  id: 2679,
  title: 'חידושי רבי עקיבא איגר על מסכת בבא קמא',
  acronyms: [
    'חידושי רבי עקיבא איגר על מסכת בק',
    'רעק"א',
    'רעק"א בבא קמא',
    'רעק"א על בבא-קמא',
  ],
);

const _eigerAvodaZara = (
  id: 2675,
  title: 'חידושי רבי עקיבא איגר על מסכת עבודה זרה',
  acronyms: ['רעק"א'],
);

const _eigerBavaBatra = (
  id: 2677,
  title: 'חידושי רבי עקיבא איגר על מסכת בבא בתרא',
  acronyms: ['חידושי רבי עקיבא איגר על מסכת בב', 'רעק"א בבא בתרא'],
);

const _bavaBatra = (id: 124, title: 'בבא בתרא', acronyms: ['ב"ב', 'בבא']);

const _rashbaBavaKamma = (
  id: 2476,
  title: 'רשב"א על בבא קמא',
  acronyms: ['רשב"א', 'רשבא בבא קמא', 'רשבא על בק'],
);

const _avodaZara = (id: 128, title: 'עבודה זרה', acronyms: ['ע"ז']);

const _boazAvodaZara = (
  id: 1300,
  title: 'בועז על משנה עבודה זרה',
  acronyms: ['בועז ע"ז', 'בועז על משנה ע"ז'],
);

const _ibnEzraZechariah = (
  id: 3615,
  title: 'אבן עזרא על זכריה',
  acronyms: ['אבן עזרא זכריה'],
);

const _mishnaShabbat = (
  id: 51,
  title: 'משנה שבת',
  acronyms: ['מסכת שבת', 'מש', 'משנה שבת מסכת', 'שבת משנה', 'שבת משניות'],
);

const _mishnaMaaserSheni = (
  id: 47,
  title: 'משנה מעשר שני',
  acronyms: ['מ"ש', 'מסכת מעשר שני', 'מעשר שני'],
);

const _bartenuraMaaserSheni = (
  id: 619,
  title: 'ברטנורא על משנה מעשר שני',
  acronyms: ['ברטנו', 'ברטנורא', 'ברטנורא מעשר שני'],
);

const _dafKav = {'reference': 'דף קב.', 'segment': 5, 'level': 2};

void main() {
  tearDown(resetSeededLibrary);

  for (final query in [
    'רעק"א על ב"ק',
    'רעק"א ב"ק',
    'רעקא על בק',
    'רעק"א על בבא קמא',
  ]) {
    test('"$query" — החיבור על בבא קמא ראשון, בלי "דף קב"', () async {
      seedLibrary(const [_eigerShabbat, _eigerKetubot, _eigerBavaKamma]);
      final results = await buildFindRefRepo(
        tocEntries: const {
          2668: [_dafKav],
          2672: [_dafKav],
          2679: [_dafKav],
        },
      ).findRefs(query);

      expect(results, isNotEmpty);
      expect(results.first.title, _eigerBavaKamma.title);
      expect(
        results.where((r) => r.reference.endsWith('דף קב.')),
        isEmpty,
        reason: results.map((r) => r.reference).join(' | '),
      );
    });
  }

  test('"רעק"א שבת קב" — דף קב בשבת עדיין נמצא', () async {
    seedLibrary(const [_eigerShabbat, _eigerKetubot, _eigerBavaKamma]);
    final results = await buildFindRefRepo(
      tocEntries: const {
        2668: [_dafKav],
      },
    ).findRefs('רעק"א שבת קב');

    expect(results.first.title, _eigerShabbat.title);
    expect(results.first.reference, 'דף קב.');
  });

  // "עז" הוא גם ראשי התיבות של עבודה זרה: הטוקן הראשון הוא המסכת, השני הדף.
  test('"רעק"א על ב"ק עז" — דף עז בבבא קמא, גם כשיש חיבור על ע"ז', () async {
    seedLibrary(const [_eigerShabbat, _eigerBavaKamma, _eigerAvodaZara]);
    final results = await buildFindRefRepo(
      tocEntries: const {
        2679: [
          {'reference': 'דף עז.', 'segment': 7, 'level': 2},
        ],
        2675: [_dafKav],
      },
    ).findRefs('רעק"א על ב"ק עז');

    expect(results, isNotEmpty);
    expect(results.first.title, _eigerBavaKamma.title);
    expect(results.first.reference, 'דף עז.');
  });

  test('ציון דף מפורש מגיע לשבת גם כשיש חיבור על בבא קמא', () async {
    seedLibrary(const [_eigerShabbat, _eigerBavaKamma]);
    final results = await buildFindRefRepo(
      tocEntries: const {
        2668: [_dafKav],
      },
    ).findRefs('רעק"א דף בק');

    expect(
      results.any(
        (result) =>
            result.title == _eigerShabbat.title && result.reference == 'דף קב.',
      ),
      isTrue,
    );
  });

  test('שם מלא של החיבור על עבודה זרה שומר ציון דף שבא אחריו', () async {
    seedLibrary(const [_eigerAvodaZara]);
    final seen = <List<String>?>[];
    await buildFindRefRepo(tocQueryTokensSeen: seen)
        .findRefs('${_eigerAvodaZara.title} דף עז');

    expect(seen.any((tokens) => tokens?.contains('עז') ?? false), isTrue);
  });

  test('שם מסכת מפורש שומר את מספר הדף', () async {
    seedLibrary(const [
      (id: 10, title: 'בבא קמא', acronyms: ['ב"ק']),
      _eigerBavaKamma,
    ]);
    final seen = <List<String>?>[];
    await buildFindRefRepo(tocQueryTokensSeen: seen).findRefs('בבא קמא בק');

    expect(seen.any((tokens) => tokens?.contains('בק') ?? false), isTrue);
  });
  // ראשי התיבות של מסכת אינם תחילית של מילה בשם ספר אחר: "ב"ב" אינו "בבא"
  // של בבא קמא, ו"ע"ז" אינו "עזרא". ספר כזה לא נבדק בתוכן העניינים.
  test('"ב"ב צה" — דף צה בבבא בתרא, בלי הרשב"א על בבא קמא', () async {
    seedLibrary(const [_bavaBatra, _eigerBavaBatra, _rashbaBavaKamma]);
    final results = await buildFindRefRepo(
      tocEntries: const {
        124: [
          {'reference': 'דף צה.', 'segment': 3, 'level': 2},
        ],
        2476: [
          {'reference': 'דף צה.', 'segment': 4, 'level': 2},
        ],
      },
    ).findRefs('ב"ב צה');

    expect(results, isNotEmpty);
    expect(results.first.title, _bavaBatra.title);
    expect(
      results.where((r) => r.title == _rashbaBavaKamma.title),
      isEmpty,
      reason: results.map((r) => r.reference).join(' | '),
    );
  });

  test('"ע"ז ז." — דף ז בעבודה זרה, בלי אבן עזרא', () async {
    seedLibrary(const [_avodaZara, _boazAvodaZara, _ibnEzraZechariah]);
    final results = await buildFindRefRepo(
      tocEntries: const {
        128: [
          {'reference': 'דף ז.', 'segment': 3, 'level': 2},
        ],
        3615: [
          {'reference': 'פרק ז', 'segment': 4, 'level': 2},
        ],
      },
    ).findRefs('ע"ז ז.');

    expect(results, isNotEmpty);
    expect(results.first.title, _avodaZara.title);
    expect(
      results.where((r) => r.title == _ibnEzraZechariah.title),
      isEmpty,
      reason: results.map((r) => r.reference).join(' | '),
    );
  });

  // ספר שהכינוי שלו עצמו הוא ראשי התיבות ("מש" של משנה שבת) נוקב בהם, ואינו
  // תחילית של מילה בשמו.
  test('"מש טו" — משנה שבת פרק טו, לפי הכינוי "מש" של הספר', () async {
    seedLibrary(const [
      _mishnaShabbat,
      _mishnaMaaserSheni,
      _bartenuraMaaserSheni,
    ]);
    final results = await buildFindRefRepo(
      tocEntries: const {
        51: [
          {'reference': 'פרק טו', 'segment': 3, 'level': 2},
        ],
      },
    ).findRefs('מש טו');

    expect(
      results.where((r) => r.title == _mishnaShabbat.title),
      isNotEmpty,
      reason: results.map((r) => '${r.title}: ${r.reference}').join(' | '),
    );
  });

  test('שני חיבורים שחולקים אותו קיצור נשארים מועמדים', () async {
    seedLibrary(const [
      (
        id: 4040,
        title: 'לחם משנה על משנה תורה, הלכות שבועות',
        acronyms: ['לחם משנה שבועות'],
      ),
      (
        id: 4050,
        title: 'לחם משנה על משנה תורה, הלכות שבת',
        acronyms: ['לחם משנה שבת'],
      ),
    ]);
    final results = await buildFindRefRepo(
      tocEntries: const {
        4040: [
          {'reference': 'פרק ב', 'segment': 3, 'level': 2},
        ],
        4050: [
          {'reference': 'פרק ב', 'segment': 4, 'level': 2},
        ],
      },
    ).findRefs('לחם משנה תה"ש פרק ב');

    expect(
      results
          .where((r) => r.tocLevel > 0 && !r.isPartialTocMatch)
          .map((r) => r.bookId),
      containsAll([4040, 4050]),
    );
  });
}
