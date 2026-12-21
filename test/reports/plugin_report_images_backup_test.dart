import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/user_state/pending_report_store.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/plugins/services/plugin_report_service.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/backup_service.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';
import 'package:path/path.dart' as p;

PluginReportRecord _record(String id, {bool images = false}) =>
    PluginReportRecord(
      reportId: id,
      pluginUid: 'u',
      pluginName: 'n',
      pluginVersion: '1',
      reportType: 'bug',
      details: 'd',
      platform: 'windows',
      createdAt: DateTime.utc(2026, 10, 1),
      images: images
          ? [
              AppReportImage(
                bytes: Uint8List.fromList([1, 2, 3]),
                fileName: 'a.png',
                mimeType: 'image/png',
              ),
            ]
          : const [],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('plugin_report_backup_');
    Hive.init(temp.path);
    await Hive.openBox<dynamic>(HiveCache.keyName);
    RunnerWindowChannel.debugSupportedOverride = false;
    AppPaths.debugOverrideDataRootPath(temp.path);
    UserStateDatabase.instance.overridePath(p.join(temp.path, 'user_state.db'));
    await Settings.init(cacheProvider: HiveCache());
    await Settings.setValue<String>(
      SettingsRepository.keyBackupPath,
      p.join(temp.path, 'backups'),
    );
    await Settings.setValue<String>(
      SettingsRepository.keyDatabasesPath,
      p.join(temp.path, 'databases'),
    );
    await Settings.setValue<String>(
      SettingsRepository.keyFontFamily,
      'candara',
    );
    await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, true);
  });

  tearDown(() async {
    await PersonalNotesDatabase.instance.close();
    PluginSystemDatabase.instance.resetForTests();
    UserStateDatabase.instance.close();
    await Hive.close();
    RunnerWindowChannel.debugSupportedOverride = null;
    AppPaths.debugOverrideDataRootPath(null);
    await temp.delete(recursive: true);
  });

  test('גיבוי ושחזור: דיווח תוסף עם תמונות חוזר לתור V2 ושדה מוגן', () async {
    final service = PluginReportService();
    await service.submitReport(_record('plain'));
    await service.submitReport(_record('img', images: true));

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
    expect(manifest['version'], '3.0');
    final queue =
        (manifest['reportQueues'] as Map)[PluginReportService.queueBoxName]
            as Map;
    expect((queue['pending'] as List).map((r) => r['reportId']), ['plain']);
    expect((queue['pendingV2'] as List).map((r) => r['reportId']), ['img']);

    UserStateDatabase.instance.close();
    UserStateDatabase.instance.overridePath(p.join(temp.path, 'restored.db'));
    // שחזור על מסד ריק, ואז שוב על אותו מסד כדי לבדוק מיזוג בלי כפילות.
    for (var i = 0; i < 2; i++) {
      await BackupService.restoreFromBackup(backup.path);
      final store = PendingReportStore.instance;
      expect(
        (await store.listByKind(PluginReportService.pendingKind))
            .map((r) => r.payload['reportId']),
        ['plain'],
      );
      final v2 = await store.listByKind(PluginReportService.pendingKindV2);
      expect(v2.map((r) => r.payload['reportId']), ['img']);
      expect(
        PluginReportRecord.fromJson(v2.single.payload).images,
        hasLength(1),
      );
    }
  });
}
