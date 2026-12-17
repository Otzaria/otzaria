import 'dart:async';

import 'package:collection/collection.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

/// אמון החנות בתוספים, ממקור אחד לבדיקת העדכונים ולאסימונים שליד ארכיונים.
///
/// לכל תוסף נשמרת הרשומה בעלת ה-`iat` הגבוה. בדיקה מקוונת שהצליחה קובעת
/// לתוספים שבדקה, בלי קשר ל-`iat` (ראו [applyOnlineCheck]).
class PluginTrustStore {
  PluginTrustStore({
    String? Function()? reader,
    Future<void> Function(String json)? writer,
  }) : _reader = reader ?? _readSettings,
       _writer = writer ?? _writeSettings;

  static final PluginTrustStore instance = PluginTrustStore();

  final String? Function() _reader;
  final Future<void> Function(String json) _writer;
  final StreamController<void> _changes = StreamController<void>.broadcast();
  Map<String, PluginTrustRecord>? _records;

  /// נטען בקריאה הראשונה, לא בעלייה.
  Map<String, PluginTrustRecord> get records =>
      _records ??= decodePluginTrustRecords(_reader());

  /// הסימנים להצגה: רק תוספים שיש להם סימון.
  Map<String, PluginStoreTrust> get marks => Map.unmodifiable({
    for (final entry in records.entries)
      if (!entry.value.trust.isDefault) entry.key: entry.value.trust,
  });

  /// נורה אחרי כל שינוי ברשומות.
  Stream<void> get changes => _changes.stream;

  /// רשומה מאסימון חתום שליד ארכיון: נשמרת רק אם היא חדשה מהידועה.
  bool offer(String pluginId, PluginTrustRecord record) {
    final current = records[pluginId];
    if (current != null && current.iat >= record.iat) return false;
    _replace({...records, pluginId: record});
    return true;
  }

  /// תוצאת בדיקה מקוונת שהצליחה: [covered] מחליפה את הרשומות של התוספים
  /// שנבדקו, גם כשה-`iat` שלה נמוך מזה של אסימון מקומי.
  void applyOnlineCheck(Map<String, PluginTrustRecord> covered) {
    final next = {...records, ...covered};
    if (const MapEquality<String, PluginTrustRecord>().equals(next, records)) {
      return;
    }
    _replace(next);
  }

  void _replace(Map<String, PluginTrustRecord> next) {
    _records = Map.unmodifiable(next);
    unawaited(_writer(encodePluginTrustRecords(next)));
    _changes.add(null);
  }

  static String? _readSettings() => Settings.isInitialized
      ? Settings.getValue<String>(SettingsRepository.keyPluginStoreTrust)
      : null;

  static Future<void> _writeSettings(String json) async {
    if (!Settings.isInitialized) return;
    await Settings.setValue<String>(
      SettingsRepository.keyPluginStoreTrust,
      json,
    );
  }
}
