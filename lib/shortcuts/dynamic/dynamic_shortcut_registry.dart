import 'package:otzaria/shortcuts/shortcut_preferences.dart';

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';

/// רשימת הקיצורים הדינמיים של המשתמש. נשמרת כ-JSON תחת [settingsKey],
/// ומדווחת ל-[ShortcutValidator] כדי שזיהוי הקונפליקטים ומסך הקיצורים
/// יכירו בה כמו בכל קיצור אחר.
class DynamicShortcutRegistry extends ChangeNotifier {
  static const String settingsKey = ShortcutPreferences.dynamicKey;
  static const int maxShortcuts = 64;

  static final DynamicShortcutRegistry instance = DynamicShortcutRegistry._();
  DynamicShortcutRegistry._();

  @visibleForTesting
  DynamicShortcutRegistry.forTesting({this.persist = false}) : _loaded = true;

  /// false בבדיקות — בלי Settings.
  bool persist = true;
  bool _loaded = false;
  final List<DynamicShortcut> _shortcuts = [];

  List<DynamicShortcut> get shortcuts {
    _ensureLoaded();
    return List.unmodifiable(_shortcuts);
  }

  /// הקיצור ש-[event] מפעיל, אם יש.
  DynamicShortcut? match(KeyEvent event) => shortcuts
      .where((s) => ShortcutHelper.matchesShortcut(event, s.key))
      .firstOrNull;

  DynamicShortcut? byId(String id) {
    _ensureLoaded();
    for (final s in _shortcuts) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// מחליף את הרשימה בזיכרון במה שכבר נשמר תחת [settingsKey].
  void adopt(List<DynamicShortcut> shortcuts) {
    _loaded = true;
    final next = [...shortcuts];
    _shortcuts
      ..clear()
      ..addAll(next);
    _syncValidator();
    notifyListeners();
  }

  @visibleForTesting
  Future<void> replaceAll(List<DynamicShortcut> shortcuts) {
    adopt(shortcuts);
    if (!persist) return Future.value();
    final raw = encode(shortcuts);
    if (!Settings.containsKey(ShortcutPreferences.storageKey)) {
      return Settings.setValue(settingsKey, raw);
    }
    return ShortcutPreferences.update(
      (preferences) => preferences[settingsKey] = raw,
    );
  }

  @visibleForTesting
  void clear() => replaceAll(const []);

  /// מזהה חדש ייחודי.
  String newId() => DateTime.now().microsecondsSinceEpoch.toRadixString(36);

  /// קורא שוב את מה ששמור, אחרי שההגדרות אופסו או שוחזרו מגיבוי.
  void reload() =>
      loadFromJson(ShortcutPreferences.value(settingsKey) as String? ?? '');

  /// טוען מ-JSON גולמי.
  void loadFromJson(String raw) {
    _parse(raw);
    notifyListeners();
  }

  void _parse(String raw) {
    _shortcuts.clear();
    if (raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is! Map) continue;
            final s = DynamicShortcut.fromJson(Map<String, dynamic>.from(item));
            if (s != null) _shortcuts.add(s);
          }
        }
      } catch (_) {
        // JSON פגום — מתחילים מרשימה ריקה.
      }
    }
    _loaded = true;
    _syncValidator();
  }

  /// מה שנשמר תחת [settingsKey].
  static String encode(List<DynamicShortcut> shortcuts) =>
      jsonEncode([for (final s in shortcuts) s.toJson()]);

  void _ensureLoaded() {
    if (_loaded) return;
    _loaded = true;
    if (!persist) return;
    // בלי notifyListeners: הטעינה העצלה קורית בתוך build.
    _parse(ShortcutPreferences.value(settingsKey) as String? ?? '');
  }

  void _syncValidator() {
    ShortcutValidator.registerDynamicShortcuts({
      for (final s in _shortcuts)
        s.settingKey: (label: s.describe(), key: s.key),
    });
  }
}
