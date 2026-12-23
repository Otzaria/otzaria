/// ריכוז כל ההודעות למשתמש של מנגנון דיווח הטעויות.
///
/// כל טקסט שמוצג למשתמש בתהליך שליחת דיווח (ישיר, מייל וניהול
/// התור) מוגדר כאן בלבד — אין לכתוב מחרוזות דיווח בקבצי הפיצ'רים.
abstract class ReportMessages {
  // דיווח מורחב נשמר בסוג תור שגרסאות ישנות של תוכנת העדכון אינן אוספות.
  static const extendedReportQueued =
      'הדיווח נשמר בתור לשליחה. ניתן לנהל או לייצא אותו בהגדרות. לאיסוף הדיווח בעזרת "עדכוני אוצריא" נדרשת גרסה עדכנית שלהם.';
  static const reportServerUpgradeRequired =
      'השרת עדיין אינו תומך בדיווח המלא הזה. הדיווח נשמר במלואו; ניתן לערוך אותו או לנסות שוב לאחר עדכון השרת.';
  static const reportRejectedPreserved =
      'השרת דחה את הדיווח. התוכן נשמר וניתן לערוך אותו או לנסות שוב.';
  static const portableSlowDriveHint =
      'התוכנה נתקעה או נסגרה כנראה בגלל כונן נייד איטי. '
      'מומלץ להעביר את ההתקנה הניידת לכונן פנימי או לכונן מהיר יותר.';

  static const linkTargetReview =
      'ההצעה תישלח לצוות אוצריא לבדיקת יעד הקישור. השינוי ייבחן בידי עורך.';
  static const missingLinkReview =
      'הדיווח יישלח לצוות אוצריא לבדיקה, גם בספר שהטקסט שלו מספריא. הקישור ייבחן בידי עורך.';
  static const missingLinkTargetTooLong = 'היעד המוצע ארוך מ-2000 תווים.';
  static const linkTargetRequired =
      'יש לכתוב בשדה את היעד המדויק המוצע (אורך הטקסט: עד 2,000 תווים). אפשר לשמור טיוטה חלקית בכל עת.';

  // נשלחים לעורך בשדה היעד המוצע רק מול שרת שאינו מכיר `link_problem`.
  // בעברית תמיד: העורכים קוראים את הדיווח.
  static const linkProblemNotALink = 'זה לא קישור — יש להסיר את הקישור.';
  static const linkProblemWrongTarget =
      'הקישור לא נכון — היעד הנכון אינו ידוע למדווח.';
  static const unreadableSavedReports =
      'חלק מהדיווחים נשמרו במבנה שגרסה זו אינה יכולה לקרוא. הם נשמרו ללא שינוי; ניתן לגבות אותם ולפתוח בגרסה תואמת.';
  static const reportQueueReadFailed =
      'לא ניתן לקרוא את הדיווחים השמורים. נסו שוב; הדיווחים לא נמחקו.';
  static const linkContextUnavailable =
      'לא ניתן להכין דיווח לקישור הזה: פרטי המקור חורגים ממגבלות הדיווח או אינם תקינים.';
  static const linkTargetOffline =
      'הצעת הקישור נשמרת במלואה. לשליחה ממחשב אחר יש לייצא סקריפט שליחה; איסוף בעדכון אופליין דורש גרסה התומכת בהצעות קישור.';
  static const linkDraftInvalid =
      'פרטי הקישור בטיוטה אינם תקינים. הטיוטה נשמרה; יש לפתוח דיווח חדש מתוך הקישור.';
  static const linkTargetNotSupported =
      'השרת עדיין אינו תומך בהצעות ליעדי קישורים. הדיווח לא סומן כנשלח; ההצעה נשמרה וניתן לנסות שוב לאחר עדכון השרת.';

  // ── שליחה ישירה (DirectErrorReportService) ─────────────────────────────

  // "נקלט" ולא "אושר": הקליטה אינה הכרעה בתוכן הדיווח.
  static const String sentToOtzaria = 'הדיווח נקלט אצל צוות אוצריא. תודה!';
  static const String sentToSefaria = 'הדיווח נקלט ויועבר לספריא. תודה!';
  static const String sentSuccessTitle = 'הדיווח נקלט';
  static const String sendingTitle = 'שליחת הדיווח';
  static const String sending = 'שולח את הדיווח…';

