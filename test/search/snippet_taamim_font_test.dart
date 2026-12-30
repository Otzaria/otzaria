import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/utils/snippet_builder.dart';
import 'package:otzaria/theme/app_fonts.dart';

// #8469: גזיר תוצאה עם טעמי המקרא מוצג בגופן שנבחר גם כשאין בו גליפים
// לטעמים. בספר עצמו יש נפילה לגופן ברירת המחדל (AppFonts.taamimSafeStyle,
// #1028); הגזירים של רשימות התוצאות צריכים להתנהג אותו דבר.

// רוביק הוא הגופן המובנה היחיד שאינו ממפה טעמים.
const _noTaamimFont = 'Rubik';
// "בְּרֵאשִׁ֖ית בָּרָ֣א" — ניקוד וטעמים (טפחא, מונח).
const _withTaamim = 'בְּרֵאשִׁ֖ית בָּרָ֣א אֱלֹהִ֑ים';
// אותו טקסט בניקוד בלבד.
const _nikudOnly = 'בְּרֵאשִׁית בָּרָא אֱלֹהִים';

const _defaultStyle = TextStyle(fontFamily: _noTaamimFont, fontSize: 16);
const _highlightStyle = TextStyle(
  fontFamily: _noTaamimFont,
  fontWeight: FontWeight.bold,
);

Set<String?> _families(List<InlineSpan> spans) =>
    spans.whereType<TextSpan>().map((span) => span.style?.fontFamily).toSet();

void main() {
  final fallback = AppFonts.renderFontFamily(AppFonts.defaultFont);

  group('גזיר עם טעמים בגופן שאין בו טעמים נופל לגופן ברירת המחדל', () {
    test('fromHighlightedHtml (תוצאות המנוע, החיפוש הסמנטי)', () {
      final spans = SnippetBuilder.fromHighlightedHtml(
        html: 'בְּרֵאשִׁ֖ית <font color="red">בָּרָ֣א</font> אֱלֹהִ֑ים',
        defaultStyle: _defaultStyle,
        highlightStyle: _highlightStyle,
        markStyle: _defaultStyle.copyWith(backgroundColor: Colors.yellow),
      );
      expect(_families(spans), {fallback});
    });

    test('טעם מקודד כישות HTML מזוהה בתוצאה המוצגת', () {
      final spans = SnippetBuilder.fromHighlightedHtml(
        html: 'ב<mark>ר&#x0596;א</mark>',
        defaultStyle: _defaultStyle,
        highlightStyle: _highlightStyle,
        markStyle: const TextStyle(backgroundColor: Colors.yellow),
      );
      expect(_families(spans), {fallback});
      expect((spans.last as TextSpan).style?.backgroundColor, Colors.yellow);
    });

    test('highlightLiteral (חיפוש חיצוני, חיפוש במפרשים, חיפוש בספר)', () {
      final spans = SnippetBuilder.highlightLiteral(
        plainText: _withTaamim,
        query: 'ברא',
        defaultStyle: _defaultStyle,
        highlightStyle: _highlightStyle,
      );
      expect(spans.length, greaterThan(1));
      expect(_families(spans), {fallback});
    });

    test('spansFromRanges (חיפוש בספר)', () {
      final spans = SnippetBuilder.spansFromRanges(
        plainText: _withTaamim,
        ranges: const [
          [11, 17],
        ],
        defaultStyle: _defaultStyle,
        highlightStyle: _highlightStyle,
      );
      expect(spans.length, greaterThan(1));
      expect(_families(spans), {fallback});
    });

    test('הדגשה בלי גופן משלה מקבלת את גופן הטקסט שלידה', () {
      // בחיפוש בתוך ספר לסגנון ההדגשה אין fontFamily.
      final spans = SnippetBuilder.highlightLiteral(
        plainText: _withTaamim,
        query: 'ברא',
        defaultStyle: _defaultStyle,
        highlightStyle: const TextStyle(fontWeight: FontWeight.bold),
      );
      expect(_families(spans), {fallback});
    });
  });

  group('בלי צורך בנפילה הגופן שנבחר נשמר', () {
    test('טעם בתכונה או בהערת HTML אינו משנה את הגופן', () {
      final spans = SnippetBuilder.fromHighlightedHtml(
        html: '<mark title="ב֖">ברא</mark><!-- א֣ -->',
        defaultStyle: _defaultStyle,
        highlightStyle: _highlightStyle,
      );
      expect(_families(spans), {_noTaamimFont});
    });

    test('ניקוד בלבד בגופן שאין בו טעמים', () {
      final spans = SnippetBuilder.highlightLiteral(
        plainText: _nikudOnly,
        query: 'ברא',
        defaultStyle: _defaultStyle,
        highlightStyle: _highlightStyle,
      );
      expect(_families(spans), {_noTaamimFont});
    });

    test('טעמים בגופן שממפה אותם', () {
      const frank = TextStyle(fontFamily: 'FrankRuhlCLM');
      final spans = SnippetBuilder.fromHighlightedHtml(
        html: 'בְּרֵאשִׁ֖ית <font color="red">בָּרָ֣א</font>',
        defaultStyle: frank,
        highlightStyle: frank.copyWith(fontWeight: FontWeight.bold),
      );
      expect(_families(spans), {'FrankRuhlCLM'});
    });

    test('הדגשה בלי גופן משלה נשארת בלי גופן', () {
      final spans = SnippetBuilder.highlightLiteral(
        plainText: _nikudOnly,
        query: 'ברא',
        defaultStyle: _defaultStyle,
        highlightStyle: const TextStyle(fontWeight: FontWeight.bold),
      );
      expect(_families(spans), {_noTaamimFont, null});
    });
  });
}
