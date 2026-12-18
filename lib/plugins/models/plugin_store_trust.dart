import 'package:flutter/foundation.dart';

/// הסימון שמוצג ליד תוסף: ירוק למאומת, אדום לתוכן תורני שנכתב בבינה
/// מלאכותית ולא אומת.
enum PluginTrustMark { none, verified, aiUnverified }

/// מה שאתר החנות מוסר על תוסף מותקן. מקורו באסימון חתום בלבד, ולעולם לא
/// במניפסט של התוסף או בבוליאנים גלויים בתשובת השרת.
@immutable
class PluginStoreTrust {
  final bool isVerified;
  final bool aiTorahContent;

  const PluginStoreTrust({
    this.isVerified = false,
    this.aiTorahContent = false,
  });

  /// מאומת גובר: תוסף מאומת מסומן בירוק בלבד.
  PluginTrustMark get mark => isVerified
      ? PluginTrustMark.verified
      : aiTorahContent
      ? PluginTrustMark.aiUnverified
      : PluginTrustMark.none;

  @override
  bool operator ==(Object other) =>
      other is PluginStoreTrust &&
      other.isVerified == isVerified &&
      other.aiTorahContent == aiTorahContent;

  @override
  int get hashCode => Object.hash(isVerified, aiTorahContent);
}

/// ארכיון תוסף אחד כפי שהותקן: גרסה ו-SHA-256 (hex קטן) של בתי הקובץ.
@immutable
class PluginArtifact {
  final String version;
  final String sha256;

  const PluginArtifact({required this.version, required this.sha256});

  static final RegExp _sha256 = RegExp(r'^[0-9a-f]{64}$');

  static bool isSha256(Object? value) =>
      value is String && _sha256.hasMatch(value);

  Map<String, String> toJson() => {'version': version, 'sha256': sha256};

  static PluginArtifact? fromJson(Object? json) {
    if (json is! Map) return null;
    final version = json['version'];
    final sha256 = json['sha256'];
    if (version is! String || version.isEmpty || !isSha256(sha256)) {
      return null;
    }
    return PluginArtifact(version: version, sha256: sha256 as String);
  }

  @override
  bool operator ==(Object other) =>
      other is PluginArtifact &&
      other.version == version &&
      other.sha256 == sha256;

  @override
  int get hashCode => Object.hash(version, sha256);
}

/// תוכן אסימון אמון שחתימתו אומתה: על איזה ארכיון החנות מעידה, מה הסימון,
/// ומתי סימני התוסף השתנו לאחרונה ([iat], שניות unix, עולה לכל תוסף).
@immutable
class PluginTrustClaim {
  final String uid;
  final PluginArtifact artifact;
  final PluginStoreTrust trust;
  final int iat;

  const PluginTrustClaim({
    required this.uid,
    required this.artifact,
    required this.trust,
    required this.iat,
  });

  @override
  bool operator ==(Object other) =>
      other is PluginTrustClaim &&
      other.uid == uid &&
      other.artifact == artifact &&
      other.trust == trust &&
      other.iat == iat;

  @override
  int get hashCode => Object.hash(uid, artifact, trust, iat);
}

/// סימון שתקף רק לגרסה ולתיקייה של ההתקנה שנרשמה.
@immutable
class PluginInstalledMark {
  final String version;
  final PluginStoreTrust trust;
  final String installPath;

  const PluginInstalledMark(this.version, this.trust, this.installPath);

  @override
  bool operator ==(Object other) =>
      other is PluginInstalledMark &&
      other.version == version &&
      other.trust == trust &&
      other.installPath == installPath;

  @override
  int get hashCode => Object.hash(version, trust, installPath);
}
