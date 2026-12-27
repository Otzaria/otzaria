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
}