  static const correctionNotSupportedTemplate =
      'הדיווח נקלט אצל {target}, אך השרת עדיין אינו תומך בהצעת תיקון '
      'מובנית. ההצעה נשלחה כטקסט בתוך פירוט הטעות ונשמרה בהיסטוריית '
      'הדיווחים.';
  static String correctionNotSupportedByServer(String targetLabel) =>
      correctionNotSupportedTemplate.replaceAll('{target}', targetLabel);
  static const String reportIdConflict =
      'השרת כבר קלט דיווח אחר עם אותו מזהה, ולכן הדיווח לא נקלט. '
      'ניתן לדווח שוב — דיווח חדש מקבל מזהה חדש.';
  static const String pendingReportIdConflict =
      'השרת כבר קלט דיווח אחר עם אותו מזהה, ולכן הדיווח לא נקלט. '
      'הדיווח קיבל מזהה חדש ונשאר בתור — ניתן לשלוח אותו שוב.';

  static const bodyTooLargeTemplate =
      'הדיווח גדול מדי לשליחה (הגבול הוא {limit}KB). יש לקצר את הפירוט '
      'או את ההצעה — הטקסט לא ייחתך.';
  static String bodyTooLarge(int maxKb) =>
      bodyTooLargeTemplate.replaceAll('{limit}', '$maxKb');

  static const duplicateReportTemplate =
      'דיווח זהה לזה כבר נשלח ל{target} בעבר, ולכן לא נשלחה הודעה נוספת. '
      'הדיווח נקלט במערכת.';
  static String duplicateReport(String targetLabel) =>
      duplicateReportTemplate.replaceAll('{target}', targetLabel);
  static const String offlineQueueDisabled =
      'מצב אופליין פעיל, והגדרת התור האוטומטי כבויה.';
  static const String noInternet = 'אין כרגע חיבור לאינטרנט.';
  static const String serverTimeout = 'השרת לא הגיב בזמן.';
  static const String sendFailed = 'שגיאה בשליחת הדיווח.';
  static const String unexpectedSendError =
      'אירעה שגיאה לא צפויה בשליחת הדיווח.';

  static const queuedOfflineTemplate =
      'אין כרגע חיבור. הדיווח נשמר ויישלח אוטומטית '
      'ל{target} כשהתוכנה תחזור להיות מקוונת. '
      'ניתן לנהל את הדיווחים השמורים בהגדרות.';
  static String queuedOffline(String targetLabel) =>
      queuedOfflineTemplate.replaceAll('{target}', targetLabel);

  static const queuedAfterFailureTemplate =
      'השליחה לא הצליחה כרגע. הדיווח נשמר להמשך ויישלח אוטומטית '
      'ל{target} בניסיון הבא. ניתן לנהל את הדיווחים '
      'השמורים בהגדרות.';
  static String queuedAfterFailure(String targetLabel) =>
      queuedAfterFailureTemplate.replaceAll('{target}', targetLabel);

  static const serverPermanentFailureTemplate =
      'שרת הדיווחים החזיר {status}. הדיווח לא נשמר להמשך כי נראה שיש בעיה קבועה בנתונים שנשלחו.';
  static String serverPermanentFailure(int statusCode) =>
      serverPermanentFailureTemplate.replaceAll('{status}', '$statusCode');

  static const serverTransientFailureTemplate =
      'שרת הדיווחים החזיר {status}. הדיווח יישמר להמשך.';
  static String serverTransientFailure(int statusCode) =>
      serverTransientFailureTemplate.replaceAll('{status}', '$statusCode');

  /// כותרת חלון הסיכום של סקריפט השליחה האופליין (bat/sh).
  static const String offlineScriptWindowTitle =
      'שליחת דיווחים שמורים - אוצריא';
  static const String offlineScriptAppReport = 'דיווח על התוכנה';
  static const String offlineScriptPluginReport = 'דיווח על תוסף';

  // ── דיאלוג הדיווח (error_report_dialog) ────────────────────────────────

