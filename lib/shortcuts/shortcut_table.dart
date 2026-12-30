import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/shortcuts/catalog/shortcut_catalog.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_registry.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';

/// תמונת מצב של כל הקיצורים, מקריאה אחת של ההגדרות: מה הצירוף של כל פעולה,
/// מי עוד משתמש בו ומה המשתמש שינה.
class ShortcutTable {
  ShortcutTable._(this._values, this._names, this._stored);

  factory ShortcutTable.read() {
    // הטעינה העצלה רושמת בוולידטור את הקיצורים הדינמיים לפני הקריאה.
    DynamicShortcutRegistry.instance.shortcuts;
    final keys = ShortcutValidator.shortcutKeys.where(
      ShortcutCatalog.isAvailable,
    );
    return ShortcutTable._(
      {for (final key in keys) key: ShortcutValidator.getShortcutValue(key)},
      ShortcutValidator.shortcutNames,
      {
        for (final key in ShortcutValidator.declaredPluginShortcutKeys)
          if (Settings.containsKey(key)) key,
      },
    );
  }

  /// המצב אחרי איפוס: ברירות מחדל, והקיצורים הדינמיים כמו שהם. תוסף מפנה את
  /// ברירת המחדל שלו לכל מי שכבר משתמש בה.
  factory ShortcutTable.afterReset() {
    final current = ShortcutTable.read();
    final values = <String, String?>{
      for (final key in current.keys)
        if (!ShortcutValidator.pluginShortcuts.containsKey(key))
          key: isDynamic(key) ? current.valueOf(key) : defaultOf(key),
    };
    return ShortcutTable._(values, current._names, const {});
  }

  final Map<String, String?> _values;
  final Map<String, String> _names;

  /// קיצורי תוספים שנשמר להם ערך. בלעדיו הערך הריק הוא ברירת מחדל שנדחתה.
  final Set<String> _stored;

  late final Map<String, Set<String>> _keysByKeystroke = () {
    final result = <String, Set<String>>{};
    for (final MapEntry(:key, :value) in _values.entries) {
      for (final keystroke in ShortcutHelper.keystrokesOf(value ?? '')) {
        (result[keystroke] ??= {}).add(key);
      }
    }
    return result;
  }();

  Iterable<String> get keys => _values.keys;

  /// הצירוף של [key], או מחרוזת ריקה כשאין לו קיצור.
  String valueOf(String key) => _values[key] ?? '';

  String nameOf(String key) => _names[key] ?? key;

  static bool isDynamic(String key) =>
      key.startsWith(DynamicShortcut.settingKeyPrefix);

  /// צירוף ברירת המחדל של [key], או מחרוזת ריקה כשאין לו.
  static String defaultOf(String key) =>
      ShortcutHelper.normalizeShortcut(
        ShortcutValidator.pluginShortcuts[key]?.defaultKey ??
            ShortcutValidator.defaultShortcuts[key] ??
            '',
      ) ??
      '';

  /// האם המשתמש נתן ל-[key] צירוף אחר, או ביטל אותו.
  bool isChanged(String key) {
    if (isDynamic(key) || valueOf(key) == defaultOf(key)) return false;
    return !ShortcutValidator.pluginShortcuts.containsKey(key) ||
        _stored.contains(key);
  }

  /// הפעולות שההקשה [combo] מפעילה, ואינן רשאיות לחלוק אותה עם [forKey].
  List<String> holdersOf(String combo, {String forKey = ''}) => {
    for (final keystroke in ShortcutHelper.keystrokesOf(combo))
      for (final key in _keysByKeystroke[keystroke] ?? const <String>{})
        if (key != forKey && !ShortcutValidator.canShareShortcut(forKey, key))
          key,
  }.toList();

  /// הפעולות שמתנגשות עכשיו עם [key].
  List<String> conflictsOf(String key) {
    final combo = valueOf(key);
    return combo.isEmpty ? const [] : holdersOf(combo, forKey: key);
  }
}
