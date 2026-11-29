import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/find_ref/find_ref_fixed_part_store.dart';
import 'package:otzaria/find_ref/find_ref_query_controller.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../helpers/memory_settings_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('fixed part composes a one-letter location, with one separator', () {
    final controller = FindRefQueryController();
    addTearDown(controller.dispose);
    expect(
      controller.compose(' ב ', fixedPart: ' עירובין ', enabled: true),
      'עירובין ב',
    );
    expect(controller.compose('ב', fixedPart: '', enabled: true), 'ב');
    expect(controller.compose('ב', fixedPart: 'עירובין', enabled: false), 'ב');
  });

  test(
    'clearing the variable part does not search for the fixed part alone',
    () {
      final controller = FindRefQueryController();
      addTearDown(controller.dispose);
      for (final input in ['', '   ']) {
        expect(
          controller.compose(input, fixedPart: 'עירובין', enabled: true).trim(),
          isEmpty,
        );
      }
    },
  );

  test(
    'full source bypasses prefix; a new variable location uses it again',
    () {
      final controller = FindRefQueryController();
      addTearDown(controller.dispose);
      controller.setFullQuery('שבת ב');
      expect(controller.isFullQuery, isTrue);
      expect(
        controller.compose(
          controller.text,
          fixedPart: 'עירובין',
          enabled: true,
        ),
        'שבת ב',
      );
      controller.text = 'ג';
      expect(controller.isFullQuery, isFalse);
      expect(
        controller.compose(
          controller.text,
          fixedPart: 'עירובין',
          enabled: true,
        ),
        'עירובין ג',
      );
      // הקלדה חדשה אינה מחזירה את הסימון של מקור מלא ישן.
      controller.text = 'שבת ב';
      expect(controller.isFullQuery, isFalse);
      expect(
        controller.compose(
          controller.text,
          fixedPart: 'עירובין',
          enabled: true,
        ),
        'עירובין שבת ב',
      );
    },
  );

  test(
    'same text becoming a full source still notifies current-query listeners',
    () {
      final controller = FindRefQueryController(text: 'שבת ב');
      addTearDown(controller.dispose);
      controller.selection = TextSelection.collapsed(
        offset: controller.text.length,
      );
      var notifications = 0;
      controller.addListener(() => notifications++);
      controller.setFullQuery('שבת ב');
      expect(notifications, 1);
      expect(controller.isFullQuery, isTrue);
      controller.useFixedPart();
      expect(notifications, 2);
      expect(controller.isFullQuery, isFalse);
    },
  );

  test('fixed text and enablement persist separately across settings initialization', () async {
    final cache = MemorySettingsCache();
    await Settings.init(cacheProvider: cache);
    expect(FindRefFixedPartStore.text, isEmpty);
    expect(FindRefFixedPartStore.enabled, isFalse);
    await FindRefFixedPartStore.saveText('עירובין');
    await FindRefFixedPartStore.saveEnabled(true);
    await Settings.init(cacheProvider: cache);
    expect(FindRefFixedPartStore.text, 'עירובין');
    expect(FindRefFixedPartStore.enabled, isTrue);
    await FindRefFixedPartStore.saveEnabled(false);
    expect(FindRefFixedPartStore.text, 'עירובין');
    expect(FindRefFixedPartStore.enabled, isFalse);
    await FindRefFixedPartStore.saveText('');
    expect(FindRefFixedPartStore.text, isEmpty);
  });
}
