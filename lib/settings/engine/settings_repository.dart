import 'package:otzaria/book_common/models/book_sort_order.dart';
import 'package:otzaria/indexing/models/indexing_resource_policy.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:otzaria/indexing/models/index_update_mode.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/settings/engine/settings_wrapper.dart';
import 'package:otzaria/settings/l10n/settings_language.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' show HolyNameStyle;
import 'package:crypto/crypto.dart';

import 'dart:convert';

class SettingsRepository {
  static const String keyDarkMode = 'key-dark-mode';
  static const String keyFollowSystemTheme = 'key-follow-system-theme';
  static const String keySwatchColor = 'key-swatch-color';
  static const String keyDarkSwatchColor = 'key-dark-swatch-color';
  // לא key-text-max-width: ערכיו (אחוזים/פיקסלים יחסיים למסך) אינם רוחב יעד.
  static const String keyTextColumnWidth = 'key-text-column-width';

  /// רוחב הטקסט בהתקנה חדשה: חלק זה מהרוחב הלוגי של המסך שהחלון נפתח בו,
  /// מחושב פעם אחת ונשמר כרוחב קבוע כמו ערך שהמשתמש בחר, כי שורה לרוחב כל
  /// המסך לא נוחה לקריאה (issue #7101). משתמש קיים שומר את הערך שלו.
  static const double defaultTextColumnScreenFraction = 0.8;

  /// רוחב הטקסט בהתקנה חדשה כשאין מידע על המסך: 30 ס"מ (96 DPI).
  static const double defaultTextColumnWidth = 30 * 96 / 2.54;

  /// תחום סליידר רוחב הטקסט, בס"מ משוערים לפי 96 DPI.
  static const double textColumnPxPerCm = 96 / 2.54;
  static const int textColumnMinCm = 10;
  static const int textColumnMaxCm = 40;
  static const String keyFontSize = 'key-font-size';
  static const String keyFontFamily = 'key-font-family';
  static const String keyCommentatorsFontFamily =
      'key-commentators-font-family';
  static const String keyPageShapeBottomFont = 'page_shape_bottom_font';
  static const String keyFontBold = 'key-font-bold';
  static const String keyCommentatorsFontBold = 'key-commentators-font-bold';
  static const String keyCommentatorsFontSize = 'key-commentators-font-size';

  /// גודל הטקסט בקטעי תוצאות החיפוש (#2826). עד שנשמר ערך — גודל הספר.
  static const String keySearchResultsFontSize = 'key-search-results-font-size';
  static const String keyLineHeight = 'key-line-height';
  static const String keyShowOtzarHachochma = 'key-show-otzar-hachochma';
  static const String keyShowHebrewBooks = 'key-show-hebrew-books';
  static const String keyShowLocalHebrewBooks = 'key-show-local-hebrew-books';
  static const String keyShowExternalBooks = 'key-show-external-books';
  static const String keyShowTeamim = 'key-show-teamim';
  static const String keyReplaceHolyNames = 'key-replace-holy-names';
  static const String keyHolyNameStyle = 'key-holy-name-style';
  static const String keyAutoUpdateIndex = 'key-auto-index-update';

  /// מבחין בין "כל הספרים" ל"בלי ספרים אישיים"; ההפעלה עצמה נשמרת גם
  /// ב-[keyAutoUpdateIndex], שגרסאות קודמות קוראות.
  static const String keyIndexUpdateMode = 'key-index-update-mode';
  static const String keyIndexingResourceMode = 'key-indexing-resource-mode';
  static const String keyIndexPdfBooks = 'key-index-pdf-books';
  static const String keyDefaultNikud = 'key-default-nikud';
  static const String keyRemoveNikudFromTanach = 'key-remove-nikud-tanach';
  static const String keyDefaultRemovePunctuation =
      'key-default-remove-punctuation';

  /// המדיניות המאוחדת של תצוגת הטקסט (JSON). מקור האמת; ששת המפתחות הישנים
  /// (ניקוד/תנ"ך/פיסוק/טעמים/שם הוי"ה) משוקפים ממנה לתאימות.
  static const String keyTextDisplayPolicy = 'key-text-display-policy';
  static const String keyContinuousReadingMode = 'key-continuous-reading-mode';
  static const String keyDefaultSidebarOpen = 'key-default-sidebar-open';
  static const String keyDefaultCommentaryOpen = 'key-default-commentary-open';

  /// CSV של סוגי הקישורים המוצגים בפאנל הקישורים. ריק = הכל מוצג, כדי שסוג
  /// חדש שיתווסף ל-DB יופיע מאליו ולא ייחשב כמסונן.
  static const String keySelectedLinkTypes = 'key-selected-link-types';

  static const String keySidebarWidth = 'key-sidebar-width';
  static const String keyFacetFilteringWidth = 'key-facet-filtering-width';
  static const String keyExternalResultsFirst = 'key-external-results-first';
  static const String keyCommentaryPaneWidth = 'key-commentary-pane-width';
  static const String keyCalendarType = 'key-calendar-type';
  static const String keyCalendarDayTransition = 'key-calendar-day-transition';
  static const String keyCalendarTwelveHourClock =
      'key-calendar-twelve-hour-clock';
  static const String keySelectedCity = 'key-selected-city';
  static const String keyCalendarEvents = 'key-calendar-events';
  static const String keyCalendarGoogleOutbox = 'key-calendar-google-outbox';
  static const String keyCopyWithHeaders = 'key-copy-with-headers';
  static const String keyCopyHeaderFormat = 'key-copy-header-format';
  static const String keyIsFullscreen = 'key-is-fullscreen';
  static const String keyLibraryViewMode = 'key-library-view-mode';
  static const String keyBookSortOrder = 'key-book-sort-order';
  static const String keyLibraryShowPreview = 'key-library-show-preview';

  /// "תצוגה מקדימה" בספרייה בחלון נמוך. בלי ערך: לא נבחר, וסגורה (ss5).
  static const String keyLibraryShowPreviewShortWindow =
      'key-library-show-preview-short-window';
  static const String keySearchShowPreview = 'key-search-show-preview';
  static const String keyEnablePerBookSettings = 'key-enable-per-book-settings';
  static const String keyPdfBookViewByDefault = 'key-pdf-book-view-by-default';

  /// הבחירה האחרונה במצב היד בצפיין ה-PDF — חלה על כל ספר שנפתח.
  static const String keyPdfHandMode = 'key-pdf-hand-mode';
  static const String keyOfflineMode = 'key-offline-mode';
  static const String keyDownloadsWifiOnly = 'key-downloads-wifi-only';
  static const String keyAutoSync = 'key-auto-sync';
  static const String keySoftwareAndBookUpdatesEnabled =
      'key-software-and-book-updates-enabled';
  static const String keyUpdateCheckFrequency = 'key-update-check-frequency';
  static const String keyLastSoftwareUpdateCheck =
      'key-last-software-update-check';
  static const String keyLastLibraryUpdateCheck =
      'key-last-library-update-check';
  static const String keyErrorReportSenderEmail =
      'key-error-report-sender-email';
  static const String keyQueueErrorReportsWhenOffline =
      'key-queue-error-reports-when-offline';

  /// דיווח אחרי קריסה: `ask` (ברירת מחדל) / `always` / `never`.
  static const String keyAppCrashReportMode = 'key-app-crash-report-mode';

  /// הסכמה לשליחת נתוני שימוש של החיפוש הסמנטי: `granted` / `declined`.
  static const String keySearchFeedbackConsent = 'key-search-feedback-consent';

  /// גרסת נוסח ההסכמה שעליה הסכים המשתמש.
  static const String keySearchFeedbackConsentVersion =
      'key-search-feedback-consent-version';

  static const String keySemanticModelChoice = 'key-semantic-model-choice';

  /// דיוק מודל השאילתות של החיפוש הסמנטי: `int8` (ברירת מחדל) / `fp32`.
  static const String keySemanticModelQuantization =
      'key-semantic-model-quantization';

  /// המשתמש הוריד את נתוני החיפוש הסמנטי, ולכן הם מתעדכנים ברקע.
  static const String keySemanticDataEnabled = 'key-semantic-data-enabled';

  /// המשתמש עצר את הורדת נתוני החיפוש הסמנטי; עדכונים לא מחדשים אותה.
  static const String keySemanticDownloadPaused =
      'key-semantic-download-paused';

