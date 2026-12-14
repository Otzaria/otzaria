import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_wrapper.dart';

/// issue #7101: בהתקנה חדשה רוחב הטקסט הוא חצי מהרוחב הלוגי של המסך שהחלון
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

  for (final (screen, expected) in [
    (1920.0, 960.0),
    (1536.0, 768.0),
    (1366.0, 683.0),
  ]) {
    testWidgets('fresh install on a $screen px wide screen stores $expected', (
      tester,
    ) async {
      await useDisplay(tester, logicalWidth: screen);
      final settings = _MemorySettingsWrapper();
      final repository = SettingsRepository(settings: settings);

      expect(repository.readSettings()['textMaxWidth'], expected);
      expect((await repository.loadSettings())['textMaxWidth'], expected);
      expect(settings.values[SettingsRepository.keyTextColumnWidth], expected);
    });
  }

  testWidgets('the computed width is clamped into the slider range', (
    tester,
  ) async {
    await useDisplay(tester, logicalWidth: 3840, devicePixelRatio: 1);
    final wide = _MemorySettingsWrapper();
    await SettingsRepository(settings: wide).loadSettings();
    expect(wide.values[SettingsRepository.keyTextColumnWidth], 40 * pxPerCm);

    await useDisplay(tester, logicalWidth: 640, devicePixelRatio: 1);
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
      960.0,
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
