import 'dart:io';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' show min;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:hive_ce/hive.dart';
import 'package:path/path.dart' as p;
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_availability.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/search/search_defaults.dart';
import 'package:logging/logging.dart';
import 'package:otzaria/app_report/services/app_report_service.dart';
import 'package:otzaria/attached_libraries/repository/attached_libraries_repository.dart';
import 'package:otzaria/settings/services/custom_folders/custom_folder.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/bookmarks/repository/bookmark_repository.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/find_ref/find_ref_preference_store.dart';
import 'package:otzaria/history/history_repository.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/settings/engine/settings_engine_exports.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/workspaces/workspace_repository.dart';
import 'package:otzaria/workspaces/workspace.dart';
import 'package:otzaria/marker/legacy/legacy_marker_import.dart'
    show LegacyMarkerData;
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_library_check.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/marker/services/marker_transfer.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/services/personal_note_draft_service.dart';
import 'package:otzaria/plugins/plugin_constants.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_group.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';
import 'package:otzaria/plugins/services/plugin_manifest_validator.dart';
import 'package:otzaria/plugins/services/plugin_user_folder_grants.dart';
import 'package:otzaria/plugins/services/plugin_report_service.dart';
import 'package:otzaria/plugins/services/plugin_trust_store.dart';
import 'package:otzaria/tools/built_in_tools_catalog.dart';
import 'package:otzaria/services/direct_error_report_service.dart';
import 'package:otzaria/services/sent_reports_counter.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;
import 'package:otzaria/core/user_state/pending_report_store.dart';
import 'package:otzaria/settings/services/backup/backup_import_merge.dart';
import 'package:otzaria/settings/services/backup/backup_maintenance.dart';
import 'package:otzaria/settings/services/backup/backup_report_format.dart';
import 'package:otzaria/settings/services/backup/backup_report_queue.dart';
import 'package:otzaria/settings/services/backup/backup_store.dart';
import 'package:otzaria/tour/models/live_tip.dart';
import 'package:otzaria/tour/models/tour_steps.dart';
import 'package:otzaria/utils/file/file_picker_directory_history.dart';

/// תוצאת [BackupService.restoreFromBackup].
typedef BackupRestoreResult = ({
  List<String> skippedSections,
  List<String> missingCustomFolders,
  bool hasLegacyPartialSettings,
  int notesWithoutAnchor,
  int restoredPlugins,
  bool userBooksNotReplaced,
  BackupImportCounts? added,
});

/// Status of the most recent backup and whether a new one is recommended.
class BackupStatus {
  final DateTime? lastBackupDate;
  final bool hasSignificantChanges;

  const BackupStatus({
    this.lastBackupDate,
    required this.hasSignificantChanges,
  });
}

/// Service for backing up and restoring app data
class BackupService {
  static final Logger _logger = Logger('BackupService');

  /// תקרת סך תוכן התוספים בגיבוי אחד. עם [BackupStore] הבייטים נכתבים כ-blob
  /// לדיסק ומוסרים מהזיכרון; בגיבוי ידני הם נכנסים כ-base64 (×1.33) למחרוזת
  /// JSON יחידה (UTF-16 בזיכרון) — ולכן התקרה שם נמוכה בהרבה.
  static const int maxPluginBytesWithStore = 500 * 1024 * 1024;
  static const int maxPluginBytesInline = 100 * 1024 * 1024;

  @visibleForTesting
  static int? debugMaxPluginBytesOverride;

  /// נקרא בתחילת [createBackup]. בדיקות מחזיקות בו את היצירה באמצע כדי
  /// לבדוק את הממשק בזמן שהיא רצה.
  @visibleForTesting
  static Future<void> Function()? debugBeforeCreateBackup;

