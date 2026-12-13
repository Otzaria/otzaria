import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/smart_text/line_direction.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';

void main() {
  group('isLtrDominantLine', () {
    const ltr = [
      (
        'משפט באנגלית',
        'Is one permitted to get licensed software without paying for it?',
      ),
      (
        'אנגלית עם מעט עברית באמצע',
        'Regarding Jewish software, there may be additional בין אדם לחבירו reasons.',
      ),
      ('אנגלית בתוך תגים', '<b>Life</b> <u>Insurance</u>'),
      (
        'כתובת קישור ומרכאות אינן הוראת כיוון',
        '<a href="https://example.com/directions" title="1 > 0">English.</a>',
      ),
      ('הערת HTML אינה טקסט גלוי', '<!-- >עברית --> English.'),
      ('אמפרסנד ופיסוק מילוליים', 'AT&T?;'),
      ('אות לועזית בישות בשם', '&Eacute;té.'),
      ('אות לועזית בישות מספרית', '&#73;s it &#x6F;k?'),
      (
        'גוף הערה עברי אינו נספר',
        'Answer: yes<sup class="footnote-marker">1</sup><i class="footnote">עיין בשולחן ערוך בסימן קכ"ח</i>',
      ),
      ('אותיות לטיניות עם סימני הטעמה', 'Zołkjew bei Saul Meyerhoffer'),
    ];
    const rtl = [
      ('עברית', 'שלום עולם'),
      (
        'עברית שמצטטת באנגלית',
        'פתחי הלכה (עמ\' שכ"ד) – "approximately two ounces".',
      ),
      ('עברית שמתחילה במילה לועזית', "R' משה כתב בתשובה שמותר לעשות כן"),
      ('אות עברית בישות מספרית', '&#1488; test.'),
      ('פחות משלוש אותיות לטיניות', 'OK'),
      ('בלי אותיות', '1. 2. 3.'),
      ('תג בלוק', '<p>English.</p><p>עברית.</p>'),
      ('כותרת', '<h2>GIVING DURING THE WEEK</h2>'),
      (
        'כיוון מפורש בקובץ',
        '<div style="direction:ltr; text-align:left;">English text</div>',
      ),
      ('dir מפורש על span', 'English <span dir="rtl">ועברית</span> text'),
      (
        'dir עם רווח וביטוי מצוטט לפניו',
        'English <span title="1 > 0" dir = "rtl">ועברית</span> text',
      ),
      ('תוכן לא גלוי אינו קובע כיוון', '<style>English</style> ב.'),
      ('ריק', ''),
    ];
    for (final (name, html) in ltr) {
      test('LTR: $name', () => expect(isLtrDominantLine(html), isTrue));
    }
    for (final (name, html) in rtl) {
      test('RTL: $name', () => expect(isLtrDominantLine(html), isFalse));
    }
  });

  group('wrapWithRtlDiv', () {
    test('שורה עברית — rtl, יישור לפי ההגדרה', () {
      expect(
        TextRendererService.wrapWithRtlDiv('שלום', justifyText: false),
        '<div style="text-align: right; direction: rtl;">שלום</div>',
      );
    });

    test('שורה אנגלית — ltr ומיושרת לשמאל כש-justify כבוי', () {
      expect(
        TextRendererService.wrapWithRtlDiv('Is it ok?', justifyText: false),
        '<div style="text-align: left; direction: ltr;">Is it ok?</div>',
      );
    });

    test('שורה אנגלית עם justify', () {
      expect(
        TextRendererService.wrapWithRtlDiv('Is it ok?'),
        '<div style="text-align: justify; direction: ltr;">Is it ok?</div>',
      );
    });
  });
}