  static const String selectTextToReport =
      'יש לסמן טקסט או לבחור קטע לפני דיווח על טעות.';
  static const String cannotOpenEditPage = 'לא ניתן לפתוח את עמוד העריכה.';
  static const String cannotIdentifyReportedBook =
      'לא ניתן לזהות את הספר לדיווח.';
  static const String senderEmailSaved =
      'כתובת הזיהוי נשמרה. ניתן לשנות אותה בהגדרות.';
  static const String senderEmailCleared = 'כתובת הזיהוי הוסרה.';

  static String reportSubject(String bookTitle) => 'דיווח על טעות: $bookTitle';

  static const String proposalIdentical =
      'ההצעה זהה למקור. יש לשנות את הטקסט או לבחור "מחיקת הקטע".';

  static const proposalTooLongTemplate =
      'ההצעה ארוכה מדי (מעל {max} תווים). יש לקצר אותה — היא לא תיחתך.';
  static String proposalTooLong(int maxLength) =>
      proposalTooLongTemplate.replaceAll('{max}', '$maxLength');

  static const originalTooLongTemplate =
      'השורה המקורית ארוכה מ-{max} תווים, ולכן לא ניתן להציע לה תיקון '
      'מובנה ולא ניתן לדווח עליה מכאן.';
  static String originalTooLong(int maxLength) =>
      originalTooLongTemplate.replaceAll('{max}', '$maxLength');

  static const String invalidCharacters =
      'הטקסט מכיל תו פגום (חצי מתו מורכב, כמו אימוג׳י שנקטע), ולכן לא ניתן '
      'לשלוח אותו כהצעה מדויקת. יש למחוק את התו.';

  /// אין שורת מקור מאומתת (ספר אישי, קובץ חיצוני, מהדורה, הערת שוליים, מפרש
  /// שלא אותר): דיווח נשלח רק כהצעת תיקון מובנית, ולכן הטופס לא נפתח.
  static const String correctionUnavailable =
      'לא ניתן לדווח על קטע זה: דיווח על טעות נשלח רק כהצעת תיקון לשורה '
      'מזוהה במאגר הספרייה.';

  /// טיוטה מגרסה קודמת שנשמרה כדיווח חופשי, בלי עורך תיקון.
  static const String correctionUnavailableForDraft =
      'טיוטה זו נשמרה בלי הצעת תיקון, ולכן אי אפשר לשלוח אותה. '
      'אפשר להעתיק ממנה את הפירוט ולהשליך אותה.';

  static const String proposalNeedsDetailsOrChange =
      'בלי הצעה יש לפרט מהי הטעות.';

  static const String correctionWholeLineNotice =
      'הקטע שסומן לא אותר באופן חד-משמעי בטקסט המקור (למשל בגלל ניקוד מוסתר, '
      'עיצוב או מופע חוזר), ולכן ההצעה חלה על השורה כולה.';

  static String sendError(Object error) => 'שגיאה בשליחת הדיווח: $error';

  static String handleError(Object error) => 'שגיאה בטיפול בדיווח: $error';

  // ── ניהול התור בהגדרות (system_settings_tab) ───────────────────────────

  static const String markedAsSent = 'הדיווח סומן כנשלח.';
  static const String reportUpdated = 'הדיווח עודכן.';
  static const String detailsRequired =
      'לא ניתן לשמור דיווח ללא פירוט. הדיווח לא שונה.';
  static const String removedFromQueue = 'הדיווח הוסר מהתור.';
  static const String deletedFromHistory = 'הדיווח נמחק מההיסטוריה.';
  static const String historyCleared = 'היסטוריית הדיווחים נוקתה.';
  static const String historyExportSaved = 'היסטוריית הדיווחים נשמרה';
  static const String historyExportFailed = 'שגיאה בייצוא היסטוריית הדיווחים';
  static const String pendingCleared = 'הדיווחים השמורים נמחקו.';
  static const String noPendingToSend = 'לא נמצאו דיווחים שמורים לשליחה.';
  static const String noPendingToExport = 'אין דיווחים שמורים לייצוא.';
  static const String partialOfflineScriptExport =
      'חלק מהדיווחים השמורים לא נקראו ולא ייכללו בסקריפט.';
  static const String scriptSavedWindows =
      'סקריפט השליחה נשמר בהצלחה. לשליחת הדיווחים הפעילו את הקובץ '
      'במחשב מחובר.';

