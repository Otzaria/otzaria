import 'package:intl/intl.dart';

/// ריכוז הודעות המערכת (UiSnack) של הערות אישיות, סימניות,
/// היסטוריה וסביבות עבודה.
abstract class NotesMessages {
  // ===== הערות אישיות =====
  static const String emptyNoteNotSaved = 'ההערה ריקה, לא נשמרה';
  static const String noteSaved = 'ההערה נשמרה בהצלחה';
  static const String noteSavedDraftCleanupFailed =
      'ההערה נשמרה, אך לא ניתן למחוק את הטיוטה הישנה';
  static const String noteMoveNotAccepted =
      'לא ניתן להעביר את העריכה לחלונית ההערות. העריכה נשארה בחלון הצף';
  static String noteDraftUpdateError(Object error) =>
      'שגיאה בעדכון טיוטת ההערה: $error';
  static String noteTooLong(int maxLength) =>
      'הטקסט ארוך מדי להערה אישית '
      '(עד ${NumberFormat('#,###', 'en').format(maxLength)} תווים)';
  static const String noteUpdated = 'ההערה עודכנה';
  static const String noteNoLongerExists = 'ההערה אינה קיימת עוד';
  static const String linkedNoteDeleted = 'ההערה המקושרת נמחקה';
  static const String noteMovedToDifferentBook =
      'ההערה הועברה לספר אחר. יש לפתוח אותה מחדש לפני שמירה';
  static const String noteDeleted = 'ההערה נמחקה';
  static String noteDeleteFailed(Object error) => 'מחיקת ההערה נכשלה: $error';
  static const String noteHasNoLocation = 'להערה הזו אין מיקום';
  static const String choosePdfNotePoint = 'לחץ על הנקודה הרצויה בעמוד להערה';
  static const String pdfNotePointUnavailable =
      'בחר נקודה בתוך עמוד שנטען במלואו';
  static const String pdfNoteLocationUnavailable =
      'לא ניתן להגיע למיקום ההערה במסמך הזה';
  static const String noteRepositioned = 'מיקום ההערה עודכן';
  static String noteRepositionFailed(Object error) =>
      'שינוי מיקום ההערה נכשל: ${error is StateError ? error.message : error}';
  static const String noteAnchorUnavailable =
      'אפשר לבחור מילים רק להערה שנמצאת בשורה של ספר טקסט';
  static const String noteLineUnavailable =
      'לא ניתן לקרוא את השורה שההערה עליה';
  static const String bookTextUnavailable =
      'לא ניתן לקרוא כעת את טקסט הספר, ולכן מקום ההערה אינו ידוע';
  static const String notePlaceNotFound = 'המיקום לא נמצא בספר';
  static const String notePlaceBookUnavailable =
      'הספר אינו זמין, והמיקום לא נבדק';
  static const String notePlaceLoadFailed = 'טעינת הספר נכשלה, והמיקום לא נבדק';
  static const String notePlaceSharedKey =
      'יש כמה ספרים בשם הזה. לשיוך ההערה לספר הזה יש לקבוע את מיקומה';
  static const String notePlaceOtherBook =
      'ההערה נשמרה בספר אחר בשם הזה. לשיוכה לספר הזה יש לקבוע את מיקומה';
  static const String notePlaceUndecided =
      'הספר השתנה, ולא ברור אם השורה שנשמרה היא המקור. יש לבחור את המיקום';
  static const String noteAnchorSaveFailed = 'שמירת המילים שההערה עליהן נכשלה';
  static const String libraryNotLoadedYet = 'הספרייה לא נטענה עדיין';
  static const String backupCompleted = 'הגיבוי הושלם בהצלחה';
  static const String textExportCompleted = 'הייצוא לטקסט הושלם בהצלחה';
  static const String wordExportCompleted = 'הייצוא לוורד הושלם בהצלחה';

  static String notesListLoadError(Object error) =>
      'שגיאה בטעינת רשימת ההערות: $error';
  static const String notesLoadIncomplete =
      'חלק מההערות לא נטענו. יש לנסות שוב לפני ייצוא.';

