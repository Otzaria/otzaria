import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/navigation/nav_rail_column.dart';

import '../helpers/memory_settings_cache.dart';
import 'small_screens/small_screens_fixture.dart';

/// issue #6996 (סעיף 4): כפתור פסים מעל סרגל הניווט הצדי מסתיר אותו ומציג
/// אותו שוב, כמו ב-Gmail. המצב לזמן ההפעלה בלבד, בלי הגדרה.
void main() {
  Future<void> pumpWindow(WidgetTester tester, Size size) async {
    await Settings.init(cacheProvider: MemorySettingsCache());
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
    await tester.pumpAndSettle();
  }

  final hideButton = find.byTooltip('הסתר את סרגל הניווט');
  final showButton = find.byTooltip('הצג את סרגל הניווט');

  testWidgets('כפתור הפסים מסתיר את הסרגל ומחזיר אותו', (tester) async {
    await pumpWindow(tester, const Size(1280, 800));

    expect(find.byType(NavRailColumn), findsOneWidget);
    expect(hideButton, findsOneWidget);
    // הכפתור בפינה, ישר מעל הסרגל.
    final rail = tester.getRect(find.byType(NavRailColumn));
    final button = tester.getCenter(hideButton);
    expect(button.dx, inInclusiveRange(rail.left, rail.right));
    expect(button.dy, lessThan(rail.top));

    await tester.tap(hideButton);
    await tester.pumpAndSettle();
    expect(find.byType(NavRailColumn), findsNothing);
    expect(hideButton, findsNothing);
    // הכפתור נשאר באותו מקום, ומחזיר את הסרגל.
    expect(showButton, findsOneWidget);

    await tester.tap(showButton);
    await tester.pumpAndSettle();
    expect(find.byType(NavRailColumn), findsOneWidget);
    expect(hideButton, findsOneWidget);
  });

  testWidgets('הכפתור הוא כפתור נגיש עם שם, שמקבל פוקוס', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpWindow(tester, const Size(1280, 800));
    expect(
      tester.getSemantics(hideButton),
      matchesSemantics(
        tooltip: 'הסתר את סרגל הניווט',
        isButton: true,
        hasTapAction: true,
        hasFocusAction: true,
        isFocusable: true,
        hasEnabledState: true,
        isEnabled: true,
      ),
    );
    handle.dispose();
  });

  testWidgets('במסך מלא הסרגל והכפתור מוסתרים', (tester) async {
    await pumpWindow(tester, const Size(1280, 800));
    final fullscreen = tester
        .element(find.byType(MainWindowScreen))
        .read<WindowFullscreenCubit>();
    fullscreen.syncFromWindow(true);
    await tester.pumpAndSettle();
    expect(find.byType(NavRailColumn), findsNothing);
    expect(hideButton, findsNothing);
    expect(showButton, findsNothing);
  });

  testWidgets('בחלון צר (סרגל תחתון) אין כפתור פסים', (tester) async {
    await pumpWindow(tester, const Size(360, 640));
    expect(find.byType(NavRailColumn), findsNothing);
    expect(hideButton, findsNothing);
    expect(showButton, findsNothing);
  });
}
