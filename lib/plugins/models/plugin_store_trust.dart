import 'dart:convert';

import 'package:flutter/foundation.dart';

/// הסימון שמוצג ליד תוסף: ירוק למאומת, אדום לתוכן תורני שנכתב בבינה
/// מלאכותית ולא אומת.
enum PluginTrustMark { none, verified, aiUnverified }

/// מה שאתר החנות מוסר על תוסף מותקן. מקורו בתשובת החנות בלבד, ולעולם לא
/// במניפסט של התוסף.
@immutable
class PluginStoreTrust {
  final bool isVerified;
  final bool aiTorahContent;

  const PluginStoreTrust({
    this.isVerified = false,
    this.aiTorahContent = false,
  });

  /// רק `true` מפורש נחשב; כל ערך אחר (חסר, מחרוזת, מספר) הוא `false`.
  factory PluginStoreTrust.fromJson(Object? json) => json is Map
      ? PluginStoreTrust(
          isVerified: json['isVerified'] == true,
          aiTorahContent: json['aiTorahContent'] == true,
        )
      : const PluginStoreTrust();

  Map<String, bool> toJson() => {
    'isVerified': isVerified,
    'aiTorahContent': aiTorahContent,
  };

  /// מאומת גובר: תוסף מאומת מסומן בירוק בלבד.
  PluginTrustMark get mark => isVerified
      ? PluginTrustMark.verified
      : aiTorahContent
      ? PluginTrustMark.aiUnverified
      : PluginTrustMark.none;

  /// ערך ברירת המחדל אינו נשמר: תוסף שאינו במפה נחשב לא מאומת.
  bool get isDefault => !isVerified && !aiTorahContent;

  @override
  bool operator ==(Object other) =>
      other is PluginStoreTrust &&
      other.isVerified == isVerified &&
      other.aiTorahContent == aiTorahContent;

  @override
  int get hashCode => Object.hash(isVerified, aiTorahContent);
}

/// אמון החנות בתוסף, ומתי הסימנים שלו השתנו לאחרונה ([iat], שניות unix).
/// בין שתי רשומות לאותו תוסף גוברת זו שה-[iat] שלה גבוה יותר.
@immutable
class PluginTrustRecord {
  final PluginStoreTrust trust;
  final int iat;

  const PluginTrustRecord(this.trust, {required this.iat});

  Map<String, Object> toJson() => {...trust.toJson(), 'iat': iat};

  /// `null` כשהקלט אינו רשומה. רשומה ישנה בלי `iat` נחשבת ישנה מכולן (0).
  static PluginTrustRecord? fromJson(Object? json) {
    if (json is! Map) return null;
    final iat = json['iat'];
    return PluginTrustRecord(
      PluginStoreTrust.fromJson(json),
      iat: iat is int && iat >= 0 ? iat : 0,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PluginTrustRecord && other.trust == trust && other.iat == iat;

  @override
  int get hashCode => Object.hash(trust, iat);
}

/// רשומות האמון השמורות (`pluginId -> רשומה`); קלט פגום נקרא כמפה ריקה.
Map<String, PluginTrustRecord> decodePluginTrustRecords(String? raw) {
  if (raw == null || raw.isEmpty) return const {};
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException {
    return const {};
  }
  if (decoded is! Map) return const {};
  return Map.unmodifiable({
    for (final entry in decoded.entries)
      if (entry.key is String && (entry.key as String).isNotEmpty)
        entry.key as String: ?PluginTrustRecord.fromJson(entry.value),
  });
}

/// גם רשומה "לא מאומת" נשמרת: ה-[PluginTrustRecord.iat] שלה מונע מאסימון ישן
/// להחזיר סימון שהחנות ביטלה.
String encodePluginTrustRecords(Map<String, PluginTrustRecord> records) =>
    jsonEncode({
      for (final entry in records.entries) entry.key: entry.value.toJson(),
    });
