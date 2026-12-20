import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';
import 'package:otzaria/text_book/view/widgets/continuous_reading_paragraph.dart';
import 'package:otzaria/widgets/smart_text/raised_markers.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/simple_inline_html.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';

// שלושה מסלולי רינדור מציגים את אותן שורות: SimpleInlineHtml (המסלול המהיר),
// HtmlWidget, והקריאה הרציפה. המסלול נבחר לפי ה-markup שבשורה, ולכן יחס גדלים
// שונה בין המסלולים משנה את גודל הסוגריים בין שורות שכנות באותו ספר —
// formatTextWithParentheses עוטף כל טקסט בסוגריים ב-<small>.
void main() {
  const fontSize = 20.0;
  const base = TextStyle(fontSize: fontSize, fontFamily: 'FrankRuhlCLM');
  const settings = RenderSettings(
    fontSize: fontSize,
    fontFamily: 'FrankRuhlCLM',
  );

  // `id` חוסם את המסלול המהיר (`_blockingAttributes`) ומכריח נפילה ל-HtmlWidget;
  // `class` לבדו אינו חוסם. כל שימוש נבדק ב-[expectHtmlWidgetPath].
  const forceHtmlWidget = ' <span id="x">.</span>';

  Future<double?> sizeInWidget(
    WidgetTester tester,
    String html,
    String needle,
  ) async {
    if (html.endsWith(forceHtmlWidget)) {
      expect(
        SimpleInlineHtml.tryParse(
          TextRendererService.processText(html, settings),
          base,
        ),
        isNull,
        reason: 'המסלול המהיר היה מקבל את השורה, ולא HtmlWidget',
      );
    }
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SmartTextWidget(text: html, settings: settings),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return _findWidgetStyle(tester, needle)?.fontSize;
  }

  double? sizeInContinuous(String html, String needle) {
    final spans = buildInlineHtmlSpans(
      TextRendererService.processText(html, settings),
      base,
    );
    return _findStyle(spans, needle, base)?.fontSize;
  }

  const cases = <String, (String, double)>{
    '<small>': ('קטן', kHtmlSmallerFontScale),
    '<big>': ('גדול', kHtmlLargerFontScale),
    '<sup>': ('עילי', kHtmlSmallerFontScale),
  };

  String htmlFor(String tag, String needle) {
    final name = tag.substring(1, tag.length - 1);
    return 'בסיס <$name>$needle</$name>';
  }

  group('יחס הגדלים זהה בשלושת המסלולים', () {
    cases.forEach((tag, expectation) {
      final (needle, scale) = expectation;
      testWidgets('$tag — מהיר, HtmlWidget וקריאה רציפה', (tester) async {
        final html = htmlFor(tag, needle);
        final expected = fontSize * scale;

        final fastPath = await sizeInWidget(tester, html, needle);
        final htmlWidget = await sizeInWidget(
          tester,
          html + forceHtmlWidget,
          needle,
        );
        final continuous = sizeInContinuous(html, needle);

        expect(fastPath, closeTo(expected, 0.001), reason: 'מסלול מהיר');
        expect(htmlWidget, closeTo(expected, 0.001), reason: 'HtmlWidget');
        expect(continuous, closeTo(expected, 0.001), reason: 'קריאה רציפה');
      });
    });

    testWidgets('סוגריים מקוננים — הקטנה מצטברת זהה בכל המסלולים', (
      tester,
    ) async {
      const html = 'בסיס <small><small>כפול</small></small>';
      final expected = fontSize * kHtmlSmallerFontScale * kHtmlSmallerFontScale;

      expect(
        await sizeInWidget(tester, html, 'כפול'),
        closeTo(expected, 0.001),
        reason: 'מסלול מהיר',
      );
      expect(
        await sizeInWidget(tester, html + forceHtmlWidget, 'כפול'),
        closeTo(expected, 0.001),
        reason: 'HtmlWidget',
      );
      expect(
        sizeInContinuous(html, 'כפול'),
        closeTo(expected, 0.001),
        reason: 'קריאה רציפה',
      );
    });

    testWidgets('שורה עם סוגריים — אותו גודל עם קישור ובלעדיו', (tester) async {
      // התרחיש שהמשתמש רואה: שתי שורות שכנות, אחת עם קישור ואחת בלי, נופלות
      // למסלולים שונים — הסוגריים חייבים להיראות זהה בשתיהן.
      const plain = 'אמר רבי (הגהה) ליעקב';
      const withLink =
          'אמר רבי (הגהה) <a href="otzaria://open/book/1">ליעקב</a>';

      final plainSize = await sizeInWidget(tester, plain, '(הגהה)');
      final linkedSize = await sizeInWidget(tester, withLink, '(הגהה)');

      expect(plainSize, closeTo(fontSize * kHtmlSmallerFontScale, 0.001));
      expect(linkedSize, closeTo(plainSize!, 0.001));
    });
  });

  group('סוגריים מרובעים', () {
    // מרובעים מוקטנים ב-kSquareBracketFontScale; עגולים שבתוכם — כשאר העגולים;
    // ומה שאחרי הסוגר החיצוני — בגודל הבסיס.
    Future<void> expectSizes(
      WidgetTester tester,
      String html,
      Map<String, double> expectations,
    ) async {
      for (final MapEntry(key: needle, value: expected)
          in expectations.entries) {
        expect(
          await sizeInWidget(tester, html, needle),
          closeTo(expected, 0.01),
          reason: 'מסלול מהיר: $needle',
        );
        expect(
          await sizeInWidget(tester, html + forceHtmlWidget, needle),
          closeTo(expected, 0.01),
          reason: 'HtmlWidget: $needle',
        );
        expect(
          sizeInContinuous(html, needle),
          closeTo(expected, 0.01),
          reason: 'קריאה רציפה: $needle',
        );
      }
    }

    testWidgets('קינון: מה שאחרי הסוגר החיצוני אינו מוקטן', (tester) async {
      await expectSizes(tester, 'בסיס [מרובע (עגול [פנימי] עוד) סוף] חוץ', {
        'מרובע': fontSize * kSquareBracketFontScale,
        'סוף': fontSize * kSquareBracketFontScale,
        'פנימי': fontSize * kHtmlSmallerFontScale,
        'חוץ': fontSize,
      });
    });

    testWidgets('תג שחוצה את הסוגר: גם ההמשך מוקטן', (tester) async {
      await expectSizes(tester, '<b>לפני [התחלה</b> המשך] חוץ', {
        'התחלה': fontSize * kSquareBracketFontScale,
        'המשך': fontSize * kSquareBracketFontScale,
        'חוץ': fontSize,
      });
    });

    test('מיקרופדיה תלמודית, שורה 3026: הציון שבתוך המרובעים כשאר הציונים', () {
      const line =
          r'''האומנים שהציבור ממנה אותם, שהפסידו, כגון: נוטע אילנות שקלקל; טבח [שוחט] שניבל; אומן [מקיז דם (שיטה מקובצת בבא מציעא קט א) או מוהל (רש"י שם)<sup class="footnote-marker">547</sup>] שחבל<sup class="footnote-marker">548</sup>; סופר שטעה בשטרות; מלמד תינוקות שפשע בתינוקות ולא לימד, או שלימד בטעות (כל אלה בבבא מציעא קט א). נחלקו הדעות אימתי מותר לסלקם:''';
      final markers = RaisedMarkers.extract(
        TextRendererService.processText(line, settings),
      );
      // תווי הבידוד (LRI/PDI) הם חלק מטקסט הציון.
      RaisedMarker marker(String number) =>
          markers.singleWhere((m) => m.text.contains(number));
      for (final marker in markers) {
        expect(marker.inlineHtml, isNull, reason: marker.text);
      }
      expect(marker('547').scale, marker('548').scale);
    });

    test('הערה מוסתרת אינה סוגרת סוגר גלוי', () {
      final out = TextRendererService.processText(
        'א [ב<sup>1</sup><i class="footnote">הערה ]</i> ג ד',
        settings,
      );
      expect(out, isNot(contains('font-size: 0.9167em')));
      final paired = TextRendererService.processText(
        'א [ב<sup>1</sup><i class="footnote">הערה</i> ג] ד',
        settings,
      );
      expect(paired, contains('<span style="font-size: 0.9167em"> ג]</span>'));
    });
  });

  group('נטייה', () {
    testWidgets('sup חשוף אינו נוטה באף מסלול', (tester) async {
      const html = 'בסיס <sup>עילי</sup>';

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SmartTextWidget(
              text: html + forceHtmlWidget,
              settings: settings,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        _findWidgetStyle(tester, 'עילי')!.fontStyle ?? FontStyle.normal,
        FontStyle.normal,
        reason: 'HtmlWidget',
      );

      final spans = buildInlineHtmlSpans(
        TextRendererService.processText(html, settings),
        base,
      );
      expect(
        _findStyle(spans, 'עילי', base)!.fontStyle ?? FontStyle.normal,
        FontStyle.normal,
        reason: 'קריאה רציפה',
      );
    });
  });
}

TextStyle? _findStyle(List<InlineSpan> spans, String needle, TextStyle base) {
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

  for (final span in spans) {
    visit(span, base);
    if (found != null) break;
  }
  return found;
}

TextStyle? _findWidgetStyle(WidgetTester tester, String needle) {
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
