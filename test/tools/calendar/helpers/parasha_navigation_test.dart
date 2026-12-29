// issue #8227: הקישור לפרשת השבוע מוצא את הפרשה במבנה הפרשות של החומש.

import 'package:flutter_test/flutter_test.dart';
import 'package:kosher_dart/kosher_dart.dart';
import 'package:otzaria/tools/calendar/helpers/parasha_navigation.dart';

/// שמות הפרשות כמו במבנה 'Parasha' של ספרי התורה בספרייה (v41).
const _library = [
  'בראשית', 'נח', 'לך לך', 'וירא', 'חיי שרה', 'תולדות', 'ויצא', 'וישלח', //
  'וישב', 'מקץ', 'ויגש', 'ויחי', 'שמות', 'וארא', 'בא', 'בשלח', 'יתרו',
  'משפטים', 'תרומה', 'תצוה', 'כי תשא', 'ויקהל', 'פקודי', 'ויקרא', 'צו',
  'שמיני', 'תזריע', 'מצורע', 'אחרי מות', 'קדושים', 'אמור', 'בהר', 'בחוקתי',
  'במדבר', 'נשא', 'בהעלותך', 'שלח', 'קרח', 'חקת', 'בלק', 'פנחס', 'מטות',
  'מסעי', 'דברים', 'ואתחנן', 'עקב', 'ראה', 'שופטים', 'כי תצא', 'כי תבוא',
  'נצבים', 'וילך', 'האזינו', 'וזאת הברכה',
];

final _entries = [
  for (var i = 0; i < _library.length; i++)
    (id: i, parentId: null, level: 0, lineIndex: i * 10, text: _library[i]),
  // אחת העליות: לעולם אינה יעד.
  (id: 999, parentId: 0, level: 1, lineIndex: 5, text: 'בראשית'),
];

void main() {
  test('כל פרשה של הלוח נמצאת בשורה שלה בחומש (issue #8227)', () {
    final names = HebrewDateFormatter().hebrewParshaMap;
    const notSingle = {
      Parsha.NONE,
      Parsha.SHKALIM,
      Parsha.ZACHOR,
      Parsha.PARA,
      Parsha.HACHODESH,
      Parsha.VAYAKHEL_PEKUDEI,
      Parsha.TAZRIA_METZORA,
      Parsha.ACHREI_MOS_KEDOSHIM,
      Parsha.BEHAR_BECHUKOSAI,
      Parsha.CHUKAS_BALAK,
      Parsha.MATOS_MASEI,
      Parsha.NITZAVIM_VAYEILECH,
    };
    final singles = Parsha.values.where((p) => !notSingle.contains(p));
    expect(singles, hasLength(_library.length));
    var i = 0;
    for (final parsha in singles) {
      expect(
        parashaLine(_entries, names[parsha]!),
        i * 10,
        reason: '${names[parsha]} -> ${_library[i]}',
      );
      i++;
    }
  });

  test('"וישלח" אינו "שלח", ושם שאינו פרשה לא נמצא', () {
    expect(parashaLine(_entries, 'וישלח'), 70);
    expect(parashaLine(_entries, 'שלח לך'), 360);
    expect(parashaLine(_entries, 'ראשון'), isNull);
  });

  final weeks = <({DateTime date, bool inIsrael, String label, String first})>[
    // יום חמישי: השבת הקרובה. בשבת עצמה: אותה שבת.
    (
      date: DateTime(2026, 12, 17),
      inIsrael: true,
      label: 'ויגש',
      first: 'ויגש',
    ),
    (
      date: DateTime(2026, 12, 19),
      inIsrael: true,
      label: 'ויגש',
      first: 'ויגש',
    ),
    // פרשות מחוברות: שתיהן בכיתוב, הראשונה נפתחת.
    (
      date: DateTime(2026, 3, 12),
      inIsrael: false,
      label: 'ויקהל-פקודי',
      first: 'ויקהל',
    ),
    // שבת חול המועד פסח: הפרשה של השבת הבאה.
    (
      date: DateTime(2026, 4, 2),
      inIsrael: true,
      label: 'שמיני',
      first: 'שמיני',
    ),
    // שבועות תשפ"ז ביום שישי: בחו"ל יום טוב שני בשבת, ובארץ כבר הפרשה הבאה.
    (
      date: DateTime(2027, 6, 17),
      inIsrael: true,
      label: 'בהעלתך',
      first: 'בהעלתך',
    ),
    (
      date: DateTime(2027, 6, 17),
      inIsrael: false,
      label: 'נשא',
      first: 'נשא',
    ),
  ];
  for (final w in weeks) {
    test(
      'פרשת השבוע של ${w.date} (${w.inIsrael ? 'ארץ ישראל' : 'חו"ל'})',
      () => expect(
        weeklyParasha(w.date, inIsrael: w.inIsrael),
        (label: w.label, first: w.first),
      ),
    );
  }
}
