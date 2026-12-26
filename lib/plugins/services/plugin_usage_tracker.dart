import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';
import 'package:otzaria/plugins/services/plugin_new_tab_page_registry.dart';
import 'package:otzaria/plugins/services/plugin_store_link_parser.dart';
import 'package:otzaria/plugins/services/plugin_text_reader_registry.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

/// הרשאות שתוצאתן נראית גם בלי פעולה של המשתמש בתוסף: אירועים בלוח השנה,
/// התראות מתוזמנות וספרים ברשימת הספרייה.
const _passivePermissions = <String>{
  'published_data.write',
  'notifications.system',
  pluginLibraryBooksProvidePermission,
};

/// האם אפשר לקבוע בוודאות שהתוסף אינו בשימוש. תוסף שפועל ברקע או תורם
/// תוכן שמוצג מעצמו עשוי להועיל למשתמש בלי שום פעולה שלו.
bool isPluginUseMeasurable(InstalledPlugin plugin) {
  final manifest = plugin.manifest;
  if (manifest.permissions.any(_passivePermissions.contains)) return false;
  final startup = manifest.startup;
  // בלי תרומות מוצהרות, הרשאת הרקע מריצה את התוסף מהעלייה ועד הסגירה.
  if (startup == null || startup.isEmpty) return !plugin.runOnStartupGranted;
  if (startup.publishedData.isNotEmpty ||
      startup.libraryBooks.isNotEmpty ||
      startup.externalEditions.isNotEmpty) {
    return false;
  }
  return !plugin.runOnStartupGranted ||
      (startup.activationEvents.isEmpty && !startup.keepAlive);
}

/// האם אוצריא נשענת על התוסף: קורא הטקסט שנבחר, בעל כפתור ה-"+", או החנות
/// שקישורי התקנה נפתחים בה.
bool isPluginRequiredByApp(String pluginId) =>
    pluginId == PluginStoreLinkParser.storePluginId ||
    PluginTextReaderRegistry.instance.selectedPluginId == pluginId ||
    PluginNewTabPageRegistry.instance.activePluginId == pluginId;

@immutable
class _UsageRecord {
  /// ימי שימוש מלאים באוצריא שבהם התוסף היה זמין ולא היה בו שימוש.
  final int idleDays;

  /// היום האחרון (`yyyy-MM-dd`) שבו היה שימוש; `null` אם לא נרשם.
  final String? lastUsed;

  /// האם התוסף זמין מתחילת היום הנוכחי; `false` נשאר עד סוף היום.
  final bool? availableToday;

  /// המשתמש ביקש לא להתריע עליו שוב.
  final bool muted;

  const _UsageRecord({
    this.idleDays = 0,
    this.lastUsed,
    this.availableToday,
    this.muted = false,
  });

  static _UsageRecord? fromJson(Object? json) {
    if (json is! Map) return null;
    final idle = json['idle'];
    final used = json['used'];
    final available = json['available'];
    return _UsageRecord(
      idleDays: idle is int && idle > 0 ? idle : 0,
      lastUsed: used is String && DateTime.tryParse(used) != null ? used : null,
      availableToday: available is bool ? available : null,
      muted: json['muted'] == true,
    );
  }

  Map<String, Object> toJson() => {
    'idle': idleDays,
    'used': ?lastUsed,
    'available': ?availableToday,
    if (muted) 'muted': true,
  };

  _UsageRecord withAvailability(bool? available) => _UsageRecord(
    idleDays: idleDays,
    lastUsed: lastUsed,
    availableToday: available,
    muted: muted,
  );
}

