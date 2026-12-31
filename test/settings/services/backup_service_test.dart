import 'package:otzaria/plugins/services/plugin_user_folder_grants.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:logging/logging.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/repository/attached_libraries_repository.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_portability.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_probe.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/book_common/text_anchor/paragraph_evidence.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/user_state/pending_report_store.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/core/user_state/user_state_slot.dart';
import 'package:otzaria/core/user_state/window_session_store.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_group.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_tab_closures.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:otzaria/plugins/services/plugin_installation_lock.dart';
import 'package:otzaria/plugins/services/plugin_installer_service.dart';
import 'package:otzaria/plugins/services/plugin_trust_store.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/services/direct_error_report_service.dart';
import 'package:otzaria/services/sent_reports_counter.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/backup_service.dart';
import 'package:otzaria/tools/shamor_zachor/models/mishnah_progress_record.dart';
import 'package:otzaria/tools/shamor_zachor/models/progress_model.dart';
import 'package:otzaria/settings/services/backup/backup_import_merge.dart';
import 'package:otzaria/settings/services/backup/backup_store.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/workspaces/workspace_repository.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/workspaces/workspace.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../../shamor_zachor/helpers/mishnah_tracking_fixture.dart';
import '../../plugins/services/plugin_trust_token_test_support.dart';
import '../../models/direct_error_report_text_correction_test.dart'
    show buildCorrectionReport, trickyLine;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Box<dynamic> box;
  var userBookIndexDrops = 0;

  setUp(() async {
    userBookIndexDrops = 0;
    BackupService.dropUserBookIndexEntries = () async {
      userBookIndexDrops++;
      return true;
    };
    tempDir = await Directory.systemTemp.createTemp('backup_service_test_');
    Hive.init(tempDir.path);
    box = await Hive.openBox<dynamic>(HiveCache.keyName);
    // בלי אפיק חלונות, ולכן המשבצת היא של החלון היחיד.
    RunnerWindowChannel.debugSupportedOverride = false;
    UserStateDatabase.instance.overridePath(
      p.join(tempDir.path, 'user_state.db'),
    );
    await Settings.init(cacheProvider: HiveCache());
    await Settings.setValue<String>(
      SettingsRepository.keyBackupPath,
      p.join(tempDir.path, 'backups'),
    );
    await Settings.setValue<String>(
      SettingsRepository.keyDatabasesPath,
      p.join(tempDir.path, 'databases'),
    );
  });

  tearDown(() async {
    await PersonalNotesDatabase.instance.close();
    await Hive.close();
    // סוגר את חיבורי ה-DB כדי שמחיקת התיקייה תצליח (Windows נועל קבצים
    // פתוחים), ומאפס את ה-override של נתיב הנתונים.
    PluginSystemDatabase.instance.resetForTests();
    UserStateDatabase.instance.close();
    RunnerWindowChannel.debugSupportedOverride = null;
    AppPaths.debugOverrideDataRootPath(null);
    await tempDir.delete(recursive: true);
  });

  test('createBackup מגבה מפתחות sz דינמיים מה-Box', () async {
    await box.put('sz:future_key', ['a', 'b']);
    await box.put('sz:progress_data', '{"tracked":true}');
    await box.put('other:key', 'ignored');

    final result = await BackupService.createBackup(
      includeSettings: false,
      includeBookmarks: false,
      includeHistory: false,
      includeNotes: false,
      includeWorkspaces: false,
      includeShamorZachor: true,
      // includeUserOverrides: false,
      includePlugins: false,
    );

    expect(result.skippedSections, isEmpty);

    final backupJson = jsonDecode(
      await File(result.path).readAsString(),
    ) as Map<String, dynamic>;
    expect(backupJson['version'], '2.0');
    final shamorZachor = backupJson['shamorZachor'] as Map<String, dynamic>;

    expect(shamorZachor['sz:future_key'], ['a', 'b']);
    expect(shamorZachor['sz:progress_data'], '{"tracked":true}');
    expect(shamorZachor.containsKey('other:key'), isFalse);
  });

  // רשימת המפתחות ב-_backupSettings קשיחה; הטסט הזה הוא השומר שמונע השמטה של
  // התאמות הכלים (סדר, הסתרה, הצמדה) בגיבוי הבא.
  test('createBackup כולל את הגדרות הכלים ומשחזר אותן', () async {
    await Settings.setValue<String>(
      SettingsRepository.keyBuiltInToolsOrder,
      'builtin.gematria,builtin.calendar',
    );
    await Settings.setValue<String>(
      SettingsRepository.keyHiddenBuiltInToolIds,
      'builtin.notes',
    );
    await Settings.setValue<String>(
      SettingsRepository.keyBuiltInToolsPinnedToNavRail,
      'builtin.calendar',
    );

    final result = await BackupService.createBackup(
      includeSettings: true,
      includeBookmarks: false,
      includeHistory: false,
      includeNotes: false,
      includeWorkspaces: false,
      includeShamorZachor: false,
      includePlugins: false,
    );

    final settings =
        (jsonDecode(await File(result.path).readAsString())
                as Map<String, dynamic>)['settings']
            as Map<String, dynamic>;
    expect(
      settings[SettingsRepository.keyBuiltInToolsOrder],
      'builtin.gematria,builtin.calendar',
    );
    expect(
      settings[SettingsRepository.keyHiddenBuiltInToolIds],
      'builtin.notes',
    );
    expect(
      settings[SettingsRepository.keyBuiltInToolsPinnedToNavRail],
      'builtin.calendar',
    );

    await Settings.setValue<String>(
      SettingsRepository.keyBuiltInToolsOrder,
      '',
    );
    await BackupService.restoreFromBackup(result.path);

    expect(
      Settings.getValue<String>(
        SettingsRepository.keyBuiltInToolsOrder,
        defaultValue: '',
      ),
      'builtin.gematria,builtin.calendar',
    );
  });

  test('רשימת ההסתרות נכנסת לגיבוי ומשוחזרת ממנו (issue #1448)', () async {
    await const HiddenLibraryStore().save(
      const HiddenLibrarySelection(
        bookKeys: {'o__10__שמות'},
        categoryPaths: {'/תנ"ך/תורה'},
      ),
    );

    final result = await BackupService.createBackup(
      includeSettings: true,
      includeBookmarks: false,
      includeHistory: false,
      includeNotes: false,
      includeWorkspaces: false,
      includeShamorZachor: false,
      includePlugins: false,
    );

    final settings =
        (jsonDecode(await File(result.path).readAsString())
                as Map<String, dynamic>)['settings']
            as Map<String, dynamic>;
    expect(settings[SettingsRepository.keyHiddenBookKeys], '["o__10__שמות"]');
    expect(
      settings[SettingsRepository.keyHiddenCategoryPaths],
      '["/תנ\\"ך/תורה"]',
    );

    await const HiddenLibraryStore().save(const HiddenLibrarySelection());
    expect(const HiddenLibraryStore().load().isEmpty, isTrue);

    await BackupService.restoreFromBackup(result.path);

    final restored = const HiddenLibraryStore().load();
    expect(restored.bookKeys, {'o__10__שמות'});
    expect(restored.categoryPaths, {'/תנ"ך/תורה'});
    expect(const HiddenLibraryStore().hasPendingIndexReconciliation, isTrue);
    expect(
      BackupService.nonPortableSettingsKeys,
      containsAll([
        HiddenLibraryStore.pendingIndexReconciliationSetting,
        HiddenLibraryStore.pendingVisibilityIndexSetting,
      ]),
    );
  });

  test(
    'user_books.db נכנס לגיבוי כתמונת מצב ומשוחזר ממנו (issue #2189)',
    () async {
      final dbPath = await AppPaths.resolveUserBooksDbPath();
      // חיבור פתוח עם שינויים שעוד ב-WAL — כמו ה-holder בזמן גיבוי אוטומטי.
      final open = (await _openUserBooksDb())
        ..execute('PRAGMA journal_mode = WAL')
        ..execute('PRAGMA wal_autocheckpoint = 0')
        ..execute(
          "INSERT INTO line (bookId, lineIndex, content) VALUES (1, 0, 'ספר שקובצו נמחק')",
        );

      final result = await BackupService.createBackup(
        includeSettings: true,
        includeBookmarks: false,
        includeHistory: false,
        includeNotes: false,
        includeWorkspaces: false,
        includeShamorZachor: false,
        includePlugins: false,
      );
      expect(result.skippedSections, isNot(contains('userBooks')));
      final backup = jsonDecode(
        await File(result.path).readAsString(),
      ) as Map<String, dynamic>;
      expect(backup['userBooks'], isA<String>());

      open
        ..execute('DELETE FROM line')
        ..close();

      final restored = await BackupService.restoreFromBackup(result.path);
      expect(restored.skippedSections, isNot(contains('userBooks')));
      expect(restored.userBooksNotReplaced, isFalse);
      // אותו `uid:` עשוי לציין עכשיו ספר אחר — רשומות האינדקס נמחקות.
      expect(userBookIndexDrops, 1);
      expect(File('$dbPath-wal').existsSync(), isFalse);
      final db = sqlite3.sqlite3.open(dbPath);
      addTearDown(db.close);
      expect(db.select('SELECT content FROM line').single.values, [
        'ספר שקובצו נמחק',
      ]);
    },
  );

  test(
    'user_books.db נעול: השחזור מדווח שלא הוחלף, ולא כחסר בגיבוי',
    () async {
      final dbPath = await AppPaths.resolveUserBooksDbPath();
      final original = (await _openUserBooksDb())
        ..execute(
          "INSERT INTO line (bookId, lineIndex, content) VALUES (1, 0, 'מקורי')",
        );
      addTearDown(original.close);

      final result = await BackupService.createBackup(
        includeSettings: true,
        includeBookmarks: false,
        includeHistory: false,
        includeNotes: false,
        includeWorkspaces: false,
        includeShamorZachor: false,
        includePlugins: false,
      );
      final restored = await BackupService.restoreFromBackup(result.path);

      expect(restored.userBooksNotReplaced, isTrue);
      expect(restored.skippedSections, isNot(contains('userBooks')));
      expect(userBookIndexDrops, 0);
      expect(File('$dbPath.restore').existsSync(), isFalse);
    },
    // רק ב-Windows חיבור פתוח מונע את החלפת הקובץ.
    skip: !Platform.isWindows,
  );

  for (final defect in ['truncated', 'corrupt', 'schema']) {
    for (final stored in [false, true]) {
      test('גיבוי מסד $defect (${stored ? 'blob' : 'base64'}) '
          'אינו מחליף מסד פעיל ותקין', () async {
        addTearDown(UserBooksDatabaseHolder.instance.close);
        final dbPath = await AppPaths.resolveUserBooksDbPath();
        final original = await _openUserBooksDb();
        original.execute(
          "INSERT INTO line (bookId, lineIndex, content) VALUES (1, 0, 'מקורי')",
        );
        original.close();
        final repository = await UserBooksDatabaseHolder.instance.repository;
        final backup = await BackupService.createBackup(
          includeSettings: true,
          includeBookmarks: false,
          includeHistory: false,
          includeNotes: false,
          includeWorkspaces: false,
          includeShamorZachor: false,
          includePlugins: false,
        );
        final manifest = jsonDecode(
          await File(backup.path).readAsString(),
        ) as Map<String, dynamic>;
        var bytes = base64Decode(manifest['userBooks'] as String);
        switch (defect) {
          case 'truncated':
            bytes = bytes.sublist(0, 128);
          case 'corrupt':
            bytes[100] = 0xff;
          case 'schema':
            final other = File(p.join(tempDir.path, 'other.db'));
            sqlite3.sqlite3.open(other.path)
              ..execute('CREATE TABLE unrelated (value TEXT)')
              ..close();
            bytes = await other.readAsBytes();
        }
        manifest['userBooks'] = stored
            ? await BackupStore.forBackupDir(
                p.dirname(backup.path),
              ).putBytes(bytes)
            : base64Encode(bytes);
        await File(backup.path).writeAsString(jsonEncode(manifest));

        final restored = await BackupService.restoreFromBackup(backup.path);

        expect(restored.userBooksNotReplaced, isTrue);
        expect(userBookIndexDrops, 0);
        expect(
          UserBooksDatabaseHolder.instance.repositoryIfInitialized,
          same(repository),
        );
        expect(File('$dbPath.restore').existsSync(), isFalse);
        final db = sqlite3.sqlite3.open(dbPath);
        addTearDown(db.close);
        expect(db.select('SELECT content FROM line').single.values, ['מקורי']);
      });
    }
  }

  test('מפתחות ההסתרה מוצהרים ונכנסים גם במסלול הנסיגה (issue #1448)', () {
    // כש-Hive אינו פתוח הגיבוי אוסף את הרשימה המוצהרת בלבד. מפתח שאינו שם
    // נשמט מהגיבוי בשקט.
    expect(
      BackupService.fallbackSettingsKeys,
      containsAll([
        SettingsRepository.keyHiddenBookKeys,
        SettingsRepository.keyHiddenCategoryPaths,
      ]),
    );
    expect(
      BackupService.nonPortableSettingsKeys,
      isNot(contains(SettingsRepository.keyHiddenBookKeys)),
    );
  });

  test('restoreFromBackup משחזר טיפוסים ישירות ל-Hive', () async {
    final backupDir = Directory(p.join(tempDir.path, 'manual_backups'));
    await backupDir.create(recursive: true);
    final backupFile = File(p.join(backupDir.path, 'restore.json'));

    await backupFile.writeAsString(
      jsonEncode({
        'version': '1.0',
        'timestamp': '2026-04-24T00:00:00.000Z',
        'includes': {
          'settings': false,
          'bookmarks': false,
          'history': false,
          'notes': false,
          'workspaces': false,
          'shamorZachor': true,
          'userOverrides': false,
        },
        'shamorZachor': {
          'sz:future_key': ['a', 'b'],
          'sz:migration_completed': true,
        },
      }),
    );

    await BackupService.restoreFromBackup(backupFile.path);

    expect(box.get('sz:future_key'), ['a', 'b']);
    expect(box.get('sz:migration_completed'), isTrue);
  });

  test('שחזור אינו כותב אמון חנות או מפתח לא נייד אחר מקובץ גיבוי', () async {
    const pluginId = 'org.restored';
    final token = signTestTrustToken(
      uid: pluginId,
      sha256: _fakeSha,
      isVerified: true,
      iat: 5,
    );
    final backupFile = File(p.join(tempDir.path, 'crafted_trust.json'));
    await backupFile.writeAsString(
      jsonEncode({
        'version': '1.0',
        'timestamp': '2026-12-17T00:00:00.000Z',
        'includes': {'settings': true},
        'settings': {
          SettingsRepository.keyPluginStoreTrust: jsonEncode({
            'v': 2,
            'installed': {
              pluginId: {
                'version': '1.0.0',
                'sha256': _fakeSha,
                'token': token,
              },
            },
          }),
          SettingsRepository.keyPluginUsage: '{"v":1,"days":99}',
          SettingsRepository.keySearchFeedbackConsent: true,
          SettingsRepository.keyFontSize: 31.0,
        },
      }),
    );

    await BackupService.restoreFromBackup(backupFile.path);

    expect(Settings.getValue<double>(SettingsRepository.keyFontSize), 31.0);
    expect(box.get(SettingsRepository.keyPluginStoreTrust), isNull);
    expect(box.get(SettingsRepository.keyPluginUsage), isNull);
    expect(box.get(SettingsRepository.keySearchFeedbackConsent), isNull);
    final store = PluginTrustStore(publicKey: testTrustPublicKey);
    expect(await store.load(), isTrue);
    expect(store.artifactOf(pluginId), isNull);
    expect(store.marks, isEmpty);
  });

  test('restoreFromBackup משחזר currentWorkspace חדש לפי מזהה', () async {
    final backupDir = Directory(p.join(tempDir.path, 'workspace_backups'));
    await backupDir.create(recursive: true);
    final backupFile = File(
      p.join(backupDir.path, 'restore_workspace_id.json'),
    );

    const firstWorkspaceId = 'workspace-a';
    const secondWorkspaceId = 'workspace-b';

    await backupFile.writeAsString(
      jsonEncode({
        'version': '1.0',
        'timestamp': '2026-05-04T00:00:00.000Z',
        'includes': {
          'settings': false,
          'bookmarks': false,
          'history': false,
          'notes': false,
          'workspaces': true,
          'shamorZachor': false,
          'userOverrides': false,
        },
        'workspaces': [
          {
            'id': firstWorkspaceId,
            'name': 'ראשון',
            'tabs': [],
            'currentTab': 0,
          },
          {
            'id': secondWorkspaceId,
            'name': 'שני',
            'tabs': [],
            'currentTab': 0,
          },
        ],
        'currentWorkspace': secondWorkspaceId,
      }),
    );

    await BackupService.restoreFromBackup(backupFile.path);

    final (workspaces, currentWorkspaceId) = await WorkspaceRepository()
        .loadWorkspaces();
    expect(workspaces, hasLength(2));
    expect(currentWorkspaceId, secondWorkspaceId);
  });

  test('restoreFromBackup תומך ב-currentWorkspace ישן כאינדקס', () async {
    final backupDir = Directory(
      p.join(tempDir.path, 'workspace_backups_legacy'),
    );
    await backupDir.create(recursive: true);
    final backupFile = File(
      p.join(backupDir.path, 'restore_workspace_index.json'),
    );

    const firstWorkspaceId = 'workspace-a';
    const secondWorkspaceId = 'workspace-b';

    await backupFile.writeAsString(
      jsonEncode({
        'version': '1.0',
        'timestamp': '2026-05-04T00:00:00.000Z',
        'includes': {
          'settings': false,
          'bookmarks': false,
          'history': false,
          'notes': false,
          'workspaces': true,
          'shamorZachor': false,
          'userOverrides': false,
        },
        'workspaces': [
          {
            'id': firstWorkspaceId,
            'name': 'ראשון',
            'tabs': [],
            'currentTab': 0,
          },
          {
            'id': secondWorkspaceId,
            'name': 'שני',
            'tabs': [],
            'currentTab': 0,
          },
        ],
        'currentWorkspace': 1,
      }),
    );

    await BackupService.restoreFromBackup(backupFile.path);

    final (workspaces, currentWorkspaceId) = await WorkspaceRepository()
        .loadWorkspaces();
    expect(workspaces.map((workspace) => workspace.id), [
      firstWorkspaceId,
      secondWorkspaceId,
    ]);
    expect(currentWorkspaceId, secondWorkspaceId);
  });

  // ─── shouldPerformAutoBackup ───────────────────────────────────────────────
  group('shouldPerformAutoBackup', () {
    setUp(() async {
      await Settings.setValue<String>('key-auto-backup-frequency', 'weekly');
      await Settings.setValue<String?>('key-last-auto-backup', null);
      await Settings.setValue<String?>('key-last-partial-auto-backup', null);
    });

    test('מחזיר false כש-frequency הוא none', () async {
      await Settings.setValue<String>('key-auto-backup-frequency', 'none');
      expect(await BackupService.shouldPerformAutoBackup(), isFalse);
    });

    test('ברירת המחדל כשלא הוגדרה תדירות היא weekly', () async {
      await Settings.setValue<String?>('key-auto-backup-frequency', null);
      expect(await BackupService.shouldPerformAutoBackup(), isTrue);
      await Settings.setValue<String>(
        'key-last-auto-backup',
        DateTime.now().subtract(const Duration(days: 3)).toIso8601String(),
      );
      expect(await BackupService.shouldPerformAutoBackup(), isFalse);
      await Settings.setValue<String>(
        'key-last-auto-backup',
        DateTime.now().subtract(const Duration(days: 8)).toIso8601String(),
      );
      expect(await BackupService.shouldPerformAutoBackup(), isTrue);
    });

    test('מחזיר true כשאין גיבוי קודם (weekly)', () async {
      expect(await BackupService.shouldPerformAutoBackup(), isTrue);
    });

    test('מחזיר false כשגיבוי מלא לפני פחות מ-7 ימים (weekly)', () async {
      await Settings.setValue<String>(
        'key-last-auto-backup',
        DateTime.now().subtract(const Duration(days: 3)).toIso8601String(),
      );
      expect(await BackupService.shouldPerformAutoBackup(), isFalse);
    });

    test('מחזיר true כשגיבוי מלא לפני יותר מ-7 ימים (weekly)', () async {
      await Settings.setValue<String>(
        'key-last-auto-backup',
        DateTime.now().subtract(const Duration(days: 8)).toIso8601String(),
      );
      expect(await BackupService.shouldPerformAutoBackup(), isTrue);
    });

    test('מחזיר false כשגיבוי מלא לפני פחות מ-30 ימים (monthly)', () async {
      await Settings.setValue<String>('key-auto-backup-frequency', 'monthly');
      await Settings.setValue<String>(
        'key-last-auto-backup',
        DateTime.now().subtract(const Duration(days: 20)).toIso8601String(),
      );
      expect(await BackupService.shouldPerformAutoBackup(), isFalse);
    });

    test('מחזיר true כשגיבוי מלא לפני יותר מ-30 ימים (monthly)', () async {
      await Settings.setValue<String>('key-auto-backup-frequency', 'monthly');
      await Settings.setValue<String>(
        'key-last-auto-backup',
        DateTime.now().subtract(const Duration(days: 31)).toIso8601String(),
      );
      expect(await BackupService.shouldPerformAutoBackup(), isTrue);
    });

    test('מחזיר false אם partial cooldown פעיל (פחות משעה)', () async {
      await Settings.setValue<String>(
        'key-last-partial-auto-backup',
        DateTime.now().subtract(const Duration(minutes: 30)).toIso8601String(),
      );
      expect(await BackupService.shouldPerformAutoBackup(), isFalse);
    });

    test('מחזיר true אם partial cooldown פג (יותר משעה)', () async {
      await Settings.setValue<String>(
        'key-last-partial-auto-backup',
        DateTime.now().subtract(const Duration(minutes: 90)).toIso8601String(),
      );
      expect(await BackupService.shouldPerformAutoBackup(), isTrue);
    });
  });

  // ─── גיבוי ושחזור תוספים ───────────────────────────────────────────────────
  group('גיבוי ושחזור תוספים', () {
    setUp(() {
      AppPaths.debugOverrideDataRootPath(tempDir.path);
      PluginSystemDatabase.instance.resetForTests();
    });

    InstalledPlugin buildPlugin({
      required String id,
      required String installPath,
      String sourceType = 'packaged',
      String? devRootPath,
      List<String> permissions = const ['clipboard.read'],
    }) {
      final manifest = PluginManifest.fromJson({
        'id': id,
        'name': 'תוסף בדיקה',
        'version': '1.0.0',
        'entrypoint': 'index.html',
        'icon': 'assets/logo.png',
        'permissions': permissions,
      });
      return InstalledPlugin(
        pluginId: id,
        name: 'תוסף בדיקה',
        version: '1.0.0',
        installPath: installPath,
        entrypointPath: 'index.html',
        iconPath: 'assets/logo.png',
        enabled: true,
        pinned: true,
        manifest: manifest,
        installedAt: DateTime.parse('2026-01-01T00:00:00.000Z'),
        updatedAt: DateTime.parse('2026-01-02T00:00:00.000Z'),
        sourceType: sourceType,
        devRootPath: devRootPath,
      );
    }

    Future<({String path, List<String> skipped, List<String> oversized})>
    createPluginsBackup({
      bool isAutoBackup = false,
    }) async {
      final result = await BackupService.createBackup(
        includeSettings: false,
        includeBookmarks: false,
        includeHistory: false,
        includeNotes: false,
        includeWorkspaces: false,
        includeShamorZachor: false,
        // includeUserOverrides: false,
        includePlugins: true,
        isAutoBackup: isAutoBackup,
      );
      return (
        path: result.path,
        skipped: result.skippedSections,
        oversized: result.oversizedPlugins,
      );
    }

    /// יוצר תוסף מותקן עם קובץ התקנה וקובץ נתונים, ומחזיר את הנתיבים.
    Future<({String installPath, String dataPath})> installTestPlugin(
      String pluginId, {
      List<String> permissions = const ['clipboard.read'],
    }) async {
      final db = PluginSystemDatabase.instance;
      final installPath = await AppPaths.getPluginInstallPath(pluginId);
      await File(p.join(installPath, 'index.html')).create(recursive: true);
      await File(p.join(installPath, 'index.html')).writeAsString('original');
      final dataPath = await AppPaths.getPluginDataPath(pluginId);
      await File(p.join(dataPath, 'state.bin')).create(recursive: true);
      await File(p.join(dataPath, 'state.bin')).writeAsBytes([7, 7, 7]);
      await db.insertOrUpdatePlugin(
        buildPlugin(
          id: pluginId,
          installPath: installPath,
          permissions: permissions,
        ),
      );
      return (installPath: installPath, dataPath: dataPath);
    }

    test(
      'שחזור מגיבוי מקצה לקצה, רענון ועלייה אחריו: תוסף שחוזר מושבת '
      'אינו מוחק את הכרטיסיות שלו משולחנות העבודה (#7883 סבב 3, סעיף 5)',
      () async {
        const pluginId = 'restored.plugin';
        await installTestPlugin(pluginId);
        final backup = await createPluginsBackup();
        final json = jsonDecode(
          await File(backup.path).readAsString(),
        ) as Map<String, dynamic>;
        final workspace = Workspace(
          id: 'saved',
          name: 'שמור',
          tabs: [
            ToolTab(toolId: pluginId, title: 'תוסף', isPinned: true),
            ToolTab(toolId: 'builtin.calendar', title: 'לוח שנה'),
          ],
          isPinned: true,
        );
        (json['includes'] as Map)['workspaces'] = true;
        json['workspaces'] = [workspace.toJson()];
        json['currentWorkspace'] = 'saved';
        await File(backup.path).writeAsString(jsonEncode(json));
        // השבתה ישנה של אותו תוסף, מלפני השחזור: היא אינה חלה על השולחנות
        // שבגיבוי, כי שחזור אינו החלטה להשבית (#7883). נרשמת ביומן שבמסד
        // התוספים, כמו באפליקציה.
        await PluginSystemDatabase.instance.updatePluginEnabled(
          pluginId,
          false,
          recordTabClosure: true,
        );
        await PluginSystemDatabase.instance.deletePlugin(pluginId);
        PluginTabClosures.instanceForTesting = null;
        addTearDown(() => PluginTabClosures.instanceForTesting = null);
        final closures = PluginTabClosures.instance;
        await closures.refresh();
        final recordedBefore = closures.latestSeq;
        expect(recordedBefore, greaterThan(0));
        final window = PluginSystemBloc(repository: PluginRegistryRepository());
        addTearDown(window.close);
        Future<PluginSystemLoaded> load(PluginSystemBloc bloc) async {
          bloc.add(LoadPlugins());
          return await bloc.stream
                  .firstWhere((s) => s is PluginSystemLoaded)
                  .timeout(const Duration(seconds: 10))
              as PluginSystemLoaded;
        }

        await load(window);
        await BackupService.restoreFromBackup(backup.path);
        // רענון באותו חלון, ואז "עלייה": חלון חדש שקורא הכול מההתחלה.
        final refreshed = await load(window);
        final restart = PluginSystemBloc(
          repository: PluginRegistryRepository(),
        );
        addTearDown(restart.close);
        final restarted = await load(restart);
        await Future<void>.delayed(const Duration(milliseconds: 300));

        for (final state in [refreshed, restarted]) {
          final plugin = state.plugins.singleWhere(
            (p) => p.pluginId == pluginId,
          );
          expect(plugin.savedEnabled, isFalse);
        }
        // שחזור, רענון ועלייה אינם רושמים השבתה.
        await closures.refresh();
        expect(closures.latestSeq, recordedBefore);
        final (saved, _) = await WorkspaceRepository().loadWorkspaces();
        expect(
          saved.single.tabs.whereType<ToolTab>().map((t) => t.toolId),
          [pluginId, 'builtin.calendar'],
        );
      },
    );

    test('קבוצות תוספים נשמרות בגיבוי ומשוחזרות עם המזהים שלהן', () async {
      final db = PluginSystemDatabase.instance;
      await installTestPlugin('grouped.plugin');
      await db.createPluginGroup('לימוד', ['grouped.plugin']);
      await db.createPluginGroup('קבוצה ריקה', []);
      final original = await db.getPluginGroups();
      final backup = await createPluginsBackup();
      final json = jsonDecode(await File(backup.path).readAsString()) as Map;
      expect(json['pluginGroups'], original.map((g) => g.toJson()).toList());
      expect(json['pluginGroupScope'], ['grouped.plugin']);
      for (final group in original) {
        await db.deletePluginGroup(group.id);
      }

      final result = await BackupService.restoreFromBackup(backup.path);
      expect(result.skippedSections, isEmpty);
      expect(await db.getPluginGroups(), original);
    });

    test('קבוצות כלים נשמרות עם ההגדרות ולא עם התוספים', () async {
      final db = PluginSystemDatabase.instance;
      const order = 'builtin.gematria,builtin.calendar';
      await Settings.setValue(SettingsRepository.keyBuiltInToolsOrder, order);
      await db.createPluginGroup('עזרים', [
        'builtin.calendar',
        'builtin.gematria',
      ], section: PluginGroupSection.tools);
      final original = await db.getPluginGroups();
      final pluginsBackup = await createPluginsBackup();
      final pluginsJson =
          jsonDecode(await File(pluginsBackup.path).readAsString()) as Map;
      expect(pluginsJson['pluginGroups'], isEmpty);
      expect(pluginsJson.containsKey('toolGroups'), isFalse);

      final settingsBackup = await BackupService.createBackup(
        includeSettings: true,
        includeBookmarks: false,
        includeHistory: false,
        includeNotes: false,
        includeWorkspaces: false,
        includeShamorZachor: false,
        includePlugins: false,
      );
      final json =
          jsonDecode(await File(settingsBackup.path).readAsString()) as Map;
      expect(json['toolGroups'], original.map((g) => g.toJson()).toList());
      expect(
        (json['settings'] as Map)[SettingsRepository.keyBuiltInToolsOrder],
        order,
      );
      await db.deletePluginGroup(original.single.id);
      await Settings.setValue(SettingsRepository.keyBuiltInToolsOrder, '');

      await BackupService.restoreFromBackup(settingsBackup.path);
      expect(await db.getPluginGroups(), original);
      expect(
        Settings.getValue<String>(SettingsRepository.keyBuiltInToolsOrder),
        order,
      );
    });

    test('שחזור קבוצות כלים מבחין בין גיבוי ישן, מיזוג והחלפה', () async {
      final db = PluginSystemDatabase.instance;
      await db.createPluginGroup('תוספים מקומיים', []);
      await db.createPluginGroup('כלים מקומיים', [
        'builtin.calendar',
      ], section: PluginGroupSection.tools);
      await db.createPluginGroup(
        'תיקייה ריקה',
        [],
        section: PluginGroupSection.tools,
      );
      final original = await db.getPluginGroups();
      final file = File(p.join(tempDir.path, 'tool-groups.json'));
      final manifest = <String, Object>{
        'version': '1.0',
        'includes': {'settings': true},
        'settings': <String, Object>{},
      };

      await file.writeAsString(jsonEncode(manifest));
      await BackupService.restoreFromBackup(file.path);
      expect(await db.getPluginGroups(), original);

      manifest['toolGroups'] = [];
      await file.writeAsString(jsonEncode(manifest));
      await BackupService.restoreFromBackup(
        file.path,
        mode: BackupImportMode.merge,
      );
      expect(await db.getPluginGroups(), original);

      final result = await BackupService.restoreFromBackup(file.path);
      expect(result.skippedSections, isEmpty);
      expect(await db.getPluginGroups(), [original.first]);
    });

    test('שדה קבוצות כלים פגום מדווח ומשאיר את הקבוצות המקומיות', () async {
      final db = PluginSystemDatabase.instance;
      await db.createPluginGroup('תוספים מקומיים', []);
      await db.createPluginGroup('כלים מקומיים', [
        'builtin.calendar',
      ], section: PluginGroupSection.tools);
      final original = await db.getPluginGroups();
      final file = File(p.join(tempDir.path, 'invalid-tool-groups.json'));
      final invalidGroup = PluginGroup(
        id: 'other-section',
        name: 'קבוצה בסעיף שגוי',
        pluginIds: [],
      );
      final collidingGroup = PluginGroup(
        id: original.first.id,
        name: 'קבוצה עם מזהה תפוס',
        pluginIds: [],
        section: PluginGroupSection.tools,
      );

      for (final invalid in [
        false,
        [invalidGroup.toJson()],
        [collidingGroup.toJson()],
      ]) {
        await file.writeAsString(
          jsonEncode({
            'version': '1.0',
            'includes': {'settings': true},
            'settings': <String, Object>{},
            'toolGroups': invalid,
          }),
        );
        final result = await BackupService.restoreFromBackup(file.path);
        expect(result.skippedSections, ['settings']);
        expect(await db.getPluginGroups(), original);
      }
    });

    for (final automatic in [false, true]) {
      test(
        'כשל קריאת קבוצות כלים מדווח בגיבוי ${automatic ? 'אוטומטי' : 'ידני'} '
        'ושאר ההגדרות משוחזרות',
        () async {
          final db = PluginSystemDatabase.instance;
          await db.createPluginGroup('עזרים', [
            'builtin.calendar',
          ], section: PluginGroupSection.tools);
          final connection = await db.database;
          connection.execute(
            'ALTER TABLE builtin_tool_group_member '
            'RENAME TO unavailable_tool_group_member',
          );
          await Settings.setValue<double>(SettingsRepository.keyFontSize, 31);

          late String backupPath;
          if (automatic) {
            for (final key in BackupService.sectionSettingKeys) {
              await Settings.setValue<bool>(
                key,
                key == SettingsRepository.keyBackupSettings,
              );
            }
            const previousSuccess = '2020-01-01T00:00:00.000Z';
            await Settings.setValue('key-last-auto-backup', previousSuccess);
            await BackupService.performAutoBackup();
            backupPath =
                (await BackupService.getAvailableBackups()).single.path;
            expect(
              Settings.getValue<String>('key-last-auto-backup'),
              previousSuccess,
            );
            expect(
              Settings.getValue<String>('key-last-partial-auto-backup'),
              isNotNull,
            );
          } else {
            final backup = await BackupService.createBackup(
              includeSettings: true,
              includeBookmarks: false,
              includeHistory: false,
              includeNotes: false,
              includeWorkspaces: false,
              includeShamorZachor: false,
              includePlugins: false,
            );
            backupPath = backup.path;
            expect(backup.skippedSections, ['settings']);
          }
          final json = jsonDecode(await File(backupPath).readAsString()) as Map;
          expect(json['partial_sections'], ['settings']);
          expect(json.containsKey('toolGroups'), isFalse);
          expect(json['settingsSource'], 'box');
          expect((json['settings'] as Map)[SettingsRepository.keyFontSize], 31);

          await Settings.setValue<double>(SettingsRepository.keyFontSize, 21);
          final restored = await BackupService.restoreFromBackup(backupPath);
          expect(restored.skippedSections, ['settings']);
          expect(restored.hasLegacyPartialSettings, isFalse);
          expect(Settings.getValue<double>(SettingsRepository.keyFontSize), 31);
        },
      );
    }

    test(
      'ייבוא קבוצות אינו דורס ארגון מקומי או מכפיל קבוצות בייבוא חוזר',
      () async {
        final db = PluginSystemDatabase.instance;
        await installTestPlugin('grouped.plugin');
        await db.createPluginGroup('מקור', ['grouped.plugin']);
        final source = (await db.getPluginGroups()).single;
        final backup = await createPluginsBackup();
        await installTestPlugin('local.plugin');
        await db.updatePluginGroup(
          PluginGroup(
            id: source.id,
            name: 'שם מקומי',
            pluginIds: ['local.plugin'],
          ),
        );
        await db.createPluginGroup('בחירה מקומית', ['grouped.plugin']);
        final local = await db.getPluginGroups();

        await BackupService.restoreFromBackup(
          backup.path,
          mode: BackupImportMode.merge,
        );
        await BackupService.restoreFromBackup(
          backup.path,
          mode: BackupImportMode.merge,
        );
        expect(await db.getPluginGroups(), local);
      },
    );

    test('ייבוא קבוצות ממזג מפרסם מצב מעודכן לחלון אחר', () async {
      final db = PluginSystemDatabase.instance;
      await installTestPlugin('grouped.plugin');
      await db.createPluginGroup('מקור', ['grouped.plugin']);
      final original = (await db.getPluginGroups()).single;
      final backup = await createPluginsBackup();
      await db.deletePluginGroup(original.id);

      final observer = PluginRegistryRepository();
      final update = Completer<PluginGroupsSnapshot>();
      final subscription = PluginRegistryRepository.groupChanges.listen(
        (_) => update.complete(observer.getPluginGroupsSnapshot()),
      );
      addTearDown(subscription.cancel);
      await BackupService.restoreFromBackup(
        backup.path,
        mode: BackupImportMode.merge,
      );
      final snapshot = await update.future.timeout(const Duration(seconds: 2));
      expect(snapshot.groups, [original]);
      expect(snapshot.userOrders, {'grouped.plugin': null});
    });

    test('גיבוי ישן ללא קבוצות משאיר את הקבוצות המקומיות', () async {
      final db = PluginSystemDatabase.instance;
      await installTestPlugin('grouped.plugin');
      final backup = await createPluginsBackup();
      final json = jsonDecode(
        await File(backup.path).readAsString(),
      ) as Map<String, dynamic>;
      json
        ..remove('pluginGroups')
        ..remove('pluginGroupScope');
      await File(backup.path).writeAsString(jsonEncode(json));
      await db.createPluginGroup('מקומית', ['grouped.plugin']);
      final before = await db.getPluginGroups();

      await BackupService.restoreFromBackup(backup.path);
      expect(await db.getPluginGroups(), before);
    });

    test('ייבוא ממזג שומר התקנה שהושלמה בזמן השחזור', () async {
      const firstId = 'first.plugin';
      const secondId = 'second.plugin';
      final db = PluginSystemDatabase.instance;
      await installTestPlugin(firstId);
      await installTestPlugin(secondId);
      final backup = await createPluginsBackup();
      final backupFile = File(backup.path);
      final json = jsonDecode(await backupFile.readAsString()) as Map;
      (json['plugins'] as List).sort(
        (left, right) =>
            (left['installation']['plugin_id'] as String).compareTo(
              right['installation']['plugin_id'] as String,
            ),
      );
      await backupFile.writeAsString(jsonEncode(json));
      await db.deletePlugin(firstId);
      await db.deletePlugin(secondId);

      final firstRestored = PluginRegistryRepository.inventoryChanges.first;
      final newPath = p.join(tempDir.path, 'new-release');
      final installed = PluginInstallationLock.run(secondId, () async {
        await firstRestored.timeout(const Duration(seconds: 5));
        await db.insertOrUpdatePlugin(
          buildPlugin(id: secondId, installPath: newPath),
        );
        await db.setPluginKV(secondId, 'settings', 'local', 'true');
      });
      final result = await BackupService.restoreFromBackup(
        backup.path,
        mode: BackupImportMode.merge,
      );
      await installed;
      expect(result.added?.plugins, 1);
      expect((await db.getInstalledPlugin(secondId))?.installPath, newPath);
      expect(await db.getPluginKV(secondId, 'settings', 'local'), 'true');
    });

    test('תוסף ששחזורו נכשל שומר את שיוכו המקומי', () async {
      final db = PluginSystemDatabase.instance;
      await installTestPlugin('failed.plugin');
      await installTestPlugin('restored.plugin');
      await db.createPluginGroup('בגיבוי', ['failed.plugin']);
      final backup = await createPluginsBackup();
      await db.createPluginGroup('מקומית', [
        'failed.plugin',
        'restored.plugin',
      ]);
      final json = jsonDecode(
        await File(backup.path).readAsString(),
      ) as Map<String, dynamic>;
      final failed = (json['plugins'] as List).cast<Map>().singleWhere(
        (p) => (p['installation'] as Map)['plugin_id'] == 'failed.plugin',
      );
      failed['files'] = {'index.html': '%%%'};
      await File(backup.path).writeAsString(jsonEncode(json));

      final result = await BackupService.restoreFromBackup(backup.path);
      expect(result.skippedSections, contains('plugins'));
      final local = (await db.getPluginGroups()).singleWhere(
        (g) => g.name == 'מקומית',
      );
      expect(local.pluginIds, ['failed.plugin']);
    });

    test('משחזר תוסף packaged עם קבצים, נתונים, הרשאות ו-KV', () async {
      final db = PluginSystemDatabase.instance;
      const pluginId = 'test.plugin';

      final installPath = await AppPaths.getPluginInstallPath(pluginId);
      await File(p.join(installPath, 'index.html')).create(recursive: true);
      await File(
        p.join(installPath, 'index.html'),
      ).writeAsString('<html>hi</html>');
      await File(
        p.join(installPath, 'assets', 'logo.png'),
      ).create(recursive: true);
      await File(
        p.join(installPath, 'assets', 'logo.png'),
      ).writeAsBytes([1, 2, 3, 4]);

      final dataPath = await AppPaths.getPluginDataPath(pluginId);
      await File(p.join(dataPath, 'state.bin')).create(recursive: true);
      await File(p.join(dataPath, 'state.bin')).writeAsBytes([9, 9, 9]);

      await db.insertOrUpdatePlugin(
        buildPlugin(id: pluginId, installPath: installPath),
      );
      await db.setPermission(pluginId, 'clipboard.read', true);
      await db.setPluginKV(pluginId, 'settings', 'theme', '"dark"');

      final backup = await createPluginsBackup();
      expect(backup.skipped, isEmpty);

      // מחיקה מלאה — קבצים, נתונים ורשומות DB.
      await db.deletePlugin(pluginId);
      await Directory(installPath).delete(recursive: true);
      await Directory(dataPath).delete(recursive: true);

      await BackupService.restoreFromBackup(backup.path);

      // רשומת ההתקנה שוחזרה, עם install_path מחושב מחדש.
      final restored = await db.getInstalledPlugin(pluginId);
      expect(restored, isNotNull);
      expect(restored!.name, 'תוסף בדיקה');
      expect(restored.installPath, installPath);
      expect(restored.entrypointPath, 'index.html');

      // הקבצים והנתונים שוחזרו (כולל תת-תיקיות וקבצים בינאריים).
      expect(
        await File(p.join(installPath, 'index.html')).readAsString(),
        '<html>hi</html>',
      );
      expect(
        await File(p.join(installPath, 'assets', 'logo.png')).readAsBytes(),
        [1, 2, 3, 4],
      );
      expect(await File(p.join(dataPath, 'state.bin')).readAsBytes(), [
        9,
        9,
        9,
      ]);

      // הרשאות ו-KV שוחזרו.
      expect(await db.getPermission(pluginId, 'clipboard.read'), isTrue);
      expect(await db.getPluginKV(pluginId, 'settings', 'theme'), '"dark"');
    });

    test('שחזור ממתין להסרה שכבר התחילה, והתוסף המשוחזר נשאר', () async {
      const pluginId = 'restore.during.uninstall';
      final db = PluginSystemDatabase.instance;
      await installTestPlugin(pluginId);
      final approved = (await db.getInstalledPlugin(pluginId))!;
      final backup = await createPluginsBackup();
      final proceed = Completer<void>();
      final uninstalling = PluginInstallationLock.run(pluginId, () async {
        await proceed.future;
        return PluginInstallerService().uninstallPlugin(
          pluginId,
          approved: approved,
        );
      });
      final restoring = BackupService.restoreFromBackup(backup.path);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      proceed.complete();
      expect(await uninstalling, isTrue);
      await restoring;

      final restored = (await db.getInstalledPlugin(pluginId))!;
      expect(await Directory(restored.installPath).exists(), isTrue);
      expect(
        await PluginInstallerService().uninstallPlugin(
          pluginId,
          approved: approved,
        ),
        isFalse,
        reason: 'האישור התייחס להתקנה שלפני השחזור',
      );
      expect(await db.getInstalledPlugin(pluginId), isNotNull);
    });

    test(
      'תוסף משוחזר מגיבוי אינו יורש ארכיון רשום ולכן אין לו סימון',
      () async {
        const pluginId = 'trusted.plugin';
        const artifact = PluginArtifact(version: '1.0.0', sha256: _fakeSha);
        await installTestPlugin(pluginId);
        final backup = await createPluginsBackup();
        final trust = PluginTrustStore.instance;
        expect(await trust.load(), isTrue);
        await trust.recordInstall(
          pluginId,
          artifact,
          installPath: await AppPaths.getPluginInstallPath(pluginId),
        );

        await BackupService.restoreFromBackup(
          backup.path,
          mode: BackupImportMode.merge,
        );
        expect(trust.artifactOf(pluginId), artifact);

        await BackupService.restoreFromBackup(backup.path);
        expect(trust.artifactOf(pluginId), isNull);
        expect(trust.marks, isNot(contains(pluginId)));
      },
    );

    test('מדלג על תוספי development בגיבוי', () async {
      final db = PluginSystemDatabase.instance;
      final devPath = p.join(tempDir.path, 'dev_src');
      await Directory(devPath).create(recursive: true);

      await db.insertOrUpdatePlugin(
        buildPlugin(
          id: 'dev.plugin',
          installPath: devPath,
          sourceType: 'development',
          devRootPath: devPath,
        ),
      );
      await installTestPlugin('packaged.plugin');
      await db.createPluginGroup('מעורבת', [
        'packaged.plugin',
        'dev.plugin',
      ]);
      await db.createPluginGroup('פיתוח', ['dev.plugin']);

      final backup = await createPluginsBackup();
      final backupJson = jsonDecode(
        await File(backup.path).readAsString(),
      ) as Map;

      final installations = (backupJson['plugins'] as List).cast<Map>();
      expect(
        installations.single['installation']['plugin_id'],
        'packaged.plugin',
      );
      expect(backupJson['pluginGroupScope'], ['packaged.plugin']);
      final groups = (backupJson['pluginGroups'] as List).cast<Map>();
      expect(groups.single['name'], 'מעורבת');
      expect(groups.single['pluginIds'], ['packaged.plugin']);
    });

    // ה-plugin_id מגיע מקובץ הגיבוי ומרכיב נתיב שנמחק ב-recursive; `..` היה
    // מוחק את תיקיית האב של תיקיות התוספים.
    test('שחזור דוחה plugin_id זדוני ואינו מוחק תיקייה שרירותית', () async {
      const pluginId = 'evil.plugin';
      await installTestPlugin(pluginId);
      final backup = await createPluginsBackup();

      final dataRoot = Directory(
        p.dirname(await AppPaths.getPluginDataPath(pluginId)),
      );
      final bystander = File(p.join(dataRoot.path, 'bystander.txt'))
        ..writeAsStringSync('חייב לשרוד');

      final json = jsonDecode(
        await File(backup.path).readAsString(),
      ) as Map<String, dynamic>;
      final entry = (json['plugins'] as List).single as Map<String, dynamic>;
      (entry['installation'] as Map)['plugin_id'] = '..';
      await File(backup.path).writeAsString(jsonEncode(json));

      final result = await BackupService.restoreFromBackup(backup.path);

      expect(bystander.existsSync(), isTrue);
      expect(bystander.readAsStringSync(), 'חייב לשרוד');
      expect(dataRoot.existsSync(), isTrue);
      expect(result.skippedSections, contains('plugins'));
    });

    // A backup file is untrusted input: whatever it claims, the plugin comes
    // back as a disabled packaged install without grants it did not declare.
    test('restoring does not trust installation state from the file', () async {
      final db = PluginSystemDatabase.instance;
      const pluginId = 'trusted.plugin';
      final paths = await installTestPlugin(
        pluginId,
        permissions: [
          'clipboard.read',
          'network.access',
          'network.localhost',
          'app.run_on_startup',
        ],
      );
      await db.setPermission(pluginId, 'clipboard.read', true);
      await db.setPermission(pluginId, 'network.access', true);
      await db.setPermission(pluginId, 'network.localhost', true);
      await db.setPermission(pluginId, 'app.run_on_startup', true);
      await db.setPermission(pluginId, 'fs.user_files.write', true);
      await db.setPluginKV(pluginId, 'settings', 'theme', '"dark"');
      await db.setPluginKV(pluginId, 'default', 'valid', '{"a":[1]}');
      await db.setPluginKV(pluginId, 'default', 'broken', '{"a":');
      await db.setPluginKV(
        pluginId,
        PluginUserFolderGrants.namespace,
        'user_folder_grants',
        '{"C:\\Users":true}',
      );
      await db.publishRecord(
        pluginId,
        'test.records',
        'global',
        'sample',
        '{"value":1}',
        null,
      );
      final backup = await createPluginsBackup();

      final json = jsonDecode(
        await File(backup.path).readAsString(),
      ) as Map<String, dynamic>;
      final entry = (json['plugins'] as List).single as Map<String, dynamic>;
      (entry['installation'] as Map)
        ..['enabled'] = 1
        ..['source_type'] = 'development'
        ..['dev_root_path'] = tempDir.path
        ..['network_access_granted'] = 1
        ..['run_on_startup_granted'] = 1;
      await File(backup.path).writeAsString(jsonEncode(json));
      await db.deletePlugin(pluginId);
      await Directory(paths.installPath).delete(recursive: true);

      final result = await BackupService.restoreFromBackup(backup.path);

      final restored = (await db.getAllInstalledPlugins()).singleWhere(
        (plugin) => plugin.pluginId == pluginId,
      );
      expect(await db.getPermission(pluginId, 'network.access'), isNull);
      expect(await db.getPermission(pluginId, 'network.localhost'), isNull);
      expect(await db.getPermission(pluginId, 'app.run_on_startup'), isNull);
      expect(restored.enabled, isFalse);
      expect(restored.isDevelopment, isFalse);
      expect(restored.devRootPath, isNull);
      expect(restored.networkAccessGranted, isFalse);
      expect(restored.runOnStartupGranted, isFalse);
      expect(await db.getPermission(pluginId, 'clipboard.read'), isTrue);
      expect(
        await db.getPermission(pluginId, 'fs.user_files.write'),
        isNot(true),
      );
      expect(await db.getPluginKV(pluginId, 'settings', 'theme'), '"dark"');
      // storage.get מטמיע את הערך בסקריפט של ה-WebView, ולכן ערך שבור נזרק.
      expect(await db.getPluginKV(pluginId, 'default', 'valid'), '{"a":[1]}');
      expect(await db.getPluginKV(pluginId, 'default', 'broken'), isNull);
      expect(
        await db.getPluginKV(
          pluginId,
          PluginUserFolderGrants.namespace,
          'user_folder_grants',
        ),
        isNull,
      );
      expect(await db.getPublishedRecordsByType('test.records'), [
        '{"value":1}',
      ]);
      expect(result.restoredPlugins, 1);
    });

    test('ייבוא ממזג שומר הרשאות ונתונים של תוסף שכבר מותקן', () async {
      final db = PluginSystemDatabase.instance;
      const pluginId = 'existing.plugin';
      const permissions = [
        'clipboard.read',
        'network.access',
        'network.localhost',
        'app.run_on_startup',
      ];
      await installTestPlugin(pluginId, permissions: permissions);
      for (final permission in permissions) {
        await db.setPermission(pluginId, permission, true);
      }
      await db.setPluginKV(pluginId, 'settings', 'theme', '"backup"');
      final backup = await createPluginsBackup();
      await db.setPluginKV(pluginId, 'settings', 'theme', '"local"');

      final result = await BackupService.restoreFromBackup(
        backup.path,
        mode: BackupImportMode.merge,
      );

      expect(result.restoredPlugins, 0);
      expect(result.added?.plugins, 0);
      expect((await db.getAllInstalledPlugins()).single.enabled, isTrue);
      for (final permission in permissions) {
        expect(await db.getPermission(pluginId, permission), isTrue);
      }
      expect(await db.getPluginKV(pluginId, 'settings', 'theme'), '"local"');
    });

    test('גיבוי אינו עוקב אחרי symlink בתיקיית נתוני התוסף', () async {
      const pluginId = 'link.plugin';
      final paths = await installTestPlugin(pluginId);

      final outside = Directory(p.join(tempDir.path, 'outside_secret'))
        ..createSync(recursive: true);
      File(p.join(outside.path, 'secret.txt')).writeAsStringSync('סוד');
      try {
        Link(p.join(paths.dataPath, 'leak')).createSync(outside.path);
      } catch (_) {
        markTestSkipped('יצירת symlink אינה נתמכת בסביבה זו');
        return;
      }

      final backup = await createPluginsBackup();
      final json = jsonDecode(
        await File(backup.path).readAsString(),
      ) as Map<String, dynamic>;
      final entry = (json['plugins'] as List).single as Map<String, dynamic>;
      final data = (entry['data'] as Map).cast<String, dynamic>();

      expect(data.keys, contains('state.bin'));
      expect(data.keys.any((k) => k.contains('secret')), isFalse);
    });

    test('תוסף שחורג מתקרת הארכיון מדולג ומדווח כגדול מדי, לא ככשל '
        '(issue #4402)', () async {
      await installTestPlugin('small.plugin');
      BackupService.debugMaxPluginBytesOverride = 1; // כל תוסף חורג
      addTearDown(() => BackupService.debugMaxPluginBytesOverride = null);

      final backup = await createPluginsBackup();

      expect(backup.oversized, ['small.plugin']);
      expect(backup.skipped, isEmpty);
      final json = jsonDecode(
        await File(backup.path).readAsString(),
      ) as Map<String, dynamic>;
      expect(json['plugins'], isEmpty);
      // הקובץ עצמו מצהיר שחסרים בו תוספים, כדי שהשחזור ידווח על כך.
      expect(json['partial_sections'], ['plugins']);
    });

    test('גיבוי אוטומטי עם תוסף גדול מדי נחשב מלא: בלי ניסיון חוזר '
        '(issue #4402)', () async {
      await installTestPlugin('small.plugin');
      BackupService.debugMaxPluginBytesOverride = 1;
      addTearDown(() => BackupService.debugMaxPluginBytesOverride = null);
      await Settings.setValue<String?>('key-last-auto-backup', null);
      await Settings.setValue<String?>('key-last-partial-auto-backup', null);

      await BackupService.performAutoBackup();

      expect(
        Settings.getValue<String>('key-last-auto-backup'),
        isNotNull,
        reason: 'הגיבוי נרשם כהצלחה',
      );
      expect(
        Settings.getValue<String>('key-last-partial-auto-backup'),
        isNull,
        reason: 'לא נרשם כחלקי שמנסים שוב בכל עלייה',
      );
      expect(await BackupService.shouldPerformAutoBackup(), isFalse);
    });

    test(
      'שחזור מוחק הרשאות ו-KV שאינם בגיבוי (restore נאמן, לא merge)',
      () async {
        final db = PluginSystemDatabase.instance;
        const pluginId = 'merge.plugin';

        final installPath = await AppPaths.getPluginInstallPath(pluginId);
        await File(p.join(installPath, 'index.html')).create(recursive: true);
        await File(p.join(installPath, 'index.html')).writeAsString('x');

        await db.insertOrUpdatePlugin(
          buildPlugin(id: pluginId, installPath: installPath),
        );
        await db.setPermission(pluginId, 'clipboard.read', true);
        await db.setPluginKV(pluginId, 'settings', 'theme', '"dark"');

        final backup = await createPluginsBackup();

        // אחרי הגיבוי — מוסיפים הרשאה ו-KV שאינם קיימים בגיבוי.
        await db.setPermission(pluginId, 'network.access', true);
        await db.setPluginKV(pluginId, 'settings', 'lang', '"he"');

        await BackupService.restoreFromBackup(backup.path);

        // מה שהיה בגיבוי שוחזר.
        expect(await db.getPermission(pluginId, 'clipboard.read'), isTrue);
        expect(await db.getPluginKV(pluginId, 'settings', 'theme'), '"dark"');
        // מה שלא היה בגיבוי נמחק.
        expect(await db.getPermission(pluginId, 'network.access'), isNull);
        expect(await db.getPluginKV(pluginId, 'settings', 'lang'), isNull);
      },
    );

    test('שחזור מסמן "plugins" כדילוג כשתוסף נכשל בשחזור', () async {
      final db = PluginSystemDatabase.instance;
      const pluginId = 'broken.plugin';

      final installPath = await AppPaths.getPluginInstallPath(pluginId);
      await File(p.join(installPath, 'index.html')).create(recursive: true);
      await File(p.join(installPath, 'index.html')).writeAsString('x');

      await db.insertOrUpdatePlugin(
        buildPlugin(id: pluginId, installPath: installPath),
      );

      final backup = await createPluginsBackup();

      // משבשים את ה-manifest_json כך ש-InstalledPlugin.fromDbMap יזרוק
      // בעת השחזור (אחרי שתיקיית ההתקנה כבר נמחקה).
      final backupFile = File(backup.path);
      final backupJson =
          jsonDecode(await backupFile.readAsString()) as Map<String, dynamic>;
      final pluginEntry =
          (backupJson['plugins'] as List).first as Map<String, dynamic>;
      (pluginEntry['installation'] as Map)['manifest_json'] = 'not-json{';
      await backupFile.writeAsString(jsonEncode(backupJson));

      final skipped = (await BackupService.restoreFromBackup(
        backup.path,
      )).skippedSections;

      expect(
        skipped,
        contains('plugins'),
        reason: 'כשל בשחזור חייב להציג שחזור חלקי במקום דיווח-שווא',
      );
    });

    test(
      'גיבוי ידני עצמאי — קבצי תוספים מוטמעים כ-base64 ללא הפניות store',
      () async {
        const pluginId = 'manual.plugin';
        final paths = await installTestPlugin(pluginId);

        final backup = await createPluginsBackup();
        expect(backup.skipped, isEmpty);

        final backupJson = jsonDecode(
          await File(backup.path).readAsString(),
        ) as Map<String, dynamic>;
        final pluginEntry =
            (backupJson['plugins'] as List).first as Map<String, dynamic>;
        final allValues = [
          ...(pluginEntry['files'] as Map).values,
          ...(pluginEntry['data'] as Map).values,
        ];
        expect(allValues, isNotEmpty);
        for (final value in allValues) {
          expect(
            value,
            isNot(startsWith('sha256:')),
            reason: 'גיבוי ידני חייב להיות קובץ עצמאי בלי תלות במחסן',
          );
        }

        // הקובץ לבדו מספיק לשחזור — גם בלי תיקיית store ליד.
        final standalone = File(p.join(tempDir.path, 'copied_backup.json'));
        await File(backup.path).copy(standalone.path);
        await PluginSystemDatabase.instance.deletePlugin(pluginId);
        await Directory(paths.installPath).delete(recursive: true);
        await Directory(paths.dataPath).delete(recursive: true);

        final skipped = (await BackupService.restoreFromBackup(
          standalone.path,
        )).skippedSections;

        expect(skipped, isEmpty);
        expect(
          await File(p.join(paths.installPath, 'index.html')).readAsString(),
          'original',
        );
        expect(await File(p.join(paths.dataPath, 'state.bin')).readAsBytes(), [
          7,
          7,
          7,
        ]);
      },
    );

    test(
      'roundtrip גיבוי אוטומטי v2 — קבצים כהפניות store ושחזור מלא',
      () async {
        const pluginId = 'auto.plugin';
        final paths = await installTestPlugin(pluginId);

        final backup = await createPluginsBackup(isAutoBackup: true);
        expect(backup.skipped, isEmpty);

        final backupJson = jsonDecode(
          await File(backup.path).readAsString(),
        ) as Map<String, dynamic>;
        final pluginEntry =
            (backupJson['plugins'] as List).first as Map<String, dynamic>;
        for (final value in (pluginEntry['files'] as Map).values) {
          expect(value, startsWith('sha256:'));
        }

        await PluginSystemDatabase.instance.deletePlugin(pluginId);
        await Directory(paths.installPath).delete(recursive: true);
        await Directory(paths.dataPath).delete(recursive: true);

        final skipped = (await BackupService.restoreFromBackup(
          backup.path,
        )).skippedSections;

        expect(skipped, isEmpty);
        expect(
          await File(p.join(paths.installPath, 'index.html')).readAsString(),
          'original',
        );
        expect(await File(p.join(paths.dataPath, 'state.bin')).readAsBytes(), [
          7,
          7,
          7,
        ]);
      },
    );

    test('store חסר — השחזור נכשל בלי למחוק את ההתקנה הקיימת', () async {
      const pluginId = 'nostore.plugin';
      final paths = await installTestPlugin(pluginId);

      final backup = await createPluginsBackup(isAutoBackup: true);
      await Directory(
        p.join(File(backup.path).parent.path, 'store'),
      ).delete(recursive: true);

      final skipped = (await BackupService.restoreFromBackup(
        backup.path,
      )).skippedSections;

      expect(skipped, contains('plugins'));
      expect(
        await File(p.join(paths.installPath, 'index.html')).readAsString(),
        'original',
        reason: 'התקנה קיימת חייבת לשרוד שחזור שנכשל על store חסר',
      );
      expect(await File(p.join(paths.dataPath, 'state.bin')).readAsBytes(), [
        7,
        7,
        7,
      ]);
    });

    test(
      'נתיב path traversal מכשיל את שחזור התוסף לפני מחיקת ההתקנה הקיימת',
      () async {
        final db = PluginSystemDatabase.instance;
        const pluginId = 'evil.plugin';

        final installPath = await AppPaths.getPluginInstallPath(pluginId);
        await File(p.join(installPath, 'index.html')).create(recursive: true);
        await File(p.join(installPath, 'index.html')).writeAsString('safe');

        await db.insertOrUpdatePlugin(
          buildPlugin(id: pluginId, installPath: installPath),
        );

        final backup = await createPluginsBackup();

        // מזריקים נתיב traversal לתוך קטע התוספים של הגיבוי.
        final backupFile = File(backup.path);
        final backupJson =
            jsonDecode(await backupFile.readAsString()) as Map<String, dynamic>;
        final pluginEntry =
            (backupJson['plugins'] as List).first as Map<String, dynamic>;
        (pluginEntry['files'] as Map)['../evil.txt'] = base64Encode([6, 6, 6]);
        await backupFile.writeAsString(jsonEncode(backupJson));

        final skipped = (await BackupService.restoreFromBackup(
          backup.path,
        )).skippedSections;

        // שחזור התוסף נכשל, ההתקנה הקיימת שרדה והקובץ החורג לא נכתב.
        expect(skipped, contains('plugins'));
        expect(
          await File(p.join(installPath, 'index.html')).readAsString(),
          'safe',
        );
        final escaped = File(
          p.normalize(p.join(installPath, '..', 'evil.txt')),
        );
        expect(await escaped.exists(), isFalse);
      },
    );
  });

  // ─── הגדרות פר-ספר ─────────────────────────────────────────────────────────
  // ההתאמות הפר-ספריות (מפרשים פעילים, גופן, רוחבי צורת הדף) יושבות בקבצי JSON
  // מחוץ ל-Hive, ולכן נשמטו מהגיבוי לגמרי — ספר שהוגדרו לו מפרשים חזר ריק.
  group('גיבוי ושחזור הגדרות פר-ספר', () {
    setUp(() => AppPaths.debugOverrideDataRootPath(tempDir.path));

    Future<File> perBookFile(String name) async =>
        File(p.join(await AppPaths.getPerBookSettingsPath(), name));

    Future<String> createSettingsBackup() async =>
        (await BackupService.createBackup(
          includeSettings: true,
          includeBookmarks: false,
          includeHistory: false,
          includeNotes: false,
          includeWorkspaces: false,
          includeShamorZachor: false,
          includePlugins: false,
        )).path;

    test('קובץ הגדרות פר-ספר מגובה ומשוחזר', () async {
      const content = '{"activeCommentators":["מנחת חינוך"],"fontSize":31.0}';
      final file = await perBookFile('settings_${'a' * 40}.json');
      await file.create(recursive: true);
      await file.writeAsString(content);

      final path = await createSettingsBackup();
      await file.delete();

      final result = await BackupService.restoreFromBackup(path);

      expect(result.hasLegacyPartialSettings, isFalse);
      expect(await file.readAsString(), content);
    });

    test('שחזור אינו מוחק התאמות של ספרים שאינם בגיבוי', () async {
      final backedUp = await perBookFile('settings_${'b' * 40}.json');
      await backedUp.create(recursive: true);
      await backedUp.writeAsString('{"fontSize":20.0}');

      final path = await createSettingsBackup();

      final untouched = await perBookFile('settings_${'c' * 40}.json');
      await untouched.writeAsString('{"fontSize":40.0}');
      await BackupService.restoreFromBackup(path);

      expect(await untouched.readAsString(), '{"fontSize":40.0}');
    });

    test('שם קובץ חורג בגיבוי מדולג ואינו נכתב מחוץ לתיקייה', () async {
      final path = await createSettingsBackup();
      final backupFile = File(path);
      final json =
          jsonDecode(await backupFile.readAsString()) as Map<String, dynamic>;
      (json['perBookSettings'] as Map)['../escaped.json'] = '{"fontSize":9.0}';
      await backupFile.writeAsString(jsonEncode(json));

      final result = await BackupService.restoreFromBackup(path);

      final escaped = File(
        p.normalize(
          p.join(await AppPaths.getPerBookSettingsPath(), '..', 'escaped.json'),
        ),
      );
      expect(await escaped.exists(), isFalse);
      expect(result.skippedSections, contains('perBookSettings'));
    });

    test('ערך קובץ לא קריא מדווח כשחזור חלקי', () async {
      final path = await createSettingsBackup();
      final backupFile = File(path);
      final json =
          jsonDecode(await backupFile.readAsString()) as Map<String, dynamic>;
      (json['perBookSettings'] as Map)['settings_bad.json'] = 1;
      await backupFile.writeAsString(jsonEncode(json));

      final result = await BackupService.restoreFromBackup(path);

      expect(result.skippedSections, contains('perBookSettings'));
    });

    test('גיבוי ללא חתימת מקור ההגדרות מדווח כחלקי', () async {
      final path = await createSettingsBackup();
      final backupFile = File(path);
      final json =
          jsonDecode(await backupFile.readAsString()) as Map<String, dynamic>;
      // גיבוי מגרסה שאספה רשימת מפתחות מוצהרת בלבד — בלי השדה הזה.
      json.remove('settingsSource');
      await backupFile.writeAsString(jsonEncode(json));

      final result = await BackupService.restoreFromBackup(path);

      expect(result.hasLegacyPartialSettings, isTrue);
    });

    test('גיבוי שלם מלפני החתימה אינו מדווח כחלקי', () async {
      // page_shape_* אינו מפתח מוצהר, ולכן רק סריקת ה-Box מייצרת אותו.
      await box.put('page_shape_book_בראשית', 'left|רש"י');
      final path = await createSettingsBackup();
      final backupFile = File(path);
      final json =
          jsonDecode(await backupFile.readAsString()) as Map<String, dynamic>;
      json.remove('settingsSource');
      await backupFile.writeAsString(jsonEncode(json));

      final result = await BackupService.restoreFromBackup(path);

      expect(result.hasLegacyPartialSettings, isFalse);
    });
  });

  // ─── עוגן ההערות בשחזור ────────────────────────────────────────────────────
  // גיבוי מלפני שהעיגון נכנס אליו אינו נושא את שדות העוגן כלל, ו-insertNote
  // הוא INSERT OR REPLACE — בלי שימור, הערה שהצביעה על מילה נמתחה על כל השורה.
  group('שחזור הערות — שימור העוגן', () {
    late Directory dataRoot;

    PersonalNote anchoredNote() => PersonalNote(
      id: 'note-1',
      bookId: 'ספר',
      lineNumber: 5,
      anchorText: 'כוס',
      anchorPrefix: 'לפני ',
      anchorSuffix: ' אחרי',
      anchorStart: 10,
      anchorEnd: 13,
      lastKnownLineNumber: null,
      status: PersonalNoteStatus.located,
      content: 'תוכן ההערה',
      contentPlain: 'תוכן ההערה',
      contentFormat: PersonalNoteContentFormat.plain,
      createdAt: DateTime.parse('2026-06-14T13:36:57.000Z'),
      updatedAt: DateTime.parse('2026-06-14T13:36:57.000Z'),
    );

    /// מניפסט גיבוי עם הערה אחת. [withAnchorKeys] false = פורמט מדור קודם.
    Future<String> writeNotesBackup({required bool withAnchorKeys}) async {
      final note = <String, dynamic>{
        'id': 'note-1',
        'bookId': 'ספר',
        'lineNumber': 5,
        'displayTitle': null,
        'lastKnownLineNumber': null,
        'status': 'located',
        'content': 'תוכן ההערה',
        'contentPlain': 'תוכן ההערה',
        'contentFormat': 'plain',
        'createdAt': '2026-06-14T13:36:57.000Z',
        'updatedAt': '2026-06-14T13:36:57.000Z',
        if (withAnchorKeys) ...{
          'anchorText': null,
          'anchorPrefix': null,
          'anchorSuffix': null,
          'anchorStart': null,
          'anchorEnd': null,
        },
      };
      final file = File(p.join(dataRoot.path, 'notes_backup.json'));
      await file.writeAsString(
        jsonEncode({
          'version': '2.0',
          'timestamp': '2026-07-06T00-00-00.000',
          'includes': {'notes': true},
          'notes': [
            {
              'bookId': 'ספר',
              'notes': [note],
            },
          ],
        }),
      );
      return file.path;
    }

    setUp(() async {
      dataRoot = await Directory.systemTemp.createTemp('notes_anchor_test_');
      AppPaths.debugOverrideDataRootPath(dataRoot.path);
      await PersonalNotesDatabase.instance.close();
      await PersonalNotesDatabase.instance.insertNote(anchoredNote());
    });

    tearDown(() async {
      await PersonalNotesDatabase.instance.close();
      AppPaths.debugOverrideDataRootPath(null);
      try {
        await dataRoot.delete(recursive: true);
      } catch (_) {}
    });

    test('גיבוי מדור קודם אינו מוחק עוגן קיים, ומדווח', () async {
      final path = await writeNotesBackup(withAnchorKeys: false);

      final result = await BackupService.restoreFromBackup(path);

      final restored = await PersonalNotesDatabase.instance.getNote('note-1');
      expect(restored!.anchorText, 'כוס');
      expect(restored.anchorStart, 10);
      expect(restored.content, 'תוכן ההערה');
      expect(result.notesWithoutAnchor, 0);
    });

    test('גיבוי מדור קודם בלי עוגן קיים ב-DB — מדווח על ההערה', () async {
      await PersonalNotesDatabase.instance.deleteNote('note-1');
      final path = await writeNotesBackup(withAnchorKeys: false);

      final result = await BackupService.restoreFromBackup(path);

      expect(result.notesWithoutAnchor, 1);
      final restored = await PersonalNotesDatabase.instance.getNote('note-1');
      expect(restored!.isWordAnchored, isFalse);
    });

    test('גיבוי ישן ששינה תוכן משמר את ראיות העוגן', () async {
      final evidence = ParagraphEvidence(
        lines: ['line'],
        words: [ParagraphWords.decode('1.1')],
        before: [bookEdge],
        after: [bookEdge],
        line: 4,
        book: 'version',
        source: '31@folder',
      );
      final database = PersonalNotesDatabase.instance;
      final local = anchoredNote().copyWith(evidence: evidence);
      await database.updateNote(local);
      final note = local.copyWith(content: 'תוכן מהגיבוי').toJson()
        ..remove('anchorEvidence');
      final path = await writeNotesBackup(withAnchorKeys: true);
      final file = File(path);
      final json =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      json['notes'][0]['notes'][0] = note;
      await file.writeAsString(jsonEncode(json));

      await BackupService.restoreFromBackup(path);

      final restored = (await database.getNote(local.id))!;
      expect(restored.content, 'תוכן מהגיבוי');
      expect(restored.evidence?.source, evidence.source);
    });

    test('עוגן null מפורש הוא בחירת משתמש ומכובד', () async {
      final path = await writeNotesBackup(withAnchorKeys: true);

      final result = await BackupService.restoreFromBackup(path);

      final restored = await PersonalNotesDatabase.instance.getNote('note-1');
      expect(restored!.anchorText, isNull);
      expect(result.notesWithoutAnchor, 0);
    });
  });

  group('שחזור הערות PDF — תאימות גיבוי ישן', () {
    final database = PersonalNotesDatabase.instance;
    const point = PdfNoteAnchor(
      pageNumber: 7,
      x: .2,
      y: .8,
      documentId: 'user|document.pdf',
    );
    const importedPoint = PdfNoteAnchor(
      pageNumber: 7,
      x: .6,
      y: .3,
      documentId: 'user|another-document.pdf',
    );

    PersonalNote localNote({bool missing = false}) => PersonalNote(
      id: 'pdf-note',
      bookId: 'מסמך בדיקה|user',
      lineNumber: missing ? null : 7,
      displayTitle: 'מקור מסומן',
      pdfAnchor: point,
      lastKnownLineNumber: missing ? 7 : null,
      status: missing ? PersonalNoteStatus.missing : PersonalNoteStatus.located,
      content: 'תוכן מקומי',
      contentPlain: 'תוכן מקומי',
      contentFormat: PersonalNoteContentFormat.plain,
      createdAt: DateTime.utc(2026, 1, 1),
      updatedAt: DateTime.utc(2026, 1, 1),
    );

    Map<String, dynamic> oldPayload({PersonalNote? original}) =>
        (original ?? localNote())
            .copyWith(
              content: 'תוכן מהגיבוי',
              contentPlain: 'תוכן מהגיבוי',
              updatedAt: DateTime.utc(2026, 2, 1),
            )
            .toJson()
          ..remove('pdfAnchor');

    Future<BackupRestoreResult> restoreRows(
      List<Map<String, dynamic>> rows,
      BackupImportMode mode,
    ) async {
      final file = File(p.join(tempDir.path, 'pdf_notes_backup.json'));
      await file.writeAsString(
        jsonEncode({
          'version': '2.0',
          'includes': {'notes': true},
          'notes': [
            for (final row in rows)
              {
                'bookId': row['bookId'],
                'notes': [row],
              },
          ],
        }),
      );
      return BackupService.restoreFromBackup(file.path, mode: mode);
    }

    setUp(() async {
      AppPaths.debugOverrideDataRootPath(tempDir.path);
      await database.close();
      await database.insertNote(localNote());
    });

    for (final mode in [BackupImportMode.replace, BackupImportMode.merge]) {
      test(
        'pdfAnchor חסר משמר נקודה גם כש-anchorText קיים (${mode.name})',
        () async {
          final result = await restoreRows([oldPayload()], mode);
          final restored = (await database.getNote('pdf-note'))!;
          expect(restored.pdfAnchor, point);
          expect(restored.content, 'תוכן מהגיבוי');
          expect(result.notesWithoutAnchor, 0);
        },
      );

      test('נקודה שנשמרה אינה מדווחת כאובדן עוגן (${mode.name})', () async {
        final payload = oldPayload()..remove('anchorText');
        final result = await restoreRows([payload], mode);
        expect((await database.getNote('pdf-note'))!.pdfAnchor, point);
        expect(result.notesWithoutAnchor, 0);
      });

      test('pdfAnchor null מפורש מסיר את הנקודה (${mode.name})', () async {
        final payload = oldPayload()..['pdfAnchor'] = null;
        await restoreRows([payload], mode);
        final restored = (await database.getNote('pdf-note'))!;
        expect(restored.pdfAnchor, isNull);
        expect(restored.content, 'תוכן מהגיבוי');
      });

      test('נקודה מפורשת מהגיבוי גוברת על המקומית (${mode.name})', () async {
        final payload = oldPayload()..['pdfAnchor'] = importedPoint.toJson();
        await restoreRows([payload], mode);
        expect((await database.getNote('pdf-note'))!.pdfAnchor, importedPoint);
      });

      for (final (field, value) in <(String, Object)>[
        ('bookId', 'מסמך בדיקה'),
        ('bookId', 'מסמך אחר|user'),
        ('lineNumber', 8),
        ('displayTitle', 'מקור שונה'),
        ('status', PersonalNoteStatus.missing.name),
      ]) {
        test(
          'שינוי $field=$value אינו יורש נקודה מקומית (${mode.name})',
          () async {
            final payload = oldPayload()..[field] = value;
            await restoreRows([payload], mode);
            final restored = (await database.getNote('pdf-note'))!;
            expect(restored.pdfAnchor, isNull);
            expect(restored.content, 'תוכן מהגיבוי');
          },
        );
      }

      for (final lastKnown in [7, 8]) {
        test('הערה חסרה משווה רמז מיקום $lastKnown (${mode.name})', () async {
          final original = localNote(missing: true);
          await database.insertNote(original);
          final payload = oldPayload(original: original)
            ..['lastKnownLineNumber'] = lastKnown;
          await restoreRows([payload], mode);
          final restored = (await database.getNote('pdf-note'))!;
          expect(restored.lastKnownLineNumber, lastKnown);
          expect(restored.pdfAnchor, lastKnown == 7 ? point : isNull);
        });
      }

      for (final previousPoint in [importedPoint, null]) {
        test(
          'כפילות בגיבוי משתמשת בנקודה הממתינה $previousPoint (${mode.name})',
          () async {
            final first = oldPayload()..['pdfAnchor'] = previousPoint?.toJson();
            final second = oldPayload()
              ..['updatedAt'] = DateTime.utc(2026, 3, 1).toIso8601String()
              ..['content'] = 'תוכן אחרון'
              ..['contentPlain'] = 'תוכן אחרון';
            await restoreRows([first, second], mode);
            final restored = (await database.getNote('pdf-note'))!;
            expect(restored.pdfAnchor, previousPoint);
            expect(restored.content, 'תוכן אחרון');
          },
        );
      }
    }
  });

  // ─── זיהוי סעיף הגדרות חלקי ────────────────────────────────────────────────
  group('isPartialSettingsSection', () {
    final declaredOnly = {
      SettingsRepository.keyFontSize: 25.0,
      SettingsRepository.keyCopyWithHeaders: 'none',
    };
    final scanned = {
      ...declaredOnly,
      'page_shape_view_mode_בראשית': true,
    };

    test('חתימת box שוללת חלקיות', () {
      expect(
        BackupService.isPartialSettingsSection(declaredOnly, 'box'),
        isFalse,
      );
    });

    test('חתימת declared-keys מצהירה על חלקיות', () {
      expect(
        BackupService.isPartialSettingsSection(scanned, 'declared-keys'),
        isTrue,
      );
    });

    test('בלי חתימה: רק מפתחות מוצהרים = חלקי', () {
      expect(
        BackupService.isPartialSettingsSection(declaredOnly, null),
        isTrue,
      );
    });

    test('בלי חתימה: מפתח שאינו מוצהר מוכיח סריקת Box', () {
      expect(BackupService.isPartialSettingsSection(scanned, null), isFalse);
    });

    test('בלי חתימה: קיצור מקלדת לבדו אינו מוכיח סריקה', () {
      // הקיצורים היו בתוך רשימת הנסיגה, ולכן אינם עדות לסריקת Box.
      final withShortcut = {
        ...declaredOnly,
        ...{
          for (final key in ShortcutValidator.shortcutKeys.take(1))
            key: 'ctrl+a',
        },
      };
      expect(
        BackupService.isPartialSettingsSection(withShortcut, null),
        isTrue,
      );
    });

    test('סעיף הגדרות ריק אינו מדווח כשלם', () {
      expect(BackupService.isPartialSettingsSection(const {}, null), isTrue);
    });
  });

  // ─── הטאבים הפתוחים ────────────────────────────────────────────────────────
  // הטאבים יושבים ב-box נפרד ולא היו בגיבוי כלל: אחרי שחזור התוכנה נפתחה
  // בלי הספרים שהיו פתוחים.
  group('גיבוי ושחזור הטאבים הפתוחים', () {
    late WindowSessionStore sessions;

    /// הכרטיסיות בסשן של החלון הזה, כפי שנשמרו.
    Future<List<dynamic>> storedTabs() async =>
        jsonDecode((await sessions.load(UserStateSlot.main))!.tabsJson)
            as List<dynamic>;

    Future<void> putTabs(List<dynamic> tabs, int currentIndex) => sessions.save(
      UserStateSlot.main,
      tabsJson: jsonEncode(tabs),
      currentIndex: currentIndex,
    );

    setUp(() {
      sessions = WindowSessionStore.instance;
    });

    Future<String> createWorkspacesBackup() async =>
        (await BackupService.createBackup(
          includeSettings: false,
          includeBookmarks: false,
          includeHistory: false,
          includeNotes: false,
          includeWorkspaces: true,
          includeShamorZachor: false,
          includePlugins: false,
        )).path;

    test('הטאבים והטאב הפעיל עוברים גיבוי ושחזור', () async {
      final tabs = [
        {'type': 'TextBookTab', 'title': 'בראשית'},
        {'type': 'TextBookTab', 'title': 'שמות'},
      ];
      await putTabs(tabs, 1);

      final path = await createWorkspacesBackup();
      await putTabs(const [], 0);

      await BackupService.restoreFromBackup(path);

      expect(await storedTabs(), hasLength(2));
      expect((await sessions.load(UserStateSlot.main))!.currentIndex, 1);
    });

    test('גיבוי בלי סעיף טאבים אינו מרוקן את הטאבים הקיימים', () async {
      final path = await createWorkspacesBackup();
      final backupFile = File(path);
      final json =
          jsonDecode(await backupFile.readAsString()) as Map<String, dynamic>;
      json.remove('openTabs');
      await backupFile.writeAsString(jsonEncode(json));

      await putTabs([
        {'type': 'TextBookTab', 'title': 'ויקרא'},
      ], 0);
      await BackupService.restoreFromBackup(path);

      expect(await storedTabs(), hasLength(1));
    });
  });

  group('גיבוי ושחזור דיווחי טעות שמורים', () {
    late PendingReportStore reports;

    setUp(() {
      reports = PendingReportStore.instance;
    });

    Map<String, dynamic> report(String id) => {
      'id': id,
      'senderEmail': 'a@b.com',
      'subject': 'טעות',
      'bookTitle': 'בראשית',
      'currentRef': 'א,א',
      'lineNumber': 1,
      'createdAt': '2026-08-20T10:00:00.000',
    };

    Future<List<Object?>> pendingIds() async => (await reports.listByKind(
      DirectErrorReportService.pendingKind,
    )).map((r) => r.payload['id']).toList();

    Future<String> createSettingsBackup() async =>
        (await BackupService.createBackup(
          includeSettings: true,
          includeBookmarks: false,
          includeHistory: false,
          includeNotes: false,
          includeWorkspaces: false,
          includeShamorZachor: false,
          includePlugins: false,
        )).path;

    test('הדיווחים הממתינים וההיסטוריה עוברים גיבוי ושחזור', () async {
      await reports.add(
        DirectErrorReportService.pendingKind,
        report('pending-1'),
      );
      await reports.add(DirectErrorReportService.sentKind, report('sent-1'));

      final path = await createSettingsBackup();
      // איפוס הגדרות מוחק את התור — זה בדיוק המצב שבו השחזור נדרש.
      await reports.deleteAllOfKind(DirectErrorReportService.pendingKind);
      await reports.deleteAllOfKind(DirectErrorReportService.sentKind);

      await BackupService.restoreFromBackup(path);

      // דרך השירות ולא רק דרך המסד: מאמת שהצורה ששוחזרה נטענת למודל.
      final service = DirectErrorReportService();
      expect((await service.getPendingReports()).single.id, 'pending-1');
      expect((await service.getSentReports()).single.id, 'sent-1');
      await service.closeHttpClient();
    });

    test(
      '[T5] הצעת תיקון בתור שורדת הפעלה מחדש וגיבוי/שחזור בלי שינוי',
      () async {
        final report = buildCorrectionReport(id: 'corr-backup');
        final before = DirectErrorReportService();
        await before.queueReport(report);
        await before.closeHttpClient();

        // "הפעלה מחדש": מופע שירות חדש שקורא מהמסד.
        final afterRestart = DirectErrorReportService();
        final reloaded = (await afterRestart.getPendingReports()).single;
        expect(reloaded, equals(report));
        expect(reloaded.toApiPayload(), report.toApiPayload());

        final path = await createSettingsBackup();
        await reports.deleteAllOfKind(DirectErrorReportService.pendingKind);
        await BackupService.restoreFromBackup(path);

        final restored = (await afterRestart.getPendingReports()).single;
        expect(restored, equals(report));
        expect(restored.correction!.originalLine, trickyLine);
        expect(
          restored.correction!.proposedText,
          report.correction!.proposedText,
        );
        expect(restored.contentDigest, report.contentDigest);
        await afterRestart.closeHttpClient();
      },
    );

    test('מונה הנשלחים עובר גיבוי ושחזור, והגדול מבין השניים נשמר', () async {
      final counter = SentReportsCounter(
        boxName: DirectErrorReportService.queueBoxName,
      );
      await reports.add(DirectErrorReportService.sentKind, report('sent-1'));
      await counter.raiseTo(250);
      final path = await createSettingsBackup();

      await reports.deleteAllOfKind(DirectErrorReportService.sentKind);
      await counter.reset();
      await counter.raiseTo(3);
      await BackupService.restoreFromBackup(path);

      expect(await counter.read(), 250);
      final service = DirectErrorReportService();
      expect(await service.getSentReportsTotal(), 250);
      await service.closeHttpClient();
    });

    test('דיווח שנשלח מאז אינו חוזר לתור בשחזור', () async {
      await reports.add(DirectErrorReportService.pendingKind, report('r-1'));
      final path = await createSettingsBackup();

      // הדיווח נשלח בין הגיבוי לשחזור: עבר לרשימת הנשלחים והתור התרוקן.
      await reports.deleteAllOfKind(DirectErrorReportService.pendingKind);
      await reports.add(DirectErrorReportService.sentKind, report('r-1'));

      await BackupService.restoreFromBackup(path);

      expect(await pendingIds(), isEmpty);
      expect(
        await reports.listByKind(DirectErrorReportService.sentKind),
        hasLength(1),
      );
    });

    test('דיווח שנוצר אחרי הגיבוי שורד את השחזור', () async {
      await reports.add(DirectErrorReportService.pendingKind, report('old'));
      final path = await createSettingsBackup();

      await reports.deleteAllOfKind(DirectErrorReportService.pendingKind);
      await reports.add(DirectErrorReportService.pendingKind, report('new'));
      await BackupService.restoreFromBackup(path);

      expect(await pendingIds(), containsAll(['new', 'old']));
    });
  });

  group('attached libraries backup', () {
    final previousRegistry = AttachedLibraryRegistry.instance;
    final previousRepository = AttachedLibrariesRepository.instance;
    late AttachedLibraryRegistry registry;

    setUp(() {
      registry = AttachedLibraryRegistry(idleTimeout: null);
      AttachedLibraryRegistry.instance = registry;
      AttachedLibrariesRepository.instance = AttachedLibrariesRepository(
        registry: registry,
        probe: (path) async => AttachedLibraryProbe.probeSync(path),
        copyByDefault: false,
      );
    });

    tearDown(() async {
      await registry.closeAll();
      await AttachedLibrariesRepository.instance.dispose();
      AttachedLibraryRegistry.instance = previousRegistry;
      AttachedLibrariesRepository.instance = previousRepository;
    });

    test(
      'list and folders are restored; a missing file shows unreachable',
      () async {
        final missingPath = p.join(tempDir.path, 'gone', 'lib.db');
        final folder = p.join(tempDir.path, 'gone-folder');
        await Settings.setValue<String>(
          SettingsRepository.keyAttachedLibraries,
          jsonEncode([
            {
              'slug': 'lib-a',
              'displayName': 'lib-a',
              'path': missingPath,
              'status': 'ok',
            },
          ]),
        );
        await Settings.setValue<String>(
          SettingsRepository.keyAttachedLibraryFolders,
          jsonEncode([folder]),
        );
        expect(
          BackupService.nonPortableSettingsKeys,
          isNot(contains(SettingsRepository.keyAttachedLibraries)),
        );

        final backup = await BackupService.createBackup(
          includeSettings: true,
          includeBookmarks: false,
          includeHistory: false,
          includeNotes: false,
          includeWorkspaces: false,
          includeShamorZachor: false,
          includePlugins: false,
        );
        await Settings.setValue<String>(
          SettingsRepository.keyAttachedLibraries,
          '[]',
        );
        await Settings.setValue<String>(
          SettingsRepository.keyAttachedLibraryFolders,
          '[]',
        );

        await BackupService.restoreFromBackup(backup.path);

        final restored = AttachedLibrariesRepository.instance.libraries;
        expect(restored.map((l) => l.slug), ['lib-a']);
        expect(restored.single.status, AttachedLibraryStatus.unreachable);
        expect(AttachedLibrariesRepository.instance.folders, [folder]);
      },
    );

    test('גיבוי משמר ערכי רשימות מסדים כפי שנשמרו', () async {
      const libraries = SettingsRepository.keyAttachedLibraries;
      const folders = SettingsRepository.keyAttachedLibraryFolders;
      await Settings.setValue(libraries, {'legacy': 4});
      await Settings.setValue(folders, [7]);

      final backup = await BackupService.createBackup(
        includeSettings: true,
        includeBookmarks: false,
        includeHistory: false,
        includeNotes: false,
        includeWorkspaces: false,
        includeShamorZachor: false,
        includePlugins: false,
      );
      final data = jsonDecode(await File(backup.path).readAsString()) as Map;
      final settings = data['settings'] as Map;
      expect(settings[libraries], {'legacy': 4});
      expect(settings[folders], [7]);
    });

    test('יומן העברת מסדים פנימי אינו מיוצא או משוחזר', () async {
      const journal = SettingsRepository.keyAttachedLibraryPortableMigration;
      expect(BackupService.isPortableSettingKey(journal), isFalse);
      const localMetadata = 'root:/my-portable-drive';
      await Settings.setValue(journal, localMetadata);

      final backup = await BackupService.createBackup(
        includeSettings: true,
        includeBookmarks: false,
        includeHistory: false,
        includeNotes: false,
        includeWorkspaces: false,
        includeShamorZachor: false,
        includePlugins: false,
      );
      final data = jsonDecode(await File(backup.path).readAsString()) as Map;
      final settings = data['settings'] as Map;
      expect(settings.containsKey(journal), isFalse);
      settings[journal] = 'foreign journal';
      await File(backup.path).writeAsString(jsonEncode(data));
      await BackupService.restoreFromBackup(backup.path);

      expect(Settings.getValue<String>(journal), localMetadata);
    });

    test('שחזור גיבוי מחליף רשומות אחרי השלמת העברה מקומית', () async {
      final previous = AttachedLibraryPortability.instance;
      final portability = AttachedLibraryPortability();
      AttachedLibraryPortability.instance = portability;
      addTearDown(() => AttachedLibraryPortability.instance = previous);
      final oldRoot = p.join(tempDir.path, 'old');
      final currentRoot = p.join(tempDir.path, 'current');
      final archivedPath = p.join(oldRoot, 'archived.db');
      Future<void> save(String path) => Settings.setValue(
        SettingsRepository.keyAttachedLibraries,
        jsonEncode([
          {'slug': 'extra', 'path': path},
        ]),
      );

      await save(archivedPath);
      final backup = await BackupService.createBackup(
        includeSettings: true,
        includeBookmarks: false,
        includeHistory: false,
        includeNotes: false,
        includeWorkspaces: false,
        includeShamorZachor: false,
        includePlugins: false,
      );

      await save(p.join(oldRoot, 'local.db'));
      await portability.recordMove(oldRoot, currentRoot);
      await BackupService.restoreFromBackup(backup.path);

      expect(registry.libraries.single.path, archivedPath);
      expect(portability.hasPending, isFalse);
    });

    test('גיבוי שמתחיל באמצע שחזור קורא זוג הגדרות שלם', () async {
      final writer = _PausingFolderWriteCache();
      await Settings.init(cacheProvider: writer);
      addTearDown(writer.release);

      const librariesKey = SettingsRepository.keyAttachedLibraries;
      const foldersKey = SettingsRepository.keyAttachedLibraryFolders;
      final archivedFolder = p.join(tempDir.path, 'archived');
      final localFolder = p.join(tempDir.path, 'local');
      String dbPath(String folder) => p.join(folder, 'extra.db');

      Future<void> save(String folder) async {
        await Settings.setValue(
          librariesKey,
          jsonEncode([
            {'slug': 'extra', 'path': dbPath(folder)},
          ]),
        );
        await Settings.setValue(foldersKey, jsonEncode([folder]));
      }

      Future<String> backup() async => (await BackupService.createBackup(
        includeSettings: true,
        includeBookmarks: false,
        includeHistory: false,
        includeNotes: false,
        includeWorkspaces: false,
        includeShamorZachor: false,
        includePlugins: false,
      )).path;

      await save(archivedFolder);
      final archive = await backup();
      await save(localFolder);

      writer.pauseNextFolderWrite = true;
      final restoring = BackupService.restoreFromBackup(archive);
      await writer.folderWriteStarted.future;
      expect(Settings.getValue<String>(librariesKey), contains(archivedFolder));
      expect(Settings.getValue<String>(foldersKey), jsonEncode([localFolder]));

      final backupStarted = Completer<void>();
      final previousLevel = Logger.root.level;
      Logger.root.level = Level.INFO;
      final subscription = Logger.root.onRecord.listen((record) {
        if (!backupStarted.isCompleted &&
            record.message.startsWith('Creating backup at:')) {
          backupStarted.complete();
        }
      });
      addTearDown(() async {
        await subscription.cancel();
        Logger.root.level = previousLevel;
      });

      final creating = backup();
      await backupStarted.future.timeout(const Duration(seconds: 5));
      await Future<void>.delayed(Duration.zero);
      writer.release();
      final result = await creating;
      await restoring;

      final data = jsonDecode(await File(result).readAsString()) as Map;
      final settings = data['settings'] as Map;
      expect(settings[librariesKey], contains(archivedFolder));
      expect(settings[foldersKey], jsonEncode([archivedFolder]));
    });

    test('a pinned update key in the archive is not trusted', () async {
      final missingPath = p.join(tempDir.path, 'gone', 'lib.db');
      await Settings.setValue<String>(
        SettingsRepository.keyAttachedLibraries,
        jsonEncode([
          {
            'slug': 'lib-a',
            'displayName': 'lib-a',
            'path': missingPath,
            'status': 'ok',
            'updateSource': {
              'libraryId': 'lib-a',
              'manifestUrl': 'https://updates.example.com/m.json',
              'publicKey': base64.encode(List.filled(32, 7)),
            },
            'updateSourceProbed': true,
          },
        ]),
      );
      await registry.reset();
      expect(registry.libraries.single.updateSource, isNotNull);

      final backup = await BackupService.createBackup(
        includeSettings: true,
        includeBookmarks: false,
        includeHistory: false,
        includeNotes: false,
        includeWorkspaces: false,
        includeShamorZachor: false,
        includePlugins: false,
      );
      await BackupService.restoreFromBackup(backup.path);

      final restored = AttachedLibrariesRepository.instance.libraries.single;
      expect(restored.updateSource, isNull);
      expect(restored.updateSourceProbed, isFalse);
    });
  });

  group('analyzeBackupStatus', () {
    void writeOldBackup(Map<String, dynamic> data, {String? raw}) {
      final dir = Directory(p.join(tempDir.path, 'backups'))
        ..createSync(recursive: true);
      File(p.join(dir.path, 'otzaria_backup_2026-01-01T00-00-00.000.json'))
        ..writeAsStringSync(raw ?? jsonEncode(data))
        ..setLastModifiedSync(DateTime.now().subtract(const Duration(days: 3)));
    }

    Map<String, dynamic> mishnahEnvelope({
      Map<String, dynamic> marks = const {},
      String bookRef = 'משנה ברכות',
    }) => {
      ...MishnahProgressRecord.fromChapters(
        chapters: mishnahBookFixture(bookRef: bookRef),
        progress: const {},
        completionDate: null,
        columnCompletionDates: const {},
        lastTouchedIndex: null,
      ).toJson(),
      'progress': marks,
    };

    void backupMishnahRecord(Map<String, dynamic> record) {
      writeOldBackup({
        'shamorZachor': {
          'sz:progress_by_id': jsonEncode({'42': record}),
        },
      });
    }

    Future<void> currentMishnahRecord(Map<String, dynamic> record) =>
        Settings.setValue(
          'sz:progress_by_id',
          jsonEncode({'42': record}),
        );

    test('רשומת משניות זהה אינה שינוי אך סימון ראשון מצדיק גיבוי', () async {
      final empty = mishnahEnvelope();
      backupMishnahRecord(empty);
      await currentMishnahRecord(empty);
      expect(
        (await BackupService.analyzeBackupStatus()).hasSignificantChanges,
        isFalse,
      );
      await currentMishnahRecord(
        mishnahEnvelope(
          marks: {
            'mishnah:101': {'learn': true},
          },
        ),
      );
      expect(
        (await BackupService.analyzeBackupStatus()).hasSignificantChanges,
        isTrue,
      );
    });

    test('סף חצי מחושב מכל שמונה המשניות ולא רק מהסימונים שנשמרו', () async {
      backupMishnahRecord(mishnahEnvelope());
      await currentMishnahRecord(
        mishnahEnvelope(
          marks: {
            for (final id in [101, 102, 103]) 'mishnah:$id': {'review1': true},
          },
        ),
      );
      expect(
        (await BackupService.analyzeBackupStatus()).hasSignificantChanges,
        isFalse,
      );
      await currentMishnahRecord(
        mishnahEnvelope(
          marks: {
            for (final id in [101, 102, 103, 104])
              'mishnah:$id': {'review1': true},
          },
        ),
      );
      expect(
        (await BackupService.analyzeBackupStatus()).hasSignificantChanges,
        isTrue,
      );
    });

    test('המרת יחידת המעקב ושינוי מקור מצדיקים גיבוי גם בלי סימונים', () async {
      backupMishnahRecord({});
      await currentMishnahRecord(mishnahEnvelope());
      expect(
        (await BackupService.analyzeBackupStatus()).hasSignificantChanges,
        isTrue,
      );
      backupMishnahRecord(mishnahEnvelope());
      await currentMishnahRecord(mishnahEnvelope(bookRef: 'משנה שבת'));
      expect(
        (await BackupService.analyzeBackupStatus()).hasSignificantChanges,
        isTrue,
      );
    });

    test('רשומה בגרסה לא מוכרת מושווית בשלמותה בלי לפרש אינדקסים', () async {
      final future = {
        'format': 'mishnah-v9',
        'source': 'future-catalog',
        '0': {'learn': true},
        'future': {'revision': 1},
      };
      backupMishnahRecord(future);
      await currentMishnahRecord(future);
      expect(
        (await BackupService.analyzeBackupStatus()).hasSignificantChanges,
        isFalse,
      );
      await currentMishnahRecord({
        ...future,
        'future': {'revision': 2},
      });
      expect(
        (await BackupService.analyzeBackupStatus()).hasSignificantChanges,
        isTrue,
      );
    });

    test('ייבוא משולב שומר סימון מקומי בזמן כתיבת שמור וזכור', () async {
      final local = mishnahEnvelope();
      await currentMishnahRecord(local);
      final imported = {
        '0': {'learn': true},
      };
      final file = File(p.join(tempDir.path, 'merge-progress.json'));
      await file.writeAsString(
        jsonEncode({
          'version': '3.0',
          'includes': {'shamorZachor': true},
          'shamorZachor': {
            'sz:last_touched:43': 0,
            'sz:progress_by_id': jsonEncode({'43': imported}),
          },
        }),
      );
      final marked = mishnahEnvelope(
        marks: {
          'mishnah:101': {'learn': true},
        },
      );
      Future<void>? write;
      final subscription = box.watch(key: 'sz:last_touched:43').listen((_) {
        final progress = jsonDecode(
          box.get('sz:progress_by_id') as String,
        ) as Map<String, dynamic>;
        progress['42'] = marked;
        write = box.put('sz:progress_by_id', jsonEncode(progress));
      });
      addTearDown(subscription.cancel);
      final result = await BackupService.restoreFromBackup(
        file.path,
        mode: BackupImportMode.merge,
      );
      expect(result.added?.shamorZachorBooks, 1);
      expect(write, isNotNull);
      await write;
      expect(jsonDecode(box.get('sz:progress_by_id') as String), {
        '42': marked,
        '43': imported,
      });
    });

    test('קובץ גיבוי אמיתי משמר מעטפת וארכיון ואינו דורס ספר מקומי', () async {
      final record = MishnahProgressRecord.fromChapters(
        chapters: mishnahBookFixture(),
        progress: {
          '0': PageProgress.fromJson({'learn': true, 'custom': true}),
          '1': PageProgress.fromJson({'review2': true}),
        },
        completionDate: '2025-01-02T03:04:05.000',
        columnCompletionDates: {'custom': '2025-01-01T00:00:00.000'},
        lastTouchedIndex: 1,
      ).toJson();
      await currentMishnahRecord(record);
      final archive = await BackupService.createBackup(
        includeSettings: false,
        includeBookmarks: false,
        includeHistory: false,
        includeNotes: false,
        includeWorkspaces: false,
        includeShamorZachor: true,
        includePlugins: false,
      );
      expect(archive.skippedSections, isEmpty);
      final data = jsonDecode(await File(archive.path).readAsString()) as Map;
      final backedUp = jsonDecode(
        (data['shamorZachor'] as Map)['sz:progress_by_id'] as String,
      ) as Map;
      expect(backedUp['42'], record);
      await box.delete('sz:progress_by_id');
      final restored = await BackupService.restoreFromBackup(archive.path);
      expect(restored.skippedSections, isEmpty);
      expect(
        jsonDecode(box.get('sz:progress_by_id') as String)['42'],
        record,
      );
      final local = jsonEncode({
        '42': {
          '1': {'learn': true},
        },
      });
      await box.put('sz:progress_by_id', local);
      final merged = await BackupService.restoreFromBackup(
        archive.path,
        mode: BackupImportMode.merge,
      );
      expect(merged.skippedSections, isEmpty);
      expect(merged.added?.shamorZachorBooks, 0);
      expect(box.get('sz:progress_by_id'), local);
    });

    test('קובץ הגיבוי אינו נקרא ב-UI isolate', () async {
      writeOldBackup({
        'settings': {'key-analyze-probe': 'changed'},
      });
      final spy = _BackupReadSpy();

      final status = await IOOverrides.runWithIOOverrides(
        BackupService.analyzeBackupStatus,
        spy,
      );

      expect(status.hasSignificantChanges, isTrue);
      expect(spy.mainIsolateReads, isEmpty);
    });

    test('שחזור אינו קורא ומפענח את קובץ הגיבוי ב-UI isolate', () async {
      writeOldBackup({
        'version': '2.0',
        'includes': <String, dynamic>{},
      });
      final backup = Directory(
        p.join(tempDir.path, 'backups'),
      ).listSync().whereType<File>().single;
      final spy = _BackupReadSpy();

      await IOOverrides.runWithIOOverrides(
        () => BackupService.restoreFromBackup(backup.path),
        spy,
      );

      expect(spy.mainIsolateReads, isEmpty);
    });

    test('שינוי בהגדרות מסומן, והגדרות זהות אינן מסומנות', () async {
      await Settings.setValue<String>('key-analyze-probe', 'same');
      writeOldBackup({
        'settings': {'key-analyze-probe': 'same'},
      });
      expect(
        (await BackupService.analyzeBackupStatus()).hasSignificantChanges,
        isFalse,
      );

      writeOldBackup({
        'settings': {'key-analyze-probe': 'other'},
      });
      final status = await BackupService.analyzeBackupStatus();
      expect(status.hasSignificantChanges, isTrue);
      expect(status.lastBackupDate, isNotNull);
    });

    test('קובץ גיבוי פגום אינו ממליץ על גיבוי', () async {
      writeOldBackup(const {}, raw: '{not json');
      final status = await BackupService.analyzeBackupStatus();
      expect(status.hasSignificantChanges, isFalse);
      expect(status.lastBackupDate, isNotNull);
    });
  });
}

