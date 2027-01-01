import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/shared_preferences_cache.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/shortcuts/shortcut_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../helpers/real_settings_stores.dart';

/// כמו המימוש ב-Windows וב-Linux: כל כתיבה משנה קודם את המפה שבזיכרון, ואז
/// כותבת את כולה לקובץ. כתיבה שנדחתה משאירה את הזיכרון שונה מהקובץ.
class _FileStore extends SharedPreferencesStorePlatform {
  Map<String, Object> memory = {};
  Map<String, Object> file = {};

  /// null = הכול נכתב.
  bool Function(String key)? isRefused;

  bool _write(String key) {
    if (isRefused?.call(key) ?? false) return false;
    file = Map.of(memory);
    return true;
  }

  Future<void> restart() async {
    memory = Map.of(file);
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.resetStatic();
    await Settings.init(cacheProvider: SharePreferenceCache());
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    memory[key] = value;
    return _write(key);
  }

  @override
  Future<bool> remove(String key) async {
    memory.remove(key);
    return _write(key);
  }

  @override
  Future<bool> clear() async {
    memory.clear();
    return _write('');
  }

  @override
  Future<Map<String, Object>> getAll() async => Map.of(memory);
}

class _PendingStore extends MemorySettingsCache {
  final started = Completer<void>();
  final finish = Completer<void>();

  @override
  Future<void> setConfirmedString(String key, String value) async {
    await setObject(key, value);
    started.complete();
    await finish.future;
  }
}

const _history = 'key-shortcut-open-history';
const _workspace = 'key-shortcut-switch-workspace';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (name, init) in realSettingsStores) {
    test('$name: legacy preferences are saved as one value', () async {
      await init();
      await Settings.setValue(_workspace, 'ctrl+k');
      await ShortcutPreferences.update((prefs) {
        prefs[_workspace] = '';
        prefs[_history] = 'ctrl+k';
      });
      expect(ShortcutPreferences.read(), {_history: 'ctrl+k', _workspace: ''});
      expect(Settings.getValue(_workspace), 'ctrl+k');
      expect(Settings.getValue(ShortcutPreferences.storageKey), isA<String>());
    });
  }

  test(
    'a malformed consolidated value falls back to legacy preferences',
    () async {
      await Settings.init(cacheProvider: MemorySettingsCache());
      await Settings.setValue(_history, 'ctrl+j');
      await Settings.setValue(ShortcutPreferences.storageKey, '{');
      expect(ShortcutPreferences.value(_history), 'ctrl+j');
      expect(ShortcutPreferences.read(), {_history: 'ctrl+j'});
    },
  );

  test(
    'reset waits for a pending shortcut write and rejects concurrent edits',
    () async {
      final cache = _PendingStore();
      await Settings.init(cacheProvider: cache);
      final saving = ShortcutPreferences.update(
        (prefs) => prefs[_history] = 'ctrl+j',
      );
      await cache.started.future;
      final reset = ShortcutPreferences.reset(Settings.clearCache);
      await expectLater(
        ShortcutPreferences.update((prefs) => prefs[_workspace] = 'ctrl+k'),
        throwsStateError,
      );
      cache.finish.complete();
      await saving;
      await reset;
      expect(ShortcutPreferences.read(), isEmpty);
    },
  );

  test('readers see one complete version while a provider writes', () async {
    final cache = _PendingStore();
    await Settings.init(cacheProvider: cache);
    await Settings.setValue(_workspace, 'ctrl+k');
    final saving = ShortcutPreferences.update((prefs) {
      prefs[_history] = 'ctrl+k';
      prefs[_workspace] = '';
    });
    await cache.started.future;
    expect(ShortcutPreferences.read(), {_workspace: 'ctrl+k'});
    cache.finish.complete();
    await saving;
    expect(ShortcutPreferences.read(), {_workspace: '', _history: 'ctrl+k'});
  });

  test(
    'a refused SharedPreferences write does not persist via a later write',
    () async {
      final original = SharedPreferencesStorePlatform.instance;
      final file = _FileStore();
      SharedPreferencesStorePlatform.instance = file;
      addTearDown(() {
        SharedPreferencesStorePlatform.instance = original;
        // ignore: invalid_use_of_visible_for_testing_member
        SharedPreferences.resetStatic();
      });
      await file.restart();
      await Settings.setValue(_workspace, 'ctrl+k');
      file.isRefused = (key) =>
          key == 'flutter.${ShortcutPreferences.storageKey}';

      await expectLater(
        ShortcutPreferences.update((prefs) {
          prefs[_history] = 'ctrl+k';
          prefs[_workspace] = '';
        }),
        throwsA(isA<SettingsWriteException>()),
      );
      expect(ShortcutPreferences.read(), {_workspace: 'ctrl+k'});

      await Settings.setValue('another-setting', 'later');
      await file.restart();
      expect(ShortcutPreferences.read(), {_workspace: 'ctrl+k'});
      expect(Settings.getValue('another-setting'), 'later');

      file.isRefused = null;
      await ShortcutPreferences.update((prefs) => prefs[_history] = 'ctrl+j');
      await file.restart();
      expect(ShortcutPreferences.read(), {
        _workspace: 'ctrl+k',
        _history: 'ctrl+j',
      });
    },
  );
}
