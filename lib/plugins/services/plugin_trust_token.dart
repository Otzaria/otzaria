import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:pinenacl/ed25519.dart' as ed;

/// אסימון אמון שאתר החנות חותם לכל ארכיון תוסף שפורסם.
///
/// התבנית: `<payloadB64url>.<signatureB64url>`, base64url בלי ריפוד. ה-payload
/// הוא JSON של `{"v":2,"uid","version","sha256","isVerified","aiTorahContent","iat"}`,
/// והחתימה Ed25519 על בתיו. אסימון פגום, זר או במפתח אחר נדחה בשקט.
abstract final class PluginTrustToken {
  /// המפתח הציבורי של האתר (base64 של 32 בתים).
  static const String pinnedPublicKey =
      'PB03A9T2iu5zwQ658L44pS9FT3ZF7Zhqk0VDbrVl1pA=';

  static const int maxLength = 1024;
  static const int supportedVersion = 2;

  /// קובץ הלוואי שליד ארכיון: `<archive>.otztrust`, ובו האסימון בלבד.
  static const String sidecarExtension = '.otztrust';

  static final RegExp _b64url = RegExp(r'^[A-Za-z0-9_-]+$');

  /// תוכן האסימון, או `null` כשאינו תקף או אינו של [pluginId].
  static PluginTrustClaim? verify(
    String? token, {
    required String pluginId,
    String publicKey = pinnedPublicKey,
  }) {
    if (token == null || token.isEmpty || token.length > maxLength) {
      return null;
    }
    final parts = token.split('.');
    if (parts.length != 2) return null;
    final payload = _decodeB64url(parts[0]);
    final signature = _decodeB64url(parts[1]);
    if (payload == null || signature == null || signature.length != 64) {
      return null;
    }
    final Uint8List key;
    try {
      key = base64.decode(publicKey);
    } on FormatException {
      return null;
    }
    if (key.length != 32) return null;
    try {
      final valid = ed.VerifyKey(key).verify(
        signature: ed.Signature(signature),
        message: payload,
      );
      if (!valid) return null;
    } catch (_) {
      // pinenacl זורק Exception כללי על חתימה שאינה תקפה.
      return null;
    }

    final Object? json;
    try {
      json = jsonDecode(utf8.decode(payload));
    } on FormatException {
      return null;
    }
    if (json is! Map) return null;
    final v = json['v'];
    final uid = json['uid'];
    final version = json['version'];
    final sha256 = json['sha256'];
    final isVerified = json['isVerified'];
    final aiTorahContent = json['aiTorahContent'];
    final iat = json['iat'];
    if (v is! int || v != supportedVersion) return null;
    if (uid is! String || uid != pluginId) return null;
    if (version is! String || version.isEmpty) return null;
    if (!PluginArtifact.isSha256(sha256)) return null;
    if (isVerified is! bool || aiTorahContent is! bool) return null;
    if (iat is! int || iat < 0) return null;
    return PluginTrustClaim(
      uid: uid,
      artifact: PluginArtifact(version: version, sha256: sha256 as String),
      trust: PluginStoreTrust(
        isVerified: isVerified,
        aiTorahContent: aiTorahContent,
      ),
      iat: iat,
    );
  }

  /// האסימון שבקובץ הלוואי של [archivePath], בלי אימות. כל כשל (אין קובץ,
  /// קובץ גדול) מחזיר `null`, ולעולם אינו עוצר התקנה.
  static Future<String?> readSidecar(String archivePath) async {
    try {
      final file = File('$archivePath$sidecarExtension');
      if (!await file.exists()) return null;
      // שוליים לרווח ולסימן BOM שעורך טקסט עלול להוסיף.
      if (await file.length() > maxLength + 16) return null;
      final text = (await file.readAsString()).replaceFirst('﻿', '');
      final token = text.trim();
      return token.isEmpty ? null : token;
    } catch (error) {
      debugPrint('Plugin trust sidecar ignored: $error');
      return null;
    }
  }

  /// base64url בלי ריפוד בלבד; `=` או תו זר נדחים.
  static Uint8List? _decodeB64url(String text) {
    if (!_b64url.hasMatch(text) || text.length % 4 == 1) return null;
    try {
      return base64Url.decode(text.padRight((text.length + 3) ~/ 4 * 4, '='));
    } on FormatException {
      return null;
    }
  }
}
