/// ריכוז הודעות המערכת (UiSnack) של מסכי ההגדרות.
abstract class SettingsMessages {
  // ── העברת מיקום (change_location_dialog) ────────────────────────────────

  static String movingFolderFiles(String folderName) =>
      'מעביר את קבצי $folderName\nהפעולה עשויה לקחת מספר דקות';

  static String folderMovedSourceNotDeleted(
    String folderName,
    String sourcePath,
  ) =>
      '$folderName הועבר בהצלחה, אך לא ניתן למחוק את תיקיית המקור. אנא מחק ידנית: $sourcePath';

  static String folderMoved(String folderName) => '$folderName הועבר בהצלחה';

  static String folderMoveError(String folderName, Object error) =>
      'שגיאה בהעברת קבצי $folderName: $error';

  static const String cannotMoveLibraryIntoItself =
      'לא ניתן להעביר את הספרייה לתוך עצמה';

  static String libraryMoveError(Object error) =>
      'שגיאה בהעברת הספרייה: $error';

  static const String libraryMovedOldFilesLeft =
      'הספרייה הועברה, אך חלק מהקבצים הישנים לא נמחקו. ניתן למחוק אותם '
      'ידנית מהמיקום הישן.';

  // ── תיקיות אישיות (custom_folders_bloc) ─────────────────────────────────

  static String customFolderBooksChanged(int added, int updated) =>
      '$added ספרים נוספו, $updated עודכנו';

  static String customFolderFailedCount(int failed) => 'כשל: $failed';

  static const String customFolderAddedNoNewBooks =
      'התיקייה נוספה. לא נמצאו ספרים חדשים.';

  static const String customFolderRemovedWithBooks =
      'התיקייה והספרים הוסרו מהתוכנה.';

  static const String customFolderRemovedKeptBooks =
      'התיקייה הוסרה. הספרים נשארו בתוכנה.';

  static const String customFolderContentRescanned =
      'תוכן הספרים נסרק ועודכן.\nמעתה הספרים ייקראו ישירות מהקבצים.';

  static String customFolderScanDone(int added, int updated) =>
      'הסריקה הושלמה: $added ספרים נוספו, $updated עודכנו';

  static const String customFolderScanNoNewBooks =
      'הסריקה הושלמה. לא נמצאו ספרים חדשים.';

  // ── סיסמת מצב מוגן (safer_mode_password_dialog) ────────────────────────

  static const String passwordRequired = 'נא להזין סיסמה';
  static const String wrongPassword = 'סיסמה שגויה';
  static const String passwordTooShort = 'הסיסמה חייבת להכיל לפחות 4 תווים';
  static const String passwordsDoNotMatch = 'הסיסמאות אינן תואמות';
  static const String passwordSaved = 'הסיסמה נשמרה בהצלחה';
  static const String passwordRemoved = 'הסיסמה הוסרה';

  static String passwordSaveError(Object error) =>
      'שגיאה בשמירת הסיסמה: $error';

  static String passwordRemoveError(Object error) =>
      'שגיאה בהסרת הסיסמה: $error';

  static const String protectedModeEnabled = 'המצב המוגן הופעל';
  static const String protectedModeDisabled = 'המצב המוגן הושבת';

  // ── ייבוא ספרים אישיים (personal_books_import_panel) ───────────────────

  static String importErrors(String errors) => 'שגיאות בייבוא:\n$errors';

  /// עד [max] שגיאות להודעה: פריסת טוסט עם אלפי שורות תוקעת את ה-UI לדקות.
  static String errorLines(List<String> errors, {int max = 10}) {
    final more = errors.length > max ? '\nועוד ${errors.length - max}…' : '';
    return '${errors.take(max).join('\n')}$more';
  }

  static String unsupportedFilesSkipped(int count) =>
      '$count קבצים דולגו — ניתן לייבא רק TXT, PDF ו-Word';

  static const folderHasNoBooks = 'לא נמצאו בתיקייה קבצי ספרים שאפשר לייבא';

  static String folderImportCancelled(int copied) => copied == 0
      ? 'ייבוא התיקייה בוטל'
      : 'ייבוא התיקייה בוטל — $copied ספרים שכבר הועתקו נשארו בספרייה';

  static String bookDeleteError(Object error) => 'שגיאה במחיקת הספר: $error';

  static String bookDeleted(String title) => 'הספר "$title" נמחק';

  // ── תיקיות אישיות (custom_folders_panel) ───────────────────────────────

  static const String folderNotFound = 'התיקייה לא נמצאה';

  static String customFolderScanErrors(List<String> errors) =>
      'שגיאות בסריקת התיקיות האישיות:\n${errorLines(errors)}';

