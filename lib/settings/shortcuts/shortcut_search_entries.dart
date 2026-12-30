import 'package:otzaria/settings/search/settings_search_models.dart';
import 'package:otzaria/settings/shortcuts/shortcut_list_model.dart';
import 'package:otzaria/settings/shortcuts/shortcut_query.dart';
import 'package:otzaria/settings/view/settings_screen.dart';
import 'package:otzaria/shortcuts/catalog/shortcut_catalog.dart';
import 'package:otzaria/shortcuts/shortcut_table.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';

/// פריטי החיפוש של מסך הקיצורים, נגזרים מ-[ShortcutCatalog] כדי שכל פעולה
/// חדשה תהיה גם בחיפוש.
abstract final class ShortcutSearchEntries {
  /// הכרטיס שפותח את הנושא וגולל אל השורה לפי `expandSection`.
  static const String cardId = 'shortcuts.topics';

  static const String _title = 'קיצור: {action}';

  static final List<SettingsSearchEntry> all = [
    const SettingsSearchEntry(
      id: 'shortcuts.reset',
      title: 'איפוס קיצורי מקשים',
      subtitle: 'החזר את כל קיצורי המקשים לברירת המחדל',
      tab: SettingsTab.shortcuts,
      cardId: cardId,
      expandSection: ShortcutListModel.changedId,
      keywords: ['ברירת מחדל', 'מקלדת', 'קיצורים ששינית'],
    ),
    const SettingsSearchEntry(
      id: 'shortcuts.dynamic',
      title: 'קיצורים דינמיים',
      subtitle: 'קיצור לפעולה שאתה מגדיר בעצמך: שינוי ניקוד, טעמים או פיסוק, או העתקה עם תצוגה שונה',
      tab: SettingsTab.shortcuts,
      cardId: cardId,
      expandSection: ShortcutListModel.dynamicId,
      keywords: ['מקלדת'],
    ),
    for (final topic in ShortcutCatalog.topics) ...[
      for (final action in topic.actions)
        SettingsSearchEntry(
          id: 'shortcuts.${action.key}',
          title: _title,
          args: {'action': ShortcutValidator.shortcutNames[action.key]},
          subtitle: action.subtitle ?? topic.title,
          searchSubtitle: action.subtitle != null,
          tab: SettingsTab.shortcuts,
          cardId: cardId,
          expandSection: action.key,
          keywords: [
            ..._withShortcutPrefix(
              ShortcutValidator.shortcutNames[action.key]!,
            ),
            for (final keyword in action.keywords)
              ..._withShortcutPrefix(keyword),
            'מקלדת',
          ],
          isShown: (_) => ShortcutCatalog.isAvailable(action.key),
        ),
      for (final shortcut in topic.fixed)
        SettingsSearchEntry(
          id: 'shortcuts.${shortcut.id}',
          title: _title,
          args: {'action': shortcut.label},
          subtitle: 'קיצורים קבועים, אי אפשר לשנות',
          tab: SettingsTab.shortcuts,
          cardId: cardId,
          expandSection: shortcut.id,
          keywords: [
            ..._withShortcutPrefix(shortcut.label),
            ...shortcut.keywords,
            'מקלדת',
          ],
        ),
    ],
  ];

  /// "הדפסה" נמצאת גם כ"קיצור להדפסה", ו"הדף הבא" גם כ"קיצור לדף הבא".
  static List<String> _withShortcutPrefix(String text) => [
    text,
    'קיצור ל$text',
    if (text.startsWith('ה')) 'קיצור ל${text.substring(1)}',
  ];

  /// האם מקשי [query] מפעילים עכשיו את הפעולה של [entry].
  static bool usesKeys(
    SettingsSearchEntry entry,
    ShortcutQuery query,
    ShortcutTable table,
  ) {
    final id = entry.expandSection!;
    final fixed = ShortcutCatalog.fixed.where((shortcut) => shortcut.id == id);
    return query.matchesCombos(
      fixed.isEmpty ? [table.valueOf(id)] : fixed.first.combos,
    );
  }

  /// האם [entry] הוא קיצור של פעולה, שמוצג בלשונית הקיצורים כשורה עצמה.
  static bool isRow(SettingsSearchEntry entry) =>
      entry.cardId == cardId &&
      ShortcutCatalog.topicOf(entry.expandSection ?? '') != null;
}
