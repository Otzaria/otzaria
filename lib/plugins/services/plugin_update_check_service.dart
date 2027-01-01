import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:http/http.dart' as http;
import 'package:otzaria/core/http_client_registry.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/services/plugin_trust_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

/// עדכון זמין לתוסף מותקן, כפי שהוחזר מבדיקת ה-batch מול החנות.
@immutable
class PluginUpdateInfo {
  final String pluginId;
  final String version;

  /// כתובת הורדה מוחלטת, מוצמדת לגרסה — מה שהוצג הוא מה שיותקן.
  final String downloadUrl;

  /// אסימון האמון של הארכיון המוצע; נבדק מול הארכיון שהותקן בפועל.
  final String? targetTrustToken;

  const PluginUpdateInfo({
    required this.pluginId,
    required this.version,
    required this.downloadUrl,
    this.targetTrustToken,
  });
}

/// תוצאת בדיקת ה-batch: עדכונים זמינים, והאסימונים של כל תוסף שבתשובה.
@immutable
class PluginStoreCheckResult {
  final Map<String, PluginUpdateInfo> updates;

  /// כל תוסף שהחנות החזירה, גם בלי עדכון; תוסף שנבדק ואינו כאן נעדר מהחנות.
  final Map<String, PluginStoreTokens> present;

  const PluginStoreCheckResult({
    this.updates = const {},
    this.present = const {},
  });
}

/// בדיקת עדכוני תוספים מול חנות התוספים — כולה בצד התוכנה, בלי שום מעורבות
/// או מוּדעות של התוסף עצמו.
///
/// קריאת batch אחת מכסה את כל התוספים המותקנים מארכיון (`packaged`); תוספי
/// פיתוח מוחרגים. כל כשל — רשת מסוננת, שרת לא זמין, timeout — נבלע בשקט:
/// אין UiSnack ואין לוג למשתמש, הצ'יפ פשוט לא יופיע.
class PluginUpdateCheckService {
  static const String storeBaseUrl = 'https://otzaria.org';
  static const Duration requestTimeout = Duration(seconds: 8);

  final http.Client _client;
  final bool Function() _updatesAllowedReader;

  PluginUpdateCheckService({
    http.Client? client,
    bool Function()? updatesAllowedReader,
  }) : _client = client ?? http.Client(),
       _updatesAllowedReader = updatesAllowedReader ?? updatesAllowed {
    if (client == null) {
      HttpClientRegistry.register(_client.close);
    }
  }

  bool get canUseNetwork => _updatesAllowedReader();

  /// האם מותר לבדוק עדכונים: לא במצב מנותק, ועדכוני תוכנה וספרים לא כובו.
  static bool updatesAllowed() {
    try {
      final isOfflineMode =
          Settings.getValue<bool>(SettingsRepository.keyOfflineMode) ?? false;
      final updatesEnabled =
          Settings.getValue<bool>(
            SettingsRepository.keySoftwareAndBookUpdatesEnabled,
          ) ??
          true;
      return !isOfflineMode && updatesEnabled;
    } catch (_) {
      // Settings לא אותחל (בדיקות/עלייה חלקית) — לא יוצאים לרשת.
      return false;
    }
  }

  /// בודקת עדכונים לכל התוספים הנתונים בקריאה אחת.
  ///
  /// העדכונים הם רק של תוספים שיש להם גרסה תואמת חדשה מהמותקנת; `null` =
  /// הבדיקה לא רצה או נכשלה (והכשל שקוף למשתמש).
  Future<PluginStoreCheckResult?> fetchUpdates(
    List<InstalledPlugin> plugins, {
    required String appVersion,
  }) async {
    if (!_updatesAllowedReader()) return null;

    final eligible = eligiblePlugins(plugins);
    if (eligible.isEmpty) return const PluginStoreCheckResult();

    try {
      final response = await _client
          .get(buildUpdatesUri(eligible, appVersion: appVersion))
          .timeout(requestTimeout);
      if (response.statusCode != 200) return null;
      final result = parseUpdatesResponse(response.body);
      if (result == null) return null;
      final requested = {for (final p in eligible) p.pluginId};
      return PluginStoreCheckResult(
        updates: result.updates,
        present: {
          for (final entry in result.present.entries)
            if (requested.contains(entry.key)) entry.key: entry.value,
        },
      );
    } catch (_) {
      return null;
    }
  }

  /// האם התוסף נבדק מול החנות; רק לו יכול להיות אמון מהחנות.
  static bool isStoreChecked(InstalledPlugin plugin) =>
      plugin.sourceType == 'packaged';

  /// התוספים שנבדקים מול החנות: הותקנו מארכיון (לא תוספי פיתוח). ההתאמה
  /// לחנות נעשית לפי מזהה המניפסט — גם תוסף חנות שהותקן ידנית מקובץ מכוסה.
  static List<InstalledPlugin> eligiblePlugins(List<InstalledPlugin> plugins) =>
      plugins.where(isStoreChecked).toList();

  /// כתובת ההורדה של גרסה מסוימת, גם כשאינה האחרונה בחנות.
  static Uri archiveUri(String storeId, String version) =>
      Uri.parse(storeBaseUrl).replace(
        pathSegments: ['api', 'plugins', '$storeId@$version', 'download'],
      );

  static final RegExp _storeId = RegExp(r'^[A-Za-z0-9]+$');

  @visibleForTesting
  static Uri buildUpdatesUri(
    List<InstalledPlugin> plugins, {
    required String appVersion,
  }) {
    final entries = plugins.map((p) => '${p.pluginId}@${p.version}').join(',');
    return Uri.parse('$storeBaseUrl/api/plugins/updates').replace(
      queryParameters: {'appVersion': appVersion, 'plugins': entries},
    );
  }

  /// מפרסרת את תשובת ה-batch: עדכונים בפועל, והאסימונים לכל רשומה (גם בלי
  /// עדכון). הבוליאנים הגלויים בתשובה אינם משמשים לסימון.
  /// תשובה שאינה במבנה הצפוי → `null` (כשל שקט), רשומה בודדת פגומה מדולגת.
  @visibleForTesting
  static PluginStoreCheckResult? parseUpdatesResponse(String body) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      return null;
    }
    if (decoded is! Map) return null;
    final updates = decoded['updates'];
    if (updates is! List) return null;

    final result = <String, PluginUpdateInfo>{};
    final present = <String, PluginStoreTokens>{};
    for (final entry in updates) {
      if (entry is! Map) continue;
      final uid = entry['uid'];
      if (uid is! String || uid.isEmpty) continue;
      final trustToken = entry['trustToken'];
      final targetTrustToken = entry['targetTrustToken'];
      final storeId = entry['id'];
      present[uid] = PluginStoreTokens(
        trustToken: trustToken is String ? trustToken : null,
        targetTrustToken: targetTrustToken is String ? targetTrustToken : null,
        storeId: storeId is String && _storeId.hasMatch(storeId)
            ? storeId
            : null,
      );
      if (entry['hasUpdate'] != true) continue;
      final version = entry['version'];
      final downloadUrl = entry['downloadUrl'];
      if (version is! String || version.isEmpty) continue;
      if (downloadUrl is! String || !downloadUrl.startsWith('/')) continue;
      result[uid] = PluginUpdateInfo(
        pluginId: uid,
        version: version,
        downloadUrl: '$storeBaseUrl$downloadUrl',
        targetTrustToken: present[uid]!.targetTrustToken,
      );
    }
    return PluginStoreCheckResult(updates: result, present: present);
  }
}
