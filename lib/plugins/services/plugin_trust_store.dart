import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:otzaria/plugins/services/plugin_trust_token.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

/// האסימונים שרשומת תוסף נשאה בתשובת בדיקת העדכונים.
@immutable
class PluginStoreTokens {
  /// לארכיון של הגרסה המותקנת.
  final String? trustToken;

  /// לארכיון של הגרסה המוצעת לעדכון.
  final String? targetTrustToken;

  const PluginStoreTokens({this.trustToken, this.targetTrustToken});
}

/// ארכיון מותקן והאסימון שמעיד עליו (אם יש).
@immutable
class _InstalledTrust {
  final PluginArtifact artifact;
  final String? token;

  /// תוכן [token] אחרי אימות; `null` כשאין אסימון או שאינו תקף.
  final PluginTrustClaim? claim;

  const _InstalledTrust(this.artifact, {this.token, this.claim});
}

/// אמון החנות בתוספים המותקנים, קשור לארכיון שהותקן בפועל.
///
/// סימון מוצג רק מאסימון חתום שמעיד על אותו מזהה, גרסה ו-SHA-256 של הארכיון
/// שנרשם בסיום התקנה מוצלחת, ושה-`iat` שלו אינו נמוך מהחדש ביותר שנראה
/// לתוסף. אסימון ישן לעולם אינו דורס חדש ממנו.
class PluginTrustStore {
  PluginTrustStore({
    String? Function()? reader,
    Future<void> Function(String json)? writer,
    this.publicKey = PluginTrustToken.pinnedPublicKey,
  }) : _reader = reader ?? _readSettings,
       _writer = writer ?? _writeSettings;

  static final PluginTrustStore instance = PluginTrustStore();

  final String publicKey;
  final String? Function() _reader;
  final Future<void> Function(String json) _writer;
  final StreamController<void> _changes = StreamController<void>.broadcast();

  Map<String, _InstalledTrust> _installed = const {};
  Map<String, int> _latestIat = const {};
  Set<String> _absent = const {};
  bool _loaded = false;

  /// נורה אחרי כל שינוי ברשומות.
  Stream<void> get changes => _changes.stream;

  /// הסימנים להצגה, לפי מזהה תוסף; תקפים רק לגרסה שבסימון.
  Map<String, PluginInstalledMark> get marks {
    _ensureLoaded();
    return Map.unmodifiable({
      for (final MapEntry(key: id, value: entry) in _installed.entries)
        if (_showsMark(id, entry) &&
            entry.claim!.trust.mark != PluginTrustMark.none)
          id: PluginInstalledMark(entry.artifact.version, entry.claim!.trust),
    });
  }

  @visibleForTesting
  PluginArtifact? artifactOf(String pluginId) {
    _ensureLoaded();
    return _installed[pluginId]?.artifact;
  }

  @visibleForTesting
  String? tokenOf(String pluginId) {
    _ensureLoaded();
    return _installed[pluginId]?.token;
  }

  @visibleForTesting
  int? latestIatOf(String pluginId) {
    _ensureLoaded();
    return _latestIat[pluginId];
  }

  @visibleForTesting
  bool isAbsentFromStore(String pluginId) {
    _ensureLoaded();
    return _absent.contains(pluginId);
  }

  bool _showsMark(String id, _InstalledTrust entry) {
    final claim = entry.claim;
    return claim != null &&
        claim.artifact == entry.artifact &&
        claim.iat >= (_latestIat[id] ?? 0) &&
        !_absent.contains(id);
  }

  /// התקנה או עדכון של [pluginId] הושלמו מהארכיון [artifact]. מחליף כל רשומה
  /// קודמת; רק אסימון של ההתקנה הזו ([sidecarToken] שליד הארכיון, או
  /// [storeToken] שהחנות מסרה לגרסת העדכון) יכול לסמן אותה.
  void recordInstall(
    String pluginId,
    PluginArtifact artifact, {
    String? sidecarToken,
    String? storeToken,
  }) {
    _ensureLoaded();
    final previousLatest = _latestIat[pluginId] ?? 0;
    final sidecar = _verify(sidecarToken, pluginId);
    final store = _verify(storeToken, pluginId);
    _observe(pluginId, [sidecar, store]);
    final latest = _latestIat[pluginId] ?? 0;
    final absent = _absent.contains(pluginId);

    bool usable(PluginTrustClaim? claim) =>
        claim != null && claim.artifact == artifact && claim.iat >= latest;
    // אחרי שהתוסף נעלם מהחנות, רק אסימון שנחתם אחר כך מחזיר אותו.
    final sidecarOk =
        usable(sidecar) && (!absent || sidecar!.iat > previousLatest);
    final storeOk = usable(store);

    final (token, claim) = switch ((sidecarOk, storeOk)) {
      (true, true) when sidecar!.iat > store!.iat => (sidecarToken, sidecar),
      (_, true) => (storeToken, store),
      (true, false) => (sidecarToken, sidecar),
      _ => (null, null),
    };
    _installed = {
      ..._installed,
      pluginId: _InstalledTrust(artifact, token: token, claim: claim),
    };
    if (claim != null) _absent = {..._absent}..remove(pluginId);
    _save();
  }

