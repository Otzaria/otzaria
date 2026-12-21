import 'package:flutter/widgets.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/settings/services/safer_mode_guard.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

/// פתיחת קישור מחוץ לאוצריא (דפדפן, דואר, טלפון). כל יציאה כזו עוברת כאן,
/// כדי שבמצב סייפר היא תדרוש סיסמה כמו שאר הפעולות המוגנות (issue #7990).
///
/// [context] — של המסך שממנו נפתח הקישור; בלעדיו נלקח ה-Navigator של החלון
/// הפעיל. מחזיר `false` כשהסיסמה לא אומתה, כמו כשהקישור לא נפתח.
Future<bool> launchExternalUrl(
  Uri uri, {
  LaunchMode mode = LaunchMode.platformDefault,
  BuildContext? context,
}) async {
  final guardContext = context ?? _activeWindowContext();
  if (guardContext != null && guardContext.mounted) {
    try {
      if (!await verifySaferModePassword(guardContext)) return false;
    } on ProviderNotFoundException {
      // אין הגדרות מעל ההקשר (למשל בבדיקות): אין מצב סייפר לאכוף.
    }
  }
  return launchUrl(uri, mode: mode);
}

/// פתיחת קובץ מקומי שהאפליקציה עצמה הורידה ואימתה (קובץ ההתקנה של העדכון).
/// זו אינה יציאה לקישור חיצוני, ולכן אין סיסמת סייפר — גם כי היא רצה בסגירת
/// החלון, שם ביטול הדיאלוג היה מאבד את העדכון בשקט.
Future<bool> launchLocalFile(Uri fileUri) {
  assert(fileUri.scheme == 'file', 'launchLocalFile: $fileUri');
  return launchUrl(fileUri);
}

/// ה-Navigator של החלון הפעיל; null כשאין עדיין binding (למשל בבדיקות Dart).
BuildContext? _activeWindowContext() {
  try {
    return AppWindowKeys.current.navigator.currentContext;
  } on FlutterError {
    return null;
  }
}
