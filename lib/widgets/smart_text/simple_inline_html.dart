import 'package:flutter/widgets.dart';
import 'package:otzaria/text_book/utils/inline_section_markers.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/widgets/smart_text/inline_html_document.dart';

/// יחסי הגדלים של fwfh ל-`<small>`/`<sup>` ול-`<big>`.
/// זהים בשלושת מסלולי הרינדור כדי ששורות שכנות לא ישנו את גודל הסוגריים.
const double kHtmlSmallerFontScale = 5 / 6;
const double kHtmlLargerFontScale = 6 / 5;

/// ממיר שורת HTML שאינה תלויה בהקשר (בלי קישורים וצבעי ערכת נושא) ל-[TextSpan].
/// markup אחר מחזיר null; ההמרה עצמה ב-[InlineHtmlDocument].
class SimpleInlineHtml {
  SimpleInlineHtml._();

  /// מנסה להמיר את [html]. מחזיר null כשנדרש HtmlWidget או הקשר (קישור).
  ///
  /// התוצאה נשמרת ב-LRU של [InlineHtmlDocument.parseLine].
  static TextSpan? tryParse(String html, TextStyle baseStyle) {
    final line = InlineHtmlDocument.parseLine(html, baseStyle);
    if (line == null || line.isHeading) return null;
    return line.document.staticSpan;
  }

  static final RegExp _wholeLineHeadingRegex = RegExp(
    r'^[\t\n\f\r ]*<h([1-6])>(.*)</h\1>[\t\n\f\r ]*$',
    dotAll: true,
  );

  static final RegExp _headingTagRegex = RegExp(r'</?h[1-6]\b');

  static final RegExp _headingLineWithAttrs = RegExp(
    r'^[\t\n\f\r ]*<(h[1-6])(?:\s[^>]*)?>.*</\1>[\t\n\f\r ]*$',
    dotAll: true,
  );

  /// `'h3'` כששורה שלמה היא כותרת אחת (עם attributes או בלעדיהם), אחרת null.
  /// null גם לכותרת מוזרקת ([kSectionHeadingClass], ובכללה ציון עלייה): היא
  /// צמודה לשורה שהיא פותחת, ואינה מקבלת רווח של כותרת בספר.
  static String? wholeLineHeadingTag(String html) {
    if (!html.contains('<h') || html.contains(kSectionHeadingClass)) {
      return null;
    }
    final tag = _headingLineWithAttrs.firstMatch(html)?[1];
    // הביטוי נמתח עד הסגירה האחרונה, גם כשיש ביניהן כותרת נוספת.
    if (tag == null || _headingTagRegex.allMatches(html).length != 2) {
      return null;
    }
    return tag;
  }

  /// הסגנון שבו fwfh מציג שורה שכולה כותרת, או null כשהשורה אינה כותרת.
  static TextStyle? headingStyle(String html, TextStyle baseStyle) {
    if (!html.contains('<h')) return null;
    final match = _wholeLineHeadingRegex.firstMatch(html);
    if (match == null) return null;
    final content = match[2]!;
    for (
      var tagStart = content.indexOf('<');
      tagStart != -1;
      tagStart = content.indexOf('<', tagStart + 1)
    ) {
      if (_headingTagRegex.matchAsPrefix(content, tagStart) != null) {
        return null;
      }
    }
    return headingStyleForTag('h${match[1]}', baseStyle);
  }

  /// הסגנון של כותרת [tag] (`h1`-`h6`) שכל השורה בתוכה.
  static TextStyle? headingStyleForTag(String tag, TextStyle baseStyle) {
    final fontFamily = baseStyle.fontFamily;
    final scale = AppFonts.headingScale[tag];
    if (scale == null) return null;
    final weightOverride = AppFonts.headingFontWeightOverride(tag, fontFamily);
    final weight = weightOverride == null
        ? FontWeight.bold
        : FontWeight.values.firstWhere(
            (w) => w.value == int.tryParse(weightOverride),
            orElse: () => FontWeight.bold,
          );
    return baseStyle.copyWith(
      fontSize: (baseStyle.fontSize ?? 14.0) * scale,
      fontWeight: weight,
      fontVariations: AppFonts.spanFontVariations(
        fontFamily,
        weight,
        baseStyle.fontVariations,
      ),
    );
  }
}
