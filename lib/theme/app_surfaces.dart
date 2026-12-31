import 'package:flutter/material.dart';
import 'package:otzaria/theme/app_input_tokens.dart';
import 'package:otzaria/theme/app_surface_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/theme/windows_contrast_theme.dart';

AppSurfaceColors _s(BuildContext context) => AppSurfaceColors.of(context);

extension on ColorScheme {
  bool get isDark => brightness == Brightness.dark;
}

/// רקעי מסך לסביבות שימוש שונות באפליקציה.
///
/// הפונקציות שמקבלות [BuildContext] קוראות את [AppSurfaceColors] מה-Theme;
/// הן נשארות עטיפה עד שהקוראים יעברו ל-`AppSurfaceColors.of(context)`.
class AppSurfaces {
  AppSurfaces._();

  /// רקע מסך העיון (טקסט, PDF, חיפוש).
  static Color readerBackground(BuildContext context) =>
      _s(context).readerBackground;

  /// צבע קישורי ספר; בסכמה נייטרלית מובחן מהטקסט בלי לשנות את צבעי הממשק.
  static Color readerLink(ColorScheme cs) =>
      HSLColor.fromColor(cs.primary).saturation < 0.1 &&
          !WindowsContrastTheme.isContrastScheme(cs)
      ? (cs.isDark ? const Color(0xFFA0A0A0) : const Color(0xFF5E5E5E))
      : cs.primary;

  /// רקע מסכי לוח — הגדרות, ספריה, כלים וכל מסך משני
  static Color panelBackground(BuildContext context) =>
      _s(context).panelBackground;

  /// גוף של דיאלוג שבנוי מכרטיסים (היסטוריה וסימניות): בבהיר
  /// [panelBackground], ובכהה `surface`, כך ש־[card] בהיר ממנו בשתי הערכות,
  /// כמו כרטיסי מסך ההגדרות על רקע הלוח. חריג מתועד לגוון הדיאלוג של DD-07
  /// (הערת בעל הפרויקט 4.11, DD-11).
  static Color cardDialogBackground(BuildContext context) {
    final theme = Theme.of(context);
    return theme.brightness == Brightness.dark
        ? theme.colorScheme.surface
        : panelBackground(context);
  }

  /// רקע סרגל עליון (AppTopBar).
  static Color topBarBackground(BuildContext context) =>
      _s(context).topBarBackground;

  /// רקע חלונית הניווט.
  static Color navPanelBackground(BuildContext context) =>
      _s(context).navPanelBackground;

  /// צבע ברירת המחדל לכרטיסי תוכן באפליקציה.
  static Color card(BuildContext context) => _s(context).card;

  /// רקע קטע-משנה ניטרלי בתוך חלונית הגדרות.
  static Color panelSection(BuildContext context) => _s(context).panelSection;

  /// רקע קטע-משנה מודגש בתוך חלונית (הגדרות, עורך הערה אישית).
  static Color panelSectionAccent(BuildContext context) =>
      _s(context).panelSectionAccent;

  /// גבול קטע-משנה מודגש בתוך חלונית הגדרות.
  static Color panelSectionAccentBorder(BuildContext context) =>
      _s(context).panelSectionAccentBorder;

  /// צבע מפריד פנימי בין שורות בתוך כרטיס תוכן.
  static Color cardRowDivider(BuildContext context) =>
      _s(context).cardRowDivider;

  /// קו מפריד בין שורות ברשימה (DD-12). בתוך `AppCard.section` המפריד הוא
  /// רווח שקוף, לא קו.
  static Color subtleDivider(ColorScheme cs) =>
      cs.outlineVariant.withValues(alpha: 0.5);

  /// רקע עדין לפריט ברשימה של חלונית: כרטיסי ההערות בחלונית ההערות (#3086,
  /// review-r5: כל הערה כרטיס, ברווח ביניהם ובלי קווים). 5% surfaceTint,
  /// קרוב לרקע. לא [panelSectionAccent], שבולט בהרבה.
  static Color tintedRow(ColorScheme cs) =>
      cs.surfaceTint.withValues(alpha: 0.05);

  /// הקו הדק (אפור בינוני) שמפריד בין אזורי החלון בערכת "לבן" בבהיר
  /// ([AppSurfaceColors.regionBorder]). `null` בשאר הערכות, ואז האזור שומר על
  /// ההפרדה שלו: `regionBorder(context) ?? <הקו הקיים>`.
  static Color? regionBorder(BuildContext context) => _s(context).regionBorder;

