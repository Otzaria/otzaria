import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/error_log_file.dart';

/// מחכה שכל כתיבות הלוג ברקע ([ErrorLogFile.appendInBackground]) יסתיימו,
/// גם כשהן התחילו בתוך אזור ה-fake async של testWidgets.
///
/// הכתיבה רצה ב-isolate, אבל ההמשך שלה רשום באזור של הבדיקה ורץ רק ב-pump.
/// `tester.runAsync(ErrorLogFile.flushPending)` לבדו אינו מריץ אותו, ממתין עד
/// ה-timeout ומשאיר את הכתיבה תלויה — ואז מחיקת תיקיית הנתונים בסוף הבדיקה
/// נכשלת ב-Windows (errno 32). לכן מחליפים זמן אמת קצר ו-pump עד שהכתיבה
/// מדווחת כגמורה.
Future<void> flushErrorLog(WidgetTester tester) async {
  var done = false;
  unawaited(ErrorLogFile.flushPending().then((_) => done = true));
  while (!done) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1)),
    );
    await tester.pump();
  }
}
