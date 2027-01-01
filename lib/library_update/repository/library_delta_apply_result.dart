import 'package:seforim_library_updater/seforim_library_updater.dart'
    show PatchApplyResult;

/// תוצאת מסלול דלתא ברמת האפליקציה.
///
/// מעבר למזהי הספרים, נשמר גם האם השתנו טבלאות שלא ניתן למפות לספרים
/// מסוימים. במקרה כזה נדרש reconcile מלא של אינדקס החיפוש.
class LibraryDeltaApplyResult {
  final Set<int> changedBookIds;
  final bool requiresFullIndexRefresh;
  final int appliedSteps;

  const LibraryDeltaApplyResult({
    this.changedBookIds = const {},
    this.requiresFullIndexRefresh = false,
    this.appliedSteps = 0,
  });

  bool get hasDatabaseChanges => appliedSteps > 0;

  /// [steps] הוא מספר הצעדים שתוצאה אחת מכסה (מקטע טרנזקציה).
  LibraryDeltaApplyResult addStep(PatchApplyResult step, {int steps = 1}) =>
      LibraryDeltaApplyResult(
        changedBookIds: {...changedBookIds, ...step.booksTouched},
        requiresFullIndexRefresh:
            requiresFullIndexRefresh || step.hasChangesOutsideBooksTouched,
        appliedSteps: appliedSteps + steps,
      );
}

/// העדכון הוחל בהצלחה, אך בבדיקה שאחרי ה-commit נמצאו טבלאות שאף צעד לא נגע
/// בהן ותוכנן סוטה מהצפוי — הספרייה המקומית אינה זהה לגרסה הרשמית.
class LibraryDeltaContentDriftException implements Exception {
  final List<String> driftedTables;
  final LibraryDeltaApplyResult appliedResult;

  const LibraryDeltaContentDriftException({
    required this.driftedTables,
    required this.appliedResult,
  });

  @override
  String toString() =>
      'LibraryDeltaContentDriftException(${driftedTables.join(', ')})';
}

/// כשל אחרי שלפחות צעד דלתא אחד כבר הושלם ונכתב ל-DB.
///
/// מדווח ל-BLoC על כל הצעדים שנשמרו, כולל כשהכשל הוא ברענון שאחרי השמירה.
class PartiallyAppliedLibraryDeltaException implements Exception {
  final Object cause;
  final LibraryDeltaApplyResult appliedResult;
  final Object? refreshError;

  /// הצעדים שהוחלו לא אומתו ב-hash: האימות היחיד של השרשרת היה בצעד האחרון.
  final bool appliedStepsUnverified;

  const PartiallyAppliedLibraryDeltaException({
    required this.cause,
    required this.appliedResult,
    this.refreshError,
    this.appliedStepsUnverified = false,
  });

  @override
  String toString() =>
      'PartiallyAppliedLibraryDeltaException('
      '${appliedResult.appliedSteps} steps): $cause'
      '${refreshError == null ? '' : '; refresh failed: $refreshError'}';
}