  /// הקו הדק סביב פריט נבחר ([AppSurfaceColors.selectedBorder]): רק בערכת
  /// "לבן" בבהיר, `null` בשאר הערכות.
  static Color? selectedBorder(BuildContext context) =>
      _s(context).selectedBorder;

  /// צורת משטח מוגבה שנבנה ידנית (תפריט עם שדה חיפוש וכדומה), כמו ב־Theme:
  /// פינות 8, וב"לבן" בבהיר מסגרת ב־[regionBorder].
  static RoundedRectangleBorder raisedShape(BuildContext context) =>
      AppThemeData.raisedShape(regionBorder(context));

  /// ההחשכה מאחורי דיאלוג וחלונית צפה (DD-12): אחת, עדינה.
  static Color scrim(ColorScheme cs) => AppThemeData.scrim(cs);

  /// ההחשכה של סיור ההיכרות. כהה מ-[scrim], כי היא שמבליטה את האזור המואר.
  static Color spotlightScrim(ColorScheme cs) =>
      cs.scrim.withValues(alpha: 0.62);

  // ── אזהרה (DD-24): גוון קבוע שמותאם לזרע. "הצלחה" אינה תפקיד נפרד:
  // secondaryContainer / onSecondaryContainer, הגוון הנייטרלי.

  /// אזהרה: אייקון, מסגרת וטקסט מודגש.
  static Color warning(BuildContext context) => _s(context).warning;

  /// טקסט ואייקון על [warning].
  static Color onWarning(BuildContext context) => _s(context).onWarning;

  /// רקע באנר, הודעה או תגית של אזהרה.
  static Color warningContainer(BuildContext context) =>
      _s(context).warningContainer;

  /// טקסט ואייקון על [warningContainer].
  static Color onWarningContainer(BuildContext context) =>
      _s(context).onWarningContainer;

  /// רקע כפתור סרגל במצב נבחר (BarButton, BarSplitButton). האייקון עליו
  /// ב-`onSecondaryContainer`, ולכן בערכת ניגודיות של Windows הרקע הוא צבע
  /// הבחירה של המערכת: גוון של צבע הטקסט אינו קריא עם טקסט הבחירה.
  static Color barButtonSelected(ColorScheme cs) =>
      WindowsContrastTheme.isContrastScheme(cs)
      ? cs.secondaryContainer
      : cs.onSurface.withValues(alpha: 0.12);

  /// מילוי שדה חיפוש, חד-שורתי ורב-שורתי.
  static Color searchFieldFill(ColorScheme cs, {bool focused = false}) =>
      focused
      ? cs.primary.withValues(alpha: AppInputTokens.focusedAlpha)
      : cs.onSurface.withValues(alpha: AppInputTokens.unfocusedAlpha);

  // ── מצבי שורה (DD-06): מקור אחד ל"נבחר", "בפוקוס", "בריחוף" ו"בחירה מרובה".

  /// רקע שורה נבחרת: רשימה, עץ, כרטיס, צ'יפ וכרטיסייה ברשימה. "נבחר"
  /// מסומן גם במשקל הגופן או באייקון, לא רק בצבע.
  static Color selectedRow(ColorScheme cs) => cs.secondaryContainer;

  /// טקסט ואייקון על [selectedRow].
  static Color onSelectedRow(ColorScheme cs) => cs.onSecondaryContainer;

  /// טקסט של פריט נבחר שמצויר על רקע המשטח ולא על [selectedRow] (תווית
  /// מתחת לגלולה בסרגל). בערכת ניגודיות של Windows טקסט הבחירה אינו קריא
  /// על רקע החלון, ולכן שם זה צבע הטקסט.
  static Color selectedLabel(ColorScheme cs) =>
      WindowsContrastTheme.isContrastScheme(cs)
      ? cs.onSurface
      : cs.onSecondaryContainer;

  /// גוון חצי שקוף של צבע הבחירה, כשהתוכן עליו ב-`onSecondaryContainer` או
  /// עטוף ב-[OnSelectedRow]. בערכת ניגודיות של Windows הגוון אטום: צבע
  /// הבחירה מעורבב ברקע החלון אינו קריא לא עם טקסט הבחירה ולא עם הטקסט.
  static Color selectedTint(ColorScheme cs, double alpha) =>
      WindowsContrastTheme.isContrastScheme(cs)
      ? cs.secondaryContainer
      : cs.secondaryContainer.withValues(alpha: alpha);

