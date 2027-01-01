import 'dart:convert';

import 'package:flutter/foundation.dart';

/// תוכן `logs/session.lock` — סימן שהתהליך רץ, או שהתחיל לצאת ([exitingAt]).
@immutable
class SessionLock {
  const SessionLock({
    required this.pid,
    required this.version,
    required this.startedAt,
    this.exitingAt,
    this.errorLogOffset,
    this.developmentBuild,
  });

  final int pid;
  final String version;
  final DateTime startedAt;

  /// תחילת יציאה מסודרת. אחריה רק קריסה נייטיבית נחשבת ראיה.
  final DateTime? exitingAt;

  /// אורך errors.txt ב-[exitingAt]: בהפעלה הבאה נקרא רק מה שנוסף אחריו.
  final int? errorLogOffset;

  /// מקור ההפעלה שכתבה את הנעילה. נעילות ישנות לא כללו את השדה.
  final bool? developmentBuild;

  Map<String, dynamic> toJson() => {
    'pid': pid,
    'version': version,
    'startedAt': startedAt.toUtc().toIso8601String(),
    if (exitingAt case final exitingAt?)
      'exitingAt': exitingAt.toUtc().toIso8601String(),
    'errorLogOffset': ?errorLogOffset,
    'developmentBuild': ?developmentBuild,
  };

  static SessionLock? tryParse(String content) {
    try {
      final json = jsonDecode(content);
      if (json is! Map) return null;
      final pid = json['pid'];
      final startedAt = DateTime.tryParse('${json['startedAt']}');
      if (pid is! int || startedAt == null) return null;
      return SessionLock(
        pid: pid,
        version: '${json['version'] ?? ''}',
        startedAt: startedAt,
        exitingAt: DateTime.tryParse('${json['exitingAt']}'),
        developmentBuild: switch (json['developmentBuild']) {
          final bool developmentBuild => developmentBuild,
          _ => null,
        },
        errorLogOffset: switch (json['errorLogOffset']) {
          final int offset when offset >= 0 => offset,
          _ => null,
        },
      );
    } catch (_) {
      return null;
    }
  }
}
