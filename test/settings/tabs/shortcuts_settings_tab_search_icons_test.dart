import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../helpers/shortcuts_tab_harness.dart';

/// שלוש שורות החיפוש (איתור, בכל הספרים, בספר הפתוח) מציירות את האייקון באותו
/// תא ובאותו גודל, גם כשהשורה עם כותרת משנה.
void main() {
  testWidgets('אייקוני החיפוש בטאב הקיצורים באותו גודל', (tester) async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    final settings = SettingsBloc(repository: SettingsRepository());
    addTearDown(settings.close);
    tester.view.physicalSize = const Size(700, 1700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final cs = AppThemeData.createColorScheme(
      AppSeedColors.defaultLight,
      Brightness.light,
    );
    await tester.pumpWidget(
      buildShortcutsTab(
        settings,
        theme: AppThemeData.light(cs, compactMenuMode: false),
      ),
    );
    await toggleShortcutSection(tester, 'חיפוש ואיתור');

    Size iconBox(String key) => tester.getSize(
      find.descendant(of: shortcutRow(key), matching: find.byType(Icon)).first,
    );

    final sizes = {
      for (final key in const [
        'key-shortcut-open-find-ref',
        'key-shortcut-open-new-search',
        ShortcutValidator.currentWindowSearchKey,
      ])
        key: iconBox(key),
    };
    expect(sizes.values.toSet(), hasLength(1), reason: '$sizes');
    expect(sizes.values.first, const Size(24, 24));
  });
}
