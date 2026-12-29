import 'package:otzaria/utils/text/inline_style.dart';
import 'package:otzaria/utils/text/numeral_formats.dart';

// ── מודל הסגנונות ─────────────────────────────────────────────────────────

/// סגנון ODT יחיד. `parent` נפתר בזמן שאילתה (עם הגנת-מעגל), כדי ששרשרת
/// ירושה ארוכה לא תידרש להיפתר מראש לכל סגנון.
class OdtStyle {
  final String? parent;
  final bool? bold;
  final bool? italic;
  final bool? underline;
  final UnderlineKind? underlineKind;
  final bool? underlineDouble;
  final bool? underlineThick;
  final String? underlineColor;
  final bool? strike;
  final bool? strikeDouble;
  final String? color;

  /// מרקר על הטקסט, וגם צבע הרקע של תא בטבלה — ODF מתאר את שניהם באותו
  /// מאפיין, וההקשר (טקסט או תא) הוא שקובע.
  final String? background;
  final String? textAlign;
  final String? verticalAlign;

  /// יישור אנכי בתא (`style:vertical-align` ב-table-cell-properties).
  final String? cellVerticalAlign;

  /// `rl-tb` = כיוון ימין-לשמאל. קובע את משמעות `start`/`end`.
  final String? writingMode;
  final int? outlineLevel;

  /// טקסט שמסומן `text:display="none"` קיים במסמך ואינו אמור להיראות.
  final bool? hidden;

  /// מאפייני מסגרת גרפית (`style:graphic-properties`).
  final String? stroke;
  final String? fill;
  final String? fillImageName;

  const OdtStyle({
    this.parent,
    this.bold,
    this.italic,
    this.underline,
    this.underlineKind,
    this.underlineDouble,
    this.underlineThick,
    this.underlineColor,
    this.strike,
    this.strikeDouble,
    this.color,
    this.background,
    this.textAlign,
    this.verticalAlign,
    this.cellVerticalAlign,
    this.writingMode,
    this.outlineLevel,
    this.hidden,
    this.stroke,
    this.fill,
    this.fillImageName,
  });
}

/// מאפייני מסגרת גרפית שהומרו למונחי התצוגה.
class OdtFrameStyle {
  const OdtFrameStyle({required this.hasBorder, this.backgroundImage});

  final bool hasBorder;
  final String? backgroundImage;
}

/// עיצוב מחושב לאחר פתירת שרשרת הירושה.
class OdtFormatting {
  bool bold = false;
  bool italic = false;
  bool underline = false;
  UnderlineKind underlineKind = UnderlineKind.single;
  bool underlineDouble = false;
  bool underlineThick = false;
  String? underlineColor;
  bool strike = false;
  bool strikeDouble = false;
  String? color;
  String? background;
  String? verticalAlign;
  bool hidden = false;

  OdtFormatting clone() => OdtFormatting()
    ..bold = bold
    ..italic = italic
    ..underline = underline
    ..underlineKind = underlineKind
    ..underlineDouble = underlineDouble
    ..underlineThick = underlineThick
    ..underlineColor = underlineColor
    ..strike = strike
    ..strikeDouble = strikeDouble
    ..color = color
    ..background = background
    ..verticalAlign = verticalAlign
    ..hidden = hidden;

  /// תגי הפתיחה והסגירה, נבנים יחד כדי שיישארו מסונכרנים.
  ({String open, String close}) get tags {
    final open = StringBuffer();
    final close = <String>[];
    void wrap(({String open, String close}) pair) {
      open.write(pair.open);
      close.insert(0, pair.close);
    }

    if (bold) wrap((open: '<b>', close: '</b>'));
    if (italic) wrap((open: '<i>', close: '</i>'));
    if (underline) {
      wrap(
        underlineTags(
          kind: underlineKind,
          color: underlineColor,
          thick: underlineThick,
          doubleLine: underlineDouble,
        ),
      );
    }
    if (strike) wrap(strikeTags(doubleLine: strikeDouble));
    final marker = background;
    if (marker != null) wrap(highlightTags(marker));
    if (verticalAlign == 'super') wrap((open: '<sup>', close: '</sup>'));
    if (verticalAlign == 'sub') wrap((open: '<sub>', close: '</sub>'));
    final textColor = color;
    if (textColor != null) wrap(colorTags(textColor));
    return (open: open.toString(), close: close.join());
  }

  bool get isPlain =>
      !bold &&
      !italic &&
      !underline &&
      !strike &&
      color == null &&
      background == null &&
      verticalAlign == null;
}

/// רמה אחת בסגנון רשימה.
class OdtListLevel {
  /// `1` / `a` / `A` / `i` / `I` / `א` — ריק מסמן תבליט.
  final String numFormat;
  final String prefix;
  final String suffix;
  final int startValue;
  final int displayLevels;
  final String bulletChar;
  final bool isBullet;

