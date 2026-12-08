/// הווריאנטים הטיפוגרפיים של סמני-האות של המפרשים (עוגן-נקודה).
///
/// מקור אמת יחיד לשני מסלולי הרינדור — HtmlWidget (CSS) והקריאה הרציפה
/// (TextStyle); כל מסלול שלא ייגזר מכאן יאבד את הבחנת הווריאנטים.
library;

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/painting.dart';
import 'package:otzaria/theme/app_surfaces.dart';

/// גופן כתב רש"י של הווריאנטים.
const String kLinkAnchorRashiFont = 'NotoRashiHebrew';

/// יחס ההקטנה של סמן-האות ביחס לטקסט הסובב, כשאין וריאנט.
const double kLinkAnchorMarkerScale = 0.7;

/// קומת המפרש בהיררכיה (#4394, העקרונות של Bshlomecha): ככל שהמפרש ראשוני
/// ויסודי יותר, אות הציון שלו גדולה יותר.
enum LinkAnchorTier {
  /// נושאי כלים ראשיים (מגן אברהם, ט"ז, משנה ברורה): אות גדולה בשורה, מעט
  /// קטנה מהטקסט.
  primary(scale: 0.88, opacity: 0.85, raised: false),

  /// נושאי כלים שניים (באר היטב, שערי תשובה, ביאור הגר"א, שער הציון): קטנה
  /// יותר, בשורה.
  secondary(scale: 0.76, opacity: 0.75, raised: false),

  /// הערות על הערות (באר הגולה, נקודות הכסף, יכין): כתב עילי.
  tertiary(scale: 0.68, opacity: 0.7, raised: true);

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

/// וריאנט טיפוגרפי בודד: קומה, וכתב מרובע או כתב רש"י להבחנה בתוך הקומה.
/// בלי סוגריים, בלי הדגשה ובלי נטייה (#4394).
@immutable
class LinkAnchorVariant {
  final LinkAnchorTier tier;
  final bool rashiScript;

  const LinkAnchorVariant(this.tier, {this.rashiScript = false});
}

/// הווריאנטים לפי האינדקס במחלקה `link-anchor-<index>`.
const List<LinkAnchorVariant> kLinkAnchorVariants = [
  LinkAnchorVariant(LinkAnchorTier.primary),
  LinkAnchorVariant(LinkAnchorTier.primary, rashiScript: true),
  LinkAnchorVariant(LinkAnchorTier.secondary),
  LinkAnchorVariant(LinkAnchorTier.secondary, rashiScript: true),
  LinkAnchorVariant(LinkAnchorTier.tertiary),
  LinkAnchorVariant(LinkAnchorTier.tertiary, rashiScript: true),
];

/// אינדקס הווריאנט של [tier] ו-[rashiScript] ב-[kLinkAnchorVariants].
int linkAnchorVariantIndex(LinkAnchorTier tier, {required bool rashiScript}) =>
    tier.index * 2 + (rashiScript ? 1 : 0);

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
    if (variant.rashiScript) 'font-family': kLinkAnchorRashiFont,
  };
}

/// החלת הווריאנט על [style] עבור רינדור ישיר ל-TextSpan. הגודל נקבע בנפרד
/// ([linkAnchorVariantScale]): [style] כבר בגודל הציון.
///
/// תכונה שהווריאנט אינו קובע נשארת בירושה מהטקסט הסובב, בדיוק כמו ב-CSS.
/// הדגשה ונטייה בירושה מבוטלות: הציון אינו מודגש ואינו נטוי (#4394).
TextStyle applyLinkAnchorVariant(LinkAnchorVariant? variant, TextStyle style) {
  if (variant == null) return style;
  return style.copyWith(
    fontFamily: variant.rashiScript ? kLinkAnchorRashiFont : style.fontFamily,
    fontWeight: FontWeight.normal,
    // ציר wght שבירושה (טקסט מודגש סביב) היה מדגיש גופן משתנה.
    fontVariations: const [],
    fontStyle: FontStyle.normal,
  );
}

/// צבע הציון של הווריאנט: הגוון של [color], בהיר יותר לפי הקומה.
Color linkAnchorVariantColor(LinkAnchorVariant? variant, Color color) =>
    variant == null
    ? color
    : AppSurfaces.anchorMarkerTone(color, variant.tier.opacity);
