import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:otzaria/plugins/services/plugin_update_check_service.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/update/app_release_version.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// מצב עדכוני התוספים הזמינים: מפה `pluginId -> עדכון`, אחרי סינון תוספים
/// שהמשתמש סגר להם את הצ'יפ בריצה הנוכחית, ואמון החנות האחרון שידוע.
@immutable
class PluginUpdatesState {
  final Map<String, PluginUpdateInfo> updates;
  final Map<String, PluginStoreTrust> trust;

  const PluginUpdatesState(this.updates, {this.trust = const {}});

  PluginUpdateInfo? updateFor(String pluginId) => updates[pluginId];

  /// תוסף פיתוח אינו נבדק מול החנות, ולכן אינו מאומת גם כשמזההו תואם.
  PluginTrustMark trustMarkFor(InstalledPlugin plugin) =>
      PluginUpdateCheckService.isStoreChecked(plugin)
      ? trust[plugin.pluginId]?.mark ?? PluginTrustMark.none
      : PluginTrustMark.none;
}

/// מחזיק את תוצאות בדיקת העדכונים עבור ה-UI.
///
/// בכוונה נפרד מ-`PluginSystemBloc`: הוא עובר דרך מצבי ביניים בזמן התקנה
/// וטעינה מחדש, וכל state נוסף שם מסכן את יציבות טאבי התוספים (ה-WebView
/// נהרס כשהטאב נעקר מהעץ).
class PluginUpdatesCubit extends Cubit<PluginUpdatesState> {
  /// כמה זמן תוצאת בדיקה (מוצלחת) תקפה לפני שפתיחת טאב תגרור בדיקה חדשה.
  static const Duration checkTtl = Duration(hours: 6);

  /// המתנה לניסיון חוזר אחרי כשל — קצרה מה-TTL כדי שכשל רגעי בפתיחת הטאב
  /// הראשון לא ישבית את הבדיקה לשעות.
  static const Duration retryTtl = Duration(minutes: 30);

  final PluginUpdateCheckService _service;
  final Future<String> Function() _appVersionLoader;
  final DateTime Function() _clock;
  final Future<void> Function(String json) _trustWriter;

  final Set<String> _dismissed = {};
  Map<String, PluginUpdateInfo> _fetched = const {};
  Map<String, PluginStoreTrust> _trust;
  DateTime? _nextCheckAt;
  bool _checkInFlight = false;

  /// התוספים שנבדקו בבדיקה המוצלחת האחרונה; `null` אחרי כשל.
  Set<String>? _checkedIds;

  PluginUpdatesCubit({
    PluginUpdateCheckService? service,
    Future<String> Function()? appVersionLoader,
    DateTime Function()? clock,
    String? Function()? trustReader,
    Future<void> Function(String json)? trustWriter,
  }) : _service = service ?? PluginUpdateCheckService(),
       _appVersionLoader = appVersionLoader ?? _loadAppVersion,
       _clock = clock ?? DateTime.now,
       _trustWriter = trustWriter ?? _writeStoredTrust,
       _trust = decodePluginTrustMap((trustReader ?? _readStoredTrust)()),
       super(const PluginUpdatesState({})) {
    if (_trust.isNotEmpty) _emitFiltered();
  }

  static Future<String> _loadAppVersion() async =>
      appReleaseVersion(await PackageInfo.fromPlatform());

  static String? _readStoredTrust() => Settings.isInitialized
      ? Settings.getValue<String>(SettingsRepository.keyPluginStoreTrust)
      : null;

  static Future<void> _writeStoredTrust(String json) async {
    if (!Settings.isInitialized) return;
    await Settings.setValue<String>(
      SettingsRepository.keyPluginStoreTrust,
      json,
    );
  }

  /// מפעילה בדיקת עדכונים אם עבר ה-TTL, או אם הותקן תוסף שטרם נבדק (כדי
  /// שסימון האמון שלו לא ימתין שעות). בטוחה לקריאה בכל פתיחת טאב תוסף.
  Future<void> ensureChecked(List<InstalledPlugin> plugins) async {
    if (_checkInFlight) return;
    final now = _clock();
    final nextCheckAt = _nextCheckAt;
    final eligibleIds = {
      for (final plugin in PluginUpdateCheckService.eligiblePlugins(plugins))
        plugin.pluginId,
    };
    final hasUncheckedPlugin =
        _checkedIds != null && !_checkedIds!.containsAll(eligibleIds);
    if (nextCheckAt != null &&
        now.isBefore(nextCheckAt) &&
        !hasUncheckedPlugin) {
      return;
    }

    _checkInFlight = true;
    try {
      final appVersion = await _appVersionLoader();
      final result = await _service.fetchUpdates(
        plugins,
        appVersion: appVersion,
      );
      if (isClosed) return;
      if (result == null) {
        _nextCheckAt = _clock().add(retryTtl);
        _checkedIds = null;
        return;
      }
      _nextCheckAt = _clock().add(checkTtl);
      _checkedIds = eligibleIds;
      _fetched = result.updates;
      // תוסף שנבדק ואינו בתשובה (למשל, אינו בחנות) אינו מאומת עוד.
      if (!const MapEquality<String, PluginStoreTrust>().equals(
        _trust,
        result.trust,
      )) {
        _trust = Map.unmodifiable(result.trust);
        unawaited(_trustWriter(encodePluginTrustMap(_trust)));
      }
      _emitFiltered();
    } finally {
      _checkInFlight = false;
    }
  }

  /// הסתרת הצ'יפ של תוסף עד סוף הריצה הנוכחית.
  void dismiss(String pluginId) {
    _dismissed.add(pluginId);
    _emitFiltered();
  }

  void _emitFiltered() {
    emit(
      PluginUpdatesState(
        Map.unmodifiable({
          for (final entry in _fetched.entries)
            if (!_dismissed.contains(entry.key)) entry.key: entry.value,
        }),
        trust: _trust,
      ),
    );
  }
}
