import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/l10n/settings_language.dart';
import 'package:otzaria/settings/l10n/settings_text_scope.dart';
import 'package:otzaria/settings/models/interface_scale.dart';
import 'package:otzaria/settings/tabs/design_settings_tab.dart';
import 'package:otzaria/theme/app_display_scale.dart';
import 'package:otzaria/theme/theme_exports.dart';

import '../test_helpers/memory_cache_provider.dart';
import '../support/golden_fonts.dart';

void main() {
  setUpAll(loadGoldenFonts);
  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    DeviceChrome.debugMobileOverride = false;
  });
  tearDown(() => DeviceChrome.debugMobileOverride = null);

  for (final percent in [100, 125, 150]) {
    test('אחוז ממשק שמור נטען לפני הפריים הראשון: $percent', () async {
      await Settings.setValue('key-interface-scale-percent', percent);
      final settings = SettingsRepository().readSettings();
      expect(settings['interfaceScalePercent'], percent);
    });
  }

  test(
    'ערך חסר או בלתי נתמך מגיבוי חוזר ל־100 בלי לפגוע בגודל הקריאה',
    () async {
      final repository = SettingsRepository();
      await repository.updateFontSize(31);
      for (final value in <Object?>[null, 0, -100, 200, 125.0, '125']) {
        await Settings.setValue<Object?>(
          SettingsRepository.keyInterfaceScalePercent,
          value,
        );
        final settings = repository.readSettings();
        expect(settings['interfaceScalePercent'], 100);
        expect(settings['fontSize'], 31);
      }
    },
  );

  testWidgets('העדפה שנשמרה במחשב אינה משנה את ממשק הטלפון', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    DeviceChrome.debugMobileOverride = true;
    final repository = SettingsRepository();
    await repository.updateInterfaceScalePercent(150);
    final bloc = SettingsBloc(
      repository: repository,
      initialSettings: repository.readSettings(),
    );
    addTearDown(bloc.close);
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsTextScope(
          language: SettingsLanguage.hebrew,
          child: BlocProvider.value(
            value: bloc,
            child: const Scaffold(body: DesignSettingsTab()),
          ),
        ),
      ),
    );
    expect(bloc.state.interfaceScalePercent, 150);
    expect(interfaceScaleFactor(bloc.state.interfaceScalePercent), 1);
    expect(find.text('150%'), findsNothing);
  });

  for (final brightness in [Brightness.light, Brightness.dark, null]) {
    for (final language in SettingsLanguage.values) {
      testWidgets('בורר 150 בחלון צר, טקסט 1.3: $brightness / $language', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(420, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final repository = SettingsRepository();
        await repository.updateInterfaceScalePercent(150);
        final bloc = SettingsBloc(
          repository: repository,
          initialSettings: repository.readSettings(),
        );
        addTearDown(bloc.close);
        final scheme = AppThemeData.createColorScheme(
          brightness == null ? AppSeedColors.white : AppSeedColors.defaultLight,
          brightness ?? Brightness.light,
        );
        await tester.pumpWidget(
          BlocProvider.value(
            value: bloc,
            child: MaterialApp(
              theme: AppThemeData.light(
                scheme,
                compactMenuMode: true,
                variant: brightness == null
                    ? AppThemeVariant.white
                    : AppThemeVariant.standard,
              ),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(1.3)),
                child: AppDisplayScale(factor: 1.5, child: child!),
              ),
              home: SettingsTextScope(
                language: language,
                child: Directionality(
                  textDirection: language == SettingsLanguage.english
                      ? TextDirection.ltr
                      : TextDirection.rtl,
                  child: const Scaffold(body: DesignSettingsTab()),
                ),
              ),
            ),
          ),
        );
        await tester.ensureVisible(find.text('150%'));
        await tester.pumpAndSettle();
        expect(find.text('150%'), findsOneWidget);
        await tester.tap(find.text('100%'));
        await tester.pumpAndSettle();
        expect(bloc.state.interfaceScalePercent, 100);
        expect(tester.takeException(), isNull);
      }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
    }
  }

  testWidgets('בחירת אחוז בהגדרות נשמרת וחזרה ל־100 מאפסת', (tester) async {
    tester.view.physicalSize = const Size(1200, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repository = SettingsRepository();
    final bloc = SettingsBloc(
      repository: repository,
      initialSettings: repository.readSettings(),
    );
    addTearDown(bloc.close);
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsTextScope(
          language: SettingsLanguage.hebrew,
          child: BlocProvider.value(
            value: bloc,
            child: const Scaffold(body: DesignSettingsTab()),
          ),
        ),
      ),
    );
    expect(find.text('150%'), findsOneWidget);
    await tester.ensureVisible(find.text('150%'));
    await tester.tap(find.text('150%'));
    await tester.pumpAndSettle();
    expect(repository.readSettings()['interfaceScalePercent'], 150);
    await tester.tap(find.text('100%'));
    await tester.pumpAndSettle();
    expect(repository.readSettings()['interfaceScalePercent'], 100);
  });
}
