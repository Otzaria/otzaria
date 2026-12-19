import 'package:flutter/material.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

/// עיצוב כותרת לפי רמה (`<h1>`–`<h6>`) בקורא.
///
/// הדרגה ברורה בין הרמות, וכותרות שאינן מפריעות לרצף הקריאה. העיצוב נקבע בקורא
/// ולא בטקסט הספרים, ולכן חל על כל הספרייה, מתאים למצב כהה ולגודל הכתב, וניתן
/// לכיבוי. כותרת שנושאת עיצוב מוטמע בטקסט (`style`) ממשיכה לגבור עליו.
@immutable
class HeadingLevelStyle {
  const HeadingLevelStyle({
    required this.scale,
    required this.topSpace,
    required this.bottomSpace,
    this.color,
    this.centered = false,
  });

  /// גודל ביחס לגופן הגוף (em).
  final double scale;

  /// רווח לפני הכותרת ואחריה (פיקסלים לוגיים). הרווח נוסף סביב שורת הכותרת:
  /// שוליים של fwfh נחתכים בקצות הגוף ולכן אינם מספיקים.
  final double topSpace;
  final double bottomSpace;

  /// `null` — צבע הטקסט הרגיל.
  final Color? color;

  final bool centered;

  @override
  bool operator ==(Object other) =>
      other is HeadingLevelStyle &&
      other.scale == scale &&
      other.topSpace == topSpace &&
      other.bottomSpace == bottomSpace &&
      other.color == color &&
      other.centered == centered;

  @override
  int get hashCode =>
      Object.hash(scale, topSpace, bottomSpace, color, centered);

  /// הצבע כ-CSS ל-`customStylesBuilder` של fwfh, או null.
  String? get cssColor => color == null
      ? null
      : '#${(color!.toARGB32() & 0x00FFFFFF).toRadixString(16).padLeft(6, '0')}';
}

abstract final class HeadingLevels {
  /// מתג ההגדרה (הגדרות › כתב): גודל, רווח והדרגת אפור. **כבוי כברירת מחדל.**
  static const String settingKey = 'key-leveled-headings';

  /// מתג משנה: מרכוז כותרות h1 ו-h2. פועל רק כשהמתג הראשי פעיל. כבוי כברירת מחדל.
  static const String centerKey = 'key-leveled-headings-center';

  /// בספר עם עד כך כותרות h2, h2 היא כותרת פרק או חלק וניתן למרכז אותה. מעל זה
  /// (24% מ-334 ספרים במדגם) h2 היא תווית של קטע — אות או מספר — ומקבלת עיצוב
  /// צפוף ובלי מרכוז.
  static const int centerTopSectionLimit = 30;

  /// לבדיקות בלבד: כופה מצב בלי הגדרות מאותחלות.
  @visibleForTesting
  static bool? debugEnabledOverride;
  @visibleForTesting
  static bool? debugCenterOverride;

  static bool _read(String key, bool? forced) {
    if (forced != null) return forced;
    try {
      return Settings.getValue<bool>(key, defaultValue: false) ?? false;
    } catch (_) {
      // ההגדרות טרם אותחלו (בדיקות שאינן מבקשות עיצוב במפורש): כבוי.
      return false;
    }
  }

  static bool get enabled => _read(settingKey, debugEnabledOverride);
  static bool get centerEnabled => _read(centerKey, debugCenterOverride);

  static final RegExp _wholeLineHeading = RegExp(
    r'^[\t\n\f\r ]*<h([1-6])(?:\s[^>]*)?>.*</h\1>[\t\n\f\r ]*$',
    dotAll: true,
  );

  /// `'h2'` כששורה שלמה היא כותרת אחת (עם attributes או בלעדיהם), אחרת null.
  static String? tagOfLine(String html) {
    if (!html.contains('<h')) return null;
    final match = _wholeLineHeading.firstMatch(html);
    return match == null ? null : 'h${match[1]}';
  }