  /// הערכה של מה שמצויר על [selectedRow] (או על `secondaryContainer`, גם
  /// חצי שקוף). בערכת ניגודיות של Windows כל זוג בה הוא צבע הבחירה וטקסט
  /// הבחירה של המערכת, גם `onSurface`, `onSurfaceVariant` ו-`primary`; בשאר
  /// הערכות זו [theme] עצמה. רכיב שמחשב צבעים בעצמו לוקח אותם מכאן, ותוכן
  /// שמגיע מבחוץ עטוף ב-[OnSelectedRow].
  static ThemeData onSelectedTheme(ThemeData theme) =>
      WindowsContrastTheme.onSelected(theme);

  /// מילוי שורה בפוקוס מקלדת (8% primary), יחד עם [focusRingDecoration].
  static Color focusedRow(ColorScheme cs, {bool focused = true}) =>
      focused ? cs.primary.withValues(alpha: 0.08) : Colors.transparent;

  /// טבעת הפוקוס של שורה, לציור מעל התוכן (foregroundDecoration).
  static BoxDecoration focusRingDecoration(ColorScheme cs) => BoxDecoration(
    border: Border.all(color: cs.primary, width: AppTokens.focusRingWidth),
    borderRadius: AppTokens.borderRadiusAll,
  );

  /// רקע שורה בריחוף: שכבת ה-hover של M3 (8% onSurface).
  static Color hoverRow(ColorScheme cs) => cs.onSurface.withValues(alpha: 0.08);

  /// שכבת המצב של חצי ב־BarSplitButton — כמו IconButton של BarButton:
  /// ריחוף 8%, לחיצה ופוקוס 10% מצבע הקדמה. פוקוס שאינו בא מניווט מקלדת
  /// ([keyboard] false), וגם אינו בריחוף או בלחיצה, לא מצויר (DD-07): InkWell
  /// נותן ל־overlayColor קדימות על focusColor, ובחזרת פוקוס מתפריט שנסגר
  /// אחרי עכבר החצי היה נשאר מוכתם.
  static WidgetStateProperty<Color?> barSplitOverlay(
    Color fg, {
    bool keyboard = true,
  }) => WidgetStateProperty.resolveWith((states) {
    if (states.contains(WidgetState.pressed)) return barSplitPressed(fg);
    if (states.contains(WidgetState.hovered)) {
      return fg.withValues(alpha: 0.08);
    }
    if (states.contains(WidgetState.focused)) {
      return keyboard ? barSplitPressed(fg) : Colors.transparent;
    }
    return null;
  });

  /// גל הלחיצה של חצי ב־BarSplitButton.
  static Color barSplitPressed(Color fg) => fg.withValues(alpha: 0.1);

  /// ציון מפרש בטקסט (#4394): צבע הקישור בגוון בהיר יותר, [opacity] לפי
  /// קומת המפרש — מפריע פחות לרצף הקריאה.
  static Color anchorMarkerTone(Color link, double opacity) =>
      link.withValues(alpha: link.a * opacity);

  /// גוון כותרת בגוף הספר לפי רמתה (`h1`–`h6`): h1 ו-h2 בצבע הטקסט, ומ-h3
  /// ומטה באפור (צבע הטקסט מעורבב ברקע), בהיר יותר בכל רמה.
  /// `null`: צבע הטקסט. המדרגות קטנות, כדי שכותרת לא תיראה כמו קישור
  /// ([readerLink]): בערכות "לבן" ו"אפור" גם הוא אפור, ועמום מ-h6.
  static Color? headingTone(ColorScheme cs, String? tag) {
    if (WindowsContrastTheme.isContrastScheme(cs)) return null;
    final fade = switch (tag) {
      'h3' => 0.12,
      'h4' => 0.16,
      'h5' || 'h6' => 0.20,
      _ => null,
    };
    return fade == null ? null : Color.lerp(cs.onSurface, cs.surface, fade);
  }

  /// תג "לפי הגדרה אחרת" ("כמו הניקוד", DD-32) כשהוא בחור: מילוי ומסגרת.
  static Color followChipFill(ColorScheme cs) =>
      cs.primary.withValues(alpha: 0.10);
  static Color followChipBorder(ColorScheme cs) =>
      cs.primary.withValues(alpha: 0.45);

