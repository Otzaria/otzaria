import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;
import 'package:otzaria/library_update/bloc/library_update_bloc.dart';
import 'package:otzaria/library_update/repository/library_update_repository.dart';
import 'package:otzaria/library_update/services/library_db_compaction_service.dart';
import 'package:otzaria/library_update/services/library_runtime_refresh_service.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/utils/file/disk_free_space.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart';

import '../helpers/memory_settings_cache.dart';

class _CompactProgressService implements LibraryUpdateService {
  final LibraryUpdatePlan plan;

  _CompactProgressService(this.plan);

  @override
  Future<LibraryUpdatePlan> checkForUpdate({
    required bool allowPrerelease,
  }) async => plan;

  @override
  Future<LibraryDeltaApplyResult> applyDeltaPlan(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) async {
    onProgress?.call(
      const LibraryUpdateProgress(
        phase: LibraryUpdatePhase.applying,
        stage: 'compact',
      ),
    );
    await Future<void>.delayed(Duration.zero);
    return const LibraryDeltaApplyResult(
      appliedSteps: 1,
      requiresFullIndexRefresh: true,
    );
  }

  @override
  Future<void> applyFullDownload(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    FullDbReplacedCallback? onDbReplaced,
    bool Function()? isCancelled,
  }) async {}

  @override
  Future<bool> hasResumableDownload(LibraryUpdatePlan plan) async => false;
}

class _SpyCompactionService extends LibraryDbCompactionService {
  final List<String> calledDbPaths = [];

  @override
  Future<bool> compactIfNeeded(
    String dbPath, {
    bool force = false,
    void Function()? onCompacting,
  }) async {
    calledDbPaths.add(dbPath);
    onCompacting?.call();
    return true;
  }
}

class _NoopRefreshService extends LibraryRuntimeRefreshService {
  @override
  Future<void> refreshAfterDbUpdate() async {}
}

LibraryUpdateDiscovery _unusedDiscovery() => LibraryUpdateDiscovery(
  client: GithubLibraryReleaseClient(
    httpClient: MockClient((_) async => http.Response('[]', 200)),
  ),
);

class _PatchMapDownloader extends PatchDownloader {
  _PatchMapDownloader(this.patchPaths) : super(decompress: (b) async => b);

  final Map<String, String> patchPaths;

  @override
  Future<String> downloadAndExtract({
    required PatchFileEntry patchFile,
    required String downloadUrl,
    required Directory destDir,
    void Function(int downloaded, int? total)? onProgress,
    void Function(int bytesDone, int bytesTotal)? onVerifyProgress,
    bool Function()? isCancelled,
  }) async => patchPaths[patchFile.file]!;
}

void _writeSchema4SourceDb(
  String dbPath, {
  required int version,
  required String sourceName,
}) {
  final db = sqlite3.sqlite3.open(dbPath);
  try {
    db.execute('CREATE TABLE schema_meta (key TEXT PRIMARY KEY, value TEXT)');
    db.execute(
      "INSERT INTO schema_meta VALUES ('db_version', ?), "
      "('db_schema_version', '4')",
      [version.toString()],
    );
    db.execute('CREATE TABLE source (id INTEGER PRIMARY KEY, name TEXT)');
    db.execute('INSERT INTO source VALUES (1, ?)', [sourceName]);
    db.execute('PRAGMA journal_mode=DELETE');
  } finally {
    db.close();
  }
}

void _writeSourcePatch(
  String patchPath, {
  required int fromVersion,
  required int toVersion,
  required String sourceName,
}) {
  final db = sqlite3.sqlite3.open(patchPath);
  try {
    db.execute('CREATE TABLE patch_meta (key TEXT PRIMARY KEY, value TEXT)');
    db.execute(
      "INSERT INTO patch_meta VALUES ('schema_version', 4), "
      "('from_version', ?), ('to_version', ?)",
      [fromVersion, toVersion],
    );
    db.execute(
      'CREATE TABLE migrations (version INTEGER PRIMARY KEY, sql TEXT)',
    );
    db.execute(
      'CREATE TABLE upsert_schema_meta (key TEXT PRIMARY KEY, value TEXT)',
    );
    db.execute("INSERT INTO upsert_schema_meta VALUES ('db_version', ?)", [
      toVersion.toString(),
    ]);
    db.execute(
      'CREATE TABLE upsert_source (id INTEGER PRIMARY KEY, name TEXT)',
    );
    db.execute('INSERT INTO upsert_source VALUES (1, ?)', [sourceName]);
  } finally {
    db.close();
  }
}

