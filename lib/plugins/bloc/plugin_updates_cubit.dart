import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/download_network_policy.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:otzaria/plugins/services/plugin_download_service.dart';
import 'package:otzaria/plugins/services/plugin_installed_archive_prover.dart';
import 'package:otzaria/plugins/services/plugin_trust_store.dart';
import 'package:otzaria/plugins/services/plugin_update_check_service.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/update/app_release_version.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// מצב עדכוני התוספים הזמינים: מפה `pluginId -> עדכון`, אחרי סינון תוספים
/// שהמשתמש סגר להם את הצ'יפ בריצה הנוכחית, ואמון החנות האחרון שידוע.
@immutable
class PluginUpdatesState {
  final Map<String, PluginUpdateInfo> updates;
  final Map<String, PluginInstalledMark> trust;

  const PluginUpdatesState(this.updates, {this.trust = const {}});

  PluginUpdateInfo? updateFor(String pluginId) => updates[pluginId];

  /// סימון רק לארכיון שהותקן ונחתם; תוסף פיתוח אינו מאומת גם כשמזההו תואם.
  PluginTrustMark trustMarkFor(InstalledPlugin plugin) {
    if (!PluginUpdateCheckService.isStoreChecked(plugin)) {
      return PluginTrustMark.none;
    }
    // הרג׳יסטרי והאמון נשמרים בנפרד. נתיב חדש מונע ירושה של סימון קודם.
    final mark = trust[plugin.pluginId];
    return mark != null &&
            mark.version == plugin.version &&
            mark.installPath == plugin.installPath
        ? mark.trust.mark
        : PluginTrustMark.none;
  }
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
  final PluginTrustStore _trustStore;
  final PluginDownloadService Function() _downloadServiceFactory;
  final Future<InstalledPlugin?> Function(String pluginId) _readPlugin;
  late final StreamSubscription<void> _trustChanges;

  /// הורדות ההשוואה שרצות כעת; `null` כשאין.
  PluginDownloadService? _proofDownloads;

  @visibleForTesting
  Future<void> pendingProofs = Future.value();

  final Set<String> _dismissed = {};
  Map<String, PluginUpdateInfo> _fetched = const {};
  DateTime? _nextCheckAt;
  bool _checkInFlight = false;

  /// התוספים שנבדקו בבדיקה המוצלחת האחרונה; `null` אחרי כשל.
  Map<String, ({String version, String installPath})>? _checkedInstallations;

  PluginUpdatesCubit({
    PluginUpdateCheckService? service,
    Future<String> Function()? appVersionLoader,
    DateTime Function()? clock,
    PluginTrustStore? trustStore,
    PluginDownloadService Function()? downloadServiceFactory,
    Future<InstalledPlugin?> Function(String pluginId)? readPlugin,
  }) : _service = service ?? PluginUpdateCheckService(),
       _appVersionLoader = appVersionLoader ?? _loadAppVersion,
       _clock = clock ?? DateTime.now,
       _trustStore = trustStore ?? PluginTrustStore.instance,
       _downloadServiceFactory =
           downloadServiceFactory ?? PluginDownloadService.new,
       _readPlugin =
           readPlugin ??
           ((id) => PluginSystemDatabase.instance.getInstalledPlugin(id)),
       super(const PluginUpdatesState({})) {
    // התקנה, הסרה ואסימון שליד ארכיון מעדכנים את הסימון גם בלי בדיקה מקוונת.
    _trustChanges = _trustStore.changes.listen((_) {
      if (!isClosed) _emitFiltered();
    });
    if (_trustStore.marks.isNotEmpty) _emitFiltered();
    unawaited(_trustStore.load());
  }

  static Future<String> _loadAppVersion() async =>
      appReleaseVersion(await PackageInfo.fromPlatform());

  /// מפעילה בדיקת עדכונים אם עבר ה-TTL, או אם הותקן תוסף שטרם נבדק (כדי
  /// שסימון האמון שלו לא ימתין שעות). בטוחה לקריאה בכל פתיחת טאב תוסף.
  Future<void> ensureChecked(List<InstalledPlugin> plugins) async {
    if (_checkInFlight) return;
    final now = _clock();
    final nextCheckAt = _nextCheckAt;
    final eligible = {
      for (final plugin in PluginUpdateCheckService.eligiblePlugins(plugins))
        plugin.pluginId: (
          version: plugin.version,
          installPath: plugin.installPath,
        ),
    };
    final checked = _checkedInstallations;
    final hasUncheckedPlugin =
        checked != null &&
        eligible.entries.any((entry) => checked[entry.key] != entry.value);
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
        _checkedInstallations = null;
        return;
      }
      _nextCheckAt = _clock().add(checkTtl);
      _checkedInstallations = eligible;
      _fetched = result.updates;
      final unrecorded = await _trustStore.applyOnlineCheck(
        checked: eligible,
        present: result.present,
      );
      if (isClosed) return;
      _emitFiltered();
      unawaited(
        pendingProofs = _proveUnrecorded(unrecorded, result.present),
      );
    } finally {
      _checkInFlight = false;
    }
  }

  /// כשל (רשת, חנות) נבלע; הבדיקה המקוונת הבאה תנסה שוב.
  Future<void> _proveUnrecorded(
    List<PluginUnrecordedInstall> installs,
    Map<String, PluginStoreTokens> present,
  ) async {
    if (installs.isEmpty || _proofDownloads != null) return;
    final downloads = _proofDownloads = _downloadServiceFactory();
    final prover = PluginInstalledArchiveProver(
      _trustStore,
      downloads,
      readPlugin: _readPlugin,
    );
    try {
      for (final install in installs) {
        if (isClosed || !_service.canUseNetwork) return;
        final network = await DownloadNetworkPolicy.instance.refresh();
        if (network != DownloadNetworkStatus.allowed) return;
        final storeId = present[install.pluginId]?.storeId;
        if (storeId == null) continue;
        try {
          await prover.prove(
            install,
            archiveUri: PluginUpdateCheckService.archiveUri(
              storeId,
              install.claim.artifact.version,
            ),
          );
        } catch (error) {
          debugPrint('Plugin archive proof skipped: $error');
        }
      }
    } finally {
      _proofDownloads = null;
      downloads.dispose();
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
        trust: _trustStore.marks,
      ),
    );
  }

  @override
  Future<void> close() {
    // בלי await: המתנה לביטול תוקעת את close() תחת fake async (testWidgets).
    unawaited(_trustChanges.cancel());
    _proofDownloads?.dispose();
    return super.close();
  }
}
