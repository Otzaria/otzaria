import 'package:flutter/foundation.dart';
import 'package:otzaria/core/error_log_file.dart';

/// רושם כשל לא קטלני של תהליך העדכון ב-errors.txt, בלי לשלוח דוח.
void logUpdateIssue(String title, Object error, [StackTrace? stackTrace]) {
  debugPrint('[$title] $error');
  try {
    ErrorLogFile.appendInBackground(
      title: title,
      error: error,
      stackTrace: stackTrace,
    );
  } catch (_) {}
}