  /// שורה אחת לכל ספר שחסר בקובץ כותרות, ולא שורה לכל כותרת שלו (#7923).
  static String headingsBookNotFound(
    String fileName,
    String title,
    int headings, {
    int? categoryId,
  }) =>
      '$fileName: הספר "$title"'
      '${categoryId == null ? '' : ' בקטגוריה $categoryId'} '
      'לא נמצא בספרייה האישית — '
      '${headings == 1 ? 'כותרת אחת לא נקלטה' : '$headings כותרות לא נקלטו'}';

  static String customFolderFileScanFailed(String fileName) =>
      '$fileName: לא ניתן לסרוק את הקובץ';

  static String customFolderFileImportFailed(String fileName) =>
      '$fileName: לא ניתן לקלוט את הקובץ';

  static const String customFolderSidecarScanFailed =
      'לא ניתן לקלוט את קובצי התוכן הנלווים';

  static const String customFolderSyncFailed = 'סנכרון התיקיות האישיות נכשל';

  static String customFolderBookReadFailed(String source, String title) =>
      '$source: קריאת הספר "$title" נכשלה';

  static String headingsBookAmbiguous(String fileName, String title) =>
      '$fileName: יותר מעותק עצמאי אחד בשם "$title" בתיקייה';

  static String folderAdded(String folderName) =>
      'התיקייה "$folderName" נוספה בהצלחה';

  static String fileExtracted(Object? fileName) =>
      'הקובץ "$fileName" חולץ בהצלחה!';

  static const String pathCopied = 'הנתיב הועתק ללוח';

  // ── ניהול תוספים (tools_management_panel) ──────────────────────────────

  static const String pluginsShownInTools = 'התוספים יוצגו בהרחבות';
  static const String pluginsHiddenFromTools = 'התוספים הוסרו מההרחבות';
  static const String noSelectedPluginUsesNetwork =
      'אף תוסף נבחר לא מצהיר על שימוש ברשת — אין מה לעדכן';
  static const String networkAccessGranted = 'גישה לרשת הוענקה לתוספים הנבחרים';
  static const String networkAccessRevoked = 'גישה לרשת בוטלה לתוספים הנבחרים';
  static const String noSelectedPluginSupportsStartup =
      'אף תוסף נבחר לא תומך בטעינה אוטומטית בעלייה';
  static const String runOnStartupEnabled =
      'טעינה אוטומטית בעלייה הופעלה לתוספים הנבחרים';
  static const String runOnStartupDisabled =
      'טעינה אוטומטית בעלייה בוטלה לתוספים הנבחרים';

  // ── לוח שנה (calendar_settings_panel) ──────────────────────────────────

  static const String noCalendarsFound = 'לא נמצאו לוחות שנה. נסה להתחבר מחדש.';

  // ── קיצורי מקשים (shortcut_editor) ─────────────────────────────────────

  // תבניות ל-settingsText: ההודעות מוצגות בשפת ההגדרות.
  static const String shortcutSaved = 'נשמר: {keys} ל{action}';
  static const String shortcutMoved =
      '{keys} עבר ל{action}. בלי קיצור עכשיו: {others}';
  static const String shortcutRemoved = 'הקיצור הוסר: {action}';
  static const String shortcutBackToDefault =
      'חזר לברירת המחדל: {action} ({keys})';
  static const String shortcutUnchanged = '{keys} כבר מוגדר ל{action}';
  static const String dynamicShortcutSaved = 'הקיצור הדינמי נשמר: {keys}';
  static const String dynamicShortcutRemoved = 'הקיצור הדינמי נמחק: {action}';
  static const String shortcutsResetWithConflicts =
      'קיצורי המקשים אופסו. עכשיו אותו צירוף משמש כמה פעולות: {actions}';
  static const String shortcutSaveFailed = 'שמירת הקיצורים נכשלה. נסה שוב.';
  static const String shortcutTakenMeanwhile =
      'הקיצור של {action} לא נשמר: הצירוף משמש פעולה אחרת';
  static const String shortcutsChangedMeanwhile =
      'הקיצורים השתנו בינתיים, ולכן לא אופסו. בדוק את הרשימה ונסה שוב.';
  static const String shortcutUndo = 'בטל';
  static const String shortcutUndone = 'השינוי בוטל';
  static const String shortcutUndoneFor = 'השינוי בוטל: {action}';
  static const String shortcutUndoStale =
      'הקיצורים השתנו בינתיים, ולכן אי אפשר לבטל את השינוי הזה';
  static const String dynamicShortcutsLimit =
      'הגעת למספר הקיצורים הדינמיים המרבי. מחק אחד כדי להוסיף חדש.';
  static const String shortcutsReset = 'קיצורי המקשים אופסו בהצלחה';
  static const String dynamicShortcutMissingKey =
      'יש להקליט צירוף מקשים לקיצור';
  static const String dynamicShortcutMissingChange =
      'יש לבחור לפחות שינוי אחד שהקיצור יבצע';

