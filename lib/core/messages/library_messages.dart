import 'package:otzaria/indexing/models/indexing_run_result.dart';

/// ריכוז הודעות המערכת (UiSnack) של הספרייה, החיפוש, הניווט והעדכונים.
abstract class LibraryMessages {
  // ===== ספרייה =====
  static const String cannotOpenLinkInBrowser =
      'לא ניתן לפתוח את הקישור בדפדפן';

  static String bookDeletedFromLibrary(String title) =>
      'הספר "$title" נמחק מהספרייה';

  static String bookDeleteError(Object error) => 'שגיאה במחיקת הספר: $error';

  static String folderDeletedFromLibrary(String title) =>
      'התיקייה "$title" הוסרה מהספרייה';

  static const String folderRemovalBusy =
      'מתבצעת פעולה בספרים האישיים. נסה להסיר את התיקייה לאחר סיומה.';

  static const String libraryLoadError = 'שגיאה בטעינת הספרייה. נסה שוב.';

  static String talmudPdfEditionMissing(String title) =>
      'לא נמצאה מהדורת PDF ל"$title" — המסכת נפתחה כטקסט';

  static String hebrewBookDownloaded(String location) =>
      'הספר הורד אל $location';

  static const String hebrewBookDownloadCanceled = 'ההורדה בוטלה';

  static String hebrewBookDownloadServerError(int statusCode) =>
      'שגיאה בהורדת הספר: השרת החזיר $statusCode';

  static const String hebrewBookDownloadError =
      'הורדת הספר נכשלה. פרטי השגיאה נרשמו ביומן השגיאות.';

  static String unrecognizedHebrewBooksFiles(int count) =>
      '${count == 1 ? 'קובץ PDF אחד בתיקיית היברובוקס לא זוהה כספר היברובוקס' : '$count קובצי PDF בתיקיית היברובוקס לא זוהו כספרי היברובוקס'}. '
      'ספרי PDF אחרים יש להוסיף דרך "ספרים אישיים" בהגדרות הספרייה.';

  // ===== חיפוש =====
  static String savedScopeDeleted(String name) => 'ההיקף "$name" נמחק';

  static String distanceSetAsDefault(int distance) =>
      'מרווח $distance נקבע כברירת מחדל לחיפוש רגיל';

  static String advancedDistanceSetAsDefault(int distance) =>
      'מרווח $distance נקבע כברירת מחדל לחיפוש מתקדם';

  static String proximitySetAsDefault(String scope, String wordMatch) =>
      'טווח הקרבה "$scope · $wordMatch" נקבע כברירת מחדל לחיפוש מתקדם';

  static String searchModeSetAsDefault(String mode) =>
      'חיפוש חדש ייפתח מעכשיו במצב $mode';

  static String searchModeAndOptionsSetAsDefault(String mode) =>
      'חיפוש חדש ייפתח מעכשיו במצב $mode, עם האפשרויות, המרווח וסדר המילים הנוכחיים';

  static String searchModeAndSpacingSetAsDefault(String mode) =>
      'חיפוש חדש ייפתח מעכשיו במצב $mode, עם המרווח וסדר המילים הנוכחיים';

  static const String searchIndexMissing =
      'אינדקס לא קיים, לא ניתן לבצע חיפוש זה ללא אינדקס.';

  /// [indexPath] מופיע בהודעה כשהוא ידוע: כשהאינדקס מוגדר על כונן אחר,
  /// "הפעל מחדש" לבדו לא עוזר והמשתמש צריך לדעת איזה נתיב נכשל.
  static String searchIndexOpenFailed([String? indexPath]) {
    final location = (indexPath == null || indexPath.isEmpty)
        ? ''
        : ' ($indexPath)';
    return 'פתיחת אינדקס החיפוש$location נכשלה — האינדוקס הושהה. '
        'ודא שהתיקייה נגישה וניתנת לכתיבה, או החזר את נתיב האינדקס לברירת '
        'המחדל בהגדרות הספרייה. אם זה לא עוזר, הפעל מחדש את התוכנה';
  }

