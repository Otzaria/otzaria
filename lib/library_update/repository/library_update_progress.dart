/// שלבי תהליך העדכון — לתצוגת הודעות למשתמש.
enum LibraryUpdatePhase {
  checking,
  downloading,
  verifying,
  applying,
  refreshing,
  done,
}

/// מצב התקדמות שמדווח במהלך העדכון.
class LibraryUpdateProgress {
  final LibraryUpdatePhase phase;
  final int stepIndex;
  final int totalSteps;
  final int? bytesDownloaded;
  final int? bytesTotal;

  /// תת-שלב גולמי בתוך ה-apply (מ-`PatchApplier.onStage`), לתצוגה מפורטת.
  final String? stage;
  final bool waitingForWifi;

  /// יחס התקדמות (0..1) בתוך שלבי ה-apply הארוכים (שורות ב-upserts/deletes,
  /// בתים באימות ה-hash); null כשאין מדידה לשלב.
  final double? applyProgress;

  /// `true` מהרגע שהריצה סיימה לקרוא ממקורה (הכונן) ולא תקרא ממנו עוד.
  /// עדכון מהרשת אינו מדווח אותו לעולם.
  final bool sourceReleased;

  const LibraryUpdateProgress({
    required this.phase,
    this.stepIndex = 0,
    this.totalSteps = 0,
    this.bytesDownloaded,
    this.bytesTotal,
    this.stage,
    this.waitingForWifi = false,
    this.applyProgress,
    this.sourceReleased = false,
  });

  LibraryUpdateProgress copyWith({bool? sourceReleased}) =>
      LibraryUpdateProgress(
        phase: phase,
        stepIndex: stepIndex,
        totalSteps: totalSteps,
        bytesDownloaded: bytesDownloaded,
        bytesTotal: bytesTotal,
        stage: stage,
        waitingForWifi: waitingForWifi,
        applyProgress: applyProgress,
        sourceReleased: sourceReleased ?? this.sourceReleased,
      );
}

typedef LibraryUpdateProgressCallback = void Function(
  LibraryUpdateProgress progress,
);