  const OdtListLevel({
    required this.numFormat,
    required this.prefix,
    required this.suffix,
    required this.startValue,
    required this.displayLevels,
    required this.bulletChar,
    required this.isBullet,
  });
}

class OdtContext {
  final Map<String, OdtStyle> styles;
  final Map<String, Map<int, OdtListLevel>> lists;
  final Map<String, String> images;

  /// שם `draw:fill-image` → הנתיב שאליו הוא מצביע (`xlink:href`).
  final Map<String, String> fillImages;

  /// `text:note-class` → `style:num-format` מ-`text:notes-configuration`.
  final Map<String, String> noteFormats;

  /// מונה רץ לסימוני הערות שוליים.
  int _footnoteNumber = 1;

  /// מונים רצים לרשימות: שם סגנון → (רמה → ערך נוכחי).
  final Map<String, Map<int, int>> _listCounters = {};

  OdtContext({
    required this.styles,
    required this.lists,
    required this.images,
    required this.fillImages,
    this.noteFormats = const {},
  });

  /// ה-data URI של מדיה לפי ה-`xlink:href` שלה, או `null` כשאינה בחבילה.
  /// נתיב מדיה ב-ODF נכתב לעיתים יחסית (`./Pictures/x.png`).
  String? imageFor(String? href) => href == null
      ? null
      : images[href.startsWith('./') ? href.substring(2) : href];

  /// סימון ההערה הבא, בפורמט שהמסמך הגדיר לאותו `text:note-class`.
  /// פורמט שמבטל מספור חוזר לספרות: סימון ריק היה מנתק את גוף ההערה
  /// מהעוגן שלו בשכבת התצוגה.
  String nextNoteMarker(String? noteClass) {
    final value = _footnoteNumber++;
    final label = _formatOdtNumber(
      value,
      noteFormats[noteClass ?? 'footnote'] ?? '1',
    );
    return label.isEmpty ? '$value' : label;
  }

  /// פותר את שרשרת `style:parent-style-name` לעיצוב מחושב.
  /// הגנת-מעגל: סגנון שכבר ביקרנו בו עוצר את הפתירה.
  OdtFormatting formattingFor(String? styleName) {
    final result = OdtFormatting();
    final chain = _chainOf(styleName);
    // מהאב לבן — כך הצאצא דורס את האב.
    for (final style in chain.reversed) {
      if (style.bold != null) result.bold = style.bold!;
      if (style.italic != null) result.italic = style.italic!;
      if (style.underline != null) result.underline = style.underline!;
      if (style.underlineKind != null) {
        result.underlineKind = style.underlineKind!;
      }
      if (style.underlineDouble != null) {
        result.underlineDouble = style.underlineDouble!;
      }
      if (style.underlineThick != null) {
        result.underlineThick = style.underlineThick!;
      }
      if (style.underlineColor != null) {
        result.underlineColor = style.underlineColor;
      }
      if (style.strike != null) result.strike = style.strike!;
      if (style.strikeDouble != null) result.strikeDouble = style.strikeDouble!;
      if (style.color != null) result.color = style.color;
      if (style.background != null) result.background = style.background;
      if (style.hidden != null) result.hidden = style.hidden!;
      if (style.verticalAlign != null) {
        result.verticalAlign = style.verticalAlign;
      }
    }
    return result;
  }

  /// רמת הכותרת של סגנון פסקה, או `null` אם אינו כותרת.
  int? headingLevelFor(String? styleName) {
    for (final style in _chainOf(styleName)) {
      if (style.outlineLevel != null) return style.outlineLevel!.clamp(1, 6);
    }
    // ODF מייצר שמות כמו `Heading_20_2`; קובצי המרה משתמשים ב-`Heading 2`.
    for (final name in _chainNames(styleName)) {
      final level = _headingLevelFromName(name);
      if (level != null) return level;
    }
    return null;
  }

  /// היישור הפיזי של פסקה, או `null` כשאין מה לסמן.
  ///
  /// `start`/`end` הם יישור לוגי התלוי בכיוון הכתיבה. בפסקה RTL הם
  /// **מדולגים**: מסמך שהומר מ-Word נושא `end` שנועד להיות *ימין*, ובעוד
  /// שלפי תקן ODF הוא שמאל — הכרעה שגויה מיישרת קטע עברי שלם לצד ההפוך.
  String? textAlignFor(String? styleName) {
    String? raw;
    for (final style in _chainOf(styleName)) {
      if (style.textAlign != null) {
        raw = style.textAlign;
        break;
      }
    }
    if (raw == null) return null;
    if (raw == 'center' || raw == 'right' || raw == 'left') return raw;
    if (raw != 'start' && raw != 'end') return null;
    if (isRtlFor(styleName)) return null;
    return raw == 'start' ? 'left' : 'right';
  }