  static const String searchIndexResetFailed =
      'איפוס אינדקס החיפוש נכשל. ודא שתיקיית האינדקס נגישה וניתנת לכתיבה ונסה שוב. '
      'אם התקלה חוזרת, הפעל מחדש את התוכנה';

  /// בנייד אין העברת אינדקס: באנדרואיד הוא תמיד באחסון הפנימי.
  static String indexDiskSpaceLow(int freeBytes, {required bool canMove}) {
    final free = 'נשארו רק ${freeBytes ~/ (1024 * 1024)} MB פנויים';
    return canMove
        ? 'בכונן של אינדקס החיפוש $free. האינדוקס עלול להיכשל או להאט מאוד '
              'את המחשב. כדאי לפנות מקום בכונן או להעביר את הספרייה והאינדקס '
              'לכונן אחר בהגדרות הספרייה'
        : 'במכשיר $free. האינדוקס עלול להיכשל. כדאי לפנות מקום במכשיר';
  }

  static const String searchResultIndexOutOfDate =
      'תוצאת החיפוש שייכת לאינדקס ישן. יש לעדכן את אינדקס החיפוש.';

  static const String searchResultContentDrifted =
      'תוכן הספר השתנה. אפשר לרענן ספרים שהשתנו באמצעות „עדכן” '
      'בהגדרות הספרייה, ללא איפוס האינדקס.';

  static const String booksLeftOutOfSearch =
      'ספרים שנוספו או השתנו אינם נכללים בחיפוש עד לעדכון האינדקס.';

  static const String updateSearchIndex = 'עדכן אינדקס';

  static String indexingCompleted(List<IndexingFailure> failures) {
    if (failures.isEmpty) return 'האינדוקס הושלם.';
    final blocking = failures
        .where((failure) => failure.preventedIndexing)
        .toList();
    if (blocking.isEmpty) {
      return 'האינדוקס הושלם. ב-${failures.length} ספרי PDF נשמטו עמודים '
          'בודדים מהחיפוש. לחץ לפרטים.';
    }
    final onlyLocalFileErrors = blocking.every(
      (failure) =>
          !failure.isRetryable &&
          failure.kind != IndexingFailureKind.crashedApp,
    );
    if (onlyLocalFileErrors) {
      return blocking.length == 1
          ? 'האינדוקס הושלם, מלבד הספר "${blocking.first.bookTitle}" שלא '
                'אונדקס (קובץ לא קריא או מוגן). לחץ לפרטים.'
          : 'האינדוקס הושלם, מלבד ${blocking.length} ספרים שלא אונדקסו '
                '(כגון "${blocking.first.bookTitle}" — קובץ לא קריא או מוגן). '
                'לחץ לפרטים.';
    }
    return 'האינדוקס הסתיים עם ${blocking.length} בעיות; הספר '
        '"${blocking.first.bookTitle}" לא אונדקס. לחץ לפרטים.';
  }

  static const String emptySearchQuery = 'נא להזין טקסט לחיפוש';

  static String categoryOrBookNotFound(List<String> names) =>
      'הקטגוריה או הספר "${names.join('", "')}" לא נמצאו';

  static const String searchError = 'אירעה שגיאה בעת החיפוש';

  static const String loadMoreResultsError = 'אירעה שגיאה בטעינת תוצאות נוספות';

  static const String searchResultsExportWriteError =
      'לא ניתן להעתיק או לשמור את תוצאות החיפוש';

  static const String searchResultsPrintOpenError =
      'לא ניתן לפתוח את תוצאות החיפוש להדפסה';

  static const String searchResultsPrintTooLarge =
      'פלט ההדפסה גדול מדי. צמצם את החיפוש ונסה שוב.';

