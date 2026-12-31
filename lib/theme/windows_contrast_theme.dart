import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/theme/app_surface_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:win32/win32.dart' as win32;

/// ערכת ניגודיות של Windows (הגדרות > נגישות > ערכות ניגודיות).
///
/// המנוע מעביר רק את הדגל (`MediaQuery.highContrastOf`), לא את הצבעים; לכן
/// הצבעים נקראים כאן מ-`GetSysColor`, ו-[MaterialApp] בוחר את הערכה לפי
/// הדגל ומחזיר את ערכת האפליקציה כשהוא כבה. בשאר המערכות אין כאן כלום.
class WindowsContrastTheme {
  WindowsContrastTheme._();

  /// גדל בכל שינוי צבעי מערכת (`WM_SYSCOLORCHANGE` מה-runner): מעבר בין
  /// שתי ערכות ניגודיות לא משנה את הדגל של המנוע.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static const MethodChannel _channel = MethodChannel('otzaria/system_colors');

  /// לבדיקות: מערכת ההפעלה וצבעי המערכת.
  @visibleForTesting
  static bool? debugIsWindows;
  @visibleForTesting
  static WindowsSystemColors? debugColors;

  static bool _listening = false;

  /// מאזין להודעת ה-runner, פעם אחת לתהליך (כל החלונות באותו isolate).
  static void _listen() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') revision.value++;
    });
  }

  /// הערכה לחלון ב-Windows כשערכת ניגודיות פעילה; אחרת null.
  static ThemeData? themeFor(
    BuildContext context, {
    required bool compactMenuMode,
  }) {
    if (!(debugIsWindows ?? (!kIsWeb && Platform.isWindows))) return null;
    if (!MediaQuery.highContrastOf(context)) return null;
    _listen();
    final colors = debugColors ?? WindowsSystemColors.read();
    return build(colors, compactMenuMode: compactMenuMode);
  }

  /// הערכות שנבנו מצבעי המערכת הנוכחיים, לפי צפיפות ושורה נבחרת: כמה
  /// חלונות באותו isolate, כל אחד בצפיפות שלו, לא זורקים זה לזה את הערכה.
  static final Map<(bool compactMenuMode, bool selected), ThemeData> _themes =
      {};
  static WindowsSystemColors? _themesColors;
  static final Set<ColorScheme> _schemes = {};

  /// [ThemeData] מצבעי המערכת [colors].
  static ThemeData build(
    WindowsSystemColors colors, {
    required bool compactMenuMode,
  }) => _themeOf(colors, compactMenuMode, selected: false);

  static ThemeData _themeOf(
    WindowsSystemColors colors,
    bool compactMenuMode, {
    required bool selected,
  }) {
    if (_themesColors != colors) {
      _themesColors = colors;
      _themes.clear();
      _schemes.clear();
    }
    return _themes[(compactMenuMode, selected)] ??= () {
      final painted = selected ? colors.onHighlight : colors;
      final cs = painted.toColorScheme();
      _schemes.add(cs);
      final theme = _build(painted, cs, compactMenuMode: compactMenuMode);
      return theme.copyWith(
        extensions: [
          ...theme.extensions.values,
          _ContrastSource(colors, compactMenuMode, selected: selected),
        ],
      );
    }();
  }

  static ThemeData _build(
    WindowsSystemColors colors,
    ColorScheme cs, {
    required bool compactMenuMode,
  }) {
    final theme = AppThemeData.light(
      cs,
      compactMenuMode: compactMenuMode,
      surfaces: colors.toSurfaces(),
    );
    final button = colors.readableButtonText;
    // פקד מושבת בטקסט המושבת של המערכת, לא ב-38% של צבע הטקסט (Material)
    ButtonStyle grayWhenDisabled(ButtonStyle? style) {
      WidgetStateProperty<Color?> gray(WidgetStateProperty<Color?>? base) =>
          WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.disabled)
                ? colors.grayText
                : base?.resolve(s),
          );
      return (style ?? const ButtonStyle()).copyWith(
        foregroundColor: gray(style?.foregroundColor),
        iconColor: gray(style?.iconColor),
      );
    }

    return theme.copyWith(
      disabledColor: colors.grayText,
      textButtonTheme: TextButtonThemeData(
        style: grayWhenDisabled(theme.textButtonTheme.style),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: grayWhenDisabled(theme.filledButtonTheme.style),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: grayWhenDisabled(theme.elevatedButtonTheme.style),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: grayWhenDisabled(theme.iconButtonTheme.style),
      ),
      menuButtonTheme: MenuButtonThemeData(
        style: grayWhenDisabled(theme.menuButtonTheme.style),
      ),
      // מילוי פוקוס המקלדת (ListTile ועוד): כמו גוון שורה, שהטקסט והקישור
      // יישארו קריאים מעליו.
      focusColor: lineTint(cs),
      // בחירת טקסט: אותו גוון במקום 28%/38% הקבועים, שהורידו את הטקסט או
      // הקישור מתחת ל-4.5:1 (Desert, Dusk). הבחירה נשארת נראית גם כשאין
      // גוון כזה.
      textSelectionTheme: theme.textSelectionTheme.copyWith(
        selectionColor: switch (lineTint(cs)) {
          final tint when tint.a > 0 => tint,
          _ => cs.primary.withValues(alpha: 0.1),
        },
      ),
      // הלשונית הנבחרת יושבת על צבע הבחירה.
      tabBarTheme: theme.tabBarTheme.copyWith(
        labelColor: cs.onSecondaryContainer,
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: grayWhenDisabled(theme.outlinedButtonTheme.style).copyWith(
          foregroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.disabled) ? colors.grayText : button,
          ),
          backgroundColor: WidgetStatePropertyAll(colors.buttonFace),
        ),
      ),
    );
  }

  /// האם [cs] היא סכמת ערכת הניגודיות (או הסכמה שעל שורה נבחרת): גוונים
  /// שמחלישים טקסט (כותרות בדרגות, קישור אפור) לא חלים עליה.
  static bool isContrastScheme(ColorScheme cs) => _schemes.contains(cs);

  /// גוון שורה בספר (סימון, הדגשה זמנית) בערכת הניגודיות: צבע הקישור,
  /// באטימות הגבוהה ביותר (עד 30%) שבה גם הטקסט וגם הקישור נשארים לפחות
  /// 4.5:1 מעליו. בשורה כזו נשאר הטקסט של הספר, ולכן אי אפשר לצבוע אותה
  /// בצבע הבחירה.
  static Color lineTint(ColorScheme cs) {
    for (final alpha in const [0.3, 0.25, 0.2, 0.15, 0.1]) {
      final tint = cs.primary.withValues(alpha: alpha);
      final bg = Color.alphaBlend(tint, cs.surface);
      if (WindowsSystemColors._contrast(cs.onSurface, bg) >= 4.5 &&
          WindowsSystemColors._contrast(cs.primary, bg) >= 4.5) {
        return tint;
      }
    }
    return const Color(0x00000000);
  }

  /// מה שמצויר על רקע הבחירה ([ColorScheme.secondaryContainer]): בערכת
  /// הניגודיות כל זוג בו הוא צבע הבחירה וטקסט הבחירה של Windows, בצפיפות
  /// של החלון ש-[theme] שלו; אחרת [theme] עצמו.
  static ThemeData onSelected(ThemeData theme) {
    final source = theme.extension<_ContrastSource>();
    if (source == null || source.selected) return theme;
    final base = _themeOf(
      source.colors,
      source.compactMenuMode,
      selected: false,
    );
    // ערכה שעברה שינוי מקומי (Theme עם copyWith) נשארת כמו שהיא
    if (theme.colorScheme != base.colorScheme) return theme;
    return _themeOf(source.colors, source.compactMenuMode, selected: true);
  }
}

