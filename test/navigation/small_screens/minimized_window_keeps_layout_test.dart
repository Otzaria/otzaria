// חלון ממוזער ב-Windows מקבל מהמנוע גודל 0×0 (issue #5994): קודם האפליקציה
// נבנתה מחדש בגודל הזה, החליפה לצפיפות קומפקטית ולניווט צדדי, פירקה את התוכן
// הגלוי ובנתה את כולו שוב בשחזור.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/theme/theme_exports.dart';

import '../../helpers/memory_settings_cache.dart';
import 'small_screens_fixture.dart';

void main() {
  Future<List<String>> pumpApp(
    WidgetTester tester, {
    required SmallScreen screen,
    required Size size,
  }) async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final wrap = smallScreenProviders(tester, screen: screen, size: size);
    final themeEvents = <String>[];
    final previousPrint = debugPrint;
    debugPrint = (message, {wrapWidth}) {
      if (message == 'PluginRuntimeDispatcher: Dispatching theme.changed') {
        themeEvents.add(message!);
      }
    };
    addTearDown(() => debugPrint = previousPrint);
    final cs = AppThemeData.createColorScheme(
      AppSeedColors.defaultLight,
      Brightness.light,
    );
    // כמו App: ערכת הנושא בצפיפות שבפועל, בלי בחירה.
    await tester.pumpWidget(
      wrap(
        SmallWindowBuilder(
          builder: (isSmall) => MaterialApp(
            localizationsDelegates: const [
              GlobalCupertinoLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
            ],
            supportedLocales: const [Locale('he', 'IL')],
            locale: const Locale('he', 'IL'),
            theme: AppThemeData.light(
              cs,
              compactMenuMode: SettingsState.initial().compactMenuModeFor(
                isSmallWindow: isSmall,
              ),
            ),
            home: const MainWindowScreen(),
          ),
        ),
      ),
    );
    await settle(tester);
    return themeEvents;
  }

  /// מזעור ושחזור; מחזיר כמה אלמנטים מהעץ שלפני המזעור פורקו.
  Future<int> minimizeAndRestore(WidgetTester tester, Size size) async {
    final before = tester.allElements.toList();
    tester.view.physicalSize = Size.zero;
    await settle(tester);
    tester.view.physicalSize = size;
    await settle(tester);
    return before.where((element) => !element.mounted).length;
  }

  for (final screen in [SmallScreen.reader, SmallScreen.search]) {
    testWidgets('מזעור ושחזור של חלון רחב לא בונים מחדש דבר ($screen)', (
      tester,
    ) async {
      const size = Size(1280, 800);
      final themeEvents = await pumpApp(tester, screen: screen, size: size);
      final density = AppDensity.of(
        tester.element(find.byType(MainWindowScreen)),
      );
      final atStart = themeEvents.length;

      expect(await minimizeAndRestore(tester, size), 0);
      expect(themeEvents.length, atStart, reason: 'הצפיפות לא התהפכה');
      expect(
        AppDensity.of(tester.element(find.byType(MainWindowScreen))),
        density,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('מזעור חלון צר משאיר את הסרגל התחתון ואת התוכן', (tester) async {
    const size = Size(500, 900);
    final themeEvents = await pumpApp(
      tester,
      screen: SmallScreen.reader,
      size: size,
    );
    final bar = tester.element(find.byType(NavigationBar));
    final atStart = themeEvents.length;

    expect(await minimizeAndRestore(tester, size), 0);
    expect(bar.mounted, isTrue);
    expect(themeEvents.length, atStart);
    expect(tester.takeException(), isNull);
  });

  testWidgets('שינוי ערכת נושא בזמן המזעור שולח לתוספים את הצפיפות שמוצגת', (
    tester,
  ) async {
    const size = Size(1280, 800);
    final themeEvents = await pumpApp(
      tester,
      screen: SmallScreen.reader,
      size: size,
    );
    final settings = tester
        .element(find.byType(MainWindowScreen))
        .read<SettingsBloc>();
    tester.view.physicalSize = Size.zero;
    await settle(tester);
    // למשל מחלון שני: theme.changed נשלח בזמן שהחלון הזה ממוזער.
    // ignore: invalid_use_of_visible_for_testing_member
    settings.emit(settings.state.copyWith(seedColor: Colors.teal));
    await settle(tester);
    tester.view.physicalSize = size;
    await settle(tester);
    final atRestore = themeEvents.length;

    // הצפיפות שבפועל מתהפכת לקומפקטית: התוספים חייבים לשמוע על זה.
    tester.view.physicalSize = const Size(1200, 450);
    await settle(tester);
    expect(themeEvents.length, atRestore + 1);
    expect(tester.takeException(), isNull);
  });
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
