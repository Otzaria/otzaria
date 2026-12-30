import 'package:seforim_library_updater/seforim_library_updater.dart'
    show PatchDownloadCancelled;

import 'library_chain_verification.dart';
import 'library_update_repository.dart';

/// כיצד ריצת דלתא מכינה את ה-patches שהיא קוראת ממקורה.
enum LibraryUpdatePipeline {
  /// הבאת כל ה-patches של מקטע, ואז החלתו בטרנזקציה אחת עם אימות יחיד.
  /// העדכון מהרשת.
  sequential,

  /// ה-patch הבא נקרא ומחולץ בזמן שהנוכחי מוחל, והריצה מדווחת מתי המקור
  /// שוחרר. העדכון מהכונן, שקריאתו מהירה מההחלה.
  overlapped;

  /// הרשת מאמתת כל מקטע טרנזקציה; הכונן מאמת פעם אחת, בסוף השרשרת.
  LibraryChainVerification get chainVerification => switch (this) {
    sequential => LibraryChainVerification.perTransaction,
    overlapped => LibraryChainVerification.onceOnLastStep,
  };
}

/// תוצאת הבאה ברקע: [path] `null` ובלי [error] פירושו שההבאה ויתרה.
typedef StagedPatchResult = ({String? path, Object? error, StackTrace? stack});

/// הבאה של patch אחד שרצה ברקע בזמן שצעד קודם מוחל. כשל ממתין עד שהצעד שלו
/// מגיע, וכל יציאה מהלולאה חייבת לקרוא ל-[discard].
class StagedPatch {
  /// [fetch] מתחילה מיד, ומקבלת את הידית כדי לבדוק [aborted].
  StagedPatch(Future<String?> Function(StagedPatch staged) fetch) {
    _result = fetch(this).then<StagedPatchResult>(
      (path) => (path: path, error: null, stack: null),
      onError: (Object error, StackTrace stack) =>
          (path: null, error: error, stack: stack),
    );
  }

  late final Future<StagedPatchResult> _result;
  var _aborted = false;

  bool get aborted => _aborted;

  /// הנתיב שהובא, `null` כשההבאה ויתרה; זורק את הכשל שנשמר.
  Future<String?> take() async {
    final result = await _result;
    final error = result.error;
    if (error != null) Error.throwWithStackTrace(error, result.stack!);
    return result.path;
  }

  /// עוצר את ההבאה, ממתין שתסתיים, מוחק את מה שהכינה ומחזיר את הכשל שנשמר.
  Future<Object?> discard(Future<void> Function(String path) delete) async {
    _aborted = true;
    final result = await _result;
    final path = result.path;
    if (path != null) await delete(path);
    return result.error;
  }

  /// כשל שאינו ביטול ואבד עם ה-discard ראוי לרישום.
  static bool isWorthLogging(Object error) => error is! PatchDownloadCancelled;
}

/// דיווח ההתקדמות של צעד אחד. הבאה ברקע מושתקת עד שהצעד שלה מגיע, כדי שלא
/// תדרוס את ההתקדמות של ההחלה שרצה באותו זמן.
class LibraryUpdateStepProgress {
  LibraryUpdateStepProgress({
    required this.sink,
    required this.stepIndex,
    required this.totalSteps,
    this.muted = false,
  });

  final LibraryUpdateProgressCallback sink;
  final int stepIndex;
  final int totalSteps;
  bool muted;

  void call(
    LibraryUpdatePhase phase, {
    String? stage,
    bool waitingForWifi = false,
    int? bytesDownloaded,
    int? bytesTotal,
    double? applyProgress,
  }) {
    if (muted) return;
    sink(
      LibraryUpdateProgress(
        phase: phase,
        stepIndex: stepIndex,
        totalSteps: totalSteps,
        bytesDownloaded: bytesDownloaded,
        bytesTotal: bytesTotal,
        stage: stage,
        waitingForWifi: waitingForWifi,
        applyProgress: applyProgress,
      ),
    );
  }
}

/// הצינור שדרכו עובר כל דיווח התקדמות של ריצה. אחרי [releaseSource] כל דיווח
/// נושא את [LibraryUpdateProgress.sourceReleased].
class LibraryUpdateRunProgress {
  LibraryUpdateRunProgress(this._callback);

  final LibraryUpdateProgressCallback? _callback;
  LibraryUpdateProgress? _last;
  var _sourceReleased = false;

  void call(LibraryUpdateProgress progress) {
    _last = progress;
    _callback?.call(
      _sourceReleased ? progress.copyWith(sourceReleased: true) : progress,
    );
  }

  /// מכאן אין עוד קריאה מהמקור; הדיווח האחרון נשלח שוב עם הסימון.
  void releaseSource() {
    if (_sourceReleased) return;
    _sourceReleased = true;
    final last = _last;
    if (last != null) _callback?.call(last.copyWith(sourceReleased: true));
  }
}
