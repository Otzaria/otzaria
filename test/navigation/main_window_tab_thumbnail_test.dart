import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/navigation/view/reading_tab_strip.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/theme/theme_exports.dart';

import '../helpers/memory_settings_cache.dart';
import '../support/golden_fonts.dart';
import 'small_screens/small_screens_fixture.dart';

void main() {
  setUpAll(loadGoldenFonts);

  for (final side in [false, true]) {
    for (final screen in [SmallScreen.reader, SmallScreen.search]) {
      testWidgets(
        'leaving ${screen.name} captures the tab (side tabs: $side)',
        (
          tester,
        ) async {
          await Settings.init(cacheProvider: MemorySettingsCache());
          const size = Size(1280, 800);
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final keys = AppWindowKeys(id: const AppWindowId('thumbnail-window'));
          addTearDown(keys.tabThumbnails.dispose);
          final wrap = smallScreenProviders(
            tester,
            screen: screen,
            size: size,
            readingTabsPlacement: side
                ? SettingsRepository.readingTabsPlacementSide
                : SettingsRepository.readingTabsPlacementTop,
            windowKeys: keys,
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
                  AppThemeData.createColorScheme(
                    AppSeedColors.defaultLight,
                    Brightness.light,
                  ),
                  compactMenuMode: false,
                ).copyWith(platform: TargetPlatform.windows),
                home: const MainWindowScreen(),
              ),
            ),
          );
          for (var i = 0; i < 10; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          final context = tester.element(find.byType(MainWindowScreen));
          final tabs = context.read<TabsBloc>();
          final nav = context.read<NavigationBloc>();
          final tab = tabs.state.currentTab!;
          final strip = tester.widget<ReadingTabStrip>(
            find.byType(ReadingTabStrip),
          );
          expect(strip.axis, side ? Axis.vertical : Axis.horizontal);
          expect(keys.tabThumbnails.cloneFor(tab), isNull);
          if (screen == SmallScreen.reader) {
            nav.add(const NavigateToScreen(Screen.search));
            for (var i = 0; i < 5; i++) {
              await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 10)),
              );
              await tester.pump();
            }
            final sharedPageImage = keys.tabThumbnails.cloneFor(tab);
            addTearDown(() => sharedPageImage?.dispose());
            expect(sharedPageImage, isNull);
          }

          nav.add(NavigateToScreen(side ? Screen.settings : Screen.settings));
          ui.Image? image;
          for (var i = 0; i < 100 && image == null; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
            await tester.pump();
            image = keys.tabThumbnails.cloneFor(tab);
          }
          addTearDown(() => image?.dispose());

          expect(image, isNotNull);
          expect(keys.tabThumbnails.length, 1);

          await tester.pumpAndSettle();
          tabs.add(RemoveTab(tab));
          await tester.pumpAndSettle();
          expect(keys.tabThumbnails.cloneFor(tab), isNull);
          expect(keys.tabThumbnails.bytes, 0);
        },
      );
    }
  }
}