  /// התוסף הוסר או הוחלף שלא דרך התקנה (שחזור גיבוי): הארכיון והאסימון
  /// נמחקים, וה-`iat` האחרון נשמר כדי שאסימון ישן לא יחזיר סימון.
  void forget(String pluginId) {
    _ensureLoaded();
    if (!_installed.containsKey(pluginId)) return;
    _installed = {..._installed}..remove(pluginId);
    _save();
  }

  /// בדיקה מקוונת שהצליחה עבור [checked]. תוסף שאינו ב-[present] (לא בחנות,
  /// מוסתר או מושעה) מאבד את האסימון ומסומן כנעדר.
  void applyOnlineCheck({
    required Set<String> checked,
    required Map<String, PluginStoreTokens> present,
  }) {
    _ensureLoaded();
    var changed = false;
    final installed = {..._installed};
    final absent = {..._absent};
    for (final id in checked) {
      final entry = installed[id];
      final tokens = present[id];
      if (tokens == null) {
        changed |= absent.add(id);
        if (entry != null && entry.token != null) {
          installed[id] = _InstalledTrust(entry.artifact);
          changed = true;
        }
        continue;
      }
      final current = _verify(tokens.trustToken, id);
      changed |= _observe(id, [
        current,
        _verify(tokens.targetTrustToken, id),
      ]);
      if (entry == null) continue;
      final latest = _latestIat[id] ?? 0;
      if (current != null && current.artifact == entry.artifact) {
        // אסימון ישן מתשובה שמורה אינו דורס את החדש שכבר נשמר.
        if (current.iat < latest) continue;
        if (entry.token != tokens.trustToken) {
          installed[id] = _InstalledTrust(
            entry.artifact,
            token: tokens.trustToken,
            claim: current,
          );
          changed = true;
        }
        changed |= absent.remove(id);
      } else if (entry.token != null) {
        installed[id] = _InstalledTrust(entry.artifact);
        changed = true;
      }
    }
    if (!changed) return;
    _installed = installed;
    _absent = absent;
    _save();
  }

  /// מעלה את ה-`iat` האחרון של התוסף לפי כל אסימון תקף; `true` אם השתנה.
  bool _observe(String pluginId, Iterable<PluginTrustClaim?> claims) {
    var latest = _latestIat[pluginId] ?? 0;
    for (final claim in claims) {
      if (claim != null && claim.iat > latest) latest = claim.iat;
    }
    if (latest == (_latestIat[pluginId] ?? 0)) return false;
    _latestIat = {..._latestIat, pluginId: latest};
    return true;
  }

  PluginTrustClaim? _verify(String? token, String pluginId) =>
      PluginTrustToken.verify(token, pluginId: pluginId, publicKey: publicKey);

  void _ensureLoaded() {
    if (_loaded) return;
    _loaded = true;
    final Object? decoded;
    try {
      final raw = _reader();
      if (raw == null || raw.isEmpty) return;
      decoded = jsonDecode(raw);
    } on FormatException {
      return;
    }
    if (decoded is! Map || decoded['v'] != 2) return;
    final installed = decoded['installed'];
    final latestIat = decoded['latestIat'];
    final absent = decoded['absent'];
    final entries = <String, _InstalledTrust>{};
    if (installed is Map) {
      for (final MapEntry(:key, :value) in installed.entries) {
        if (key is! String || key.isEmpty) continue;
        final entry = _decodeInstalled(key, value);
        if (entry != null) entries[key] = entry;
      }
    }
    _installed = entries;
    _latestIat = {
      if (latestIat is Map)
        for (final MapEntry(:key, :value) in latestIat.entries)
          if (key is String && value is int && value >= 0) key: value,
    };
    _absent = {
      if (absent is List)
        for (final id in absent)
          if (id is String) id,
    };
  }

  /// רשומה שמורה; האסימון מאומת מחדש ולא נסמך על מה שנשמר לצידו.
  _InstalledTrust? _decodeInstalled(String id, Object? json) {
    if (json is! Map) return null;
    final artifact = PluginArtifact.fromJson(json);
    if (artifact == null) return null;
    final token = json['token'];
    final claim = token is String ? _verify(token, id) : null;
    return _InstalledTrust(
      artifact,
      token: claim == null ? null : token as String,
      claim: claim,
    );
  }

  void _save() {
    unawaited(
      _writer(
        jsonEncode({
          'v': 2,
          'installed': {
            for (final MapEntry(key: id, value: entry) in _installed.entries)
              id: {
                ...entry.artifact.toJson(),
                if (entry.token != null) 'token': entry.token,
              },
          },
          'latestIat': _latestIat,
          'absent': _absent.toList()..sort(),
        }),
      ),
    );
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
