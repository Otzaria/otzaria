/// ריכוז הודעות המערכת (UiSnack) הכלליות והמשותפות.
abstract class CommonMessages {
  static const waitingForWifi = 'ממתין לחיבור WiFi';

  // ── העתקה ללוח ──────────────────────────────────────────────────────────
  static const String textCopied = 'הטקסט הועתק ללוח';
  static const String textCopiedShort = 'הטקסט הועתק';
  static const String formattedTextCopied = 'הטקסט המעוצב הועתק ללוח';
  static const String plainTextCopied = 'הטקסט הועתק ללוח ללא עיצוב';
  static const String textCopyError = 'שגיאה בהעתקת הטקסט';
  static const String shareFailed = 'השיתוף נכשל, נסו שוב';
  static const String clipboardCopyError = 'שגיאה בהעתקה ללוח';
  static const String clipboardUnavailable = 'לא ניתן לגשת ללוח';
  static const String linkCopied = 'הקישור הועתק';
  static const String longTextMarkLinkCopied =
      'קישור עם הדגשת הטקסט הועתק. אם כתובת ארוכה מקשה על ההדבקה ב־Word, אפשר להעתיק קישור קצר.';
  static const String copyShortSectionMarkLink = 'העתק קישור עם הדגשת המקטע';
  static const String pathCopied = 'הנתיב הועתק ללוח';
  static const String locationNotFound = 'המיקום לא נמצא בדיסק';
  static const String cannotOpenLocation = 'לא ניתן לפתוח את המיקום';
  static const String noTextSelected = 'אנא בחר טקסט להעתקה';
  static const String noContentToCopy = 'אין תוכן להעתקה';
  static const String paragraphCopied = 'הפסקה הועתקה בהצלחה';
  static const String paragraphCopyError = 'שגיאה בהעתקת הפסקה';

  static String copyErrorWithDetails(Object error) => 'שגיאה בהעתקה: $error';

  // ── ניווט וקישורים ──────────────────────────────────────────────────────
  static const String sectionNotFound = 'הדף לא נמצא בתוכן העניינים';

  static String openedRef(String ref) => 'נפתח: $ref';

  static String cannotOpenLink(Object error) =>
      'לא ניתן לפתוח את הקישור: $error';

  static String linkOpenError(Object error) => 'שגיאה בפתיחת הקישור: $error';

  static String navigatedToHeader(String header) => 'נווט ל: $header';

  static String cannotNavigateToHeader(String header) =>
      'לא ניתן לנווט לכותרת: $header';

  static String headerNotFoundOpeningStart(String header, String bookTitle) =>
      'לא נמצאה הכותרת "$header" בספר $bookTitle, פותח את תחילת הספר';

  static String openedBookAtHeader(String bookTitle, String header) =>
      'פתח ספר: $bookTitle - $header';

  static String openedBookAtPartialHeader(
    String bookTitle,
    String reachedHeader,
    String missingHeader,
  ) =>
      'פתח ספר: $bookTitle - $reachedHeader. '
      'הכותרת "$missingHeader" לא נמצאה';

  static String navigatedToPartialHeader(
    String reachedHeader,
    String missingHeader,
  ) => 'נווט ל: $reachedHeader. הכותרת "$missingHeader" לא נמצאה';

  static String cannotOpenBook(String bookTitle) =>
      'לא ניתן לפתוח את הספר: $bookTitle';

  // ── חיפוש ───────────────────────────────────────────────────────────────
  static const String noTextSelectedForSearch = 'לא נבחר טקסט לחיפוש';

  // ── הערות ושמירה ────────────────────────────────────────────────────────
  static const String savedSuccessfully = 'השינויים נשמרו בהצלחה';
  static const String diagnosticsSaveError =
      'שמירת האבחון נכשלה. האיסוף הופסק והנתונים נשמרו בזיכרון.';

  // ── ניווט ───────────────────────────────────────────────────────────────
  static const String pressBackAgainToExit = 'לחץ שוב על חזרה ליציאה';

  // ── מצבי תצוגה (שגיאה / אין נתונים) ─────────────────────────────────────
  static const String loadFailed = 'אירעה שגיאה בטעינה';
  static const String noLibraryData = 'אין נתוני ספרייה להצגה';
  static const String libraryMissing = 'לא נמצאה ספרייה';
  static const String unexpectedState = 'התרחש מצב לא צפוי';
  static const String pdfLoadFailed = 'טעינת קובץ ה-PDF נכשלה';

  // ── קיצורי מקשים ────────────────────────────────────────────────────────
  static const String shortcutRequired = 'יש לבחור קיצור';

  static String shortcutAlreadyInUse(String actionName) =>
      'קיצור זה כבר בשימוש עבור: $actionName';
}
