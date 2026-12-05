import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/smart_text/book_body_display.dart';
import 'package:otzaria/widgets/smart_text/smart_text_css.dart';

Map<String, String>? _css(
  String tag, {
  Set<String> classes = const {},
  String? quote,
}) => smartTextElementCss(
  tag,
  classes,
  hasHref: false,
  fontFamily: null,
  linkColorCss: '#00f',
  headingColorCss: '#777',
  quoteColorCss: quote,
);

void main() {
  group('markItalicRoles', () {
    test('בלי נטוי — ה-HTML אינו משתנה', () {
      const html = 'שורה <b>רגילה</b> בלי נטוי';
      expect(markItalicRoles(html), html);
    });

    test('נטוי שרובו מודגש — אות ישרה בלבד', () {
      final out = markItalicRoles('פתיחה <i><b>מודגש לגמרי</b></i> סיום ארוך');
      expect(out, contains('<i class="$kItalicBoldClass">'));
    });

    test('השורה כולה נטויה — פסקה נפרדת', () {
      final out = markItalicRoles('<i>הערה שכל השורה נטויה בה</i>');
      expect(out, contains('<i class="$kItalicParClass">'));
    });

    test('בראש השורה, עד ארבע מילים — מונח', () {
      final out = markItalicRoles(
        '<i>מונח קצר</i> ואחריו הסבר ארוך מאוד שאינו נטוי כלל ועיקר',
      );
      expect(out, contains('<i class="$kItalicTermClass">'));
    });

    test('באמצע השורה — מובאה', () {
      final out = markItalicRoles(
        'פתיחה רגילה ארוכה <i>דברי מובאה</i> וסיום רגיל ארוך גם הוא',
      );
      expect(out, contains('<i class="$kItalicQuoteClass">'));
    });

    test('מחלקה קיימת נשמרת והתפקיד מצטרף אליה', () {
      final out = markItalicRoles(
        'פתיחה רגילה ארוכה <em class="x" id="y">מובאה</em> וסיום ארוך',
      );
      expect(out, contains('<em class="x $kItalicQuoteClass" id="y">'));
    });

    test('גוף הערה (class footnote) אינו מסומן', () {
      const html = 'טקסט <i class="footnote">גוף ההערה</i> וסיום';
      expect(markItalicRoles(html), html);
    });

    test('נטוי בתוך נטוי — מסומן הפנימי־חיצוני בלבד', () {
      final out = markItalicRoles(
        'פתיחה רגילה ארוכה <i>חיצוני <em>פנימי</em> שוב</i> וסיום ארוך',
      );
      expect(kItalicQuoteClass.allMatches(out).length, 1);
      expect(out, isNot(contains('<em class=')));
    });

    test('הסרת הסימון מחזירה את הטקסט כפי שהיה', () {
      const html = 'פתיחה <i>מובאה</i> וסיום <i><b>מודגש</b></i> ועוד';
      final out = markItalicRoles(html);
      final stripped = out.replaceAll(RegExp(r' class="it-[a-z]+"'), '');
      expect(stripped, html);
    });
  });

  group('softenGreen', () {
    test('ירוק בסגנון ובתכונה מוחלף בחום־בהיר', () {
      expect(
        softenGreen('<span style="color: green">א</span>'),
        '<span style="color: $kSoftBrownCss">א</span>',
      );
      expect(
        softenGreen('<font color="green">ב</font>'),
        '<font color="$kSoftBrownCss">ב</font>',
      );
    });

    test('צבע אחר אינו משתנה', () {
      const html = '<span style="color: #123456">ג</span>';
      expect(softenGreen(html), html);
    });
  });

  group('smartTextElementCss — נטוי והדגשה', () {
    test('מובאה: אות ישרה ובצבע המעומעם', () {
      expect(_css('i', classes: {kItalicQuoteClass}, quote: '#445'), {
        'font-style': 'normal',
        'color': '#445',
      });
      expect(_css('i', classes: {kItalicQuoteClass}), {
        'font-style': 'normal',
      });
    });

    test('מונח: הדגשה בינונית; פסקה: אות קטנה; מודגש: אות ישרה', () {
      expect(_css('em', classes: {kItalicTermClass})?['font-weight'], '500');
      expect(_css('cite', classes: {kItalicParClass})?['font-size'], '0.9em');
      expect(_css('i', classes: {kItalicBoldClass}), {'font-style': 'normal'});
    });

    test('נטוי בלי סימון תפקיד — אין כלל (ברירת המחדל של הרכיב)', () {
      expect(_css('i'), isNull);
    });

    test('הדגשה במשקל בינוני — רק בתג חשוף, בלי מחלקה', () {
      expect(_css('b'), {'font-weight': '500'});
      expect(_css('strong'), {'font-weight': '500'});
      expect(_css('b', classes: {'section-marker'}), isNull);
    });
  });
}