  /// תג release וקטורים שהמנוע זיהה כפרסום חוזר של גרסה מותקנת; לא מורידים שוב.
  static const String keySemanticSkippedVectorsRelease =
      'key-semantic-skipped-vectors-release';

  /// מתי נתוני החיפוש החכם מתעדכנים ברקע (SemanticUpdateFrequency).
  static const String keySemanticUpdateFrequency =
      'key-semantic-update-frequency';

  /// מועד ההתקנה המוצלחת האחרונה של וקטורי החיפוש החכם (ISO-8601).
  static const String keySemanticLastVectorsUpdate =
      'key-semantic-last-vectors-update';
  static const String keyLibraryPath = 'key-library-path';
  static const String keyIndexPath = 'key-index-path';
  static const String keyDatabasesPath = 'key-databases-path';
  static const String keyBackupPath = 'key-backup-path';

  /// הצגת המפרשים בחלונית בצד. גם הקורא כותב אותו (TextBookBloc).
  static const String keySplitedView = 'key-splited-view';
  static const String keyAutoBackupFrequency = 'key-auto-backup-frequency';
  static const String keyBackupRetentionProfile =
      'key-backup-retention-profile';
  static const String keyBackupSettings = 'key-backup-settings';
  static const String keyBackupBookmarks = 'key-backup-bookmarks';
  static const String keyBackupHistory = 'key-backup-history';
  static const String keyBackupNotes = 'key-backup-notes';
  static const String keyBackupWorkspaces = 'key-backup-workspaces';
  static const String keyBackupShamorZachor = 'key-backup-shamor-zachor';
  static const String keyBackupPlugins = 'key-backup-plugins';

  /// מתגי סעיפי הגיבוי. הגיבוי הידני והאוטומטי קוראים את אותם מתגים,
  /// ו"גבה הכל" במסך פירושו שכולם דולקים.
  static const List<String> backupSectionKeys = [
    keyBackupSettings,
    keyBackupBookmarks,
    keyBackupHistory,
    keyBackupNotes,
    keyBackupWorkspaces,
    keyBackupShamorZachor,
    keyBackupPlugins,
  ];
  static const String keyLibraryFolderName = 'key-library-folder-name';

  /// Android only: nתיב ה-DB שנגיש ל-sqlite3 native (override ל-getDatabasePath).
  /// נוצר כאשר המשתמש בחר ספרייה באחסון חיצוני ו-DB הועתק/הועבר פנימה.
  static const String keyDbEffectivePath = 'key-db-effective-path';

  /// Android only: שורש הספרייה שבחר המשתמש (למשל תיקיית האפליקציה על כרטיס
  /// SD). משפיע רק על מיקום הספרייה (ספרים/אינדקס/מסדי נתונים); שאר נתוני
  /// האפליקציה (Hive, תוספים, גיבויים) נשארים באחסון הפנימי. כשריק — הכל פנימי.
  static const String keyAndroidLibraryRoot = 'key-android-library-root';
  static const String keyHebrewBooksPath = 'key-hebrew-books-path';
  static const String keyCustomFolders = 'key-custom-folders';

  /// כאשר מופעל, תיקיות מותאמות אישית ימוזגו לתוך עץ הספרייה הראשי
  /// לפי שם (במקום להופיע תחת קטגוריית "ספרים אישיים"). ברירת מחדל: כבוי.
  static const String keyMergeUserBooksIntoLibrary =
      'key-merge-user-books-into-library';

  /// מסדי הספרים המצורפים (JSON) ותיקיות המסדים שנסרקות אוטומטית.
  static const String keyAttachedLibraries = 'key-attached-libraries';
  static const String keyAttachedLibraryFolders =
      'key-attached-library-folders';
  static const String keyAttachedLibraryPortableMigration =
      'attached-libraries-portable-migration';
  static const String keyAttachedLibraryPendingUpdates =
      'key-attached-library-pending-updates';
  static const String keyLastAttachedLibraryUpdateCheck =
      'key-last-attached-library-update-check';

  /// מסדים רשמיים שהמשתמש סירב להורדתם או הסיר (JSON).
  static const String keyDeclinedOfficialLibraries =
      'key-declined-official-libraries';

  /// מסדים רשמיים שנצפה להם מניפסט חתום ותקין; רק אלה מוצעים להורדה (JSON).
  static const String keyPublishedOfficialLibraries =
      'key-published-official-libraries';

  /// ניסיונות זיהוי של עותק ידני כרשמי (JSON: נתיב ⇒ טביעת הקובץ ומועד).
  static const String keyOfficialAdoptionAttempts =
      'key-official-adoption-attempts';

  /// חבילות שנדחו במיקום האיסוף (JSON: שם ⇒ גודל ומועד של קובציה).
  static const String keyRejectedOfficialPackages =
      'key-rejected-official-packages';
  static const String keyPersonalNotesCollapsedByDefault =
      'key-personal-notes-collapsed';
  static const String keyCompactMenuMode = 'key-compact-menu-mode';
  static const String keyFullscreenAutoHideToolbar =
      'key-fullscreen-auto-hide-toolbar';
  static const String keyFullscreenToolbarHintShown =
      'key-fullscreen-toolbar-hint-shown';

  static const String keyOpenBooksInNewTab = 'key-open-books-in-new-tab';

  /// מיקום רצועת כרטיסיות העיון: `top` בשורת הכותרת, `side` בעמודה אנכית.
  static const String keyReadingTabsPlacement = 'key-reading-tabs-placement';
  static const String keyReadingTabsColumnWidth =
      'key-reading-tabs-column-width';
  static const String keyReadingTabsColumnCollapsed =
      'key-reading-tabs-column-collapsed';

  static const String readingTabsPlacementTop = 'top';
  static const String readingTabsPlacementSide = 'side';
  static const double defaultReadingTabsColumnWidth = 220;
  static const double minReadingTabsColumnWidth = 160;
  static const double maxReadingTabsColumnWidth = 400;

  /// CSV של מזהי כלים מובנים שהמשתמש הסתיר מהממשק (לשונית הכלים).
  static const String keyHiddenBuiltInToolIds = 'key-hidden-builtin-tool-ids';

  /// JSON של מפתחות הספרים שהמשתמש הסתיר מהממשק (issue #1448).
  static const String keyHiddenBookKeys = 'key-hidden-book-keys';

  /// JSON של נתיבי הקטגוריות שהמשתמש הסתיר מהממשק (issue #1448).
  static const String keyHiddenCategoryPaths = 'key-hidden-category-paths';

  /// CSV של מזהי התוספים המצורפים למתקין שכבר נרשמו. בלעדיו תוסף מצורף
  /// שהמשתמש הסיר היה חוזר ונרשם בעלייה הבאה.
  static const String keySeededBundledPlugins = 'key-seeded-bundled-plugins';

  /// גרסת התוכנה האחרונה שבה נבדק שדרוג התוספים המצורפים מהארכיונים שלה.
  static const String keyBundledPluginsUpgradeCheckedVersion =
      'key-bundled-plugins-upgrade-checked-version';

  /// JSON של אמון החנות בתוספים המותקנים: הארכיון שהותקן (גרסה ו-SHA-256),
  /// האסימון החתום שמעיד עליו וה-iat האחרון לכל תוסף (PluginTrustStore).
  static const String keyPluginStoreTrust = 'key-plugin-store-trust';

  /// JSON של ימי השימוש באוצריא ושל השימוש האחרון בכל הרחבה
  /// (PluginUsageTracker). נשמר במכשיר בלבד.
  static const String keyPluginUsage = 'key-plugin-usage';

  /// האם להציג הודעה על הרחבות שלא היו בשימוש לאורך זמן.
  static const String keyUnusedExtensionsNotice =
      'key-unused-extensions-notice';

  /// CSV של מזהי כלים מובנים שהמשתמש הצמיד לסרגל הניווט הראשי.
  static const String keyBuiltInToolsPinnedToNavRail =
      'key-builtin-tools-pinned-to-nav-rail';

  /// CSV של סדר הכלים המובנים שהמשתמש קבע. הסדר משמעותי — אינו ממוין.
  static const String keyBuiltInToolsOrder = 'key-builtin-tools-order';

