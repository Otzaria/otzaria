import 'package:flutter/foundation.dart';
import 'package:otzaria/core/error_log_file.dart';

/// רישום מצומצם של קריאות קישורים איטיות, בלי כתיבה סינכרונית לדיסק.
class SlowBookLinkReadLog {
  static int _reported = 0;

  @visibleForTesting
  static void Function(Map<String, String?> details)? reportForTesting;

  @visibleForTesting
  static void resetForTesting() {
    _reported = 0;
    reportForTesting = null;
  }

  static void record({
    required Map<String, Object?> arguments,
    required Duration elapsed,
    required bool completed,
    Duration? fallbackAfter,
  }) {
    if (elapsed < const Duration(seconds: 2) ||
        (kDebugMode && reportForTesting == null) ||
        _reported >= 20) {
      return;
    }
    _reported++;
    final details = <String, String?>{
      'Book': arguments['title']?.toString(),
      'StartLine': arguments['startLineIndex']?.toString(),
      'EndLine': arguments['endLineIndex']?.toString(),
      'TotalMs': elapsed.inMilliseconds.toString(),
      'WorkerWaitMs': (fallbackAfter ?? elapsed).inMilliseconds.toString(),
      'FallbackMs': fallbackAfter == null
          ? '0'
          : (elapsed - fallbackAfter).inMilliseconds.toString(),
      'ReadPath': fallbackAfter == null ? 'worker' : 'fallback',
      'Completed': completed.toString(),
      'RecordedAt': DateTime.now().toUtc().toIso8601String(),
    };
    final report = reportForTesting;
    try {
      if (report != null) {
        report(details);
      } else {
        ErrorLogFile.appendInBackground(
          title: 'Slow book links read',
          error: 'Book links read exceeded 2 seconds',
          details: details,
        );
      }
    } catch (_) {
      // כשל בהכנסת הרשומה לתור אינו משנה את תוצאת הקריאה.
    }
  }
}
