// readingLayoutWidthOf מחשב את רוחב הקורא מההגדרות, לפני שהקורא מוצג. כאן הוא מושווה
// לרוחב שהחלון הראשי האמיתי נותן לקורא, כדי ששינוי בעמודות לא יפריד ביניהם.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_controller.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/utils/ui/reading_left_pane_policy.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../support/golden_fonts.dart';
import 'small_screens_fixture.dart';

void main() {
  setUpAll(loadGoldenFonts);

  for (final size in const [
    Size(1280, 800),
    Size(960, 1080),
    Size(840, 900),
    Size(860, 700),
    Size(873, 412),
    Size(780, 800),
    Size(683, 768),
    Size(640, 360),
  ]) {
    for (final placement in [
      SettingsRepository.readingTabsPlacementTop,
      SettingsRepository.readingTabsPlacementSide,
    ]) {
      for (final compact in [null, true]) {
        testWidgets(
          '${size.width}×${size.height}, כרטיסיות $placement, '
          '${compact == null ? 'אוטומטי' : 'מצומצם'}',
          (tester) async {
            await Settings.init(cacheProvider: MemorySettingsCache());
            await Settings.setValue(
              SettingsRepository.keyReadingTabsPlacement,
              placement,
            );
            await Settings.setValue(
              SettingsRepository.keyCompactMenuMode,
              compact,
            );
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            final wrap = smallScreenProviders(
              tester,
              screen: SmallScreen.reader,
              size: size,
              compactMenuMode: compact,
              readingTabsPlacement: placement,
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
                  theme: AppThemeData.light(
                    ColorScheme.fromSeed(seedColor: Colors.brown),
                    compactMenuMode: compact ?? AppDensity.isSmallWindow(size),
                  ),
                  home: const MainWindowScreen(),
                ),
              ),
            );
            for (var i = 0; i < 10; i++) {
              await tester.pump(const Duration(milliseconds: 100));
            }
            final reader = find.byType(NavSidePanel).first;
            final context = tester.element(reader);
            // הרוחב שהחלונית (300) חוסכת במצומצם נוסף לרוחב הקורא.
            final saved = 300 * (1 - AppDensity.widthScaleOf(context));
            void expectSameWidth(String reason) => expect(
              readingLayoutWidthOf(context),
              closeTo(tester.getSize(reader).width + saved, 0.01),
              reason: reason,
            );
            expectSameWidth('בלי חלונית נעוצה');

            final flyouts = TitleBarFlyoutController.of(context);
            addTearDown(() {
              if (flyouts.isPinned) flyouts.togglePin();
              flyouts.close();
            });
            flyouts
              ..togglePin()
              ..open(TitleBarFlyout.history);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 500));
            expectSameWidth('ההיסטוריה נעוצה ליד הקורא');
          },
        );
      }
    }
  }
}
