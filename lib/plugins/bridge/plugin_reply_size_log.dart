import 'package:flutter/foundation.dart';
import 'package:otzaria/core/error_log_file.dart';

/// רישום של תשובת RPC גדולה לתוסף: מזהה התוסף, השיטה וגודל ה-JSON, בלי
/// התוכן. WebView2 קורא וכותב מחדש את כל ה-JSON של התשובה בחוט ה-UI
/// (PostWebMessageAsJson), ובדוח תקיעה אין פריימי Dart שיגידו איזו תשובה זו
/// (issue #8537).
class PluginReplySizeLog {
  /// מעל זה התשובה נרשמת. ב-windows-2025, תשובה של כ-5 MB עצרה את חוט ה-UI
  /// ל-75–110 ms, ושל 50 MB ל-0.7–1.1 שניות.
  static const int largeReplyChars = 4 * 1024 * 1024;

  static const int _maxReports = 20;
  static final Set<String> _reported = {};

  @visibleForTesting
  static void Function(Map<String, String?> details)? reportForTesting;

  @visibleForTesting
  static void resetForTesting() {
    _reported.clear();
    reportForTesting = null;
  }

  /// פעם אחת לכל תוסף ושיטה. [method] כבר מסונן: שם מהקטלוג או `unknown`.
  static void record({
    required String pluginId,
    required String method,
    required int replyChars,
    required Duration encode,
  }) {
    if (replyChars < largeReplyChars ||
        (kDebugMode && reportForTesting == null) ||
        _reported.length >= _maxReports ||
        !_reported.add('$pluginId\n$method')) {
      return;
    }
    final details = <String, String?>{
      'Plugin': pluginId,
      'Method': method,
      'ReplyChars': replyChars.toString(),
      'EncodeMs': encode.inMilliseconds.toString(),
      'RecordedAt': DateTime.now().toUtc().toIso8601String(),
    };
    final report = reportForTesting;
    try {
      if (report != null) {
        report(details);
      } else {
        ErrorLogFile.appendInBackground(
          title: 'Large plugin RPC reply',
          error: 'Plugin RPC reply exceeded $largeReplyChars characters',
          details: details,
        );
      }
    } catch (_) {
      // כשל ברישום אינו משנה את התשובה לתוסף.
    }
  }
}
