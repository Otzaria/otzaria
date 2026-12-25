/// הווריאנטים הטיפוגרפיים של סמני-האות של המפרשים (עוגן-נקודה).
///
/// מקור אמת יחיד לשני מסלולי הרינדור — HtmlWidget (CSS) והקריאה הרציפה
/// (TextStyle); כל מסלול שלא ייגזר מכאן יאבד את הבחנת הווריאנטים.
library;

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/painting.dart';
import 'package:otzaria/theme/app_surfaces.dart';

/// הסוגריים שבהם נתונה אות הציון — ההבחנה העיקרית בין מפרשים על אותו דף,
/// כמו בשולחן ערוך הנדפס (#4394, Bshlomecha): הם ממסגרים את ההפניה ומפרידים
/// אותה מהכיתוב ומציוני מפרשים אחרים.
enum LinkAnchorDelimiter {
  /// בלי סוגריים — רק לציון בכתב עילי, שההרמה מפרידה אותו מהכיתוב.
  none('', ''),
  parentheses('(', ')'),
  brackets('[', ']'),

  /// בשעת הדחק — כשמפרש שלישי צריך הבחנה משלו.
  braces('{', '}');

  const LinkAnchorDelimiter(this.open, this.close);

  final String open;
  final String close;

  /// האות עטופה בסוגריים האלה, למשל "[א]".
  String wrap(String letter) => '$open$letter$close';
}

/// גופן הציונים: דק ועדין, ואינו תלוי בגופן הקריאה שבחר המשתמש (#4394).
/// Mekorot כבר מצורף לאפליקציה, ומשקל הרגיל שלו הוא הקובץ הדק (Light); הבולד
/// הוא קובץ נפרד, ולכן הדגשה כהבחנה נוספת היא בולד אמיתי.
const String kLinkAnchorMarkerFont = 'Mekorot';

/// גופן הציונים בכתב מרובע — הבחנה נוספת בין מפרשים, עדיפה על הדגשה
/// (#4394, Bshlomecha): "פרנק רגיל", מצורף לאפליקציה. קבוע, ואינו תלוי בגופן
/// הקריאה שבחר המשתמש.
const String kLinkAnchorSquareFont = 'FrankRuhlCLM';

/// רווח דק שלפני ואחרי ציון שיושב בשורה: בלעדיו הציון נצמד למילה הסמוכה
/// ולציוני מפרשים אחרים (#4394: "נוצרה מילה חדשה"). הוא חלק מהסמן, ולכן
/// מוסר יחד איתו בהעתקה.
const String kLinkAnchorInlineGap = '\u2009';

/// הרווח שבין ציון למילה שאחריו: רווח שאינו נשבר (U+00A0). רווח רגיל, וגם
/// רווח דק, נמתחים ביישור לשני הצדדים כמו הרווחים שבין המילים, ואז הציון
/// באמצע בדיוק; רווח שאינו נשבר נשאר ברוחבו הטבעי — בגופן המוקטן של הציון
/// הוא קטן מעט מרווח בין מילים.
const String kLinkAnchorTrailingGap = '\u00A0';

/// מחלקת אות הציון שבראש קטע מפרש, שמצוירת כציון אותו קישור בגוף הספר
/// (`markCommentaryHeadLetter`, #4394). אינה `link-anchor`: התווים שלה הם טקסט
/// המפרש, ולא ציון מוזרק שהעתקה וחיפוש מדלגים עליו.
const String kLinkAnchorHeadClass = 'link-anchor-head';

/// יחס ההקטנה של סמן-האות ביחס לטקסט הסובב, כשאין וריאנט.
const double kLinkAnchorMarkerScale = 0.7;

/// קומת המפרש בהיררכיה (#4394, העקרונות של Bshlomecha): ככל שהמפרש ראשוני
/// ויסודי יותר, אות הציון שלו גדולה יותר.
enum LinkAnchorTier {
  /// נושאי כלים ראשיים (מגן אברהם, ט"ז): אות גדולה בשורה, מעט קטנה מהטקסט.
  primary(scale: 0.88, opacity: 0.95, raised: false),

  /// נושאי כלים שניים (באר היטב, שערי תשובה, ביאור הגר"א, שער הציון): קטנה
  /// יותר, בשורה.
  secondary(scale: 0.76, opacity: 0.8, raised: false),

