import 'package:otzaria/core/messages/settings_messages.dart';

/// ריכוז הודעות המערכת (UiSnack) של מערכת התוספים.
abstract class PluginMessages {
  static const String fileExportIncomplete =
      'שמירת הקובץ לא הושלמה. ייתכן שנשאר קובץ חלקי במיקום שנבחר; בדוק אותו לפני ניסיון נוסף.';

  static const String pluginGroupSaveFailed =
      'לא ניתן לשמור את קבוצת התוספים. בדוק אם הקבוצה השתנתה ונסה שוב.';
  static const String pluginGroupLoadFailed =
      'לא ניתן לטעון את קבוצות התוספים. נסה לרענן את רשימת התוספים.';

  static String correctionEditRejected(String message) =>
      'התיקון לא הוחל: $message';
  static String correctionRecovered({
    required int applied,
    required int conflicts,
  }) => [
    if (applied > 0) 'שוחזרו $applied תיקונים מטיוטה קודמת.',
    if (conflicts > 0)
      '$conflicts תיקונים לא הוחלו כי המקור השתנה; הם נשמרו בטיוטה.',
  ].join(' ');
  static const String correctionDraftSaveFailed =
      'שמירת טיוטת התיקון נכשלה. השינויים עדיין מוצגים, והשמירה תנוסה שוב.';
  static const String correctionDraftRetry = 'נסה שוב';
  static const String correctionDraftSaved = 'טיוטת התיקון נשמרה.';
  static const String correctionOwnershipLost =
      'סשן התיקון הסתיים כי הספר נפתח לעריכה בחלון אחר. תיקונים שלא נשמרו נשמרים בטיוטה כהתנגשויות.';
  static const String correctionQuitFlushFailed =
      'שמירת תיקוני התוספים נכשלה בחלון אחד לפחות. היציאה בוטלה.';
  static const String nativeTextReader = 'קורא רגיל';
  static const String textReaderSettings = 'הגדרות קורא התוסף';
  static const String externalBookNotFound = 'הספר לא נמצא בקטלוג החיצוני';

  // ===== התאוששות מנפילת תהליך =====
  static String pluginRecoveredAfterCrash(
    String name, {
    required bool hadUnsavedChanges,
  }) => hadUnsavedChanges
      ? 'התוסף "$name" הפסיק לפעול ונטען מחדש. שינויים שלא נשמרו בו אבדו.'
      : 'התוסף "$name" הפסיק לפעול ונטען מחדש.';

  // ===== ניווט חסום של דף התוסף =====
  static String websiteBlocked(String host) =>
      'התוסף ניסה לפתוח את האתר $host בתוך אוצריא, ולתוסף אין אישור לגשת לאתר זה.';

  // ===== התקנה והסרה =====
  static const String pluginInstalledSuccess = 'התוסף הותקן בהצלחה';
  static String safeModeChoiceSaved({required bool enabled}) => enabled
      ? 'התוסף ייטען בהפעלה מחדש רגילה'
      : 'התוסף יישאר מושבת גם בהפעלה מחדש רגילה';
  static const String pluginUpdatedSuccess = 'התוסף עודכן בהצלחה';
  static const String pluginAlreadyInstalledSameVersion =
      'תוסף זה כבר מותקן אצלך, באותה הגרסה. '
      'להתקנה מחדש השתמש בקישור עם overwrite=true.';

  static const String pluginPickerRequiresNewInstallation =
      'כבר קיימת התקנה או נתונים עבור תוסף זה. לעדכון מקובץ, פתח את '
      '״כלים ותוספים״ ובחר ״התקן תוסף חדש״.';

  static String newerVersionInstalled(
    String pluginName,
    String installedVersion,
  ) => 'כבר מותקנת אצלך גרסה חדשה יותר של "$pluginName" ($installedVersion)';

  static const String dropSinglePluginOnly =
      'ניתן להתקין תוסף אחד בכל פעם — הותקן הראשון מבין הקבצים שנגררו';

  static String pluginRequiresNewerApp(String minAppVersion) =>
      'התוסף דורש אוצריא בגרסה $minAppVersion לפחות — עדכן את אוצריא כדי להתקינו';

  /// כשגרסה ישנה של התוסף עוד תומכת באוצריא ישנה יותר מזו שהאחרונה דורשת.
  static String pluginRequiresNewerAppWithFallback(
    String minAppVersion,
    String minSupportedAppVersion,
  ) =>
      'הגרסה האחרונה של התוסף דורשת אוצריא $minAppVersion, ולגרסה כלשהי שלו '
      'נדרשת $minSupportedAppVersion לפחות — עדכן את אוצריא כדי להתקינו';

  static String pluginRequiresOlderApp(String maxAppVersion) =>
      'התוסף מיועד לאוצריא עד גרסה $maxAppVersion בלבד';

  static String installPluginError(Object error) =>
      'שגיאה בהתקנת התוסף: $error';

  static String installRemotePluginError(Object error) =>
      'שגיאה בהתקנת התוסף מהחנות: $error';

  static String confirmInstallError(Object error) =>
      'שגיאה באישור התקנה: $error';

  static String uninstallPluginError(Object error) =>
      'שגיאה בהסרת התוסף: $error';

  static String pluginsUninstalled(List<String> names) => names.length == 1
      ? '"${names.single}" הוסר'
      : '${names.length} תוספים הוסרו';

  static String pluginsUninstallIncomplete(List<String> names) =>
      'ההסרה לא הושלמה עבור:\n${SettingsMessages.errorLines(names)}';

