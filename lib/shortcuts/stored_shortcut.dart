import 'package:equatable/equatable.dart';
import 'package:otzaria/shortcuts/shortcut_preferences.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';

/// מה ששמור עבור קיצור אחד, כדי להחזיר אותו בדיוק: מפתח חסר (ברירת המחדל)
/// שונה ממחרוזת ריקה (בוטל), וגם מברירת מחדל שנשמרה במפורש.
class StoredShortcut extends Equatable {
  const StoredShortcut({this.direct = const {}, this.central = const {}});

  /// לא נשמר ערך: הפעולה בברירת המחדל שלה.
  static const StoredShortcut unset = StoredShortcut();

  /// [value] שנשמר עבור [key]. מחרוזת ריקה = בוטל במפורש.
  factory StoredShortcut.value(String key, String value) {
    final canonical = ShortcutValidator.canonicalSettingKey(key);
    return StoredShortcut(
      direct: {canonical: value},
      central: {canonical: value},
    );
  }

  /// מפתח המפה שממנה התוכנה קוראת את כל הקיצורים.
  static const String centralKey = ShortcutValidator.centralShortcutsKey;

  /// הערכים במפתחות של הקיצור עצמו, כולל מפתחות ישנים שלו.
  final Map<String, String> direct;

  /// הערכים שלו במפה המרכזית.
  final Map<String, String> central;

  /// כל המפתחות שבהם הערך של [key] עשוי להיות שמור.
  static Set<String> storageKeysOf(String key) => {
    ShortcutValidator.canonicalSettingKey(key),
    ...ShortcutValidator.legacyKeysFor(key),
  };

  /// מה ששמור עכשיו עבור [key].
  factory StoredShortcut.read(String key) {
    final central = ShortcutPreferences.value(centralKey);
    return StoredShortcut(
      direct: {
        for (final storageKey in storageKeysOf(key))
          if (ShortcutPreferences.value(storageKey) case final String value)
            storageKey: value,
      },
      central: {
        for (final storageKey in storageKeysOf(key))
          if (central is Map)
            if (central[storageKey] case final String value) storageKey: value,
      },
    );
  }

  @override
  List<Object?> get props => [direct, central];
}