  /// מתג דהוי כשהתג שלידו בחור (DD-32): מסלול דולק, מסגרת וידית כבויים.
  static Color linkedSwitchTrack(ColorScheme cs) =>
      cs.primary.withValues(alpha: 0.45);
  static Color linkedSwitchOutline(ColorScheme cs) =>
      cs.outline.withValues(alpha: 0.6);
  static Color linkedSwitchThumb(ColorScheme cs) =>
      cs.outline.withValues(alpha: 0.7);

  /// כרטיסייה בבחירה מרובה, עם מסגרת [multiSelectedBorder].
  static Color multiSelected(ColorScheme cs) => cs.primaryContainer;

  /// מסגרת כרטיסייה בבחירה מרובה ([AppTokens.multiSelectedBorderWidth]).
  static Color multiSelectedBorder(ColorScheme cs) => cs.primary;

  /// סמן הצד של שורת מפרש הקשורה לשורה הנבחרת, בצורת הדף: אותו סמן כמו
  /// בשורה הנבחרת בטקסט הראשי (`primary`), בעוצמה מופחתת.
  ///
  /// בהיר 70% ובכהה 50%: במנוחה הסמן הוא רכיב ממשק ומגיע ל-3:1 מול הקריאה
  /// והכרטיס בכל 14 הזרעים (הנמוך ביותר 3.06 בבהיר, 3.35 בכהה). ב-50% בבהיר
  /// היה 2.13:1.
  static Color relatedLineMarker(ColorScheme cs) =>
      cs.primary.withValues(alpha: cs.isDark ? 0.5 : 0.7);

  /// פס בצד תחילת השורה לפסקה שתוקנה מקומית בסשן תיקון של תוסף.
  static Color correctedParagraphMarker(ColorScheme cs) => cs.tertiary;

  /// נקודת "אומת ואושר על ידי אוצריא" ליד תוסף; ירוקה בכל ערכה (DD-33).
  static Color pluginVerifiedMark(BuildContext context) =>
      _s(context).verifiedMark;

  /// נקודת "תוכן תורני שנכתב בבינה מלאכותית ולא אומת" ליד תוסף.
  static Color pluginAiContentMark(ColorScheme cs) => cs.error;

  // ── הדגשת חיפוש וסימון בטקסט הספר (DD-17). ב-HTML של השורה הן נכתבות
  // כסימני CSS ([SearchHighlightCss]). גווני הענבר והצהוב קבועים, לא מהזרע.
  // הרקעים שקופים 80%: הבחירה מצוירת מתחת לרקע הספאן וצריכה להיראות (#2198).

  /// מילות החיפוש בטקסט הספר — האדום של קטעי תוצאות החיפוש.
  static Color searchHit(ColorScheme cs) => cs.error;

  /// טקסט התוצאה הנוכחית, על [searchHitCurrentBackground].
  static Color searchHitCurrent(ColorScheme cs) =>
      WindowsContrastTheme.isContrastScheme(cs)
      ? cs.onSecondaryContainer
      : cs.isDark
      ? const Color(0xFFFFEEDA)
      : const Color(0xFF281900);

  /// רקע התוצאה הנוכחית.
  static Color searchHitCurrentBackground(ColorScheme cs) =>
      WindowsContrastTheme.isContrastScheme(cs)
      ? cs.secondaryContainer
      : cs.isDark
      ? const Color(0xCC8E6200)
      : const Color(0xCCFFC157);

  /// מילת חיפוש בעמוד PDF. נצבעת מעל הטקסט, ולכן שקופה יותר מ-[searchHit].
  static Color pdfSearchHit(ColorScheme cs) =>
      searchHit(cs).withValues(alpha: 0.35);

  /// התוצאה הנוכחית בעמוד PDF, בגוון של [searchHitCurrentBackground].
  static Color pdfSearchHitCurrent(ColorScheme cs) =>
      searchHitCurrentBackground(cs).withValues(alpha: 0.5);

  /// רקע הסימון (?mark): השורה המסומנת, או הקטע המסומן בתוכה.
  static Color permanentMark(ColorScheme cs) =>
      WindowsContrastTheme.isContrastScheme(cs)
      ? WindowsContrastTheme.lineTint(cs)
      : cs.isDark
      ? const Color(0xCC4A4300)
      : const Color(0xCCFBED87);

  /// טקסט הקטע המסומן, על [permanentMark].
  static Color onPermanentMark(ColorScheme cs) => cs.onSurface;