  // ===== ניווט =====
  static String bookNotFoundById(Object bookId) =>
      'הספר עם המזהה $bookId לא נמצא בספרייה';

  static String pdfBookNotFoundById(Object bookId) =>
      'ספר ה-PDF עם המזהה $bookId לא נמצא בספרייה';

  static String pluginDisabled(String name) => 'התוסף "$name" מושבת';

  static String tabsMovedToWorkspace(int count, String workspaceName) =>
      count == 1
      ? 'הכרטיסייה הועברה לשולחן העבודה "$workspaceName"'
      : '$count כרטיסיות הועברו לשולחן העבודה "$workspaceName"';

  /// השולחן נמחק בחלון אחר בין בניית התפריט לבחירה.
  static const String workspaceNoLongerExists =
      'שולחן העבודה הזה אינו קיים יותר';

  // ===== עדכונים =====
  static const String updateCheckNetworkError =
      'שגיאה בחיבור לרשת במהלך בדיקת עדכונים';

  static const String invalidLibraryReleaseResponse =
      'לא התקבלו פרטי הורדה תקינים של הספרייה. בדקו את החיבור ונסו שוב, '
      'או בחרו תיקייה שהוכנה במסייע ההורדה.';

  static const String updateCheckError = 'שגיאה בבדיקת עדכונים';

  static const String libraryDbCorruptTitle = 'קובץ הספרייה פגום';

  static String libraryDbCorruptRedownload(String size) =>
      'חלק מהספרים נפתחים ריקים כי קובץ הספרייה (seforim.db) פגום. '
      'כדי לתקן יש להוריד את הספרייה מחדש (כ-\u2066$size\u2069).';

  static const String libraryDbCorruptReinstall =
      'קובץ הספרייה (seforim.db) פגום, ולכן חלק מהספרים נפתחים ריקים. '
      'כדי לתקן יש לבטל את המצב הלא מקוון ולהפעיל עדכוני ספרים, ואז ללחוץ '
      '"עדכון ספרייה" — או להתקין מחדש במתקין המלא.';

  /// GitHub הגביל את מספר הבדיקות מכתובת ה-IP; [minutes] = `null` כשלא ידוע.
  static String updateRateLimited(int? minutes) => minutes == null
      ? 'GitHub הגביל זמנית את מספר הבדיקות מרשת זו. נסה שוב מאוחר יותר'
      : 'GitHub הגביל זמנית את מספר הבדיקות מרשת זו. נסה שוב בעוד $minutes דקות';

  static const String noInternetConnection = 'אין חיבור לאינטרנט';

  static const String updateSourceUnreachable =
      'שרת העדכונים אינו זמין ברשת זו';

  // ----- עדכון מכונן (מראה שהכין המעדכן הלא-מקוון) -----
  static const String mirrorUpdateConfirmTitle = 'עדכון הספרייה מהכונן';

  static String mirrorUpdateConfirmBody(String path) =>
      'התבקש עדכון של הספרייה מהעדכונים שבתיקייה '
      '\u2066$path\u2069. העדכון ייקרא מהכונן בלבד, בלי חיבור לאינטרנט.';

  static const String mirrorUpdateConfirm = 'עדכון';

  static const String mirrorUpdateBusy =
      'עדכון ספרייה אחר כבר פועל. נסה שוב בסיומו.';

  static const String mirrorUpdateCheckError = 'קריאת העדכונים מהכונן נכשלה';

  static const String mirrorUpdateNeedsLibrary =
      'אין ספרייה מותקנת לעדכן. התקן אותה דרך תוכנת העדכון הלא-מקוון.';

  static String mirrorIndexMissing(String path) =>
      'לא נמצאו עדכונים בתיקייה \u2066$path\u2069';

  static const String mirrorIndexInvalid =
      'קובץ העדכונים שבכונן פגום. הורד את העדכונים לכונן מחדש.';