/// מאיזה צבעי מערכת וצפיפות נבנתה ערכת ניגודיות, ואם היא של שורה נבחרת.
class _ContrastSource extends ThemeExtension<_ContrastSource> {
  const _ContrastSource(
    this.colors,
    this.compactMenuMode, {
    required this.selected,
  });

  final WindowsSystemColors colors;
  final bool compactMenuMode;
  final bool selected;

  @override
  _ContrastSource copyWith() => this;

  @override
  _ContrastSource lerp(_ContrastSource? other, double t) =>
      t < 0.5 || other == null ? this : other;
}

/// שמונת צבעי המערכת שערכת ניגודיות קובעת.
@immutable
class WindowsSystemColors {
  const WindowsSystemColors({
    required this.window,
    required this.windowText,
    required this.hotlight,
    required this.grayText,
    required this.highlight,
    required this.highlightText,
    required this.buttonFace,
    required this.buttonText,
  });

  /// "Night sky" של Windows 11, למקרה שהקריאה נכשלת.
  static const WindowsSystemColors nightSky = WindowsSystemColors(
    window: Color(0xFF000000),
    windowText: Color(0xFFFFFFFF),
    hotlight: Color(0xFF8080FF),
    grayText: Color(0xFFA6A6A6),
    highlight: Color(0xFFD6B4FD),
    highlightText: Color(0xFF2B2B2B),
    buttonFace: Color(0xFF000000),
    buttonText: Color(0xFFFFEE32),
  );

  /// רקע (COLOR_WINDOW) וטקסט (COLOR_WINDOWTEXT).
  final Color window;
  final Color windowText;

  /// קישור (COLOR_HOTLIGHT).
  final Color hotlight;

  /// טקסט מושבת (COLOR_GRAYTEXT).
  final Color grayText;

  /// בחירה (COLOR_HIGHLIGHT) וטקסט עליה (COLOR_HIGHLIGHTTEXT).
  final Color highlight;
  final Color highlightText;

  /// כפתור (COLOR_3DFACE) וטקסט עליו (COLOR_BTNTEXT).
  final Color buttonFace;
  final Color buttonText;

