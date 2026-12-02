import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

import '../helpers/memory_settings_cache.dart';
import 'small_screens/small_screens_fixture.dart';

/// issue #6575: כשהתצוגה "לפי המערכת" והמערכת עוברת לכהה, גם התוספים צריכים
/// לקבל theme.changed — לא רק כשמשנים ידנית את מצב התוכנה.
void main() {
  Future<List<String>> topicsAfterSystemBrightnessChange(
    WidgetTester tester, {
    required bool followSystemTheme,
  }) async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    final repository = SettingsRepository();
    await repository.updateOfflineMode(true);
    await repository.updateFollowSystemTheme(followSystemTheme);
    final bloc = SettingsBloc(
      repository: repository,
      initialSettings: repository.readSettings(),
    );
    expect(bloc.state.followSystemTheme, followSystemTheme);
    addTearDown(bloc.close);
    const size = Size(1280, 800);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final wrap = smallScreenProviders(
      tester,
      screen: SmallScreen.home,
      size: size,
    );

    final topics = <String>[];
    final previousPrint = debugPrint;
    const prefix = 'PluginRuntimeDispatcher: Dispatching ';
    debugPrint = (message, {wrapWidth}) {
      if (message != null && message.startsWith(prefix)) {
        topics.add(message.substring(prefix.length));
      }
    };
    try {
      await tester.pumpWidget(
        wrap(
          BlocProvider<SettingsBloc>.value(
            value: bloc,
            child: const MaterialApp(
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              supportedLocales: [Locale('he', 'IL')],
              locale: Locale('he', 'IL'),
              home: MainWindowScreen(),
            ),
          ),
        ),
      );
      for (var frame = 0; frame < 10; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      topics.clear();

      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
      return topics.where((topic) => topic == 'theme.changed').toList();
    } finally {
      debugPrint = previousPrint;
    }
  }

  testWidgets('מצב "לפי המערכת": מעבר המערכת לכהה נשלח לתוספים', (
    tester,
  ) async {
    expect(
      await topicsAfterSystemBrightnessChange(tester, followSystemTheme: true),
      ['theme.changed'],
    );
  });

  testWidgets('מצב ידני: מעבר המערכת לכהה אינו משנה את התוספים', (
    tester,
  ) async {
    expect(
      await topicsAfterSystemBrightnessChange(tester, followSystemTheme: false),
      isEmpty,
    );
  });
}
