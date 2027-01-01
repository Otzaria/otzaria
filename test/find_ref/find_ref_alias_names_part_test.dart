import 'package:flutter_test/flutter_test.dart';

import 'support/seeded_reference_library.dart';

/// issue #8666: "טור יוד" באיתור הביא את הטור כולו, ולא את החלק יורה דעה.
/// "טור יו"ד" הוא כינוי של הספר "טור", והזנב שלו ("יו"ד") נוקב בחלק שבתוכו.
/// הכינוי בלע את כל השאילתה, ולכן לא נשאר זנב, ותוכן העניינים לא נבדק.

// --- נתוני אמת מ-seforim.db (v44) ---

const _tur = (
  id: 380,
  title: 'טור',
  acronyms: [
    'ארבע טורים',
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

// הכותרת של החלק בתוכן העניינים של הטור (tocEntry ברמה 1, שורה 1441).
const _yorehDeahHeading = <String, dynamic>{
  'reference': 'טור יורה דעה',
  'segment': 1441,
  'level': 1,
};

const _pesachim = (
  id: 106,
  title: 'פסחים',
  acronyms: [
    'בבלי פסחים',
    'מסכת פסחים',
    'פס',
    "פסח'",
    'פסחים דף',
    'תלמוד בבלי פסחים',
    'תלמוד פסחים',
  ],
);

const _radalPirkeiDeRabbiEliezer = (
  id: 3058,
  title: 'ביאור הרד"ל על פרקי דרבי אליעזר',
  acronyms: [
    'ביאור רדל על פרקי דרבי אליעזר',
    'הרד"ל פדר"א',
    'הרד"ל פל"א',
    'הרדל על פדרא',
    'הרדל על פלא',
    'פדר"א הרד"ל',
    'פדר"א רד"ל',
    'פל"א הרד"ל',
    'פל"א רד"ל',
    'רד"ל פדר"א',
    'רדל על פדרא',
  ],
);

const _chazonIshYorehDeah = (
  id: 5852,
  title: 'חזון איש, יורה דעה',
  acronyms: ['חזו"א', 'חזו"א יו"ד', 'חזו"א יורה דעה', 'חזון איש יו"ד'],
);

void main() {
  tearDown(resetSeededLibrary);

  for (final (query, section) in [
    ('טור יוד', 'יוד'),
    ('טור יו"ד', 'יוד'),
    ('טור יורה דעה', 'יורה'),
  ]) {
    test('"$query" — התוצאה הראשונה היא החלק יורה דעה', () async {
      seedLibrary(const [_tur]);
      final seen = <List<String>?>[];
      final results = await buildFindRefRepo(
        tocEntries: const {
          380: [_yorehDeahHeading],
        },
        tocQueryTokensSeen: seen,
      ).findRefs(query);

      expect(seen, isNotEmpty, reason: 'שם החלק חייב להגיע לתוכן העניינים');
      expect(seen.first!.first, section);
      expect(results, isNotEmpty);
      expect(results.first.title, 'טור');
      expect(results.first.reference, 'טור יורה דעה');
      expect(results.first.segment, 1441);
    });
  }

  test('"טור יוד" — חלק שלא נמצא בתוכן העניינים משאיר את הספר', () async {
    seedLibrary(const [_tur]);
    final results = await buildFindRefRepo().findRefs('טור יוד');

    expect(results.map((r) => (r.reference, r.segment)), [('טור', 0)]);
  });

  test('"הטור" — כינוי שמזהה רק את הספר מביא את הספר', () async {
    seedLibrary(const [_tur]);
    final seen = <List<String>?>[];
    final results = await buildFindRefRepo(
      tocEntries: const {
        380: [_yorehDeahHeading],
      },
      tocQueryTokensSeen: seen,
    ).findRefs('הטור');

    expect(seen, isEmpty);
    expect(results.map((r) => (r.reference, r.segment)), [('טור', 0)]);
  });

  test('"פסחים דף" — זנב שאינו שם חלק אינו מביא את כל הדפים', () async {
    seedLibrary(const [_pesachim]);
    final results = await buildFindRefRepo(
      tocEntries: const {
        106: [
          {'reference': 'פסחים דף ב.', 'segment': 1, 'level': 2},
          {'reference': 'פסחים דף ב:', 'segment': 9, 'level': 2},
        ],
      },
    ).findRefs('פסחים דף');

    expect(results.map((r) => (r.reference, r.segment)), [('פסחים', 0)]);
  });

  test('"טור יוד" — סימן בתוך החלק אינו כותרת החלק', () async {
    seedLibrary(const [_tur]);
    final results = await buildFindRefRepo(
      tocEntries: const {
        380: [
          {'reference': 'טור יורה דעה סימן א', 'segment': 1449, 'level': 2},
          _yorehDeahHeading,
        ],
      },
    ).findRefs('טור יוד');

    expect(results.map((r) => (r.reference, r.segment)), [
      ('טור יורה דעה', 1441),
    ]);
  });

  test('"הרד"ל פל"א" — ראשי התיבות של שם הספר אינם "פרק לא"', () async {
    seedLibrary(const [_radalPirkeiDeRabbiEliezer]);
    final results = await buildFindRefRepo(
      tocEntries: const {
        3058: [
          {
            'reference': 'ביאור הרד"ל על פרקי דרבי אליעזר פרק לא',
            'segment': 1697,
            'level': 2,
          },
        ],
      },
    ).findRefs('הרד"ל פל"א');

    expect(results.map((r) => (r.reference, r.segment)), [
      ('ביאור הרד"ל על פרקי דרבי אליעזר', 0),
    ]);
  });

  test('"חזון איש יו"ד" — חלק שהוא כבר שם הספר מביא את הספר', () async {
    seedLibrary(const [_chazonIshYorehDeah]);
    final results = await buildFindRefRepo(
      tocEntries: const {
        5852: [
          {
            'reference': 'חזון איש, יורה דעה יורה דעה',
            'segment': 2,
            'level': 1,
          },
        ],
      },
    ).findRefs('חזון איש יו"ד');

    expect(results.map((r) => (r.reference, r.segment)), [
      ('חזון איש, יורה דעה', 0),
    ]);
  });
}
