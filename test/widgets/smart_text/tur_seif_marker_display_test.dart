import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/view/widgets/continuous_reading_paragraph.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/simple_inline_html.dart'
    show kHtmlLargerFontScale;
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';

import 'inline_parity_harness.dart';

// בטור, קישורי השו"ע הם תג הסעיף של גנרטור הספרייה,
// <b data-otzaria-tur-seif="true">[סעיף א]</b>. לבקשת Bshlomecha (#7669, 19.12)
// מוצגת רק האות, מודגשת ומעט גדולה, בלי "סעיף" ובלי סוגריים — גם כשהיא קישור.
// הטקסט עצמו אינו משתנה: העתקה, בחירה, חיפוש ועוגנים נשענים עליו.
String _seif(String inner, {int ref = 0}) =>
    '<b data-otzaria-tur-seif="true">[<a class="link-anchor-range" '
    'href="otzaria://anchor?ref=13_$ref&range=1">$inner</a>]</b>';

/// הרווח שאחרי "סעיף" אינו נשבר בתצוגה, כדי שלא יימתח ביישור. הוא שקוף
/// ובגודל הטקסט — מעט ריווח נוסף לפני האות (Bshlomecha, 20.12).
const String _gap = '\u00A0';

/// גם הרווח שאחרי התג אינו נשבר: האות והמילה שאחריה יחידה אחת (Bshlomecha,
/// 21.12). בהעתקה שניהם חוזרים לרווח רגיל (withTurSeifSpaces).
const String _glue = '\u00A0';

