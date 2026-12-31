import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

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

  /// מזהה התוסף בחנות, לכתובת ההורדה של ארכיון הגרסה המותקנת.
  final String? storeId;

  const PluginStoreTokens({
    this.trustToken,
    this.targetTrustToken,
    this.storeId,
  });
}

/// התקנה בלי ארכיון רשום, שהחנות חתמה על סימון לגרסה שלה.
@immutable
class PluginUnrecordedInstall {
  final String pluginId;
  final String installPath;
  final String token;
  final PluginTrustClaim claim;

  const PluginUnrecordedInstall({
    required this.pluginId,
    required this.installPath,
    required this.token,
    required this.claim,
  });

  String get _key => '${claim.artifact.sha256} $installPath';
}

/// ארכיון מותקן והאסימון שמעיד עליו (אם יש).
@immutable
class _InstalledTrust {
  final PluginArtifact artifact;
  final String installPath;
  final String? token;

  /// תוכן [token] אחרי אימות; `null` כשאין אסימון או שאינו תקף.
  final PluginTrustClaim? claim;

  const _InstalledTrust(
    this.artifact,
    this.installPath, {
    this.token,
    this.claim,
  });
}

/// מאמת אסימונים (`(pluginId, token)`) ומחזיר את תוכנם לפי הסדר.
typedef PluginTrustVerifier = Future<List<PluginTrustClaim?>> Function(
  List<(String, String)> tokens,
  String publicKey,
);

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
    PluginTrustVerifier? verifier,
  }) : _reader = reader ?? _readSettings,
       _writer = writer ?? _writeSettings,
       _verifier = verifier ?? verifyInIsolate;

  static final PluginTrustStore instance = PluginTrustStore();

  final String publicKey;
  final String? Function() _reader;
  final Future<void> Function(String json) _writer;
  final PluginTrustVerifier _verifier;
  final StreamController<void> _changes = StreamController<void>.broadcast();

  Map<String, _InstalledTrust> _installed = const {};
  Map<String, int> _latestIat = const {};
  Set<String> _absent = const {};

  /// התקנות שהושוו לארכיון החנות ונמצאו שונות ממנו; לא מורידים אותו שוב.
  Map<String, String> _mismatched = const {};
  Future<bool>? _loading;

  /// אימות Ed25519 עולה כמה מילישניות לאסימון, ולכן רץ מחוץ ל-isolate של הממשק.
  static Future<List<PluginTrustClaim?>> verifyInIsolate(
    List<(String, String)> tokens,
    String publicKey,
  ) async => tokens.every((entry) => entry.$2.isEmpty)
      ? verifyInline(tokens, publicKey)
      : Isolate.run(() => verifyInline(tokens, publicKey));

  static List<PluginTrustClaim?> verifyInline(
    List<(String, String)> tokens,
    String publicKey,
  ) => [
    for (final (id, token) in tokens)
      PluginTrustToken.verify(token, pluginId: id, publicKey: publicKey),
  ];

  /// נורה אחרי כל שינוי ברשומות, וגם בסיום הטעינה.
  Stream<void> get changes => _changes.stream;

  /// הסימנים להצגה, לפי מזהה תוסף; תקפים רק לגרסה שבסימון. ריק עד ש-[load]
  /// מסתיים.
  Map<String, PluginInstalledMark> get marks => Map.unmodifiable({
    for (final MapEntry(key: id, value: entry) in _installed.entries)
      if (_showsMark(id, entry) &&
          entry.claim!.trust.mark != PluginTrustMark.none)
        id: PluginInstalledMark(
          entry.artifact.version,
          entry.claim!.trust,
          entry.installPath,
        ),
  });

  @visibleForTesting
  PluginArtifact? artifactOf(String pluginId) => _installed[pluginId]?.artifact;

  @visibleForTesting
  String? tokenOf(String pluginId) => _installed[pluginId]?.token;

  @visibleForTesting
  int? latestIatOf(String pluginId) => _latestIat[pluginId];

  @visibleForTesting
  bool isAbsentFromStore(String pluginId) => _absent.contains(pluginId);

  bool _showsMark(String id, _InstalledTrust entry) {
    final claim = entry.claim;
    return claim != null &&
        claim.artifact == entry.artifact &&
        claim.iat >= (_latestIat[id] ?? 0) &&
        !_absent.contains(id);
  }

  bool hasRecord(String pluginId) => _installed.containsKey(pluginId);

  /// קובצי ההתקנה אינם תוכן הארכיון שהחנות חתמה עליו.
  Future<void> recordMismatch(PluginUnrecordedInstall install) async {
    if (!await load()) return;
    _mismatched = {..._mismatched, install.pluginId: install._key};
    _save();
  }

  /// טוען ומאמת את הרשומות השמורות פעם אחת. `false` כשההגדרות עדיין אינן
  /// זמינות; אז אין שינוי שנשמר, כדי לא למחוק את ה-`iat` השמור.
  Future<bool> load() async {
    final loaded = await (_loading ??= _load());
    if (!loaded) _loading = null;
    return loaded;
  }

  /// התקנה או עדכון של [pluginId] הושלמו מהארכיון [artifact]. מחליף כל רשומה
  /// קודמת; רק אסימון של ההתקנה הזו ([sidecarToken] שליד הארכיון, או
  /// [storeToken] שהחנות מסרה לגרסת העדכון) יכול לסמן אותה.
  Future<void> recordInstall(
    String pluginId,
    PluginArtifact artifact, {
    required String installPath,
    String? sidecarToken,
    String? storeToken,
  }) async {
    if (!await load()) return;
    final [sidecar, store] = await _verifier([
      (pluginId, sidecarToken ?? ''),
      (pluginId, storeToken ?? ''),
    ], publicKey);
    final previousLatest = _latestIat[pluginId] ?? 0;
    _observe(pluginId, [sidecar, store]);
    final latest = _latestIat[pluginId] ?? 0;
    final absent = _absent.contains(pluginId);

    // אחרי שהתוסף נעלם מהחנות, רק אסימון שנחתם אחר כך מחזיר אותו.
    bool usable(PluginTrustClaim? claim) =>
        claim != null &&
        claim.artifact == artifact &&
        claim.iat >= latest &&
        (!absent || claim.iat > previousLatest);
    final sidecarOk = usable(sidecar);
    final storeOk = usable(store);

    final (token, claim) = switch ((sidecarOk, storeOk)) {
      (true, true) when sidecar!.iat > store!.iat => (sidecarToken, sidecar),
      (_, true) => (storeToken, store),
      (true, false) => (sidecarToken, sidecar),
      _ => (null, null),
    };
    _installed = {
      ..._installed,
      pluginId: _InstalledTrust(
        artifact,
        installPath,
        token: token,
        claim: claim,
      ),
    };
    if (claim != null) _absent = {..._absent}..remove(pluginId);
    _mismatched = {..._mismatched}..remove(pluginId);
    _save();
  }

  /// התוסף הוסר או הוחלף שלא דרך התקנה (שחזור גיבוי): הארכיון והאסימון
  /// נמחקים, וה-`iat` האחרון נשמר כדי שאסימון ישן לא יחזיר סימון.
  Future<void> forget(String pluginId) async {
    if (!await load()) return;
    if (!_installed.containsKey(pluginId) &&
        !_mismatched.containsKey(pluginId)) {
      return;
    }
    _installed = {..._installed}..remove(pluginId);
    _mismatched = {..._mismatched}..remove(pluginId);
    _save();
  }

  /// בדיקה מקוונת שהצליחה עבור ההתקנות שנשלחו. תוסף שאינו
  /// ב-[present] (לא בחנות, מוסתר או מושעה) מאבד את האסימון ומסומן כנעדר.
  ///
  /// מחזיר את ההתקנות שיסומנו רק אחרי השוואת הקבצים לארכיון החנות.
  Future<List<PluginUnrecordedInstall>> applyOnlineCheck({
    required Map<String, ({String version, String installPath})> checked,
    required Map<String, PluginStoreTokens> present,
  }) async {
    if (!await load()) return const [];
    final ids = [
      for (final id in checked.keys)
        if (present.containsKey(id)) id,
    ];
    final claims = await _verifier([
      for (final id in ids) ...[
        (id, present[id]!.trustToken ?? ''),
        (id, present[id]!.targetTrustToken ?? ''),
      ],
    ], publicKey);
    final verified = {
      for (final (i, id) in ids.indexed)
        id: (current: claims[2 * i], target: claims[2 * i + 1]),
    };

    var changed = false;
    final unrecorded = <PluginUnrecordedInstall>[];
    final installed = {..._installed};
    final absent = {..._absent};
    for (final MapEntry(key: id, value: installation) in checked.entries) {
      final entry = installed[id];
      if (entry != null &&
          (entry.installPath != installation.installPath ||
              entry.artifact.version != installation.version)) {
        continue;
      }
      final tokens = verified[id];
      if (tokens == null) {
        changed |= absent.add(id);
        if (entry != null && entry.token != null) {
          installed[id] = _InstalledTrust(entry.artifact, entry.installPath);
          changed = true;
        }
        continue;
      }
      final previousLatest = _latestIat[id] ?? 0;
      changed |= _observe(id, [tokens.current, tokens.target]);
      final current = tokens.current;
      if (current != null && current.iat < previousLatest) continue;
      final latest = _latestIat[id] ?? 0;
      if (entry == null) {
        if (current == null ||
            current.artifact.version != installation.version ||
            current.iat < latest ||
            (absent.contains(id) && current.iat <= previousLatest)) {
          continue;
        }
        changed |= absent.remove(id);
        final install = PluginUnrecordedInstall(
          pluginId: id,
          installPath: installation.installPath,
          token: present[id]!.trustToken!,
          claim: current,
        );
        if (current.trust.mark != PluginTrustMark.none &&
            _mismatched[id] != install._key) {
          unrecorded.add(install);
        }
        continue;
      }
      if (current != null && current.artifact == entry.artifact) {
        // אסימון ישן מתשובה שמורה אינו דורס את החדש שכבר נשמר, ואינו מבטל
        // היעדרות שלא סודרה לפי iat.
        if (current.iat < latest) continue;
        if (absent.contains(id) && current.iat <= previousLatest) continue;
        if (entry.token != present[id]!.trustToken) {
          installed[id] = _InstalledTrust(
            entry.artifact,
            entry.installPath,
            token: present[id]!.trustToken,
            claim: current,
          );
          changed = true;
        }
        changed |= absent.remove(id);
      } else if (entry.token != null) {
        installed[id] = _InstalledTrust(entry.artifact, entry.installPath);
        changed = true;
      }
    }
    if (!changed) return unrecorded;
    _installed = installed;
    _absent = absent;
    _save();
    return unrecorded;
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

  Future<bool> _load() async {
    final String? raw;
    try {
      raw = _reader();
    } on StateError {
      return false;
    }
    Object? decoded;
    try {
      if (raw != null && raw.isNotEmpty) decoded = jsonDecode(raw);
    } on FormatException {
      decoded = null;
    }
    if (decoded is! Map || decoded['v'] != 2) return true;
    final installed = decoded['installed'];
    final latestIat = decoded['latestIat'];
    final absent = decoded['absent'];
    final mismatched = decoded['mismatched'];

    final artifacts =
        <String, ({PluginArtifact archive, String installPath})>{};
    final tokens = <(String, String)>[];
    if (installed is Map) {
      for (final MapEntry(:key, :value) in installed.entries) {
        if (key is! String || key.isEmpty || value is! Map) continue;
        final artifact = PluginArtifact.fromJson(value);
        final installPath = value['installPath'];
        if (artifact == null || installPath is! String || installPath.isEmpty) {
          continue;
        }
        artifacts[key] = (archive: artifact, installPath: installPath);
        final token = value['token'];
        if (token is String) tokens.add((key, token));
      }
    }
    // האסימון מאומת מחדש ולא נסמך על מה שנשמר לצידו.
    final claims = await _verifier(tokens, publicKey);
    final verified = <String, ({String token, PluginTrustClaim claim})>{};
    for (final (i, (id, token)) in tokens.indexed) {
      final claim = claims[i];
      if (claim != null) verified[id] = (token: token, claim: claim);
    }
    _installed = {
      for (final MapEntry(key: id, value: artifact) in artifacts.entries)
        id: _InstalledTrust(
          artifact.archive,
          artifact.installPath,
          token: verified[id]?.token,
          claim: verified[id]?.claim,
        ),
    };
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
    _mismatched = {
      if (mismatched is Map)
        for (final MapEntry(:key, :value) in mismatched.entries)
          if (key is String && value is String) key: value,
    };
    if (_installed.isNotEmpty) _changes.add(null);
    return true;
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
                'installPath': entry.installPath,
                if (entry.token != null) 'token': entry.token,
              },
          },
          'latestIat': _latestIat,
          'absent': _absent.toList()..sort(),
          if (_mismatched.isNotEmpty) 'mismatched': _mismatched,
        }),
      ),
    );
    _changes.add(null);
  }

  static String? _readSettings() {
    if (!Settings.isInitialized) {
      throw StateError('Settings are not initialized yet');
    }
    return Settings.getValue<String>(SettingsRepository.keyPluginStoreTrust);
  }

  static Future<void> _writeSettings(String json) async {
    if (!Settings.isInitialized) return;
    await Settings.setValue<String>(
      SettingsRepository.keyPluginStoreTrust,
      json,
    );
  }
}