  /// מצב התצוגה במשגר, בנפרד מסדר הגרירה האישי.
  static const String keyToolsSortMode = 'key-tools-sort-mode';

  // Protected Mode Settings
  static const String keyProtectedModeEnabled = 'key-protected-mode-enabled';
  static const String keyProtectedModePasswordHash =
      'key-protected-mode-password-hash';

  // Calendar Notification Settings
  static const String keyCalendarNotificationsEnabled =
      'key-calendar-notifications-enabled';
  static const String keyCalendarNotificationTime =
      'key-calendar-notification-time';
  static const String keyCalendarNotificationSound =
      'key-calendar-notification-sound';

  // Calendar per-time (zman) alerts
  static const String keyCalendarZmanAlerts = 'key-calendar-zman-alerts';

  // רשימת מזהי הזמנים המוצגים בלוח (JSON array). חסר = ברירת המחדל
  // מתוך רישום הזמנים (kDefaultEnabledZmanim).
  static const String keyCalendarEnabledZmanim = 'key-calendar-enabled-zmanim';

  // Internal tracking of scheduled calendar event notification IDs
  static const String keyCalendarEventNotificationIds =
      'key-calendar-event-notification-ids';

  // הניקוי החד-פעמי של כפילויות שגרסאות קודמות השאירו ב-Windows כבר רץ.
  static const String keyCalendarEventDuplicatesCleaned =
      'key-calendar-event-duplicates-cleaned';

  // Google Calendar integration
  static const String keyGoogleCalendarEnabled = 'key-google-calendar-enabled';
  static const String keyGoogleCalendarSelectedIds =
      'key-google-calendar-selected-ids';
  static const String keyGoogleCalendarCredentialsJson =
      'key-google-calendar-credentials-json';
  static const String keyGoogleCalendarSyncPastDays =
      'key-google-calendar-sync-past-days';
  static const String keyGoogleCalendarSyncFutureDays =
      'key-google-calendar-sync-future-days';
  static const String keyGoogleCalendarLastSync =
      'key-google-calendar-last-sync';

  // מנויים ליומנים חיצוניים בפורמט ICS (רשימת JSON)
  static const String keyCalendarIcsSubscriptions =
      'key-calendar-ics-subscriptions';
  static const String keySettingsLanguage = 'key-settings-language';

  /// מפתחות ההגדרות המוצהרים במחלקה זו, ללא יומן ההעברה הפנימי.
  ///
  /// משמש כרשת ביטחון לגיבוי כשלא ניתן לסרוק את ה-Hive box ישירות (ראה
  /// [BackupService.backupSettingsFromKeys]). `settings_repository_all_keys_test`
  /// נכשל אם מפתח הגדרות חדש לא נוסף לרשימה. מצב ההעברה המקומי שב-
  /// [keyAttachedLibraryPortableMigration] אינו הגדרה ניידת ואינו מגובה.
  static const List<String> allKeys = [
    keyDarkMode,
    keyFollowSystemTheme,
    keySwatchColor,
    keyDarkSwatchColor,
    keyTextColumnWidth,
    keyFontSize,
    keyFontFamily,
    keyCommentatorsFontFamily,
    keyPageShapeBottomFont,
    keyFontBold,
    keyCommentatorsFontBold,
    keyCommentatorsFontSize,
    keySearchResultsFontSize,
    keyLineHeight,
    keyShowOtzarHachochma,
    keyShowHebrewBooks,
    keyShowLocalHebrewBooks,
    keyShowExternalBooks,
    keyShowTeamim,
    keyReplaceHolyNames,
    keyHolyNameStyle,
    keyAutoUpdateIndex,
    keyIndexUpdateMode,
    keyIndexingResourceMode,
    keyIndexPdfBooks,
    keyDefaultNikud,
    keyRemoveNikudFromTanach,
    keyDefaultRemovePunctuation,
    keyTextDisplayPolicy,
    keyContinuousReadingMode,
    keyDefaultSidebarOpen,
    keyDefaultCommentaryOpen,
    keySelectedLinkTypes,
    keySidebarWidth,
    keyFacetFilteringWidth,
    keyExternalResultsFirst,
    keyCommentaryPaneWidth,
    keyCalendarType,
    keyCalendarDayTransition,
    keyCalendarTwelveHourClock,
    keySelectedCity,
    keyCalendarEvents,
    keyCalendarGoogleOutbox,
    keyCopyWithHeaders,
    keyCopyHeaderFormat,
    keyIsFullscreen,
    keyLibraryViewMode,
    keyBookSortOrder,
    keyLibraryShowPreview,
    keyLibraryShowPreviewShortWindow,
    keySearchShowPreview,
    keyEnablePerBookSettings,
    keyPdfBookViewByDefault,
    keyPdfHandMode,
    keyOfflineMode,
    keyDownloadsWifiOnly,
    keyAutoSync,
    keySoftwareAndBookUpdatesEnabled,
    keyUpdateCheckFrequency,
    keyLastSoftwareUpdateCheck,
    keyLastLibraryUpdateCheck,
    keyErrorReportSenderEmail,
    keyQueueErrorReportsWhenOffline,
    keyAppCrashReportMode,
    keySearchFeedbackConsent,
    keySearchFeedbackConsentVersion,
    keySemanticModelChoice,
    keySemanticModelQuantization,
    keySemanticDataEnabled,
    keySemanticDownloadPaused,
    keySemanticSkippedVectorsRelease,
    keySemanticUpdateFrequency,
    keySemanticLastVectorsUpdate,
    keyLibraryPath,
    keyIndexPath,
    keyDatabasesPath,
    keyBackupPath,
    keyAutoBackupFrequency,
    keyBackupRetentionProfile,
    keyBackupSettings,
    keyBackupBookmarks,
    keyBackupHistory,
    keyBackupNotes,
    keyBackupWorkspaces,
    keyBackupShamorZachor,
    keyBackupPlugins,
    keySplitedView,
    keyLibraryFolderName,
    keyDbEffectivePath,
    keyAndroidLibraryRoot,
    keyHebrewBooksPath,
    keyCustomFolders,
    keyMergeUserBooksIntoLibrary,
    keyAttachedLibraries,
    keyAttachedLibraryFolders,
    keyAttachedLibraryPendingUpdates,
    keyLastAttachedLibraryUpdateCheck,
    keyDeclinedOfficialLibraries,
    keyPublishedOfficialLibraries,
    keyOfficialAdoptionAttempts,
    keyRejectedOfficialPackages,
    keyPersonalNotesCollapsedByDefault,
    keyCompactMenuMode,
    keyFullscreenAutoHideToolbar,
    keyFullscreenToolbarHintShown,
    keyOpenBooksInNewTab,
    keyReadingTabsPlacement,
    keyReadingTabsColumnWidth,
    keyReadingTabsColumnCollapsed,
    keyHiddenBuiltInToolIds,
    keyHiddenBookKeys,
    keyHiddenCategoryPaths,
    keySeededBundledPlugins,
    keyBundledPluginsUpgradeCheckedVersion,
    keyPluginStoreTrust,
    keyPluginUsage,
    keyUnusedExtensionsNotice,
    keyBuiltInToolsPinnedToNavRail,
    keyBuiltInToolsOrder,
    keyToolsSortMode,
    keyProtectedModeEnabled,
    keyProtectedModePasswordHash,
    keyCalendarNotificationsEnabled,
    keyCalendarNotificationTime,
    keyCalendarNotificationSound,
    keyCalendarZmanAlerts,
    keyCalendarEnabledZmanim,
    keyCalendarEventNotificationIds,
    keyCalendarEventDuplicatesCleaned,
    keyGoogleCalendarEnabled,
    keyGoogleCalendarSelectedIds,
    keyGoogleCalendarCredentialsJson,
    keyGoogleCalendarSyncPastDays,
    keyGoogleCalendarSyncFutureDays,
    keyGoogleCalendarLastSync,
    keyCalendarIcsSubscriptions,
    keySettingsLanguage,
  ];

  final SettingsWrapper _settings;

  SettingsRepository({SettingsWrapper? settings})
    : _settings = settings ?? SettingsWrapper();