  /// רקע ההדגשה תחת בחירת טקסט, לחישוב הניגודיות בשקיפות הנתונה.
  static Color selectedMarkBackground(
    Color mark,
    Color selection,
    double alpha,
  ) => Color.alphaBlend(selection.withValues(alpha: alpha), mark);

  /// צבע מסכת הציור שמסירה חלק משכבת הבחירה מעל הדגשת טקסט.
  static Color markedSelectionMask(double opacity) =>
      Colors.black.withValues(alpha: opacity);

  /// רקע זמני לשורת ספר שהודגשה (מעבר מקישור/חיפוש/תוכן עניינים).
  static Color highlightedLineBackground(ColorScheme cs) =>
      WindowsContrastTheme.isContrastScheme(cs)
      ? WindowsContrastTheme.lineTint(cs)
      : cs.secondaryContainer.withValues(alpha: 0.4);

  /// רקע עדין לשורה הנבחרת בפסקה רציפה, בגוון סמן הבחירה שבשוליים.
  static Color selectedReaderLine(ColorScheme cs) =>
      cs.primary.withValues(alpha: 0.08);

  /// רקע הדגשה לשורה שמעליה מרחפים בגרירה (drag target).
  ///
  /// 8% primary — רמז עדין למקום השחרור מבלי להסתיר את תוכן השורה.
  static Color dragTargetHighlight(ColorScheme cs) =>
      cs.primary.withValues(alpha: 0.08);

  /// רקע תמונת הטקסט הנגרר החוצה (כמו בוורד ובדפדפן): המשטח ב-85%, כדי
  /// שהטקסט ייקרא מעל כל רקע ועדיין ייראה מה מתחת לסמן.
  static Color dragPreviewBackground(ColorScheme cs) =>
      cs.surface.withValues(alpha: 0.85);

  /// רקע הקטע שהחיפוש החכם סימן לפי עניין: גוון הדגשת המילים בתוצאות,
  /// שקוף מספיק כדי שלא יתחרה בהתאמה מילולית.
  static Color semanticPassageHighlight(ColorScheme cs) =>
      cs.error.withValues(alpha: 0.12);

  /// מילוי חיווי ההפלה של חלונית קריאה — המלבן שמסמן היכן תיפול החלונית.
  ///
  /// 16% primary — קריא מעל תוכן ספר, ועדיין שקוף מספיק כדי לראות
  /// לאיזה חלק מהתצוגה החלונית תיכנס.
  static Color paneDropPreview(ColorScheme cs) =>
      cs.primary.withValues(alpha: 0.16);

  /// מסגרת חיווי ההפלה של חלונית קריאה.
  static Color paneDropPreviewBorder(ColorScheme cs) =>
      cs.primary.withValues(alpha: 0.7);

  /// רקע כרטיס החלונית בטאב מפוצל — אותו רקע קריאה, בתוך מסגרת מעוגלת.
  static Color paneCard(BuildContext context) => _s(context).paneCard;

  /// הרווח שבין כרטיסי החלוניות. גוון אחד כהה/בהיר מרקע הקריאה, כדי
  /// שההפרדה תיראה בלי קו מפריד — ובלי להתנגש בצבע הקריאה שהמשתמש בחר.
  static Color paneGutter(BuildContext context) => _s(context).paneGutter;

  /// מסגרת כרטיס החלונית. החלונית הפעילה מסומנת בקו דק בצבע הראשי, והשאר
  /// נשענות על הרווח שביניהן בלבד.
  static Color paneCardBorder(ColorScheme cs, {required bool isActive}) =>
      isActive
      ? cs.primary.withValues(alpha: 0.55)
      : cs.outlineVariant.withValues(alpha: 0.35);

  /// ידית המפריד בין חלוניות — נראית רק בהצבעה, בגרירה או בפוקוס.
  /// ההיעלמות היא באלפא של אותו גוון, כדי שהדהייה תהיה שקיפות בלבד.
  static Color paneDividerHandle(ColorScheme cs, {required bool isActive}) =>
      isActive ? cs.primary : cs.primary.withValues(alpha: 0);

  /// רקע רצועת [PanelOpenHandle] — מתפוגג מעט במצב רגיל, אטום יותר ב-hover.
  static Color panelOpenHandle(ColorScheme cs, {required bool isHovering}) =>
      cs.surfaceContainerHighest.withValues(alpha: isHovering ? 0.95 : 0.8);

