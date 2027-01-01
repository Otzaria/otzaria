import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/utils/plugin_icon_resolver.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/search/settings_search_models.dart';
import 'package:otzaria/settings/shortcuts/shortcut_query.dart';
import 'package:otzaria/shortcuts/catalog/shortcut_action.dart';
import 'package:otzaria/shortcuts/catalog/shortcut_catalog.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_registry.dart';
import 'package:otzaria/shortcuts/shortcut_table.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/shortcuts/view/shortcut_label.dart';

/// שורה אחת במסך הקיצורים, עם הטקסטים בשפת ההגדרות.
class ShortcutRow {
  ShortcutRow({
    required this.id,
    required this.title,
    required this.icon,
    this.iconScale = 1,
    this.subtitle,
    this.combo = '',
    this.fixed,
    this.dynamicShortcut,
    Iterable<String> searchTexts = const [],
  }) : _searchTexts = [title, ?subtitle, ...searchTexts];

  /// מפתח ההגדרה, או המזהה של קיצור קבוע.
  final String id;
  final String title;
  final String? subtitle;
  final IconData icon;
  final double iconScale;

  /// ריק = אין קיצור.
  final String combo;

  /// לא null = קיצור קבוע, לקריאה בלבד.
  final FixedShortcut? fixed;
  final DynamicShortcut? dynamicShortcut;

  final List<String> _searchTexts;
  late final List<String> _normalizedTexts = [
    for (final text in _searchTexts) SettingsSearchEntry.normalize(text),
  ];

  bool matchesKeys(ShortcutQuery query) =>
      query.matchesCombos(fixed?.combos ?? [combo]);

  bool matchesText(ShortcutQuery query) => query.matchesTexts(_normalizedTexts);
}

/// קבוצת שורות: נושא מהקטלוג, תוספים או קיצורים דינמיים.
class ShortcutGroup {
  const ShortcutGroup({
    required this.id,
    required this.title,
    required this.rows,
    this.searchTitles = const [],
    this.searchHint = const [],
  });

  final String id;
  final String title;
  final List<ShortcutRow> rows;
  final List<String> searchTitles;

  /// ההסבר של הנושא. מחופש רק כשאין התאמה מדויקת יותר.
  final List<String> searchHint;
}

/// כל השורות של מסך הקיצורים מקריאה אחת של ההגדרות.
class ShortcutListModel {
  ShortcutListModel._(this.table, this.groups);

  factory ShortcutListModel.read({
    required SettingsLanguage language,
    required List<InstalledPlugin> plugins,
  }) {
    final table = ShortcutTable.read();
    final pluginNames = {
      for (final plugin in plugins) plugin.pluginId: plugin.name,
    };
    String text(String hebrew, [Map<String, Object?>? args]) =>
        resolveSettingsText(hebrew, language: language, args: args);

    ShortcutRow actionRow(ShortcutAction action) {
      final name = table.nameOf(action.key);
      return ShortcutRow(
        id: action.key,
        title: text(name),
        subtitle: switch (action.subtitle) {
          null => null,
          final subtitle => text(subtitle),
        },
        icon: action.icon,
        iconScale: action.iconScale,
        combo: table.valueOf(action.key),
        searchTexts: [
          ..._bothLanguages(name),
          ...?switch (action.subtitle) {
            null => null,
            final subtitle => _bothLanguages(subtitle),
          },
          for (final keyword in action.keywords) ..._bothLanguages(keyword),
        ],
      );
    }

    // "CTRL + 3 מפעיל עכשיו: היסטוריה" בקיצור קבוע שפעולה תפסה חלק ממנו.
    String? takenBy(FixedShortcut shortcut) {
      final taken = [
        for (final combo in shortcut.combos)
          if (table.holdersOf(combo) case final holders when holders.isNotEmpty)
            text('{keys} מפעיל עכשיו: {action}', {
              'keys': isolatedShortcut(combo),
              'action': holders
                  .map((key) => text(table.nameOf(key)))
                  .join(', '),
            }),
      ];
      return taken.isEmpty ? null : taken.join(' · ');
    }

    ShortcutRow fixedRow(FixedShortcut shortcut) => ShortcutRow(
      id: shortcut.id,
      title: text(shortcut.label),
      subtitle: takenBy(shortcut),
      icon: shortcut.icon,
      fixed: shortcut,
      searchTexts: [
        ..._bothLanguages(shortcut.label),
        for (final keyword in shortcut.keywords) ..._bothLanguages(keyword),
      ],
    );

    return ShortcutListModel._(table, [
      for (final topic in ShortcutCatalog.topics)
        ShortcutGroup(
          id: topic.id,
          title: text(topic.title),
          searchTitles: _bothLanguages(topic.title),
          searchHint: _bothLanguages(topic.hint),
          rows: [
            for (final action in topic.actions)
              if (ShortcutCatalog.isAvailable(action.key)) actionRow(action),
            for (final shortcut in topic.fixed) fixedRow(shortcut),
          ],
        ),
      ShortcutGroup(
        id: pluginsId,
        title: text('תוספים'),
        searchTitles: _bothLanguages('תוספים'),
        rows: [
          for (final plugin in plugins)
            ShortcutRow(
              id: ShortcutValidator.openPluginShortcutKey(plugin.pluginId),
              title: text('פתיחת {plugin}', {'plugin': plugin.name}),
              icon:
                  pluginIconFromName(plugin.manifest.toolTabIconName) ??
                  FluentIcons.puzzle_piece_24_regular,
              combo: table.valueOf(
                ShortcutValidator.openPluginShortcutKey(plugin.pluginId),
              ),
            ),
          for (final MapEntry(:key, value: target)
              in ShortcutValidator.pluginShortcuts.entries)
            ShortcutRow(
              id: key,
              title: text(target.label),
              subtitle: text('תוסף: {plugin}', {
                'plugin': pluginNames[target.pluginId] ?? target.pluginId,
              }),
              icon: FluentIcons.keyboard_24_regular,
              combo: table.valueOf(key),
            ),
        ],
      ),
      ShortcutGroup(
        id: dynamicId,
        title: text('קיצורים דינמיים'),
        searchTitles: _bothLanguages('קיצורים דינמיים'),
        rows: [
          for (final shortcut in DynamicShortcutRegistry.instance.shortcuts)
            ShortcutRow(
              id: shortcut.settingKey,
              title: shortcut.describe(),
              icon: FluentIcons.flash_24_regular,
              combo: table.valueOf(shortcut.settingKey),
              dynamicShortcut: shortcut,
            ),
        ],
      ),
    ]);
  }