  Future<Map<String, dynamic>> loadSettings() async {
    // Initialize default settings to disk if needed
    await _initializeDefaultsIfNeeded();
    await _migrateSearchResultsFontSize();
    await _migratePinSidebar();
    await removeUnrecognizedShortcuts();
    return readSettings();
  }

  /// קריאה סינכרונית של ההגדרות השמורות — למצב ההתחלתי של ה-bloc, כדי
  /// שהמסך הראשון לא ייבנה מברירות מחדל ויקפוץ אחרי הטעינה (issue #1280).
  Map<String, dynamic> readSettings() {
    final fontSize = _settings.getValue<double>(
      keyFontSize,
      defaultValue: AppFonts.defaultReadingSize,
    );
    return {
      'isDarkMode': _settings.getValue<bool>(keyDarkMode, defaultValue: false),
      'followSystemTheme': _settings.getValue<bool>(
        keyFollowSystemTheme,
        defaultValue: false,
      ),
      'seedColor': Color(
        _settings.getValue<int>(
          keySwatchColor,
          defaultValue: AppSeedColors.defaultLight.toARGB32(),
        ),
      ),
      'darkSeedColor': Color(
        _settings.getValue<int>(
          keyDarkSwatchColor,
          defaultValue: AppSeedColors.defaultDark.toARGB32(),
        ),
      ),
      'textMaxWidth': _settings.getValue<double>(
        keyTextColumnWidth,
        defaultValue:
            _settings.getValue<bool>(
              'settings_initialized',
              defaultValue: false,
            )
            ? 0
            : _screenDefaultTextColumnWidth(),
      ),
      'fontSize': fontSize,
      'searchResultsFontSize': _settings.getValue<double>(
        keySearchResultsFontSize,
        defaultValue: fontSize,
      ),
      'fontFamily': _settings.getValue<String>(
        keyFontFamily,
        defaultValue: AppFonts.defaultFont,
      ),
      'commentatorsFontFamily': _settings.getValue<String>(
        keyCommentatorsFontFamily,
        defaultValue: AppFonts.defaultCommentatorsFont,
      ),
      'pageShapeBottomFont': _settings.getValue<String>(
        keyPageShapeBottomFont,
        defaultValue: AppFonts.defaultFont,
      ),
      'fontBold': _settings.getValue<bool>(keyFontBold, defaultValue: false),
      'commentatorsFontBold': _settings.getValue<bool>(
        keyCommentatorsFontBold,
        defaultValue: false,
      ),
      'commentatorsFontSize': _settings.getValue<double>(
        keyCommentatorsFontSize,
        defaultValue: 22,
      ),
      'lineHeight': _settings.getValue<double>(
        keyLineHeight,
        defaultValue: 1.5,
      ),
      'showOtzarHachochma': _settings.getValue<bool>(
        keyShowOtzarHachochma,
        defaultValue: false,
      ),
      'showHebrewBooks': _settings.getValue<bool>(
        keyShowHebrewBooks,
        defaultValue: false,
      ),
      'showLocalHebrewBooks': _settings.getValue<bool>(
        keyShowLocalHebrewBooks,
        defaultValue: true,
      ),
      'showExternalBooks': _settings.getValue<bool>(
        keyShowExternalBooks,
        defaultValue: false,
      ),
      'indexingResourceMode': IndexingResourceMode.fromStorage(
        _settings.getValue<String>(keyIndexingResourceMode, defaultValue: ''),
      ),
      'indexPdfBooks': _settings.getValue<bool>(
        keyIndexPdfBooks,
        defaultValue: true,
      ),
      'indexUpdateMode': IndexUpdateMode.resolve(
        legacyEnabled: _settings.getValue<bool>(
          keyAutoUpdateIndex,
          defaultValue: true,
        ),
        stored: _settings.getValue<String>(
          keyIndexUpdateMode,
          defaultValue: '',
        ),
      ),
      'textDisplayPolicy': loadTextDisplayPolicy(),
      'defaultContinuousReadingMode': _settings.getValue<bool>(
        keyContinuousReadingMode,
        defaultValue: false,
      ),
      'defaultSidebarOpen': _settings.getValue<bool>(
        keyDefaultSidebarOpen,
        defaultValue: false,
      ),
      'defaultCommentaryOpen': _settings.getValue<bool>(
        keyDefaultCommentaryOpen,
        defaultValue: false,
      ),
      'sidebarWidth': _settings.getValue<double>(
        keySidebarWidth,
        defaultValue: 300,
      ),
      'facetFilteringWidth': _settings.getValue<double>(
        keyFacetFilteringWidth,
        defaultValue: 235,
      ),
      'externalResultsFirst': _settings.getValue<bool>(
        keyExternalResultsFirst,
        defaultValue: false,
      ),
      'commentaryPaneWidth': _settings.getValue<double>(
        keyCommentaryPaneWidth,
        defaultValue: LayoutConstraints.commentaryPaneDefaultWidth,
      ),
      'calendarType': _settings.getValue<String>(
        keyCalendarType,
        defaultValue: 'combined',
      ),
      'calendarDayTransition': _settings.getValue<String>(
        keyCalendarDayTransition,
        defaultValue: 'sunset',
      ),
      'calendarTwelveHourClock': _settings.getValue<bool>(
        keyCalendarTwelveHourClock,
        defaultValue: false,
      ),
      'selectedCity': _settings.getValue<String>(
        keySelectedCity,
        defaultValue: 'ירושלים',
      ),
      'calendarGoogleOutbox': _settings.getValue<String>(
        keyCalendarGoogleOutbox,
        defaultValue: '{}',
      ),
      'calendarEvents': _settings.getValue<String>(
        keyCalendarEvents,
        defaultValue: '[]',
      ),
      'copyWithHeaders': _settings.getValue<String>(
        keyCopyWithHeaders,
        defaultValue: 'none',
      ),
      'copyHeaderFormat': _settings.getValue<String>(
        keyCopyHeaderFormat,
        defaultValue: 'same_line_after_brackets',
      ),
      'bookSortOrder': BookSortOrder.fromName(
        _settings.getValue<String>(keyBookSortOrder, defaultValue: 'catalog'),
      ),
      'libraryViewMode': _settings.getValue<String>(
        keyLibraryViewMode,
        defaultValue: 'grid',
      ),
      'libraryShowPreview': _settings.getValue<bool>(
        keyLibraryShowPreview,
        defaultValue: true,
      ),
      // null: המשתמש לא בחר בחלון נמוך (SettingsState.libraryShowPreviewFor).
      'libraryShowPreviewShortWindow': _settings.getValue<bool?>(
        keyLibraryShowPreviewShortWindow,
        defaultValue: null,
      ),
      'searchShowPreview': _settings.getValue<bool>(
        keySearchShowPreview,
        defaultValue: true,
      ),
      'shortcuts': readShortcuts(),
      'enablePerBookSettings': _settings.getValue<bool>(
        keyEnablePerBookSettings,
        defaultValue: false,
      ),
      'pdfBookViewByDefault': _settings.getValue<bool>(
        keyPdfBookViewByDefault,
        defaultValue: false,
      ),
      'isOfflineMode': _settings.getValue<bool>(
        keyOfflineMode,
        defaultValue: false,
      ),
      'downloadsWifiOnly': _settings.getValue<bool>(
        keyDownloadsWifiOnly,
        defaultValue: false,
      ),
      'softwareAndBookUpdatesEnabled': _settings.getValue<bool>(
        keySoftwareAndBookUpdatesEnabled,
        defaultValue: true,
      ),
      'personalNotesCollapsedByDefault': _settings.getValue<bool>(
        keyPersonalNotesCollapsedByDefault,
        defaultValue: true,
      ),
      // null: המשתמש לא בחר, והצפיפות לפי גודל החלון
      // (SettingsState.compactMenuModeFor).
      'compactMenuMode': _settings.getValue<bool?>(
        keyCompactMenuMode,
        defaultValue: null,
      ),
      'fullscreenAutoHideToolbar': _settings.getValue<bool>(
        keyFullscreenAutoHideToolbar,
        defaultValue: true,
      ),
      'autoSync': _settings.getValue<bool>(keyAutoSync, defaultValue: true),
      'updateCheckFrequency': _settings.getValue<String>(
        keyUpdateCheckFrequency,
        defaultValue: '',
      ),
      'backupPath': _settings.getValue<String>(keyBackupPath, defaultValue: ''),
      'autoBackupFrequency': _settings.getValue<String>(
        keyAutoBackupFrequency,
        defaultValue: 'weekly',
      ),
      'backupRetentionProfile': _settings.getValue<String>(
        keyBackupRetentionProfile,
        defaultValue: '',
      ),
      'libraryPath': _settings.getValue<String>(
        keyLibraryPath,
        defaultValue: '',
      ),
      'hebrewBooksPath': _settings.getValue<String>(
        keyHebrewBooksPath,
        defaultValue: '',
      ),
      'splitedView': _settings.getValue<bool>(
        keySplitedView,
        defaultValue: true,
      ),
      'backupSections': <String, bool>{
        for (final key in backupSectionKeys)
          key: _settings.getValue<bool>(key, defaultValue: true),
      },
      'openBooksInNewTab': _settings.getValue<bool>(
        keyOpenBooksInNewTab,
        defaultValue: false,
      ),
      'unusedExtensionsNotice': _settings.getValue<bool>(
        keyUnusedExtensionsNotice,
        defaultValue: true,
      ),
      'readingTabsPlacement': _settings.getValue<String>(
        keyReadingTabsPlacement,
        defaultValue: readingTabsPlacementTop,
      ),
      'readingTabsColumnWidth': _settings.getValue<double>(
        keyReadingTabsColumnWidth,
        defaultValue: defaultReadingTabsColumnWidth,
      ),
      'readingTabsColumnCollapsed': _settings.getValue<bool>(
        keyReadingTabsColumnCollapsed,
        defaultValue: false,
      ),
      'mergeUserBooksIntoLibrary': _settings.getValue<bool>(
        keyMergeUserBooksIntoLibrary,
        defaultValue: false,
      ),
      'hiddenBuiltInToolIds': _parseToolIdSet(
        _settings.getValue<String>(
          keyHiddenBuiltInToolIds,
          defaultValue: '',
        ),
      ),
      'builtInToolsPinnedToNavRail': _parseToolIdSet(
        _settings.getValue<String>(
          keyBuiltInToolsPinnedToNavRail,
          defaultValue: '',
        ),
      ),
      'builtInToolsOrder': _parseToolIdList(
        _settings.getValue<String>(
          keyBuiltInToolsOrder,
          defaultValue: '',
        ),
      ),

      // Protected Mode
      'protectedModeEnabled': _settings.getValue<bool>(
        keyProtectedModeEnabled,
        defaultValue: false,
      ),

      // Calendar Notification Settings
      'calendarNotificationsEnabled': _settings.getValue<bool>(
        keyCalendarNotificationsEnabled,
        defaultValue: true,
      ),
      'calendarNotificationTime': _settings.getValue<int>(
        keyCalendarNotificationTime,
        defaultValue: 60,
      ),
      'calendarNotificationSound': _settings.getValue<bool>(
        keyCalendarNotificationSound,
        defaultValue: true,
      ),

      // Calendar per-time (zman) alerts
      'calendarZmanAlerts': _settings.getValue<String>(
        keyCalendarZmanAlerts,
        defaultValue: '{}',
      ),

      // Enabled zmanim ids (JSON array). '' = use registry defaults.
      'calendarEnabledZmanim': _settings.getValue<String>(
        keyCalendarEnabledZmanim,
        defaultValue: '',
      ),

      // Google Calendar integration
      'googleCalendarEnabled': _settings.getValue<bool>(
        keyGoogleCalendarEnabled,
        defaultValue: false,
      ),
      'googleCalendarSelectedIds': _settings.getValue<String>(
        keyGoogleCalendarSelectedIds,
        defaultValue: 'primary',
      ),
      'googleCalendarCredentialsJson': _settings.getValue<String>(
        keyGoogleCalendarCredentialsJson,
        defaultValue: '',
      ),
      'googleCalendarSyncPastDays': _settings.getValue<int>(
        keyGoogleCalendarSyncPastDays,
        defaultValue: 60,
      ),
      'googleCalendarSyncFutureDays': _settings.getValue<int>(
        keyGoogleCalendarSyncFutureDays,
        defaultValue: 365,
      ),
      'googleCalendarLastSync': _settings.getValue<int>(
        keyGoogleCalendarLastSync,
        defaultValue: 0,
      ),

      // מנויים ליומנים חיצוניים (ICS)
      'calendarIcsSubscriptions': _settings.getValue<String>(
        keyCalendarIcsSubscriptions,
        defaultValue: '[]',
      ),

      // שפת מסך ההגדרות בלבד. משתמש קיים שאין לו את המפתח מקבל זיהוי אוטומטי.
      'settingsLanguageCode': _settings.getValue<String>(
        keySettingsLanguage,
        defaultValue: kDefaultSettingsLanguageCode,
      ),
    };
  }