  // ── מערכת וגיבויים (system_settings_tab) ───────────────────────────────

  static const String softwareUpToDate = 'התוכנה מעודכנת';
  static const String softwareUpdateFound = 'נמצא עדכון חדש לתוכנה';
  static const String libraryUpToDate = 'הספרייה מעודכנת';

  static String booksListLoadError(Object error) =>
      'שגיאה בטעינת רשימת הספרים: $error';

  static String partialBackupSaved(String size, String missingSections) =>
      'גיבוי חלקי נשמר ($size) — חסרים: $missingSections';

  static String backupSaved(String size) => 'הגיבוי נשמר! גודל: $size';

  static String backupPluginsTooLarge(List<String> pluginIds) =>
      'תוספים גדולים מדי שלא נכללו בגיבוי: ${pluginIds.join(", ")}';

  static String backupCreateError(Object error) =>
      'שגיאה ביצירת הגיבוי: $error';

  static const String settingsResetFailed =
      'האיפוס לא הושלם. יש להפעיל מחדש את התוכנה ולנסות שוב';

  static const String noBackupFileFound = 'לא נמצא קובץ גיבוי בתיקיית הגיבוי';

  static const String backupExported = 'קובץ הגיבוי נשמר במיקום שנבחר';

  static String backupExportError(Object error) =>
      'שגיאה בייצוא הגיבוי: $error';

  static const String archiveNotCreatedYet =
      'עדיין לא נוצר ארכיון — הוא נבנה כשגיבויים ישנים ממוזגים';

  static String backupRestoreError(Object error) =>
      'שגיאה בשחזור הגיבוי: $error';

  static String backupsMergedToArchive(int count) =>
      '$count גיבויים מוזגו לארכיון';

  static String backupFilesDeleted(int count) => '$count קבצים נמחקו';

  static String backupSpaceFreed(String size) => 'התפנו $size';

  static const String nothingToClean = 'אין מה לנקות — הכל מעודכן';

  static String backupCleanupError(Object error) =>
      'שגיאה בניקוי הגיבויים: $error';

  // ── ספרייה (library_settings_tab) ──────────────────────────────────────

  static const String hebrewBooksPathRemoved =
      'מיקום ספרי היברובוקס הוסר בהצלחה';

  static String hebrewBooksPathRemoveError(Object error) =>
      'שגיאה בהסרת המיקום: $error';

  static String oldLibraryCopyDeleted(String size) =>
      'העותק הישן נמחק — התפנו $size';

  static String oldLibraryCopyDeleteError(Object error) =>
      'שגיאה במחיקת העותק הישן: $error';

  // ── ייבוא רשימת הסתרות (hidden_books_panel) ────────────────────────────

  static String hiddenBooksFileReadError(Object error) =>
      'לא ניתן לקרוא את הקובץ: $error';

  static const String hiddenBooksFileEmpty = 'הקובץ ריק — לא הוסתר דבר';

  static const String hiddenBooksIndexDropFailed =
      'לא ניתן להסיר את הספרים המוסתרים מאינדקס החיפוש';
  static const String hiddenBooksIndexUpdateFailed =
      'עדכון אינדקס החיפוש לאחר שינוי ההסתרה לא הושלם';
  static const String hiddenBooksSelectionSaveFailed =
      'שמירת בחירות ההסתרה לא הושלמה';

  static String hiddenBooksImported(int matchedCount, int unmatchedCount) =>
      unmatchedCount == 0
      ? 'הוסתרו $matchedCount ספרים'
      : 'הוסתרו $matchedCount ספרים; '
            '$unmatchedCount שמות לא נמצאו בספרייה';

  // ── רשימת ספרים (books_list_dialog) ────────────────────────────────────

  static String booksListSaved(int rowCount) =>
      'רשימת הספרים נשמרה: $rowCount שורות';

  static String fileSaveError(Object error) => 'שגיאה בשמירת הקובץ: $error';

  // ── הגדרות טקסט (text_settings_tab) ────────────────────────────────────

  static const String perBookSettingsReset =
      'ההגדרות האישיות של כל הספרים אופסו';
  static const String perBookSettingsResetFailed =
      'איפוס ההגדרות האישיות של הספרים נכשל';

  // ── איתור מותאם אישית (find_ref_personal_order_tile) ───────────────────

  static const String findRefPersonalOrderReset = 'האיתור חזר לסדר הרגיל';

  // ── קטלוג חיצוני (external_catalog_settings_helper) ────────────────────

  static const String noCatalogNoExternalBooks =
      'ללא מסד הקטלוגים לא יוצגו ספרים חיצוניים';

  static const String downloadingCatalogDb = 'מוריד את מסד הקטלוגים החיצוני...';