  static String mirrorFormatUnsupported(int version) =>
      'העדכונים בכונן נכתבו בגרסה חדשה מדי (\u2066$version\u2069). '
      'עדכן את אוצריא דרך תוכנת העדכון ונסה שוב.';

  static String mirrorFileUnavailable(String name) =>
      'הקובץ \u2066$name\u2069 חסר או קטוע בכונן. '
      'הורד את העדכונים לכונן מחדש.';

  static const String libraryUpdateDownloading = 'מוריד עדכון ספרייה';

  static const String libraryUpdated = 'הספרייה עודכנה';
  static const String libraryUpToDate = 'הספרייה מעודכנת';

  /// [message] הוא סיכום העדכון; חלק מהנלווים או מההערות לא נקראו מהכונן.
  static String mirrorCompanionsUnreadable(String message) =>
      '$message — הקריאה מהכונן נכשלה, ולכן חלק מהקבצים הנלווים או מפירוט '
      'השינויים לא נבדקו';

  /// [message] הוא סיכום העדכון; [failure] — הערה על פריט נלווה שלא עודכן או
  /// שעודכן בלי שינוי בספרייה.
  static String withCompanionFailure(String message, String failure) =>
      '$message — $failure';

  /// [message] הוא סיכום העדכון; הנלווים לא נבדקו כי עדכון רשת קודם עוד רץ.
  static String companionsSkippedNetworkBusy(String message) =>
      '$message — הקבצים הנלווים לא עודכנו כי עדכון קודם מהרשת עוד רץ. '
      'אפשר לנסות שוב בעוד רגע';

  static const String mirrorSemanticUpdated = 'נתוני החיפוש החכם עודכנו מהכונן';

  static const String mirrorSemanticBusy =
      'עדכון נתוני החיפוש החכם כבר רץ ברקע, ולכן לא עודכן מהכונן';

  static const String mirrorSemanticVerifying =
      'מאמת את נתוני החיפוש החכם שבכונן';

  static const String mirrorSemanticInstalling =
      'מתקין את נתוני החיפוש החכם מהכונן';

  static const String mirrorSemanticCopying =
      'מעתיק מהכונן את נתוני החיפוש החכם';

  static const String mirrorSemanticIncompatible =
      'נתוני החיפוש החכם שבכונן לא תואמים לגרסת אוצריא הזו, ולכן לא עודכנו';

  static const String mirrorSemanticFailed =
      'עדכון החיפוש החכם מהכונן נכשל, והנתונים הקודמים נשמרו';

  static const String mirrorSemanticNoDiskSpace =
      'אין מספיק מקום פנוי לעדכון החיפוש החכם מהכונן';

  static const String mirrorReadingChangesNotes =
      'קורא מהכונן את פירוט השינויים';

  static const String updateDownloadError = 'שגיאה בהורדת העדכון';

  static const String libraryDownloadFailed = 'הורדת הספרייה נכשלה. נסו שוב.';

  /// סינון או אנטי-וירוס שמפענח HTTPS בלי שתעודתו מותקנת; ניסיון חוזר לא יעזור.
  static const String libraryDownloadCertificateRejected =
      'החיבור המאובטח לשרת ההורדה נחסם במחשב או ברשת. '
      'אם יש סינון אינטרנט (שאינו נטפרי) או אנטי-וירוס שסורק חיבורים מאובטחים, '
      'התקינו את תעודת האבטחה שלו או בקשו ממנו לאפשר את ההורדה, ונסו שוב. '
      'אפשר גם להוריד במסייע ההורדה ולבחור את התיקייה שהוכנה.';

  static const String libraryDownloadCertificateExpired =
      'החיבור המאובטח לשרת ההורדה נכשל כי תעודת האבטחה נראית פגת תוקף. '
      'בדקו שהתאריך והשעה במחשב נכונים. '
      'אם יש סינון אינטרנט או אנטי-וירוס שסורק חיבורים מאובטחים, '
      'ייתכן שתעודת האבטחה שלו ישנה: עדכנו אותה ונסו שוב. '
      'אפשר גם להוריד במסייע ההורדה ולבחור את התיקייה שהוכנה.';