  /// Get the backup directory path
  static Future<String> getBackupDirectory() async {
    final backupPath = await AppPaths.getBackupPath();
    final dir = Directory(backupPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return backupPath;
  }

  /// Create a backup with specified options.
  /// Returns the backup path and a list of sections that were skipped (e.g. when Hive box is not open).
  ///
  /// `oversizedPlugins` — תוספים שחורגים מתקרת הארכיון ולכן לא נכללו. זו החרגה
  /// קבועה ולא כשל: ניסיון חוזר לא ישנה אותה, ולכן היא לא נספרת ב-
  /// `skippedSections` (ראה [performAutoBackup]).
  ///
  /// [isAutoBackup] — גיבוי אוטומטי כפוף לרוטציה; גיבוי ידני מסומן בשם הקובץ
  /// (`_manual`) והרוטציה לא נוגעת בו לעולם.
  static Future<
    ({
      String path,
      List<String> skippedSections,
      List<String> oversizedPlugins,
    })
  >
  createBackup({
    required bool includeSettings,
    required bool includeBookmarks,
    required bool includeHistory,
    required bool includeNotes,
    required bool includeWorkspaces,
    required bool includeShamorZachor,
    required bool includePlugins,
    bool isAutoBackup = false,
  }) async {
    await debugBeforeCreateBackup?.call();
    final skippedSections = <String>[];
    final oversizedPlugins = <String>[];
    try {
      final timestamp = DateTime.now().toIso8601String().replaceAll(':', '-');
      final backupDir = await getBackupDirectory();
      final suffix = isAutoBackup ? '' : '_manual';
      final backupFileName = 'otzaria_backup_$timestamp$suffix.json';
      final backupPath = p.join(backupDir, backupFileName);
      // גיבוי ידני חייב להיות קובץ עצמאי שניתן להעתיק למחשב אחר — קבצי
      // התוספים מוטמעים בו כ-base64. גיבוי אוטומטי מפנה ל-blobs במחסן.
      final store = isAutoBackup ? BackupStore.forBackupDir(backupDir) : null;

      _logger.info('Creating backup at: $backupPath');
      _logger.info('Backup directory: $backupDir');

      final backupData = <String, dynamic>{
        'version': '2.0',
        'timestamp': timestamp,
        'origin': isAutoBackup ? 'auto' : 'manual',
        'includes': {
          'settings': includeSettings,
          'bookmarks': includeBookmarks,
          'history': includeHistory,
          'notes': includeNotes,
          'workspaces': includeWorkspaces,
          'shamorZachor': includeShamorZachor,
          'plugins': includePlugins,
        },
      };

      // Backup settings
      if (includeSettings) {
        backupData['settings'] = await _backupSettings(skippedSections);
        // חתימת מקור ההגדרות. גיבוי שנוצר לפני שהגיבוי סרק את ה-Box אסף
        // רשימת מפתחות מוצהרת בלבד, ואינו נושא את השדה — כך השחזור מזהה
        // אותו ומדווח למשתמש במקום להכריז "שוחזר בהצלחה" על קובץ חסר.
        backupData['settingsSource'] = skippedSections.contains('settings')
            ? 'declared-keys'
            : 'box';
        // קבוצות הכלים המובנים נשמרות לצד סדר הכלים שבהגדרות.
        try {
          final snapshot = await PluginSystemDatabase.instance
              .getPluginGroupsSnapshot();
          backupData['toolGroups'] = [
            for (final group in snapshot.groups)
              if (group.isToolsSection) group.toJson(),
          ];
        } catch (error) {
          _logger.warning('Skipping tool groups backup: $error');
          if (!skippedSections.contains('settings')) {
            skippedSections.add('settings');
          }
        }
        final perBookSettings = await _backupPerBookSettings();
        backupData['perBookSettings'] = perBookSettings.files;
        if (perBookSettings.hadFailures) {
          skippedSections.add('perBookSettings');
        }
        backupData['reportQueues'] = await _backupReportQueues();
        final userBooks = await _backupUserBooksDb(skippedSections, store);
        if (userBooks != null) backupData['userBooks'] = userBooks;
      }

      // Backup bookmarks
      if (includeBookmarks) {
        backupData['bookmarks'] = await _backupBookmarks();
        backupData['bookmarkGroups'] = await _backupBookmarkGroups();
      }

      // Backup history
      if (includeHistory) {
        backupData['history'] = await _backupHistory();
      }

      // הערות אישיות וסימוני המרקר
      if (includeNotes) {
        backupData['notes'] = await _backupNotes();
        final marker = await _backupMarker(skippedSections);
        if (marker != null) backupData['marker'] = marker;
      }

      // Backup plugins
      if (includePlugins) {
        final plugins = await _backupPlugins(
          skippedSections,
          oversizedPlugins,
          store,
        );
        backupData['plugins'] = plugins;
        try {
          final snapshot = await PluginSystemDatabase.instance
              .getPluginGroupsSnapshot();
          final scope = <String>{};
          for (final plugin in plugins) {
            final installation = plugin['installation'] as Map<String, dynamic>;
            final id = installation['plugin_id'] as String;
            if (!snapshot.userOrders.containsKey(id)) continue;
            installation['user_order'] = snapshot.userOrders[id];
            scope.add(id);
          }
          backupData['pluginGroups'] = [
            for (final group in snapshot.groups)
              if (!group.isToolsSection &&
                  (group.pluginIds.isEmpty ||
                      group.pluginIds.any(scope.contains)))
                {
                  ...group.toJson(),
                  'pluginIds': group.pluginIds.where(scope.contains).toList(),
                },
          ];
          backupData['pluginGroupScope'] = scope.toList();
        } catch (error) {
          _logger.warning('Skipping plugin groups backup: $error');
          if (!skippedSections.contains('plugins')) {
            skippedSections.add('plugins');
          }
        }
      }

      // Backup workspaces
      if (includeWorkspaces) {
        final workspacesData = await _backupWorkspaces();
        backupData['workspaces'] = workspacesData['workspaces'];
        backupData['currentWorkspace'] = workspacesData['currentWorkspace'];
        final openTabs = await _backupOpenTabs();
        if (openTabs != null) backupData['openTabs'] = openTabs;
      }

      // Backup Shamor Zachor
      if (includeShamorZachor) {
        if (!Hive.isBoxOpen(HiveCache.keyName)) {
          skippedSections.add('shamorZachor');
        }
        backupData['shamorZachor'] = await _backupShamorZachor();
      }

      // הקובץ מצהיר על כל מה שחסר בו, גם החרגת תוספים קבועה, כדי ששחזור ידווח.
      final partialSections = [
        ...skippedSections,
        if (oversizedPlugins.isNotEmpty && !skippedSections.contains('plugins'))
          'plugins',
      ];
      if (partialSections.isNotEmpty) {
        backupData['partial_sections'] = partialSections;
      }

      setReportAwareBackupVersion(backupData);

      // Write backup file
      final file = File(backupPath);
      _logger.info('Writing backup data (${backupData.length} keys)...');

      final jsonLength = await writeBackupJson(backupPath, backupData);
      _logger.info('JSON size: $jsonLength characters');
      _logger.info('Backup file written successfully');

      // Verify file was created
      final exists = await file.exists();
      final size = exists ? await file.length() : 0;
      _logger.info('File exists: $exists, Size: $size bytes');

      return (
        path: backupPath,
        skippedSections: skippedSections,
        oversizedPlugins: oversizedPlugins,
      );
    } catch (e, stackTrace) {
      _logger.severe('Error creating backup: $e');
      _logger.severe('Stack trace: $stackTrace');
      rethrow;
    }
  }

  /// מקומות השמירה שהגיבוי מכסה: Hive boxes, מסדי נתונים ותיקיות תחת שורש
  /// הנתונים. `databases` היא התיקייה; כל קובץ בה מוכרע בנפרד.
  static const Set<String> backedUpStores = {
    'app_preferences',
    'databases',
    // הרשימות, סשני החלונות ותורי הדיווחים — כל אחד בסעיף משלו בקובץ.
    'user_state.db',
    'personal_notes.db',
    'marker.db',
    'plugins_host.db',
    'user_books.db',
    'plugins',
    'per_book_settings',
  };

  /// מקומות שמירה שאינם מגובים במכוון, עם הסיבה לכל אחד.
  ///
  /// כל מקום שמירה בתוכנה חייב להופיע כאן או ב-[backedUpStores]:
  /// `backup_storage_coverage_test` סורק את הקוד ונכשל על מקום שאינו מוצהר,
  /// כך שתיקייה חדשה לא תישמט מהגיבוי בשקט כפי שקרה ל-`per_book_settings`.
  static const Map<String, String> unbackedStores = {
    'pending_external_activations.jsonl':
        'תור זמני של בקשות פתיחה מחוץ לתוכנה, מתרוקן בעיבוד',
    'external_activations': 'תיקיית התור הזמני של בקשות הפתיחה מחוץ לתוכנה',
    'otzaria_capabilities.json':
        'הצהרת יכולות הגרסה למעדכן הלא-מקוון; נכתבת מחדש בכל עלייה',
    'plugin_install_results.jsonl':
        'יומן תוצאות התקנה למעדכן הלא-מקוון; מקומי ומוגבל בגודל',
    'library_update_results.jsonl':
        'יומן תוצאות עדכון ספרייה מהכונן למעדכן הלא-מקוון; מקומי ומוגבל בגודל',
    'books': 'תוכן הספרייה, מגיע מההתקנה או מההורדה',
    'הספרים שלי': 'קובצי הספרים; הנתיב נשמר בהגדרות והתיקייה נסרקת מחדש',
    'מסדים אישיים':
        'עותקי מסדי ספרים מצורפים — קבצים גדולים שהמשתמש מחזיק במקור; '
        'הרשימה עצמה נשמרת בהגדרות',
    'index': 'אינדקס החיפוש, נבנה מחדש מהספרים',
    'library_update_cache': 'קאש הורדות זמני',
    'library_release_cache':
        'מטמון רשימות ה-releases והמניפסטים של עדכון הספרייה; נבנה מחדש מהרשת',
    'pending_library_changes':
        '"מה חדש בספרים" שהורד או נמסר מהמעדכן הלא-מקוון וטרם הוצג; '
        'שייך לעדכון הספרייה במכשיר זה',
    'library_changes_seen':
        '"מה חדש בספרים" שכבר הוצג; ניתן להורדה שוב מה-release',
    'library_changes_fetch_queue.json':
        'תור זמני של הערות עדכון שטרם פורסמו, לניסיון חוזר במכשיר זה',
    'webview2': 'נתוני מנוע הדפדפן המשובץ',
    'backups': 'תיקיית הגיבויים עצמה',
    'library_loaded.marker':
        'סימון מקומי שספרייה נטענה במכשיר זה — שחזורו למכשיר אחר מטעה',
    'startup_attempts.txt':
        'מונה הפעלות שהסתיימו לפני שהתוכנה התייצבה; מקומי לריצה במכשיר זה',
    'biographies-app.json.gz':
        'נתוני ביוגרפיות ארוזים באפליקציה ומתעדכנים מהרשת',
    windowRootsDirName:
        'שאריות של חלונות נוספים מגרסה קודמת; נמחקות בהפעלה '
        '(deleteStaleWindowRoots)',
    'cache.db': 'קאש חישובים, נבנה מחדש לפי הצורך',
    'marker_pending_checks.json':
        'בדיקות סימונים מול ספרים שהשתנו בספרייה של מכשיר זה; '
        'מתרוקן כשהבדיקה מסתיימת',
    'search_feedback':
        'זהות אנונימית של ההתקנה ותור משוב שלא נשלח — אסור שיעברו להתקנה אחרת',
    AppPaths.libraryDatabasePathRecordFileName:
        'תיקיית מסד הספרים עבור המתקין; נגזרת מההגדרות ונרשמת מחדש בכל '
        'עלייה ושינוי מיקום הספרייה, ושחזור נתיב ממכשיר אחר מטעה את המתקין',
    AppPaths.libraryPathRecordFileName:
        'נתיב הספרייה עבור ה-uninstaller; נגזר מההגדרות ונרשם מחדש בכל '
        'עלייה, ושחזור נתיב ממכשיר אחר מטעה אותו',
  };

  /// מפתחות הגדרות שאינם מועברים בין התקנות.
  ///
  /// הגיבוי סורק את *כל* מפתחות ההגדרות (ראה [_backupSettings]) ומחסיר את
  /// אלה, כדי שהגדרה חדשה תיכנס לגיבוי מעצמה ולא תישמט בשקט כפי שקרה
  /// לתיקיות המותאמות אישית.
  static const Set<String> nonPortableSettingsKeys = {
    // מצב ממשק רגעי — לא בחירה של המשתמש.
    SettingsRepository.keyIsFullscreen,
    'key-sidebar-tab-index-combined',
    'key-sidebar-tab-index-pending',
    'key-last-search-typing',
    // נתיבים שנגזרים מהמכשיר: שחזור למכשיר אחר מכניס נתיב שאינו קיים בו.
    SettingsRepository.keyDbEffectivePath,
    SettingsRepository.keyAndroidLibraryRoot,
    SettingsRepository.keyAttachedLibraryPendingUpdates,
    SettingsRepository.keyOfficialAdoptionAttempts,
    SettingsRepository.keyRejectedOfficialPackages,
    // חותמות זמן ומזהים תפעוליים: שחזור ערך ישן מבלבל את התזמון.
    SettingsRepository.keyCalendarGoogleOutbox,
    'key-last-auto-backup',
    _kLastPartialAutoBackupKey,
    SettingsRepository.keyCalendarEventNotificationIds,
    SettingsRepository.keyCalendarEventDuplicatesCleaned,
    SettingsRepository.keyGoogleCalendarLastSync,
    // מטמון מהחנות; גיבוי אינו רשאי לסמן תוסף כמאומת.
    SettingsRepository.keyPluginStoreTrust,
    // אסימון גישה חי ליומן Google — אין להטמיע אותו בקובץ גיבוי נייד.
    // ההתחברות נדרשת מחדש ביעד, ושאר הגדרות היומן משוחזרות.
    SettingsRepository.keyGoogleCalendarCredentialsJson,
    // מיפוי ספרים לקבוצות מהדורות, נגזר ממסד הספרים ונבנה מחדש.
    TalmudDafAvailability.groupsSettingsKey,
    HiddenLibraryStore.pendingIndexReconciliationSetting,
    HiddenLibraryStore.pendingVisibilityIndexSetting,
    // הסכמה לשליחת נתוני שימוש ניתנת לכל התקנה בנפרד, לא משוחזרת מגיבוי.
    SettingsRepository.keySearchFeedbackConsent,
    SettingsRepository.keySearchFeedbackConsentVersion,
    // מצביע על נתונים שהורדו למכשיר הזה; שחזור היה מפעיל הורדה של 1.6GB.
    SettingsRepository.keySemanticDataEnabled,
    SettingsRepository.keySemanticDownloadPaused,
    SettingsRepository.keySemanticSkippedVectorsRelease,
    SettingsRepository.keySemanticLastVectorsUpdate,
    // דגל פנימי שמסמן שברירות המחדל נכתבו לדיסק.
    'settings_initialized',
  };

  /// מפתחות ההגדרות שהגיבוי אוסף כשאין גישה ל-Hive box (ראה [_backupSettings]).
  /// כולל את הקיצורים הדינמיים, שמפתחותיהם נגזרים מהתוספים המותקנים.
  static List<String> get fallbackSettingsKeys => [
    ..._legacyFallbackSettingsKeys,
    ...SearchDefaults.inBookSettingsKeys,
    TourSteps.statusKey,
    LiveTipStorage.resolvedTipsKey,
    LiveTipStorage.launchCountKey,
  ];

  // בגיבוי ללא settingsSource, מפתחות הסיור מוכיחים סריקת Box.
  static List<String> get _legacyFallbackSettingsKeys => [
    ...SettingsRepository.allKeys,
    ...ShortcutValidator.shortcutKeys,
    'shortcuts',
  ];

  /// גיבוי ההגדרות.
  ///
  /// המקור המועדף הוא ה-Hive box עצמו, כדי לתפוס גם מפתחות שאינם מוצהרים
  /// ב-[SettingsRepository] — קיצורי מקלדת (כולל של תוספים), העדפות גיבוי
  /// והגדרות כלים. כשה-box אינו פתוח (נסיגת `Settings.init` ל-
  /// `SharePreferenceCache`) נאספת רשימת המפתחות המוצהרת, והסעיף מסומן חלקי.
  static Future<Map<String, dynamic>> _backupSettings(
    List<String> skippedSections,
  ) async {
    final attached = await AttachedLibrariesRepository.instance
        .settingsForBackup();
    final settings = <String, dynamic>{};
    if (!Hive.isBoxOpen(HiveCache.keyName)) {
      _logger.warning(
        '_backupSettings: Hive box not open — falling back to declared keys',
      );
      skippedSections.add('settings');
      settings.addAll(backupSettingsFromKeys(fallbackSettingsKeys));
    } else {
      final box = Hive.box<dynamic>(HiveCache.keyName);
      for (final key in box.keys) {
        final name = key.toString();
        if (!isPortableSettingKey(name)) continue;
        final value = box.get(key);
        if (value != null) {
          settings[name] = value;
        }
      }
    }
    for (final (key, value) in [
      (SettingsRepository.keyAttachedLibraries, attached.libraries),
      (SettingsRepository.keyAttachedLibraryFolders, attached.folders),
    ]) {
      if (value == null) {
        settings.remove(key);
      } else {
        settings[key] = value;
      }
    }
    return settings;
  }

  /// אוסף את [keys] דרך `Settings.getValue`, בדילוג על מפתחות לא ניידים.
  @visibleForTesting
  static Map<String, dynamic> backupSettingsFromKeys(List<String> keys) {
    final settings = <String, dynamic>{};
    for (final key in keys) {
      if (!isPortableSettingKey(key)) continue;
      final value = Settings.getValue(key);
      if (value != null) {
        settings[key] = value;
      }
    }
    return settings;
  }

  /// גיבוי ההגדרות הפר-ספריות, שנשמרות בקבצי JSON מחוץ ל-Hive: המפרשים
  /// הפעילים בכל ספר, גופן/ניקוד/פיסוק פר-ספר, רוחבי הטורים בצורת הדף וזום
  /// ה-PDF. נשמרות כטקסט ולא כ-blob — הקבצים זעירים והמניפסט נשאר קריא.
  static Future<({Map<String, String> files, bool hadFailures})>
  _backupPerBookSettings() async {
    final dir = Directory(await AppPaths.getPerBookSettingsPath());
    if (!await dir.exists()) {
      return (files: <String, String>{}, hadFailures: false);
    }

    final files = <String, String>{};
    var hadFailures = false;
    await for (final entity in dir.list()) {
      if (entity is! File || !entity.path.endsWith('.json')) continue;
      try {
        files[p.basename(entity.path)] = await entity.readAsString();
      } catch (e) {
        hadFailures = true;
        _logger.warning('Skipping per-book settings ${entity.path}: $e');
      }
    }
    return (files: files, hadFailures: hadFailures);
  }

  /// קידומות של נתונים שאינם הגדרות, אף שהם נשמרים באותו Hive box.
  static final List<String> _nonSettingKeyPrefixes = [
    'sz:',
    PersonalNoteDraftService.keyPrefix,
    FilePickerDirectoryHistory.keyPrefix,
  ];

  /// האם המפתח אינו הגדרה כלל, לפי [_nonSettingKeyPrefixes].
  @visibleForTesting
  static bool isNonSettingKey(String key) =>
      key == SettingsRepository.keyAttachedLibraryPortableMigration ||
      key == SettingsRepository.keyPublishedOfficialLibraries ||
      key == FindRefPreferenceStore.scoresKey ||
      key == FindRefPreferenceStore.queriesKey ||
      _nonSettingKeyPrefixes.any(key.startsWith);

  /// האם המפתח מגובה. מסנן את [nonPortableSettingsKeys] ואת מה שאינו הגדרה.
  @visibleForTesting
  static bool isPortableSettingKey(String key) =>
      !isNonSettingKey(key) && !nonPortableSettingsKeys.contains(key);

  /// גיבוי גדול נמשך שניות בקידוד JSON ו-UTF-8. העברת המפה ל-isolate אחר
  /// מעתיקה אותה בבת אחת ב-isolate הקורא, לאט מהקידוד עצמו (#5059), ולכן
  /// הקידוד נעשה כאן במקטעים, וה-UI מקבל תור ביניהם.
  @visibleForTesting
  static Future<int> writeBackupJson(
    String path,
    Map<String, dynamic> data,
  ) async {
    // רשימת הגיבויים מסתמכת על שם הקובץ. מפרסמים אותו רק לאחר סיום הכתיבה.
    final target = File(path).absolute;
    final staging = await target.parent.createTemp('.backup-');
    try {
      final staged = File(p.join(staging.path, 'manifest.tmp'));
      final output = await staged.open(mode: FileMode.write);
      final pending = StringBuffer();
      final slice = Stopwatch()..start();
      var length = 0;
      try {
        for (final chunk in _jsonChunks(data)) {
          pending.write(chunk);
          if (slice.elapsedMilliseconds < 8) continue;
          length += pending.length;
          await output.writeString(pending.toString());
          pending.clear();
          slice.reset();
        }
        length += pending.length;
        await output.writeString(pending.toString());
        await output.flush();
      } finally {
        await output.close();
      }
      await staged.rename(target.path);
      return length;
    } finally {
      try {
        await staging.delete(recursive: true);
      } on FileSystemException catch (error) {
        _logger.warning('Failed to clean up temporary backup: $error');
      }
    }
  }

  /// הפלט של `json.encode(value)`, בחלקים קטנים: כל ערך במפה וברשימה בנפרד,
  /// ומחרוזת ארוכה (base64 בגיבוי ידני) במקטעים שאינם חוצים תו כפול.
  static Iterable<String> _jsonChunks(Object? value) sync* {
    if (value is Map) {
      var separator = '{';
      for (final entry in value.entries) {
        yield '$separator${json.encode(entry.key as String)}:';
        yield* _jsonChunks(entry.value);
        separator = ',';
      }
      yield separator == '{' ? '{}' : '}';
    } else if (value is List) {
      var separator = '[';
      for (final item in value) {
        yield separator;
        yield* _jsonChunks(item);
        separator = ',';
      }
      yield separator == '[' ? '[]' : ']';
    } else if (value is String && value.length > 65536) {
      yield '"';
      for (var start = 0; start < value.length;) {
        var end = min(start + 65536, value.length);
        if (end < value.length &&
            (value.codeUnitAt(end - 1) & 0xFC00) == 0xD800) {
          end--;
        }
        final part = json.encode(value.substring(start, end));
        yield part.substring(1, part.length - 1);
        start = end;
      }
      yield '"';
    } else {
      yield json.encode(value);
    }
  }

  static Future<List<Map<String, dynamic>>> _backupBookmarks() =>
      BookmarkRepository().loadJson();

  static Future<List<Map<String, dynamic>>> _backupBookmarkGroups() =>
      BookmarkRepository().loadGroupsJson();

  static Future<List<Map<String, dynamic>>> _backupHistory() =>
      HistoryRepository().loadJson();

  /// Backup notes from SQLite database
  static Future<List<Map<String, dynamic>>> _backupNotes() async {
    final database = PersonalNotesDatabase.instance;
    final booksWithNotes = await database.listBooksWithNotes();

    final List<Map<String, dynamic>> result = [];

    for (final bookInfo in booksWithNotes) {
      try {
        final notes = await database.loadNotes(bookInfo.bookId);
        if (notes.isEmpty) continue;

        result.add({
          'bookId': bookInfo.bookId,
          'notes': notes.map((note) => note.toJson()).toList(),
        });
      } catch (e) {
        _logger.warning(
          'Skipping notes for book ${bookInfo.bookId} due to error: $e',
        );
      }
    }

    return result;
  }

  /// סימוני המרקר; כשל בקריאתם נרשם כסעיף חסר ואינו מכשיל את הגיבוי.
  static Future<Map<String, Object?>?> _backupMarker(
    List<String> skippedSections,
  ) async {
    try {
      return await MarkerTransfer().backupSection(
        MarkerSettings.instance.palette,
      );
    } catch (error) {
      _logger.warning('Skipping marker backup: $error');
      skippedSections.add('marker');
      return null;
    }
  }

  //גיבוי תוספים: גיבוי קבצים, תיקיית נתונים, הרשאות ונתוני DB
  // תוספי פיתוח (`development`) מדולגים, כיון שאינם קיימים במחשב היעד.
  // גיבוי תוסף שנכשל מתבצע דילוג, ומסומן ב-[skippedSections] למניעת שגיאות בשחזור.
  // תוסף שחורג מהתקרה נרשם ב-[oversizedPlugins] בלבד: הוא לא נכשל, וההודעה עליו
  // נשלחת פעם אחת מהקורא ולא כאן.
  static Future<List<Map<String, dynamic>>> _backupPlugins(
    List<String> skippedSections,
    List<String> oversizedPlugins,
    BackupStore? store,
  ) async {
    final db = PluginSystemDatabase.instance;
    final plugins = await db.getAllInstalledPlugins();
    final result = <Map<String, dynamic>>[];
    final budget =
        debugMaxPluginBytesOverride ??
        (store != null ? maxPluginBytesWithStore : maxPluginBytesInline);
    var consumed = 0;

    for (final plugin in plugins) {
      if (plugin.isDevelopment) continue;
      try {
        final dataPath = await AppPaths.getPluginDataPath(plugin.pluginId);
        final size =
            await _dirSizeBytes(plugin.installPath) +
            await _dirSizeBytes(dataPath);
        if (consumed + size > budget) {
          _logger.warning(
            'Skipping plugin ${plugin.pluginId} backup: exceeds archive budget',
          );
          oversizedPlugins.add(plugin.pluginId);
          continue;
        }
        consumed += size;

        final aux = await db.exportPluginAuxData(plugin.pluginId);
        final files = await _readDirAsRefs(plugin.installPath, store);
        final data = await _readDirAsRefs(dataPath, store);
        result.add({
          'installation': plugin.toDbMap(),
          'permissions': aux['permissions'],
          'kvStore': aux['kvStore'],
          'publishedRecords': aux['publishedRecords'],
          'files': files,
          'data': data,
        });
      } catch (e) {
        _logger.warning(
          'Skipping plugin ${plugin.pluginId} backup due to error: $e',
        );
        if (!skippedSections.contains('plugins')) {
          skippedSections.add('plugins');
        }
      }
    }

    return result;
  }

  /// סך הבתים בתיקייה. symlinks מדולגים — הם אינם תוכן של התוסף, ומעקב
  /// אחריהם היה מזליג לארכיון קבצים מחוץ למרחב.
  static Future<int> _dirSizeBytes(String dirPath) async {
    final dir = Directory(dirPath);
    if (!await dir.exists()) return 0;
    var total = 0;
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File && !await FileSystemEntity.isLink(entity.path)) {
        total += await entity.length();
      }
    }
    return total;
  }

  /// קורא את כל הקבצים בתיקייה (רקורסיבית) וממפה נתיב-יחסי → הפניית blob
  /// במחסן (`sha256:<hex>`), או base64 מוטמע כש-[store] הוא null (גיבוי ידני).
  /// הנתיבים מנורמלים למפריד `/` כדי לאפשר שחזור חוצה-פלטפורמות.
  ///
  /// כשל בקריאת קובץ אינו נבלע אלא מתפשט לקורא — כך גיבוי תוסף נכשל במלואו
  /// ומסומן כחלקי, במקום ליצור גיבוי עם קבצים חסרים בשתיקה.
  static Future<Map<String, String>> _readDirAsRefs(
    String dirPath,
    BackupStore? store,
  ) async {
    final dir = Directory(dirPath);
    if (!await dir.exists()) return {};

    final map = <String, String>{};
    await for (final entity in dir.list(
      recursive: true,
      followLinks: false,
    )) {
      if (await FileSystemEntity.isLink(entity.path)) continue;
      if (entity is File) {
        final relativePath = p.relative(entity.path, from: dir.path);
        map[p.split(relativePath).join('/')] = store != null
            ? await store.putFile(entity)
            : base64Encode(await entity.readAsBytes());
      }
    }
    return map;
  }

  /// עותק עקבי של user_books.db: ספר ממסד שקובצו נמחק וקובצי הייבוא אינם
  /// נבנים מחדש מסריקת התיקיות. null — אין מסד, או שהוא דולג (ומדווח).
  static Future<String?> _backupUserBooksDb(
    List<String> skippedSections,
    BackupStore? store,
  ) async {
    final dbPath = await AppPaths.resolveUserBooksDbPath();
    final source = File(dbPath);
    if (!await source.exists()) return null;
    final sourceBytes = await source.length();
    if (sourceBytes == 0) return null;
    final budget = store != null
        ? maxPluginBytesWithStore
        : maxPluginBytesInline;
    // VACUUM INTO מעתיק את כל המסד לדיסק — לא עבור מסד שממילא יידחה.
    if (sourceBytes > budget) {
      _logger.warning('Skipping user_books.db backup: $sourceBytes bytes');
      skippedSections.add('userBooks');
      return null;
    }
    final tempDir = await Directory.systemTemp.createTemp(
      'otzaria_user_books_',
    );
    try {
      final snapshot = p.join(tempDir.path, 'user_books.db');
      await Isolate.run(() => _vacuumInto(dbPath, snapshot));
      final file = File(snapshot);
      if (await file.length() > budget) {
        throw StateError('user_books.db גדול מתקרת הגיבוי');
      }
      return store != null
          ? await store.putFile(file)
          : await Isolate.run(
              () => base64Encode(File(snapshot).readAsBytesSync()),
            );
    } catch (e) {
      _logger.warning('Skipping user_books.db backup: $e');
      skippedSections.add('userBooks');
      return null;
    } finally {
      await tempDir.delete(recursive: true).catchError((_) => tempDir);
    }
  }

  // VACUUM INTO כותב תמונת מצב עקבית גם כשה-worker כותב למסד במקביל.
  static void _vacuumInto(String dbPath, String target) {
    final db = sqlite3.sqlite3.open(dbPath, mode: sqlite3.OpenMode.readWrite);
    try {
      db.execute('PRAGMA busy_timeout = 10000');
      db.execute('VACUUM INTO ?', [target]);
    } finally {
      db.close();
    }
  }

  /// מוחק מהאינדקס את רשומות `uid:` — אחרי החלפת user_books.db אותו מזהה
  /// עשוי לציין ספר אחר. false כשהמחיקה נכשלה.
  @visibleForTesting
  static Future<bool> Function() dropUserBookIndexEntries = () async {
    final repository = IndexingRepository(TantivyDataProvider.instance);
    // אינדוקס שרץ היה מוסיף שוב רשומות לפי המזהים הישנים.
    repository.cancelIndexing();
    await IndexingRepository.whenIdle().timeout(
      const Duration(seconds: 30),
      onTimeout: () {},
    );
    return repository.dropUserBookEntries();
  };

  /// מחליף את user_books.db בעותק מהגיבוי.
  static Future<_UserBooksRestore> _restoreUserBooksDb(
    String value,
    List<BackupStore> stores,
  ) async {
    List<int>? bytes;
    if (BackupStore.isHashRef(value)) {
      for (final store in stores) {
        bytes = await store.getBytes(value);
        if (bytes != null) break;
      }
    } else {
      bytes = base64Decode(value);
    }
    const header = 'SQLite format 3\u0000';
    if (bytes == null ||
        bytes.length < header.length ||
        String.fromCharCodes(bytes.take(header.length)) != header) {
      _logger.warning('user_books.db in backup is missing or not SQLite');
      return _UserBooksRestore.missing;
    }
    final dbPath = await AppPaths.resolveUserBooksDbPath();
    final staged = File('$dbPath.restore');
    try {
      await staged.writeAsBytes(bytes, flush: true);
      await Isolate.run(() => _validateUserBooksDb(staged.path));
    } catch (e) {
      _logger.warning('Failed to stage or validate user_books.db: $e');
      return _discardStaged(staged);
    }
    // התור ממתין לסנכרון תיקיות או לעדכון שרץ, וחוסם חדשים עד סוף ההחלפה.
    final replaced = await DatabaseLibraryProvider.operationQueue.enqueue(
      () async {
        // ממתין גם ל-worker המשני של איתור המקורות (מאזין הסגירה).
        await UserBooksDatabaseHolder.instance.close();
        // סינכרוני מכאן: await היה מאפשר לקורא לפתוח שוב את המסד הישן.
        try {
          // WAL של המסד הקודם שנשאר ליד העותק היה מוחל עליו ומשחית אותו.
          for (final suffix in const ['-wal', '-shm']) {
            final sidecar = File('$dbPath$suffix');
            if (sidecar.existsSync()) sidecar.deleteSync();
          }
          staged.renameSync(dbPath);
          return true;
        } catch (e) {
          _logger.warning('Failed to replace user_books.db: $e');
          return false;
        }
      },
    );
    if (!replaced) return _discardStaged(staged);
    try {
      if (!await dropUserBookIndexEntries()) {
        _logger.warning('Failed to drop personal books from the search index');
      }
    } catch (e) {
      _logger.warning(
        'Failed to drop personal books from the search index: $e',
      );
    }
    return _UserBooksRestore.restored;
  }

  static void _validateUserBooksDb(String path) {
    final db = sqlite3.sqlite3.open(path, mode: sqlite3.OpenMode.readOnly);
    try {
      final check = db.select('PRAGMA quick_check');
      if (check.length != 1 || check.single.values.single != 'ok') {
        throw const FormatException('user_books.db בגיבוי אינו תקין');
      }
      db.select('SELECT id, title, categoryId, sourceId FROM book LIMIT 0');
      db.select('SELECT id, title, parentId FROM category LIMIT 0');
      db.select('SELECT id, bookId, lineIndex, content FROM line LIMIT 0');
    } finally {
      db.close();
    }
  }

  static Future<_UserBooksRestore> _discardStaged(File staged) async {
    try {
      if (await staged.exists()) await staged.delete();
    } catch (_) {}
    return _UserBooksRestore.notReplaced;
  }

  /// Backup workspaces
  static Future<Map<String, dynamic>> _backupWorkspaces() async {
    final repo = WorkspaceRepository();
    final (workspaces, currentWorkspace) = await repo.loadWorkspaces();
    return {
      'workspaces': workspaces.map((w) => w.toJson()).toList(),
      'currentWorkspace': currentWorkspace,
    };
  }

  /// הטאבים הפתוחים, כחלק מסעיף שולחנות העבודה — אותו סוג נתון (סידור
  /// הספרים הפתוחים), ולכן אין להם העדפת גיבוי נפרדת.
  ///
  static Future<Map<String, dynamic>?> _backupOpenTabs() =>
      TabsRepository().exportRaw();

  /// תורי הדיווחים השמורים. לכל השירותים מבנה זהה — ממתינים ונשלחים —
  /// ולכן אותו גיבוי ושחזור משרת את כולם. שם הסעיף בקובץ הוא שם ה-box
  /// ההיסטורי, כדי שגיבויים ישנים ימשיכו להיקרא.
  static const List<
    ({String section, String pendingKind, String sentKind, int maxSent})
  >
  _reportQueues = [
    (
      section: DirectErrorReportService.queueBoxName,
      pendingKind: DirectErrorReportService.pendingKind,
      sentKind: DirectErrorReportService.sentKind,
      maxSent: DirectErrorReportService.maxSentReportsToKeep,
    ),
    (
      section: PluginReportService.queueBoxName,
      pendingKind: PluginReportService.pendingKind,
      sentKind: PluginReportService.sentKind,
      maxSent: PluginReportService.maxSentReportsToKeep,
    ),
    (
      section: AppReportService.queueBoxName,
      pendingKind: AppReportService.pendingKind,
      sentKind: AppReportService.sentKind,
      maxSent: AppReportService.maxSentReportsToKeep,
    ),
  ];

  static String? _additionalPendingKind(String section) => switch (section) {
    AppReportService.queueBoxName => AppReportService.currentPendingKind,
    PluginReportService.queueBoxName => PluginReportService.pendingKindV2,
    DirectErrorReportService.queueBoxName =>
      DirectErrorReportService.linkTargetsPendingKind,
    _ => null,
  };

  /// גיבוי הדיווחים השמורים — הממתינים לשליחה וההיסטוריה שנשלחה. נכנסים
  /// לסעיף ההגדרות, שבו נשמרת כבר כתובת המייל שאליה הם משויכים.
  static Future<Map<String, dynamic>> _backupReportQueues() async {
    final store = PendingReportStore.instance;
    final queues = <String, dynamic>{};
    for (final queue in _reportQueues) {
      queues[queue.section] = {
        'pending': await _storedReports(
          store,
          queue.pendingKind,
          additionalKind: _additionalPendingKind(queue.section),
        ),
        'sent': await _storedReports(store, queue.sentKind),
        'sentTotal': await SentReportsCounter(boxName: queue.section).read(),
      };
    }
    return queues;
  }

  static Future<List<Map<String, dynamic>>> _storedReports(
    PendingReportStore store,
    String kind, {
    String? additionalKind,
  }) async => (await store.listByKind(
    kind,
    additionalKind: additionalKind,
  )).map((r) => r.payload).toList();

  /// Backup Shamor Zachor data - backs up all sz: keys found in Hive
  static Future<Map<String, dynamic>> _backupShamorZachor() async {
    if (!Hive.isBoxOpen(HiveCache.keyName)) {
      _logger.warning(
        '_backupShamorZachor: Hive box not open — skipping (partial backup)',
      );
      return {};
    }
    final box = Hive.box<dynamic>(HiveCache.keyName);
    final shamorZachorData = <String, dynamic>{};

    for (final key in box.keys.where((k) => k.toString().startsWith('sz:'))) {
      final value = box.get(key);
      if (value != null) {
        shamorZachorData[key.toString()] = value;
      }
    }

    return shamorZachorData;
  }

  /// Restore from backup file.
  ///
  /// [skippedSections] — סעיפים שחסרו בקובץ הגיבוי או שדולגו בזמן השחזור.
  /// [missingCustomFolders] — נתיבי תיקיות ספרים מותאמות אישית ששוחזרו אך
  /// אינם קיימים במחשב היעד (שם משתמש אחר, כונן שאינו מחובר). הספרים שבהן
  /// לא ייסרקו, ולכן המשתמש חייב לדעת ולהצביע על הנתיב מחדש.
  /// [hasLegacyPartialSettings] — קובץ הגיבוי נוצר לפני שהגיבוי סרק את ה-Box,
  /// ולכן נשא רשימת מפתחות מוצהרת בלבד. כל השאר (קיצורי מקלדת, ברירות החיפוש,
  /// צורת הדף, התאמות פר-ספר) אינו בקובץ ואינו בר-שחזור — והמשתמש חייב לדעת.
  /// [notesWithoutAnchor] — הערות שקובץ הגיבוי אינו יכול לבטא להן עיגון (נוצר
  /// לפני שהעיגון נכנס לגיבוי), ולכן תסומנה על כל השורה במקום על המילים.
  /// [restoredPlugins] — plugins restored from the file; they come back
  /// disabled until the user enables them.
  /// [userBooksNotReplaced] — user_books.db בגיבוי, אך הקובץ הנוכחי לא הוחלף.
  /// [added] — מה נוסף בפועל; רק ב-[BackupImportMode.merge], ובשחזור `null`.
  ///
  /// [mode] — `replace` (ברירת מחדל) מחליף את הנתונים הקיימים; `merge` מייבא
  /// מגיבוי של מכשיר אחר בלי למחוק דבר: ההגדרות והטאבים הפתוחים אינם נוגעים,
  /// והפריטים מתווספים לקיימים (ראה [BackupImportMerge]).
  static Future<BackupRestoreResult> restoreFromBackup(
    String backupPath, {
    BackupImportMode mode = BackupImportMode.replace,
  }) async {
    final file = File(backupPath);
    if (!await file.exists()) {
      throw Exception('קובץ הגיבוי לא נמצא');
    }

    final (:backupData, :marker) = await _decodeBackupForRestore(backupPath);

    // Validate backup version
    final version = backupData['version'] as String?;
    if (version != '1.0' && version != '2.0' && version != '3.0') {
      throw Exception('גרסת גיבוי לא נתמכת');
    }

    final missingCustomFolders = <String>[];

    // מניפסט v2 מפנה ל-blobs במחסן. מחפשים אותו קודם ליד קובץ הגיבוי עצמו
    // (גיבוי שהועתק ממחשב אחר עם תיקיית ה-store שלו), ואז בתיקייה המוגדרת.
    final stores = [
      BackupStore.forBackupDir(file.parent.path),
      BackupStore.forBackupDir(await getBackupDirectory()),
    ];

    final partialSections =
        (backupData['partial_sections'] as List?)?.cast<String>() ?? [];
    if (partialSections.isNotEmpty) {
      _logger.warning(
        'Restoring a partial backup — sections missing: ${partialSections.join(", ")}',
      );
    }

    final includes = backupData['includes'] as Map<String, dynamic>;

    final runtimeSkipped = <String>[];
    var userBooksNotReplaced = false;
    final isMerge = mode == BackupImportMode.merge;
    final counts = isMerge ? BackupImportCounts() : null;

    // Restore settings
    var hasLegacyPartialSettings = false;
    if (includes['settings'] == true && backupData.containsKey('settings')) {
      final settings = backupData['settings'] as Map<String, dynamic>;
      // בייבוא ממזג ההגדרות אינן נכנסות כלל: נתיב הספרייה, נתיב מסד הנתונים
      // והתיקיות המותאמות מתארים את המכשיר שממנו הגיע הקובץ, לא את זה.
      if (!isMerge) {
        settings.remove(SettingsRepository.keyCalendarGoogleOutbox);
        await _restoreSettings(settings);
        if (settings.containsKey(HiddenLibraryStore.bookKeysSetting) ||
            settings.containsKey(HiddenLibraryStore.categoryPathsSetting)) {
          await const HiddenLibraryStore().markIndexReconciliationPending();
        }
        await _refreshAttachedLibrariesAfterRestore(settings);
        missingCustomFolders.addAll(await findMissingCustomFolders());
        hasLegacyPartialSettings = isPartialSettingsSection(
          settings,
          backupData['settingsSource'],
        );
        await _restoreReportQueues(
          (backupData['reportQueues'] as Map?)?.cast<String, dynamic>(),
        );
        final userBooks = backupData['userBooks'];
        if (userBooks is String) {
          switch (await _restoreUserBooksDb(userBooks, stores)) {
            case _UserBooksRestore.restored:
              break;
            case _UserBooksRestore.missing:
              runtimeSkipped.add('userBooks');
            case _UserBooksRestore.notReplaced:
              userBooksNotReplaced = true;
          }
        }
      }
      final perBookHadFailures = await _restorePerBookSettings(
        (backupData['perBookSettings'] as Map?)?.cast<String, dynamic>() ??
            const {},
        keepExisting: isMerge,
      );
      if (perBookHadFailures) runtimeSkipped.add('perBookSettings');
    }

    // Restore bookmarks
    if ((includes['bookmarks'] == true ||
            includes['bookmarksAndHistory'] == true) &&
        backupData.containsKey('bookmarks')) {
      await _restoreBookmarks(
        backupData['bookmarks'] as List<Object?>,
        counts: counts,
      );
      // Older backups have no groups; the current ones are then kept.
      if (backupData.containsKey('bookmarkGroups')) {
        await _restoreBookmarkGroups(
          backupData['bookmarkGroups'] as List<Object?>,
          counts: counts,
        );
      }
    }

    // Restore history
    if ((includes['history'] == true ||
            includes['bookmarksAndHistory'] == true) &&
        backupData.containsKey('history')) {
      await _restoreHistory(
        backupData['history'] as List<Object?>,
        counts: counts,
      );
    }

    // Restore notes
    var notesWithoutAnchor = 0;
    var restoredPlugins = 0;
    if (includes['notes'] == true && backupData.containsKey('notes')) {
      notesWithoutAnchor = await _restoreNotes(
        (backupData['notes'] as List).cast<Map<String, dynamic>>(),
        counts: counts,
      );
    }
    if (includes['notes'] == true && marker != null) {
      final restored = await _restoreMarker(
        marker,
        keepNewerLocal: isMerge,
        counts: counts,
      );
      if (!restored) runtimeSkipped.add('marker');
    }

    // Restore workspaces
    if (includes['workspaces'] == true &&
        backupData.containsKey('workspaces')) {
      await _restoreWorkspaces(
        (backupData['workspaces'] as List).cast<Map<String, dynamic>>(),
        backupData['currentWorkspace'],
        counts: counts,
      );
      // הטאבים הפתוחים הם מצב המסך הנוכחי — ייבוא ממזג לא יסגור אותם.
      if (!isMerge) {
        await _restoreOpenTabs(
          (backupData['openTabs'] as Map?)?.cast<String, dynamic>(),
        );
      }
    }

    // גיבוי ישן אינו נושא קבוצות כלים, ואז הקבוצות המקומיות נשארות.
    if (includes['settings'] == true && backupData.containsKey('toolGroups')) {
      try {
        final groups = [
          for (final group in backupData['toolGroups'] as List)
            PluginGroup.fromJson((group as Map).cast<String, dynamic>()),
        ];
        if (groups.any((group) => !group.isToolsSection)) {
          throw const FormatException('Invalid tool group section');
        }
        await PluginRegistryRepository().restorePluginGroups(
          groups,
          pluginScope: {for (final tool in kBuiltInToolsCatalog) tool.toolId},
          keepExisting: isMerge,
          section: PluginGroupSection.tools,
        );
      } catch (error) {
        _logger.warning('Failed to restore tool groups: $error');
        if (!runtimeSkipped.contains('settings')) {
          runtimeSkipped.add('settings');
        }
      }
    }

    // Restore plugins
    if (includes['plugins'] == true && backupData.containsKey('plugins')) {
      final pluginsResult = await _restorePlugins(
        (backupData['plugins'] as List).cast<Map<String, dynamic>>(),
        stores,
        counts: counts,
      );
      restoredPlugins = pluginsResult.restored;
      if (pluginsResult.hadFailures) runtimeSkipped.add('plugins');
      if (backupData.containsKey('pluginGroups')) {
        try {
          final groups = backupData['pluginGroups'] as List;
          final scope =
              (backupData['pluginGroupScope'] as List?)
                  ?.cast<String>()
                  .toSet() ??
              pluginsResult.restoredIds;
          await PluginRegistryRepository().restorePluginGroups(
            [
              for (final group in groups)
                PluginGroup.fromJson((group as Map).cast<String, dynamic>()),
            ],
            pluginScope: scope.intersection(pluginsResult.restoredIds),
            keepExisting: isMerge,
          );
        } catch (error) {
          _logger.warning('Failed to restore plugin groups: $error');
          if (!runtimeSkipped.contains('plugins')) {
            runtimeSkipped.add('plugins');
          }
        }
      }
    }

    // Restore Shamor Zachor
    if (includes['shamorZachor'] == true &&
        backupData.containsKey('shamorZachor')) {
      final skipped = await _restoreShamorZachor(
        backupData['shamorZachor'] as Map<String, dynamic>,
        counts: counts,
      );
      if (skipped) runtimeSkipped.add('shamorZachor');
    }

    // Merge: sections missing in the backup file + sections skipped at runtime
    final allSkipped = [
      ...partialSections,
      ...runtimeSkipped.where((s) => !partialSections.contains(s)),
    ];
    return (
      skippedSections: allSkipped,
      missingCustomFolders: missingCustomFolders,
      hasLegacyPartialSettings: hasLegacyPartialSettings,
      notesWithoutAnchor: notesWithoutAnchor,
      restoredPlugins: restoredPlugins,
      userBooksNotReplaced: userBooksNotReplaced,
      added: counts,
    );
  }

  /// שחזור ההגדרות הפר-ספריות (ראה [_backupPerBookSettings]).
  ///
  /// קובץ שאינו בגיבוי נשאר במקומו: השחזור מחזיר את מה שנשמר בו ואינו מוחק
  /// התאמות של ספרים אחרים. שם הקובץ מאומת כשם בסיס בלבד לפני הכתיבה, כדי
  /// שגיבוי פגום/זדוני לא יכתוב מחוץ לתיקייה.
  ///
  /// [keepExisting] (ייבוא ממזג) — התאמה מקומית לספר אינה נדרסת בזו שבקובץ.
  static Future<bool> _restorePerBookSettings(
    Map<String, dynamic> files, {
    bool keepExisting = false,
  }) async {
    if (files.isEmpty) return false;
    final dir = Directory(await AppPaths.getPerBookSettingsPath());
    await dir.create(recursive: true);

    var hadFailures = false;
    for (final entry in files.entries) {
      if (p.basename(entry.key) != entry.key || !entry.key.endsWith('.json')) {
        hadFailures = true;
        _logger.warning(
          'Unsafe per-book settings name in backup: ${entry.key}',
        );
        continue;
      }
      try {
        final file = File(p.join(dir.path, entry.key));
        if (keepExisting && await file.exists()) continue;
        await file.writeAsString(entry.value as String);
      } catch (e) {
        hadFailures = true;
        _logger.warning('Failed to restore per-book settings ${entry.key}: $e');
      }
    }
    return hadFailures;
  }

  /// שחזור הדיווחים השמורים (ראה [_backupReportQueues]). ממזג ולא מחליף:
  /// דיווח שנשלח מאז אינו חוזר לתור, אחרת היה נשלח שוב לצוות אוצריא.
  static Future<void> _restoreReportQueues(Map<String, dynamic>? queues) async {
    if (queues == null || queues.isEmpty) return;

    // השליחה האוטומטית כותבת לאותם תורים אחרי בקשת רשת; בלי עצירה שלה
    // הכתיבה כאן עלולה לדרוס את רשומת הנשלחים ולהחזיר דיווח שכבר נמסר.
    await DirectErrorReportService.suspendAutomaticFlush();
    await PluginReportService.suspendAutomaticFlush();
    await AppReportService.suspendAutomaticFlush();

    final store = PendingReportStore.instance;
    for (final queue in _reportQueues) {
      final backedUp = (queues[queue.section] as Map?)?.cast<String, dynamic>();
      if (backedUp == null) continue;

      // מהחדש לישן לפני הגזירה, כדי שהמכסה תשמיט את הישנים ולא את החדשים.
      final sent =
          BackupReportQueue.merge(
            await _storedReports(store, queue.sentKind),
            BackupReportQueue.reportList(backedUp['sent']),
          )..sort(
            (a, b) => BackupReportQueue.reportTime(b).compareTo(
              BackupReportQueue.reportTime(a),
            ),
          );
      if (sent.length > queue.maxSent) {
        sent.removeRange(queue.maxSent, sent.length);
      }
      final sentIds = sent
          .map(BackupReportQueue.reportId)
          .whereType<String>()
          .toSet();
      final pending =
          BackupReportQueue.merge(
                await _storedReports(
                  store,
                  queue.pendingKind,
                  additionalKind: _additionalPendingKind(queue.section),
                ),
                [
                  ...BackupReportQueue.reportList(backedUp['pending']),
                  if (queue.section == DirectErrorReportService.queueBoxName)
                    ...BackupReportQueue.reportList(
                      backedUp[linkTargetsBackupPending],
                    ),
                  if (queue.section == AppReportService.queueBoxName)
                    ...BackupReportQueue.reportList(
                      backedUp[appReportsBackupPendingV2],
                    ),
                  if (queue.section == PluginReportService.queueBoxName)
                    ...BackupReportQueue.reportList(
                      backedUp[pluginReportsBackupPendingV2],
                    ),
                ],
              )
              .where(
                (report) =>
                    !sentIds.contains(BackupReportQueue.reportId(report)),
              )
              .toList();

      await _replaceReports(
        store,
        queue.pendingKind,
        pending,
        additionalKind: _additionalPendingKind(queue.section),
      );
      await _replaceReports(store, queue.sentKind, sent);
      // המונה אינו ניתן למיזוג לפי מזהה; הגדול מבין השניים הוא הקירוב הטוב.
      final backedUpTotal = BackupReportQueue.sentTotal(backedUp['sentTotal']);
      await SentReportsCounter(boxName: queue.section).raiseTo(
        backedUpTotal > sent.length ? backedUpTotal : sent.length,
      );
    }
  }

  /// כותב מהישן לחדש: התור ממוין לפי סדר ההוספה, והתצוגה הופכת אותו.
  static Future<void> _replaceReports(
    PendingReportStore store,
    String kind,
    List<Map<String, dynamic>> reports, {
    String? additionalKind,
  }) async {
    await store.deleteAllOfKind(kind, additionalKind: additionalKind);
    final oldestFirst = [...reports]
      ..sort(
        (a, b) => BackupReportQueue.reportTime(a).compareTo(
          BackupReportQueue.reportTime(b),
        ),
      );
    for (final report in oldestFirst) {
      final destination = kind == DirectErrorReportService.pendingKind
          ? DirectErrorReportService.pendingKindForPayload(report)
          : additionalKind != null &&
                (kind == PluginReportService.pendingKind
                    ? pluginReportHasImages(report)
                    : (report['schema'] ?? 1) != 1)
          ? additionalKind
          : kind;
      await store.add(destination, report);
    }
  }

  /// האם סעיף ההגדרות נאסף מרשימת מפתחות חלקית. בלי חתימת מקור, רק מפתח
  /// מחוץ לרשימה הישנה מוכיח שהגיבוי סרק את ה-Box כולו.
  @visibleForTesting
  static bool isPartialSettingsSection(
    Map<String, dynamic> settings,
    Object? source,
  ) {
    if (source == 'declared-keys') return true;
    if (source != null) return false;
    final declared = _legacyFallbackSettingsKeys.toSet();
    return !settings.keys.any((key) => !declared.contains(key));
  }

  /// הרשימה המשוחזרת נושאת את מצב המכשיר שגובה — מסד שקובצו חסר כאן מסומן
  /// 'לא זמין' ונשאר ברשימה, כך שאפשר לצרפו מחדש.
  static Future<void> _refreshAttachedLibrariesAfterRestore(
    Map<String, dynamic> settings,
  ) async {
    final repository = AttachedLibrariesRepository.instance;
    await repository.restoreAttachedSettings(settings);
    try {
      await repository.rescan();
    } catch (e) {
      _logger.warning('Attached libraries refresh after restore failed: $e');
    }
  }

  /// נתיבי התיקיות המותאמות אישית שרשומות בהגדרות ואינן קיימות בדיסק.
  ///
  /// נקרא אחרי שחזור ההגדרות: נתיבי התיקיות נשמרים מוחלטים, ולכן גיבוי
  /// שנוצר במחשב אחר מצביע על נתיב שאינו קיים ביעד. בלי דיווח, הספרים
  /// פשוט לא מופיעים והמשתמש אינו יודע שעליו להצביע על התיקייה מחדש.
  @visibleForTesting
  static Future<List<String>> findMissingCustomFolders() async {
    final folders = CustomFoldersManager.loadFolders(
      Settings.getValue<String>(SettingsRepository.keyCustomFolders),
    );

    final missing = <String>[];
    for (final folder in folders) {
      if (!await Directory(folder.path).exists()) {
        missing.add(folder.path);
      }
    }
    return missing;
  }

  /// Restore settings
  static Future<void> _restoreSettings(Map<String, dynamic> settings) async {
    for (final entry in settings.entries) {
      // קובץ גיבוי ישן או ערוך עשוי להכיל מפתחות שהגיבוי אינו מייצא, כמו אמון
      // החנות בתוספים או נתיב ה-DB של מכשיר אחר; הם אינם משוחזרים לעולם.
      if (!isPortableSettingKey(entry.key) ||
          entry.key == SettingsRepository.keyAttachedLibraries ||
          entry.key == SettingsRepository.keyAttachedLibraryFolders) {
        continue;
      }
      await Settings.setValue(entry.key, entry.value);
    }
  }

  /// Restore bookmarks. [counts] לא ריק = ייבוא ממזג, והסימניות מתווספות.
  static Future<void> _restoreBookmarks(
    List<Object?> bookmarksData, {
    BackupImportCounts? counts,
  }) async {
    final repo = BookmarkRepository();
    if (counts == null) {
      await repo.overwriteJson(bookmarksData);
      return;
    }
    final bookmarks = repo.decodeJson(bookmarksData);
    counts.skipped += bookmarksData.length - bookmarks.length;
    // `mutate` משמר סימנייה שנוספה בחלון אחר בין הקריאה לכתיבה.
    var added = 0;
    await repo.mutateBookmarks((current) {
      final result = BackupImportMerge.mergeBookmarks(current, bookmarks);
      // ⚠️ נקבע בכל ניסיון ולא נסכם: `mutate` עשוי להריץ את הפונקציה שוב
      // על רשימה טרייה, וצבירה הייתה סופרת פעמיים.
      added = result.added;
      return result.merged;
    });
    counts.bookmarks += added;
  }

  /// Restore bookmark groups. [counts] לא ריק = ייבוא ממזג, והקבוצות מתווספות.
  static Future<void> _restoreBookmarkGroups(
    List<Object?> groupsData, {
    BackupImportCounts? counts,
  }) async {
    final repo = BookmarkRepository();
    if (counts == null) {
      await repo.replaceGroupsJson(groupsData);
      return;
    }
    final groups = repo.decodeGroupsJson(groupsData);
    counts.skipped += groupsData.length - groups.length;
    // `mutate`, as for bookmarks: a group added in another window meanwhile
    // must survive the import.
    var added = 0;
    await repo.mutateGroups((current) {
      final result = BackupImportMerge.mergeBookmarkGroups(current, groups);
      added = result.added;
      return result.merged;
    });
    counts.bookmarkGroups += added;
  }

  /// Restore history. [counts] לא ריק = ייבוא ממזג, והרשומות מתווספות.
  static Future<void> _restoreHistory(
    List<Object?> historyData, {
    BackupImportCounts? counts,
  }) async {
    final repo = HistoryRepository();
    if (counts == null) {
      await repo.overwriteJson(historyData);
      return;
    }
    final history = repo.decodeJson(historyData);
    counts.skipped += historyData.length - history.length;
    // ⚠️ `mutate` — ראו ההערה ב-`_restoreBookmarks`.
    var added = 0;
    await repo.mutateHistory((current) {
      final result = BackupImportMerge.mergeHistory(current, history);
      added = result.added;
      return result.merged;
    });
    counts.history += added;
  }

  /// נוכחות המפתחות מבחינה בין גיבוי ישן לבין הסרה מפורשת של סוג העוגן.
  static const String _noteAnchorKey = 'anchorText';
  static const String _notePdfAnchorKey = 'pdfAnchor';

  /// סימוני המרקר מהגיבוי; false כשלא שוחזרו, ושאר השחזור ממשיך בכל מקרה.
  /// סימון מקומי שאינו בגיבוי נשאר, ובמיזוג גם סימון מקומי שנערך אחריו.
  static Future<bool> _restoreMarker(
    _MarkerSection section, {
    required bool keepNewerLocal,
    BackupImportCounts? counts,
  }) async {
    final data = section.data;
    if (data == null) {
      _logger.warning('Marker section was not restored: ${section.error}');
      return false;
    }
    try {
      final written = await MarkerRepository().restoreBackup(
        data.highlights,
        keepNewerLocal: keepNewerLocal,
        importedLegacy: data.importedLegacy,
      );
      counts?.markerHighlights += written;
      // הגיבוי אולי מספרייה בגרסה אחרת: נבדק מול הטקסט אחרי טעינת הספרייה.
      if (written > 0) {
        MarkerLibraryCheck.recordLibraryUpdate(const [], all: true);
      }
      return true;
    } catch (error, stackTrace) {
      _logger.warning(
        'Marker section was not restored: $error',
        error,
        stackTrace,
      );
      return false;
    }
  }

  /// Restore notes to SQLite database.
  ///
  /// מחזיר את מספר ההערות שקובץ הגיבוי אינו יכול לבטא להן עיגון (ראה
  /// [_restoreNoteAnchoredAsBefore]) — הן תסומנה על כל השורה במקום על המילים.
  static Future<int> _restoreNotes(
    List<Map<String, dynamic>> notesData, {
    BackupImportCounts? counts,
  }) async {
    final database = PersonalNotesDatabase.instance;
    var anchorlessNotes = 0;
    // כתיבה בטרנזקציה אחת: commit לכל הערה עולה כחצי מילישנייה ותוקע את ה-UI.
    final toWrite = <String, PersonalNote>{};

    for (final entry in notesData) {
      try {
        final bookId = (entry['bookId'] as String?)?.trim();
        if (bookId == null || bookId.isEmpty) {
          continue;
        }

        if (entry.containsKey('notes')) {
          final notesList = entry['notes'] as List<dynamic>;
          for (final noteData in notesList) {
            try {
              final json = noteData as Map<String, dynamic>;
              var note = PersonalNote.fromJson(json);
              final missingWordAnchor = !json.containsKey(_noteAnchorKey);
              final missingPdfAnchor = !json.containsKey(_notePdfAnchorKey);
              if (missingWordAnchor || missingPdfAnchor) {
                note = await _restoreNoteAnchoredAsBefore(
                  database,
                  note,
                  pendingNote: toWrite[note.id],
                  preserveWordAnchor: missingWordAnchor,
                  preservePdfAnchor: missingPdfAnchor,
                );
              }
              if (!json.containsKey('tags')) {
                final existing =
                    toWrite[note.id] ?? await database.getNote(note.id);
                if (existing != null) note = note.copyWith(tags: existing.tags);
              }
              if (missingWordAnchor &&
                  !note.isWordAnchored &&
                  note.pdfAnchor == null) {
                anchorlessNotes++;
              }
              if (counts != null) {
                // בייבוא ממזג אין לדרוס הערה מקומית או ממתינה חדשה יותר.
                final existing =
                    toWrite[note.id] ?? await database.getNote(note.id);
                if (existing != null &&
                    !note.updatedAt.isAfter(existing.updatedAt)) {
                  continue;
                }
                if (!toWrite.containsKey(note.id)) {
                  if (existing == null) {
                    counts.notes++;
                  } else {
                    counts.notesUpdated++;
                  }
                }
              }
              toWrite[note.id] = note;
            } catch (e) {
              _logger.warning('Failed to restore single note from backup: $e');
            }
          }
        }
      } catch (e) {
        _logger.warning('Failed to restore note entry: $e');
      }
    }

    try {
      await database.batchInsertNotes(toWrite.values.toList(), replace: true);
    } catch (e) {
      _logger.warning('Failed to write restored notes: $e');
    }

    return anchorlessNotes;
  }

  /// משמר עוגן קיים כששדות העיגון חסרים בגיבוי; `null` מפורש מכובד.
  static Future<PersonalNote> _restoreNoteAnchoredAsBefore(
    PersonalNotesDatabase database,
    PersonalNote note, {
    PersonalNote? pendingNote,
    required bool preserveWordAnchor,
    required bool preservePdfAnchor,
  }) async {
    try {
      final existing = pendingNote ?? await database.getNote(note.id);
      if (existing == null) return note;
      var restored = note;
      if (preserveWordAnchor && existing.isWordAnchored) {
        restored = restored.copyWith(
          anchorText: existing.anchorText,
          anchorPrefix: existing.anchorPrefix,
          anchorSuffix: existing.anchorSuffix,
          anchorStart: existing.anchorStart,
          anchorEnd: existing.anchorEnd,
          evidence: existing.evidence,
        );
      }
      // אותו כלל כמו בייבוא ממנהל ההערות: שדה חסר אינו מבטל נקודה מקומית,
      // אך שינוי המקור או המיקום אינו רשאי להוריש את העוגן הישן.
      if (preservePdfAnchor &&
          existing.pdfAnchor != null &&
          note.bookId == existing.bookId &&
          note.lineNumber == existing.lineNumber &&
          note.displayTitle == existing.displayTitle &&
          note.status == existing.status &&
          (note.hasLocation ||
              note.lastKnownLineNumber == existing.lastKnownLineNumber)) {
        restored = restored.copyWith(pdfAnchor: existing.pdfAnchor);
      }
      return restored;
    } catch (e) {
      _logger.warning('Failed to preserve anchor for note ${note.id}: $e');
      return note;
    }
  }

  // storage.get מטמיע את הערך כמות שהוא בסקריפט של ה-WebView, וערך שאינו JSON
  // היה משאיר את קריאת התוסף תלויה. כל כתיבה אחרת למחסן עוברת jsonEncode.
  static bool _isRestorableKV(Map row) {
    if (row['namespace'] != kDefaultStorageNamespace) return true;
    final value = row['value_json'];
    if (value is! String) return false;
    try {
      jsonDecode(value);
      return true;
    } on FormatException {
      return false;
    }
  }

  // כשל בתוסף אחד מדווח כשחזור חלקי בלי למנוע שחזור של שאר התוספים.
  static Future<({bool hadFailures, int restored, Set<String> restoredIds})>
  _restorePlugins(
    List<Map<String, dynamic>> pluginsData,
    List<BackupStore> stores, {
    BackupImportCounts? counts,
  }) async {
    final db = PluginSystemDatabase.instance;
    var hadFailures = false;
    var restored = 0;
    final restoredIds = <String>{};

    // בייבוא ממזג תוסף שכבר מותקן כאן אינו נדרס: ההתקנה המקומית עשויה להיות
    // חדשה יותר, והנתונים שלה (kvStore) הם של המשתמש הזה.
    final installedIds = counts == null
        ? const <String>{}
        : (await db.getAllInstalledPlugins()).map((p) => p.pluginId).toSet();

    for (final entry in pluginsData) {
      try {
        final installation = (entry['installation'] as Map)
            .cast<String, dynamic>();
        final pluginId = installation['plugin_id'] as String;
        if (installedIds.contains(pluginId)) {
          restoredIds.add(pluginId);
          continue;
        }
        // המזהה מגיע מקובץ הגיבוי ומרכיב נתיב שנמחק ב-recursive; מזהה כמו `..`
        // היה מוחק תיקייה שרירותית.
        if (!PluginManifestValidator.isValidPluginId(pluginId)) {
          throw Exception('מזהה תוסף לא תקין בגיבוי: $pluginId');
        }

        final installPath = await AppPaths.getPluginInstallPath(pluginId);
        // A backup file is untrusted input: the plugin comes back as a disabled
        // packaged install, and runs only once the user enables it.
        installation
          ..['install_path'] = installPath
          ..['enabled'] = 0
          ..['source_type'] = 'packaged'
          ..['dev_root_path'] = null;
        final plugin = InstalledPlugin.fromDbMap(installation);
        await PluginManifestValidator.validateManifest(
          manifest: plugin.manifest,
          directoryPath: installPath,
          skipAppVersionValidation: true,
          skipFileValidation: true,
        );

        // קבצים מגיבוי אינם ארכיון שהחנות חתמה עליו: אין סימון אמון.
        await PluginTrustStore.instance.forget(pluginId);
        // כתיבת קבצי התוסף (דריסת התקנה קיימת אם יש).
        await _restoreDirFromBackup(
          installPath,
          (entry['files'] as Map?)?.cast<String, dynamic>() ?? const {},
          stores,
        );

        // כתיבת נתוני התוסף.
        final dataPath = await AppPaths.getPluginDataPath(pluginId);
        await _restoreDirFromBackup(
          dataPath,
          (entry['data'] as Map?)?.cast<String, dynamic>() ?? const {},
          stores,
        );

        // רשומת ההתקנה.
        await db.insertOrUpdatePlugin(plugin);

        // הרשאות רשת והפעלה ברקע דורשות אישור מקומי אחרי שחזור.
        // הרשאות נתיבים ב-_internal שייכות למכשיר שממנו נוצר הגיבוי.
        final declared = plugin.manifest.permissions.toSet()
          ..remove(pluginNetworkAccessPermission)
          ..remove('network.localhost')
          ..remove(pluginRunOnStartupPermission);
        await db.importPluginAuxData(pluginId, {
          'permissions': [
            for (final row in entry['permissions'] as List? ?? const [])
              if (declared.contains((row as Map)['permission'])) row,
          ],
          'kvStore': [
            for (final row in entry['kvStore'] as List? ?? const [])
              if ((row as Map)['namespace'] !=
                      PluginUserFolderGrants.namespace &&
                  _isRestorableKV(row))
                row,
          ],
          'publishedRecords': entry['publishedRecords'],
        });

        restored++;
        restoredIds.add(pluginId);
        counts?.plugins++;
      } catch (e) {
        _logger.warning('Failed to restore plugin entry: $e');
        hadFailures = true;
      }
    }

    return (
      hadFailures: hadFailures,
      restored: restored,
      restoredIds: restoredIds,
    );
  }

  /// כותב קבצים מגיבוי לתיקייה, אחרי ניקוי תוכן קודם. הערכים הם base64
  /// מוטמע (v1) או הפניית blob במחסן (v2) — לפי הקידומת `sha256:`.
  /// נתיבים שמורים עם מפריד `/` ומומרים למפריד המקומי בשחזור.
  ///
  /// blob חסר או פגום מכשיל את שחזור התוסף כולו (חריגה) — עדיף תוסף מדולג
  /// ומדווח מאשר תוסף משוחזר-חלקית ושבור בשקט.
  static Future<void> _restoreDirFromBackup(
    String dirPath,
    Map<String, dynamic> files,
    List<BackupStore> stores,
  ) async {
    // כל התוכן נקרא וכל הנתיבים מאומתים לפני מחיקת התיקייה הקיימת —
    // store חסר/פגום או נתיב לא בטוח (path traversal, רכיבי `..` בגיבוי
    // פגום/זדוני) מכשילים את השחזור בלי להשאיר את המשתמש בלי ההתקנה הקודמת.
    final normalizedRoot = p.normalize(dirPath);
    final resolved = <String, List<int>>{};
    for (final fileEntry in files.entries) {
      final targetPath = p.normalize(
        p.joinAll([dirPath, ...fileEntry.key.split('/')]),
      );
      if (!p.isWithin(normalizedRoot, targetPath)) {
        throw Exception('נתיב לא בטוח בגיבוי התוסף: ${fileEntry.key}');
      }
      final value = fileEntry.value as String;
      List<int>? bytes;
      if (BackupStore.isHashRef(value)) {
        for (final store in stores) {
          bytes = await store.getBytes(value);
          if (bytes != null) break;
        }
        if (bytes == null) {
          throw Exception('קובץ חסר במחסן הגיבוי: ${fileEntry.key} ($value)');
        }
      } else {
        bytes = base64Decode(value);
      }
      resolved[targetPath] = bytes;
    }

    final dir = Directory(dirPath);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    if (resolved.isEmpty) return;
    await dir.create(recursive: true);

    for (final fileEntry in resolved.entries) {
      try {
        final file = File(fileEntry.key);
        await file.parent.create(recursive: true);
        await file.writeAsBytes(fileEntry.value);
      } catch (e) {
        _logger.warning('Failed to restore plugin file ${fileEntry.key}: $e');
      }
    }
  }

  /// Restore workspaces
  /// [counts] לא ריק = ייבוא ממזג: השולחנות המיובאים נוספים בסוף הרשימה,
  /// והשולחן הפעיל אינו זז (ראה [BackupImportMerge.workspacesToAdd]).
  static Future<void> _restoreWorkspaces(
    List<Map<String, dynamic>> workspacesData,
    Object? currentWorkspace, {
    BackupImportCounts? counts,
  }) async {
    final repo = WorkspaceRepository();
    final workspaces = workspacesData
        .map((data) => Workspace.fromJson(data))
        .toList();
    if (counts != null) {
      final (existing, _) = await repo.loadWorkspaces();
      final toAdd = BackupImportMerge.workspacesToAdd(existing, workspaces);
      if (toAdd.isEmpty) return;
      counts.workspaces += toAdd.length;
      await repo.mutateWorkspaces(
        (current) => [
          ...current,
          ...BackupImportMerge.workspacesToAdd(current, workspaces),
        ],
      );
      return;
    }
    final currentId = _resolveCurrentWorkspaceId(
      workspaces: workspaces,
      currentWorkspace: currentWorkspace,
    );
    await repo.replaceWorkspaces(workspaces, currentId);
  }

  /// שחזור הטאבים הפתוחים (ראה [_backupOpenTabs]). גיבוי בלעדיהם משאיר את
  /// הטאבים הקיימים — עדיף מלרוקן את המסך על סמך מה שאין בקובץ.
  static Future<void> _restoreOpenTabs(Map<String, dynamic>? openTabs) async {
    if (openTabs == null) return;
    await TabsRepository().importRaw(openTabs);
  }

  static String? _resolveCurrentWorkspaceId({
    required List<Workspace> workspaces,
    required Object? currentWorkspace,
  }) {
    if (currentWorkspace is String &&
        workspaces.any((w) => w.id == currentWorkspace)) {
      return currentWorkspace;
    }

    if (currentWorkspace is int &&
        currentWorkspace >= 0 &&
        currentWorkspace < workspaces.length) {
      return workspaces[currentWorkspace].id;
    }

    return workspaces.isNotEmpty ? workspaces.first.id : null;
  }

  /// Restore Shamor Zachor data - restores ALL backed up keys.
  /// Returns true if the section was skipped (Hive box not open).
  static Future<bool> _restoreShamorZachor(
    Map<String, dynamic> shamorZachorData, {
    BackupImportCounts? counts,
  }) async {
    if (!Hive.isBoxOpen(HiveCache.keyName)) {
      _logger.warning(
        '_restoreShamorZachor: Hive box not open — skipping (partial restore)',
      );
      return true;
    }
    final box = Hive.box<dynamic>(HiveCache.keyName);

    if (counts != null) {
      final local = {
        for (final key in box.keys.where(
          (k) => k.toString().startsWith('sz:'),
        ))
          key.toString(): box.get(key),
      };
      final merged = BackupImportMerge.mergeShamorZachor(
        local,
        shamorZachorData,
      );
      counts.shamorZachorBooks += merged.addedBooks;
      // שומר את המיזוג המקומי לפני שחלון אחר יכול לפרסם סימון חדש.
      await box.putAll(merged.toWrite);
      return false;
    }

    await box.putAll({
      for (final entry in shamorZachorData.entries)
        if (entry.value != null) entry.key: entry.value,
    });
    return false;
  }

  static const _kLastPartialAutoBackupKey = 'key-last-partial-auto-backup';
  static const _kPartialRetryMinutes = 60;

  /// Check if automatic backup is needed
  static Future<bool> shouldPerformAutoBackup() async {
    final frequency =
        Settings.getValue<String>('key-auto-backup-frequency') ?? 'weekly';
    if (frequency == 'none') return false;

    final lastBackup = Settings.getValue<String>('key-last-auto-backup');
    final now = DateTime.now();

    // Check normal schedule against the last successful full backup.
    // מועד לא-פרסבילי נחשב "אין גיבוי" — עדיף לגבות מלהפיל את בדיקת ההמלצה.
    final lastBackupDate = DateTime.tryParse(lastBackup ?? '');
    if (lastBackupDate != null) {
      final daysSince = now.difference(lastBackupDate).inDays;
      final dueAfterDays = switch (frequency) {
        'daily' => 1,
        'weekly' => 7,
        'monthly' => 30,
        _ => null,
      };
      if (dueAfterDays == null) return false;
      if (daysSince < dueAfterDays) return false;
    }

    // Cooldown: if a partial attempt happened recently, don't flood the folder
    final lastPartial = DateTime.tryParse(
      Settings.getValue<String>(_kLastPartialAutoBackupKey) ?? '',
    );
    if (lastPartial != null) {
      final minutesSince = now.difference(lastPartial).inMinutes;
      if (minutesSince < _kPartialRetryMinutes) return false;
    }

    return true;
  }

  /// מתגי סעיפי הגיבוי ([SettingsRepository.backupSectionKeys]).
  static const sectionSettingKeys = SettingsRepository.backupSectionKeys;

  static bool get includesAllSections =>
      sectionSettingKeys.every((key) => Settings.getValue<bool>(key) ?? true);

  static Future<void> includeAllSections() async {
    await Future.wait(
      sectionSettingKeys.map((key) => Settings.setValue<bool>(key, true)),
    );
  }

  /// Perform automatic backup
  static Future<void> performAutoBackup() async {
    final includeSettings =
        Settings.getValue<bool>('key-backup-settings') ?? true;
    final includeBookmarks =
        Settings.getValue<bool>('key-backup-bookmarks') ?? true;
    final includeHistory =
        Settings.getValue<bool>('key-backup-history') ?? true;
    final includeNotes = Settings.getValue<bool>('key-backup-notes') ?? true;
    final includeWorkspaces =
        Settings.getValue<bool>('key-backup-workspaces') ?? true;
    final includeShamorZachor =
        Settings.getValue<bool>('key-backup-shamor-zachor') ?? true;
    final includePlugins =
        Settings.getValue<bool>('key-backup-plugins') ?? true;

    // "שחזור מהגיבוי האחרון" בוחר בחדש ביותר, ולכן גיבוי של נתונים שנמחקו
    // מבחוץ לא יסתיר גיבוי שיש בו נתונים (issue #2610).
    final emptySections = await _emptyUserSections(
      bookmarks: includeBookmarks,
      history: includeHistory,
      notes: includeNotes,
      plugins: includePlugins,
    );
    if (emptySections.isNotEmpty && await _latestBackupHasAny(emptySections)) {
      _logger.warning(
        'Auto-backup skipped: no personal data, unlike the '
        'latest backup',
      );
      await Settings.setValue(
        'key-last-auto-backup',
        DateTime.now().toIso8601String(),
      );
      return;
    }

    final result = await createBackup(
      includeSettings: includeSettings,
      includeBookmarks: includeBookmarks,
      includeHistory: includeHistory,
      includeNotes: includeNotes,
      includeWorkspaces: includeWorkspaces,
      includeShamorZachor: includeShamorZachor,
      includePlugins: includePlugins,
      isAutoBackup: true,
    );

    // תוספים גדולים מדי אינם סיבה לנסות שוב: הם יידלגו בכל ניסיון, והגיבוי
    // המלא ביותר האפשרי כבר נשמר. רק כשל אמיתי מחזיר את הגיבוי לתור.
    if (result.oversizedPlugins.isNotEmpty) {
      _logger.warning(
        'Auto-backup excluded oversized plugins: '
        '${result.oversizedPlugins.join(", ")}',
      );
    }
    if (result.skippedSections.isNotEmpty) {
      _logger.warning(
        'Auto-backup partial — skipped: ${result.skippedSections.join(", ")} — will retry after ${_kPartialRetryMinutes}min cooldown',
      );
      await Settings.setValue(
        _kLastPartialAutoBackupKey,
        DateTime.now().toIso8601String(),
      );
      return;
    }

    await Settings.setValue(
      'key-last-auto-backup',
      DateTime.now().toIso8601String(),
    );

    // תחזוקה אחרי גיבוי מוצלח: רוטציה, מיזוג לארכיון וניקוי blobs יתומים.
    try {
      await BackupMaintenance.runMaintenance();
    } catch (e) {
      _logger.warning('Backup maintenance failed: $e');
    }
  }

  /// הסעיפים האישיים הנכללים, כשכולם ריקים; אחרת רשימה ריקה.
  /// התקנת תוסף והרשאותיו לבדן אינן נתוני משתמש.
  static Future<List<String>> _emptyUserSections({
    required bool bookmarks,
    required bool history,
    required bool notes,
    required bool plugins,
  }) async {
    if (bookmarks &&
        ((await _backupBookmarks()).isNotEmpty ||
            (await _backupBookmarkGroups()).isNotEmpty)) {
      return const [];
    }
    if (history && (await _backupHistory()).isNotEmpty) return const [];
    if (notes &&
        ((await PersonalNotesDatabase.instance.listBooksWithNotes())
                .isNotEmpty ||
            await MarkerRepository().countAll() > 0)) {
      return const [];
    }
    if (plugins) {
      final db = PluginSystemDatabase.instance;
      for (final plugin in await db.getAllInstalledPlugins()) {
        if (plugin.isDevelopment) continue;
        if (await db.hasPluginUserData(plugin.pluginId)) {
          return const [];
        }
        final data = Directory(
          await AppPaths.getPluginDataPath(plugin.pluginId),
        );
        if (await data.exists() &&
            await data
                .list(recursive: true, followLinks: false)
                .any((entity) => entity is File)) {
          return const [];
        }
      }
    }
    return [
      if (bookmarks) ...['bookmarks', 'bookmarkGroups'],
      if (history) 'history',
      if (notes) 'notes',
      if (plugins) 'plugins',
    ];
  }

  static bool _pluginHasUserData(Object? plugin) =>
      plugin is Map &&
      ['kvStore', 'publishedRecords', 'data'].any((key) {
        final value = plugin[key];
        return value is List && value.isNotEmpty ||
            value is Map && value.isNotEmpty;
      });

  /// האם בגיבוי החדש ביותר יש נתונים אישיים, לרבות תוכן תוספים.
  static Future<bool> latestBackupHasUserData() => _latestBackupHasAny(const [
    'bookmarks',
    'bookmarkGroups',
    'history',
    'notes',
    'plugins',
  ]);

  /// האם באחד מ-[sections] של הגיבוי החדש ביותר יש פריטים. קובץ פגום — לא.
  static Future<bool> _latestBackupHasAny(List<String> sections) async {
    final backups = await getAvailableBackups();
    if (backups.isEmpty) return false;
    final path = backups.first.path;
    try {
      return await Isolate.run(() {
        final data = json.decode(File(path).readAsStringSync());
        return data is Map &&
            sections.any((s) {
              final value = data[s];
              return value is List &&
                  (s == 'plugins'
                      ? value.any(_pluginHasUserData)
                      : value.isNotEmpty);
            });
      });
    } catch (_) {
      return false;
    }
  }

  /// Get list of available backups (ללא קובץ הארכיון)
  static Future<List<FileSystemEntity>> getAvailableBackups() async {
    final backupDir = await getBackupDirectory();
    final backups = await BackupMaintenance.listBackups(backupDir);
    return backups.map((b) => File(b.path)).toList();
  }

  /// נתיב קובץ הארכיון הממוזג, או null אם אינו קיים.
  static Future<String?> getArchivePathIfExists() async {
    final backupDir = await getBackupDirectory();
    final archive = File(p.join(backupDir, BackupMaintenance.archiveFileName));
    return await archive.exists() ? archive.path : null;
  }

  /// Analyzes the most recent backup and returns whether a new backup is recommended.
  static Future<BackupStatus> analyzeBackupStatus() async {
    try {
      final backups = await getAvailableBackups();
      if (backups.isEmpty) {
        return const BackupStatus(
          lastBackupDate: null,
          hasSignificantChanges: false,
        );
      }

      final latestFile = backups.first as File;
      final stat = await latestFile.stat();
      final backupDate = stat.modified;

      // Don't recommend again within 24 hours of the last backup
      if (DateTime.now().difference(backupDate).inHours < 24) {
        return BackupStatus(
          lastBackupDate: backupDate,
          hasSignificantChanges: false,
        );
      }

      Map<String, dynamic> backupData;
      try {
        // גיבוי של כמה MB חוסם את ה-UI עשרות ms בפתיחת לשונית "מערכת".
        backupData = await _decodeBackupFile(latestFile.path);
      } catch (_) {
        return BackupStatus(
          lastBackupDate: backupDate,
          hasSignificantChanges: false,
        );
      }

      final hasChanges = await _hasSignificantChanges(backupData, backupDate);
      return BackupStatus(
        lastBackupDate: backupDate,
        hasSignificantChanges: hasChanges,
      );
    } catch (e) {
      _logger.warning('Failed to analyze backup status: $e');
      return const BackupStatus(
        lastBackupDate: null,
        hasSignificantChanges: false,
      );
    }
  }

  static Future<bool> _hasSignificantChanges(
    Map<String, dynamic> backupData,
    DateTime backupDate,
  ) async {
    // Always recommend: any settings change
    if (_hasSettingsChanges(backupData)) return true;

    // Always recommend: workspace added
    if (await _hasWorkspaceAdded(backupData)) return true;

    // Always recommend: plugin added
    if (await _hasPluginAdded(backupData)) return true;

    // Threshold: shamor zachor changes
    if (_hasShamorZachorChanges(backupData)) return true;

    // Threshold: notes changes
    if (await _hasNotesChanges(backupData, backupDate)) return true;

    // Threshold: bookmarks/history after 1 week with >50% change
    if (DateTime.now().difference(backupDate).inDays >= 7 &&
        await _hasBookmarksHistoryChanges(backupData)) {
      return true;
    }

    return false;
  }

  static bool _hasSettingsChanges(Map<String, dynamic> backupData) {
    final backedUpSettings = backupData['settings'] as Map<String, dynamic>?;
    if (backedUpSettings == null) return false;
    for (final entry in backedUpSettings.entries) {
      final current = Settings.getValue(entry.key);
      if (current?.toString() != entry.value?.toString()) return true;
    }
    return false;
  }

  static Future<bool> _hasWorkspaceAdded(
    Map<String, dynamic> backupData,
  ) async {
    final backedUpWorkspaces = backupData['workspaces'] as List?;
    if (backedUpWorkspaces == null) return false;
    final (workspaces, _) = await WorkspaceRepository().loadWorkspaces();
    return workspaces.length > backedUpWorkspaces.length;
  }

  static Future<bool> _hasPluginAdded(Map<String, dynamic> backupData) async {
    final backedUpPlugins = backupData['plugins'] as List?;
    if (backedUpPlugins == null) return false;
    try {
      final db = PluginSystemDatabase.instance;
      final currentPlugins = await db.getAllInstalledPlugins();
      final currentCount = currentPlugins.where((p) => !p.isDevelopment).length;
      return currentCount > backedUpPlugins.length;
    } catch (_) {
      return false;
    }
  }

  /// גם סעיף המרקר מנותח ב-isolate של הפענוח: העתקתו ל-isolate אחר הייתה
  /// תוקעת את ה-UI כמו הניתוח עצמו (כ-0.7 שניות ל-50 אלף סימונים).
  static Future<({Map<String, dynamic> backupData, _MarkerSection? marker})>
  _decodeBackupForRestore(String path) => Isolate.run(() {
    final data =
        json.decode(File(path).readAsStringSync()) as Map<String, dynamic>;
    final section = data['marker'];
    return (
      backupData: data,
      marker: section is Map ? _parseMarkerSection(section) : null,
    );
  });

  static _MarkerSection _parseMarkerSection(Object section) {
    try {
      return (data: parseMarkerBackup(section), error: null);
    } catch (error) {
      // השגיאה עוברת כטקסט: לא כל אובייקט שגיאה ניתן להעברה בין isolates.
      return (data: null, error: '$error');
    }
  }

  // קובץ של עשרות MB מפוענח ב-isolate; התוצאה חוזרת ב-Isolate.exit בלי העתקה.
  static Future<Map<String, dynamic>> _decodeBackupFile(String path) =>
      Isolate.run(
        () =>
            json.decode(File(path).readAsStringSync()) as Map<String, dynamic>,
      );

  /// Checks if shamor zachor data changed meaningfully since the backup:
  /// new books added, a book newly marked, or a review cycle crossed 50% for any book.
  static bool _hasShamorZachorChanges(Map<String, dynamic> backupData) {
    final szBackup = backupData['shamorZachor'] as Map<String, dynamic>?;
    if (szBackup == null) return false;

    final backupProgressStr = szBackup['sz:progress_by_id'] as String?;
    final currentProgressStr = Settings.getValue<String>('sz:progress_by_id');
    if (backupProgressStr == null ||
        currentProgressStr == null ||
        currentProgressStr.isEmpty) {
      return false;
    }

    try {
      final backupProgress =
          json.decode(backupProgressStr) as Map<String, dynamic>;
      final currentProgress =
          json.decode(currentProgressStr) as Map<String, dynamic>;

      final backupBookIds = backupProgress.keys.toSet();

      // New books added
      if (currentProgress.keys.any((id) => !backupBookIds.contains(id))) {
        return true;
      }

      // Existing books: newly marked or 50% review threshold crossed
      for (final bookId in backupBookIds) {
        final backupRecord =
            backupProgress[bookId] as Map<String, dynamic>? ?? {};
        final currentRecord =
            currentProgress[bookId] as Map<String, dynamic>? ?? {};
        if (backupRecord['format'] != currentRecord['format'] ||
            backupRecord['source'] != currentRecord['source']) {
          return true;
        }
        if (currentRecord.containsKey('format') &&
            currentRecord['format'] != 'mishnah-v1') {
          if (json.encode(backupRecord) != json.encode(currentRecord)) {
            return true;
          }
          continue;
        }
        final backupBook = backupRecord['format'] == 'mishnah-v1'
            ? backupRecord['progress'] as Map<String, dynamic>? ?? {}
            : backupRecord;
        final currentBook = currentRecord['format'] == 'mishnah-v1'
            ? currentRecord['progress'] as Map<String, dynamic>? ?? {}
            : currentRecord;

        int backupLearn = 0, currentLearn = 0;
        int backupR1 = 0, currentR1 = 0;
        int backupR2 = 0, currentR2 = 0;
        int backupR3 = 0, currentR3 = 0;

        for (final page in backupBook.values) {
          if (page is Map) {
            if (page['learn'] == true) backupLearn++;
            if (page['review1'] == true) backupR1++;
            if (page['review2'] == true) backupR2++;
            if (page['review3'] == true) backupR3++;
          }
        }
        for (final page in currentBook.values) {
          if (page is Map) {
            if (page['learn'] == true) currentLearn++;
            if (page['review1'] == true) currentR1++;
            if (page['review2'] == true) currentR2++;
            if (page['review3'] == true) currentR3++;
          }
        }

        // Book newly started (was untouched, now has progress)
        if (backupLearn == 0 && currentLearn > 0) return true;

        // Any review cycle crossed the 50% threshold since backup
        final total = currentRecord['format'] == 'mishnah-v1'
            ? (currentRecord['unitReferences'] as Map?)?.length ?? 0
            : currentBook.length;
        if (total > 0) {
          final half = total * 0.5;
          if (backupR1 < half && currentR1 >= half) return true;
          if (backupR2 < half && currentR2 >= half) return true;
          if (backupR3 < half && currentR3 >= half) return true;
        }
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Checks if notes changed significantly since backup:
  /// 5 or more new notes, or 30%+ of previous notes edited.
  static Future<bool> _hasNotesChanges(
    Map<String, dynamic> backupData,
    DateTime backupDate,
  ) async {
    final backedUpNotesList = backupData['notes'] as List?;
    if (backedUpNotesList == null) return false;

    int backupNoteCount = 0;
    for (final entry in backedUpNotesList) {
      final notes = (entry as Map<String, dynamic>)['notes'] as List?;
      if (notes != null) backupNoteCount += notes.length;
    }

    try {
      final updateTimes = await PersonalNotesDatabase.instance
          .listNoteUpdateTimes();
      final currentNoteCount = updateTimes.length;
      final editedAfterBackup = updateTimes
          .where((t) => t.isAfter(backupDate))
          .length;

      // 5+ new notes
      if (currentNoteCount - backupNoteCount >= 5) return true;

      // 30%+ of previous notes edited
      if (backupNoteCount > 0 && editedAfterBackup >= backupNoteCount * 0.3) {
        return true;
      }
    } catch (_) {}

    return false;
  }

  /// Checks if bookmarks or history changed by more than half since backup (used after 1 week).
  static Future<bool> _hasBookmarksHistoryChanges(
    Map<String, dynamic> backupData,
  ) async {
    final backedUpBookmarks = backupData['bookmarks'] as List?;
    if (backedUpBookmarks != null) {
      try {
        final currentBookmarks = await BookmarkRepository().loadBookmarks();
        final backupCount = backedUpBookmarks.length;
        final currentCount = currentBookmarks.length;
        final diff = (currentCount - backupCount).abs();
        if (backupCount == 0 ? currentCount > 0 : diff > backupCount / 2) {
          return true;
        }
      } catch (_) {}
    }

    final backedUpHistory = backupData['history'] as List?;
    if (backedUpHistory != null) {
      try {
        final currentHistory = await HistoryRepository().loadHistory();
        final backupCount = backedUpHistory.length;
        final currentCount = currentHistory.length;
        final diff = (currentCount - backupCount).abs();
        if (backupCount == 0 ? currentCount > 0 : diff > backupCount / 2) {
          return true;
        }
      } catch (_) {}
    }

    return false;
  }
}

enum _UserBooksRestore { restored, missing, notReplaced }

/// סעיף המרקר אחרי ניתוח, או השגיאה שמנעה אותו.
typedef _MarkerSection = ({LegacyMarkerData? data, String? error});
