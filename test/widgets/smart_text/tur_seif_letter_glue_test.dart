import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/utils/inline_section_markers.dart';
import 'package:otzaria/text_book/view/widgets/continuous_reading_paragraph.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/selection_fill_text.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';

// #4394, Bshlomecha על #7669 (21.12 23:39Z): "אם הכוונה שאות הסעיף לבד עולה
// לשורה הקודמת, ומוצבת בסוף השורה — זה גרוע מאוד מאוד! כל המשמעות שלה זה
// ביחס למה שנכתב אחריה!!"
//
// אות הסעיף והמילה שאחריה הן יחידה אחת: בשום רוחב אין שבירת שורה ביניהן.
// נבדק בכל רוחב 300–1200 (צעד 1px), בתצוגה הרגילה ובקריאה הרציפה (מיושרת
// לשני הצדדים), ובאותן פסקאות של סבב ז (tur_seif_gap_layout_qa_test).

const double _fontSize = 25;
const String _font = 'FrankRuhlCLM';
const RenderSettings _settings = RenderSettings(
  fontSize: _fontSize,
  fontFamily: _font,
);
const TextStyle _base = TextStyle(
  fontSize: _fontSize,
  fontFamily: _font,
  letterSpacing: 0.25,
  height: 1.5,
);

String _seif(String inner) =>
    '<b data-otzaria-tur-seif="true">[<a class="link-anchor-range" '
    'href="otzaria://anchor?ref=13_0&range=1">$inner</a>]</b>';

const String _before =
    'אחת שתים שלש ארבע חמש שש שבע שמונה תשע עשר אחת עשרה שתים עשרה ומה '
    'טוב ומה נעים ומה יפה ומה מתוק ומה נאה ובלבד שיכוין לבו בתחנוניו כי '
    'וטוב למי שמקדים שיכוין לשעות לכן';
const String _after =
    'צריך האדם להתגבר כארי לעמוד בבקר לעבודת בוראו שיהא הוא מעורר '
    'השחר ומה טוב ומה נעים';

/// הפסקאות: התג של סבב ז, ושני תגים שאחריהם מילה קצרה וארוכה.
final Map<String, String> _paragraphs = {
  'תג אחד': '$_before ${_seif('סעיף א')} $_after',
  'שני תגים':
      '$_before ${_seif('סעיף א')} צריך האדם להתגבר כארי לעמוד '
      'בבקר לעבודת בוראו ${_seif('סעיף ב')} ולהתחנן לפניו ולשבח את שמו '
      'ולהודות לו על כל הטובות',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final loader = FontLoader(_font)
      ..addFont(rootBundle.load(AppFonts.fontPaths[_font]!));
    await loader.load();
  });

  Widget frame(double width, Widget child) => MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.topRight,
        child: SelectionArea(
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: SizedBox(width: width, child: child),
          ),
        ),
      ),
    ),
  );

  RenderParagraph paragraphWith(WidgetTester tester, String word) => tester
      .renderObjectList<RenderParagraph>(
        find.byWidgetPredicate((widget) => widget is RichText),
      )
      .firstWhere((p) => p.text.toPlainText().contains(word));

  List<InlineSpan> continuousSpans(String html) => buildInlineHtmlSpans(
    TextRendererService.processText(html, _settings),
    _base,
    onTapUrl: (_) async => true,
    linkStyle: const TextStyle(color: Color(0xFF805610)),
  );

  /// לכל אות סעיף בפסקה: האם המילה שאחריה בשורה אחרת.
  List<bool> letterSeparatedFromNextWord(RenderParagraph p) {
    final text = p.text.toPlainText();
    final result = <bool>[];
    double top(int offset) => p
        .getBoxesForSelection(
          TextSelection(baseOffset: offset, extentOffset: offset + 1),
        )
        .first
        .top;
    for (final match in RegExp('סעיף').allMatches(text)) {
      var letter = match.end;
      while (!RegExp('[א-ת]').hasMatch(text[letter])) {
        letter++;
      }
      var next = text.indexOf(']', letter) + 1;
      while (!RegExp('[א-ת]').hasMatch(text[next])) {
        next++;
      }
      result.add(top(next) > top(letter) + 1);
    }
    return result;
  }

  for (final continuous in [false, true]) {
    for (final entry in _paragraphs.entries) {
      final label =
          '${entry.key}, ${continuous ? 'קריאה רציפה' : 'תצוגה רגילה'}';
      testWidgets('$label: בכל רוחב 300–1200 האות באותה שורה עם המילה '
          'שאחריה', (tester) async {
        final separated = <double>[];
        var tags = 0;
        for (var width = 300.0; width <= 1200; width += 1) {
          await tester.pumpWidget(
            frame(
              width,
              continuous
                  ? SelectionFillText.rich(
                      TextSpan(
                        style: _base,
                        children: continuousSpans(entry.value),
                      ),
                      textAlign: TextAlign.justify,
                    )
                  : SmartTextWidget(
                      text: entry.value,
                      settings: _settings,
                      onAnchorTap: (_) {},
                    ),
            ),
          );
          final states = letterSeparatedFromNextWord(
            paragraphWith(tester, 'לכן'),
          );
          tags = states.length;
          if (states.any((s) => s)) separated.add(width);
        }
        expect(tags, entry.key == 'תג אחד' ? 1 : 2);
        expect(
          separated,
          isEmpty,
          reason:
              '$label: ב-${separated.length} רוחבים האות בסוף שורה והמילה '
              'שאחריה בשורה הבאה: ${separated.take(20).join(', ')}',
        );
      });
    }
  }

  group('הטקסט', () {
    test('הרווח שאחרי התג אינו נשבר (U+00A0); שאר הטקסט כפי שהיה', () {
      final html = 'לכן ${_seif('סעיף א')} צריך האדם';
      final marked = markTurSeifTags(html);
      expect(marked, endsWith('</b>\u00A0צריך האדם'));
      String visible(String s) =>
          s.replaceAll(RegExp(r'<[^>]*>'), '').replaceAll('\u00A0', ' ');
      expect(visible(marked), visible(html));
    });

    test('בהעתקה שני הרווחים של התג חוזרים לרווח רגיל, כמו בספר', () {
      expect(
        withTurSeifSpaces('לכן [סעיף\u00A0א]\u00A0צריך'),
        'לכן [סעיף א] צריך',
      );
      expect(
        withTurSeifSpaces('[סעיפים\u00A0ג-ד]\u00A0צריך'),
        '[סעיפים ג-ד] צריך',
      );
      expect(
        withTurSeifSpaces('[סעיפים\u00A0ט, י]\u00A0סוף'),
        '[סעיפים ט, י] סוף',
      );
      // U+00A0 אחרי "]" שאינו תג סעיף נשאר כפי שהוא.
      expect(withTurSeifSpaces('[א]\u00A0צריך'), '[א]\u00A0צריך');
    });
  });
}