  /// העיצוב של רמת הכותרת [tag], או null כשאין כותרת או שהעיצוב כבוי.
  ///
  /// [sectionTop]: h2 בספר זה היא כותרת פרק או חלק (עד [centerTopSectionLimit]
  /// כותרות h2). רק אז h2 בגודלה המלא וניתנת למרכוז.
  static HeadingLevelStyle? forTag(
    String? tag,
    ColorScheme scheme, {
    bool? enabledOverride,
    bool? centerOverride,
    bool sectionTop = false,
  }) {
    if (tag == null || !(enabledOverride ?? enabled)) return null;
    final center = centerOverride ?? centerEnabled;
    final dark = scheme.brightness == Brightness.dark;
    // אפור מדורג: ככל שהרמה עמוקה יותר, הכותרת בהירה יותר ומפריעה פחות.
    // במצב כהה ההבהרה מתונה יותר, כדי שהרמות העמוקות יישארו קריאות.
    Color fade(double t) =>
        Color.lerp(scheme.onSurface, scheme.surface, dark ? t * 0.7 : t)!;
    switch (tag) {
      case 'h1':
        return HeadingLevelStyle(
          scale: 1.9,
          topSpace: 16,
          bottomSpace: 8,
          centered: center,
        );
      case 'h2':
        if (!sectionTop) {
          // h2 כתווית של קטע (אות, מספר): צפופה ואפורה, כמו שאר הרמות.
          return HeadingLevelStyle(
            scale: 1.4,
            topSpace: 12,
            bottomSpace: 4,
            color: fade(0.3),
          );
        }
        return HeadingLevelStyle(
          scale: 1.75,
          topSpace: 18,
          bottomSpace: 8,
          centered: center,
        );
      case 'h3':
        return HeadingLevelStyle(
          scale: 1.25,
          topSpace: 12,
          bottomSpace: 4,
          color: fade(0.45),
        );
      case 'h4':
        return HeadingLevelStyle(
          scale: 1.0,
          topSpace: 8,
          bottomSpace: 3,
          color: fade(0.62),
        );
      case 'h5':
        return HeadingLevelStyle(
          scale: 0.9,
          topSpace: 6,
          bottomSpace: 2,
          color: fade(0.72),
        );
      case 'h6':
        return HeadingLevelStyle(
          scale: 0.85,
          topSpace: 6,
          bottomSpace: 2,
          color: fade(0.72),
        );
    }
    return null;
  }
}

/// מספר כותרות ה-h2 בספר, לפי עץ התוכן שלו — מגדיר אם h2 בספר היא כותרת פרק או
/// חלק (ניתנת למרכוז) או תווית צפופה. נעטף סביב תצוגת הספר; בלי עטיפה
/// (חלונית מפרשים, תצוגה מקדימה) h2 מקבלת את העיצוב הצפוף.
class HeadingBookScope extends InheritedWidget {
  const HeadingBookScope({
    super.key,
    required this.topSectionCount,
    required super.child,
  });

  /// מספר כותרות הרמה השנייה (ילדי שורש שם הספר), או -1 כשאינו ידוע.
  final int topSectionCount;

  bool get sectionTop =>
      topSectionCount >= 0 &&
      topSectionCount <= HeadingLevels.centerTopSectionLimit;

  static bool sectionTopOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<HeadingBookScope>()
          ?.sectionTop ??
      false;

  @override
  bool updateShouldNotify(HeadingBookScope old) =>
      topSectionCount != old.topSectionCount;
}

/// מספר כותרות ה-h2 בספר לפי עץ התוכן שלו, או -1 כשהעץ ריק.
/// שורש יחיד שהוא שם הספר — מספר ילדיו; אחרת — מספר השורשים.
int headingTopSectionCount(List<TocEntry> toc) {
  if (toc.isEmpty) return -1;
  if (toc.length == 1 && isBookTitleRoot(toc.first)) {
    return toc.first.children.length;
  }
  return toc.length;
}
