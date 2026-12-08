import 'dart:convert';

import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_user_folder_grants.dart';

/// יעדי קישור שהמשתמש אישר לתוסף לפתוח בלי לשאול שוב (`app.openUrl`).
///
/// יעד הוא סכמת אפליקציה אחת (`zayit:`) או אתר אחד (`https://host`), כך שאמון
/// ביעד אחד אינו פותח לתוסף שום אפליקציה או אתר אחר. נשמר ב-`_internal`, שאינו
/// נגיש לתוסף דרך `storage.*` ואינו משוחזר מגיבוי.
class PluginTrustedLinkTargets {
  const PluginTrustedLinkTargets(this._repo);

  final PluginRegistryRepository _repo;

  static const String key = 'trusted_link_targets';

  /// המפתח של היעד ש-[uri] פותח: הסכמה לאפליקציה, ה-origin לדף אינטרנט.
  static String targetOf(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return '$scheme:';
    final port = uri.hasPort ? ':${uri.port}' : '';
    return '$scheme://${uri.host.toLowerCase()}$port';
  }

  Future<List<String>> list(String pluginId) async {
    final raw = await _repo.getKV(
      pluginId,
      PluginUserFolderGrants.namespace,
      key,
    );
    if (raw == null) return const [];
    try {
      final decoded = jsonDecode(raw);
      return decoded is List ? decoded.whereType<String>().toList() : const [];
    } catch (_) {
      return const [];
    }
  }

  Future<bool> isTrusted(String pluginId, Uri uri) async =>
      (await list(pluginId)).contains(targetOf(uri));

  Future<void> trust(String pluginId, Uri uri) async {
    final targets = await list(pluginId);
    final target = targetOf(uri);
    if (targets.contains(target)) return;
    await _write(pluginId, [...targets, target]);
  }

  Future<void> revoke(String pluginId, String target) async {
    final targets = await list(pluginId);
    if (!targets.contains(target)) return;
    await _write(pluginId, [...targets]..remove(target));
  }

  Future<void> _write(String pluginId, List<String> targets) => _repo.setKV(
    pluginId,
    PluginUserFolderGrants.namespace,
    key,
    jsonEncode(targets),
  );
}
