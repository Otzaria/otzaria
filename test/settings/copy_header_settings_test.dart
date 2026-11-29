import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/tabs/text_settings_tab.dart';
import 'package:otzaria/settings/widgets/settings_widgets_exports.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';

import '../test_helpers/memory_cache_provider.dart';

void main() {
  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  final themes = {
    'light': AppThemeData.light(
      AppThemeData.createColorScheme(
        AppSeedColors.defaultLight,
        Brightness.light,
      ),
      compactMenuMode: false,
    ),
    'dark': AppThemeData.dark(
      AppThemeData.createColorScheme(
        AppSeedColors.defaultDark,
        Brightness.dark,
      ),
      compactMenuMode: false,
    ),
    'white': AppThemeData.light(
      AppThemeData.createColorScheme(AppSeedColors.white, Brightness.light),
      compactMenuMode: false,
      variant: AppThemeVariant.white,
    ),
  };

  for (final theme in themes.entries) {
    for (final width in [360.0, 1400.0]) {
      testWidgets('copy options in RTL at $width, ${theme.key}, text 1.3', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(Size(width, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final settings = SettingsBloc(repository: SettingsRepository());
        addTearDown(settings.close);

        await tester.pumpWidget(
          MaterialApp(
            theme: theme.value,
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: MediaQuery(
                data: MediaQueryData(
                  size: Size(width, 900),
                  textScaler: const TextScaler.linear(1.3),
                ),
                child: Scaffold(
                  body: BlocProvider<SettingsBloc>.value(
                    value: settings,
                    child: const TextSettingsTab(),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final pathOnly = find.text('כותרת בלבד');
        await tester.ensureVisible(pathOnly);
        await tester.pumpAndSettle();
        await tester.tap(pathOnly);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(settings.state.copyWithHeaders, 'path_only');
        expect(
          SettingsRepository().readSettings()['copyWithHeaders'],
          'path_only',
        );

        final format = find.descendant(
          of: find.ancestor(
            of: find.text('עיצוב כותרות'),
            matching: find.byType(SettingsDropdownTile<String>),
          ),
          matching: find.byType(AppDropdownField<String>),
        );
        await tester.ensureVisible(format);
        await tester.pumpAndSettle();
        await tester.tap(format);
        await tester.pumpAndSettle();

        final pathBrackets = find.text('אותה שורה לפני (סוגריים למיקום)');
        await tester.ensureVisible(pathBrackets);
        await tester.pumpAndSettle();
        await tester.tap(pathBrackets);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          SettingsRepository().readSettings()['copyHeaderFormat'],
          'same_line_before_path_brackets',
        );
        expect(tester.takeException(), isNull);
      });
    }
  }
}
