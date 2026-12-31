import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_surface_colors.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/theme/windows_contrast_theme.dart';

/// ערכות הניגודיות המובנות של Windows 11 (הגדרות > נגישות > ערכות ניגודיות),
/// וערכה מותאמת בצהוב על שחור.
const Map<String, WindowsSystemColors> _themes = {
  'Aquatic': WindowsSystemColors(
    window: Color(0xFF202020),
    windowText: Color(0xFFFFFFFF),
    hotlight: Color(0xFF75E9FC),
    grayText: Color(0xFFA6A6A6),
    highlight: Color(0xFF8EE3F0),
    highlightText: Color(0xFF263B50),
    buttonFace: Color(0xFF202020),
    buttonText: Color(0xFFFFFFFF),
  ),
  'Desert': WindowsSystemColors(
    window: Color(0xFFFFFAEF),
    windowText: Color(0xFF3D3D3D),
    hotlight: Color(0xFF1C5E75),
    grayText: Color(0xFF676767),
    highlight: Color(0xFF903909),
    highlightText: Color(0xFFFFF5E3),
    buttonFace: Color(0xFFFFFAEF),
    buttonText: Color(0xFF202020),
  ),
  'Dusk': WindowsSystemColors(
    window: Color(0xFF2D3236),
    windowText: Color(0xFFFFFFFF),
    hotlight: Color(0xFF70EBDE),
    grayText: Color(0xFFA6A6A6),
    highlight: Color(0xFFA1BFDE),
    highlightText: Color(0xFF212D3B),
    buttonFace: Color(0xFF2D3236),
    buttonText: Color(0xFFB6F6F0),
  ),
  'Night sky': WindowsSystemColors.nightSky,
  'black + yellow': WindowsSystemColors(
    window: Color(0xFF000000),
    windowText: Color(0xFFFFFF00),
    hotlight: Color(0xFF8080FF),
    grayText: Color(0xFFA6A6A6),
    highlight: Color(0xFFFFFF00),
    highlightText: Color(0xFF000000),
    buttonFace: Color(0xFF000000),
    buttonText: Color(0xFFFFFF00),
  ),
};

double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

/// האפליקציה כמו ב-app.dart: ערכת האפליקציה, וערכת הניגודיות לפי הדגל.
Widget _app({
  required bool highContrast,
  required ThemeMode themeMode,
  required void Function(ThemeData) onTheme,
}) {
  final light = AppThemeData.light(
    AppThemeData.createColorScheme(const Color(0xFF6750A4), Brightness.light),
    compactMenuMode: false,
  );
  final dark = AppThemeData.dark(
    AppThemeData.createColorScheme(const Color(0xFF6750A4), Brightness.dark),
    compactMenuMode: false,
  );
  return MediaQuery(
    data: MediaQueryData(highContrast: highContrast),
    child: Builder(
      builder: (context) => MaterialApp(
        theme: light,
        darkTheme: dark,
        highContrastTheme: WindowsContrastTheme.themeFor(
          context,
          compactMenuMode: false,
        ),
        highContrastDarkTheme: WindowsContrastTheme.themeFor(
          context,
          compactMenuMode: false,
        ),
        themeMode: themeMode,
        home: Builder(
          builder: (context) {
            onTheme(Theme.of(context));
            return const SizedBox.shrink();
          },
        ),
      ),
    ),
  );
}

