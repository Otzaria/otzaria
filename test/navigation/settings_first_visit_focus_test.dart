import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/view/settings_screen.dart';
import 'package:otzaria/theme/theme_exports.dart';

import '../helpers/memory_settings_cache.dart';
import 'small_screens/small_screens_fixture.dart';

void main() {
  testWidgets('הפתיחה הראשונה של ההגדרות בקיצור ממקדת אותן, והדפדוף גולל', (
    tester,
  ) async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    const size = Size(1280, 800);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final wrap = smallScreenProviders(
      tester,
      screen: SmallScreen.reader,
      size: size,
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
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await settle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.comma);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle();

    final settings = find.byType(MySettingsScreen);
    expect(settings, findsOneWidget);
    final focused = FocusManager.instance.primaryFocus!.context!;
    expect(
      find.ancestor(of: find.byWidget(focused.widget), matching: settings),
      findsOneWidget,
      reason: '${FocusManager.instance.primaryFocus}',
    );
    double offset() => tester
        .stateList<ScrollableState>(
          find.descendant(of: settings, matching: find.byType(Scrollable)),
        )
        .where((scrollable) => scrollable.position.axis == Axis.vertical)
        .map((scrollable) => scrollable.position.pixels)
        .fold(0, (a, b) => a + b);
    expect(offset(), 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await settle();
    expect(offset(), greaterThan(0));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
