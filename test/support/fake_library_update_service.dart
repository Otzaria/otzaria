import 'dart:async';

import 'package:otzaria/library_update/repository/library_update_repository.dart';
import 'package:seforim_library_updater/seforim_library_updater.dart';

/// שירות עדכון ספרייה מדומה לבדיקות ה-BLoC והמראה.
class FakeLibraryUpdateService implements LibraryUpdateService {
  FakeLibraryUpdateService(
    this.plan, {
    this.checkGate,
    this.checkError,
    this.applyError,
    this.lateProgress,
    this.releasesSource = false,
  });

  final LibraryUpdatePlan plan;

  /// כשאינו null, הבדיקה נחסמת עד שהוא מושלם.
  final Completer<void>? checkGate;
  final Object? checkError;

  /// נזרק בהחלת דלתא, אחרי דיווח שחרור המקור.
  final Object? applyError;

  /// מופעל ידנית: דיווח התקדמות מאוחר אחרי שהשרשרת חזרה, בלי שחרור מקור.
  final Completer<void>? lateProgress;

  /// מדווח שחרור מקור בסוף שרשרת ה-DB, כמו הריפוזיטורי האמיתי.
  final bool releasesSource;

  int checkCalls = 0;
  bool fullCalled = false;

  @override
  Future<LibraryUpdatePlan> checkForUpdate({
    required bool allowPrerelease,
  }) async {
    checkCalls++;
    await checkGate?.future;
    if (checkError != null) throw checkError!;
    return plan;
  }

  @override
  Future<LibraryDeltaApplyResult> applyDeltaPlan(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) async {
    if (releasesSource) {
      onProgress?.call(
        const LibraryUpdateProgress(
          phase: LibraryUpdatePhase.applying,
          totalSteps: 1,
          sourceReleased: true,
        ),
      );
    }
    if (applyError != null) throw applyError!;
    unawaited(
      lateProgress?.future.then(
        (_) => onProgress?.call(
          const LibraryUpdateProgress(
            phase: LibraryUpdatePhase.applying,
            totalSteps: 1,
          ),
        ),
      ),
    );
    return const LibraryDeltaApplyResult(changedBookIds: {1});
  }

  @override
  Future<void> applyFullDownload(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    FullDbReplacedCallback? onDbReplaced,
    bool Function()? isCancelled,
  }) async {
    fullCalled = true;
    if (releasesSource) {
      onProgress?.call(
        const LibraryUpdateProgress(
          phase: LibraryUpdatePhase.applying,
          sourceReleased: true,
        ),
      );
    }
  }

  @override
  Future<bool> hasResumableDownload(LibraryUpdatePlan plan) async => false;
}