  static String pluginsCleanupUnfinished(List<String> names) =>
      'הניקוי שאחרי ההסרה יושלם בהפעלה הבאה:\n'
      '${SettingsMessages.errorLines(names)}';

  static String pluginsUninstallSkipped(
    List<String> names, {
    required bool becauseUsed,
  }) =>
      'לא הוסרו, כי השתנו ${becauseUsed ? 'או היו בשימוש ' : ''}מאז האישור:\n'
      '${SettingsMessages.errorLines(names)}';

  /// #7883: שינוי שלא נשמר הופיע אחרי האזהרה, ולכן הפעולה לא בוצעה.
  static String pluginsStoppedByNewUnsavedChanges(List<String> names) =>
      'לא בוצע, כי נוספו שינויים שלא נשמרו אחרי האזהרה:\n'
      '${SettingsMessages.errorLines(names)}';

  static String pluginDataReset(String pluginName) =>
      'נתוני התוסף "$pluginName" אופסו';

  static String resetPluginDataError(Object error) =>
      'שגיאה באיפוס נתוני התוסף: $error';

  static String newTabPageOccupied(String requester, String owner) =>
      'התוסף "$requester" מבקש את כפתור "+", שכבר ניתן ל"$owner". '
      'ניתן לבחור בהודעה זו או בהרשאות התוספים.';
  static const String chooseNewTabPagePlugin = 'בחר תוסף';

  // ===== ניהול תוספים =====
  static String loadPluginsError(Object error) => 'שגיאה בטעינת תוספים: $error';

  static const String retry = 'נסה שוב';

  static const String pluginDatabaseUnreadable =
      'לא ניתן לקרוא את רשימת התוספים. ייתכן שהכונן שבו שמורים הנתונים נותק. '
      'נסה שוב או הפעל מחדש את התוכנה.';

  static String pinPluginToNavRailError(Object error) =>
      'שגיאה בהצמדת התוסף לסרגל הניווט: $error';

  static String unpinPluginFromNavRailError(Object error) =>
      'שגיאה בהסרת הצמדת התוסף מסרגל הניווט: $error';

  static String showPluginInToolsError(Object error) =>
      'שגיאה בהצגת התוסף בכלים: $error';

  static String hidePluginFromToolsError(Object error) =>
      'שגיאה בהסרת התוסף מהכלים: $error';

  static String reorderPluginsError(Object error) =>
      'שגיאה בעדכון סדר התוספים: $error';

  static String enablePluginError(Object error) => 'שגיאה בהפעלת התוסף: $error';

  static String disablePluginError(Object error) =>
      'שגיאה בהשבתת התוסף: $error';

  static String updatePermissionError(Object error) =>
      'שגיאה בעדכון הרשאה: $error';

  // ===== תוספי פיתוח =====
  static const String duplicatePluginIdError =
      'כבר קיים תוסף מותקן (רגיל) עם אותו מזהה. מחק או שנה id.';
  static const String devPluginReloaded = 'תוסף פיתוח נטען מחדש';
  static const String devPluginInstalledSuccess = 'תוסף פיתוח הותקן בהצלחה';
  static const String devPluginUpdatedSuccess = 'תוסף פיתוח עודכן בהצלחה';
  static const String localhostPluginReloaded = 'תוסף localhost נטען מחדש';

  static String loadDevPluginError(Object error) =>
      'שגיאה בטעינת תוסף פיתוח: $error';

  static String installDevPluginError(Object error) =>
      'שגיאה בהתקנת תוסף פיתוח: $error';

  static String loadLocalhostPluginError(Object error) =>
      'שגיאה בטעינת תוסף localhost: $error';

  static String detachDevPluginError(Object error) =>
      'שגיאה בניתוק התוסף: $error';

  // ===== תרומות דקלרטיביות =====
  /// הודעה שתוסף דקלרטיבי ביקש להציג (`ui.showSnack`). הייחוס לתוסף חובה —
  /// בלעדיו הודעת תוסף נראית כהודעת מערכת של אוצריא.
  static String declarativeSnack(String message, String pluginName) =>
      pluginName.trim().isEmpty ? message : '$message · מאת $pluginName';

  /// `localService.post` — השירות המקומי לא ענה, ולתוסף אין הודעה משלו.
  static const String localServiceUnavailable =
      'השירות המקומי של התוסף אינו זמין';

  /// `localService.post` — השירות ענה בשגיאה בלי הודעה, או בתשובה פגומה.
  static const String localServiceFailed =
      'השירות המקומי של התוסף לא השלים את הבקשה';

  /// `localService.post` — הגישה לשירות חסומה בהגדרות הרשת של התוסף.
  static const String localServiceBlocked =
      'הגישה של התוסף לשירות המקומי חסומה בהגדרות הרשת';

  // ===== WebView2 =====
  static const String downloadLinkOpenFailed = 'לא ניתן לפתוח את קישור ההורדה';
  static const String fileDownloadStarted = 'הורדת הקובץ החלה';
  static const String executableDownloadBlocked =
      'ההורדה נחסמה: תוספים אינם רשאים להוריד קבצי הרצה או התקנה';

  // ===== פעולות תפריט הקשר =====
  static const String selectTextForContextMenuAction =
      'סמנו טקסט בספר כדי להפעיל פעולה זו';
  static const String contextMenuActionUnavailableHere =
      'הפעולה אינה זמינה במסך הנוכחי';
  static const String contextMenuActionUnavailableForSelection =
      'הפעולה אינה זמינה עבור הטקסט המסומן';
}
