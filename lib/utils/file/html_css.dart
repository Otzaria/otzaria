import 'package:html/dom.dart' as dom;
import 'package:otzaria/utils/text/inline_style.dart';

/// היישור והכיווניות של בלוק, אחרי יישוב `style`, מאפיינים מדור קודם
/// (`align`/`dir`) והתגית עצמה (`<center>`), וירושה מהעוטף.
class HtmlBlockStyle {
  const HtmlBlockStyle({this.align, this.direction, this.css});

  final String? align;
  final String? direction;

  /// שאר הצהרות ה-CSS של הבלוק (מסגרת, ריווח, גופן…). **אינה נורשת**:
  /// מסגרת של עוטף אינה יכולה להימתח על כמה שורות ספר נפרדות, ולכן היא
  /// נשמרת רק לבלוק שנפלט כשורה אחת.
  final String? css;

  HtmlBlockStyle withCss(String? value) =>
      HtmlBlockStyle(align: align, direction: direction, css: value);

  static HtmlBlockStyle of(
    dom.Element e,
    Map<String, String> declarations,
    HtmlBlockStyle? inherited,
  ) {
    final direction =
        htmlCssDirection(declarations['direction']) ??
        htmlCssDirection(e.attributes['dir']) ??
        inherited?.direction;
    final align = e.localName == 'center'
        ? 'center'
        : htmlCssTextAlign(
            declarations['text-align'] ?? e.attributes['align'],
            isRtl: direction == 'rtl',
          );
    return HtmlBlockStyle(
      align: align ?? inherited?.align,
      direction: direction,
    );
  }

  /// הכיווניות שיש לכתוב בפועל.
  ///
  /// `rtl` **אינו** נכתב לעולם: הקורא כולו RTL (locale he_IL), ולכן ההצהרה
  /// היא no-op — ומסמך עברי מצהיר עליה כמעט על כל אלמנט, כך שכתיבתה הייתה
  /// עוטפת כל שורה בספר ב-`<div>` מיותר.
  String? get emittedDirection => direction == 'ltr' ? 'ltr' : null;

  /// עוטף שורת תוכן. `<div>` נכתב רק כשיש מה להצהיר עליו — עטיפה ריקה
  /// מנפחת כל שורה בספר.
  String wrap(String html) {
    final dir = emittedDirection;
    if (align == null && dir == null && css == null) return html;
    final attributes = StringBuffer();
    if (dir != null) attributes.write(' dir="$dir"');
    final styles = [if (align != null) 'text-align: $align', ?css];
    if (styles.isNotEmpty) attributes.write(' style="${styles.join('; ')}"');
    return '<div$attributes>$html</div>';
  }
}

String? htmlCssDirection(String? value) =>
    switch (value?.trim().toLowerCase()) {
      'rtl' => 'rtl',
      'ltr' => 'ltr',
      _ => null,
    };

/// יישור לערך CSS, לפי **כלל היישור** של חוזה ההמרה: `center` תמיד נכתב,
/// ערך פיזי נכתב (HTML מצהיר על יישור רק כשהוא מפורש), `justify` נופל
/// לברירת המחדל של אוצריא, וערך לוגי (`start`/`end`) מדולג בבלוק RTL —
/// שם המפיקים חלוקים בפירושו, וההכרעה השגויה מיישרת ספר שלם לצד ההפוך.
String? htmlCssTextAlign(String? value, {required bool isRtl}) =>
    switch (value?.trim().toLowerCase()) {
      'center' => 'center',
      'left' => 'left',
      'right' => 'right',
      'start' => isRtl ? null : 'left',
      'end' => isRtl ? null : 'right',
      _ => null,
    };

/// צבע טקסט מתוך מסמך HTML. שחור מנוקה (הוא שובר את המצב הכהה), ומילות
/// מפתח שאינן צבע מדולגות; שאר הצורות — כולל `rgb()`/`hsl()` — נשמרות.
String? htmlContentColor(String? value) {
  final v = htmlCssContentColor(value);
  if (v == null || v == 'black' || v == '#000' || v == '#000000') return null;
  return sanitizeCssColorValue(v);
}

/// הצבע שבתוך הקיצור `text-decoration`, אם יש בו כזה.
///
/// טוקן שאינו סוג-קו ואינו סגנון-קו הוא הצבע. בלי הקריאה הזו
/// `text-decoration: underline #00A000` היה מאבד את הצבע לגמרי.
String? htmlDecorationColorToken(String declaration) {
  for (final token in declaration.split(RegExp(r'\s+'))) {
    if (token.isEmpty) continue;
    if (const {
      'underline',
      'overline',
      'line-through',
      'none',
      'solid',
      'double',
      'dotted',
      'dashed',
      'wavy',
    }.contains(token)) {
      continue;
    }
    final color = sanitizeCssColorValue(htmlCssContentColor(token));
    if (color != null) return color;
  }
  return null;
}

/// סוג הקו התחתי מתוך `text-decoration`/`text-decoration-style`.
///
/// [underlineKindFromName] מתאים לערך של Word/ODF, שהוא **מילה אחת**;
/// ב-CSS הסוג יושב באמצע הצהרה מרובת-מילים (`underline dotted red`).
UnderlineKind htmlUnderlineKindOf(String declaration) {
  if (declaration.contains('wavy')) return UnderlineKind.wavy;
  if (declaration.contains('dotted')) return UnderlineKind.dotted;
  if (declaration.contains('dashed')) return UnderlineKind.dashed;
  if (declaration.contains('double')) return UnderlineKind.double;
  return UnderlineKind.single;
}

/// מילות המפתח של CSS שאינן צבע. הן עוברות את [sanitizeCssColor] (הוא מקבל
/// כל שם צבע), אבל כתיבתן לגוף הספר רק מנפחת כל שורה בלי לצבוע דבר.
const Set<String> _nonColorKeywords = {
  'currentcolor',
  'inherit',
  'initial',
  'revert',
  'transparent',
  'unset',
};

String? htmlCssContentColor(String? value) {
  final v = value?.trim().toLowerCase();
  if (v == null || v.isEmpty || _nonColorKeywords.contains(v)) return null;
  return v;
}

/// האם ההצהרה היא בדיוק "מודגש", ולכן ראויה לתגית `<b>` — שנתמכת גם במצב
/// הקריאה הרציפה, שבו `font-weight` אינו מוצג.
///
/// דרגות עובי אחרות (`600` חצי-מודגש, `900` הכבד ביותר) **אינן** מומרות:
/// הן הצהרה מדויקת של המחבר, והמרתן ל-`<b>` הייתה משטחת את כולן לאותו עובי.
/// הן עוברות כהצהרת CSS דרך המסנן.
bool isHtmlBoldDeclaration(String? value) => value == 'bold' || value == '700';