  /// קריאה ישירה ב-user32 (מיקרו-שניות, בלי COM).
  static WindowsSystemColors read() {
    try {
      Color c(win32.SYS_COLOR_INDEX index) {
        final bgr = win32.GetSysColor(index);
        return Color.fromARGB(
          0xFF,
          bgr & 0xFF,
          (bgr >> 8) & 0xFF,
          (bgr >> 16) & 0xFF,
        );
      }

      return WindowsSystemColors(
        window: c(win32.COLOR_WINDOW),
        windowText: c(win32.COLOR_WINDOWTEXT),
        hotlight: c(win32.COLOR_HOTLIGHT),
        grayText: c(win32.COLOR_GRAYTEXT),
        highlight: c(win32.COLOR_HIGHLIGHT),
        highlightText: c(win32.COLOR_HIGHLIGHTTEXT),
        buttonFace: c(win32.COLOR_3DFACE),
        buttonText: c(win32.COLOR_BTNTEXT),
      );
    } catch (_) {
      return nightSky;
    }
  }

  /// הצבעים על רקע הבחירה: הרקע [highlight] וכל טקסט, קישור וקו
  /// [highlightText], הזוג ש-Windows קובע לבחירה.
  WindowsSystemColors get onHighlight => WindowsSystemColors(
    window: highlight,
    windowText: highlightText,
    hotlight: highlightText,
    grayText: highlightText,
    highlight: highlight,
    highlightText: highlightText,
    buttonFace: highlight,
    buttonText: highlightText,
  );

  /// הבהירות לפי הרקע, לא לפי בחירת בהיר/כהה באפליקציה.
  Brightness get brightness => ThemeData.estimateBrightnessForColor(window);

  /// טקסט על הכפתור, שמצויר על [buttonFace] (בערכה מותאמת הוא יכול להיות
  /// שונה מ-[window]): טקסט הכפתור, או טקסט החלון, הראשון שקריא עליו;
  /// אחרת שחור או לבן, מה שקריא יותר.
  Color get readableButtonText {
    for (final text in [buttonText, windowText]) {
      if (_contrast(text, buttonFace) >= 4.5) return text;
    }
    return _contrast(const Color(0xFF000000), buttonFace) >=
            _contrast(const Color(0xFFFFFFFF), buttonFace)
        ? const Color(0xFF000000)
        : const Color(0xFFFFFFFF);
  }

  static double _contrast(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    return (la > lb ? la + 0.05 : lb + 0.05) /
        (la > lb ? lb + 0.05 : la + 0.05);
  }

  /// כל המשטחים ברקע החלון, הטקסט המשני בצבע הטקסט, קישור ופעולה ראשית
  /// בצבע הקישור, ובחירה בצבעי הבחירה של המערכת.
  ColorScheme toColorScheme() => ColorScheme(
    brightness: brightness,
    primary: hotlight,
    onPrimary: window,
    primaryContainer: window,
    onPrimaryContainer: windowText,
    secondary: hotlight,
    onSecondary: window,
    secondaryContainer: highlight,
    onSecondaryContainer: highlightText,
    tertiary: hotlight,
    onTertiary: window,
    tertiaryContainer: window,
    onTertiaryContainer: windowText,
    error: hotlight,
    onError: window,
    errorContainer: window,
    onErrorContainer: windowText,
    surface: window,
    onSurface: windowText,
    surfaceDim: window,
    surfaceBright: window,
    surfaceContainerLowest: window,
    surfaceContainerLow: window,
    surfaceContainer: window,
    surfaceContainerHigh: window,
    surfaceContainerHighest: window,
    onSurfaceVariant: windowText,
    outline: windowText,
    outlineVariant: windowText,
    shadow: const Color(0x00000000),
    scrim: const Color(0xFF000000),
    inverseSurface: windowText,
    onInverseSurface: window,
    inversePrimary: window,
    surfaceTint: const Color(0x00000000),
  );

  /// המשטחים נבדלים בקו בצבע הטקסט, לא בגוון ([AppSurfaceColors.regionBorder]).
  AppSurfaceColors toSurfaces() => AppSurfaceColors(
    readerBackground: window,
    panelBackground: window,
    topBarBackground: window,
    navPanelBackground: window,
    card: window,
    panelSection: window,
    panelSectionAccent: window,
    panelSectionAccentBorder: windowText,
    cardRowDivider: windowText,
    paneCard: window,
    paneGutter: window,
    warning: windowText,
    onWarning: window,
    warningContainer: window,
    onWarningContainer: windowText,
    verifiedMark: windowText,
    regionBorder: windowText,
    selectedBorder: windowText,
  );

  @override
  bool operator ==(Object other) =>
      other is WindowsSystemColors &&
      other.window == window &&
      other.windowText == windowText &&
      other.hotlight == hotlight &&
      other.grayText == grayText &&
      other.highlight == highlight &&
      other.highlightText == highlightText &&
      other.buttonFace == buttonFace &&
      other.buttonText == buttonText;

  @override
  int get hashCode => Object.hash(
    window,
    windowText,
    hotlight,
    grayText,
    highlight,
    highlightText,
    buttonFace,
    buttonText,
  );
}
