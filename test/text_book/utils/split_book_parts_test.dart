/// החלק הבא בספרי המקרא המחולקים (#2786, שלב 2).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/utils/split_book_parts.dart';

void main() {
  test('החלק הבא — רק בארבעת הספרים המחולקים, ורק מן הראשון', () {
    expect(splitBookNextPart('שמואל א'), 'שמואל ב');
    expect(splitBookNextPart('מלכים א'), 'מלכים ב');
    expect(splitBookNextPart('דברי הימים א'), 'דברי הימים ב');
    expect(splitBookNextPart('עזרא'), 'נחמיה');
    expect(splitBookNextPart('שמואל ב'), isNull);
    expect(splitBookNextPart('נחמיה'), isNull);
    expect(splitBookNextPart('בראשית'), isNull);
    expect(splitBookNextPart('ישעיהו'), isNull);
  });

  test('החלק הקודם — רק מן החלק השני', () {
    expect(splitBookPreviousPart('שמואל ב'), 'שמואל א');
    expect(splitBookPreviousPart('נחמיה'), 'עזרא');
    expect(splitBookPreviousPart('שמואל א'), isNull);
    expect(splitBookPreviousPart('בראשית'), isNull);
  });

  group('splitBookCommentatorsFor', () {
    List<String> map(List<String> active, List<String> available) =>
        splitBookCommentatorsFor(
          active: active,
          fromTitle: 'שמואל א',
          toTitle: 'שמואל ב',
          available: available,
        );

    test('מפרש של החלק הקודם ← אותה משפחה בחלק הבא', () {
      expect(
        map(
          ['רש"י על שמואל א', 'מצודת דוד על שמואל א'],
          ['מצודת דוד על שמואל ב', 'רש"י על שמואל ב'],
        ),
        ['רש"י על שמואל ב', 'מצודת דוד על שמואל ב'],
      );
    });

    test('בחזרה לשמואל א קישור צדדי לישעיהו אינו יוצר עמימות', () {
      expect(
        splitBookCommentatorsFor(
          active: ['מנחת שי על שמואל ב'],
          fromTitle: 'שמואל ב',
          toTitle: 'שמואל א',
          available: ['מנחת שי על ישעיהו', 'מנחת שי על שמואל א'],
        ),
        ['מנחת שי על שמואל א'],
      );
    });

    test('קישור לספר אחר אינו מפורש כמפרש של אחד מחלקי הספר', () {
      expect(
        map(['רש"י על מלכים א'], ['רש"י על שמואל ב']),
        isEmpty,
      );
      expect(
        map(['רש"י על שמואל א'], ['רש"י על מלכים ב']),
        isEmpty,
      );
    });

    test('מפרש עם או בלי "על" ועם גרש אחרי שם החלק', () {
      expect(
        splitBookCommentatorsFor(
          active: ['תרגום דברי הימים א', 'רד"ק על דברי הימים א׳'],
          fromTitle: 'דברי הימים א',
          toTitle: 'דברי הימים ב',
          available: ['תרגום דברי הימים ב', 'רד"ק על דברי הימים ב\''],
        ),
        ['תרגום דברי הימים ב', 'רד"ק על דברי הימים ב\''],
      );
    });

    test('מפרש כללי נשאר כשהוא זמין', () {
      expect(map(['הערות'], ['הערות']), ['הערות']);
      expect(map(['הערות'], ['רש"י על שמואל ב']), isEmpty);
    });

    test('חסר בחלק הבא — נשמט ואינו נשאר על החלק הקודם', () {
      expect(map(['מלבי"ם על שמואל א'], ['רש"י על שמואל ב']), isEmpty);
    });

    test('התאמה עמומה — נשמט', () {
      expect(
        map(
          ['רש"י על שמואל א'],
          ['רש"י על שמואל ב', 'רש"י על שמואל ב (כתב יד)'],
        ),
        isEmpty,
      );
    });

    test('"תוספות" אינו נקלט כ"תוספות הרא"ש"', () {
      expect(map(['תוספות על שמואל א'], ['תוספות הרא"ש על שמואל ב']), isEmpty);
    });
  });
}