/// מעקב מקומי אחר השימוש בתוספים ובהרחבות: כמה ימי שימוש באוצריא עברו מאז
/// השימוש האחרון בכל אחד. הנתונים נשמרים בהגדרות של המכשיר ואינם נשלחים.
///
/// רק תוספים ש-[sync] קיבל נרשמים, ולכן שימוש בכלי מובנה או בתוסף פיתוח
/// אינו נרשם כלל. הספירה אינה תלויה בסימון האמון של התוסף.
class PluginUsageTracker {
  PluginUsageTracker({
    String? Function()? reader,
    Future<void> Function(String json)? writer,
    DateTime Function()? clock,
  }) : _reader = reader ?? _readSettings,
       _writer = writer ?? _writeSettings,
       _clock = clock ?? DateTime.now;

  static PluginUsageTracker _instance = PluginUsageTracker();
  static PluginUsageTracker get instance => _instance;

  @visibleForTesting
  static set instance(PluginUsageTracker value) => _instance = value;

  /// ימי השימוש באוצריא בלי שימוש בתוסף, שאחריהם הוא נחשב שאינו בשימוש.
  static const int unusedAfterDays = 30;

  /// ימי השימוש באוצריא בין הודעה להודעה.
  static const int noticeIntervalDays = 30;

  /// דף שהוצג פחות מזה (מעבר בין כרטיסיות, כרטיסייה ששוחזרה) אינו שימוש.
  static const Duration viewDwell = Duration(seconds: 10);

  final String? Function() _reader;
  final Future<void> Function(String json) _writer;
  final DateTime Function() _clock;
  final StreamController<void> _changes = StreamController<void>.broadcast();

  /// נורה אחרי כל שינוי ברשומות. אסינכרוני, כי שימוש נרשם גם בזמן build.
  Stream<void> get changes => _changes.stream;

  bool _loaded = false;
  String? _day;
  int _usageDays = 0;
  int _nextNoticeDay = 0;
  Map<String, _UsageRecord> _records = {};

  /// הזמינות מהסנכרון האחרון, ליום חדש שמתחיל בלי סנכרון.
  Map<String, bool> _available = const {};
  final Map<String, DateTime> _shownSince = {};

  /// שימוש בתוסף ש-[sync] עוד לא קיבל, למשל מיד אחרי העלייה או אחרי התקנה
  /// בחלון אחר, עם היום שלו. נזקף בסנכרון הבא.
  final Map<String, String> _pendingUses = {};

  /// זמן ההתקנה מהסנכרון האחרון: התקנה אחרת באותו מזהה מתחילה מחדש.
  Map<String, DateTime> _installedAt = const {};

  /// שימוש ממשי של המשתמש: פתיחה, לחיצה או תוצאה שביקש מהתוסף.
  void recordUse(String pluginId) {
    if (!_startDayIfNeeded()) return;
    _markUsed(pluginId);
  }

  /// הדפים שמוצגים עכשיו למשתמש. דף נחשב לשימוש רק אחרי [viewDwell].
  void updateShownPages(Set<String> pluginIds) {
    if (pluginIds.isEmpty && _shownSince.isEmpty) return;
    _creditShownPages();
    _shownSince.removeWhere((id, _) => !pluginIds.contains(id));
    final now = _clock();
    for (final id in pluginIds) {
      _shownSince.putIfAbsent(id, () => now);
    }
  }

  /// המשתמש פעיל באוצריא: פותח יום שימוש חדש אם התאריך התחלף.
  void noteAppActive() => _startDayIfNeeded();

