import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/shortcuts/shortcut_search_entries.dart';
import 'package:otzaria/shortcuts/catalog/shortcut_catalog.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_registry.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_table.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';

import '../helpers/memory_settings_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    DynamicShortcutRegistry.instance.loadFromJson('[]');
    ShortcutValidator.registerPluginShortcutKeys(const {});
    ShortcutValidator.registerPluginShortcuts(const {});
  });
  tearDown(() => RunnerWindowChannel.debugSupportedOverride = null);

  test('כל מפתח בסיסי נמצא בנושא אחד בדיוק, ואין בקטלוג מפתח לא מוכר', () {
    final listed = [
      for (final topic in ShortcutCatalog.topics)
        for (final action in topic.actions) action.key,
    ];
    expect(
      listed.toSet(),
      hasLength(listed.length),
      reason: 'פעולה בשני נושאים',
    );
    expect(listed.toSet(), ShortcutValidator.shortcutKeys.toSet());
  });

  test('לכל פעולה יש שם, וברירת מחדל שהתוכנה מזהה', () {
    for (final key in ShortcutValidator.shortcutKeys) {
      expect(ShortcutValidator.shortcutNames[key], isNotEmpty, reason: key);
      final value = ShortcutValidator.defaultShortcuts[key];
      expect(value, isNotNull, reason: key);
      expect(ShortcutHelper.isRecognized(value!), isTrue, reason: key);
    }
  });

  test('כל הטקסטים שהקטלוג מציג מתורגמים לאנגלית', () {
    final shown = {
      for (final topic in ShortcutCatalog.topics) ...{
        topic.title,
        topic.hint,
        for (final section in topic.sections) ?section.title,
        for (final action in topic.actions) ...{
          ShortcutValidator.shortcutNames[action.key]!,
          ?action.subtitle,
        },
        for (final shortcut in topic.fixed) ...{
          shortcut.label,
          ?shortcut.note,
        },
      },
    };
    final catalog = kSettingsCatalogs['en']!;
    expect(shown.where((text) => !catalog.containsKey(text)), isEmpty);
  });

  test('הצירופים הקבועים מנורמלים ואינם חוזרים', () {
    final combos = [
      for (final shortcut in ShortcutCatalog.fixed) ...shortcut.combos,
    ];
    expect(combos.toSet(), hasLength(combos.length));
    for (final combo in combos) {
      expect(ShortcutHelper.normalizeShortcut(combo), combo);
    }
    expect(
      ShortcutCatalog.fixed.map((shortcut) => shortcut.id).toSet(),
      hasLength(ShortcutCatalog.fixed.length),
    );
  });

  test('אף ברירת מחדל אינה תופסת צירוף קבוע', () {
    for (final MapEntry(:key, :value)
        in ShortcutValidator.defaultShortcuts.entries) {
      expect(ShortcutCatalog.fixedFor(value), isNull, reason: key);
    }
  });

  test('לכל פעולה ולכל קיצור קבוע יש ערך חיפוש אחד', () {
    final sections = [
      for (final entry in ShortcutSearchEntries.all) entry.expandSection,
    ];
    expect(sections.toSet(), hasLength(sections.length));
    expect(
      sections,
      containsAll([
        ...ShortcutValidator.shortcutKeys,
        for (final shortcut in ShortcutCatalog.fixed) shortcut.id,
      ]),
    );
    expect(
      ShortcutSearchEntries.all.map((entry) => entry.id).toSet(),
      hasLength(ShortcutSearchEntries.all.length),
    );
  });

  test('בלי ריבוי חלונות "חלון חדש" אינו קיים, והצירוף שלו פנוי', () {
    RunnerWindowChannel.debugSupportedOverride = false;
    expect(
      ShortcutTable.read().keys,
      isNot(contains(ShortcutValidator.openNewWindowKey)),
    );
    expect(
      ShortcutTable.read().holdersOf('ctrl+alt+n', forKey: 'other'),
      isEmpty,
    );
    RunnerWindowChannel.debugSupportedOverride = true;
    expect(ShortcutTable.read().holdersOf('ctrl+alt+n', forKey: 'other'), [
      ShortcutValidator.openNewWindowKey,
    ]);
  });

  test('המקשים שהקטלוג מונה מזוהים באירוע אמיתי', () {
    const event = KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.f11,
      logicalKey: LogicalKeyboardKey.f11,
      timeStamp: Duration.zero,
    );
    final fullscreen = ShortcutCatalog.fixedFor('f11')!;
    expect(
      ShortcutHelper.matchesShortcut(event, fullscreen.combos.single),
      isTrue,
    );
  });
}