  static String importFailed(Object error) => 'ייבוא ההערות נכשל: $error';

  static String importCompleted({
    required int inserted,
    required int updated,
    required int skipped,
    required int duplicated,
  }) =>
      'ייבוא הושלם: נוספו $inserted, עודכנו $updated, '
      'דולגו $skipped, שוכפלו $duplicated';

  static const String notePlaceIsEstimated = 'מיקום משוער';

  static String notePlaceEstimated(int savedLine) =>
      'מיקום משוער, נשמר בשורה $savedLine: הטקסט זז או כתוב גם במקום אחר';

  static String notePlaceEstimatedLines(int savedLine) =>
      'מיקום משוער, נשמר בשורה $savedLine: רק תחילת הטווח נשמרה בגרסה קודמת';

  static String noteMovedToLine(int line) => 'ההערה הועברה לשורה $line';

  static String bookNotFound(String bookId) => 'הספר לא נמצא: $bookId';

  static String cannotOpenLink(String url) => 'לא ניתן לפתוח את הקישור: $url';

  static String externalLink(String url) => 'קישור חיצוני: $url';

  static String linkToAnotherBook(String bookId) => 'קישור לספר אחר: $bookId';

  static String unsupportedLink(String url) => 'קישור לא נתמך: $url';

  // ===== סימניות =====
  static const String bookmarkAdded = 'הסימניה נוספה בהצלחה';
  static const String bookmarkAlreadyExists = 'הסימניה כבר קיימת';
  static const String bookmarkAddError = 'שגיאה בהוספת הסימניה';
  static const String bookmarkSaveError = 'שגיאה בשמירת הסימניות';
  static const String bookmarkClearError = 'שגיאה במחיקת הסימניות';
  static const String bookmarkDeleted = 'הסימניה נמחקה';
  static const String allBookmarksDeleted = 'כל הסימניות נמחקו';
  static const String bookBookmarksDeleted = 'סימניות הספר נמחקו';
  static String bookmarksAssignedToWorkspace(int count) => count == 1
      ? 'סימנייה אחת שויכה לשולחן העבודה'
      : '$count סימניות שויכו לשולחן העבודה';

  // ===== סימניות מרוכזות =====
  static const String groupBookmarkSaved = 'הסימניה המרוכזת נשמרה';
  static const String groupBookmarkReplaced = 'הסימניה המרוכזת עודכנה';
  static const String groupBookmarkDeleted = 'הסימניה המרוכזת נמחקה';
  static const String noOpenBooksForGroupBookmark = 'אין ספרים פתוחים לשמירה';
  static const String groupBookmarkNoSelection = 'לא נבחרו ספרים לשמירה';

  // ===== היסטוריה =====
  static const String historyEntryDeleted = 'נמחק בהצלחה';
  static const String allHistoryDeleted = 'כל ההיסטוריה נמחקה';

  // ===== סביבות עבודה =====
  static const String cannotDeleteActiveWorkspace =
      'לא ניתן למחוק שולחן עבודה פעיל';
  static const String workspaceDeleted = 'שולחן העבודה נמחק';
  static const String workspaceCleanupFailed =
      'שולחן העבודה נמחק, אך ניקוי הנתונים שלו נכשל.';

  static const String workspacesLoadFailed = 'טעינת שולחנות העבודה נכשלה';

  /// ⚠️ הכרטיסיות **לא** הוחלפו — השמירה קודמת לחשיפה בדיוק כדי שזה יהיה נכון.
  static const String workspaceSwitchFailed =
      'החלפת שולחן העבודה נכשלה. הכרטיסיות הפתוחות נשארו כפי שהיו.';

  static const String workspaceSaveFailed = 'שמירת שולחנות העבודה נכשלה';
  static const String workspacePinned =
      'שולחן העבודה קובע. בכל כניסה אליו ייפתחו הספרים שנשמרו בו';
  static const String workspaceUnpinned = 'קיבוע שולחן העבודה בוטל';
  static const String workspaceSnapshotSaved =
      'הספרים הפתוחים נשמרו בשולחן העבודה המקובע';
}
