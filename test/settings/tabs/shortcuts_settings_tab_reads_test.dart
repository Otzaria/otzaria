import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/shortcuts/shortcut_row_tile.dart';
import 'package:otzaria/shortcuts/catalog/shortcut_catalog.dart';
import 'package:otzaria/shortcuts/shortcut_table.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../helpers/shortcuts_tab_harness.dart';

/// סופר פניות לאחסון ההגדרות; כל קריאת קיצור עוברת דרך containsKey.
class _CountingSettingsCache extends MemorySettingsCache {
  int reads = 0;

  @override
  bool containsKey(String key) {
    reads++;
    return super.containsKey(key);
  }
}

void _registerPluginShortcuts(int count) {
  const letters = 'qwertyuiopasdfghjklzxcvbnm';
  ShortcutValidator.registerPluginShortcuts({
    for (var i = 0; i < count; i++)
      ShortcutValidator.pluginShortcutKey('p$i', 's'): (
        pluginId: 'p$i',
        shortcutId: 's',
        label: 'תוסף $i',
        defaultKey: 'ctrl+alt+${letters[i]}',
        command: 'run',
        contextMenuItemId: null,
      ),
  });
}

/// הבדיקה המקורית: כל מפתח אחר נקרא ישירות מההגדרות.
Set<String> _expectedUsed(String settingKey) => {
  for (final key in ShortcutValidator.shortcutKeys)
    if (key != settingKey &&
        ShortcutCatalog.isAvailable(key) &&
        !ShortcutValidator.canShareShortcut(settingKey, key))
      if (ShortcutValidator.getShortcutValue(key) case final value?
          when value.isNotEmpty)
        value,
};

void main() {
  late _CountingSettingsCache cache;
  late SettingsBloc settings;

  setUp(() async {
    cache = _CountingSettingsCache();
    await Settings.init(cacheProvider: cache);
    settings = SettingsBloc(repository: SettingsRepository());
  });

  tearDown(() async {
    ShortcutValidator.registerPluginShortcuts(const {});
    await settings.close();
  });

  for (final pluginCount in [0, 10]) {
    testWidgets(
      'פתיחת נושא קוראת כל קיצור פעם אחת ולא פעם לכל שורה '
      '($pluginCount קיצורי תוספים)',
      (tester) async {
        _registerPluginShortcuts(pluginCount);
        await tester.pumpWidget(buildShortcutsTab(settings));
        await tester.ensureVisible(find.text('מסכים וחלונות'));
        await tester.pump();
        cache.reads = 0;

        await tester.tap(find.text('מסכים וחלונות'));
        await tester.pump();

        expect(find.byType(ShortcutRowTile), findsAtLeastNWidgets(8));
        // קריאה לכל שורה הייתה מכפילה את המספר הזה במספר השורות.
        expect(cache.reads, lessThan(pluginCount == 0 ? 600 : 4000));
        await tester.pumpAndSettle();
      },
    );
  }

  test(
    'צירוף נחשב תפוס בדיוק כשמפתח אחר, שאינו רשאי לחלוק אותו, משתמש בו',
    () async {
      _registerPluginShortcuts(5);
      await Settings.setValue<String>('key-shortcut-open-find-ref', 'ctrl+y');
      await Settings.setValue<String>('key-shortcut-open-bookmarks', '');

      final table = ShortcutTable.read();
      final combos = {
        for (final key in table.keys)
          if (table.valueOf(key).isNotEmpty) table.valueOf(key),
        'ctrl+q',
        'ctrl+shift+b',
        'ctrl+o',
      };
      for (final key in table.keys) {
        expect(
          {
            for (final combo in combos)
              if (table.holdersOf(combo, forKey: key).isNotEmpty) combo,
          },
          _expectedUsed(key),
          reason: key,
        );
      }
    },
  );
}
