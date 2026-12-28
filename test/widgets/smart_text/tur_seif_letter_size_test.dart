import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/view/widgets/continuous_reading_paragraph.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/widgets/smart_text/exact_line_height.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';

// #4394, Bshlomecha על #7669 (22.12 09:14Z): "האות אמנם מודגשת אבל אינה גדולה
// משאר הכתב ... מאידך יש להיזהר לא להגדיל יתר על המידה. ... גם האות הזו צריכה
// להיות בעיצוב קבוע ולא תלויה בבחירת הגופן של המשתמש".
//
// אות הסעיף: גופן קבוע (FrankRuhlCLM מודגש, הכתב המרובע של הציונים) בכל גופן
// קריאה, בגודל 1.3 מהטקסט. עד עכשיו 1.2 (מדרגת <big>), וההקטנה של הסוגריים
// המרובעים (#7853, פי 11/12) הורידה אותה בפועל ל-1.1. גובה השורה שיש בה אות
// אינו משתנה: המרחק בין קווי הבסיס של כל השורות שווה.

const double _letterScale = 1.3;
const double _fontSize = 25;
const List<String> _userFonts = ['FrankRuhlCLM', 'TaameyDavidCLM', 'KeterYG'];

String _seif(String inner) =>
    '<b data-otzaria-tur-seif="true">[<a class="link-anchor-range" '
    'href="otzaria://anchor?ref=13_0&range=1">$inner</a>]</b>';

const String _words =
    'אחת שתים שלש ארבע חמש שש שבע שמונה תשע עשר ומה טוב ומה נעים ומה יפה '
    'ומה מתוק ומה נאה ובלבד שיכוין לבו בתחנוניו כי טוב למי שמקדים';

String _paragraph() =>
    '$_words ${_seif('סעיף א')} צריך האדם להתגבר כארי $_words '
    '${_seif('סעיפים ט, י')} ולהודות $_words ${_seif('סעיף ב')} סוף';

RenderSettings _settings(String font, [double height = 1.5]) =>
    RenderSettings(fontSize: _fontSize, fontFamily: font, lineHeight: height);

