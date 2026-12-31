import 'package:flutter/foundation.dart';

/// חסימת השליחה על ידי ספק או מסנן ברשת: מתי נראתה לראשונה ולאחרונה,
/// ומתי מותר לנסות שוב. נשמרת בדיסק ומתאפסת בשליחה המוצלחת הראשונה.
@immutable
class SearchFeedbackNetworkBlock {
  const SearchFeedbackNetworkBlock({
    required this.firstSeen,
    required this.lastSeen,
    required this.retryAt,
  });

  final DateTime firstSeen;
  final DateTime lastSeen;
  final DateTime retryAt;

  Map<String, Object?> toJson() => {
    'firstSeen': firstSeen.toUtc().toIso8601String(),
    'lastSeen': lastSeen.toUtc().toIso8601String(),
    'retryAt': retryAt.toUtc().toIso8601String(),
  };

  static SearchFeedbackNetworkBlock? fromJson(Object? json) {
    if (json is! Map) return null;
    final firstSeen = DateTime.tryParse('${json['firstSeen']}');
    final lastSeen = DateTime.tryParse('${json['lastSeen']}');
    final retryAt = DateTime.tryParse('${json['retryAt']}');
    if (firstSeen == null || lastSeen == null || retryAt == null) return null;
    return SearchFeedbackNetworkBlock(
      firstSeen: firstSeen,
      lastSeen: lastSeen,
      retryAt: retryAt,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SearchFeedbackNetworkBlock &&
      other.firstSeen == firstSeen &&
      other.lastSeen == lastSeen &&
      other.retryAt == retryAt;

  @override
  int get hashCode => Object.hash(firstSeen, lastSeen, retryAt);
}
