import 'package:seforim_library_updater/seforim_library_updater.dart'
    show DeltaManifest;

/// מתי נבדק ה-hash הלוגי של ה-DB לאורך שרשרת צעדים.
enum LibraryChainVerification {
  /// כל צעד מאמת את תוצאתו, והטבלאות שדולגו נבדקות במעבר נפרד בסוף.
  everyStep,

  /// רק הצעד האחרון מאמת, מול הטבלאות ששינתה השרשרת. צעד שאינו מאומת נרשם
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

  /// המניפסט שמועבר ל-applier; בצעד המאמת של שרשרת הוא מניפסט השרשרת.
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

/// קובע מה צעד [index] של [chain] מאמת. [startsUnverified]: הצעד הראשון מאמת
/// גם את מצב ההתחלה. [changedEarlier], [migratedEarlier]: מה צעדים קודמים שינו.
StepVerification stepVerification({
  required LibraryChainVerification mode,
  required List<DeltaManifest> chain,
  required int index,
  required bool startsUnverified,
  Set<String> changedEarlier = const {},
  bool migratedEarlier = false,
}) {
  final manifest = chain[index];
  final fromHash = index == 0 && startsUnverified;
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
      if (index != chain.length - 1) {
        return StepVerification(
          manifest: manifest,
          fromHash: fromHash,
          toHash: false,
          partial: false,
          clearsUnverified: false,
        );
      }
      final merged = chainVerifyManifest(
        chain,
        changedEarlier: changedEarlier,
        migratedEarlier: migratedEarlier,
      );
      return StepVerification(
        manifest: merged ?? manifest,
        fromHash: fromHash,
        toHash: true,
        partial: merged != null,
        clearsUnverified: true,
      );
  }
}

/// המניפסט האחרון, כשכל טבלה שאינה זהה בכל מפות השרשרת או ששורותיה שונו
/// ([changedEarlier]) מסומנת כשונה. `null` (אימות מלא) גם אחרי מיגרציה.
DeltaManifest? chainVerifyManifest(
  List<DeltaManifest> steps, {
  Set<String> changedEarlier = const {},
  bool migratedEarlier = false,
}) {
  // מיגרציה היא SQL חופשי שאינו נספר בשורות, ולכן אי אפשר לדעת מה נגעה בו.
  if (steps.isEmpty || migratedEarlier) return null;
  final last = steps.last;
  final lastFrom = last.fromTableContentHashes;
  if (lastFrom == null || last.toTableContentHashes == null) return null;
  final earlier = steps.take(steps.length - 1).toList();
  for (var k = 0; k < earlier.length; k++) {
    final m = earlier[k];
    if (m.fromTableContentHashes == null || m.toTableContentHashes == null) {
      return null;
    }
    // פרסום חוזר של אותה גרסה שובר את השרשרת לפי ה-hash.
    if (m.toContentHash != steps[k + 1].fromContentHash) return null;
  }
  final from = {...lastFrom};
  for (final t in lastFrom.keys) {
    final same =
        !changedEarlier.contains(t) &&
        earlier.every(
          (m) =>
              m.fromTableContentHashes![t] == lastFrom[t] &&
              m.toTableContentHashes![t] == lastFrom[t],
        );
    if (!same) from[t] = 'changed-earlier-in-chain';
  }
  return DeltaManifest(
    fromVersion: last.fromVersion,
    toVersion: last.toVersion,
    fromSchemaVersion: last.fromSchemaVersion,
    toSchemaVersion: last.toSchemaVersion,
    patchFormatVersion: last.patchFormatVersion,
    fromContentHash: last.fromContentHash,
    toContentHash: last.toContentHash,
    fromTableContentHashes: from,
    toTableContentHashes: last.toTableContentHashes,
    patchFiles: last.patchFiles,
    fullRebase: last.fullRebase,
    booksTouched: last.booksTouched,
    catalogBlobName: last.catalogBlobName,
  );
}
