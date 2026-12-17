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

/// מפת האמון השמורה (`pluginId -> אמון`); קלט פגום נקרא כמפה ריקה.
Map<String, PluginStoreTrust> decodePluginTrustMap(String? raw) {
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
        if (PluginStoreTrust.fromJson(entry.value) case final trust
            when !trust.isDefault)
          entry.key as String: trust,
  });
}

String encodePluginTrustMap(Map<String, PluginStoreTrust> trust) => jsonEncode({
  for (final entry in trust.entries)
    if (!entry.value.isDefault) entry.key: entry.value.toJson(),
});
