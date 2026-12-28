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
import 'package:otzaria/widgets/smart_text/tur_seif_gap_fit.dart';

// #4394, Bshlomecha על #7669 (20.12): "הבעיה היחידה היתה שכאשר זה בתחילת
// שורה — זה גורם שהיישור של השוליים נאבד ... האם יש דרך להגדיר ריווח שונה
// כשהוא בתחילת שורה [כאילו ריווח שקוף, שהוא מתייחס רק לאות שנמצאת בפועל
// מימין לו]?"
//
// באמצע שורה יש לפני אות הסעיף רווח טבעי נוסף (tur_seif_justified_gap_test).
// כשהאות פותחת שורה — בשבירת שורה, בתחילת פסקה או אחרי <br> — אין מימין
// לה דבר, ולכן הרווח הנוסף זעיר כשאר התווים המוסתרים: האות עומדת בשוליים
// כמו תחילת כל שורה אחרת, והשורה שלפניה מסתיימת בשוליים. בשבירת שורה
// ההחלטה נעשית בפריסה עצמה (tur_seif_gap_fit.dart), בכל רוחב.

const double _fontSize = 25;
const String _font = 'FrankRuhlCLM';
const RenderSettings _settings = RenderSettings(
  fontSize: _fontSize,
  fontFamily: _font,
);
// כמו בקורא: Material נותן לטקסט letterSpacing 0.25, וההגדרות גובה שורה 1.5.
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
final String _paragraph = '$_before ${_seif('סעיף א')} $_after';

typedef _Boxes = List<TextBox> Function(TextSelection selection);

Rect _box(_Boxes boxesOf, int start, int end) => boxesOf(
  TextSelection(baseOffset: start, extentOffset: end),
).first.toRect();

/// אות הסעיף, המילה שלפני התג ("לכן") והמילה שלפניה ("לשעות").
({bool letterOpensLine, double letterRight, double previousLineEnd}) _wrapOf(
  String text,
  _Boxes boxesOf,
) {
  final previous = text.indexOf('לכן');
  final letter = text.indexOf('א', text.indexOf('סעיף') + 'סעיף'.length);
  final letterBox = _box(boxesOf, letter, letter + 1);
  final previousBox = _box(boxesOf, previous, previous + 'לכן'.length);
  return (
    letterOpensLine: letterBox.top > previousBox.top + 1,
    letterRight: letterBox.right,
    previousLineEnd: previousBox.left,
  );
}