  static const String updateInstallerLaunchError = 'שגיאה בהפעלת מתקין העדכון';

  static const String updateDiskSpaceError =
      'אין מספיק מקום פנוי בדיסק לעדכון הספרייה';

  static const String updateFat32SpaceError =
      'ייתכן שהעדכון חרג ממגבלת 4GiB לקובץ בכונן FAT32 או שנגמר המקום הפנוי. '
      'אם גודל הקובץ חורג מהמגבלה, העבירו את הספרייה לכונן NTFS או exFAT.';

  static const String libraryDownloadDiskFull =
      'אין מספיק מקום פנוי בכונן להשלמת התקנת הספרייה. '
      'יש לפנות מקום ולנסות שוב.';

  static const String libraryDbBusy =
      'מסד הספרייה בשימוש כרגע ולא ניתן לשחרר אותו. יש לנסות שוב בעוד רגע.';

  static const String libraryRefreshDbBusy =
      'מסד הספרייה בשימוש כרגע. יש לנסות לרענן את הספרייה בעוד רגע.';

  static const String updateDatabaseBusy =
      'מסד הספרייה בשימוש, ולכן העדכון לא הושלם';

  static const String updateDatabaseBusyDetail =
      'אפשר לנסות שוב אחרי סיום הפעולות הפעילות, או להפעיל מחדש את התוכנה. '
      'קובץ העדכון נשמר ואין צורך להוריד אותו מחדש.';

  static const String refreshDatabaseBusyDetail =
      'הרענון נכשל כי מסד הספרייה בשימוש. אפשר לרענן שוב אחרי סיום הפעולות '
      'הפעילות, או להפעיל מחדש את התוכנה.';

  static const String updateSavedRefreshFailed =
      'העדכון נשמר, אך רענון הספרייה נכשל';

  static const String updateNetworkInterrupted =
      'החיבור לרשת נקטע במהלך ההורדה';

  static const String downloadPausedResumable =
      'ההורדה נעצרה. אפשר להמשיך מהנקודה שבה נעצרה';

  static const String tapToResumeDownload = 'לחץ להמשך ההורדה';

  static const String backgroundTimeLimitReached =
      'המערכת הגבילה את זמן ההורדה ברקע';

  static const String backgroundTimeLimitStopped = 'עדכון הספרייה נעצר';

  static const String libraryDownloadNotificationChannel = 'הורדת הספרייה';

  static const String libraryDownloadNotificationTitle = 'עדכון ספרייה';

  static const String libraryDownloadNotificationText =
      'מוריד ומעדכן את הספרייה';

  static const String deltaApplyFailed = 'החלת עדכון הדלתא נכשלה';

  static const String deltaResultMismatch =
      'תוצאת עדכון הדלתא אינה תואמת לגרסה הצפויה';

  static const String localLibraryContentMismatch =
      'תוכן הספרייה המקומית שונה מהצפוי';

  static const String libraryUpdateUnverifiedNoUpdate =
      'הספרייה הנוכחית טרם אומתה. נדרש עדכון חדש יותר או התקנה מחדש של הספרייה.';

  static const String libraryContentDriftAfterUpdate =
      'העדכון הוחל, אך תוכן הספרייה המקומית סוטה מהגרסה הרשמית';

  static String fullLibraryDownloadRequired(String reason, String size) =>
      '$reason — נדרשת הורדה מלאה ($size)';

  /// כשל באימות הצעד האחרון אחרי שצעדים קודמים הוחלו בלי אימות.
  static String fullLibraryDownloadRequiredUnverified(
    String reason,
    String size,
  ) => '${fullLibraryDownloadRequired(reason, size)}. הספרייה הנוכחית לא אומתה';