  /// מעדכן את התוספים המותקנים ואת זמינותם. תוסף פיתוח ותוסף שהוסר יוצאים
  /// מהמעקב, ואם יחזרו אליו הספירה תתחיל מחדש.
  void sync(
    Iterable<InstalledPlugin> plugins, {
    required bool isOfflineMode,
  }) {
    if (!_load()) return;
    _available = {
      for (final plugin in plugins)
        if (!plugin.isDevelopment)
          plugin.pluginId:
              plugin.enabled && !(isOfflineMode && plugin.blockedInOfflineMode),
    };
    final installedAt = {
      for (final plugin in plugins)
        if (!plugin.isDevelopment) plugin.pluginId: plugin.installedAt,
    };
    final replaced = {
      for (final MapEntry(key: id, value: at) in installedAt.entries)
        if (_installedAt[id]?.isAtSameMomentAs(at) == false) id,
    };
    _installedAt = installedAt;
    // היום הקודם נסגר לפי מה שנשמר בו, לפני שהזמינות של היום נרשמת.
    _startDayIfNeeded();
    var changed =
        replaced.isNotEmpty ||
        _records.keys.any((id) => !_available.containsKey(id));
    final next = <String, _UsageRecord>{};
    for (final MapEntry(key: id, value: available) in _available.entries) {
      final record = replaced.contains(id) ? null : _records[id];
      final today = available && record?.availableToday != false;
      changed |= record?.availableToday != today;
      final usedOn = available ? _pendingUses[id] : null;
      next[id] = (record ?? _UsageRecord(lastUsed: usedOn)).withAvailability(
        today,
      );
    }
    _pendingUses.clear();
    if (!changed) return;
    _records = next;
    _save();
  }

  /// הפעלה מחדש של תוסף מושבת פותחת לו תקופת חוסר שימוש חדשה.
  void restart(String pluginId) {
    if (!_startDayIfNeeded()) return;
    final record = _records[pluginId];
    if (record == null || record.idleDays == 0) return;
    _records[pluginId] = _UsageRecord(
      lastUsed: record.lastUsed,
      availableToday: record.availableToday,
      muted: record.muted,
    );
    _save();
  }

  /// יום השימוש האחרון בתוסף, ככל שנרשם.
  DateTime? lastUsedOf(String pluginId) {
    if (!_load()) return null;
    final day = _records[pluginId]?.lastUsed;
    return day == null ? null : DateTime.parse(day);
  }

  /// האם לסמן את התוסף בממשק הניהול כמי שאינו בשימוש לאורך זמן.
  bool isUnused(InstalledPlugin plugin) {
    if (!_load() || plugin.isDevelopment) return false;
    final record = _records[plugin.pluginId];
    return record != null &&
        record.idleDays >= unusedAfterDays &&
        plugin.enabled &&
        isPluginUseMeasurable(plugin) &&
        !isPluginRequiredByApp(plugin.pluginId);
  }

  /// בדיקה חוזרת ברגע ההסרה: שימוש מכל חלון, גם דף שעדיין מוצג, מבטל אותה.
  bool isStillUnused(InstalledPlugin plugin) {
    _creditShownPages();
    return _available[plugin.pluginId] == true && isUnused(plugin);
  }

  /// התוספים להודעה הבאה; ריק כל עוד לא עברו [noticeIntervalDays] מהקודמת.
  List<InstalledPlugin> dueForNotice(Iterable<InstalledPlugin> plugins) {
    if (!_load() || _usageDays < _nextNoticeDay) return const [];
    _creditShownPages();
    return [
      for (final plugin in plugins)
        if (_records[plugin.pluginId]?.muted == false &&
            _available[plugin.pluginId] == true &&
            isUnused(plugin))
          plugin,
    ];
  }

  /// נקרא לפני ההצגה, כדי שסגירת התוכנה באמצע לא תחזיר את ההודעה בכל הפעלה.
  void noticeShown() {
    if (!_load()) return;
    _nextNoticeDay = _usageDays + noticeIntervalDays;
    _save();
  }

  /// "אל תציג שוב". תקף לתוספים שהוצגו, עד שהם מוסרים.
  void mute(Iterable<String> pluginIds) {
    if (!_load()) return;
    for (final id in pluginIds) {
      final record = _records[id];
      if (record == null) continue;
      _records[id] = _UsageRecord(
        idleDays: record.idleDays,
        lastUsed: record.lastUsed,
        availableToday: record.availableToday,
        muted: true,
      );
    }
    _save();
  }

  void _creditShownPages() {
    if (_shownSince.isEmpty || _day == null || !_load()) return;
    final now = _clock();
    for (final MapEntry(key: id, value: since) in _shownSince.entries) {
      if (now.difference(since) >= viewDwell) _markUsed(id);
    }
  }

