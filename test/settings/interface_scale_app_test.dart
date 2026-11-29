import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/app.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/navigation/view/tab_search_menu.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';
import 'package:otzaria/settings/panels/reading_settings_panel.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/app_display_scale.dart';
import 'package:otzaria/tour/tour_target_keys.dart';
import 'package:otzaria/widgets/layout/context_overlay_panel.dart';

import '../navigation/small_screens/small_screens_fixture.dart';
import '../test_helpers/memory_cache_provider.dart';
import '../support/golden_fonts.dart';

void main() {
  setUpAll(loadGoldenFonts);
  final scenarios = [
    for (final width in [1280.0, 800.0, 420.0])
      for (final screen in [
        SmallScreen.home,
        SmallScreen.reader,
        SmallScreen.search,
        SmallScreen.settings,
      ])
        (width: width, screen: screen, compact: null),
    // 433.5 / 1.5 = 289: גבול הרוחב השמור בכותרת, בשתי צפיפויות.
    for (final compact in [true, false])
      (width: 433.5, screen: SmallScreen.reader, compact: compact),
    (width: 420.0, screen: SmallScreen.reader, compact: false),
  ];
  for (final scenario in scenarios) {
    final (:width, :screen, :compact) = scenario;
    testWidgets(
      'App אמיתי: $screen ברוחב $width בצפיפות $compact ושינוי קנה מידה חי',
      (
        tester,
      ) async {
        await Settings.init(cacheProvider: MemoryCacheProvider());
        final repository = SettingsRepository();
        await repository.updateOfflineMode(true);
        await repository.updateCompactMenuMode(compact);
        final bloc = SettingsBloc(
          repository: repository,
          initialSettings: repository.readSettings(),
        );
        addTearDown(bloc.close);
        final size = Size(width, 900);
        tester.view.physicalSize = size * 1.5;
        tester.view.devicePixelRatio = 1.5;
        addTearDown(tester.view.reset);
        final wrap = smallScreenProviders(tester, screen: screen, size: size);
        DeviceChrome.debugMobileOverride = false;
        await tester.pumpWidget(
          wrap(
            BlocProvider<SettingsBloc>.value(value: bloc, child: const App()),
          ),
        );
        Future<void> settle() async {
          for (var frame = 0; frame < 10; frame++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
        }

        await settle();
        final initial = tester.state(find.byType(MainWindowScreen));
        final initialRoute = tester
            .element(find.byType(MainWindowScreen))
            .read<NavigationBloc>()
            .state
            .currentScreen;
        final readingFont = bloc.state.fontSize;
        final commentaryFont = bloc.state.commentatorsFontSize;
        for (final percent in [150, 125, 100]) {
          bloc.add(UpdateInterfaceScalePercent(percent));
          await settle();
          final context = tester.element(find.byType(MainWindowScreen));
          expect(
            MediaQuery.sizeOf(context).width,
            closeTo(width * 100 / percent, .001),
          );
          expect(
            MediaQuery.devicePixelRatioOf(context),
            closeTo(1.5 * percent / 100, .001),
          );
          expect(
            AppDensity.of(context).isCompact,
            compact ?? width * 100 / percent < 600,
          );
          expect(tester.state(find.byType(MainWindowScreen)), same(initial));
          expect(
            context.read<NavigationBloc>().state.currentScreen,
            initialRoute,
          );
          expect(bloc.state.fontSize, readingFont);
          expect(bloc.state.commentatorsFontSize, commentaryFont);
          expect(find.byType(AppDisplayScale), findsOneWidget);
          expect(tester.takeException(), isNull);
          if (screen == SmallScreen.reader &&
              width <= 433.5 &&
              percent == 150) {
            final tabSearch = find.byType(TabSearchButton);
            final readingSettings = find.byKey(
              TourTargetKeys.of(context).readingSettingsButton,
            );
            expect(tabSearch, findsOneWidget);
            expect(readingSettings, findsOneWidget);
            for (final button in [tabSearch, readingSettings]) {
              final rect = tester.getRect(button);
              expect(rect.left, greaterThanOrEqualTo(0));
              expect(rect.right, lessThanOrEqualTo(width));
              expect(rect.width, greaterThanOrEqualTo(28 * 1.5));
            }
            await tester.tap(tabSearch);
            await settle();
            expect(isTabSearchMenuOnTop(context), isTrue);
            await tester.tapAt(Offset(width / 2, 880));
            await settle();
            expect(isTabSearchMenuOnTop(context), isFalse);

            await tester.tap(readingSettings);
            await settle();
            expect(find.byType(ReadingSettingsPanel), findsOneWidget);
            final panel = find.ancestor(
              of: find.byType(ReadingSettingsPanel),
              matching: find.byType(ContextOverlayPanel),
            );
            expect(tester.widget<ContextOverlayPanel>(panel).isOpen, isTrue);
            expect(tester.takeException(), isNull);
            await tester.tap(
              find.descendant(
                of: panel,
                matching: find.byTooltip(context.settingsText('סגור')),
              ),
            );
            await settle();
            expect(tester.widget<ContextOverlayPanel>(panel).isOpen, isFalse);
          }
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }
}
