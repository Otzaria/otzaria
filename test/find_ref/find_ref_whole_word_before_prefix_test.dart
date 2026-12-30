import 'package:flutter_test/flutter_test.dart';

import 'support/seeded_reference_library.dart';

/// מילה שלמה בשם הספר לפני מילה שהשאילתה היא רק תחילתה (issue #7584).
/// הכותרות, ראשי-התיבות, הנתיבים, ה-orderIndex ורמות ה-TOC הם נתוני אמת
/// מ-seforim.db v43.

const _levushSerad = (
  id: 3822,
  title: 'לבושי שרד על שלחן ערוך אורח חיים',
  acronyms: [
    'לבושי שרד',
    'לבושי שרד או"ח',
    'לבושי שרד על שוע אוח',
    'לבושי שרד על שוע אורח חיים',
    'לבושי שרד על שועא אוח',
    'לבושי שרד על שועא אורח חיים',
    'לבושי שרד על שלחן ערוך',
    'לבושי שרד על שלחן ערוך אוח',
  ],
);

const _levushHachur = (
  id: 8606,
  title: 'לבוש החור אורח חיים',
  acronyms: <String>[],
);

const _paths = {
  3822: 'הלכה, שולחן ערוך, מפרשים, לבושי שרד',
  8606: 'הלכה, שולחן ערוך, מפרשים',
};

void main() {
  tearDown(resetSeededLibrary);

  Future<List<String>> titlesFor(String query) async {
    seedLibrary(
      const [_levushSerad, _levushHachur],
      categoryPaths: _paths,
      // בספרייה שניהם ב-999: המדף אינו מכריע ביניהם.
      orderIndexes: const {3822: 999, 8606: 999},
    );
    final refs = await buildFindRefRepo(
      tocEntries: {
        // "סימן שח" ברמה 1 בלבושי שרד וברמה 2 בלבוש החור, כמו בספרייה.
        3822: [
          {'reference': 'סימן שח', 'segment': 1102, 'level': 1},
        ],
        8606: [
          {'reference': 'סימן שח', 'segment': 190, 'level': 2},
        ],
      },
    ).findRefs(query);
    return [for (final r in refs) r.title];
  }

  test('"לבוש אורח חיים שח" מחזיר את "לבוש החור" לפני "לבושי שרד"', () async {
    expect(await titlesFor('לבוש אורח חיים שח'), [
      _levushHachur.title,
      _levushSerad.title,
    ]);
  });

  test('"לבוש" לבדו מחזיר את "לבוש החור" לפני "לבושי שרד"', () async {
    expect((await titlesFor('לבוש')).first, _levushHachur.title);
  });

  test('"לבושי אורח חיים שח" עדיין מחזיר את "לבושי שרד" ראשון', () async {
    expect((await titlesFor('לבושי אורח חיים שח')).first, _levushSerad.title);
  });
}