void main() {
  final theme = ThemeData(
    colorScheme: ColorScheme.fromSeed(seedColor: Colors.brown),
  );

  Future<void> pumpText(WidgetTester tester, String html) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: SmartTextWidget(
            text: html,
            settings: const RenderSettings(
              fontSize: 20,
              fontFamily: 'FrankRuhlCLM',
            ),
            onAnchorTap: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('קריאה רציפה: תג הסעיף מוצג כאות בלבד (#4394)', () {
    const base = TextStyle(fontSize: 20, fontFamily: 'FrankRuhlCLM');
    const settings = RenderSettings(fontSize: 20, fontFamily: 'FrankRuhlCLM');

    List<InlineSpan> spansOf(String html) => buildInlineHtmlSpans(
      TextRendererService.processText(html, settings),
      base,
      onTapUrl: (_) async => true,
      linkStyle: const TextStyle(color: Color(0xFF805610)),
    );

    test('האות מודגשת וגדולה; "[", "סעיף " ו-"]" זעירים ושקופים', () {
      final spans = spansOf('לפני ${_seif('סעיף א')} אחרי');
      final letter = _spanStyle(spans, 'א', base)!;
      expect(letter.fontWeight, FontWeight.bold);
      expect(letter.fontSize, greaterThan(base.fontSize!));
      expect(letter.color?.a, isNot(0));
      for (final hidden in ['[', 'סעיף', ']']) {
        final style = _spanStyle(spans, hidden, base)!;
        expect(style.color?.a, 0, reason: hidden);
        expect(style.fontSize, lessThan(1), reason: hidden);
      }
      final gap = _spanStyle(spans, _gap, base)!;
      expect(gap.color?.a, 0);
      // בגודל הטקסט: גודל האות חלקי הגדלת האות.
      expect(
        gap.fontSize,
        closeTo(letter.fontSize! / kHtmlLargerFontScale, 0.01),
      );
      expect(
        spans.map((span) => span.toPlainText()).join(),
        'לפני [סעיף$_gap'
        'א]$_glue'
        'אחרי',
      );
    });
  });

  group('תג הסעיף בטור מוצג כאות בלבד (#4394)', () {
    testWidgets('"[סעיף א]": רק האות נראית, מודגשת וגדולה, בצבע הקישור', (
      tester,
    ) async {
      await pumpText(tester, 'לפני ${_seif('סעיף א')} אחרי');

      final around = _styleOf(tester, 'לפני')!;
      final letter = _styleOf(tester, 'א', exact: true)!;
      expect(letter.fontWeight, FontWeight.bold);
      expect(letter.fontSize, greaterThan(around.fontSize!));
      expect(letter.color, theme.colorScheme.primary);

      for (final hidden in ['[', 'סעיף', ']']) {
        final style = _styleOf(tester, hidden, exact: true)!;
        expect(style.color?.a, 0, reason: hidden);
        expect(style.fontSize, lessThan(1), reason: hidden);
      }
      final gap = _styleOf(tester, _gap, exact: true)!;
      expect(gap.color?.a, 0);
      expect(
        gap.fontSize,
        closeTo(letter.fontSize! / kHtmlLargerFontScale, 0.01),
      );
      // הטקסט של השורה כמו שהוא בספר; רק הרווח המוסתר והרווח שאחרי התג אינם
      // נשברים (בהעתקה הם חוזרים לרווח רגיל — tur_seif_justified_gap_test).
      expect(
        _plainText(tester),
        'לפני [סעיף$_gap'
        'א]$_glue'
        'אחרי',
      );
    });

    testWidgets('"[סעיפים ט, י]": האותיות והפסיק נראים, המילה והסוגריים לא', (
      tester,
    ) async {
      await pumpText(tester, '${_seif('סעיפים ט, י')} גוף');

      for (final shown in ['ט, י']) {
        final style = _styleOf(tester, shown, exact: true)!;
        expect(style.fontWeight, FontWeight.bold, reason: shown);
        expect(style.color?.a, isNot(0), reason: shown);
      }
      // התג פותח את השורה: אין מימין לאות דבר, ולכן אין רווח נוסף — הרווח
      // שאחרי "סעיפים" זעיר ושקוף כשאר החלק המוסתר.
      for (final hidden in ['[', 'סעיפים$_gap', ']']) {
        final style = _styleOf(tester, hidden, exact: true)!;
        expect(style.color?.a, 0, reason: hidden);
        expect(style.fontSize, lessThan(1), reason: hidden);
      }
      expect(
        _plainText(tester),
        '[סעיפים$_gap'
        'ט, י]$_glue'
        'גוף',
      );
    });

    testWidgets('תג בלי קישור (העוגנים כבויים) מוצג באותה צורה', (
      tester,
    ) async {
      await pumpText(
        tester,
        'לפני <b data-otzaria-tur-seif="true">[סעיף ב]</b> אחרי',
      );
      expect(_styleOf(tester, 'ב', exact: true)!.fontWeight, FontWeight.bold);
      expect(_styleOf(tester, 'סעיף', exact: true)!.color?.a, 0);
      expect(
        _plainText(tester),
        'לפני [סעיף$_gap'
        'ב]$_glue'
        'אחרי',
      );
    });

    testWidgets('שני מסלולי הרינדור (ספאנים ו-HtmlWidget) זהים', (
      tester,
    ) async {
      await expectInlineParity(
        tester,
        'טקסט ${_seif('סעיף א')} המשך ${_seif('סעיפים ג, ד', ref: 1)} סוף',
      );
    });

    testWidgets('<b> רגיל אינו משתנה', (tester) async {
      await pumpText(tester, 'לפני <b>[סעיף א]</b> אחרי');
      expect(_styleOf(tester, '[סעיף א]', exact: true)!.color?.a, isNot(0));
    });
  });
}

String _plainText(WidgetTester tester) => tester
    .widgetList<RichText>(find.byType(RichText))
    .map((richText) => richText.text.toPlainText())
    .join();

/// ה-[TextStyle] האפקטיבי של הספאן שהטקסט שלו מכיל [needle] (או שווה לו).
TextStyle? _styleOf(WidgetTester tester, String needle, {bool exact = false}) {
  TextStyle? found;

  void visit(InlineSpan span, TextStyle inherited) {
    if (found != null || span is! TextSpan) return;
    final style = span.style == null ? inherited : inherited.merge(span.style);
    final text = span.text;
    if (text != null && (exact ? text == needle : text.contains(needle))) {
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

TextStyle? _spanStyle(List<InlineSpan> spans, String needle, TextStyle base) {
  TextStyle? found;
  void visit(InlineSpan span, TextStyle inherited) {
    if (found != null || span is! TextSpan) return;
    final style = span.style == null ? inherited : inherited.merge(span.style);
    if (span.text == needle) {
      found = style;
      return;
    }
    for (final child in span.children ?? const <InlineSpan>[]) {
      visit(child, style);
    }
  }

  for (final span in spans) {
    visit(span, base);
  }
  return found;
}
