import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/view/selection/selected_text_copy.dart';
import 'package:otzaria/text_book/view/widgets/continuous_reading_paragraph.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';

// #4394, Bshlomecha על #7669 (20.12): בטור, תג הסעיף מוצג כאות בלבד, ו"[",
// "סעיף" ו-"]" זעירים ושקופים. ביישור לשני הצדדים כל רווח שאפשר לשבור בו
// נמתח באותה מידה, ולכן הרווח שאחרי "סעיף" אינו נשבר (U+00A0). Bshlomecha
// ביקש בכל זאת מעט יותר ריווח לפני האות — "כמעט התחלה של סעיף חדש" — ורק
// בלי לשבור את השוליים כשהאות פותחת שורה (tur_seif_line_start_gap_test).
// לכן הרווח הזה שקוף ובגודל הטקסט: הוא אינו נמתח, ומוסיף רווח טבעי לפני האות.
//
// המדידה בגופן הקריאה FrankRuhlCLM בגודל 25, בשורה הראשונה (המתוחה) של פסקה
// מיושרת לשני הצדדים: הרווח שלפני האות מול רווח רגיל בין שתי מילים באותה שורה.

const double _fontSize = 25;
const String _font = 'FrankRuhlCLM';
const double _width = 520;

String _seif(String inner) =>
    '<b data-otzaria-tur-seif="true">[<a class="link-anchor-range" '
    'href="otzaria://anchor?ref=13_0&range=1">$inner</a>]</b>';

// "לכן" — המילה שלפני התג; "שתים שלש" — שתי מילים רגילות באותה שורה.
final String _midParagraph =
    'אחת שתים שלש ארבע לכן ${_seif('סעיף א')} צריך האדם להתגבר כארי '
    'לעמוד בבקר לעבודת בוראו שיהא הוא מעורר השחר ומה טוב ומה נעים ומה '
    'יפה ומה מתוק ומה נאה ומה טוב לעמוד בבקר לעבודת בוראו ולהתחנן לפניו '
    'ולשבח את שמו ולהודות לו על כל הטובות';

/// הרווח האופקי שבין [right] ל-[left] (RTL: [right] קודם בטקסט).
double _gap(
  List<TextBox> Function(TextSelection) boxesOf,
  TextRange right,
  TextRange left,
) {
  final r = boxesOf(
    TextSelection(baseOffset: right.start, extentOffset: right.end),
  );
  final l = boxesOf(
    TextSelection(baseOffset: left.start, extentOffset: left.end),
  );
  final rightEdgeOfLeft = l.map((b) => b.right).reduce((a, b) => a > b ? a : b);
  final leftEdgeOfRight = r.map((b) => b.left).reduce((a, b) => a < b ? a : b);
  return leftEdgeOfRight - rightEdgeOfLeft;
}

TextRange _word(String text, String word, [int from = 0]) {
  final start = text.indexOf(word, from);
  expect(start, greaterThanOrEqualTo(0), reason: '"$word" ב-"$text"');
  return TextRange(start: start, end: start + word.length);
}

/// הרווח שלפני אות הסעיף, מול רווח רגיל בשורה, ושני הצדדים של האות.
({double beforeLetter, double afterLetter, double wordGap}) _measure(
  String text,
  List<TextBox> Function(TextSelection) boxesOf,
) {
  final previous = _word(text, 'לכן');
  final seif = text.indexOf('סעיף', previous.end);
  final letter = _word(text, 'א', seif + 'סעיף'.length);
  final next = _word(text, 'צריך', letter.end);
  final top = boxesOf(
    TextSelection(baseOffset: previous.start, extentOffset: previous.end),
  ).first.top;
  final nextTop = boxesOf(
    TextSelection(baseOffset: next.start, extentOffset: next.end),
  ).first.top;
  expect(nextTop, top, reason: 'התג והמילים סביבו באותה שורה');
  return (
    beforeLetter: _gap(boxesOf, previous, letter),
    afterLetter: _gap(boxesOf, letter, next),
    wordGap: _gap(boxesOf, _word(text, 'שתים'), _word(text, 'שלש')),
  );
}

