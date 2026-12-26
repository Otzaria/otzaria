/// ההחלטה שצריך לקבל בסטארטאפ עבור אינדקס החיפוש, בהינתן האם נדרש
/// איפוס ידני, האם עדכון אוטומטי פעיל, והאם נמצאו ספרים לא מאונדקסים.
enum StartupIndexingDecision {
  /// נדרש איפוס וגם עדכון אוטומטי פעיל - לאפס ולהתחיל אינדוקס בלי דיאלוג.
  autoReindexThenStart,

  /// נדרש איפוס אך עדכון אוטומטי כבוי - להציג דיאלוג ולחכות לאישור.
  promptManualReindex,

  /// האינדקס של הגרסה הקודמת אינו נקרא עוד והעדכון האוטומטי כבוי - להציג
  /// דיאלוג ולחכות לאישור הבנייה.
  promptLibraryBuild,

  /// אין צורך באיפוס, עדכון אוטומטי פעיל ויש ספרים לא מאונדקסים -
  /// להתחיל אינדוקס רגיל.
  startIndexing,

  /// שינויי הסתרה שלא הושלמו מחייבים התאמת אינדקס גם כשהעדכון האוטומטי כבוי.
  reconcileHiddenIndex,

  /// The engine recreated the user index (older layout) and updates are
  /// manual: index again only the user's own documents it lost.
  refeedUserDocuments,

  /// רק לבדוק את סטטוס האינדקס - כשהעדכון האוטומטי כבוי, או שכל
  /// הספרים כבר מאונדקסים ואין עבודה אמיתית להריץ.
  checkIndexStatus,
}

/// מחזירה את ההחלטה לזרימת ה-startup לפי שלושה פרמטרים:
/// [requiresManualReindex] - האם נדרש איפוס ובנייה מחדש של האינדקס.
/// [autoUpdateIndex] - האם המשתמש הפעיל עדכון אינדקס אוטומטי.
/// [hasUnindexedBooks] - האם נמצאו ספרים בני-אינדוקס שאינם באינדקס
/// (השוואה זולה בזיכרון - ראה IndexingRepository.hasUnindexedBooks).
/// [lostLibraryIndex] - ראה IndexingRepository.lostLibraryIndex.
StartupIndexingDecision decideStartupIndexing({
  required bool requiresManualReindex,
  required bool autoUpdateIndex,
  required bool hasUnindexedBooks,
  bool hasPendingHiddenReconciliation = false,
  bool hasUnindexedUserDocuments = false,
  bool lostLibraryIndex = false,
}) {
  if (requiresManualReindex) {
    return autoUpdateIndex
        ? StartupIndexingDecision.autoReindexThenStart
        : StartupIndexingDecision.promptManualReindex;
  }
  if (hasPendingHiddenReconciliation) {
    return StartupIndexingDecision.reconcileHiddenIndex;
  }
  if (autoUpdateIndex && hasUnindexedBooks) {
    return StartupIndexingDecision.startIndexing;
  }
  if (lostLibraryIndex) return StartupIndexingDecision.promptLibraryBuild;
  // [hasUnindexedUserDocuments]: the user index was recreated this run and
  // the user's documents are missing from it. Restoring what was indexed is
  // not an update, so it runs with manual updates too (and only for them).
  return hasUnindexedUserDocuments
      ? StartupIndexingDecision.refeedUserDocuments
      : StartupIndexingDecision.checkIndexStatus;
}
