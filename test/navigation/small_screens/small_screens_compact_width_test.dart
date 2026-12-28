// המסכים העיקריים בחלון הראשי האמיתי במצומצם, בחלונות צרים: הכלים צרים יותר
// (AppDensity.widthOf), בלי גלישה ובלי שגיאות פריסה.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tools/tools_launcher_controller.dart';
import 'package:otzaria/tools/view/tools_launcher_panel.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../support/golden_fonts.dart';
import 'small_screens_fixture.dart';

const _sizes = {
  '640×800': Size(640, 800),
  '800×600': Size(800, 600),
  '1000×600': Size(1000, 600),
};

Future<void> _loadFonts() async {
  await loadGoldenFonts();
  // הפלטפורמה בבדיקה היא Android, וערכת הנושא מבקשת Roboto: אותו גופן ממשק.
  final roboto = FontLoader('Roboto')
    ..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'));
  await roboto.load();
}

Future<void> _pump(WidgetTester tester, SmallScreen screen, Size size) async {
  await Settings.init(cacheProvider: MemorySettingsCache());
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final wrap = smallScreenProviders(
    tester,
    screen: screen,
    size: size,
    compactMenuMode: true,
  );
  final cs = AppThemeData.createColorScheme(
    AppSeedColors.defaultLight,
    Brightness.light,
  );
  await tester.pumpWidget(
    wrap(
      MaterialApp(
        localizationsDelegates: const [
          GlobalCupertinoLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: const [Locale('he', 'IL')],
        locale: const Locale('he', 'IL'),
        theme: AppThemeData.light(cs, compactMenuMode: true),
        home: const MainWindowScreen(),
      ),
    ),
  );
  await _settle(tester);
}

/// פריימים קצובים ולא pumpAndSettle: יש במסכים אנימציות שלא נגמרות.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUpAll(_loadFonts);

  for (final MapEntry(key: name, value: size) in _sizes.entries) {
    group(name, () {
      for (final screen in [
        SmallScreen.home,
        SmallScreen.reader,
        SmallScreen.search,
        SmallScreen.settings,
      ]) {
        testWidgets('${screen.name}: בלי גלישה', (tester) async {
          await _pump(tester, screen, size);
          expect(tester.takeException(), isNull);
          expect(find.byType(MainWindowScreen), findsOneWidget);
        });
      }

      testWidgets('לוח הכלים: בלי גלישה', (tester) async {
        await _pump(tester, SmallScreen.home, size);
        ToolsLauncherController.instance.open();
        await _settle(tester);
        expect(tester.takeException(), isNull);
        final panel = find.byType(ToolsLauncherPanel);
        expect(panel, findsOneWidget);
        expect(
          tester.getSize(panel).width,
          AppDensity.widthOf(tester.element(panel), 440),
        );
      });
    });
  }
}