void main() {
  tearDown(() {
    WindowsContrastTheme.debugIsWindows = null;
    WindowsContrastTheme.debugColors = null;
  });

  testWidgets(
    'Windows contrast theme on: the app takes the system colours, also over its dark choice',
    (tester) async {
      WindowsContrastTheme.debugIsWindows = true;
      final desert = _themes['Desert']!;
      WindowsContrastTheme.debugColors = desert;
      late ThemeData theme;
      await tester.pumpWidget(
        _app(
          highContrast: true,
          themeMode: ThemeMode.dark,
          onTheme: (t) => theme = t,
        ),
      );
      final cs = theme.colorScheme;
      // Desert הוא בהיר: הבהירות לפי הרקע, לא לפי "כהה" של האפליקציה.
      expect(cs.brightness, Brightness.light);
      expect(cs.surface, desert.window);
      expect(cs.onSurface, desert.windowText);
      expect(cs.onSurfaceVariant, desert.windowText);
      expect(cs.primary, desert.hotlight);
      expect(cs.secondaryContainer, desert.highlight);
      expect(cs.onSecondaryContainer, desert.highlightText);
      expect(theme.disabledColor, desert.grayText);
      final surfaces = theme.extension<AppSurfaceColors>()!;
      expect(surfaces.readerBackground, desert.window);
      expect(surfaces.topBarBackground, desert.window);
      // המשטחים כבר לא נבדלים בגוון, ולכן קו בצבע הטקסט ביניהם.
      expect(surfaces.regionBorder, desert.windowText);
      expect(theme.dialogTheme.shape, isA<RoundedRectangleBorder>());
      expect(
        (theme.dialogTheme.shape! as RoundedRectangleBorder).side.color,
        desert.windowText,
      );
    },
  );

  testWidgets(
    'switching the Windows option off returns exactly the app theme',
    (
      tester,
    ) async {
      WindowsContrastTheme.debugIsWindows = true;
      WindowsContrastTheme.debugColors = WindowsSystemColors.nightSky;
      late ThemeData on;
      late ThemeData off;
      await tester.pumpWidget(
        _app(
          highContrast: true,
          themeMode: ThemeMode.light,
          onTheme: (t) => on = t,
        ),
      );
      await tester.pumpWidget(
        _app(
          highContrast: false,
          themeMode: ThemeMode.light,
          onTheme: (t) => off = t,
        ),
      );
      await tester.pumpAndSettle();
      expect(on.colorScheme.surface, const Color(0xFF000000));
      final appLight = AppThemeData.createColorScheme(
        const Color(0xFF6750A4),
        Brightness.light,
      );
      expect(off.colorScheme, appLight);
      expect(AppSurfaces.headingTone(off.colorScheme, 'h4'), isNotNull);
    },
  );

  testWidgets(
    'other systems keep what they have when their contrast flag is on',
    (
      tester,
    ) async {
      WindowsContrastTheme.debugIsWindows = false;
      WindowsContrastTheme.debugColors = WindowsSystemColors.nightSky;
      late ThemeData theme;
      await tester.pumpWidget(
        _app(
          highContrast: true,
          themeMode: ThemeMode.light,
          onTheme: (t) => theme = t,
        ),
      );
      expect(
        theme.colorScheme,
        AppThemeData.createColorScheme(
          const Color(0xFF6750A4),
          Brightness.light,
        ),
      );
    },
  );

  testWidgets(
    'a change between two contrast themes (WM_SYSCOLORCHANGE) bumps the revision',
    (tester) async {
      WindowsContrastTheme.debugIsWindows = true;
      WindowsContrastTheme.debugColors = WindowsSystemColors.nightSky;
      await tester.pumpWidget(
        _app(highContrast: true, themeMode: ThemeMode.light, onTheme: (_) {}),
      );
      final before = WindowsContrastTheme.revision.value;
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'otzaria/system_colors',
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('changed'),
        ),
        (_) {},
      );
      expect(WindowsContrastTheme.revision.value, before + 1);
    },
  );

  for (final MapEntry(key: name, value: colors) in _themes.entries) {
    test('$name: text keeps the contrast of the Windows theme', () {
      final theme = WindowsContrastTheme.build(colors, compactMenuMode: false);
      final cs = theme.colorScheme;
      expect(
        cs.brightness,
        ThemeData.estimateBrightnessForColor(colors.window),
      );
      final windowContrast = _contrast(colors.windowText, colors.window);
      // טקסט, טקסט משני וכותרות בכל הרמות: בדיוק הניגודיות של Windows.
      expect(_contrast(cs.onSurface, cs.surface), windowContrast);
      expect(_contrast(cs.onSurfaceVariant, cs.surface), windowContrast);
      for (final tag in ['h1', 'h3', 'h4', 'h6']) {
        expect(AppSurfaces.headingTone(cs, tag), isNull, reason: tag);
      }
      // קישור: צבע הקישור של Windows, גם כשהוא לא רווי.
      expect(AppSurfaces.readerLink(cs), colors.hotlight);
      // תוצאת החיפוש הנוכחית: צבעי הבחירה של Windows.
      expect(AppSurfaces.searchHitCurrentBackground(cs), colors.highlight);
      expect(AppSurfaces.searchHitCurrent(cs), colors.highlightText);
      // שורה עם רקע שקוף (סימון, הדגשה זמנית, בחירת טקסט): לפחות AA.
      for (final tint in [
        AppSurfaces.permanentMark(cs),
        AppSurfaces.highlightedLineBackground(cs),
        AppThemeData.textSelection(cs),
      ]) {
        final background = Color.alphaBlend(tint, colors.window);
        expect(
          _contrast(cs.onSurface, background),
          greaterThanOrEqualTo(4.5),
          reason: '$tint',
        );
      }
      expect(
        _contrast(colors.readableButtonText, colors.window),
        greaterThanOrEqualTo(4.5),
      );
    });
  }

  group('טקסט הכפתור על צבע הכפתור (rev8583 1)', () {
    // ערכות מותאמות שבהן הכפתור (COLOR_3DFACE) שונה מהרקע (COLOR_WINDOW)
    const custom = {
      // טקסט הכפתור קריא על הרקע, לא על הכפתור
      'button text only on window': WindowsSystemColors(
        window: Color(0xFF000000),
        windowText: Color(0xFFFFFFFF),
        hotlight: Color(0xFF8080FF),
        grayText: Color(0xFFA6A6A6),
        highlight: Color(0xFFFFFF00),
        highlightText: Color(0xFF000000),
        buttonFace: Color(0xFFFFFFFF),
        buttonText: Color(0xFFFFFF00),
      ),
      // טקסט הכפתור קריא על הכפתור, לא על הרקע
      'button text only on buttonFace': WindowsSystemColors(
        window: Color(0xFFFFFFFF),
        windowText: Color(0xFF000000),
        hotlight: Color(0xFF0000C0),
        grayText: Color(0xFF606060),
        highlight: Color(0xFF000080),
        highlightText: Color(0xFFFFFFFF),
        buttonFace: Color(0xFF000000),
        buttonText: Color(0xFFFFFFFF),
      ),
      // גם טקסט החלון לא קריא על הכפתור
      'neither on buttonFace': WindowsSystemColors(
        window: Color(0xFFFFFFFF),
        windowText: Color(0xFF000000),
        hotlight: Color(0xFF0000C0),
        grayText: Color(0xFF606060),
        highlight: Color(0xFF000080),
        highlightText: Color(0xFFFFFFFF),
        buttonFace: Color(0xFF202020),
        buttonText: Color(0xFF303030),
      ),
    };
    for (final MapEntry(key: name, value: colors) in {
      ..._themes,
      ...custom,
    }.entries) {
      test(name, () {
        expect(
          _contrast(colors.readableButtonText, colors.buttonFace),
          greaterThanOrEqualTo(4.5),
        );
        // הכפתור המצויר: הטקסט שלו על הרקע שלו
        final style = WindowsContrastTheme.build(
          colors,
          compactMenuMode: false,
        ).outlinedButtonTheme.style!;
        final background = style.backgroundColor!.resolve({})!;
        expect(background, colors.buttonFace);
        expect(
          _contrast(style.foregroundColor!.resolve({})!, background),
          greaterThanOrEqualTo(4.5),
        );
        // טקסט הכפתור של המערכת נשמר כשהוא קריא על הכפתור
        if (_contrast(colors.buttonText, colors.buttonFace) >= 4.5) {
          expect(colors.readableButtonText, colors.buttonText);
        }
      });
    }
  });

  group('בחירת טקסט בערכת ניגודיות (rev8583 2)', () {
    for (final MapEntry(key: name, value: colors) in _themes.entries) {
      test('$name: טקסט וקישור קריאים על הבחירה', () {
        final theme = WindowsContrastTheme.build(
          colors,
          compactMenuMode: false,
        );
        final selection = theme.textSelectionTheme.selectionColor!;
        final background = Color.alphaBlend(selection, colors.window);
        expect(
          _contrast(colors.windowText, background),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrast(colors.hotlight, background),
          greaterThanOrEqualTo(4.5),
        );
        // הבחירה נראית: לא שקופה לגמרי כשיש גוון שמחזיק את שני הזוגות
        expect(selection, WindowsContrastTheme.lineTint(theme.colorScheme));
      });
    }

    test('בלי ערכת ניגודיות הבחירה לא השתנתה', () {
      for (final brightness in Brightness.values) {
        final cs = AppThemeData.createColorScheme(
          const Color(0xFF6750A4),
          brightness,
        );
        final theme = brightness == Brightness.light
            ? AppThemeData.light(cs, compactMenuMode: false)
            : AppThemeData.dark(cs, compactMenuMode: false);
        expect(
          theme.textSelectionTheme.selectionColor,
          cs.primary.withValues(
            alpha: brightness == Brightness.dark ? 0.28 : 0.38,
          ),
        );
      }
    });
  });

  test('שני חלונות, צפוף ורגיל, נבנים לסירוגין (rev8583 3)', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const colors = WindowsSystemColors.nightSky;
    bool compactOf(ThemeData theme) =>
        theme.extension<AppMenuMetrics>()!.compactMenus;

    final compact = WindowsContrastTheme.build(colors, compactMenuMode: true);
    final normal = WindowsContrastTheme.build(colors, compactMenuMode: false);
    expect(compactOf(compact), isTrue);
    expect(compactOf(normal), isFalse);
    for (var turn = 0; turn < 2; turn++) {
      // מה שעל שורה נבחרת בכל חלון: בצפיפות של אותו חלון
      final onCompact = WindowsContrastTheme.onSelected(compact);
      final onNormal = WindowsContrastTheme.onSelected(normal);
      expect(compactOf(onCompact), isTrue, reason: 'turn $turn');
      expect(compactOf(onNormal), isFalse, reason: 'turn $turn');
      expect(onCompact.colorScheme.surface, colors.highlight);
      expect(onNormal.colorScheme.surface, colors.highlight);
      // ובנייה חוזרת של חלון לא זורקת את הערכה של החלון האחר
      expect(
        WindowsContrastTheme.build(colors, compactMenuMode: true),
        same(compact),
      );
      expect(
        WindowsContrastTheme.build(colors, compactMenuMode: false),
        same(normal),
      );
      expect(WindowsContrastTheme.onSelected(compact), same(onCompact));
    }
    expect(WindowsContrastTheme.isContrastScheme(compact.colorScheme), isTrue);
    expect(
      WindowsContrastTheme.isContrastScheme(
        WindowsContrastTheme.onSelected(normal).colorScheme,
      ),
      isTrue,
    );
  });
}