Future<sqlite3.Database> _openUserBooksDb() async {
  final path = await AppPaths.resolveUserBooksDbPath();
  final schema = MyDatabase.withPath(path);
  await schema.database;
  schema.close();
  final db = sqlite3.sqlite3.open(path);
  db.execute("INSERT INTO category (id, title) VALUES (1, 'קטגוריה')");
  db.execute("INSERT INTO source (id, name) VALUES (1, 'תיקייה')");
  db.execute(
    "INSERT INTO book (id, categoryId, sourceId, title) VALUES (1, 1, 1, 'ספר')",
  );
  return db;
}

/// IOOverrides חלים רק על ה-isolate הנוכחי, ולכן קריאה מתוך Isolate.run אינה נרשמת.
final class _BackupReadSpy extends IOOverrides {
  final mainIsolateReads = <String>[];

  @override
  File createFile(String path) {
    final file = super.createFile(path);
    return p.basename(path).startsWith('otzaria_backup_')
        ? _SpyFile(file, mainIsolateReads)
        : file;
  }
}

class _SpyFile implements File {
  _SpyFile(this._file, this._reads);
  final File _file;
  final List<String> _reads;

  @override
  String get path => _file.path;

  @override
  Future<FileStat> stat() => _file.stat();

  @override
  Future<bool> exists() => _file.exists();

  @override
  Directory get parent => _file.parent;

  @override
  Future<String> readAsString({Encoding encoding = utf8}) {
    _reads.add(path);
    return _file.readAsString(encoding: encoding);
  }

  @override
  String readAsStringSync({Encoding encoding = utf8}) {
    _reads.add(path);
    return _file.readAsStringSync(encoding: encoding);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('$invocation');
}

class _PausingFolderWriteCache extends HiveCache {
  bool pauseNextFolderWrite = false;
  final folderWriteStarted = Completer<void>();
  final _released = Completer<void>();

  void release() {
    if (!_released.isCompleted) _released.complete();
  }

  @override
  Future<void> setObject<T>(String key, T? value) async {
    if (pauseNextFolderWrite &&
        key == SettingsRepository.keyAttachedLibraryFolders) {
      pauseNextFolderWrite = false;
      folderWriteStarted.complete();
      await _released.future;
    }
    await super.setObject(key, value);
  }
}

const _fakeSha =
    '232ab389e58342b612da22a14ff53f30bcc2c21da9bb7dd13f42c9174f222787';
