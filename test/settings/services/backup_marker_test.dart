import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/storage/marker_changes.dart';
import 'package:otzaria/marker/storage/marker_database.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/backup/backup_import_merge.dart';
import 'package:otzaria/settings/services/backup/backup_merge.dart';
import 'package:otzaria/settings/services/backup_service.dart';
import 'package:path/path.dart' as p;

import '../../marker/marker_test_helpers.dart';

const _line = 'בראשית ברא אלהים את השמים ואת הארץ';

/// סימוני המרקר בגיבוי של התוכנה: סעיף תחת ההערות, שחזור, מיזוג וספירה.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late MarkerRepository repository;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('backup_marker_test_');
    Hive.init(tempDir.path);
    await Hive.openBox<dynamic>(HiveCache.keyName);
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
    repository = MarkerRepository(changes: MarkerChanges());
  });

  tearDown(() async {
    await PersonalNotesDatabase.instance.close();
    await MarkerDatabase.instance.close();
    await Hive.close();
    PluginSystemDatabase.instance.resetForTests();
    UserStateDatabase.instance.close();
    RunnerWindowChannel.debugSupportedOverride = null;
    AppPaths.debugOverrideDataRootPath(null);
    await tempDir.delete(recursive: true);
  });

  Future<String> backupNotes() async => (await BackupService.createBackup(
    includeSettings: false,
    includeBookmarks: false,
    includeHistory: false,
    includeNotes: true,
    includeWorkspaces: false,
    includeShamorZachor: false,
    includePlugins: false,
  )).path;

  MarkerHighlight mark(String id, {String color = 'yellow', DateTime? at}) =>
      highlightFor(id, [
        segmentFor(0, _line, 'ברא'),
      ], colorId: color).copyWith(updatedAt: at ?? DateTime.utc(2026, 1, 1));

  test('a backup without marks creates no marker database', () async {
    final path = await backupNotes();
    final backup =
        jsonDecode(await File(path).readAsString()) as Map<String, dynamic>;
    expect((backup['marker'] as Map)['highlights'], isEmpty);
    expect(
      await File(p.join(tempDir.path, 'databases', 'marker.db')).exists(),
      isFalse,
    );
  });

  test('restoring a backup without marks creates no marker database', () async {
    final path = await backupNotes();
    for (final mode in BackupImportMode.values) {
      final result = await BackupService.restoreFromBackup(path, mode: mode);
      expect(result.skippedSections, isNot(contains('marker')));
    }
    expect(
      await File(p.join(tempDir.path, 'databases', 'marker.db')).exists(),
      isFalse,
    );
  });

  test('marks go into the notes section and come back on restore', () async {
    await repository.importHighlights(
      [mark('a'), mark('b', color: 'red')],
      importedLegacy: [(id: 'old-1', book: 'בראשית')],
    );
    final path = await backupNotes();
    final backup =
        jsonDecode(await File(path).readAsString()) as Map<String, dynamic>;
    final section = backup['marker'] as Map<String, dynamic>;
    expect(section['format'], 'otzaria-marker');
    expect(
      [for (final h in section['highlights'] as List) h['id']],
      ['a', 'b'],
    );

    await repository.delete(['a', 'b']);
    final result = await BackupService.restoreFromBackup(path);
    expect(result.skippedSections, isNot(contains('marker')));
    expect((await repository.get('b'))?.colorId, 'red');
    expect(await repository.countAll(), 2);
    expect(await repository.allImportedLegacyIds(), {'old-1'});
  });

  test('the book source of a mark survives backup and restore', () async {
    // מפרש בלי מזהה: המקור נשמר רק בעמודה, ולא נגזר מהמזהה.
    final titleOnly = MarkerHighlight(
      id: 'user',
      bookTitle: 'בראשית',
      bookSource: 'u',
      segments: [segmentFor(0, _line, 'ברא')],
      text: 'ברא',
      colorId: 'yellow',
      colorHex: '#F1E784',
      createdAt: DateTime.utc(2026, 1, 1),
      updatedAt: DateTime.utc(2026, 1, 1),
    );
    await repository.importHighlights([titleOnly, mark('official')]);
    final path = await backupNotes();
    final backup =
        jsonDecode(await File(path).readAsString()) as Map<String, dynamic>;
    expect(
      {
        for (final h in (backup['marker'] as Map)['highlights'] as List)
          h['id']: h['bookSource'],
      },
      {'user': 'u', 'official': 'o'},
    );

    await repository.delete(['user', 'official']);
    await BackupService.restoreFromBackup(path);
    expect(await repository.get('user'), titleOnly);
    expect((await repository.get('official'))?.bookSource, 'o');
  });

  test('a merge keeps a local mark edited after the backup', () async {
    await repository.importHighlights([mark('a'), mark('b')]);
    final path = await backupNotes();
    await repository.restoreBackup([
      mark('a', color: 'red', at: DateTime.utc(2030, 1, 1)),
    ], keepNewerLocal: false);
    await repository.delete(['b']);

    final result = await BackupService.restoreFromBackup(
      path,
      mode: BackupImportMode.merge,
    );
    expect(result.added!.markerHighlights, 1);
    expect((await repository.get('a'))?.colorId, 'red');
    expect(await repository.get('b'), isNotNull);
  });

  test('a damaged marker section is reported, the rest is restored', () async {
    final path = await backupNotes();
    final backup =
        jsonDecode(await File(path).readAsString()) as Map<String, dynamic>;
    backup['marker'] = {'format': 'something else'};
    await File(path).writeAsString(jsonEncode(backup));

    final result = await BackupService.restoreFromBackup(path);
    expect(result.skippedSections, contains('marker'));
  });

  test('archive merge keeps the marks of both backups', () {
    Map<String, dynamic> backup(List<String> ids, String legacy) => {
      'marker': {
        'format': 'otzaria-marker',
        'highlights': [
          for (final id in ids) {'id': id},
        ],
        'importedLegacy': [
          {'id': legacy, 'book': 'בראשית'},
        ],
      },
    };
    final merged = BackupMerge.merge(
      backup(['a', 'b'], 'old-1'),
      backup(['b', 'c'], 'old-2'),
      olderTimestamp: DateTime(2026, 1, 1),
      newerTimestamp: DateTime(2026, 2, 1),
      now: DateTime(2026, 2, 2),
    );
    final marker = merged['marker'] as Map<String, dynamic>;
    expect(
      [for (final h in marker['highlights'] as List) h['id']],
      unorderedEquals(['a', 'b', 'c']),
    );
    expect(
      [for (final l in marker['importedLegacy'] as List) l['id']],
      unorderedEquals(['old-1', 'old-2']),
    );
  });

  test('marker.db is a backed-up store', () {
    expect(BackupService.backedUpStores, contains('marker.db'));
  });
}
