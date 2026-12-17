import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_wrapper.dart';

void main() {
  test(
    'new installation uses the default before and after initialization',
    () async {
      final settings = _MemorySettingsWrapper();
      final repository = SettingsRepository(settings: settings);

      expect(
        repository.readSettings()['textMaxWidth'],
        SettingsRepository.defaultTextColumnWidth,
      );
      expect(
        (await repository.loadSettings())['textMaxWidth'],
        SettingsRepository.defaultTextColumnWidth,
      );
    },
  );

  test('explicit unlimited width is preserved during initialization', () async {
    final settings = _MemorySettingsWrapper()
      ..values[SettingsRepository.keyTextColumnWidth] = 0.0;
    final repository = SettingsRepository(settings: settings);

    expect(
      (await repository.loadSettings())['textMaxWidth'],
      0.0,
    );
  });

  test('an initialized installation missing the key remains unlimited', () {
    final settings = _MemorySettingsWrapper()
      ..values['settings_initialized'] = true;
    final repository = SettingsRepository(settings: settings);

    expect(repository.readSettings()['textMaxWidth'], 0.0);
  });
}

class _MemorySettingsWrapper extends SettingsWrapper {
  final values = <String, Object?>{};

  @override
  T getValue<T>(String key, {required T defaultValue}) =>
      values[key] as T? ?? defaultValue;

  @override
  Future<void> setValue<T>(String key, T value) async {
    values[key] = value;
  }
}
