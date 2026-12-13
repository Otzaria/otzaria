import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/user_state/pending_report_store.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/services/direct_error_report_service.dart';
import 'package:otzaria/services/sent_reports_counter.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/backup_service.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';
import 'package:path/path.dart' as p;

import '../test_helpers/link_target_report_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('qa_link_target_backup_');
    Hive.init(temp.path);
    await Hive.openBox<dynamic>(HiveCache.keyName);
    RunnerWindowChannel.debugSupportedOverride = false;
    AppPaths.debugOverrideDataRootPath(temp.path);
    UserStateDatabase.instance.overridePath(p.join(temp.path, 'source.db'));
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
    await DirectErrorReportService.suspendAutomaticFlush();
    await PersonalNotesDatabase.instance.close();
    PluginSystemDatabase.instance.resetForTests();
    UserStateDatabase.instance.close();
    await Hive.close();
    RunnerWindowChannel.debugSupportedOverride = null;
    AppPaths.debugOverrideDataRootPath(null);
    await temp.delete(recursive: true);
  });

  test(
    'portable backup and bulk send preserve unreadable structured records',
    () async {
      final store = PendingReportStore.instance;
      final typed = buildLinkTargetReport(id: 'readable-link');
      final ordinaryJson =
          buildLinkTargetReport(id: 'readable-free-text').toJson()
            ..remove('linkTarget')
            ..['reportKind'] = 'free_text';
      final ordinary = DirectErrorReport.fromJson(ordinaryJson);
      final future = buildLinkTargetReport(id: 'future-link').toJson()
        ..['reportKind'] = 'future_kind'
        ..['futureEvidence'] = {
          'text': '  <b>אָב 😀</b>\r\n\u0000',
          'nested': [
            null,
            0,
            false,
            {'exact': '  יעד  '},
          ],
        };
      final malformed = buildLinkTargetReport(id: 'malformed-link').toJson();
      (malformed['linkTarget'] as Map)['proposed_target'] = '';
      final missingKind = buildLinkTargetReport(
        id: 'missing-link-kind',
      ).toJson()..remove('reportKind');
      final futureSchema = buildLinkTargetReport(
        id: 'future-schema-link',
      ).toJson()..['schemaVersion'] = 3;
      final futureFreeText = {
        ...ordinaryJson,
        'id': 'future-free-text',
        'schemaVersion': 3,
        'futureEvidence': {'unchanged': '  מקור 😀  '},
      };
      final unreadable = [
        future,
        malformed,
        missingKind,
        futureSchema,
        futureFreeText,
      ];

      final requests = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        final payload = jsonDecode(request.body) as Map<String, dynamic>;
        requests.add(payload);
        return http.Response(
          payload['report_kind'] == 'link_target'
              ? '{"link_target_supported":true}'
              : '{}',
          200,
        );
      });
      addTearDown(client.close);
      final service = DirectErrorReportService(
        client: client,
        reportStore: store,
        sentCounter: SentReportsCounter.inMemory(),
      );
      await service.queueReport(ordinary);
      await service.queueReport(typed);
      await store.add(DirectErrorReportService.pendingKind, future);
      await store.add(kLinkTargetsPendingKind, malformed);
      await store.add(DirectErrorReportService.pendingKind, missingKind);
      await store.add(kLinkTargetsPendingKind, futureSchema);
      await store.add(DirectErrorReportService.pendingKind, futureFreeText);
      final before = await service.getPendingReportsSnapshot();
      expect(before.reports, unorderedEquals([ordinary, typed]));
      expect(before.unreadableCount, unreadable.length);

      final backup = await BackupService.createBackup(
        includeSettings: true,
        includeBookmarks: false,
        includeHistory: false,
        includeNotes: false,
        includeWorkspaces: false,
        includeShamorZachor: false,
        includePlugins: false,
      );
      expect(backup.skippedSections, isEmpty);
      final manifest =
          jsonDecode(await File(backup.path).readAsString()) as Map;
      expect(manifest['version'], '3.0');
      final queue =
          manifest['reportQueues'][DirectErrorReportService.queueBoxName]
              as Map;
      expect(queue['pending'], [ordinary.toJson()]);
      expect(
        queue['pendingLinkTargets'],
        unorderedEquals([typed.toJson(), ...unreadable]),
      );
      expect(await service.getPendingReportsCount(), unreadable.length + 2);
      expect(requests, isEmpty);

      // Transfer only the public archive into a fresh database.
      UserStateDatabase.instance.close();
      UserStateDatabase.instance.overridePath(
        p.join(temp.path, 'receiving.db'),
      );
      await BackupService.restoreFromBackup(backup.path);
      final restored = await service.getPendingReportsSnapshot();
      expect(restored.reports, unorderedEquals([ordinary, typed]));
      expect(restored.unreadableCount, unreadable.length);
      expect(await service.getPendingReportsCount(), unreadable.length + 2);
      expect(
        (await store.listByKind(DirectErrorReportService.pendingKind))
            .map((row) => row.payload),
        [ordinary.toJson()],
      );
      final protected = await store.listByKind(kLinkTargetsPendingKind);
      expect(protected, hasLength(unreadable.length + 1));
      for (final raw in unreadable) {
        final row = protected.singleWhere(
          (row) => row.payload['id'] == raw['id'],
        );
        expect(jsonEncode(row.payload), jsonEncode(raw));
        expect(row.kind, kLinkTargetsPendingKind);
      }

      await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, false);
      expect(await service.flushPendingReports(), 2);
      expect(
        requests.map((payload) => payload['report_id']),
        unorderedEquals([ordinary.id, typed.id]),
      );
      expect(
        requests.singleWhere((payload) => payload['report_id'] == typed.id),
        typed.toApiPayload(),
      );
      expect(await service.getPendingReportsCount(), unreadable.length);
      expect(
        (await service.getPendingReportsSnapshot()).unreadableCount,
        unreadable.length,
      );
      final preserved = await store.listByKind(kLinkTargetsPendingKind);
      expect(preserved, hasLength(unreadable.length));
      for (final raw in unreadable) {
        final row = preserved.singleWhere(
          (row) => row.payload['id'] == raw['id'],
        );
        expect(jsonEncode(row.payload), jsonEncode(raw));
      }
      expect(
        await store.listByKind(DirectErrorReportService.pendingKind),
        isEmpty,
      );
      expect(await service.flushPendingReports(), 0);
      expect(requests, hasLength(2));
    },
  );
}
