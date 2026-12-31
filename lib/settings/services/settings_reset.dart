import 'package:otzaria/core/info/app_install_timeline.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/find_ref/find_ref_preference_store.dart';
import 'package:otzaria/find_ref/find_ref_recent_store.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/library_update/services/startup_recovery_check.dart';
import 'package:otzaria/personal_notes/services/personal_note_draft_service.dart';
import 'package:otzaria/search/saved_alternatives_store.dart';
import 'package:otzaria/search/search_scope_preferences.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/backup_service.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_registry.dart';
import 'package:otzaria/tools/tikkun_korim/settings/tikkun_settings.dart';
import 'package:otzaria/utils/file/file_picker_directory_history.dart';

/// "איפוס הגדרות": מחזיר העדפות לברירת המחדל, ומשאיר את מה שאינו העדפה אף
/// שהוא נשמר באותו קובץ. מפתח שאינו ב-[keptKeys] או ב-[keptKeyPrefixes] נמחק.
abstract final class SettingsReset {
  /// מפתח מכאן שמקבל ברירת מחדל ב-`_writeDefaultsToStorage` חייב להיכתב שם
  /// ב-`_writeDefaultIfAbsent`; אחרת הטעינה שאחרי האיפוס דורסת אותו.
  static const Set<String> keptKeys = {
    // לוח השנה: האירועים, ההתראות שנקבעו לזמנים והעיר שלפיה הן מחושבות.
    SettingsRepository.keyCalendarEvents,
    SettingsRepository.keyCalendarGoogleOutbox,
    SettingsRepository.keyCalendarIcsSubscriptions,
    SettingsRepository.keyCalendarZmanAlerts,
    SettingsRepository.keySelectedCity,
    SettingsRepository.keyCalendarEventNotificationIds,
    SettingsRepository.keyCalendarEventDuplicatesCleaned,
    SettingsRepository.keyGoogleCalendarEnabled,
    SettingsRepository.keyGoogleCalendarSelectedIds,
    SettingsRepository.keyGoogleCalendarCredentialsJson,
    SettingsRepository.keyGoogleCalendarSyncPastDays,
    SettingsRepository.keyGoogleCalendarSyncFutureDays,
    SettingsRepository.keyGoogleCalendarLastSync,

    // תיקון קוראים: הסימניות והמקום האחרון.
    TikkunSettingsKeys.bookmarks,
    TikkunSettingsKeys.navState,

    // תיקיות ומסדי ספרים שהמשתמש הוסיף, ומצב הטיפול בהם.
    SettingsRepository.keyCustomFolders,
    SettingsRepository.keyMergeUserBooksIntoLibrary,
    SettingsRepository.keyAttachedLibraries,
    SettingsRepository.keyAttachedLibraryFolders,
    SettingsRepository.keyAttachedLibraryPortableMigration,
    SettingsRepository.keyAttachedLibraryPendingUpdates,
    SettingsRepository.keyDeclinedOfficialLibraries,
    SettingsRepository.keyPublishedOfficialLibraries,
    SettingsRepository.keyOfficialAdoptionAttempts,
    SettingsRepository.keyRejectedOfficialPackages,

    // ספרים וקטגוריות מוסתרים, וההתאמה שלהם לאינדקס.
    HiddenLibraryStore.bookKeysSetting,
    HiddenLibraryStore.categoryPathsSetting,
    HiddenLibraryStore.pendingIndexReconciliationSetting,
    HiddenLibraryStore.pendingVisibilityIndexSetting,

    // מיקומים בדיסק.
    SettingsRepository.keyLibraryPath,
    SettingsRepository.keyLibraryFolderName,
    SettingsRepository.keyAndroidLibraryRoot,
    SettingsRepository.keyDbEffectivePath,
    SettingsRepository.keyIndexPath,
    SettingsRepository.keyDatabasesPath,
    SettingsRepository.keyHebrewBooksPath,
    SettingsRepository.keyBackupPath,

    // מי שבחר לא להתחבר לאינטרנט לא יחובר בלי ידיעתו.
    SettingsRepository.keyOfflineMode,

    // חיפוש ואיתור: מה שהמשתמש שמר בשם, ומה שנלמד מהשימוש.
    SavedAlternativesStore.settingsKey,
    SearchScopePreferences.savedScopesKey,
    FindRefPreferenceStore.scoresKey,
    FindRefPreferenceStore.queriesKey,
    FindRefRecentStore.settingsKey,

    // תוספים: בלי הראשון, תוסף מצורף שהוסר היה מותקן שוב.
    SettingsRepository.keySeededBundledPlugins,
    SettingsRepository.keyPluginStoreTrust,
    SettingsRepository.keyPluginUsage,

    // נתוני החיפוש החכם שהורדו: איפוס הבחירה היה מוריד מודל אחר ברקע.
    SettingsRepository.keySemanticDataEnabled,
    SettingsRepository.keySemanticDownloadPaused,
    SettingsRepository.keySemanticModelChoice,
    SettingsRepository.keySemanticModelQuantization,
    SettingsRepository.keySemanticSkippedVectorsRelease,
    SettingsRepository.keySemanticLastVectorsUpdate,

    // רישום ההתקנה, תוצאת בדיקת הספרייה ומועד הגיבוי. בלי המועד, גיבוי
    // אוטומטי מיידי היה נעשה "הגיבוי האחרון" במקום זה שנוצר לפני האיפוס.
    AppInstallTimelineStore.keyInstalledAt,
    AppInstallTimelineStore.keyInstalledAtSource,
    AppInstallTimelineStore.keyUpdatedAt,
    AppInstallTimelineStore.keyPreviousVersion,
    AppInstallTimelineStore.keyTrackedVersion,
    StartupRecoveryCheck.prefKey,
    'key-last-auto-backup',
  };

  static const List<String> keptKeyPrefixes = [
    // "שמור וזכור".
    'sz:',
    PersonalNoteDraftService.keyPrefix,
    FilePickerDirectoryHistory.keyPrefix,
  ];

  static bool keeps(String key) =>
      keptKeys.contains(key) || keptKeyPrefixes.any(key.startsWith);

  /// גיבוי ידני של ההגדרות ו"שמור וזכור" לפני האיפוס. גיבוי חלקי הוא כישלון.
  static Future<void> createBackup() async {
    final result = await BackupService.createBackup(
      includeSettings: true,
      includeBookmarks: false,
      includeHistory: false,
      includeNotes: false,
      includeWorkspaces: false,
      includeShamorZachor: true,
      includePlugins: false,
    );
    if (result.skippedSections.isNotEmpty) {
      throw StateError('Partial backup: ${result.skippedSections.join(', ')}');
    }
  }

  /// מוחק רק את ההעדפות. ברירות המחדל נכתבות בטעינת ההגדרות הבאה.
  static Future<void> clearPreferences() async {
    await HiveCache.clearPreferences(keep: keeps);
    // הרשימה שבזיכרון שורדת טעינה מחדש, והשמירה הבאה הייתה מחזירה אותה.
    DynamicShortcutRegistry.instance.loadFromJson('');
  }
}