TextStyle _base(String font, [double height = 1.5]) => TextStyle(
  fontSize: _fontSize,
  fontFamily: font,
  letterSpacing: 0.25,
  height: height,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final font in _userFonts) {
      final loader = FontLoader(font)
        ..addFont(rootBundle.load(AppFonts.fontPaths[font]!));
      final bold = AppFonts.boldFontPaths[font];
      if (bold != null) loader.addFont(rootBundle.load(bold));
      await loader.load();
    }
  });

  List<InlineSpan> continuousSpans(
    String html,
    String font, [
    double height = 1.5,
  ]) => buildInlineHtmlSpans(
    TextRendererService.processText(html, _settings(font, height)),
    _base(font, height),
    onTapUrl: (_) async => true,
    linkStyle: const TextStyle(color: Color(0xFF805610)),
  );

  Widget frame(Widget child) => MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.topRight,
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: SizedBox(width: 420, child: child),
        ),
      ),
    ),
  );

  Widget smartText(String html, String font, [double height = 1.5]) =>
      SmartTextWidget(
        text: html,
        settings: _settings(font, height),
        onAnchorTap: (_) {},
      );

  Widget continuous(String html, String font, [double height = 1.5]) {
    final span = TextSpan(
      style: _base(font, height),
      children: continuousSpans(html, font, height),
    );
    return RichText(
      text: span,
      textAlign: TextAlign.justify,
      strutStyle: exactLineHeightStrut(_base(font, height), span),
    );
  }

  /// ה-[TextStyle] האפקטיבי של הספאן שהטקסט שלו שווה ל-[needle].
  TextStyle? styleOf(InlineSpan root, String needle, TextStyle inherited) {
    if (root is! TextSpan) return null;
    final style = root.style == null ? inherited : inherited.merge(root.style);
    if (root.text == needle) return style;
    for (final child in root.children ?? const <InlineSpan>[]) {
      final found = styleOf(child, needle, style);
      if (found != null) return found;
    }
    return null;
  }

  RenderParagraph paragraph(WidgetTester tester) => tester
      .renderObjectList<RenderParagraph>(find.byType(RichText))
      .firstWhere((p) => p.text.toPlainText().contains('סעיף'));

  for (final font in _userFonts) {
    for (final isContinuous in [false, true]) {
      final view = isContinuous ? 'קריאה רציפה' : 'תצוגה רגילה';
      testWidgets('$view, גופן $font: האות בגופן הקבוע, מודגשת, פי '
          '$_letterScale; הרווח שלפניה בגודל הטקסט', (tester) async {
        final html = 'לפני ${_seif('סעיף א')} אחרי';
        await tester.pumpWidget(
          frame(isContinuous ? continuous(html, font) : smartText(html, font)),
        );
        await tester.pumpAndSettle();
        final root = paragraph(tester).text;
        final around =
            styleOf(root, 'לפני ', const TextStyle()) ??
            styleOf(root, 'לפני', const TextStyle())!;
        final letter = styleOf(root, 'א', const TextStyle())!;
        expect(around.fontFamily, font);
        expect(letter.fontFamily, 'FrankRuhlCLM');
        expect(letter.fontWeight, FontWeight.bold);
        expect(letter.fontSize, closeTo(_fontSize * _letterScale, 0.01));
        final gap = styleOf(root, '\u00A0', const TextStyle())!;
        expect(gap.fontSize, closeTo(_fontSize, 0.01));
      });

      // גם במרווח שורות צפוף (ההגדרה יורדת עד 1.0): אות אחת אינה צריכה
      // שורה גבוהה יותר.
      for (final height in [1.0, 1.2, 1.5]) {
        testWidgets('$view, גופן $font, מרווח $height: שורה שיש בה אות סעיף '
            'אינה גבוהה משאר השורות', (tester) async {
          await tester.pumpWidget(
            frame(
              isContinuous
                  ? continuous(_paragraph(), font, height)
                  : smartText(_paragraph(), font, height),
            ),
          );
          await tester.pumpAndSettle();
          final rich = tester
              .widgetList<RichText>(find.byType(RichText))
              .firstWhere((r) => r.text.toPlainText().contains('סעיף'));
          final width = paragraph(tester).size.width;
          final painter = TextPainter(
            text: rich.text,
            textDirection: TextDirection.rtl,
            textAlign: rich.textAlign,
            strutStyle: rich.strutStyle,
            textScaler: rich.textScaler,
          )..layout(maxWidth: width);
          addTearDown(painter.dispose);
          final text = rich.text.toPlainText();
          final lines = painter.computeLineMetrics();
          expect(lines.length, greaterThan(4));
          int lineOf(int offset) {
            final box = painter
                .getBoxesForSelection(
                  TextSelection(baseOffset: offset, extentOffset: offset + 1),
                )
                .first;
            final y = (box.top + box.bottom) / 2;
            return lines.indexWhere(
              (l) => y >= l.baseline - l.ascent && y <= l.baseline + l.descent,
            );
          }

          final withLetter = {
            for (final m in RegExp('סעיף').allMatches(text)) lineOf(m.end + 1),
          };
          expect(withLetter, isNot(contains(-1)));
          expect(withLetter.length, greaterThan(1));
          // LineMetrics.height מדווח את גובה הריצות גם כשה-strut מקבע את השורה,
          // ולכן נמדד המרחק בין קווי הבסיס.
          final spacing = [
            for (var i = 1; i < lines.length; i++)
              (lines[i].baseline - lines[i - 1].baseline).toStringAsFixed(2),
          ];
          expect(
            spacing.toSet().length,
            1,
            reason: 'מרחקי קווי הבסיס: $spacing, שורות עם אות: $withLetter',
          );
        });
      }
    }
  }
}
