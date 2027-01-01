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
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/theme/theme_exports.dart';

import '../helpers/memory_settings_cache.dart';
import '../support/golden_fonts.dart';
import 'small_screens/small_screens_fixture.dart';

void main() {
  setUpAll(loadGoldenFonts);

  testWidgets(
    'אחרי שינוי גודל החלון הריחוף אינו מציג תמונה בפריסה הישנה (issue #7443)',
    (tester) async {
      await Settings.init(cacheProvider: MemorySettingsCache());
      const size = Size(1280, 800);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final keys = AppWindowKeys(id: const AppWindowId('thumbnail-resize'));
      addTearDown(keys.tabThumbnails.dispose);
      final wrap = smallScreenProviders(
        tester,
        screen: SmallScreen.reader,
        size: size,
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
      final tab = context.read<TabsBloc>().state.currentTab!;
      final nav = context.read<NavigationBloc>();

      Future<ui.Image?> leaveReader() async {
        nav.add(const NavigateToScreen(Screen.settings));
        ui.Image? image;
        for (var i = 0; i < 100 && image == null; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
          image = keys.tabThumbnails.cloneFor(tab);
        }
        addTearDown(() => image?.dispose());
        await tester.pumpAndSettle();
        return image;
      }

      // צילום בעזיבת מסך העיון, בחלון הרחב: לרוחב.
      final wide = await leaveReader();
      expect(wide, isNotNull);
      expect(wide!.width > wide.height, isTrue);

      // החלון מצטמצם לצר וגבוה; התוכן שצולם כבר אינו מה שיוצג בכרטיסייה.
      tester.view.physicalSize = const Size(900, 1100);
      await tester.pumpAndSettle();
      final stale = keys.tabThumbnails.cloneFor(tab);
      addTearDown(() => stale?.dispose());
      expect(stale, isNull);
      expect(keys.tabThumbnails.bytes, 0);

      // חזרה לעיון ועזיבה מחדש — צילום חדש, בפריסה של החלון הנוכחי.
      nav.add(const NavigateToScreen(Screen.reading));
      await tester.pumpAndSettle();
      final narrow = await leaveReader();
      expect(narrow, isNotNull);
      expect(narrow!.height > narrow.width, isTrue);
    },
  );
}