// רוחב "[" ו"סעיף" הזעירים (0.01em כל אחד, עם ריווח האותיות); רווח טבעי
// נוסף — כ-7px.
const double _hiddenGlyphs = 2.5;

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
        // הקורא: ימין-לשמאל ובתוך אזור בחירה.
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

  /// מוצא רוחב שבו האות פותחת שורה ובודק שם את השוליים משני הצדדים.
  Future<int> expectFlushWhereLetterOpensLine(
    WidgetTester tester,
    Widget Function(double width) build,
    String label,
  ) async {
    var found = 0;
    for (var width = 340.0; width <= 700 && found < 3; width += 1) {
      await tester.pumpWidget(build(width));
      final paragraph = paragraphWith(tester, 'לכן');
      final text = paragraph.text.toPlainText();
      final wrap = _wrapOf(text, paragraph.getBoxesForSelection);
      if (!wrap.letterOpensLine) continue;
      found++;
      final reason =
          '$label ברוחב $width: האות ב-${wrap.letterRight.toStringAsFixed(2)}, '
          'סוף השורה שלפני ב-${wrap.previousLineEnd.toStringAsFixed(2)}';
      expect(paragraph.textAlign, TextAlign.justify);
      // תחילת השורה של האות בשוליים הימניים (לפני התיקון: עוד כ-7px).
      expect(
        wrap.letterRight,
        inInclusiveRange(width - _hiddenGlyphs, width + 0.5),
        reason: reason,
      );
      // השורה שלפני מסתיימת בשוליים השמאליים.
      expect(wrap.previousLineEnd, closeTo(0, 0.5), reason: reason);
      // ובטקסט שבפריסה הרווח של התג הזה הוא הזעיר.
      final gap = turSeifGapOffsets(text).single;
      expect(isWideTurSeifGap(paragraph.text, gap), isFalse, reason: reason);
    }
    return found;
  }

  testWidgets('תצוגה רגילה (HTML): אות שפותחת שורה עומדת בשוליים', (
    tester,
  ) async {
    final found = await expectFlushWhereLetterOpensLine(
      tester,
      (width) => frame(
        width,
        SmartTextWidget(
          text: _paragraph,
          settings: _settings,
          onAnchorTap: (_) {},
        ),
      ),
      'תצוגה רגילה',
    );
    expect(found, greaterThan(0), reason: 'נמצא רוחב שבו האות פותחת שורה');
  });

  testWidgets('קריאה רציפה: אות שפותחת שורה עומדת בשוליים', (tester) async {
    final spans = continuousSpans(_paragraph);
    final found = await expectFlushWhereLetterOpensLine(
      tester,
      (width) => frame(
        width,
        SelectionFillText.rich(
          TextSpan(style: _base, children: spans),
          textAlign: TextAlign.justify,
        ),
      ),
      'קריאה רציפה',
    );
    expect(found, greaterThan(0), reason: 'נמצא רוחב שבו האות פותחת שורה');
  });

  testWidgets('כשהאות חוזרת לאמצע השורה (שינוי רוחב) — שוב רווח רחב', (
    tester,
  ) async {
    Widget build(double width) => frame(
      width,
      SmartTextWidget(
        text: _paragraph,
        settings: _settings,
        onAnchorTap: (_) {},
      ),
    );
    double? opening;
    for (var width = 340.0; width <= 700 && opening == null; width += 1) {
      await tester.pumpWidget(build(width));
      final paragraph = paragraphWith(tester, 'לכן');
      final wrap = _wrapOf(
        paragraph.text.toPlainText(),
        paragraph.getBoxesForSelection,
      );
      if (wrap.letterOpensLine) opening = width;
    }
    expect(opening, isNotNull);
    await tester.pumpWidget(build(2000));
    final paragraph = paragraphWith(tester, 'לכן');
    final text = paragraph.text.toPlainText();
    expect(
      _wrapOf(text, paragraph.getBoxesForSelection).letterOpensLine,
      isFalse,
    );
    expect(
      isWideTurSeifGap(paragraph.text, turSeifGapOffsets(text).single),
      isTrue,
    );
  });

  testWidgets('בתחילת פסקה האות עומדת בשוליים', (tester) async {
    for (final html in [
      '${_seif('סעיף א')} $_after $_before',
      '<span> ${_seif('סעיף א')}</span> $_after $_before',
    ]) {
      await tester.pumpWidget(
        frame(
          520,
          SmartTextWidget(
            text: html,
            settings: _settings,
            onAnchorTap: (_) {},
          ),
        ),
      );
      final paragraph = paragraphWith(tester, 'צריך');
      final text = paragraph.text.toPlainText();
      final letter = text.indexOf('א', text.indexOf('סעיף') + 'סעיף'.length);
      expect(
        _box(paragraph.getBoxesForSelection, letter, letter + 1).right,
        inInclusiveRange(520 - _hiddenGlyphs, 520.5),
        reason: html,
      );
    }
  });

  group('markTurSeifTags: בתג שפותח את השורה בספר אין רווח רחב', () {
    int gaps(String html) =>
        kTurSeifGapClass.allMatches(markTurSeifTags(html)).length;

    test('באמצע שורה — רווח רחב', () {
      expect(gaps('לכן ${_seif('סעיף א')} צריך'), 1);
      expect(gaps('לכן <i>x</i> ${_seif('סעיפים ט, י')}'), 1);
    });

    test('בתחילת שורה, אחרי תגים או רווחים בלבד, ואחרי <br> — בלי', () {
      expect(gaps('${_seif('סעיף א')} צריך'), 0);
      expect(gaps(' &nbsp;<span> </span>${_seif('סעיף א')} צריך'), 0);
      expect(gaps('לכן<br>${_seif('סעיף א')} צריך'), 0);
      expect(gaps('לכן<BR/> ${_seif('סעיף א')} צריך'), 0);
      // שני תגים: הראשון פותח את השורה, השני באמצע.
      expect(gaps('${_seif('סעיף א')} צריך ${_seif('סעיף ב')} האדם'), 1);
    });

    test('הטקסט הגלוי זהה; לכל היותר הרווח שאחרי "סעיף" הוא U+00A0', () {
      String visible(String html) => html.replaceAll(RegExp(r'<[^>]*>'), '');
      for (final html in [
        'לכן ${_seif('סעיף א')} צריך',
        '${_seif('סעיפים ט, י')} צריך',
      ]) {
        final shown = visible(markTurSeifTags(html));
        expect(shown.replaceAll('\u00A0', ' '), visible(html));
      }
    });
  });

  test('הקטנת רווח בודד: הטקסט, הקישורים ושאר הרווחים אינם משתנים', () {
    final source = TextSpan(
      style: _base,
      children: continuousSpans(
        'לכן ${_seif('סעיף א')} אמצע ${_seif('סעיף ב')} סוף',
      ),
    );
    final plain = source.toPlainText(includeSemanticsLabels: false);
    final gaps = turSeifGapOffsets(plain);
    expect(gaps, hasLength(2));
    expect(gaps.every((gap) => isWideTurSeifGap(source, gap)), isTrue);

    final shrunk = shrinkTurSeifGap(source, gaps.first);
    expect(shrunk.toPlainText(includeSemanticsLabels: false), plain);
    expect(isWideTurSeifGap(shrunk, gaps.first), isFalse);
    expect(isWideTurSeifGap(shrunk, gaps.last), isTrue);
    expect(effectiveStyleAt(shrunk, gaps.first)!.fontSize, lessThan(1));
    // הקישור של התג נשאר על הרווח ועל האות.
    for (final offset in [gaps.first, gaps.first + 1]) {
      expect(
        shrunk.getSpanForPosition(TextPosition(offset: offset)),
        isA<TextSpan>().having((s) => s.recognizer, 'recognizer', isNotNull),
        reason: '$offset',
      );
    }

    // שתי האותיות באמצע שורה — אין מה להקטין, ואותו אובייקט חוזר.
    final painter = TextPainter(
      textDirection: TextDirection.rtl,
      textAlign: TextAlign.justify,
    );
    addTearDown(painter.dispose);
    final fitted = shrinkTurSeifGapsAtLineStart(
      source,
      plain,
      painter,
      (text) => (painter..text = text).layout(maxWidth: 5000),
    );
    expect(identical(fitted, source), isTrue);
  });
}
