import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/plugin_group.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/backup_service.dart';
import 'package:otzaria/tools/plugin_group_entries.dart';
import 'package:otzaria/tools/tool_catalog_entry.dart';
import 'package:otzaria/tools/tool_sort_mode.dart';
import 'package:otzaria/tools/view/tools_launcher_panel.dart';

import '../helpers/memory_settings_cache.dart';

ToolCatalogEntry _entry(String id, String label) =>
    ToolCatalogEntry(toolId: id, label: label, order: 0);

void main() {
  group('מיון כלים לתצוגה', () {
    test('מנרמל ניקוד, גרשיים ורישיות ושובר שוויון לפי מזהה', () {
      final entries = List<ToolCatalogEntry>.unmodifiable([
        _entry('hebrew.b', 'א״ב'),
        _entry('latin.b', 'ALPHA'),
        _entry('bet', 'בֵּית'),
        _entry('latin.z', 'Zeta'),
        _entry('hebrew.a', 'אָב'),
        _entry('latin.a', 'alpha'),
      ]);

      expect(
        sortToolEntriesForDisplay(
          entries,
          ToolSortMode.alphabetical,
        ).map((entry) => entry.toolId),
        ['latin.a', 'latin.b', 'latin.z', 'hebrew.a', 'hebrew.b', 'bet'],
      );
      expect(entries.first.toolId, 'hebrew.b');
      expect(entries.last.toolId, 'latin.a');
    });

    test('מתעלם מתווי כיווניות ומשווה אותיות סופיות לפי אות הבסיס', () {
      final entries = [
        _entry('last', 'מֶלֶךְ־זמן'),
        _entry('b', 'מלכ'),
        _entry('first', 'מלכות'),
        _entry('a', '\u200Fמלך'),
      ];

      expect(
        sortToolEntriesForDisplay(
          entries,
          ToolSortMode.alphabetical,
        ).map((entry) => entry.toolId),
        ['a', 'b', 'first', 'last'],
      );
    });

    test('שומר על הפרדת מובנים ותוספים ועל תוכן תיקייה', () {
      final members = List<ToolCatalogEntry>.unmodifiable([
        _entry('last', 'תשרי'),
        _entry('first', 'אב'),
      ]);
      final folder = PluginGroupCatalogEntry(
        group: PluginGroup(
          id: 'folder',
          name: 'אב',
          pluginIds: ['last', 'first'],
        ),
        members: members,
      );
      final emptyFolder = PluginGroupCatalogEntry(
        group: PluginGroup(id: 'empty', name: 'תשרי', pluginIds: []),
        members: const [],
      );

      final sorted = sortToolEntriesForDisplay(
        [emptyFolder, folder, _entry('builtin', 'תשרי')],
        ToolSortMode.alphabetical,
      );

      expect(sorted.map((entry) => entry.toolId), [
        'builtin',
        'plugin-group:folder',
        'plugin-group:empty',
      ]);
      expect(identical(sorted[1], folder), isTrue);
      expect(folder.members.map((entry) => entry.toolId), ['last', 'first']);
      expect(folder.group.pluginIds, ['last', 'first']);
    });

    test('חזרה לסדר אישי מחזירה את המקור בלי לשנות אותו', () {
      final original = [_entry('last', 'תשרי'), _entry('first', 'אב')];
      final alphabetical = sortToolEntriesForDisplay(
        original,
        ToolSortMode.alphabetical,
      );
      expect(alphabetical.first.toolId, 'first');
      expect(
        sortToolEntriesForDisplay(
          original,
          ToolSortMode.personal,
        ).map((entry) => entry.toolId),
        ['last', 'first'],
      );
      expect(original.first.toolId, 'last');
    });

    test('רשימה ריקה תקינה בשני המצבים', () {
      for (final mode in ToolSortMode.values) {
        expect(sortToolEntriesForDisplay(const [], mode), isEmpty);
      }
    });
  });

  group('שמירת אופן מיון הכלים', () {
    late MemorySettingsCache cache;

    setUp(() async {
      cache = MemorySettingsCache();
      await Settings.init(cacheProvider: cache);
    });

    test('ברירת המחדל היא הסדר האישי', () {
      expect(loadToolSortMode(), ToolSortMode.personal);
    });

    test('שומר את המצב בנפרד מהסדר האישי גם לאחר אתחול מחדש', () async {
      await Settings.setValue<String>(
        SettingsRepository.keyBuiltInToolsOrder,
        'b,a',
      );
      await saveToolSortMode(ToolSortMode.alphabetical);
      await Settings.init(cacheProvider: cache);

      expect(loadToolSortMode(), ToolSortMode.alphabetical);
      expect(
        Settings.getValue<String>(SettingsRepository.keyBuiltInToolsOrder),
        'b,a',
      );

      await saveToolSortMode(ToolSortMode.personal);
      await Settings.init(cacheProvider: cache);
      expect(loadToolSortMode(), ToolSortMode.personal);
      expect(
        Settings.getValue<String>(SettingsRepository.keyBuiltInToolsOrder),
        'b,a',
      );
    });

    test('מצב שמור שאינו מוכר חוזר לסדר אישי', () async {
      await saveToolSortMode(ToolSortMode.alphabetical);
      final key = cache.getKeys().single as String;
      await cache.setString(key, 'unsupported-sort-mode');

      expect(loadToolSortMode(), ToolSortMode.personal);
    });

    test('העדפת המיון נכנסת גם לגיבוי ללא Hive', () async {
      await saveToolSortMode(ToolSortMode.alphabetical);

      final backup = BackupService.backupSettingsFromKeys(
        BackupService.fallbackSettingsKeys,
      );

      expect(backup[SettingsRepository.keyToolsSortMode], 'alphabetical');
    });
  });
}