  static const String catalogDbDownloaded = 'מסד הקטלוגים הורד בהצלחה';

  static String catalogDbDownloadError(Object error) =>
      'שגיאה בהורדת מסד הקטלוגים: $error';

  // ── מסדי ספרים אישיים (attached_libraries_panel) ───────────────────────

  static String attachedLibraryAdded(String name) =>
      'המסד "$name" צורף לספרייה';

  static const String attachedLibraryNotFound = 'קובץ המסד לא נמצא';
  static const String attachedLibraryNotSqlite =
      'הקובץ שנבחר אינו מסד נתונים של SQLite';
  static const String attachedLibraryPendingJournal =
      'המסד פתוח בתוכנה אחרת או שלא נסגר כראוי. סגור את התוכנה שכותבת אליו '
      'ונסה שוב';
  static const String attachedLibraryNoBooks = 'במסד שנבחר אין טבלת ספרים';
  static const String attachedLibraryOpenFailed = 'לא ניתן לפתוח את המסד';
  static const String attachedLibraryDuplicate =
      'מסד עם אותו מזהה כבר מצורף לספרייה';
  static String attachedLibraryDuplicateOf(String name) =>
      // שתי שורות: UiSnack.showError משאיר הודעה כזאת עד שסוגרים אותה.
      'למסד הזה יש אותו מזהה כמו המסד "$name" שכבר מצורף.\n'
      'אם אלה שתי ספריות שונות, צור לשנייה מזהה חדש בכלי שבנה אותה ובנה '
      'אותה מחדש';
  static const String attachedLibraryCopyFailed =
      'העתקת המסד נכשלה — בדוק שיש די מקום פנוי';
  static const String attachedLibraryAlreadyAttached = 'המסד כבר מצורף לספרייה';

  static const String attachedLibraryRemoved = 'המסד הוסר מהספרייה';
  static const String attachedLibraryReleased =
      'הקובץ שוחרר. הוא ייפתח שוב כשתפתח ספר ממנו';
  static const String attachedLibraryFolderAdded = 'תיקיית המסדים נוספה';
  static const String attachedLibraryFolderRemoved =
      'תיקיית המסדים הוסרה מהספרייה';
  static const String attachedUpToDate = 'המסד מעודכן לגרסה האחרונה';
  static String attachedUpdateInstalled(String name, int version) =>
      'המסד "$name" עודכן לגרסה $version';
  static const String attachedLibrariesRescanned = 'המסדים נבדקו מחדש';
  static String officialLibraryInstalled(String name) =>
      'המסד הרשמי "$name" הותקן';
  static String officialLibraryIntegrityMismatch(String name) =>
      'המסד "$name" שונה מהגרסה הרשמית ולא יעודכן. נדרשת הורדה מלאה בהגדרות.';
  static const String officialPackageInstalled = 'המסד הרשמי הותקן מהחבילה';
  static const String officialPackageAlreadyInstalled =
      'גרסה זו של המסד הרשמי כבר מותקנת';
  static const String officialPackageNotPackage =
      'הקובץ אינו חבילה לא-מקוונת של מסד רשמי';
  static const String officialPackageBadSignature =
      'החבילה אינה חתומה בחתימה הרשמית ולא הותקנה';
  static const String officialPackageCorrupt =
      'המסד שבחבילה פגום או שאינו תואם לחתימה, ולא הותקן';
  static const String officialPackageOlder =
      'החבילה מכילה גרסה ישנה מזו שמותקנת, ולא הותקנה';
  static const String officialPackageNoSpace =
      'אין מספיק מקום פנוי להתקנת המסד מהחבילה';
  static const String officialPackageFailed = 'התקנת המסד מהחבילה נכשלה';
  static String droppedOfficialPackageRejected(String file, String reason) =>
      'החבילה $file לא הותקנה ונשארה במקומה: $reason';
  static String attachedLibraryError(Object error) =>
      'שגיאה בטיפול במסד: $error';

  // ── קובצי ייבוא (user_import_files_dialog) ──────────────────────────────

  static String importFileExported(String path) => 'הקובץ יוצא אל $path';
  static const String importFileMissing = 'הקובץ כבר אינו בספריית הייבוא';

  // ── גרסה ניידת: קיצור דרך במחשב (portable_shortcut_panel) ─────────────

  static const String portableShortcutCreated =
      'נוצר קיצור דרך "אוצריא (נייד)" בשולחן העבודה ובתפריט התחל';
  static const String portableShortcutFailed =
      'לא ניתן היה ליצור את קיצור הדרך במחשב הזה';
  static const String portableShortcutRemoved = 'קיצור הדרך הוסר מהמחשב הזה';
  static const String portableShortcutRemoveFailed =
      'לא ניתן היה להסיר את קיצור הדרך';
}
