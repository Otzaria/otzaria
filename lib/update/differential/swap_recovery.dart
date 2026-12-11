/// זיהוי החלפת עדכון שנקטעה, והפניית המעדכן העצמאי לסיים אותה.
///
/// השחזור עצמו אינו יכול לרוץ כאן: אוצריא רצה מתיקיית ההתקנה ומחזיקה את
/// קובצי ההרצה שלה נעולים. היא רק מזהה את העדות ומעירה את המעדכן, שממתין
/// ליציאתה בדיוק כמו בעדכון רגיל.
library;

import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../verified_artifact.dart';
import '../windows_installer.dart';
import 'swap_plan.dart';

/// תיקיית העבודה של העדכון המצומצם. חייבת להיות מחוץ לתיקיית ההתקנה —
/// הגיבוי שבתוכה הוא מה שמשחזר התקנה שההחלפה נקטעה באמצעה.
Directory differentialWorkDirectory() =>
    Directory(p.join(Directory.systemTemp.path, 'otzaria_small_update'));

/// מרוקנת את [dir] ושומרת את התוכנית והגיבוי של החלפה שנקטעה: השחזור אחרי קריסה זקוק לשניהם.
void clearDifferentialWorkDirectory(Directory dir) {
  if (FileSystemEntity.isLinkSync(dir.path)) {
    Link(dir.path).deleteSync();
    return;
  }
  if (!dir.existsSync()) return;
  final keep = pendingInterruptedSwapPlan(dir) == null
      ? const <String>{}
      : const {kSwapPlanFileName, kSwapBackupDirName};
  for (final entry in dir.listSync(followLinks: false)) {
    if (!keep.contains(p.basename(entry.path))) {
      entry.deleteSync(recursive: true);
    }
  }
}

/// תיקיית עבודה לעדכון עץ (macOS, Linux). ב-Windows נשארת התיקייה הקבועה, כי השחזור אחרי
/// קריסה מחפש בה את התוכנית; במערכות האחרות נוצרת תיקייה אקראית פרטית ושאריות קודמות נמחקות.
Future<Directory> createDifferentialWorkDirectory({
  Directory? temp,
  bool? isWindows,
}) async {
  final root = temp ?? Directory.systemTemp;
  if (isWindows ?? Platform.isWindows) {
    final fixed = Directory(p.join(root.path, 'otzaria_small_update'));
    clearDifferentialWorkDirectory(fixed);
    return fixed;
  }
  const prefix = 'otzaria_small_update';
  for (final entry in root.listSync(followLinks: false)) {
    final name = p.basename(entry.path);
    if (name != prefix && !name.startsWith('${prefix}_')) continue;
    try {
      entry.deleteSync(recursive: true);
    } on FileSystemException {
      // שארית שאינה שלנו או נעולה אינה סיבה להכשיל את העדכון.
    }
  }
  return createPrivateDirectory(root, prefix: '${prefix}_');
}

/// שם קובץ המעדכן העצמאי בתיקיית ההתקנה.
const String kUpdaterHelperFileName = 'otzaria_updater.exe';

/// תוכנית ההחלפה שנקטעה באמצעה, או `null` כשאין כזו.
///
/// שתי בדיקות קיום בלבד — הבדיקה רצה בכל עלייה, והמקרה הרגיל חייב לעלות
/// כמעט כלום. תיקיית הגיבוי נוצרת רגע לפני שההחלפה נוגעת בהתקנה ונמחקת
/// בסיומה, ולכן קיומה לצד התוכנית הוא העדות שההחלפה לא הסתיימה.
File? pendingInterruptedSwapPlan(Directory workRoot) {
  final plan = File(p.join(workRoot.path, kSwapPlanFileName));
  if (!plan.existsSync()) return null;
  if (!Directory(p.join(workRoot.path, kSwapBackupDirName)).existsSync()) {
    return null;
  }
  return plan;
}

/// עדכון חדש התבקש בזמן שהחלפה קודמת עוד לא הסתיימה. הגיבוי שלה הוא ההתקנה
/// היחידה שאפשר לשחזר, ולכן שום עדכון אינו מתחיל לפני שהשחזור הסתיים.
class InterruptedSwapPendingException implements Exception {
  InterruptedSwapPendingException(this.planFile);

  final File planFile;

  @override
  String toString() =>
      'InterruptedSwapPendingException: an earlier swap is unfinished '
      '(${planFile.path})';
}

/// זורקת [InterruptedSwapPendingException] כשבתיקיית [workRoot] יש החלפה שנקטעה.
void assertNoInterruptedSwap(Directory workRoot) {
  final plan = pendingInterruptedSwapPlan(workRoot);
  if (plan != null) throw InterruptedSwapPendingException(plan);
}

/// משגר את המעדכן כדי שישלים או יבטל את ההחלפה שנקטעה. מחזיר `true` רק אם
/// התהליך נוצר בפועל.
bool requestInterruptedSwapRecovery({
  required File planFile,
  required Directory installRoot,
  required int waitForPid,
  bool Function(String, {List<String> arguments}) launch =
      launchWindowsDetachedProcess,
}) {
  final helper = File(p.join(installRoot.path, kUpdaterHelperFileName));
  if (!helper.existsSync()) return false;
  return launch(
    helper.absolute.path,
    arguments: [
      '--plan',
      planFile.absolute.path,
      '--recover',
      '--no-relaunch',
      '--wait-pid',
      '$waitForPid',
    ],
  );
}

/// ממתין לסימן שהמעדכן ויתר על ההמתנה ליציאת אוצריא (חלון שסירב להיסגר).
/// בגילוי: מוחק את הסימן, עוצר, וקורא ל-[onGaveUp]. ה-staging נשאר שלם —
/// המעדכן מוותר לפני שנגע בדבר.
Timer watchForUpdaterGiveUp(
  Directory workRoot,
  void Function() onGaveUp, {
  Duration interval = const Duration(seconds: 3),
}) {
  final marker = File(p.join(workRoot.path, kSwapGaveUpFileName));
  return Timer.periodic(interval, (timer) {
    if (!marker.existsSync()) return;
    timer.cancel();
    try {
      marker.deleteSync();
    } on FileSystemException {
      // שיגור חוזר מוחק אותו בכל מקרה (writeSwapPlanFile).
    }
    onGaveUp();
  });
}
