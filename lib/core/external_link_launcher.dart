import 'package:flutter/widgets.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/safer_mode_guard.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

/// פתיחת קישור מחוץ לאוצריא (דפדפן, דואר, טלפון). כל יציאה כזו עוברת כאן,
/// כדי שבמצב סייפר היא תדרוש סיסמה כמו שאר הפעולות המוגנות (issue #7990).
///
/// [context] — של המסך שממנו נפתח הקישור; בלעדיו נלקח ה-Navigator של החלון
/// הפעיל. כשמצב סייפר מוגן בסיסמה ואין הקשר לאימות, הפעולה נדחית.
/// מחזיר `false` גם כשהאימות בוטל, ההקשר פורק או הקישור לא נפתח.
Future<bool> launchExternalUrl(
  Uri uri, {
  LaunchMode mode = LaunchMode.platformDefault,
  BuildContext? context,
}) async =>
    await withExternalUrlLauncher(
      (launch) => launch(uri),
      mode: mode,
      context: context,
    ) ??
    false;

/// מאמת לפני התחלת פעולה שמייצרת את כתובת הקישור רק בהמשך, למשל Google OAuth.
/// מחזיר null בביטול. הפותח שנמסר ל-[action] מיועד לקישורים של פעולה זו בלבד.
Future<T?> withExternalUrlLauncher<T>(
  Future<T> Function(Future<bool> Function(Uri) launch) action, {
  LaunchMode mode = LaunchMode.platformDefault,
  BuildContext? context,
}) async {
  final guardContext = context ?? _activeWindowContext();
  if (guardContext != null && !guardContext.mounted) return null;

  try {
    if (guardContext == null) {
      if (_storedSaferModeRequiresPassword()) return null;
    } else {
      if (!await verifySaferModePassword(guardContext) ||
          !guardContext.mounted) {
        return null;
      }
    }
  } on ProviderNotFoundException {
    if (_storedSaferModeRequiresPassword()) return null;
  }
  return action((uri) => launchUrl(uri, mode: mode));
}

bool _storedSaferModeRequiresPassword() =>
    Settings.isInitialized &&
    Settings.getValue<bool>(SettingsRepository.keyProtectedModeEnabled) ==
        true &&
    SettingsRepository().hasProtectedModePassword();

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