  Future<void> updateSettingsLanguageCode(String value) async {
    await _settings.setValue(keySettingsLanguage, value);
  }

  Future<void> updateDarkMode(bool value) async {
    await _settings.setValue(keyDarkMode, value);
  }

  Future<void> updateFollowSystemTheme(bool value) async {
    await _settings.setValue(keyFollowSystemTheme, value);
  }

  Future<void> updateSeedColor(Color value) async {
    await _settings.setValue(keySwatchColor, value.toARGB32());
  }

  Future<void> updateDarkSeedColor(Color value) async {
    await _settings.setValue(keyDarkSwatchColor, value.toARGB32());
  }

  Future<void> updateTextMaxWidth(double value) async {
    await _settings.setValue(keyTextColumnWidth, value);
  }

  Future<void> updateFontSize(double value) async {
    await _settings.setValue(keyFontSize, value);
  }

  Future<void> updateFontFamily(String value) async {
    await _settings.setValue(keyFontFamily, value);
  }

  Future<void> updateCommentatorsFontFamily(String value) async {
    await _settings.setValue(keyCommentatorsFontFamily, value);
  }

  Future<void> updateFontBold(bool value) async {
    await _settings.setValue(keyFontBold, value);
  }

  Future<void> updateCommentatorsFontBold(bool value) async {
    await _settings.setValue(keyCommentatorsFontBold, value);
  }

  Future<void> updateCommentatorsFontSize(double value) async {
    await _settings.setValue(keyCommentatorsFontSize, value);
  }

  Future<void> updateSearchResultsFontSize(double value) async {
    await _settings.setValue(keySearchResultsFontSize, value);
  }

  Future<void> updateLineHeight(double value) async {
    await _settings.setValue(keyLineHeight, value);
  }

  Future<void> updateShowOtzarHachochma(bool value) async {
    await _settings.setValue(keyShowOtzarHachochma, value);
  }

  Future<void> updateShowHebrewBooks(bool value) async {
    await _settings.setValue(keyShowHebrewBooks, value);
  }

  Future<void> updateShowLocalHebrewBooks(bool value) async {
    await _settings.setValue(keyShowLocalHebrewBooks, value);
  }

  Future<void> updateShowExternalBooks(bool value) async {
    await _settings.setValue(keyShowExternalBooks, value);
  }

  Future<void> updateIndexingResourceMode(IndexingResourceMode mode) =>
      _settings.setValue(keyIndexingResourceMode, mode.name);

  Future<void> updateIndexPdfBooks(bool value) =>
      _settings.setValue(keyIndexPdfBooks, value);

  Future<void> updateIndexUpdateMode(IndexUpdateMode mode) async {
    await _settings.setValue(keyAutoUpdateIndex, mode.isAutomatic);
    await _settings.setValue(keyIndexUpdateMode, mode.storageValue);
  }

