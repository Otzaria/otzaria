import 'dart:convert';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tools/measurement_converter/measurement_link.dart';

/// חישוב שנשמר בהיסטוריה: מה הומר, והתוצאה כפי שהוצגה.
class MeasurementHistoryEntry {
  const MeasurementHistoryEntry({required this.link, required this.result});

  final MeasurementLink link;
  final String result;

  String get expression => '${link.value} ${link.fromUnit} =';
  String get outcome => '$result ${link.toUnit}';
  String get copyText => '$expression $outcome';

  static MeasurementHistoryEntry? _fromJson(Object? json) {
    if (json is! Map) return null;
    final fields = {
      for (final MapEntry(:key, :value) in json.entries)
        if (key is String && value is String) key: value,
    };
    final link = MeasurementLink.fromParameters(fields);
    final result = fields['result'];
    if (link == null ||
        result == null ||
        double.tryParse(result)?.isFinite != true) {
      return null;
    }
    return MeasurementHistoryEntry(link: link, result: result);
  }

  Map<String, String> _toJson() => {...link.toParameters(), 'result': result};
}

/// היסטוריית החישובים של מדות ושיעורים, מהחדש לישן.
///
/// נשמרת בהגדרות כ-JSON כדי שתישאר גם אחרי סגירת הכלי והתוכנה.
abstract final class MeasurementHistoryStore {
  static const String key = 'key-measurements-history';

  static const int maxEntries = 100;

  static int _clearGeneration = 0;

  /// מאפשר לכל מופעי הכלי לבטל רישומים שתוזמנו לפני מחיקת ההיסטוריה.
  static int get clearGeneration => _clearGeneration;

  static List<MeasurementHistoryEntry> load() {
    final raw = Settings.getValue<String>(key, defaultValue: '') ?? '';
    if (raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final item in decoded) ?MeasurementHistoryEntry._fromJson(item),
      ];
    } on FormatException {
      // ערך פגום בהגדרות לא ימנע את פתיחת הכלי.
      return const [];
    }
  }

  /// מוסיף את [entry] לראש הרשימה. חישוב זהה שכבר קיים עולה לראש ואינו נכפל.
  static Future<void> add(MeasurementHistoryEntry entry) =>
      _save([entry, ..._without(entry)].take(maxEntries));

  static Future<void> remove(MeasurementHistoryEntry entry) =>
      _save(_without(entry));

  static Future<void> clear() {
    _clearGeneration++;
    return _save(const []);
  }

  static Iterable<MeasurementHistoryEntry> _without(
    MeasurementHistoryEntry entry,
  ) {
    final uri = entry.link.toUri();
    return load().where((other) => other.link.toUri() != uri);
  }

  static Future<void> _save(Iterable<MeasurementHistoryEntry> entries) =>
      Settings.setValue<String>(
        key,
        jsonEncode([for (final entry in entries) entry._toJson()]),
      );
}
