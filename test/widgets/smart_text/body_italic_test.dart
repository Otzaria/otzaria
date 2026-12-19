import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/view/widgets/continuous_reading_paragraph.dart';
import 'package:otzaria/widgets/smart_text/body_italic.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';

// נטוי בגוף הספר: אין נטייה בתצוגה, ולכל היקף (מילה · משפט · פסקה) עיצוב
// משלו, בשלושת מסלולי הרינדור ובשני מצבי התצוגה.
const _word = 'לפני <i>מושג</i> אחרי ועוד כמה מילים בשורה';
const _sentence =
    'אמר <i>זה לשון המובאה שנכתבה בספר</i> ועוד כמה מילים אחריה בשורה';
const _paragraph = '<i>כל השורה הזאת היא הערה צדדית ארוכה שנכתבה בנטוי</i>';

void main() {
  group('markBodyItalic — המיון לפי היקף', () {
    String classOf(String html) =>
        RegExp(r'body-it-[a-z]+').firstMatch(markBodyItalic(html))?.group(0) ??
        '';

    test('מילה או מושג', () {
      expect(classOf(_word), kBodyItalicWordClass);
      expect(classOf('א <em>שני מונחים</em> ב ג ד ה ו'), kBodyItalicWordClass);
      // ישות היא תו ולא רווח: שלוש מילים ולא ארבע.
      expect(
        classOf('(סא) <i>גמ\' בר&quot;ה שם:</i> ועוד כמה מילים אחריו בשורה'),
        kBodyItalicWordClass,
      );
    });

    test('משפט או מובאה', () {
      expect(classOf(_sentence), kBodyItalicSentenceClass);
    });

    test('פסקה — הקטע הוא כמעט כל השורה', () {
      expect(classOf(_paragraph), kBodyItalicParagraphClass);
      expect(classOf('(א) $_paragraph'), kBodyItalicParagraphClass);
      // בלוק מובאות שחוצה מעבר שורה, גם כשהוא רק חלק מן השורה.
      expect(
        classOf(
          '<b>כותרת</b><br><i>(א) גמ\' שם<br>(ב) רש"י שם</i><br>'
          'ועוד טקסט רגיל ארוך מאוד שאינו נטוי כלל ומאריך את השורה הרבה',
        ),
        kBodyItalicParagraphClass,
      );
    });

    test('מודגש או מוגדל (כמו ב\'מכלול\') — אות ישרה בלבד', () {
      expect(classOf('א <b><i>מונח</i></b> ב ג ד'), kBodyItalicPlainClass);
      expect(classOf('א <i><b>מונח מודגש</b></i> ב ג'), kBodyItalicPlainClass);
      expect(
        classOf('<big><b><i>כותרת הערך כולה</i></b></big>'),
        kBodyItalicPlainClass,
      );
      expect(
        classOf(
          'א <span style="font-style: italic; font-weight: bold">ב</span>',
        ),
        kBodyItalicPlainClass,
      );
    });

    test('ציון קצר (אות, מספר) — אות ישרה בלבד, בלי הגדלה', () {
      for (final mark in ['א', '(ב)', '12', '[ג]', '*']) {
        expect(
          classOf('מילים רבות <i>$mark</i> ועוד מילים'),
          kBodyItalicPlainClass,
          reason: mark,
        );
      }
    });

    test('נטוי ב-style נחשב נטוי', () {
      expect(
        classOf('לפני <span style="font-style:italic">מושג</span> אחרי ועוד'),
        kBodyItalicWordClass,
      );
    });

    test('עוגן מפרש ריק (<i data-commentator>) אינו מסומן', () {
      const html =
          '<i data-commentator="Bach" data-order="1.1"></i>אין הדיינים יושבים';
      expect(markBodyItalic(html), html);
    });

    test('שורה בלי נטוי חוזרת כמות שהיא', () {
      const html = 'שורה <b>רגילה</b> בלי נטוי';
      expect(identical(markBodyItalic(html), html), isTrue);
    });

    test('נטוי מקונן — רק החיצוני מסומן, ומחלקה קיימת נשמרת', () {
      final out = markBodyItalic(
        'לפני <i class="x">מילה <em>פנימית</em> ועוד אחת שתיים</i> אחרי ועוד '
        'מילים רבות בשורה הזאת',
      );
      expect(out, contains('<i class="x $kBodyItalicSentenceClass">'));
      expect(out, contains('<em>פנימית</em>'));
    });
  });

  group('bodyItalicTextStyle — הקריאה הרציפה', () {
    const parent = TextStyle(fontSize: 20, color: Color(0xFF1C1B1F));

    test('כל הסוגים בלי נטייה', () {
      for (final cls in [
        kBodyItalicWordClass,
        kBodyItalicSentenceClass,
        kBodyItalicParagraphClass,
        kBodyItalicPlainClass,
      ]) {
        expect(
          bodyItalicTextStyle({cls}, parent)!.fontStyle,
          FontStyle.normal,
          reason: cls,
        );
      }
      expect(bodyItalicTextStyle({'other'}, parent), isNull);
    });

    test('מילה: מוגדלת מעט, בגוון אחר', () {
      final style = bodyItalicTextStyle({kBodyItalicWordClass}, parent)!;
      expect(style.fontSize, closeTo(20 * kBodyItalicWordScale, 0.001));
      expect(style.color, isNot(parent.color));
    });

    test('משפט: קו דק ובהיר מתחת, בלי שינוי גודל וצבע', () {
      final style = bodyItalicTextStyle({kBodyItalicSentenceClass}, parent)!;
      expect(style.decoration, TextDecoration.underline);
      expect(style.decorationThickness, kBodyItalicRuleThickness);
      expect(style.decorationColor!.a, lessThan(0.5));
      expect(style.fontSize, 20);
      expect(style.color, parent.color);
    });

    test('פסקה: גופן מוקטן ודיו בהיר יותר', () {
      final style = bodyItalicTextStyle({kBodyItalicParagraphClass}, parent)!;
      expect(style.fontSize, closeTo(20 * kBodyItalicParagraphScale, 0.001));
      expect(style.color!.a, lessThan(parent.color!.a));
    });

    test('מסלול הספאנים של הקריאה הרציפה', () {
      final spans = buildInlineHtmlSpans(
        markBodyItalic(_word),
        parent,
        onTapUrl: (_) async => true,
      );
      final style = _findStyle(spans, 'מושג', parent)!;
      expect(style.fontStyle, isNot(FontStyle.italic));
      expect(style.fontSize, greaterThan(20));
    });
  });

  for (final brightness in Brightness.values) {
    group('SmartTextWidget — ${brightness.name}', () {
      final theme = ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.blue,
          brightness: brightness,
        ),
      );

      Future<void> pump(WidgetTester tester, String html) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: SmartTextWidget(
                text: html,
                settings: const RenderSettings(fontSize: 20),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      // `<span id>` מכריח את מסלול ה-HtmlWidget; בלעדיו — מסלול הספאנים.
      for (final forceHtmlWidget in [false, true]) {
        String line(String html) =>
            forceHtmlWidget ? '<span id="x">$html</span>' : html;
        final path = forceHtmlWidget ? 'HtmlWidget' : 'ספאנים';

        testWidgets('מילה ($path)', (tester) async {
          await pump(tester, line(_word));
          final around = _styleOf(tester, 'לפני')!;
          final word = _styleOf(tester, 'מושג')!;
          expect(word.fontStyle, isNot(FontStyle.italic));
          expect(word.fontSize, greaterThan(around.fontSize!));
          expect(word.color, isNot(around.color));
        });

        testWidgets('משפט ($path)', (tester) async {
          await pump(tester, line(_sentence));
          final around = _styleOf(tester, 'אמר')!;
          final quote = _styleOf(tester, 'המובאה')!;
          expect(quote.fontStyle, isNot(FontStyle.italic));
          expect(quote.decoration, TextDecoration.underline);
          expect(quote.decorationColor!.a, lessThan(0.5));
          expect(quote.fontSize, around.fontSize);
        });

        testWidgets('פסקה ($path)', (tester) async {
          await pump(tester, line(_paragraph));
          final style = _styleOf(tester, 'הערה צדדית')!;
          expect(style.fontStyle, isNot(FontStyle.italic));
          expect(style.fontSize, closeTo(20 * kBodyItalicParagraphScale, 0.01));
          expect(style.color!.a, lessThan(1));
        });
      }
    });
  }
}

TextStyle? _findStyle(
  List<InlineSpan> spans,
  String needle,
  TextStyle inherited,
) {
  for (final span in spans) {
    if (span is! TextSpan) continue;
    final style = span.style == null ? inherited : inherited.merge(span.style);
    if (span.text?.contains(needle) ?? false) return style;
    final found = _findStyle(span.children ?? const [], needle, style);
    if (found != null) return found;
  }
  return null;
}

/// ה-[TextStyle] האפקטיבי (ממוזג מכל ההורים) של הספאן שהטקסט שלו מכיל [needle].
TextStyle? _styleOf(WidgetTester tester, String needle) {
  TextStyle? found;

  void visit(InlineSpan span, TextStyle inherited) {
    if (found != null || span is! TextSpan) return;
    final style = span.style == null ? inherited : inherited.merge(span.style);
    if (span.text != null && span.text!.contains(needle)) {
      found = style;
      return;
    }
    for (final child in span.children ?? const <InlineSpan>[]) {
      visit(child, style);
    }
  }

  for (final richText in tester.widgetList<RichText>(find.byType(RichText))) {
    visit(richText.text, const TextStyle());
    if (found != null) break;
  }
  return found;
}
