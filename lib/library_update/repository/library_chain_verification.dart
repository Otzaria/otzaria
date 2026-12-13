import 'package:seforim_library_updater/seforim_library_updater.dart'
    show DeltaManifest;

/// מתי נבדק ה-hash הלוגי של ה-DB לאורך שרשרת צעדים.
enum LibraryChainVerification {
  /// כל צעד מאמת את תוצאתו, והטבלאות שדולגו נבדקות במעבר נפרד בסוף.
  /// אינו בשימוש בייצור מאז #6854: נשמר כדי שאפשר יהיה לחזור אליו בשורה אחת
  /// (פרמטר הבנאי של הריפוזיטורי) אם האימות האחד לשרשרת יתגלה כבעייתי.
  everyStep,

  /// רק הצעד האחרון מאמת את המסד כולו. צעד שאינו מאומת נרשם
  /// קודם ב-`<db>.unverified`, כדי ששרשרת שנקטעה תאומת בריצה הבאה.
  onceOnLastStep,
}

/// מה `PatchApplier` מאמת בצעד אחד: hash התחלה, hash תוצאה והיקף הטבלאות.
class StepVerification {
  const StepVerification({
    required this.manifest,
    required this.fromHash,
    required this.toHash,
    required this.partial,
    required this.clearsUnverified,
  });

  /// המניפסט שמועבר ל-applier.
  final DeltaManifest manifest;

  /// אימות ה-DB המקומי מול `fromContentHash` לפני ההחלה.
  final bool fromHash;

  /// אימות התוצאה מול `toContentHash` לפני ה-commit.
  final bool toHash;

  /// `enablePartialTableVerification`: אימות הטבלאות שהשתנו בלבד.
  final bool partial;

  /// אחרי הצעד אין עוד תוכן לא מאומת, ולכן מוחקים את סימון ה-unverified.
  final bool clearsUnverified;

  /// תוצאת הצעד נשארת ב-DB בלי שאומתה.
  bool get leavesUnverified => !toHash;
}

/// קובע מה הצעד מאמת. שרשרת שמתחילה ממסד מסומן מאמתת גם את מצב ההתחלה.
StepVerification stepVerification({
  required LibraryChainVerification mode,
  required DeltaManifest manifest,
  required bool isFirst,
  required bool isLast,
  required bool startsUnverified,
}) {
  final fromHash = isFirst && startsUnverified;
  switch (mode) {
    case LibraryChainVerification.everyStep:
      return StepVerification(
        manifest: manifest,
        fromHash: fromHash,
        toHash: true,
        partial: true,
        clearsUnverified: fromHash,
      );
    case LibraryChainVerification.onceOnLastStep:
      return StepVerification(
        manifest: manifest,
        fromHash: fromHash,
        toHash: isLast,
        partial: false,
        clearsUnverified: isLast,
      );
  }
}