  static String pendingFlushed(int sentCount) =>
      'נשלחו $sentCount דיווחים ממתינים.';

  static String pendingFlushFailed(int pendingCount) =>
      'לא ניתן לשלוח כרגע את הדיווחים השמורים. עדיין שמורים בתור $pendingCount דיווחים, וניתן לנהל אותם בהגדרות.';

  static String scriptSavedUnix(String fileName) =>
      'סקריפט השליחה נשמר בהצלחה. הריצו אותו במחשב מחובר '
      '(אם הקובץ אינו ניתן להרצה: bash $fileName).';

  static String partialOfflineScriptSaved(String savedMessage) =>
      'חלק מהדיווחים השמורים לא נקראו ולא נכללו בסקריפט. $savedMessage';

  static const String scriptTargetInUse =
      'לא ניתן לשמור את הסקריפט בקובץ שנבחר. אם חלון השליחה של קובץ קודם '
      'פתוח, סגרו אותו ונסו שוב, או שמרו בשם אחר.';

  static String scriptSaveError(Object error) => 'שגיאה בשמירת הסקריפט: $error';

  // ── דיווח על התוכנה (app_report) ───────────────────────────────────────

  static String appReportSent(int? issueNumber) => issueNumber == null
      ? 'הדיווח נקלט אצל צוות אוצריא. תודה!'
      : 'הדיווח נקלט ונפתח עבורו דיווח מספר $issueNumber. תודה!';

  static String appReportMerged(int? issueNumber) => issueNumber == null
      ? 'הדיווח צורף לדיווח קיים על אותה תקלה. תודה!'
      : 'הדיווח צורף לדיווח קיים מספר $issueNumber על אותה תקלה. תודה!';

  static const String appReportTitleRequired = 'יש למלא כותרת לדיווח.';
  static const String appReportDescriptionRequired =
      'יש לתאר את התקלה כדי שנוכל לטפל בה.';
  static const String appReportEmailRequired =
      'יש למלא כתובת דואר אלקטרוני תקינה — בלעדיה לא נוכל לחזור אליכם.';
  static const String appReportInvalidEmail =
      'כתובת הדואר האלקטרוני אינה תקינה.';
  static const String appReportDraftSaved =
      'הטיוטה נשמרה. היא תיפתח שוב בפעם הבאה שתפתחו את טופס הדיווח.';

  /// טיוטת דיווח על טעות בספר נפתחת שוב רק מההגדרות, לכן ההודעה אומרת היכן.
  static const String bookReportDraftSaved =
      'הטיוטה נשמרה. אפשר להמשיך אותה בהגדרות › מערכת › דיווחים.';
  static const String appReportDraftDiscarded = 'הטיוטה נמחקה.';
  static const String appReportCannotOpenIssue =
      'לא ניתן לפתוח את הדיווח בדפדפן.';
  static const String appReportImageTooLargeTemplate =
      'תמונה גדולה מ-{limit} MiB לא צורפה.';
  static const String appReportTooManyImagesTemplate =
      'ניתן לצרף עד {count} תמונות לדיווח.';
  static const String appReportAttachmentsTooLargeTemplate =
      'הגודל הכולל של הצרופות מוגבל ל-{limit} MiB.';
  static const String appReportNoClipboardImage = 'אין תמונה נתמכת בלוח.';
  static const String appReportImageReadFailed = 'לא ניתן היה לקרוא את התמונה.';
  static const String appReportImageMarkFailed =
      'לא ניתן היה לשמור את הסימון על התמונה.';
  static const String appReportCaptureFailed = 'לא ניתן היה ללכוד את המסך.';
  static const String appReportCaptureTooLarge =
      'הצילום או ההקלטה חורגים ממגבלת הגודל המותרת גם לאחר כיווץ.';
  static const String offlineScriptIsLarge =
      'הדיווחים כוללים קבצים מצורפים, ולכן קובץ השליחה גדול.';
  static const String pluginReportImagesUnconfirmed =
      'השרת לא אישר שכל התמונות נשמרו. הדיווח נשאר בתור עם התמונות '
      'ויישלח שוב.';
  static const String pluginReportNoLongerQueued =
      'הדיווח כבר נשלח או הוסר מהתור, ולכן השינוי לא נשמר.';
}
