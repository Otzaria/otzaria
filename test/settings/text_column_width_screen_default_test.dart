import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_wrapper.dart';

/// issue #7101: בהתקנה חדשה רוחב הטקסט הוא 80% מהרוחב הלוגי של המסך שהחלון
/// נפתח בו, מחושב פעם אחת ונשמר כרוחב קבוע (בתחום הסליידר, 10–40 ס"מ).
void main() {
  const pxPerCm = 96 / 2.54;

  Future<void> useDisplay(
    WidgetTester tester, {
    required double logicalWidth,
    double devicePixelRatio = 1.25,
  }) async {
    tester.view.display.devicePixelRatio = devicePixelRatio;
    tester.view.display.size = Size(
      logicalWidth * devicePixelRatio,
      logicalWidth * 9 / 16 * devicePixelRatio,
    );
    addTearDown(tester.view.display.reset);
  }

  // 1920 × 0.8 = 1536 עובר את 40 ס"מ (1512) ונחתך לקצה הסליידר.
  for (final (screen, expected) in [
    (1920.0, 40 * pxPerCm),
    (1536.0, 1228.8),
    (1366.0, 1092.8),
    (1280.0, 1024.0),
  ]) {
    testWidgets('fresh install on a $screen px wide screen stores $expected', (
      tester,
    ) async {
      await useDisplay(tester, logicalWidth: screen);
      final settings = _MemorySettingsWrapper();
      final repository = SettingsRepository(settings: settings);

      final matcher = closeTo(expected, 1e-9);
      expect(repository.readSettings()['textMaxWidth'], matcher);
      expect((await repository.loadSettings())['textMaxWidth'], matcher);
      expect(settings.values[SettingsRepository.keyTextColumnWidth], matcher);
    });
  }

  testWidgets('Linux uses the logical display width reported by GTK', (
    tester,
  ) async {
    tester.view.display.devicePixelRatio = 2;
    tester.view.display.size = const Size(1536, 864);
    addTearDown(tester.view.display.reset);
    final settings = _MemorySettingsWrapper();
    final repository = SettingsRepository(settings: settings);

    expect(repository.readSettings()['textMaxWidth'], closeTo(1228.8, 1e-9));
    await repository.loadSettings();
    expect(
      settings.values[SettingsRepository.keyTextColumnWidth],
      closeTo(1228.8, 1e-9),
    );
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));

  testWidgets('the computed width is clamped into the slider range', (
    tester,
  ) async {
    await useDisplay(tester, logicalWidth: 3840, devicePixelRatio: 1);
    final wide = _MemorySettingsWrapper();
    await SettingsRepository(settings: wide).loadSettings();
    expect(wide.values[SettingsRepository.keyTextColumnWidth], 40 * pxPerCm);

    await useDisplay(tester, logicalWidth: 400, devicePixelRatio: 1);
    final narrow = _MemorySettingsWrapper();
    await SettingsRepository(settings: narrow).loadSettings();
    expect(narrow.values[SettingsRepository.keyTextColumnWidth], 10 * pxPerCm);
  });

  testWidgets('the stored width does not follow a later screen change', (
    tester,
  ) async {
    await useDisplay(tester, logicalWidth: 1920);
    final settings = _MemorySettingsWrapper();
    await SettingsRepository(settings: settings).loadSettings();

    await useDisplay(tester, logicalWidth: 1366);
    expect(
      (await SettingsRepository(settings: settings)
          .loadSettings())['textMaxWidth'],
      40 * pxPerCm,
    );
  });

  testWidgets('an existing user keeps the stored width', (tester) async {
    await useDisplay(tester, logicalWidth: 1920);
    final settings = _MemorySettingsWrapper()
      ..values[SettingsRepository.keyTextColumnWidth] = 25 * pxPerCm;

    expect(
      (await SettingsRepository(settings: settings)
          .loadSettings())['textMaxWidth'],
      25 * pxPerCm,
    );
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