  /// הערות על הערות (באר הגולה, נקודות הכסף, יכין): כתב עילי. הניגודיות
  /// שלו לרקע כמחצית מזו של הקומה הראשונה (#4394, Bshlomecha: "בהירה פי 2"),
  /// ולא פחות מ-3:1 — בערכה הבהירה זה הגבול.
  tertiary(scale: 0.68, opacity: 0.69, raised: true);

  const LinkAnchorTier({
    required this.scale,
    required this.opacity,
    required this.raised,
  });

  /// יחס הגודל לטקסט הסובב.
  final double scale;

  /// אטימות צבע הציון: גוון בהיר יותר מפריע פחות לרצף הקריאה.
  final double opacity;

  /// מורם מעל קו הבסיס (כתב עילי), או יושב בשורה.
  final bool raised;
}

/// וריאנט טיפוגרפי בודד: קומה, סוגריים, גופן (מקורות או כתב מרובע), והדגשה
/// כהבחנה נוספת. [delimiter]
/// נכתב לתוך טקסט ה-HTML ולא ל-CSS, ולכן שני מסלולי הרינדור מקבלים אותו
/// מהתוכן; את השאר כל מסלול מחיל בדרכו.
@immutable
class LinkAnchorVariant {
  final LinkAnchorTier tier;
  final LinkAnchorDelimiter delimiter;
  final bool bold;

  /// כתב מרובע ([kLinkAnchorSquareFont]) במקום מקורות.
  final bool square;

  const LinkAnchorVariant(
    this.tier, {
    this.delimiter = LinkAnchorDelimiter.parentheses,
    this.bold = false,
    this.square = false,
  });

  /// גופן הציון.
  String get fontFamily =>
      square ? kLinkAnchorSquareFont : kLinkAnchorMarkerFont;

  /// טקסט הסמן: האות בסוגריים, עם רווח משני צדיה.
  ///
  /// [spaceBefore] / [spaceAfter] — האם בטקסט הספר יש כבר רווח (או קצה שורה)
  /// מאותו צד של נקודת ההזרקה. כשיש רווח רק לפני הציון (המקרה הרגיל — הציון
  /// לפני המילה שהוא מתייחס אליה), הסמן מוסיף אחריו רווח שאינו נשבר, בגופן
  /// ובגודל של הציון: קטן מעט מהרווח שבין המילים, ואינו נמתח ביישור לשני
  /// הצדדים — כך הציון קרוב מעט יותר למילה שאחריו, ולעולם אינו נצמד אליה
  /// ואינו נפרד ממנה בסוף שורה (#4394, Bshlomecha). כשיש רווח רק אחרי הציון
  /// (סוף שורה) — רווח רגיל לפניו. בתוך מילה — רווח דק משני הצדדים, וציון
  /// עילי צמוד.
  String markerText(
    String letter, {
    bool spaceBefore = false,
    bool spaceAfter = false,
  }) {
    final wrapped = delimiter.wrap(letter);
    if (spaceBefore != spaceAfter) {
      return spaceBefore ? '$wrapped$kLinkAnchorTrailingGap' : ' $wrapped';
    }
    return spaceBefore || tier.raised
        ? wrapped
        : '$kLinkAnchorInlineGap$wrapped$kLinkAnchorInlineGap';
  }
}

/// הווריאנטים לפי האינדקס במחלקה `link-anchor-<index>`: כל צירוף של קומה,
/// סוגריים, הדגשה וגופן. הששה הראשונים הם שני הווריאנטים העיקריים של כל קומה,
/// באותו מקום כמו בסבב הקודם (0-1 ראשי, 2-3 שני, 4-5 עילי), ואחריהם השאר.
final List<LinkAnchorVariant> kLinkAnchorVariants = () {
  const main = [
    LinkAnchorVariant(LinkAnchorTier.primary),
    LinkAnchorVariant(
      LinkAnchorTier.primary,
      delimiter: LinkAnchorDelimiter.brackets,
    ),
    LinkAnchorVariant(LinkAnchorTier.secondary),
    LinkAnchorVariant(
      LinkAnchorTier.secondary,
      delimiter: LinkAnchorDelimiter.brackets,
    ),
    LinkAnchorVariant(
      LinkAnchorTier.tertiary,
      delimiter: LinkAnchorDelimiter.none,
    ),
    LinkAnchorVariant(
      LinkAnchorTier.tertiary,
      delimiter: LinkAnchorDelimiter.brackets,
    ),
  ];
  return List<LinkAnchorVariant>.unmodifiable([
    ...main,
    for (final tier in LinkAnchorTier.values)
      for (final delimiter in LinkAnchorDelimiter.values)
        for (final bold in const [false, true])
          for (final square in const [false, true])
            if (!main.any(
              (variant) =>
                  variant.tier == tier &&
                  variant.delimiter == delimiter &&
                  variant.bold == bold &&
                  variant.square == square,
            ))
              LinkAnchorVariant(
                tier,
                delimiter: delimiter,
                bold: bold,
                square: square,
              ),
  ]);
}();