String _logicalHash(String dbPath) {
  final db = sqlite3.sqlite3.open(dbPath, mode: sqlite3.OpenMode.readOnly);
  try {
    return const LogicalContentHasher().compute(
      db,
      tableOrder: hashTableOrderForSchemaVersion(4),
      rowOrder: hashRowOrderForSchemaVersion(4),
    );
  } finally {
    db.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final deltaPlan = LibraryUpdatePlan.delta(
    localVersion: 1,
    targetVersion: 2,
    steps: const [],
  );

  blocTest<LibraryUpdateBloc, LibraryUpdateState>(
    'LibraryUpdateBloc מציג "מכווץ את הספרייה" בשלב compact',
    build: () => LibraryUpdateBloc(
      repository: _CompactProgressService(deltaPlan),
      isOfflineMode: () => false,
      areUpdatesEnabled: () => true,
      allowPrerelease: () => false,
      hasInternet: () async => true,
      isSourceReachable: () async => true,
    ),
    act: (bloc) => bloc.add(const StartLibraryUpdate()),
    wait: const Duration(milliseconds: 50),
    verify: (bloc) {
      expect(bloc.state.status, LibraryUpdateStatus.completed);
    },
    expect: () => contains(
      isA<LibraryUpdateState>()
          .having((s) => s.status, 'status', LibraryUpdateStatus.applying)
          .having((s) => s.message, 'message', 'מכווץ את הספרייה'),
    ),
  );

  group('LibraryUpdateRepository compaction integration', () {
    late Directory tmp;

    setUp(() async {
      tmp = Directory.systemTemp.createTempSync(
        'library_update_compaction_integration_',
      );
      await Settings.init(cacheProvider: MemorySettingsCache());
      await Settings.setValue<String>(
        SettingsRepository.keyLibraryPath,
        tmp.path,
      );
      await Settings.setValue<String>(
        SettingsRepository.keyLibraryFolderName,
        '',
      );
      await Settings.setValue<String>(
        SettingsRepository.keyDbEffectivePath,
        '',
      );
    });

    tearDown(() async {
      await SqliteDataProvider.instance.dispose();
      if (tmp.existsSync()) {
        tmp.deleteSync(recursive: true);
      }
    });

    test(
      'applyDeltaPlan מפעיל את compactionService.compactIfNeeded בסיום עדכון דלתא עם שינויי DB',
      () async {
        final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
        _writeSchema4SourceDb(dbPath, version: 1, sourceName: 'old');
        final expectedPath = p.join(tmp.path, 'expected.db');
        _writeSchema4SourceDb(expectedPath, version: 2, sourceName: 'new');
        final patchPath = p.join(tmp.path, 'patch-1-2.db');
        _writeSourcePatch(
          patchPath,
          fromVersion: 1,
          toVersion: 2,
          sourceName: 'new',
        );

        final spyCompaction = _SpyCompactionService();
        final repository = LibraryUpdateRepository(
          fullDbSizeProbe: (_) async => null,
          discovery: _unusedDiscovery(),
          downloader: _PatchMapDownloader({'patch-1-2.db': patchPath}),
          refreshService: _NoopRefreshService(),
          dbPathProvider: () => dbPath,
          dataRootProvider: () async => tmp.path,
          nowTimestamp: () => '2026-12-03T00:00:00Z',
          diskSpaceProvider: (_) async =>
              const DiskSpaceInfo(volumeId: 'test', freeBytes: 100 << 30),
          applierProvider: () async =>
              const PatchApplier(supportedPatchFormatVersion: 4),
          sqliteTempDirectoryInitializer: () async {},
          compactionService: spyCompaction,
        );

        final plan = LibraryUpdatePlan.delta(
          localVersion: 1,
          targetVersion: 2,
          steps: [
            PatchEdge(
              manifest: DeltaManifest.fromJson({
                'fromVersion': 1,
                'toVersion': 2,
                'fromSchemaVersion': 4,
                'toSchemaVersion': 4,
                'patchFormatVersion': 4,
                'fromContentHash': 'unused',
                'toContentHash': _logicalHash(expectedPath),
                'patchFiles': [
                  {
                    'file': 'patch-1-2.db',
                    'compression': 'zstd',
                    'sha256': 'aa',
                    'size': 1,
                    'uncompressedSha256': 'bb',
                    'uncompressedSize': 1,
                  },
                ],
              }),
              patchFileUrls: const {
                'patch-1-2.db': 'https://example.invalid/p',
              },
              manifestUrl: 'https://example.invalid/m',
            ),
          ],
        );

        final stages = <String?>[];
        final result = await repository.applyDeltaPlan(
          plan,
          onProgress: (progress) {
            if (progress.phase == LibraryUpdatePhase.applying) {
              stages.add(progress.stage);
            }
          },
        );

        expect(result.hasDatabaseChanges, isTrue);
        expect(spyCompaction.calledDbPaths, [dbPath]);
        expect(stages, contains('compact'));
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );
  });
}