/// באמצע שורה: לפני האות מעט יותר ריווח מבין שתי מילים — הרווח המתוח
/// ועוד רווח טבעי שאינו נמתח (#4394, Bshlomecha 20.12: "דוקא ראיתי טעם בכך
/// שיש מעט יותר ריווח לפני"). אחרי האות — רווח טבעי שאינו נשבר ולכן אינו
/// נמתח: האות צמודה מעט יותר למילה שאחריה, ואינה נפרדת ממנה בשבירת שורה
/// (Bshlomecha 21.12: "כל המשמעות שלה זה ביחס למה שנכתב אחריה").
void _expectWiderGapBefore(
  ({double beforeLetter, double afterLetter, double wordGap}) gaps,
  String label,
) {
  final reason =
      '$label: לפני האות ${gaps.beforeLetter.toStringAsFixed(2)}px, '
      'אחריה ${gaps.afterLetter.toStringAsFixed(2)}px, '
      'רווח רגיל ${gaps.wordGap.toStringAsFixed(2)}px';
  // השורה אכן מתוחה: רווח רגיל רחב בהרבה מרווח טבעי (כ-6px בגודל 25).
  expect(gaps.wordGap, greaterThan(9), reason: reason);
  // רווח טבעי של הגופן בגודל 25 הוא כ-7px; התווים המוסתרים מוסיפים כ-1px.
  expect(
    gaps.beforeLetter,
    greaterThan(gaps.wordGap + _fontSize * 0.2),
    reason: reason,
  );
  expect(
    gaps.beforeLetter,
    lessThan(gaps.wordGap + _fontSize * 0.45),
    reason: reason,
  );
  // רווח טבעי של הגופן (כ-7px בגודל 25): קטן מהרווח המתוח ואינו נצמד.
  expect(gaps.afterLetter, greaterThan(_fontSize * 0.2), reason: reason);
  expect(gaps.afterLetter, lessThan(gaps.wordGap - 1), reason: reason);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final loader = FontLoader(_font)
      ..addFont(rootBundle.load(AppFonts.fontPaths[_font]!));
    await loader.load();
  });

  const settings = RenderSettings(fontSize: _fontSize, fontFamily: _font);

  testWidgets('תצוגה רגילה (HTML): באמצע שורה לפני האות מעט יותר ריווח', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: SizedBox(
              width: _width,
              child: SmartTextWidget(
                text: _midParagraph,
                settings: settings,
                onAnchorTap: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final paragraph = tester
        .renderObjectList<RenderParagraph>(find.byType(RichText))
        .firstWhere((p) => p.text.toPlainText().contains('לכן'));
    expect(paragraph.textAlign, TextAlign.justify);
    final text = paragraph.text.toPlainText();
    _expectWiderGapBefore(
      _measure(text, paragraph.getBoxesForSelection),
      'תצוגה רגילה',
    );
  });

  test('קריאה רציפה: באמצע שורה לפני האות מעט יותר ריווח', () {
    const base = TextStyle(fontSize: _fontSize, fontFamily: _font);
    final spans = buildInlineHtmlSpans(
      TextRendererService.processText(_midParagraph, settings),
      base,
      onTapUrl: (_) async => true,
      linkStyle: const TextStyle(color: Color(0xFF805610)),
    );
    final painter = TextPainter(
      text: TextSpan(style: base, children: spans),
      textDirection: TextDirection.rtl,
      textAlign: TextAlign.justify,
    )..layout(maxWidth: _width);
    addTearDown(painter.dispose);
    final text = painter.text!.toPlainText();
    _expectWiderGapBefore(
      _measure(text, painter.getBoxesForSelection),
      'קריאה רציפה',
    );
  });

  test('העתקה: הרווח שאינו נשבר בתצוגה חוזר לרווח רגיל, כמו בספר', () async {
    const line =
        'לכן <b data-otzaria-tur-seif="true">[סעיף א]</b> צריך '
        '<b data-otzaria-tur-seif="true">[סעיפים ט, י]</b> סוף';
    // הטקסט שנבחר על המסך, כפי שהוא מוצג.
    const shown = 'לכן [סעיף\u00A0א]\u00A0צריך [סעיפים\u00A0ט, י]\u00A0סוף';
    final copy = await buildSelectedTextCopy(
      plainText: shown,
      selectedIndex: 0,
      sourceContent: const [line],
      textBookState: null,
      settingsState: SettingsState.initial(),
    );
    expect(copy!.plainText, 'לכן [סעיף א] צריך [סעיפים ט, י] סוף');
    expect(copy.plainText, isNot(contains('\u00A0')));
    expect(copy.htmlText, line);
  });
}
