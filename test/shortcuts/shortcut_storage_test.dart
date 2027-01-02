import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/shortcuts/shortcut_change.dart';
import 'package:otzaria/shortcuts/shortcut_preferences.dart';

import '../helpers/real_settings_stores.dart';

const _history = 'key-shortcut-open-history';
const _workspace = 'key-shortcut-switch-workspace';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (name, init) in realSettingsStores) {
    test('$name: העברת קיצור נשמרת במפתח אחד', () async {
      await init();
      final repository = SettingsRepository();
      await repository.saveShortcutChange(
        () =>
            ShortcutChange.assign(_history, 'ctrl+k', takenFrom: [_workspace]),
      );
      expect(ShortcutPreferences.value(ShortcutPreferences.centralKey), {
        _history: 'ctrl+k',
        _workspace: '',
      });
      expect(Settings.getValue(ShortcutPreferences.centralKey), isNull);
      expect(repository.readShortcuts()[_history], 'ctrl+k');
      expect(repository.readShortcuts()[_workspace], '');
    });
  }

  test('השינוי נשאר אחרי פתיחה מחדש של הקובץ', () async {
    await useHiveSettings();
    await SettingsRepository().saveShortcutChange(
      () => ShortcutChange.assign(_history, 'ctrl+j'),
    );
    await Hive.close();
    await Settings.init(cacheProvider: HiveCache());
    expect(SettingsRepository().readShortcuts()[_history], 'ctrl+j');
  });
}