final Map<(LinkAnchorTier, LinkAnchorDelimiter, bool, bool), int>
_indexByVariant = {
  for (var index = 0; index < kLinkAnchorVariants.length; index++)
    (
      kLinkAnchorVariants[index].tier,
      kLinkAnchorVariants[index].delimiter,
      kLinkAnchorVariants[index].bold,
      kLinkAnchorVariants[index].square,
    ): index,
};

/// אינדקס הווריאנט ב-[kLinkAnchorVariants].
int linkAnchorVariantIndex(
  LinkAnchorTier tier, {
  required LinkAnchorDelimiter delimiter,
  bool bold = false,
  bool square = false,
}) => _indexByVariant[(tier, delimiter, bold, square)]!;

/// טקסט הסמן של האות [letter] בווריאנט שבאינדקס [variantIndex]
/// ([LinkAnchorVariant.markerText]). אינדקס שאינו ברשימה נופל לסוגריים
/// העגולים — ברירת המחדל ההיסטורית.
String linkAnchorMarkerText(
  String letter,
  int variantIndex, {
  bool spaceBefore = false,
  bool spaceAfter = false,
}) => variantIndex >= 0 && variantIndex < kLinkAnchorVariants.length
    ? kLinkAnchorVariants[variantIndex].markerText(
        letter,
        spaceBefore: spaceBefore,
        spaceAfter: spaceAfter,
      )
    : LinkAnchorDelimiter.parentheses.wrap(letter);

/// יחס הגודל של הווריאנט שבאינדקס [variantIndex].
double linkAnchorVariantScale(int? variantIndex) =>
    variantIndex != null &&
        variantIndex >= 0 &&
        variantIndex < kLinkAnchorVariants.length
    ? kLinkAnchorVariants[variantIndex].tier.scale
    : kLinkAnchorMarkerScale;

/// הווריאנט לפי מחלקות ה-CSS של האלמנט, או null כשאין מחלקת וריאנט.
LinkAnchorVariant? linkAnchorVariantFromClasses(Iterable<String> classes) {
  // מעבר אחד: כל `contains` של `Element.classes` מפרק את המחרוזת מחדש.
  int? found;
  for (final name in classes) {
    final index = _variantIndexByClass[name];
    if (index != null && (found == null || index < found)) found = index;
  }
  return found == null ? null : kLinkAnchorVariants[found];
}

final Map<String, int> _variantIndexByClass = {
  for (var index = 0; index < kLinkAnchorVariants.length; index++)
    'link-anchor-$index': index,
};

/// תרגום הווריאנט להצהרות CSS עבור flutter_widget_from_html.
Map<String, String> linkAnchorVariantCss(LinkAnchorVariant? variant) {
  if (variant == null) return const {};
  return {
    'font-size': '${variant.tier.scale}em',
    'font-family': variant.fontFamily,
    if (variant.bold) 'font-weight': 'bold',
  };
}

/// החלת הווריאנט על [style] עבור רינדור ישיר ל-TextSpan. הגודל נקבע בנפרד
/// ([linkAnchorVariantScale]): [style] כבר בגודל הציון.
///
/// הגופן הוא גופן הציונים ולא גופן הקריאה; הדגשה ונטייה שבירושה מבוטלות —
/// הציון מודגש רק כשהווריאנט קובע זאת (#4394).
TextStyle applyLinkAnchorVariant(LinkAnchorVariant? variant, TextStyle style) {
  if (variant == null) return style;
  return style.copyWith(
    fontFamily: variant.fontFamily,
    fontWeight: variant.bold ? FontWeight.bold : FontWeight.normal,
    // ציר wght שבירושה (טקסט מודגש סביב) היה משנה גופן משתנה.
    fontVariations: const [],
    fontStyle: FontStyle.normal,
  );
}

/// צבע הציון של הווריאנט: הגוון של [color], בהיר יותר לפי הקומה.
Color linkAnchorVariantColor(LinkAnchorVariant? variant, Color color) =>
    variant == null
    ? color
    : AppSurfaces.anchorMarkerTone(color, variant.tier.opacity);
