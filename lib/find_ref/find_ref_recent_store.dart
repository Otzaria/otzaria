import 'dart:convert';

import 'package:otzaria/settings/engine/app_settings_store.dart';

/// שאילתות האיתור האחרונות שהובילו לפתיחת מקור, מהחדשה לישנה.
///
/// נשמרות בהגדרות כ-JSON כדי שיישרדו בין הפעלות, ומוצגות בחלונית האיתור
/// כהצעות בלחיצה אחת.
class FindRefRecentStore {
  FindRefRecentStore._();

  static const String settingsKey = 'key-find-ref-recent-queries';

  /// מספר השאילתות שנשמרות. החלונית מציגה רק את הראשונות שבהן.
  static const int maxEntries = 12;

  /// מחזיר את השאילתות השמורות, מהחדשה לישנה. רשימה ריקה אם אין.
  static List<String> load() {
    final raw = Settings.getValue<String>(settingsKey, defaultValue: '') ?? '';
    if (raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final entry in decoded)
          if (entry is String && entry.trim().isNotEmpty) entry,
      ];
    } catch (_) {
      // ערך פגום בהגדרות לא ימנע את פתיחת החלונית.
      return const [];
    }
  }

  /// מוסיף את [query] לראש הרשימה. שאילתה זהה שכבר קיימת עולה לראש
  /// במקום להיכפל.
  static void remember(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    final entries = load().where((entry) => entry != trimmed).toList()
      ..insert(0, trimmed);
    if (entries.length > maxEntries) {
      entries.removeRange(maxEntries, entries.length);
    }
    Settings.setValue<String>(settingsKey, jsonEncode(entries));
  }

  /// מוחק שאילתה אחת.
  static void forget(String query) {
    final entries = load().where((entry) => entry != query).toList();
    Settings.setValue<String>(settingsKey, jsonEncode(entries));
  }

  /// מוחק את כל השאילתות השמורות.
  static void clear() =>
      Settings.setValue<String>(settingsKey, jsonEncode(const []));
}
