import 'package:equatable/equatable.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';

/// מה ששמור באחסון עבור קיצור אחד, כדי שאפשר יהיה להחזיר אותו בדיוק.
///
/// "לא נשמר ערך" (מפתח חסר) שונה מ"בוטל במפורש" (מחרוזת ריקה), וגם מברירת מחדל
/// שנשמרה: ברירת המחדל של תוסף נדחית רק בפני ערך שנשמר.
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
    final central = Settings.getValue<Map<dynamic, dynamic>>(centralKey);
    return StoredShortcut(
      direct: {
        for (final storageKey in storageKeysOf(key))
          storageKey: ?Settings.getValue<String>(storageKey),
      },
      central: {
        for (final storageKey in storageKeysOf(key))
          if (central?[storageKey] case final String value) storageKey: value,
      },
    );
  }

  @override
  List<Object?> get props => [direct, central];
}