  void _markUsed(String pluginId) {
    // תוסף מושבת או חסום מציג רק הודעה שהוא אינו זמין.
    if (_available[pluginId] == false) return;
    final record = _records[pluginId];
    if (record == null) {
      if (_day case final day?) _pendingUses[pluginId] = day;
      return;
    }
    if (record.lastUsed == _day && record.idleDays == 0) return;
    _records[pluginId] = _UsageRecord(
      lastUsed: _day,
      availableToday: record.availableToday,
      muted: record.muted,
    );
    _save();
  }

  /// סוגר את יום השימוש הקודם ופותח את הנוכחי. `false` כשאין עדיין הגדרות.
  bool _startDayIfNeeded() {
    if (!_load()) return false;
    final today = _dayKey(_clock());
    final previous = _day;
    if (previous == today) return true;
    // דף שהוצג עד עכשיו שייך ליום הקודם, וביום החדש הוא נמדד מההתחלה.
    _creditShownPages();
    _shownSince.updateAll((_, _) => _clock());
    if (previous != null && today.compareTo(previous) < 0) {
      // מעבר לאזור זמן מערבי חוזר ליום שכבר נספר; שעון שתוקן אחורה יותר מזה
      // מתחיל לספור מהתאריך החדש.
      final back = DateTime.parse(previous).difference(DateTime.parse(today));
      if (back <= const Duration(hours: 25)) return true;
      _day = today;
      _save();
      return true;
    }
    _records = {
      for (final MapEntry(key: id, value: record) in _records.entries)
        id: _UsageRecord(
          idleDays:
              record.idleDays +
              (record.availableToday == true && record.lastUsed != previous
                  ? 1
                  : 0),
          lastUsed: record.lastUsed,
          availableToday: _available[id],
          muted: record.muted,
        ),
    };
    _day = today;
    _usageDays++;
    _save();
    return true;
  }

  static String _dayKey(DateTime time) =>
      '${time.year.toString().padLeft(4, '0')}-'
      '${time.month.toString().padLeft(2, '0')}-'
      '${time.day.toString().padLeft(2, '0')}';

  bool _load() {
    if (_loaded) return true;
    final String? raw;
    try {
      raw = _reader();
    } on StateError {
      return false;
    }
    _loaded = true;
    Object? json;
    try {
      if (raw != null && raw.isNotEmpty) json = jsonDecode(raw);
    } on FormatException {
      json = null;
    }
    if (json is! Map || json['v'] != 1) return true;
    final day = json['day'];
    final usageDays = json['days'];
    final nextNoticeDay = json['nextNotice'];
    final records = json['plugins'];
    if (day is String && DateTime.tryParse(day) != null) _day = day;
    if (usageDays is int) _usageDays = usageDays;
    if (nextNoticeDay is int) _nextNoticeDay = nextNoticeDay;
    if (records is Map) {
      for (final MapEntry(:key, :value) in records.entries) {
        final record = _UsageRecord.fromJson(value);
        if (key is String && record != null) _records[key] = record;
      }
    }
    return true;
  }

  void _save() {
    unawaited(
      _writer(
        jsonEncode({
          'v': 1,
          'day': _day,
          'days': _usageDays,
          'nextNotice': _nextNoticeDay,
          'plugins': {
            for (final MapEntry(key: id, value: record) in _records.entries)
              id: record.toJson(),
          },
        }),
      ),
    );
    _changes.add(null);
  }

  static String? _readSettings() {
    if (!Settings.isInitialized) {
      throw StateError('Settings are not initialized yet');
    }
    return Settings.getValue<String>(SettingsRepository.keyPluginUsage);
  }

  static Future<void> _writeSettings(String json) async {
    if (!Settings.isInitialized) return;
    await Settings.setValue<String>(SettingsRepository.keyPluginUsage, json);
  }
}
