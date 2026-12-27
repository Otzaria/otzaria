part of 'library_update_bloc.dart';

extension _LibraryUpdateMessages on LibraryUpdateBloc {
  // ממפה את תת-שלבי ה-apply (מ-PatchApplier.onStage) להודעות קריאות למשתמש.
  String _applyStageMessage(String? stage) => switch (stage) {
    'preflight' => 'בודק תאימות גרסה',
    'verifyFromHash' => 'מאמת את הספרייה הנוכחית',
    'attach' => 'מכין את העדכון',
    'migrations' => 'מעדכן מבנה נתונים',
    'upserts' => 'מוסיף ומעדכן רשומות',
    'deletes' => 'מסיר רשומות שהוסרו',
    'verifyToHash' => 'מאמת את הספרייה המעודכנת',
    'verifyDeferred' => 'בודק את שאר הספרייה (ניתן להמשיך לקרוא)',
    'commit' => 'שומר שינויים',
    'compact' => 'מקטין את הספרייה בדיסק (ניתן להמשיך לקרוא)',
    _ => 'מחיל עדכון',
  };

  String _formatSize(int bytes) {
    if (bytes >= 1 << 30) {
      return ltrIsolate('${(bytes / (1 << 30)).toStringAsFixed(1)}GB');
    }
    if (bytes >= 1 << 20) {
      return ltrIsolate('${(bytes / (1 << 20)).toStringAsFixed(0)}MB');
    }
    return ltrIsolate('${(bytes / (1 << 10)).toStringAsFixed(0)}KB');
  }

  /// פרט הכשל לחיווי. חריגות ה-updater נושאות הודעה עברית; קטיעת רשת גולמית
  /// ממופה לטקסט קצר. הפרטים המלאים נרשמים ל-errors.txt ב-[_logUpdateError].
  String _errorDetail(Object error) {
    if (error is LibraryDbNotReleased) return error.message;
    if (error is PatchDownloadException) return error.message;
    if (error is GithubRateLimitException) {
      return LibraryMessages.updateRateLimited(error.minutesUntilReset());
    }
    if (PatchDownloader.isTransientNetworkError(error)) {
      return LibraryMessages.updateNetworkInterrupted;
    }
    if (error is LibraryUpdateDiskSpaceException) return error.message;
    if (LibraryUpdateBloc._isDiskFull(error)) {
      return LibraryMessages.updateDiskSpaceError;
    }
    if (LibraryUpdateBloc._isDatabaseBusy(error)) {
      return LibraryMessages.updateDatabaseBusyDetail;
    }
    return error.toString();
  }

  void _logUpdateError(String stage, Object e, StackTrace st) {
    debugPrint('[LibraryUpdate] ERROR in $stage: $e\n$st');
    try {
      ErrorLogFile.appendInBackground(
        title: 'Library Update Error ($stage)',
        error: e,
        stackTrace: st,
      );
    } catch (_) {}
  }
}