  /// כיוון הכתיבה של סגנון. ODF מגדיר `lr-tb` כברירת מחדל.
  bool isRtlFor(String? styleName) {
    for (final style in _chainOf(styleName)) {
      final mode = style.writingMode;
      if (mode != null) return mode.startsWith('rl');
    }
    return false;
  }

  /// צבע הרקע של תא בטבלה, או `null`. לבן ושקוף אינם רקע.
  String? cellBackgroundFor(String? styleName) {
    for (final style in _chainOf(styleName)) {
      final value = style.background;
      if (value == null) continue;
      final lower = value.toLowerCase();
      if (lower == 'transparent' || lower == '#ffffff') return null;
      return value;
    }
    return null;
  }

  String? cellVerticalAlignFor(String? styleName) {
    for (final style in _chainOf(styleName)) {
      if (style.cellVerticalAlign != null) return style.cellVerticalAlign;
    }
    return null;
  }

  /// מאפייני מסגרת גרפית: האם היא מציירת גבול, ומה תמונת הרקע שלה.
  OdtFrameStyle frameStyleFor(String? styleName) {
    String? stroke;
    String? fill;
    String? fillImageName;
    for (final style in _chainOf(styleName)) {
      stroke ??= style.stroke;
      fill ??= style.fill;
      fillImageName ??= style.fillImageName;
    }
    final uri = imageFor(
      fillImageName == null ? null : fillImages[fillImageName],
    );
    return OdtFrameStyle(
      hasBorder: stroke != null && stroke != 'none',
      backgroundImage: fill == 'bitmap' && uri != null && uri.isNotEmpty
          ? uri
          : null,
    );
  }

  List<OdtStyle> _chainOf(String? styleName) {
    final chain = <OdtStyle>[];
    final seen = <String>{};
    var current = styleName;
    while (current != null && seen.add(current)) {
      final style = styles[current];
      if (style == null) break;
      chain.add(style);
      current = style.parent;
    }
    return chain;
  }

  List<String> _chainNames(String? styleName) {
    final names = <String>[];
    final seen = <String>{};
    var current = styleName;
    while (current != null && seen.add(current)) {
      names.add(current);
      current = styles[current]?.parent;
    }
    return names;
  }

  /// תווית הפריט הבא ברשימה (`1.`, `א.`, `•`), תוך קידום המונה ואיפוס
  /// הרמות העמוקות ממנה.
  String listLabel(String? listStyleName, int level) {
    final levels = listStyleName == null ? null : lists[listStyleName];
    final definition = levels?[level];
    if (definition == null || definition.isBullet) {
      final bullet = definition?.bulletChar ?? '';
      return bullet.isEmpty ? '•' : bullet;
    }

    final key = listStyleName!;
    final counters = _listCounters.putIfAbsent(key, () => {});
    counters[level] = (counters[level] ?? (definition.startValue - 1)) + 1;
    counters.removeWhere((k, _) => k > level);

    final parts = <String>[];
    final from = (level - definition.displayLevels + 1).clamp(0, level);
    for (var i = from; i <= level; i++) {
      final levelDefinition = levels![i] ?? definition;
      final value = counters[i] ?? levelDefinition.startValue;
      parts.add(_formatOdtNumber(value, levelDefinition.numFormat));
    }
    final label = '${definition.prefix}${parts.join('.')}${definition.suffix}';
    return label.isEmpty ? '•' : label;
  }

  /// מאפס את מוני הרשימה עבור סגנון — נקרא כשמתחילה רשימה חדשה ברמה 0.
  void resetList(String? listStyleName) {
    if (listStyleName != null) _listCounters.remove(listStyleName);
  }
}

/// ממיר מספר לפי `style:num-format` של ODF.
String _formatOdtNumber(int n, String format) {
  if (format.isEmpty) return '';
  switch (format) {
    case 'a':
      return toLatinLetters(n, upper: false);
    case 'A':
      return toLatinLetters(n, upper: true);
    case 'i':
      return toRomanNumeral(n).toLowerCase();
    case 'I':
      return toRomanNumeral(n);
    default:
      // ODF מסמן מספור עברי בתו הראשון של סדרת האותיות.
      if (format.startsWith('א')) return toHebrewNumeral(n);
      return '$n';
  }
}

int? _headingLevelFromName(String name) {
  final normalized = name.replaceAll('_20_', ' ').toLowerCase();
  if (normalized == 'title') return 1;
  final match = RegExp(r'^heading\s*(\d+)$').firstMatch(normalized);
  if (match == null) return null;
  return int.tryParse(match.group(1)!)?.clamp(1, 6);
}