  static const String pluginsId = 'plugins';
  static const String dynamicId = 'dynamic';

  /// הקטע "קיצורים ששינית". אינו קבוצה: השורות שלו שייכות לנושאים.
  static const String changedId = 'changed';

  final ShortcutTable table;
  final List<ShortcutGroup> groups;

  ShortcutGroup group(String id) => groups.firstWhere((item) => item.id == id);

  late final Map<String, ShortcutRow> rowById = {
    for (final group in groups)
      for (final row in group.rows) row.id: row,
  };

  late final List<ShortcutRow> changedRows = [
    for (final row in rowById.values)
      if (row.fixed == null && table.isChanged(row.id)) row,
  ];

  /// השמות של מי שמשתמש גם הוא בצירוף של [row]. ריק = אין התנגשות.
  List<String> conflictNames(ShortcutRow row) {
    if (row.fixed != null || row.combo.isEmpty) return const [];
    final fixed = ShortcutCatalog.fixedFor(row.combo);
    return [
      for (final key in table.conflictsOf(row.id))
        rowById[key]?.title ?? table.nameOf(key),
      if (fixed?.rule == FixedShortcutRule.blocked) rowById[fixed!.id]!.title,
    ];
  }

  /// הקבוצות והשורות שמתאימות ל-[query]: קודם מי שהצירוף שלו מתאים, אחריו מי
  /// שהטקסט שלו מתאים, ובסוף מי שמופיע רק בזכות שם הנושא.
  List<ShortcutGroup> search(ShortcutQuery query) {
    final results = _search(query, (group) => group.searchTitles);
    return results.isNotEmpty || query.isKeys
        ? results
        : _search(query, (group) => group.searchHint);
  }

  List<ShortcutGroup> _search(
    ShortcutQuery query,
    List<String> Function(ShortcutGroup group) groupTexts,
  ) {
    const ranks = 3;
    final byRank = List.generate(ranks, (_) => <ShortcutGroup>[]);
    for (final group in groups) {
      final groupMatches = query.matchesTexts([
        for (final text in groupTexts(group))
          SettingsSearchEntry.normalize(text),
      ]);
      final rows = List.generate(ranks, (_) => <ShortcutRow>[]);
      for (final row in group.rows) {
        if (row.matchesKeys(query)) {
          rows[0].add(row);
        } else if (row.matchesText(query)) {
          rows[1].add(row);
        } else if (groupMatches) {
          rows[2].add(row);
        }
      }
      final best = rows.indexWhere((matching) => matching.isNotEmpty);
      if (best < 0) continue;
      byRank[best].add(
        ShortcutGroup(
          id: group.id,
          title: group.title,
          rows: rows.expand((matching) => matching).toList(),
        ),
      );
    }
    return byRank.expand((matching) => matching).toList();
  }

  static List<String> _bothLanguages(String hebrew) => [
    hebrew,
    resolveSettingsText(hebrew, language: SettingsLanguage.english),
  ];
}