  /// אגודל הסקרולבר המותאם — בולט בזמן גרירה, מעומעם במנוחה.
  ///
  /// במנוחה בהיר 65% ובכהה 50% מ-`onSurfaceVariant`: רכיב ממשק שמגיע ל-3:1 מול
  /// הקריאה, הלוח והכרטיס בכל 14 הזרעים (הנמוך ביותר 3.19 בבהיר, 3.37 בכהה).
  /// ב-40% היה 1.93:1 בבהיר ו-2.66:1 בכהה.
  static Color scrollbarThumb(ColorScheme cs, {required bool isDragging}) =>
      isDragging
      ? cs.primary.withValues(alpha: 0.8)
      : cs.onSurfaceVariant.withValues(alpha: cs.isDark ? 0.5 : 0.65);

  /// רקע מתג קומפקטי בסגנון גלולה (מתגי דיאלוג החיפוש) — מודגש כשדלוק.
  static Color togglePill(ColorScheme cs, {required bool active}) => active
      ? cs.primaryContainer.withValues(alpha: 0.6)
      : cs.surfaceContainerHighest.withValues(alpha: 0.5);

  // ── לוח השנה: יום מיוחד (שבת, חג, תענית, ראש חודש), היום, וריחוף על תא.

  /// רקע תא של יום מיוחד ברשת הימים.
  static Color calendarSpecialDay(ColorScheme cs) =>
      cs.secondaryContainer.withValues(alpha: 0.4);

  /// רקע כרטיס זמן של יום מיוחד (הדלקת נרות, מוצאי שבת וחג). אטום מהתא
  /// ברשת, כי עליו טקסט רב.
  static Color calendarSpecialDayCard(ColorScheme cs) =>
      selectedTint(cs, cs.isDark ? 0.82 : 0.55);

  /// טקסט ראשי על [calendarSpecialDayCard].
  static Color onCalendarSpecialDayCard(ColorScheme cs) =>
      cs.onSecondaryContainer;

  /// טקסט משני על [calendarSpecialDayCard].
  static Color onCalendarSpecialDayCardVariant(ColorScheme cs) =>
      cs.onSecondaryContainer.withValues(alpha: cs.isDark ? 0.94 : 0.78);

  /// רקע תא היום ברשת הימים.
  static Color calendarToday(ColorScheme cs) =>
      cs.primary.withValues(alpha: 0.25);

  /// גוון שנמזג מעל רקע תא בריחוף ובתא היום.
  static Color calendarDayTint(ColorScheme cs) =>
      cs.surfaceTint.withValues(alpha: 0.08);

  /// רקע כפתור צף מעל עמוד (חיצי הדפדוף בתצוגת הספר של PDF): שקוף מעט,
  /// כדי שהעמוד ייראה מתחתיו. הצל: [AppShadows.floating].
  static Color floatingControl(ColorScheme cs) =>
      cs.surface.withValues(alpha: 0.78);

  /// מסגרת [floatingControl].
  static Color floatingControlBorder(ColorScheme cs) =>
      cs.outline.withValues(alpha: 0.22);

  /// הדגשת קישור בתוך עמוד PDF בריחוף — 20% primary, קריא מעל עמוד סרוק.
  static Color pdfLinkHover(ColorScheme cs) =>
      cs.primary.withValues(alpha: 0.2);
}

/// תוכן שמצויר על [AppSurfaces.selectedRow]: בערכת ניגודיות של Windows הוא
/// מקבל את [AppSurfaces.onSelectedTheme]; בשאר הערכות [child] כמו שהוא, בלי
/// שום שכבה נוספת.
class OnSelectedRow extends StatelessWidget {
  const OnSelectedRow({super.key, this.selected = true, required this.child});

  final bool selected;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final on = AppSurfaces.onSelectedTheme(theme);
    if (identical(on, theme)) return child;
    // אותו עץ בשורה נבחרת ובשורה שאינה נבחרת, כדי שהפוקוס, ה-State וצומת
    // הנגישות של מה שבתוכה יישארו כשהבחירה עוברת.
    // Theme מאפס את IconTheme ל-iconTheme של הערכה, ולכן בשורה שאינה נבחרת
    // מחזירים את זה שמעליה (צבע וגודל שקבע ההורה, למשל AppCard בגוון).
    final fg = selected ? on.colorScheme.onSurface : null;
    return Theme(
      data: selected ? on : theme,
      child: DefaultTextStyle.merge(
        style: TextStyle(color: fg),
        child: IconTheme.merge(
          data: selected ? IconThemeData(color: fg) : IconTheme.of(context),
          child: child,
        ),
      ),
    );
  }
}