  static const String mirrorUpdateCompletedUnverified =
      'העדכון נעצר בגרסת ביניים שלא אומתה. הורד את הספרייה מחדש כדי להשלים.';

  static const String libraryPrefetchSpaceUnknown =
      'מקום פנוי לא ידוע — אין הבאה מוקדמת של ה-patch הבא';

  /// בחירת מסלול כשהחלת הדלתא צפויה להימשך זמן רב (issue #1211).
  static String heavyDeltaRouteChoice({
    required String reason,
    required String deltaDownloadSize,
    required String deltaApplySize,
    required String fullDownloadSize,
  }) =>
      '$reason.\n'
      'עדכון דלתא: הורדה קטנה ($deltaDownloadSize), אך פריסה של '
      '$deltaApplySize והחלה ארוכה — עשרות דקות ומעלה. מתאים לרשת איטית.\n'
      'הורדה מלאה: הורדה גדולה ($fullDownloadSize) והחלה מהירה — דקות.';

  static const String smallUpdateDialogTitle = 'העדכון מוכן';

  /// לפני האישור: המעדכן החיצוני משוגר רק בלחיצה על הכפתור, ולכן אסור
  /// להבטיח כאן שסגירה ידנית של אוצריא תשלים את העדכון.
  static const String smallUpdateDialogContent =
      'לחיצה על "סגור והתקן" היא שמתחילה את ההתקנה: אוצריא תיסגר — כולל '
      'חלונות נוספים — ותיפתח מחדש בגרסה החדשה.';

  static const String smallUpdateDialogCancel = 'לא עכשיו';

  static const String smallUpdateDialogConfirm = 'סגור והתקן';

  /// אחרי האישור, כשחלון כלשהו עוד פתוח: רק כאן המעדכן כבר רץ וממתין
  /// ליציאת התהליך, ולכן רק כאן סגירה ידנית באמת משלימה את העדכון.
  static const String smallUpdateAwaitingCloseChip = 'סגור את החלונות שנותרו';

  static const String smallUpdateAwaitingCloseMessage =
      'העדכון יושלם כשאוצריא תיסגר לגמרי. סגור את החלונות שנותרו פתוחים — '
      'והעדכון יושלם מעצמו ואוצריא תיפתח מחדש בגרסה החדשה.';

  /// המעדכן ויתר כי חלון סירב להיסגר. ההתקנה לא נגעה, והעדכון חזר למצב
  /// "מוכן להתקנה" — ההבטחה של [smallUpdateAwaitingCloseMessage] כבר אינה נכונה.
  static const String smallUpdateGaveUp =
      'העדכון לא הותקן, כי אוצריא לא נסגרה לגמרי. שום דבר לא השתנה, '
      'והעדכון עדיין מוכן — לחץ על "מוכן להתקנה" כדי לנסות שוב.';

  /// עדכון קודם נקטע באמצע ההחלפה. עדכון חדש לא מתחיל לפני שהשחזור שלו הסתיים.
  static const String updateBlockedByInterruptedSwap =
      'עדכון קודם של אוצריא לא הסתיים. השלמה או ביטול שלו יתבצעו אוטומטית '
      'כשאוצריא תיסגר; אחרי שתפתח אותה שוב אפשר יהיה לעדכן.';

  /// התקנת Linux ניידת אינה מתעדכנת במנהל החבילות, ולעדכון המצומצם לא
  /// נמצאה חבילה — דף ההורדות נפתח בדפדפן.
  static const String portableUpdateOpenedReleasePage =
      'דף ההורדות נפתח בדפדפן. הורד את החבילה המלאה ופרוס אותה במקום '
      'התיקייה הקיימת.';

  /// נלווה להודעת שלב ההחלה כשמסלול הדלתא כבד ואין הורדה מלאה חלופית.
  static String applyStageWithHeavyDeltaNotice(String stageMessage) =>
      '$stageMessage — ההחלה עשויה להימשך זמן רב';
}