  /// טוען את מדיניות תצוגת הטקסט; בהיעדרה נבנית מהמפתחות הישנים (מיגרציה
  /// שקטה — נשמרת בכתיבה הראשונה דרך [updateTextDisplayPolicy]).
  TextDisplayPolicy loadTextDisplayPolicy() {
    final raw = _settings.getValue<String>(
      keyTextDisplayPolicy,
      defaultValue: '',
    );
    if (raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          return TextDisplayPolicy.fromJson(
            Map<String, dynamic>.from(decoded),
          );
        }
      } catch (_) {
        // JSON פגום — נופלים למפתחות הישנים.
      }
    }
    return TextDisplayPolicy.fromLegacy(
      defaultRemoveNikud: _settings.getValue<bool>(
        keyDefaultNikud,
        defaultValue: false,
      ),
      removeNikudFromTanach: _settings.getValue<bool>(
        keyRemoveNikudFromTanach,
        defaultValue: false,
      ),
      defaultRemovePunctuation: _settings.getValue<bool>(
        keyDefaultRemovePunctuation,
        defaultValue: false,
      ),
      showTeamim: _settings.getValue<bool>(keyShowTeamim, defaultValue: true),
      replaceHolyNames: _settings.getValue<bool>(
        keyReplaceHolyNames,
        defaultValue: true,
      ),
      holyNameStyle: HolyNameStyle.fromStorage(
        _settings.getValue<String>(keyHolyNameStyle, defaultValue: 'kuf'),
      ),
    );
  }

  Future<void> updateTextDisplayPolicy(TextDisplayPolicy policy) async {
    await _settings.setValue(
      keyTextDisplayPolicy,
      jsonEncode(policy.toJson()),
    );
  }

  Future<void> updateDefaultContinuousReadingMode(bool value) async {
    await _settings.setValue(keyContinuousReadingMode, value);
  }

  Future<void> updateDefaultSidebarOpen(bool value) async {
    await _settings.setValue(keyDefaultSidebarOpen, value);
  }

  Future<void> updateDefaultCommentaryOpen(bool value) async {
    await _settings.setValue(keyDefaultCommentaryOpen, value);
  }

  Future<void> updateSidebarWidth(double value) async {
    await _settings.setValue(keySidebarWidth, value);
  }

  Future<void> updateFacetFilteringWidth(double value) async {
    await _settings.setValue(keyFacetFilteringWidth, value);
  }

  Future<void> updateExternalResultsFirst(bool value) async {
    await _settings.setValue(keyExternalResultsFirst, value);
  }

  Future<void> updateCommentaryPaneWidth(double value) async {
    await _settings.setValue(keyCommentaryPaneWidth, value);
  }

  Future<void> updateCalendarType(String value) async {
    await _settings.setValue(keyCalendarType, value);
  }

  Future<void> updateCalendarDayTransition(String value) async {
    await _settings.setValue(keyCalendarDayTransition, value);
  }

  Future<void> updateCalendarTwelveHourClock(bool value) async {
    await _settings.setValue(keyCalendarTwelveHourClock, value);
  }

  Future<void> updateSelectedCity(String value) async {
    await _settings.setValue(keySelectedCity, value);
  }

  Future<void> updateCalendarGoogleOutbox(String value) =>
      _settings.setValue(keyCalendarGoogleOutbox, value);

  Future<void> updateCalendarEvents(String eventsJson) async {
    await _settings.setValue(keyCalendarEvents, eventsJson);
  }

  Future<void> updateCopyWithHeaders(String value) async {
    await _settings.setValue(keyCopyWithHeaders, value);
  }

  Future<void> updateCopyHeaderFormat(String value) async {
    await _settings.setValue(keyCopyHeaderFormat, value);
  }

  Future<void> updateIsFullscreen(bool value) async {
    await _settings.setValue(keyIsFullscreen, value);
  }

  Future<void> updateBookSortOrder(BookSortOrder value) async {
    await _settings.setValue(keyBookSortOrder, value.name);
  }

  Future<void> updateLibraryViewMode(String value) async {
    await _settings.setValue(keyLibraryViewMode, value);
  }

  Future<void> updateLibraryShowPreview(bool value) async {
    await _settings.setValue(keyLibraryShowPreview, value);
  }

  Future<void> updateLibraryShowPreviewShortWindow(bool value) async {
    await _settings.setValue(keyLibraryShowPreviewShortWindow, value);
  }

  Future<void> updateSearchShowPreview(bool value) async {
    await _settings.setValue(keySearchShowPreview, value);
  }

  Future<void> updateEnablePerBookSettings(bool value) async {
    await _settings.setValue(keyEnablePerBookSettings, value);
  }

  Future<void> updatePdfBookViewByDefault(bool value) async {
    await _settings.setValue(keyPdfBookViewByDefault, value);
  }

  Future<void> updateDownloadsWifiOnly(bool value) async {
    await _settings.setValue(keyDownloadsWifiOnly, value);
  }

  Future<void> updateOfflineMode(bool value) async {
    await _settings.setValue(keyOfflineMode, value);
  }

  Future<void> updateSoftwareAndBookUpdatesEnabled(bool value) async {
    await _settings.setValue(keySoftwareAndBookUpdatesEnabled, value);
  }

  Future<void> updatePersonalNotesCollapsedByDefault(bool value) async {
    await _settings.setValue(keyPersonalNotesCollapsedByDefault, value);
  }

  Future<void> updateAutoSync(bool value) async {
    await _settings.setValue(keyAutoSync, value);
  }

  Future<void> updateUpdateCheckFrequency(String value) async {
    await _settings.setValue(keyUpdateCheckFrequency, value);
  }

  Future<void> updateBackupPath(String value) async {
    await _settings.setValue(keyBackupPath, value);
  }

  Future<void> updateAutoBackupFrequency(String value) async {
    await _settings.setValue(keyAutoBackupFrequency, value);
  }

  Future<void> updateBackupRetentionProfile(String value) async {
    await _settings.setValue(keyBackupRetentionProfile, value);
  }

  Future<void> updateBackupSection(String key, bool include) async {
    assert(backupSectionKeys.contains(key), key);
    await _settings.setValue(key, include);
  }

  Future<void> updateSplitedView(bool value) async {
    await _settings.setValue(keySplitedView, value);
  }

  /// null ("אוטומטי") מוחק את המפתח: בלי מפתח הצפיפות לפי גודל החלון.
  Future<void> updateCompactMenuMode(bool? value) async {
    if (value == null) {
      await _settings.remove(keyCompactMenuMode);
    } else {
      await _settings.setValue(keyCompactMenuMode, value);
    }
  }

  Future<void> updateFullscreenAutoHideToolbar(bool value) async {
    await _settings.setValue(keyFullscreenAutoHideToolbar, value);
  }

  Future<void> updateOpenBooksInNewTab(bool value) async {
    await _settings.setValue(keyOpenBooksInNewTab, value);
  }

  Future<void> updateUnusedExtensionsNotice(bool value) async {
    await _settings.setValue(keyUnusedExtensionsNotice, value);
  }

  Future<void> updateReadingTabsPlacement(String value) async {
    await _settings.setValue(keyReadingTabsPlacement, value);
  }

  Future<void> updateReadingTabsColumnWidth(double value) async {
    await _settings.setValue(keyReadingTabsColumnWidth, value);
  }

  Future<void> updateReadingTabsColumnCollapsed(bool value) async {
    await _settings.setValue(keyReadingTabsColumnCollapsed, value);
  }

  Future<void> updateMergeUserBooksIntoLibrary(bool value) async {
    await _settings.setValue(keyMergeUserBooksIntoLibrary, value);
  }

  Future<void> updateHiddenBuiltInToolIds(Set<String> value) async {
    await _settings.setValue(
      keyHiddenBuiltInToolIds,
      _serializeToolIdSet(value),
    );
  }

  Future<void> updateBuiltInToolsPinnedToNavRail(Set<String> value) async {
    await _settings.setValue(
      keyBuiltInToolsPinnedToNavRail,
      _serializeToolIdSet(value),
    );
  }

  Future<void> updateBuiltInToolsOrder(List<String> value) async {
    await _settings.setValue(keyBuiltInToolsOrder, value.join(','));
  }

  /// פירוק רשימת מזהי כלים מ-CSV. מתעלם מערכים ריקים ומ-whitespace.
  static Set<String> _parseToolIdSet(String raw) {
    if (raw.isEmpty) return <String>{};
    return raw
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet();
  }

  /// פירוק סדר מזהי כלים מ-CSV, תוך שמירת הסדר וללא כפילויות.
  static List<String> _parseToolIdList(String raw) {
    if (raw.isEmpty) return const <String>[];
    final seen = <String>{};
    return [
      for (final id in raw.split(','))
        if (id.trim().isNotEmpty && seen.add(id.trim())) id.trim(),
    ];
  }

  /// סדרת מזהי כלים ל-CSV. ממוין דטרמיניסטית.
  static String _serializeToolIdSet(Set<String> value) {
    final list = value.toList()..sort();
    return list.join(',');
  }

  // Protected Mode
  Future<void> updateProtectedModeEnabled(bool value) async {
    await _settings.setValue(keyProtectedModeEnabled, value);
  }

  Future<void> updateProtectedModePassword(String password) async {
    final hash = _hashPassword(password);
    await _settings.setValue(keyProtectedModePasswordHash, hash);
  }

  bool verifyProtectedModePassword(String password) {
    final storedHash = _settings.getValue<String>(
      keyProtectedModePasswordHash,
      defaultValue: '',
    );

    if (storedHash.isEmpty) {
      return false;
    }

    final inputHash = _hashPassword(password);
    return inputHash == storedHash;
  }

  bool hasProtectedModePassword() {
    final hash = _settings.getValue<String>(
      keyProtectedModePasswordHash,
      defaultValue: '',
    );
    return hash.isNotEmpty;
  }

  Future<void> clearProtectedModePassword() async {
    await _settings.remove(keyProtectedModePasswordHash);
  }

  String _hashPassword(String password) {
    final bytes = utf8.encode(password);
    final hash = sha256.convert(bytes);
    return hash.toString();
  }

  // Calendar Notification Settings
  Future<void> updateCalendarNotificationsEnabled(bool value) async {
    await _settings.setValue(keyCalendarNotificationsEnabled, value);
  }

  Future<void> updateCalendarNotificationTime(int value) async {
    await _settings.setValue(keyCalendarNotificationTime, value);
  }

  Future<void> updateCalendarNotificationSound(bool value) async {
    await _settings.setValue(keyCalendarNotificationSound, value);
  }

  Future<void> updateCalendarZmanAlertsJson(String json) async {
    await _settings.setValue(keyCalendarZmanAlerts, json);
  }

  Future<void> updateCalendarEnabledZmanim(String json) async {
    await _settings.setValue(keyCalendarEnabledZmanim, json);
  }

  String getCalendarEventNotificationIdsJson() {
    return _settings.getValue<String>(
      keyCalendarEventNotificationIds,
      defaultValue: '[]',
    );
  }

  Future<void> updateCalendarEventNotificationIdsJson(String json) async {
    await _settings.setValue(keyCalendarEventNotificationIds, json);
  }

  bool getCalendarEventDuplicatesCleaned() => _settings.getValue<bool>(
    keyCalendarEventDuplicatesCleaned,
    defaultValue: false,
  );

  Future<void> markCalendarEventDuplicatesCleaned() =>
      _settings.setValue(keyCalendarEventDuplicatesCleaned, true);

  // Google Calendar integration
  String getGoogleCalendarCredentialsJson() {
    return _settings.getValue<String>(
      keyGoogleCalendarCredentialsJson,
      defaultValue: '',
    );
  }

  Future<void> updateGoogleCalendarEnabled(bool value) async {
    await _settings.setValue(keyGoogleCalendarEnabled, value);
  }

  Future<void> updateGoogleCalendarSelectedIds(List<String> value) async {
    await _settings.setValue(keyGoogleCalendarSelectedIds, value.join(','));
  }

  Future<void> updateGoogleCalendarCredentialsJson(String value) async {
    await _settings.setValue(keyGoogleCalendarCredentialsJson, value);
  }

  Future<void> updateGoogleCalendarSyncPastDays(int value) async {
    await _settings.setValue(keyGoogleCalendarSyncPastDays, value);
  }

  Future<void> updateGoogleCalendarSyncFutureDays(int value) async {
    await _settings.setValue(keyGoogleCalendarSyncFutureDays, value);
  }

  Future<void> updateGoogleCalendarLastSync(int value) async {
    await _settings.setValue(keyGoogleCalendarLastSync, value);
  }

  Future<void> updateCalendarIcsSubscriptions(String value) async {
    await _settings.setValue(keyCalendarIcsSubscriptions, value);
  }

  Future<Map<String, String>> getShortcuts() async => readShortcuts();

  Map<String, String> readShortcuts() {
    // Start with the default shortcuts
    final shortcuts = Map<String, String>.from(
      ShortcutValidator.defaultShortcuts,
    );

    // Load the central 'shortcuts' map which contains overrides
    final savedShortcutsRaw = _settings.getValue<Map<dynamic, dynamic>>(
      'shortcuts',
      defaultValue: <dynamic, dynamic>{},
    );
    final savedShortcutsMap = Map<String, dynamic>.from(savedShortcutsRaw);
    shortcuts.addAll(savedShortcutsMap.cast<String, String>());

    // Load individual shortcut keys, which take the highest precedence
    // This is important for custom shortcuts set via the dialog
    for (final key in ShortcutValidator.shortcutKeys) {
      final value = _settings.getValue<String?>(key, defaultValue: null);
      if (value != null) {
        shortcuts[key] = value;
      }
    }

    for (final entry in ShortcutValidator.legacyShortcutAliases.entries) {
      final canonicalKey = entry.key;
      final hasCanonicalOverride =
          shortcuts[canonicalKey] !=
          ShortcutValidator.defaultShortcuts[canonicalKey];
      if (hasCanonicalOverride) continue;

      for (final legacyKey in entry.value) {
        final legacyValue = _settings.getValue<String?>(
          legacyKey,
          defaultValue: savedShortcutsMap[legacyKey] as String?,
        );
        if (legacyValue != null && legacyValue.isNotEmpty) {
          shortcuts[canonicalKey] = legacyValue;
          break;
        }
      }
    }

    return Map<String, String>.unmodifiable(shortcuts);
  }

  /// מוחק קיצורים שמורים שלעולם לא ייתפסו, כך שהפעולה חוזרת לקיצור ברירת
  /// המחדל שעובד: מקש שאינו מוכר (`ctrl+shift+כ` שהוקלט בפריסה לא-לטינית
  /// לפני שההקלטה נורמלה), וב-Mac גם מקש שתפריט המערכת בולע.
  Future<void> removeUnrecognizedShortcuts() async {
    final storedRaw = _settings.getValue<Map<dynamic, dynamic>>(
      'shortcuts',
      defaultValue: <dynamic, dynamic>{},
    );
    final stored = Map<String, dynamic>.from(storedRaw).cast<String, String>();

    final keysToCheck = <String>{
      ...ShortcutValidator.shortcutKeys,
      ...ShortcutValidator.legacyShortcutAliases.values.expand((keys) => keys),
      ...stored.keys,
    };

    for (final key in keysToCheck) {
      final value = _settings.getValue<String?>(key, defaultValue: null);
      if (value != null && !_isUsableShortcut(value)) {
        await _settings.remove(key);
      }
    }

    final cleaned = Map<String, String>.from(stored)
      ..removeWhere((_, value) => !_isUsableShortcut(value));
    if (cleaned.length != stored.length) {
      await _settings.setValue('shortcuts', cleaned);
    }
  }

  bool _isUsableShortcut(String value) {
    if (!ShortcutHelper.isRecognized(value)) return false;
    if (!ShortcutHelper.usesMacModifiers) return true;
    final normalized = ShortcutHelper.normalizeShortcut(value) ?? '';
    return !ShortcutValidator.macReservedShortcuts.contains(normalized);
  }

  Future<void> resetShortcuts() async {
    // Remove all individual shortcut settings
    for (final key in ShortcutValidator.shortcutKeys) {
      await _settings.remove(key);
    }
    for (final legacyKeys in ShortcutValidator.legacyShortcutAliases.values) {
      for (final legacyKey in legacyKeys) {
        await _settings.remove(legacyKey);
      }
    }
    // Set the main shortcuts map back to the default values
    await _settings.setValue('shortcuts', ShortcutValidator.defaultShortcuts);
  }

  Future<void> updateShortcut(String key, String value) async {
    final canonicalKey = ShortcutValidator.canonicalSettingKey(key);

    // Update the individual setting key for the UI
    await _settings.setValue(canonicalKey, value);
    for (final legacyKey in ShortcutValidator.legacyKeysFor(canonicalKey)) {
      await _settings.remove(legacyKey);
    }

    // Update the central shortcuts map for the application logic
    final storedShortcutsRaw = _settings.getValue<Map<dynamic, dynamic>>(
      'shortcuts',
      defaultValue: <dynamic, dynamic>{},
    );
    final storedShortcuts = Map<String, dynamic>.from(storedShortcutsRaw);
    final updatedShortcuts = Map<String, String>.from(
      storedShortcuts.cast<String, String>(),
    );
    updatedShortcuts[canonicalKey] = value;
    for (final legacyKey in ShortcutValidator.legacyKeysFor(canonicalKey)) {
      updatedShortcuts.remove(legacyKey);
    }
    await _settings.setValue('shortcuts', updatedShortcuts);
  }

  /// Initialize default settings to disk if this is the first app launch
  Future<void> _initializeDefaultsIfNeeded() async {
    if (!_settings.getValue<bool>(
      'settings_initialized',
      defaultValue: false,
    )) {
      await _writeDefaultsToStorage();
    }
  }

  /// גודל התוצאות נפרד מגודל הספר מאז #2826. משתמש קיים מקבל פעם אחת את
  /// גודל הספר שלו, כך שהתוצאות נשארות כמו שהיו עד שישנה אותן; משם והלאה
  /// הגדלת הספר כבר לא מגדילה אותן.
  Future<void> _migrateSearchResultsFontSize() async {
    final saved = _settings.getValue<double?>(
      keySearchResultsFontSize,
      defaultValue: null,
    );
    if (saved != null) return;
    await _settings.setValue(
      keySearchResultsFontSize,
      _settings.getValue<double>(
        keyFontSize,
        defaultValue: AppFonts.defaultReadingSize,
      ),
    );
  }

  /// הצמדת החלונית הוסרה; מי שהצמיד ממשיך לקבל אותה פתוחה בפתיחת ספר.
  Future<void> _migratePinSidebar() async {
    const legacyKey = 'key-pin-sidebar';
    final pinned = _settings.getValue<bool?>(legacyKey, defaultValue: null);
    if (pinned == null) return;
    if (pinned) await _settings.setValue(keyDefaultSidebarOpen, true);
    await _settings.remove(legacyKey);
  }

  /// [defaultTextColumnScreenFraction] מרוחב המסך, בתחום הסליידר;
  /// [defaultTextColumnWidth] כשאין מידע על המסך (למשל בלי binding).
  static double _screenDefaultTextColumnWidth() {
    final double screenWidth;
    try {
      final display =
          WidgetsBinding.instance.platformDispatcher.implicitView!.display;
      // מנוע Flutter בלינוקס מחזיר את מידות המסך הלוגיות של GTK.
      screenWidth = !kIsWeb && defaultTargetPlatform == TargetPlatform.linux
          ? display.size.width
          : display.size.width / display.devicePixelRatio;
    } catch (_) {
      return defaultTextColumnWidth;
    }
    if (!screenWidth.isFinite || screenWidth <= 0) {
      return defaultTextColumnWidth;
    }
    return (screenWidth * defaultTextColumnScreenFraction).clamp(
      textColumnMinCm * textColumnPxPerCm,
      textColumnMaxCm * textColumnPxPerCm,
    );
  }

  /// Write all default settings to persistent storage
  Future<void> _writeDefaultsToStorage() async {
    await _settings.setValue(keyDarkMode, false);
    await _settings.setValue(
      keySwatchColor,
      AppSeedColors.defaultLight.toARGB32(),
    );
    await _settings.setValue(
      keyDarkSwatchColor,
      AppSeedColors.defaultDark.toARGB32(),
    );
    if (_settings.getValue<double?>(keyTextColumnWidth, defaultValue: null) ==
        null) {
      await _settings.setValue(
        keyTextColumnWidth,
        _screenDefaultTextColumnWidth(),
      );
    }
    await _settings.setValue(keyFontSize, AppFonts.defaultReadingSize);
    await _settings.setValue(keyFontFamily, AppFonts.defaultFont);
    await _settings.setValue(
      keyCommentatorsFontFamily,
      AppFonts.defaultCommentatorsFont,
    );
    await _settings.setValue(keyFontBold, false);
    await _settings.setValue(keyCommentatorsFontBold, false);
    await _settings.setValue(keyCommentatorsFontSize, 22.0);
    await _settings.setValue(
      keySearchResultsFontSize,
      AppFonts.defaultReadingSize,
    );
    await _settings.setValue(keyLineHeight, 1.5);
    await _settings.setValue(keyShowOtzarHachochma, false);
    await _settings.setValue(keyShowHebrewBooks, false);
    await _settings.setValue(keyShowLocalHebrewBooks, true);
    await _settings.setValue(keyShowExternalBooks, false);
    await updateTextDisplayPolicy(TextDisplayPolicy.empty);
    await updateIndexUpdateMode(IndexUpdateMode.all);
    await updateIndexingResourceMode(IndexingResourceMode.automatic);
    await updateIndexPdfBooks(true);
    await _settings.setValue(keyContinuousReadingMode, false);
    await _settings.setValue(keyOpenBooksInNewTab, false);
    await _settings.setValue(keyUnusedExtensionsNotice, true);
    await _settings.setValue(keyDefaultSidebarOpen, false);
    await _settings.setValue(keyDefaultCommentaryOpen, false);
    await _settings.setValue(keySidebarWidth, 300.0);
    await _settings.setValue(keyFacetFilteringWidth, 235.0);
    await _settings.setValue(keyExternalResultsFirst, false);
    await _settings.setValue(
      keyCommentaryPaneWidth,
      LayoutConstraints.commentaryPaneDefaultWidth,
    );

    await _settings.setValue(keyCalendarType, 'combined');
    await _settings.setValue(keyCalendarDayTransition, 'sunset');
    await _settings.setValue(keyCalendarTwelveHourClock, false);
    await _settings.setValue(keySelectedCity, 'ירושלים');
    await _settings.setValue(keyCalendarEvents, '[]');
    await _settings.setValue(keyCalendarGoogleOutbox, '{}');
    await _settings.setValue(keyCopyWithHeaders, 'none');
    await _settings.setValue(keyCopyHeaderFormat, 'same_line_after_brackets');
    await _settings.setValue(keyIsFullscreen, false);
    await _settings.setValue(keyLibraryViewMode, 'grid');
    await _settings.setValue(keyBookSortOrder, BookSortOrder.catalog.name);
    await _settings.setValue(keyLibraryShowPreview, true);
    await _settings.setValue(keySearchShowPreview, true);
    await _settings.setValue(keyEnablePerBookSettings, false);
    await _settings.setValue(keyPdfBookViewByDefault, false);
    await _settings.setValue(keySoftwareAndBookUpdatesEnabled, true);
    await _settings.setValue(keyErrorReportSenderEmail, '');
    await _settings.setValue(keyQueueErrorReportsWhenOffline, true);
    await _settings.setValue(keyAppCrashReportMode, 'ask');
    await _settings.setValue(keyPersonalNotesCollapsedByDefault, true);

    // Calendar Notification Settings
    await _settings.setValue(keyCalendarNotificationsEnabled, true);
    await _settings.setValue(keyCalendarNotificationTime, 60);
    await _settings.setValue(keyCalendarNotificationSound, true);

    // Calendar per-time (zman) alerts
    await _settings.setValue(keyCalendarZmanAlerts, '{}');

    // Internal tracking of scheduled calendar event notification IDs
    await _settings.setValue(keyCalendarEventNotificationIds, '[]');

    // Google Calendar integration defaults
    await _settings.setValue(keyGoogleCalendarEnabled, false);
    await _settings.setValue(keyGoogleCalendarSelectedIds, 'primary');
    await _settings.setValue(keyGoogleCalendarCredentialsJson, '');
    await _settings.setValue(keyGoogleCalendarSyncPastDays, 60);
    await _settings.setValue(keyGoogleCalendarSyncFutureDays, 365);
    await _settings.setValue(keyGoogleCalendarLastSync, 0);

    // מנויים ליומנים חיצוניים (ICS)
    await _settings.setValue(keyCalendarIcsSubscriptions, '[]');

    // Protected Mode defaults
    await _settings.setValue(keyProtectedModeEnabled, false);

    // מיזוג תיקיות מותאמות אישית לעץ הספרייה — ברירת מחדל כבוי
    await _settings.setValue(keyMergeUserBooksIntoLibrary, false);

    await _settings.setValue('settings_initialized', true);
  }
}
