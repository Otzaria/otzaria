/// ריכוז הודעות המערכת (UiSnack) של מסכי ספרי הטקסט.
abstract class TextBookMessages {
  // ── שמור וזכור ──────────────────────────────────────────────────────────

  static const String shamorZachorDataNotLoaded = 'נתוני שמור וזכור לא נטענו';
  static const String fixedPageFontsMissing =
      'חלק מגופני צורת הדף חסרים; ייתכן שהשורות לא יוצגו בדיוק כבדפוס';
  static const String bookNotFoundInDatabase = 'הספר לא נמצא במסד הנתונים';
  static const String bookNotFoundInShamorZachor = 'הספר לא נמצא בשמור וזכור';
  static const String onlyOfficialBooksSupportedInTracking =
      'רק ספרים מהספרייה הרשמית נתמכים במעקב בשמור וזכור';
  static const String bookPathNotFound = 'לא נמצא נתיב לספר';
  static const String addingBookToTracking = 'מוסיף ספר למעקב...';

  static String noFreeSlotInChapter(String chapterName) =>
      'אין מקום פנוי ב$chapterName, למדת הרבה!';

  static String chapterMarked(String displayName, String columnName) =>
      '$displayName סומן כ$columnName בהצלחה!';

  static String markingError(Object error) => 'שגיאה בסימון: $error';

  static String bookAddedToTracking(String bookName) =>
      'הספר "$bookName" נוסף למעקב בהצלחה!';

  static String addBookToTrackingError(Object error) =>
      'שגיאה בהוספת הספר למעקב: $error';

  // ── ייצוא והדפסה ────────────────────────────────────────────────────────

  static const String cannotCapturePageShapeForPrint =
      'לא ניתן לצלם את תצוגת הטורים לצורך הדפסה';
  static const String wordFileSaved = 'קובץ Word נשמר בהצלחה';
  static const String textFileSaved = 'קובץ טקסט נשמר בהצלחה';
  static const String editableExportRestricted =
      'ספר זה אינו ניתן לייצוא לפורמט הניתן לעריכה. ניתן להדפיסו או לשמרו כ-PDF.';
  static String copyLimitedByPublisher(int maxLines) =>
      'לבקשת המו"ל, ניתן להעתיק מספר זה עד $maxLines שורות בכל פעם';
  static const String exportFileLocked =
      'לא ניתן לשמור את הקובץ כי הוא פתוח בתוכנה אחרת. יש לסגור אותו ולנסות שוב.';
  static const String noCommentatorsToPrint = 'אין מפרשים להדפסה';

  static String exportFailed(Object error) => 'ייצוא הספר נכשל: $error';

  // ── קישורים ישירים ו-PDF ────────────────────────────────────────────────

  static const String directLinkUnavailable = 'קישור ישיר אינו זמין לספר זה';
  static const String selectTextForMarkLink =
      'יש לבחור טקסט כדי להעתיק קישור עם הדגשה';

  static String pdfNotFoundForBook(String bookTitle) =>
      'לא נמצא ספר PDF עבור "$bookTitle"';

  static const String pdfLocationNotFound = 'לא נמצא מיקום תואם ב-PDF';

  static const String pairedBookLocationNotFound =
      'לא נמצא סימן תואם בספר המקביל';

  // ── תצוגה, העתקה והערות ─────────────────────────────────────────────────

  static const String perBookSettingsReset = 'ההגדרות האישיות לספר זה אופסו';
  static const String headingLinkNotFound = 'לא נמצא קישור לכותרת זו';
  static const String structureHeadingsNotFound = 'לא נמצאו כותרות למבנה זה';
  static const String searchUnavailableInThisView = 'חיפוש לא זמין בתצוגה זו';
  static const String selectTextToCopy = 'אנא בחר טקסט להעתקה';
  static const String searchContentLoadFailed = 'טעינת תוכן הספר לחיפוש נכשלה';
  static const String sectionMarkersBusy =
      'סמני החלוקה והכותרות לא נטענו בגלל עומס. לחצו כדי לנסות שוב.';

  static String formattedCopyError(Object error) =>
      'שגיאה בהעתקה מעוצבת: $error';

  static String noteSaveError(Object error) => 'שגיאה בשמירת ההערה: $error';

  // ── צורת הדף — הסתרת טורים ──────────────────────────────────────────────

  static const String columnHiddenInBook =
      'הטור הוסתר בספר זה. ניתן לשנות בהגדרות תצוגת טורים.';
  static const String columnHiddenInWorkspace =
      'הטור הוסתר בשולחן העבודה הזה. ניתן לשנות בהגדרות תצוגת טורים.';
  static const String columnHiddenInTab =
      'הטור הוסתר בלשונית זו בלבד. ניתן לשנות בהגדרות תצוגת טורים.';
  static String columnHiddenInCategory(String category) =>
      'הטור הוסתר בכל ספרי "$category". ניתן לשנות בהגדרות תצוגת טורים.';

  // ── מפרשים קבועים לקטגוריה ──────────────────────────────────────────────

  static String categoryCommentatorsSaved(String category) =>
      'המפרשים הנבחרים ייפתחו אוטומטית בספרי "$category"';

  static String categoryCommentatorsCleared(String category) =>
      'קביעת המפרשים לקטגוריה "$category" הוסרה';
}
