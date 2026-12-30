import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/book_aliases/book_aliases.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/download_network_policy.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/data/cache/acronyms_cache.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/find_ref/repository/find_ref_db_isolate.dart';
import 'package:otzaria/library_update/mirror/library_mirror.dart';
import 'package:otzaria/library_update/mirror/library_mirror_http_client.dart';
import 'package:otzaria/library_update/mirror/library_mirror_patch_downloader.dart';
import 'package:otzaria/library_update/repository/library_update_repository.dart';
import 'package:otzaria/library_update/services/library_access_gate.dart';
import 'package:otzaria/library_update/services/library_db_locks.dart';
import 'package:otzaria/library_update/services/library_runtime_refresh_service.dart';
import 'package:otzaria/library_update/services/startup_recovery_check.dart';
import 'package:otzaria/library_update/services/streaming_patch_downloader.dart';
import 'package:otzaria/library_update/services/update_sqlite_setup.dart';
import 'package:seforim_library_updater/seforim_library_updater.dart'
    hide StreamingPatchDownloader;
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/utils/file/disk_free_space.dart';
import 'package:otzaria/utils/file/zstd_stream_extractor_io.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../helpers/memory_settings_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('library_update_repository_test');
    await Settings.init(cacheProvider: MemorySettingsCache());
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryPath,
      tmp.path,
    );
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryFolderName,
      '',
    );
    await Settings.setValue<String>(SettingsRepository.keyDbEffectivePath, '');
  });

  tearDown(() async {
    await SqliteDataProvider.instance.dispose();
    tmp.deleteSync(recursive: true);
  });

  test('ה-planner של האפליקציה מצהיר על הסכמה שהיא קוראת', () {
    final plans = NetworkLibraryUpdatePlans(_unusedDiscovery());
    expect(DatabaseConstants.readableDbSchemaVersion, 8);
    expect(
      DatabaseConstants.readableDbSchemaVersion,
      lessThanOrEqualTo(kSupportedDbSchemaVersion),
    );
    expect(
      plans.planner.supportedDbSchemaVersion,
      DatabaseConstants.readableDbSchemaVersion,
    );
    // ברירת המחדל של ה-updater נשארת 5, כדי ש-build ישן לא יוריד סכמה 6.
    expect(const LibraryUpdatePlanner().supportedDbSchemaVersion, 5);
  });

  test(
    'applyFullDownload מוריד, מחלץ, מאמת ומחליף DB קטן מקומית',
    () async {
      final lib = _tryOpenSystemLibzstd();
      if (lib == null) {
        markTestSkipped('libzstd אינו זמין במערכת');
        return;
      }

      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      final archive = _fixtureFullDbArchive();
      final refresh = _NoopRefreshService();
      final downloader = PatchDownloader(
        httpClient: MockClient.streaming((request, bodyStream) async {
          return http.StreamedResponse(
            Stream.value(archive),
            200,
            contentLength: archive.length,
          );
        }),
        decompress: (bytes) async => bytes,
      );
      final repository = LibraryUpdateRepository(
        fullDbSizeProbe: (_) async => null,
        plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
        downloader: downloader,
        refreshService: refresh,
        dbPathProvider: () => dbPath,
        dataRootProvider: () async => tmp.path,
        nowTimestamp: () => '2026-06-28T00:00:00Z',
        diskSpaceProvider: (_) async => DiskSpaceInfo.unknown,
        fullDbExtractor:
            (
              archivePath,
              outputPath, {
              required maxOutputBytes,
              isCancelled,
              onProgress,
            }) async {
              await decompressForTest(
                archivePath,
                outputPath,
                lib,
              );
            },
      );
      final plan = LibraryUpdatePlan.fullDownload(
        localVersion: 1,
        targetVersion: 2,
        asset: ReleaseAsset(
          name: DatabaseConstants.databaseArchiveFileName,
          downloadUrl: 'https://x/seforim.db.zst',
          size: archive.length,
        ),
        releaseTag: 'v2',
      );

      DbReadWorker.corruptDatabaseDetected.value = true;
      addTearDown(() => DbReadWorker.corruptDatabaseDetected.value = false);
      await repository.applyFullDownload(
        plan,
        onDbReplaced: () {
          expect(DbReadWorker.corruptDatabaseDetected.value, isFalse);
          expect(File('$dbPath.applying').existsSync(), isFalse);
          DbReadWorker.corruptDatabaseDetected.value = true;
        },
      );
      expect(DbReadWorker.corruptDatabaseDetected.value, isTrue);

      expect(const LocalDbVersionReader().read(dbPath).dbVersion, 2);
      expect(_readMarker(dbPath), 'full-download');
      expect(refresh.called, isTrue);
      expect(File('$dbPath.applying').existsSync(), isFalse);
      expect(File('$dbPath.backup').existsSync(), isFalse);
      expect(File('$dbPath.new').existsSync(), isFalse);
      expect(
        File(
          p.join(tmp.path, 'library_update_cache', 'seforim.db.zst'),
        ).existsSync(),
        isFalse,
      );
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test(
    'applyFullDownload מחלץ DB מפוצל ישירות מחלקיו ומחליף בו את ה-DB',
    () async {
      List<String>? extractedFrom;
      final lib = _tryOpenSystemLibzstd();
      if (lib == null) {
        markTestSkipped('libzstd אינו זמין במערכת');
        return;
      }

      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      final archive = _fixtureFullDbArchive();
      final half = archive.length ~/ 2;
      final parts = [archive.sublist(0, half), archive.sublist(half)];
      const name = 'seforim-schema6.db.zst';
      final split = SplitAsset.fromManifestJson(
        {
          'schemaVersion': 1,
          'archive': name,
          'size': archive.length,
          'sha256': sha256.convert(archive).toString(),
          'parts': [
            for (var i = 0; i < 2; i++)
              {
                'name': '$name.part-00$i',
                'size': parts[i].length,
                'sha256': sha256.convert(parts[i]).toString(),
              },
          ],
        },
        manifestName: '$name.manifest.json',
        partUrls: {
          for (var i = 0; i < 2; i++) '$name.part-00$i': 'https://x/$i',
        },
      );
      final downloader = PatchDownloader(
        httpClient: MockClient.streaming((request, bodyStream) async {
          final part = parts[int.parse(request.url.pathSegments.last)];
          return http.StreamedResponse(
            Stream.value(part),
            200,
            contentLength: part.length,
          );
        }),
        decompress: (bytes) async => bytes,
      );
      final repository = LibraryUpdateRepository(
        fullDbSizeProbe: (_) async => null,
        plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
        downloader: downloader,
        refreshService: _NoopRefreshService(),
        dbPathProvider: () => dbPath,
        dataRootProvider: () async => tmp.path,
        nowTimestamp: () => '2026-06-28T00:00:00Z',
        diskSpaceProvider: (_) async => DiskSpaceInfo.unknown,
        fullDbExtractor: (
          archivePath,
          outputPath, {
          required maxOutputBytes,
          isCancelled,
          onProgress,
        }) async => fail('ארכיון מפוצל אינו מחובר לקובץ אחד'),
        fullDbPartsExtractor:
            (
              archivePaths,
              outputPath, {
              required expectedSize,
              required expectedSha256,
              required maxOutputBytes,
              isCancelled,
              onProgress,
            }) async {
              extractedFrom = archivePaths
                  .map((path) => p.basename(path))
                  .toList();
              // אין עותק מחובר של הארכיון ליד החלקים.
              expect(
                File(
                  p.join(
                    p.dirname(archivePaths.first),
                    '${DatabaseConstants.databaseFileName}.zst',
                  ),
                ).existsSync(),
                isFalse,
              );
              await decompressPartsForTest(
                archivePaths,
                outputPath,
                lib,
                expectedSize: expectedSize,
                expectedSha256: expectedSha256,
              );
            },
      );
      final manifestAsset = ReleaseAsset(
        name: '$name.manifest.json',
        downloadUrl: 'https://x/manifest',
        size: 300,
      );
      await repository.applyFullDownload(
        LibraryUpdatePlan.fullDownload(
          localVersion: 1,
          targetVersion: 2,
          asset: ReleaseAsset.fromSplit(manifestAsset, split),
          releaseTag: 'v2',
        ),
      );

      expect(const LocalDbVersionReader().read(dbPath).dbVersion, 2);
      expect(_readMarker(dbPath), 'full-download');
      expect(extractedFrom, [
        '${DatabaseConstants.databaseFileName}.zst.part-000',
        '${DatabaseConstants.databaseFileName}.zst.part-001',
      ]);
      final leftovers = Directory(
        p.join(tmp.path, 'library_update_cache'),
      ).listSync();
      expect(
        leftovers.map((entry) => p.basename(entry.path)),
        unorderedEquals([
          'update-pipeline.lock',
          '${DatabaseConstants.databaseFileName}.zst.lock',
          '${DatabaseConstants.databaseFileName}.zst.part-000.lock',
          '${DatabaseConstants.databaseFileName}.zst.part-001.lock',
        ]),
      );
      expect(leftovers, everyElement(isA<File>()));
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test(
    'applyFullDownload: קטיעת רשת משאירה קובץ חלקי שההורדה הבאה תמשיך ממנו',
    () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      final bytes = Uint8List.fromList(
        List<int>.generate(4096, (i) => i % 251),
      );
      Stream<List<int>> interrupted() async* {
        yield bytes.sublist(0, 1024);
        throw const SocketException('Failed host lookup');
      }

      final repository = LibraryUpdateRepository(
        fullDbSizeProbe: (_) async => null,
        plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
        downloader: PatchDownloader(
          httpClient: MockClient.streaming(
            (request, bodyStream) async => http.StreamedResponse(
              interrupted(),
              200,
              contentLength: bytes.length,
              headers: {'etag': '"e-1"'},
            ),
          ),
          decompress: (b) async => b,
          networkRetryDelays: const [],
        ),
        refreshService: _NoopRefreshService(),
        dbPathProvider: () => dbPath,
        dataRootProvider: () async => tmp.path,
        nowTimestamp: () => '2026-07-19T00:00:00Z',
        diskSpaceProvider: (_) async => DiskSpaceInfo.unknown,
        fullDbExtractor: (
          a,
          o, {
          required maxOutputBytes,
          isCancelled,
          onProgress,
        }) async => fail('כשל רשת — אסור להגיע לחילוץ'),
      );
      LibraryUpdatePlan planFor(String updatedAt) =>
          LibraryUpdatePlan.fullDownload(
            localVersion: 1,
            targetVersion: 2,
            asset: ReleaseAsset(
              name: DatabaseConstants.databaseArchiveFileName,
              downloadUrl: 'https://x/seforim.db.zst',
              size: bytes.length,
              id: 7,
              updatedAt: updatedAt,
            ),
            releaseTag: 'v2',
          );
      final plan = planFor('2026-07-01T00:00:00Z');

      expect(await repository.hasResumableDownload(plan), isFalse);
      await expectLater(
        repository.applyFullDownload(plan),
        throwsA(predicate(PatchDownloader.isTransientNetworkError)),
      );

      expect(await repository.hasResumableDownload(plan), isTrue);
      // נכס שהוחלף ב-release יורד מאפס — אין להבטיח המשך.
      expect(
        await repository.hasResumableDownload(planFor('2026-08-01T00:00:00Z')),
        isFalse,
      );
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test('ביטול בחילוץ מלא שומר ארכיון לחידוש ואינו משנה את הספרייה', () async {
    final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
    _writeDb(dbPath, version: 1, marker: 'old');
    var cancelled = false;
    final reports = <double>[];
    final repository = _localFullDownloadRepository(
      tmp: tmp,
      dbPath: dbPath,
      maxFullDbBytes: 12345,
      fullDbExtractor:
          (
            archive,
            output, {
            required maxOutputBytes,
            isCancelled,
            onProgress,
          }) async {
            expect(maxOutputBytes, 12345);
            expect(isCancelled, isNotNull);
            await File(output).writeAsString('partial');
            onProgress?.call(0.4);
            cancelled = true;
            if (isCancelled!()) throw const PatchDownloadCancelled();
          },
    );
    await expectLater(
      repository.applyFullDownload(
        _localFullDownloadPlan(),
        isCancelled: () => cancelled,
        onProgress: (progress) {
          if (progress.applyProgress case final value?) reports.add(value);
        },
      ),
      throwsA(isA<PatchDownloadCancelled>()),
    );
    expect(reports, contains(0.4));
    expect(_readMarker(dbPath), 'old');
    expect(File('$dbPath.new').existsSync(), isFalse);
    expect(File('$dbPath.backup').existsSync(), isFalse);
    expect(File('$dbPath.applying').existsSync(), isFalse);
    final archive = File(
      p.join(tmp.path, 'library_update_cache', 'seforim.db.zst'),
    );
    expect(archive.readAsBytesSync(), [1]);
    expect(
      File(PatchDownloader.resumeSidecarPath(archive.path)).existsSync(),
      isTrue,
    );
    expect(
      await repository.hasResumableDownload(_localFullDownloadPlan()),
      isTrue,
    );

    await _localFullDownloadRepository(
      tmp: tmp,
      dbPath: dbPath,
      refreshService: _NoopRefreshService(),
    ).applyFullDownload(_localFullDownloadPlan());
    expect(_readMarker(dbPath), 'new');
    expect(archive.existsSync(), isFalse);
  });

  test('כשל כתיבה בחילוץ מלא מנקה staging ושומר את ההורדה התקינה', () async {
    final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
    _writeDb(dbPath, version: 1, marker: 'old');
    final repository = _localFullDownloadRepository(
      tmp: tmp,
      dbPath: dbPath,
      fullDbExtractor:
          (
            archive,
            output, {
            required maxOutputBytes,
            isCancelled,
            onProgress,
          }) async {
            await File(output).writeAsString('partial');
            throw const FileSystemException('disk full');
          },
    );
    await expectLater(
      repository.applyFullDownload(_localFullDownloadPlan()),
      throwsA(isA<FileSystemException>()),
    );
    expect(_readMarker(dbPath), 'old');
    expect(File('$dbPath.new').existsSync(), isFalse);
    expect(
      await repository.hasResumableDownload(_localFullDownloadPlan()),
      isTrue,
    );
  });

  test('ביטול אחרי חילוץ ולפני ההחלפה שומר את הארכיון ואת ה-DB הישן', () async {
    final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
    _writeDb(dbPath, version: 1, marker: 'old');
    var cancelled = false;
    final repository = _localFullDownloadRepository(tmp: tmp, dbPath: dbPath);
    await expectLater(
      repository.applyFullDownload(
        _localFullDownloadPlan(),
        isCancelled: () => cancelled,
        onProgress: (progress) {
          if (progress.phase == LibraryUpdatePhase.verifying) cancelled = true;
        },
      ),
      throwsA(isA<PatchDownloadCancelled>()),
    );
    expect(_readMarker(dbPath), 'old');
    expect(File('$dbPath.new').existsSync(), isFalse);
    expect(
      await repository.hasResumableDownload(_localFullDownloadPlan()),
      isTrue,
    );
  });

  test(
    'full DB פגום לאחר חילוץ אינו מחליף ספרייה ואינו נשמר ל-resume',
    () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      final repository = _localFullDownloadRepository(
        tmp: tmp,
        dbPath: dbPath,
        fullDbExtractor:
            (
              archive,
              output, {
              required maxOutputBytes,
              isCancelled,
              onProgress,
            }) async {
              await File(output).writeAsString('not a SQLite database');
            },
      );
      await expectLater(
        repository.applyFullDownload(_localFullDownloadPlan()),
        throwsA(isA<sqlite3.SqliteException>()),
      );
      expect(_readMarker(dbPath), 'old');
      expect(File('$dbPath.new').existsSync(), isFalse);
      expect(
        await repository.hasResumableDownload(_localFullDownloadPlan()),
        isFalse,
      );
    },
  );

  test('hasResumableDownload בדלתא: רק patch חלקי עם validator חזק', () async {
    final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
    final repository = _localFullDownloadRepository(tmp: tmp, dbPath: dbPath);
    final plan = _deltaPlan(size: 100);
    final cacheDir = Directory(p.join(tmp.path, 'library_update_cache'))
      ..createSync(recursive: true);
    final partial = File(p.join(cacheDir.path, 'patch.db.zst'));
    final sidecar = File(PatchDownloader.resumeSidecarPath(partial.path));

    expect(await repository.hasResumableDownload(plan), isFalse);

    partial.writeAsBytesSync(List<int>.filled(40, 1));
    sidecar.writeAsStringSync('aa\nW/"weak"');
    expect(await repository.hasResumableDownload(plan), isFalse);

    sidecar.writeAsStringSync('aa\n"strong"');
    expect(await repository.hasResumableDownload(plan), isTrue);
  });

  test(
    'applyFullDownload: ביטול באמצע ההורדה משאיר ארכיון חלקי ו-sidecar ל-resume',
    () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      final bytes = Uint8List.fromList(
        List<int>.generate(4096, (i) => i % 251),
      );
      var cancelled = false;
      final downloader = PatchDownloader(
        httpClient: MockClient.streaming((request, bodyStream) async {
          // ETag חזק — בלעדיו חלקי אינו בר-חידוש ונמחק בכשל (כמו בייצור מול GitHub).
          return http.StreamedResponse(
            Stream.fromIterable([bytes.sublist(0, 1024), bytes.sublist(1024)]),
            200,
            contentLength: bytes.length,
            headers: {'etag': '"e-1"'},
          );
        }),
        decompress: (b) async => b,
      );
      final repository = LibraryUpdateRepository(
        fullDbSizeProbe: (_) async => null,
        plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
        downloader: downloader,
        refreshService: _NoopRefreshService(),
        dbPathProvider: () => dbPath,
        dataRootProvider: () async => tmp.path,
        nowTimestamp: () => '2026-07-19T00:00:00Z',
        diskSpaceProvider: (_) async => DiskSpaceInfo.unknown,
        fullDbExtractor: (
          a,
          o, {
          required maxOutputBytes,
          isCancelled,
          onProgress,
        }) async => fail('ביטול בהורדה — אסור להגיע לחילוץ'),
      );
      final plan = LibraryUpdatePlan.fullDownload(
        localVersion: 1,
        targetVersion: 2,
        asset: ReleaseAsset(
          name: DatabaseConstants.databaseArchiveFileName,
          downloadUrl: 'https://x/seforim.db.zst',
          size: bytes.length,
          id: 7,
          updatedAt: '2026-07-01T00:00:00Z',
        ),
        releaseTag: 'v2',
      );

      await expectLater(
        repository.applyFullDownload(
          plan,
          isCancelled: () => cancelled,
          onProgress: (progress) {
            if ((progress.bytesDownloaded ?? 0) > 0) cancelled = true;
          },
        ),
        throwsA(isA<PatchDownloadCancelled>()),
      );

      final archive = File(
        p.join(tmp.path, 'library_update_cache', 'seforim.db.zst'),
      );
      final sidecar = File(PatchDownloader.resumeSidecarPath(archive.path));
      expect(archive.existsSync(), isTrue);
      expect(archive.lengthSync(), lessThan(bytes.length));
      expect(
        sidecar.readAsStringSync(),
        startsWith('https://x/seforim.db.zst|4096|7|2026-07-01T00:00:00Z'),
      );
      expect(File('$dbPath.new').existsSync(), isFalse);
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test(
    'applyFullDownload: ביטול בזמן המתנה ל-operationQueue עוצר לפני החלפת DB',
    () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      final repository = _localFullDownloadRepository(
        tmp: tmp,
        dbPath: dbPath,
      );
      final plan = _localFullDownloadPlan();
      final blockerStarted = Completer<void>();
      final releaseBlocker = Completer<void>();
      final blocker = DatabaseLibraryProvider.operationQueue.enqueue(() async {
        blockerStarted.complete();
        await releaseBlocker.future;
      });
      await blockerStarted.future;

      var cancelled = false;
      var replacementReported = false;
      final update = repository.applyFullDownload(
        plan,
        isCancelled: () => cancelled,
        onDbReplaced: () => replacementReported = true,
      );
      await _waitUntil(
        () => DatabaseLibraryProvider.operationQueue.busyCount.value >= 2,
      );
      cancelled = true;
      releaseBlocker.complete();
      await blocker;

      await expectLater(update, throwsA(isA<PatchDownloadCancelled>()));
      expect(_readMarker(dbPath), 'old');
      expect(replacementReported, isFalse);
      expect(File('$dbPath.applying').existsSync(), isFalse);
      expect(File('$dbPath.backup').existsSync(), isFalse);
    },
  );

  test(
    'applyFullDownload: ביטול אחרי beginApply ולפני rename משחזר את ה-DB הישן',
    () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      final recovery = _GatedAfterBeginRecovery();
      final repository = _localFullDownloadRepository(
        tmp: tmp,
        dbPath: dbPath,
        recovery: recovery,
      );
      var cancelled = false;
      var replacementReported = false;
      final update = repository.applyFullDownload(
        _localFullDownloadPlan(),
        isCancelled: () => cancelled,
        onDbReplaced: () => replacementReported = true,
      );

      await recovery.beginCompleted.future;
      cancelled = true;
      recovery.releaseBegin.complete();

      await expectLater(update, throwsA(isA<PatchDownloadCancelled>()));
      expect(_readMarker(dbPath), 'old');
      expect(replacementReported, isFalse);
      expect(File('$dbPath.applying').existsSync(), isFalse);
      expect(File('$dbPath.backup').existsSync(), isFalse);
    },
  );

  test('המסד נפתח מחדש לפני סיום ניקוי הגיבוי', () async {
    final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
    _writeDb(dbPath, version: 1, marker: 'old');
    final recovery = _GatedBackupCleanupRecovery();
    final gate = LibraryAccessGate(
      renameProbe: false,
      selfAccess: LibraryAccessRoutine(
        suspend: () async {},
        resume: (dbReplaced) async {
          expect(dbReplaced, isTrue);
          expect(_readMarker(dbPath), 'new');
        },
      ),
    );
    final repository = _localFullDownloadRepository(
      tmp: tmp,
      dbPath: dbPath,
      recovery: recovery,
      accessGate: gate,
    );
    var replacementReported = false;
    final update = repository.applyFullDownload(
      _localFullDownloadPlan(),
      onDbReplaced: () {
        replacementReported = true;
        throw StateError('replacement listener failed');
      },
    );
    try {
      await recovery.cleanupStarted.future;
      await _waitUntil(() => !gate.isSuspending);
      expect(replacementReported, isTrue);
      expect(File('$dbPath.applying').existsSync(), isFalse);
      expect(File('$dbPath.backup').existsSync(), isTrue);
      expect(DatabaseLibraryProvider.operationQueue.busyCount.value, 1);
    } finally {
      recovery.releaseCleanup.complete();
      await update;
    }
    expect(File('$dbPath.backup').existsSync(), isFalse);
  });

  test('כשל בניקוי הגיבוי אחרי commit משאיר את המסד החדש', () async {
    final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
    _writeDb(dbPath, version: 1, marker: 'old');
    final recovery = _GatedBackupCleanupRecovery();
    final repository = _localFullDownloadRepository(
      tmp: tmp,
      dbPath: dbPath,
      recovery: recovery,
    );
    var replacementReported = false;
    final update = repository.applyFullDownload(
      _localFullDownloadPlan(),
      onDbReplaced: () => replacementReported = true,
    );
    final result = expectLater(update, throwsStateError);

    await recovery.cleanupStarted.future;
    recovery.releaseCleanup.completeError(StateError('cleanup failed'));
    await result;

    expect(replacementReported, isTrue);
    expect(_readMarker(dbPath), 'new');
    expect(File('$dbPath.applying').existsSync(), isFalse);
    expect(File('$dbPath.backup').existsSync(), isTrue);
  });

  test('rollback אחרי החלפה משמר את סימון הפגימה של המסד הישן', () async {
    final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
    _writeDb(dbPath, version: 1, marker: 'old');
    DbReadWorker.corruptDatabaseDetected.value = true;
    addTearDown(() => DbReadWorker.corruptDatabaseDetected.value = false);
    final repository = _localFullDownloadRepository(
      tmp: tmp,
      dbPath: dbPath,
      recovery: _FailingFinishRecovery(),
    );

    await expectLater(
      repository.applyFullDownload(_localFullDownloadPlan()),
      throwsStateError,
    );

    expect(_readMarker(dbPath), 'old');
    expect(DbReadWorker.corruptDatabaseDetected.value, isTrue);
  });

  test(
    'applyFullDownload: commit מדווח לפני refresh גם אם refresh נכשל',
    () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      final refresh = _ThrowingRefreshService();
      DbReadWorker.corruptDatabaseDetected.value = true;
      addTearDown(() => DbReadWorker.corruptDatabaseDetected.value = false);
      final repository = _localFullDownloadRepository(
        tmp: tmp,
        dbPath: dbPath,
        refreshService: refresh,
      );
      var replacementReported = false;

      await expectLater(
        repository.applyFullDownload(
          _localFullDownloadPlan(),
          onDbReplaced: () {
            replacementReported = true;
            expect(_readMarker(dbPath), 'new');
            expect(refresh.called, isFalse);
          },
        ),
        throwsA(isA<StateError>()),
      );

      expect(DbReadWorker.corruptDatabaseDetected.value, isFalse);
      expect(replacementReported, isTrue);
      expect(refresh.called, isTrue);
      expect(_readMarker(dbPath), 'new');
    },
  );

  test(
    'applyFullDownload: כשל חילוץ מוחק ארכיון ו-sidecar — מונע לולאת resume',
    () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      final bytes = Uint8List.fromList(List<int>.filled(2048, 7));
      final downloader = PatchDownloader(
        httpClient: MockClient.streaming((request, bodyStream) async {
          return http.StreamedResponse(
            Stream.value(bytes),
            200,
            contentLength: bytes.length,
          );
        }),
        decompress: (b) async => b,
      );
      final repository = LibraryUpdateRepository(
        fullDbSizeProbe: (_) async => null,
        plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
        downloader: downloader,
        refreshService: _NoopRefreshService(),
        dbPathProvider: () => dbPath,
        dataRootProvider: () async => tmp.path,
        nowTimestamp: () => '2026-07-19T00:00:00Z',
        diskSpaceProvider: (_) async => DiskSpaceInfo.unknown,
        fullDbExtractor: (
          a,
          o, {
          required maxOutputBytes,
          isCancelled,
          onProgress,
        }) async => throw const FormatException('ארכיון פגום'),
      );
      final plan = LibraryUpdatePlan.fullDownload(
        localVersion: 1,
        targetVersion: 2,
        asset: ReleaseAsset(
          name: DatabaseConstants.databaseArchiveFileName,
          downloadUrl: 'https://x/seforim.db.zst',
          size: bytes.length,
        ),
        releaseTag: 'v2',
      );

      await expectLater(
        repository.applyFullDownload(plan),
        throwsA(isA<Exception>()),
      );

      final archive = File(
        p.join(tmp.path, 'library_update_cache', 'seforim.db.zst'),
      );
      expect(archive.existsSync(), isFalse);
      expect(
        File(PatchDownloader.resumeSidecarPath(archive.path)).existsSync(),
        isFalse,
      );
      expect(File('$dbPath.new').existsSync(), isFalse);
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test('הורדה מלאה שהחליפה את ה-DB מוחקת סימון "לא מאומת"', () async {
    final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
    _writeDb(dbPath, version: 1, marker: 'old');
    const markers = OfflineLibraryDbRecoveryService();
    markers.markUnverified(dbPath, 1);

    await _localFullDownloadRepository(
      tmp: tmp,
      dbPath: dbPath,
      refreshService: _NoopRefreshService(),
    ).applyFullDownload(_localFullDownloadPlan());

    expect(_readMarker(dbPath), 'new');
    expect(File(markers.unverifiedMarkerPathFor(dbPath)).existsSync(), isFalse);
  });

  test('הורדה מלאה שנכשלה לפני ההחלפה משאירה את סימון "לא מאומת"', () async {
    final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
    _writeDb(dbPath, version: 1, marker: 'old');
    const markers = OfflineLibraryDbRecoveryService();
    markers.markUnverified(dbPath, 1);

    await expectLater(
      _localFullDownloadRepository(
        tmp: tmp,
        dbPath: dbPath,
        fullDbExtractor: (
          archive,
          output, {
          required maxOutputBytes,
          isCancelled,
          onProgress,
        }) async => throw const FileSystemException('disk full'),
      ).applyFullDownload(_localFullDownloadPlan()),
      throwsA(isA<FileSystemException>()),
    );

    expect(markers.unverifiedVersion(dbPath), 1);
  });

  group('applyFullDownload: בדיקת מקום פנוי לפני ההורדה', () {
    const oneGb = 1 << 30;

    LibraryUpdateRepository repo(
      Future<DiskSpaceInfo> Function(String dirPath) diskSpaceProvider,
      String dbPath, {
      int? frameSize,
    }) {
      return LibraryUpdateRepository(
        fullDbSizeProbe: (_) async => frameSize,
        plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
        downloader: PatchDownloader(
          // כל הגעה לרשת מסומנת בחריגה ייחודית — הבדיקות מבחינות בינה לבין
          // כשל מקום פנוי.
          httpClient: MockClient.streaming(
            (request, bodyStream) async => throw Exception('download-started'),
          ),
          decompress: (b) async => b,
        ),
        refreshService: _NoopRefreshService(),
        dbPathProvider: () => dbPath,
        dataRootProvider: () async => tmp.path,
        nowTimestamp: () => '2026-08-19T00:00:00Z',
        diskSpaceProvider: diskSpaceProvider,
        fullDbExtractor: (
          a,
          o, {
          required maxOutputBytes,
          isCancelled,
          onProgress,
        }) async => fail('אסור להגיע לחילוץ'),
      );
    }

    LibraryUpdatePlan plan() => LibraryUpdatePlan.fullDownload(
      localVersion: 1,
      targetVersion: 2,
      asset: ReleaseAsset(
        name: DatabaseConstants.databaseArchiveFileName,
        downloadUrl: 'https://x/seforim.db.zst',
        size: oneGb,
      ),
      releaseTag: 'v2',
    );

    test('resume של חלק מפוצל מזוכה בשטח', () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      final cacheDir = Directory(p.join(tmp.path, 'library_update_cache'))
        ..createSync(recursive: true);
      final dest = p.join(cacheDir.path, 'seforim.db.zst');
      final bytes = List<int>.filled(1000, 7);
      final hash = sha256.convert(bytes).toString();
      final split = SplitAsset(
        archive: 'seforim-schema6.db.zst',
        size: 2000,
        sha256: 'a' * 64,
        manifestName: 'seforim-schema6.db.zst.manifest.json',
        parts: [
          for (var i = 0; i < 2; i++)
            SplitAssetPart(
              name: 'part-$i',
              size: 1000,
              sha256: hash,
              downloadUrl: 'https://x/$i',
            ),
        ],
      );
      File(PatchDownloader.splitPartPath(dest, 0)).writeAsBytesSync(bytes);
      File(
        '${PatchDownloader.splitPartPath(dest, 0)}.resume',
      ).writeAsStringSync('https://x/manifest|2000|||part-0|$hash');
      final repository = repo(
        (_) async =>
            const DiskSpaceInfo(volumeId: 'same', freeBytes: 8 * oneGb),
        dbPath,
      );
      final downloadPlan = LibraryUpdatePlan.fullDownload(
        localVersion: 1,
        targetVersion: 2,
        asset: ReleaseAsset.fromSplit(
          const ReleaseAsset(
            name: 'seforim-schema6.db.zst.manifest.json',
            downloadUrl: 'https://x/manifest',
            size: 300,
          ),
          split,
        ),
        releaseTag: 'v2',
      );
      await expectLater(
        repository.applyFullDownload(downloadPlan),
        throwsA(isNot(isA<LibraryUpdateDiskSpaceException>())),
      );
    });

    test('אותו volume בלי מספיק מקום — נכשל עם הודעה ברורה', () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      final repository = repo(
        (_) async => const DiskSpaceInfo(volumeId: 'C:\\', freeBytes: oneGb),
        dbPath,
      );

      await expectLater(
        repository.applyFullDownload(plan()),
        throwsA(
          isA<LibraryUpdateDiskSpaceException>().having(
            (e) => e.message,
            'message',
            contains('אין מספיק מקום פנוי'),
          ),
        ),
      );
    });

    group('כונן FAT32 (מגבלת 4GiB-1 לקובץ)', () {
      const fat32 = DiskSpaceInfo(
        volumeId: 'E:',
        freeBytes: 100 * oneGb,
        supportsLargeFiles: false,
      );
      const ntfs = DiskSpaceInfo(volumeId: 'E:', freeBytes: 100 * oneGb);
      final reachesDownload = throwsA(
        isA<Exception>().having(
          (error) => error.toString(),
          'message',
          contains('download-started'),
        ),
      );

      test('מסד יעד מעל 4GiB נחסם לפני ההורדה, עם הודעה ברורה', () async {
        final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
        _writeDb(dbPath, version: 1, marker: 'old');
        final repository = repo(
          (_) async => fat32,
          dbPath,
          frameSize: 4878761984,
        );

        await expectLater(
          repository.applyFullDownload(plan()),
          throwsA(
            isA<LibraryUpdateFileSizeLimitException>().having(
              (e) => e.message,
              'message',
              allOf(contains('FAT32'), contains('NTFS')),
            ),
          ),
        );
      });

      test('אותו מסד בכונן שתומך בקבצים גדולים ממשיך להורדה', () async {
        final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
        _writeDb(dbPath, version: 1, marker: 'old');
        final repository = repo(
          (_) async => ntfs,
          dbPath,
          frameSize: 4878761984,
        );

        await expectLater(
          repository.applyFullDownload(plan()),
          reachesDownload,
        );
      });

      for (final frameSize in [4 * oneGb - 1, null]) {
        test('גודל frame של $frameSize מאפשר הורדה ב-FAT32', () async {
          final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
          _writeDb(dbPath, version: 1, marker: 'old');
          final repository = repo(
            (_) async => fat32,
            dbPath,
            frameSize: frameSize,
          );

          await expectLater(
            repository.applyFullDownload(plan()),
            reachesDownload,
          );
        });
      }
    });

    test(
      'volumes נפרדים: כונן החילוץ מלא נתפס גם כשכונן ההורדה פנוי',
      () async {
        final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
        _writeDb(dbPath, version: 1, marker: 'old');
        final repository = repo(
          (dirPath) async => dirPath.contains('library_update_cache')
              ? const DiskSpaceInfo(volumeId: 'D:\\', freeBytes: 100 * oneGb)
              : const DiskSpaceInfo(volumeId: 'C:\\', freeBytes: oneGb),
          dbPath,
        );

        await expectLater(
          repository.applyFullDownload(plan()),
          throwsA(
            isA<LibraryUpdateDiskSpaceException>().having(
              (e) => e.message,
              'message',
              contains('לחילוץ'),
            ),
          ),
        );
      },
    );

    test('גודל מחולץ מכותרת הארכיון משמש בבדיקת המקום', () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      final repository = repo(
        (_) async => const DiskSpaceInfo(
          volumeId: 'same',
          freeBytes: 6 * oneGb,
        ),
        dbPath,
        frameSize: 4418928640,
      );

      // 1GiB הורדה + כ-4.4GB חילוץ + מרווח ביטחון נכנסים ב-6GiB.
      await expectLater(
        repository.applyFullDownload(plan()),
        throwsA(isNot(isA<LibraryUpdateDiskSpaceException>())),
      );
    });

    test('שיא חיבור חלקי v38 אינו נספר לתוך שיא החילוץ', () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      const partSizes = [1992294400, 254447448];
      final asset = ReleaseAsset.fromSplit(
        const ReleaseAsset(
          name: 'seforim-schema7.db.zst.manifest.json',
          downloadUrl: 'https://x/manifest',
          size: 589,
        ),
        SplitAsset(
          archive: 'seforim-schema7.db.zst',
          manifestName: 'seforim-schema7.db.zst.manifest.json',
          size: 2246741848,
          sha256: 'a' * 64,
          parts: [
            for (final (index, size) in partSizes.indexed)
              SplitAssetPart(
                name: 'part-$index',
                size: size,
                sha256: 'b' * 64,
                downloadUrl: 'https://x/part-$index',
              ),
          ],
        ),
      );
      final splitPlan = LibraryUpdatePlan.fullDownload(
        localVersion: 1,
        targetVersion: 2,
        asset: asset,
        releaseTag: 'v2',
      );
      LibraryUpdateRepository withFreeBytes(int freeBytes) => repo(
        (_) async => DiskSpaceInfo(volumeId: 'same', freeBytes: freeBytes),
        dbPath,
        frameSize: 4418928640,
      );

      await expectLater(
        withFreeBytes(7000000000).applyFullDownload(splitPlan),
        throwsA(isNot(isA<LibraryUpdateDiskSpaceException>())),
      );
      await expectLater(
        withFreeBytes(6900000000).applyFullDownload(splitPlan),
        throwsA(isA<LibraryUpdateDiskSpaceException>()),
      );
    });

    test('גודל frame גדול מהשטח הפנוי נחסם לפני הורדה', () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      final repository = repo(
        (_) async => const DiskSpaceInfo(
          volumeId: 'same',
          freeBytes: 6 * oneGb,
        ),
        dbPath,
        frameSize: 8 * oneGb,
      );
      await expectLater(
        repository.applyFullDownload(plan()),
        throwsA(isA<LibraryUpdateDiskSpaceException>()),
      );
    });

    test('מקום פנוי מספיק — הבדיקה עוברת וההורדה מתחילה', () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      final repository = repo(
        (_) async =>
            const DiskSpaceInfo(volumeId: 'C:\\', freeBytes: 100 * oneGb),
        dbPath,
      );

      // ההורדה עצמה נכשלת בכוונה (MockClient זורק fail) — מספיק לוודא
      // שהכשל אינו כשל מקום פנוי, כלומר הבדיקה לא חסמה.
      await expectLater(
        repository.applyFullDownload(plan()),
        throwsA(isNot(isA<LibraryUpdateDiskSpaceException>())),
      );
    });

    test('patch מחולץ ישן נמחק לפני בדיקת המקום', () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      final cacheDir = Directory(p.join(tmp.path, 'library_update_cache'))
        ..createSync(recursive: true);
      final stale = File(p.join(cacheDir.path, 'patch-v9-v10.db'))
        ..writeAsBytesSync(List<int>.filled(2000, 0));
      final repository = repo(
        (_) async => DiskSpaceInfo(
          volumeId: 'C:\\',
          freeBytes: stale.existsSync() ? oneGb : 100 * oneGb,
        ),
        dbPath,
      );

      await expectLater(
        repository.applyFullDownload(plan()),
        throwsA(isNot(isA<LibraryUpdateDiskSpaceException>())),
      );
      expect(stale.existsSync(), isFalse);
    });

    group('אנדרואיד: volume לפי הנתיב', () {
      const archivePath =
          '/data/user/0/org.otzaria.otzaria/app_flutter/'
          'library_update_cache/seforim.db.zst';

      Future<void> check({
        required String dbDir,
        required int dataFree,
        required int dbFree,
      }) =>
          LibraryUpdateRepository(
            fullDbSizeProbe: (_) async => null,
            plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
            downloader: PatchDownloader(decompress: (b) async => b),
            isAndroid: true,
            diskSpaceProvider: (dirPath) async => dirPath.startsWith('/data/')
                ? DiskSpaceInfo(
                    volumeId: '/dev/block/dm-47',
                    freeBytes: dataFree,
                  )
                : DiskSpaceInfo(volumeId: '/dev/fuse', freeBytes: dbFree),
          ).ensureDiskSpaceForFullDownload(
            archivePath: archivePath,
            archiveSpace: (peak: 2 * oneGb, retained: 2 * oneGb),
            dbDir: dbDir,
            extractedDbSize: 4418928640,
          );

      test('אחסון משותף ו-/data נבדקים מול סכום הארכיון והחילוץ', () async {
        // 6GiB מספיקים לכל אחד בנפרד, אבל לא לסכומם.
        await expectLater(
          check(
            dbDir: '/storage/emulated/0/ספרים',
            dataFree: 6 * oneGb,
            dbFree: 6 * oneGb,
          ),
          throwsA(
            isA<LibraryUpdateDiskSpaceException>().having(
              (e) => e.message,
              'message',
              contains('להורדה ולחילוץ'),
            ),
          ),
        );
      });

      test('כרטיס SD הוא volume נפרד: כל צד נבדק בנפרד', () async {
        const sdDir = '/storage/1A2B-3C4D/ספרים';
        await check(dbDir: sdDir, dataFree: 8 * oneGb, dbFree: 8 * oneGb);
        await expectLater(
          check(dbDir: sdDir, dataFree: 100 * oneGb, dbFree: oneGb),
          throwsA(
            isA<LibraryUpdateDiskSpaceException>().having(
              (e) => e.message,
              'message',
              contains('לחילוץ הספרייה'),
            ),
          ),
        );
        await expectLater(
          check(dbDir: sdDir, dataFree: oneGb, dbFree: 100 * oneGb),
          throwsA(
            isA<LibraryUpdateDiskSpaceException>().having(
              (e) => e.message,
              'message',
              contains('להורדת הספרייה'),
            ),
          ),
        );
      });
    });
  });

  group('applyDeltaPlan: בדיקת מקום פנוי לפני הורדת הצעד', () {
    const oneGb = 1 << 30;

    LibraryUpdateRepository repo(
      Future<DiskSpaceInfo> Function(String dirPath) diskSpaceProvider,
      String dbPath, {
      PatchDownloader? downloader,
    }) {
      return LibraryUpdateRepository(
        fullDbSizeProbe: (_) async => null,
        plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
        downloader:
            downloader ??
            PatchDownloader(
              httpClient: MockClient.streaming(
                (request, bodyStream) async =>
                    throw Exception('download-started'),
              ),
              decompress: (b) async => b,
            ),
        refreshService: _NoopRefreshService(),
        dbPathProvider: () => dbPath,
        dataRootProvider: () async => tmp.path,
        nowTimestamp: () => '2026-09-07T00:00:00Z',
        diskSpaceProvider: diskSpaceProvider,
      );
    }

    test('אותו volume בלי מקום לדחוס+מחולץ+WAL — נכשל לפני ההורדה', () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      final repository = repo(
        (_) async =>
            const DiskSpaceInfo(volumeId: 'C:\\', freeBytes: 2 * oneGb),
        dbPath,
      );

      await expectLater(
        repository.applyDeltaPlan(
          _deltaPlan(size: oneGb, uncompressedSize: 2 * oneGb),
        ),
        throwsA(
          isA<LibraryUpdateDiskSpaceException>().having(
            (e) => e.message,
            'message',
            contains('אין מספיק מקום פנוי'),
          ),
        ),
      );
    });

    test('FAT32: נפח ה-patch לבדו אינו חוסם עדכון דלתא', () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      final downloadStarted = StateError('download-started');
      final repository = repo(
        (path) async => path.contains('library_update_cache')
            ? const DiskSpaceInfo(volumeId: 'D:', freeBytes: 100 * oneGb)
            : const DiskSpaceInfo(
                volumeId: 'E:',
                freeBytes: 100 * oneGb,
                supportsLargeFiles: false,
              ),
        dbPath,
        downloader: _StagingDownloader(
          {},
          onFetch: (_, _) async => throw downloadStarted,
        ),
      );
      // קובץ ה-patch עצמו קטן מהמגבלה, אך סכומו עם גודל המסד חורג ממנה.
      const patchBytes = 4 * oneGb - 4096;
      expect(await File(dbPath).length() + patchBytes, greaterThan(4 * oneGb));
      await expectLater(
        repository.applyDeltaPlan(
          _deltaPlan(size: oneGb, uncompressedSize: patchBytes),
        ),
        throwsA(same(downloadStarted)),
      );
    });

    test('volumes נפרדים: אין מקום ל-WAL ליד ה-DB', () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      final repository = repo(
        (dirPath) async => dirPath.contains('library_update_cache')
            ? const DiskSpaceInfo(volumeId: 'D:\\', freeBytes: 100 * oneGb)
            : const DiskSpaceInfo(volumeId: 'C:\\', freeBytes: oneGb),
        dbPath,
      );

      await expectLater(
        repository.applyDeltaPlan(
          _deltaPlan(size: oneGb, uncompressedSize: 2 * oneGb),
        ),
        throwsA(
          isA<LibraryUpdateDiskSpaceException>().having(
            (e) => e.message,
            'message',
            contains('להחלת'),
          ),
        ),
      );
    });

    test('patch מחולץ קיים אינו נספר כמקום שיידרש להורדה', () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      final cacheDir = Directory(p.join(tmp.path, 'library_update_cache'))
        ..createSync(recursive: true);
      final contents = List<int>.filled(2000, 0);
      File(p.join(cacheDir.path, 'patch.db')).writeAsBytesSync(contents);
      final repository = repo(
        (_) async => const DiskSpaceInfo(volumeId: 'C:\\', freeBytes: 2500),
        dbPath,
        downloader: StreamingPatchDownloader(
          httpClient: MockClient.streaming(
            (request, bodyStream) async => throw Exception('אסור להוריד'),
          ),
          extractor: (
            archive,
            output, {
            required maxOutputBytes,
            isCancelled,
            onProgress,
          }) async => fail('אסור לחלץ'),
        ),
      );

      // בלי השימוש החוזר היו נדרשים 5000 בייטים ובדיקת המקום הייתה חוסמת.
      await expectLater(
        repository.applyDeltaPlan(
          _deltaPlan(
            size: 1000,
            uncompressedSize: 2000,
            uncompressedSha256: sha256.convert(contents).toString(),
          ),
        ),
        throwsA(isNot(isA<LibraryUpdateDiskSpaceException>())),
      );
    });

    test(
      'patch מחולץ בגודל נכון אך hash שגוי אינו עוקף את בדיקת המקום',
      () async {
        final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
        _writeDb(dbPath, version: 1, marker: 'old');
        final cacheDir = Directory(p.join(tmp.path, 'library_update_cache'))
          ..createSync(recursive: true);
        final extracted = File(p.join(cacheDir.path, 'patch.db'))
          ..writeAsBytesSync(List<int>.filled(2000, 0));
        final repository = repo(
          (_) async => const DiskSpaceInfo(volumeId: 'C:\\', freeBytes: 2500),
          dbPath,
          downloader: StreamingPatchDownloader(
            httpClient: MockClient.streaming(
              (request, bodyStream) async => throw Exception('אסור להוריד'),
            ),
          ),
        );

        await expectLater(
          repository.applyDeltaPlan(
            _deltaPlan(
              size: 1000,
              uncompressedSize: 2000,
              uncompressedSha256: sha256
                  .convert(List<int>.filled(2000, 1))
                  .toString(),
            ),
          ),
          throwsA(isA<LibraryUpdateDiskSpaceException>()),
        );
        expect(extracted.existsSync(), isFalse);
      },
    );

    test('partial דחוס בלי sidecar אינו מנוכה מדרישת המקום', () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      final cacheDir = Directory(p.join(tmp.path, 'library_update_cache'))
        ..createSync(recursive: true);
      File(p.join(cacheDir.path, 'patch.db.zst')).writeAsBytesSync(
        List<int>.filled(400, 0),
      );
      final repository = repo(
        (_) async => const DiskSpaceInfo(volumeId: 'C:\\', freeBytes: 4800),
        dbPath,
      );

      await expectLater(
        repository.applyDeltaPlan(
          _deltaPlan(size: 1000, uncompressedSize: 2000),
        ),
        throwsA(isA<LibraryUpdateDiskSpaceException>()),
      );
    });

    test(
      'partial דחוס עם sidecar מטוקן שגוי אינו מנוכה מדרישת המקום',
      () async {
        final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
        _writeDb(dbPath, version: 1, marker: 'old');
        final cacheDir = Directory(p.join(tmp.path, 'library_update_cache'))
          ..createSync(recursive: true);
        final partial = File(p.join(cacheDir.path, 'patch.db.zst'))
          ..writeAsBytesSync(List<int>.filled(400, 0));
        File(PatchDownloader.resumeSidecarPath(partial.path)).writeAsStringSync(
          'wrong-token\n"etag-v1"',
        );
        final repository = repo(
          (_) async => const DiskSpaceInfo(volumeId: 'C:\\', freeBytes: 4800),
          dbPath,
        );

        await expectLater(
          repository.applyDeltaPlan(
            _deltaPlan(size: 1000, uncompressedSize: 2000),
          ),
          throwsA(isA<LibraryUpdateDiskSpaceException>()),
        );
      },
    );

    test('partial דחוס בלי ETag חזק אינו מנוכה מדרישת המקום', () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      final cacheDir = Directory(p.join(tmp.path, 'library_update_cache'))
        ..createSync(recursive: true);
      final partial = File(p.join(cacheDir.path, 'patch.db.zst'))
        ..writeAsBytesSync(List<int>.filled(400, 0));
      File(PatchDownloader.resumeSidecarPath(partial.path)).writeAsStringSync(
        'aa\nW/"weak-etag"',
      );
      final repository = repo(
        (_) async => const DiskSpaceInfo(volumeId: 'C:\\', freeBytes: 4800),
        dbPath,
      );

      await expectLater(
        repository.applyDeltaPlan(
          _deltaPlan(size: 1000, uncompressedSize: 2000),
        ),
        throwsA(isA<LibraryUpdateDiskSpaceException>()),
      );
    });

    test('partial דחוס עם token ו-ETag חזקים מנוכה מדרישת המקום', () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      final cacheDir = Directory(p.join(tmp.path, 'library_update_cache'))
        ..createSync(recursive: true);
      final partial = File(p.join(cacheDir.path, 'patch.db.zst'))
        ..writeAsBytesSync(List<int>.filled(400, 0));
      File(PatchDownloader.resumeSidecarPath(partial.path)).writeAsStringSync(
        'aa\n"etag-v1"',
      );
      final repository = repo(
        (_) async => const DiskSpaceInfo(volumeId: 'C:\\', freeBytes: 4800),
        dbPath,
      );

      await expectLater(
        repository.applyDeltaPlan(
          _deltaPlan(size: 1000, uncompressedSize: 2000),
        ),
        throwsA(isNot(isA<LibraryUpdateDiskSpaceException>())),
      );
    });

    test('patch של תוכנית אחרת נמחק גם כשהריצה נעצרת על חוסר מקום', () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      final cacheDir = Directory(p.join(tmp.path, 'library_update_cache'))
        ..createSync(recursive: true);
      final stale = File(p.join(cacheDir.path, 'patch-v9-v10.db'))
        ..writeAsBytesSync(List<int>.filled(2000, 0));
      final repository = repo(
        (_) async => const DiskSpaceInfo(volumeId: 'C:\\', freeBytes: 10),
        dbPath,
      );

      // בלי הניקוי המוקדם, השריד היה תופס את המקום שחסר וחוסם כל ניסיון הבא.
      await expectLater(
        repository.applyDeltaPlan(
          _deltaPlan(size: 1000, uncompressedSize: 2000),
        ),
        throwsA(isA<LibraryUpdateDiskSpaceException>()),
      );
      expect(stale.existsSync(), isFalse);
    });

    test('מקום פנוי מספיק — הבדיקה עוברת וההורדה מתחילה', () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      final repository = repo(
        (_) async =>
            const DiskSpaceInfo(volumeId: 'C:\\', freeBytes: 100 * oneGb),
        dbPath,
      );

      await expectLater(
        repository.applyDeltaPlan(
          _deltaPlan(size: oneGb, uncompressedSize: 2 * oneGb),
        ),
        throwsA(isNot(isA<LibraryUpdateDiskSpaceException>())),
      );
    });
  });

  test(
    'applyDeltaPlan: ה-apply ב-isolate אינו לוכד את ה-downloader הלא-sendable',
    () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');

      // downloader עם http.Client אמיתי (IOClient — לא-sendable, כמו בייצור),
      // אך מחזיר patch מקומי בלי רשת.
      final downloader = _LocalPatchDownloader(p.join(tmp.path, 'patch.db'));
      final repository = LibraryUpdateRepository(
        fullDbSizeProbe: (_) async => null,
        plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
        downloader: downloader,
        refreshService: _NoopRefreshService(),
        dbPathProvider: () => dbPath,
        dataRootProvider: () async => tmp.path,
        nowTimestamp: () => '2026-06-28T00:00:00Z',
      );

      // onProgress שלוכד Completer לא-sendable — מדמה את ה-bloc האמיתי, שלוכד
      // _Emitter/_AsyncCompleter ב-onProgress. שני מקורות לא-sendable נבדקים
      // יחד: ה-repository (HttpClient) וה-onProgress (Completer).
      final emitterLike = Completer<void>();

      // רגרסיה: לפני התיקון ה-spawn נכשל ב-ArgumentError "object is unsendable"
      // (ה-closure לכד את ה-repository או את onStage→onProgress). אחרי התיקון
      // ה-apply רץ ב-isolate ונכשל על ה-patch הריק → PatchApplyException.
      await expectLater(
        repository.applyDeltaPlan(
          _deltaPlan(),
          onProgress: (_) => emitterLike.future.ignore(),
        ),
        throwsA(isA<PatchApplyException>()),
      );
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test('applyDeltaPlan מעביר התקדמות אימות מה-downloader', () async {
    final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
    _writeDb(dbPath, version: 1, marker: 'old');
    final repository = LibraryUpdateRepository(
      fullDbSizeProbe: (_) async => null,
      plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
      downloader: _LocalPatchDownloader(
        p.join(tmp.path, 'patch.db'),
        verifyProgress: (64, 128),
      ),
      refreshService: _NoopRefreshService(),
      dbPathProvider: () => dbPath,
      dataRootProvider: () async => tmp.path,
      nowTimestamp: () => '2026-09-08T00:00:00Z',
    );
    final reports = <LibraryUpdateProgress>[];

    await expectLater(
      repository.applyDeltaPlan(_deltaPlan(), onProgress: reports.add),
      throwsA(isA<PatchApplyException>()),
    );

    expect(
      reports,
      contains(
        isA<LibraryUpdateProgress>()
            .having((p) => p.phase, 'phase', LibraryUpdatePhase.verifying)
            .having((p) => p.stepIndex, 'stepIndex', 0)
            .having((p) => p.totalSteps, 'totalSteps', 1)
            .having((p) => p.applyProgress, 'applyProgress', 0.5),
      ),
    );
  });

  test(
    'applyDeltaPlan מחזיר את היומן ל-DELETE גם כשה-apply נכשל',
    () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');

      final repository = LibraryUpdateRepository(
        fullDbSizeProbe: (_) async => null,
        plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
        downloader: _LocalPatchDownloader(p.join(tmp.path, 'patch.db')),
        refreshService: _NoopRefreshService(),
        dbPathProvider: () => dbPath,
        dataRootProvider: () async => tmp.path,
        nowTimestamp: () => '2026-06-28T00:00:00Z',
      );

      await expectLater(
        repository.applyDeltaPlan(_deltaPlan()),
        throwsA(isA<PatchApplyException>()),
      );

      // יומן WAL שנשאר היה שובר פתיחת RO על מדיה לקריאה-בלבד.
      expect(_journalMode(dbPath), 'delete');
      expect(File('$dbPath-wal').existsSync(), isFalse);
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  for (final allowWrite in [true, false]) {
    test(
      'ACL ${allowWrite ? 'מתיר' : 'חוסם'} כתיבה נבדק בהחלה בלי חסימה מוקדמת שגויה',
      () async {
        final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
        final expectedPath = p.join(tmp.path, 'expected.db');
        final patchPath = p.join(tmp.path, 'patch-1-2.db');
        _writeSchema4SourceDb(dbPath, version: 1, sourceName: 'old');
        _writeSchema4SourceDb(expectedPath, version: 2, sourceName: 'new');
        _writeSourcePatch(
          patchPath,
          fromVersion: 1,
          toVersion: 2,
          sourceName: 'new',
        );
        await _setReadOnly(dbPath, allowWrite);
        await _setMacWriteAcl(dbPath, allowWrite: allowWrite);
        var downloaded = false;
        final before = File(dbPath).readAsBytesSync();
        final modified = File(dbPath).lastModifiedSync();
        final repository = LibraryUpdateRepository(
          fullDbSizeProbe: (_) async => null,
          plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
          downloader: _LocalPatchDownloader(
            patchPath,
            beforeReturn: () async {
              downloaded = true;
            },
          ),
          refreshService: _NoopRefreshService(),
          dbPathProvider: () => dbPath,
          dataRootProvider: () async => tmp.path,
        );
        final plan = _schema4DeltaPlan([
          _schema4Edge(
            fromVersion: 1,
            toVersion: 2,
            patchName: 'patch-1-2.db',
            toHash: _logicalHash(expectedPath),
          ),
        ]);
        try {
          if (allowWrite) {
            final result = await repository.applyDeltaPlan(plan);
            expect(result.appliedSteps, 1);
            expect(const LocalDbVersionReader().read(dbPath).dbVersion, 2);
          } else {
            await expectLater(
              repository.applyDeltaPlan(plan),
              throwsA(isA<LibraryUpdateReadOnlyException>()),
            );
            expect(File(dbPath).readAsBytesSync(), before);
            expect(File(dbPath).lastModifiedSync(), modified);
          }
          expect(downloaded, isTrue);
          expect(File('$dbPath-wal').existsSync(), isFalse);
          expect(File('$dbPath-journal').existsSync(), isFalse);
        } finally {
          await _clearMacAcl(dbPath);
          await _setReadOnly(dbPath, false);
        }
      },
      skip: !Platform.isMacOS,
    );
  }

  test('עדכון דלתא טוען מחדש כללי כינויים גם בלי ספרים שהשתנו', () async {
    final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
    final expectedPath = p.join(tmp.path, 'expected.db');
    final patchPath = p.join(tmp.path, 'patch-1-2.db');
    _writeSchema4SourceDb(dbPath, version: 1, sourceName: 'library');
    _writeSchema4SourceDb(expectedPath, version: 2, sourceName: 'library');
    _writeSourcePatch(
      patchPath,
      fromVersion: 1,
      toVersion: 2,
      sourceName: 'library',
    );
    final patch = sqlite3.sqlite3.open(patchPath);
    try {
      patch.execute('INSERT INTO migrations VALUES (1, ?), (2, ?)', [
        'CREATE TABLE book_alias_rule (id INTEGER PRIMARY KEY, kind TEXT, '
            'pattern TEXT, replacement TEXT)',
        "INSERT INTO book_alias_rule VALUES (1, 'phrase', 'תוספות', 'תוס')",
      ]);
    } finally {
      patch.close();
    }
    final cache = AcronymsCache.instance;
    cache.clear();
    addTearDown(cache.clear);
    await Settings.setValue<String>(
      SettingsRepository.keyDbEffectivePath,
      dbPath,
    );
    await SqliteDataProvider.instance.initialize();
    await LibraryProviderManager.instance.initialize();
    await cache.warmUp();
    expect(cache.isLoaded, isTrue);
    expect(derivedBookAliases('תוספות על ברכות', cache.aliasRules), isEmpty);
    final repository = LibraryUpdateRepository(
      fullDbSizeProbe: (_) async => null,
      plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
      downloader: _LocalPatchDownloader(patchPath),
      dbPathProvider: () => dbPath,
      dataRootProvider: () async => tmp.path,
    );

    final result = await repository.applyDeltaPlan(
      _schema4DeltaPlan([
        _schema4Edge(
          fromVersion: 1,
          toVersion: 2,
          patchName: 'patch-1-2.db',
          toHash: _logicalHash(expectedPath),
        ),
      ]),
    );

    expect(result.appliedSteps, 1);
    expect(result.changedBookIds, isEmpty);
    await cache.warmUp();
    expect(derivedBookAliases('תוספות על ברכות', cache.aliasRules), [
      'תוס על ברכות',
    ]);
  });

  test('הורדה מלאה מחליפה קובץ קריאה בלבד בתיקייה ניתנת לכתיבה', () async {
    final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
    _writeDb(dbPath, version: 1, marker: 'old');
    await _setReadOnly(dbPath, true);
    try {
      await _localFullDownloadRepository(
        tmp: tmp,
        dbPath: dbPath,
        refreshService: _NoopRefreshService(),
      ).applyFullDownload(_localFullDownloadPlan());
      expect(_readMarker(dbPath), 'new');
      expect(const LocalDbVersionReader().read(dbPath).dbVersion, 2);
      expect(
        File(
          const LibraryDbRecoveryService().markerPathFor(dbPath),
        ).existsSync(),
        isFalse,
      );
    } finally {
      await _setReadOnly(dbPath, false);
      final backupPath = const LibraryDbRecoveryService().backupPathFor(dbPath);
      if (File(backupPath).existsSync()) await _setReadOnly(backupPath, false);
    }
  });

  for (final full in [true, false]) {
    test('בדיקת ${full ? 'מלאה' : 'דלתא'} אינה יוצרת מסד חסר', () async {
      final dbPath = p.join(tmp.path, 'missing.db');
      final stopped = StateError('permissions passed');
      final repository = LibraryUpdateRepository(
        fullDbSizeProbe: (_) async => null,
        plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
        downloader: _LocalPatchDownloader(p.join(tmp.path, 'patch.db')),
        dbPathProvider: () => dbPath,
        dataRootProvider: () async => tmp.path,
        diskSpaceProvider: (_) async => throw stopped,
      );
      await expectLater(
        full
            ? repository.applyFullDownload(_localFullDownloadPlan())
            : repository.applyDeltaPlan(_deltaPlan()),
        throwsA(same(stopped)),
      );
      expect(File(dbPath).existsSync(), isFalse);
    });
  }

  for (final full in [true, false]) {
    test('תיקייה חסומה עוצרת ${full ? 'מלאה' : 'דלתא'} לפני הורדה', () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      final result = await Process.run('chmod', ['555', tmp.path]);
      expect(result.exitCode, 0);
      try {
        final repository = LibraryUpdateRepository(
          fullDbSizeProbe: (_) async => null,
          plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
          downloader: _LocalPatchDownloader(p.join(tmp.path, 'patch.db')),
          dbPathProvider: () => dbPath,
          dataRootProvider: () async => tmp.path,
          diskSpaceProvider: (_) async => fail('אסור להגיע להכנת ההורדה'),
        );
        await expectLater(
          full
              ? repository.applyFullDownload(_localFullDownloadPlan())
              : repository.applyDeltaPlan(_deltaPlan()),
          throwsA(isA<LibraryUpdateReadOnlyException>()),
        );
      } finally {
        await Process.run('chmod', ['755', tmp.path]);
      }
    }, skip: Platform.isWindows);
  }

  test('ACL שחוסם החלפה מלאה מוצג כשגיאת הרשאות והמקור נשמר', () async {
    final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
    _writeDb(dbPath, version: 1, marker: 'old');
    final result = await Process.run('chmod', [
      '+a',
      'user:${Platform.environment['USER']!} deny delete',
      dbPath,
    ]);
    expect(result.exitCode, 0);
    try {
      await expectLater(
        _localFullDownloadRepository(
          tmp: tmp,
          dbPath: dbPath,
          refreshService: _NoopRefreshService(),
        ).applyFullDownload(_localFullDownloadPlan()),
        throwsA(isA<LibraryUpdateReadOnlyException>()),
      );
      expect(_readMarker(dbPath), 'old');
      expect(File('$dbPath.new').existsSync(), isFalse);
    } finally {
      await _clearMacAcl(dbPath);
    }
  }, skip: !Platform.isMacOS);

  test('כשל I/O בקאש ה-patch אינו ממופה להרשאות מסד הספרייה', () async {
    final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
    final patchPath = p.join(tmp.path, 'cache', 'patch.db');
    _writeDb(dbPath, version: 1, marker: 'old');
    final error = FileSystemException(
      'cache I/O failure',
      patchPath,
      const OSError('I/O failure', 5),
    );
    final repository = LibraryUpdateRepository(
      fullDbSizeProbe: (_) async => null,
      plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
      downloader: _LocalPatchDownloader(
        patchPath,
        beforeReturn: () async => throw error,
      ),
      dbPathProvider: () => dbPath,
      dataRootProvider: () async => tmp.path,
    );
    await expectLater(
      repository.applyDeltaPlan(_deltaPlan()),
      throwsA(same(error)),
    );
  });

  for (final beforeDownload in [true, false]) {
    test(
      'SQLITE_READONLY ${beforeDownload ? 'לפני' : 'אחרי'} ההורדה ממופה עם הנתיב (issue #2346)',
      () async {
        final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
        final expectedPath = p.join(tmp.path, 'expected.db');
        final patchPath = p.join(tmp.path, 'patch-1-2.db');
        _writeSchema4SourceDb(dbPath, version: 1, sourceName: 'old');
        _writeSchema4SourceDb(expectedPath, version: 2, sourceName: 'new');
        _writeSourcePatch(
          patchPath,
          fromVersion: 1,
          toVersion: 2,
          sourceName: 'new',
        );
        if (beforeDownload) await _setReadOnly(dbPath, true);
        var downloaded = false;
        final repository = LibraryUpdateRepository(
          fullDbSizeProbe: (_) async => null,
          plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
          downloader: _LocalPatchDownloader(
            patchPath,
            beforeReturn: () async {
              downloaded = true;
              if (!beforeDownload) await _setReadOnly(dbPath, true);
            },
          ),
          refreshService: _NoopRefreshService(),
          dbPathProvider: () => dbPath,
          dataRootProvider: () async => tmp.path,
        );
        AppPaths.debugOverrideDataRootPath(tmp.path);
        try {
          await expectLater(
            repository.applyDeltaPlan(
              _schema4DeltaPlan([
                _schema4Edge(
                  fromVersion: 1,
                  toVersion: 2,
                  patchName: 'patch-1-2.db',
                  toHash: _logicalHash(expectedPath),
                ),
              ]),
            ),
            throwsA(
              isA<LibraryUpdateReadOnlyException>().having(
                (e) => e.toString(),
                'message',
                allOf(contains('הרשאת כתיבה'), contains(tmp.path)),
              ),
            ),
          );
          // מאפיין "קריאה בלבד" של Windows נעצר כבר לפני ההורדה.
          expect(downloaded, !(beforeDownload && Platform.isWindows));
          if (downloaded) {
            await ErrorLogFile.flushPending(
              timeout: const Duration(seconds: 30),
            );
            final log = ErrorLogFile.resolveFile().readAsStringSync();
            expect(log, contains('journal_mode=WAL failed'));
            expect(log, contains('readonly database'));
          }
          expect(const LocalDbVersionReader().read(dbPath).dbVersion, 1);
        } finally {
          await _setReadOnly(dbPath, false);
          AppPaths.debugOverrideDataRootPath(null);
        }
      },
    );
  }

  test(
    'נסיגה מ-WAL לסגירת חיבור ה-RO נרשמת ל-errors.txt',
    () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      AppPaths.debugOverrideDataRootPath(tmp.path);
      // קורא באמצע transaction מחזיק נעילה משותפת: ההמרה ל-WAL לא תופסת.
      final reader = sqlite3.sqlite3.open(dbPath)
        ..execute('BEGIN')
        ..select('SELECT value FROM marker');

      final repository = LibraryUpdateRepository(
        fullDbSizeProbe: (_) async => null,
        plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
        downloader: _LocalPatchDownloader(p.join(tmp.path, 'patch.db')),
        refreshService: _NoopRefreshService(),
        dbPathProvider: () => dbPath,
        dataRootProvider: () async => tmp.path,
        nowTimestamp: () => '2026-09-07T00:00:00Z',
      );

      try {
        await expectLater(
          repository.applyDeltaPlan(_deltaPlan()),
          throwsA(anything),
        );
        await ErrorLogFile.flushPending(timeout: const Duration(seconds: 30));
        final log = ErrorLogFile.resolveFile().readAsStringSync();
        expect(log, contains('journal_mode=WAL failed'));
        expect(log, contains('database is locked'));
      } finally {
        reader.close();
        AppPaths.debugOverrideDataRootPath(null);
      }
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test(
    'קריאה ארוכה שמסתיימת אחרי הניסיון הראשון לא מבטלת את ההמרה ל-WAL',
    () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
      AppPaths.debugOverrideDataRootPath(tmp.path);
      final reader = sqlite3.sqlite3.open(dbPath)
        ..execute('BEGIN')
        ..select('SELECT value FROM marker');
      Timer? release;
      final modesAtApply = <String>[];

      final repository = LibraryUpdateRepository(
        fullDbSizeProbe: (_) async => null,
        plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
        // הניסיון הראשון ממתין 5 שניות לנעילה; הקורא משתחרר בזמן הניסיון השני.
        downloader: _LocalPatchDownloader(
          p.join(tmp.path, 'patch.db'),
          beforeReturn: () async =>
              release = Timer(const Duration(seconds: 6), reader.close),
        ),
        refreshService: _NoopRefreshService(),
        dbPathProvider: () => dbPath,
        dataRootProvider: () async => tmp.path,
        // נקרא ב-beginApply, אחרי ההמרה ופתיחת הקוראים מחדש.
        nowTimestamp: () {
          modesAtApply.add(_journalMode(dbPath));
          return '2026-09-07T00:00:00Z';
        },
      );

      try {
        await expectLater(
          repository.applyDeltaPlan(_deltaPlan()),
          throwsA(isA<PatchApplyException>()),
        );
        expect(release, isNotNull);
        expect(modesAtApply.single, 'wal');
        await ErrorLogFile.flushPending(timeout: const Duration(seconds: 30));
        final log = ErrorLogFile.resolveFile();
        expect(
          log.existsSync() ? log.readAsStringSync() : '',
          isNot(contains('journal_mode=WAL failed')),
        );
        expect(_journalMode(dbPath), 'delete');
      } finally {
        if (release?.isActive ?? true) {
          release?.cancel();
          reader.close();
        }
        AppPaths.debugOverrideDataRootPath(null);
      }
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  group('נעילת מסד בהחלת דלתא (issue #5955)', () {
    const fastLocks = LibraryUpdateLockPolicy(
      journalModeBusyTimeout: Duration(milliseconds: 200),
      writeLockBusyTimeout: Duration(milliseconds: 100),
      writeLockAttempts: 2,
      writeLockRetryDelay: Duration(milliseconds: 50),
    );

    late String dbPath;
    late String patchPath;
    late String expectedPath;
    late LibraryUpdatePlan plan;

    setUp(() {
      dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      expectedPath = p.join(tmp.path, 'expected.db');
      patchPath = p.join(tmp.path, 'patch-1-2.db');
      _writeSchema4SourceDb(dbPath, version: 1, sourceName: 'old');
      _writeSchema4SourceDb(expectedPath, version: 2, sourceName: 'new');
      _writeSourcePatch(
        patchPath,
        fromVersion: 1,
        toVersion: 2,
        sourceName: 'new',
      );
      plan = _schema4DeltaPlan([
        _schema4Edge(
          fromVersion: 1,
          toVersion: 2,
          patchName: 'patch-1-2.db',
          toHash: _logicalHash(expectedPath),
        ),
      ]);
      AppPaths.debugOverrideDataRootPath(tmp.path);
    });

    tearDown(() => AppPaths.debugOverrideDataRootPath(null));

    LibraryUpdateRepository buildRepository({
      PatchApplier? applier,
      LibraryDbRecoveryService recovery = const LibraryDbRecoveryService(),
      Map<String, String>? patches,
      LibraryRuntimeRefreshService? refreshService,
      LibraryUpdateLockPolicy lockPolicy = fastLocks,
      Future<void> Function()? sqliteTempDirectoryInitializer,
    }) => LibraryUpdateRepository(
      fullDbSizeProbe: (_) async => null,
      plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
      downloader: _PatchMapDownloader(
        patches ?? {'patch-1-2.db': patchPath},
      ),
      refreshService: refreshService ?? _NoopRefreshService(),
      recovery: recovery,
      dbPathProvider: () => dbPath,
      dataRootProvider: () async => tmp.path,
      nowTimestamp: () => '2026-11-28T00:00:00Z',
      lockPolicy: lockPolicy,
      applierProvider: applier == null ? null : () async => applier,
      sqliteTempDirectoryInitializer: sqliteTempDirectoryInitializer,
    );

    Future<String> readLog() async {
      await ErrorLogFile.flushPending(timeout: const Duration(seconds: 30));
      final file = ErrorLogFile.resolveFile();
      return file.existsSync() ? file.readAsStringSync() : '';
    }

    TypeMatcher<LibraryUpdateDatabaseBusyException> busyException(
      String stage,
    ) => isA<LibraryUpdateDatabaseBusyException>()
        .having((e) => e.stage, 'stage', stage)
        .having((e) => e.primaryCode, 'primaryCode', 5)
        .having((e) => e.cause, 'cause', isA<sqlite3.SqliteException>());

    test('ביטול אחרי תחילת ההכנות עוצר עדכון גם כשה-WAL זמין', () async {
      var cancelled = false;
      final repository = buildRepository(
        sqliteTempDirectoryInitializer: () async => cancelled = true,
      );

      await expectLater(
        repository.applyDeltaPlan(plan, isCancelled: () => cancelled),
        throwsA(isA<PatchDownloadCancelled>()),
      );

      expect(const LocalDbVersionReader().read(dbPath).dbVersion, 1);
      expect(SqliteDataProvider.instance.isClosedForExternalWrite, isFalse);
      expect(_journalMode(dbPath), 'delete');
    });

    test('נעילה במסד הדלתא שומרת את קוד SQLite בלי לרשום נתיב', () async {
      final writer = sqlite3.sqlite3.open(patchPath)
        ..execute('BEGIN EXCLUSIVE');
      try {
        await expectLater(
          buildRepository().applyDeltaPlan(plan),
          throwsA(
            busyException('apply').having(
              (error) => error.extendedCode,
              'extendedCode',
              sqliteBusyCode,
            ),
          ),
        );
        expect(const LocalDbVersionReader().read(dbPath).dbVersion, 1);
        expect(File(patchPath).existsSync(), isTrue);
        final log = await readLog();
        expect(log, contains('Library Update: database busy'));
        expect(log, isNot(contains(patchPath)));
      } finally {
        writer.close();
      }
    });

    test(
      'חיבור לא מנוהל נועל: שגיאה ייעודית לפני כל שינוי, ה-patch נשמר '
      'והניסיון הבא מצליח',
      () async {
        final reader = sqlite3.sqlite3.open(dbPath)
          ..execute('BEGIN')
          ..select('SELECT name FROM source');
        try {
          await expectLater(
            buildRepository().applyDeltaPlan(plan),
            throwsA(busyException('write-lock')),
          );
          expect(const LocalDbVersionReader().read(dbPath).dbVersion, 1);
          expect(_readSourceName(dbPath), 'old');
          expect(File(patchPath).existsSync(), isTrue);
          expect(SqliteDataProvider.instance.isClosedForExternalWrite, isFalse);
          expect(_journalMode(dbPath), 'delete');
          final log = await readLog();
          expect(log, contains('Run id:'));
          expect(log, contains('WAL attempt 1:'));
          expect(log, contains('WAL attempt 2:'));
          expect(log, contains('Write-lock attempt 2:'));
          expect(log, contains('database is locked'));
        } finally {
          reader.close();
        }

        final result = await buildRepository().applyDeltaPlan(plan);

        expect(result.appliedSteps, 1);
        expect(const LocalDbVersionReader().read(dbPath).dbVersion, 2);
        expect(_readSourceName(dbPath), 'new');
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );

    test(
      'נעילה שמשתחררת בין ניסיונות תפיסת הנעילה לא מכשילה את העדכון',
      () async {
        final reader = sqlite3.sqlite3.open(dbPath)
          ..execute('BEGIN')
          ..select('SELECT name FROM source');
        final release = Timer(const Duration(milliseconds: 900), reader.close);
        try {
          final result = await buildRepository(
            lockPolicy: const LibraryUpdateLockPolicy(
              journalModeBusyTimeout: Duration(milliseconds: 200),
              writeLockBusyTimeout: Duration(milliseconds: 100),
              writeLockAttempts: 6,
              writeLockRetryDelay: Duration(milliseconds: 400),
            ),
          ).applyDeltaPlan(plan);

          expect(result.appliedSteps, 1);
          expect(const LocalDbVersionReader().read(dbPath).dbVersion, 2);
        } finally {
          if (release.isActive) {
            release.cancel();
            reader.close();
          }
        }
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );

    test(
      'BUSY אמיתי בתוך ה-apply ממופה לשגיאה ייעודית, נרשם עם שלב הכשל '
      'וה-patch נשמר',
      () async {
        await expectLater(
          buildRepository(
            applier: const _BusyApplier(),
          ).applyDeltaPlan(plan),
          throwsA(busyException('apply')),
        );

        expect(const LocalDbVersionReader().read(dbPath).dbVersion, 1);
        expect(File(patchPath).existsSync(), isTrue);
        expect(SqliteDataProvider.instance.isClosedForExternalWrite, isFalse);
        expect(_journalMode(dbPath), 'delete');
        final log = await readLog();
        expect(log, contains('Failure stage: apply'));
        expect(log, contains('Last apply stage: upserts'));
        expect(log, contains('Transaction started: true'));
        expect(log, contains('db_version after failure: 1'));
        expect(log, contains('Reopen after failure: ok'));
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );

    test(
      'ביטול בין ניסיונות תפיסת הנעילה עוצר לפני כל שינוי במסד',
      () async {
        final reader = sqlite3.sqlite3.open(dbPath)
          ..execute('BEGIN')
          ..select('SELECT name FROM source');
        var cancelled = false;
        final flip = Timer(
          const Duration(milliseconds: 800),
          () => cancelled = true,
        );
        try {
          await expectLater(
            buildRepository(
              lockPolicy: const LibraryUpdateLockPolicy(
                journalModeBusyTimeout: Duration(milliseconds: 200),
                writeLockBusyTimeout: Duration(milliseconds: 100),
                writeLockAttempts: 20,
                writeLockRetryDelay: Duration(milliseconds: 200),
              ),
            ).applyDeltaPlan(plan, isCancelled: () => cancelled),
            throwsA(isA<PatchDownloadCancelled>()),
          );
          expect(const LocalDbVersionReader().read(dbPath).dbVersion, 1);
          expect(SqliteDataProvider.instance.isClosedForExternalWrite, isFalse);
          expect(_journalMode(dbPath), 'delete');
        } finally {
          flip.cancel();
          reader.close();
        }
        await readLog();
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );

    test(
      'רשומת journal_mode=WAL failed מציגה רק שדות שרלוונטיים לפני ההחלה',
      () async {
        final reader = sqlite3.sqlite3.open(dbPath)
          ..execute('BEGIN')
          ..select('SELECT name FROM source');
        try {
          await expectLater(
            buildRepository().applyDeltaPlan(plan),
            throwsA(busyException('write-lock')),
          );
        } finally {
          reader.close();
        }
        final entry = (await readLog())
            .split('=== ')
            .firstWhere(
              (e) => e.startsWith('Library Update: journal_mode=WAL failed'),
            );
        expect(entry, contains('Run id:'));
        expect(entry, contains('WAL attempt 2:'));
        expect(entry, contains('Apply: n/a - not started'));
        for (final misleading in [
          'Transaction started',
          'Rollback:',
          'db_version after failure',
          'Attached',
          'Apply elapsed',
          'Failure stage',
          'Last apply stage',
          'Reopen after failure',
        ]) {
          expect(entry, isNot(contains(misleading)));
        }
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );

    test('כשל ב-rollback לא מסתיר את שגיאת הנעילה המקורית', () async {
      await expectLater(
        buildRepository(
          applier: const _BusyApplier(),
          recovery: _FailingRollbackRecovery(),
        ).applyDeltaPlan(plan),
        throwsA(busyException('apply')),
      );
      expect(SqliteDataProvider.instance.isClosedForExternalWrite, isFalse);
      // הרישום לוג רץ ברקע; בלי להמתין לו ה-tearDown מוחק את התיקייה באמצע כתיבה.
      final log = await readLog();
      expect(log, contains('Library Update: database busy'));
      expect(log, contains('Library Update: cleanup after failed apply'));
    }, timeout: const Timeout(Duration(seconds: 30)));

    test(
      'שני צעדים והמסד נעול: המקטע כולו נדחה, ה-patches נשמרים והחזרה '
      'ממשיכה מהם',
      () async {
        final expected3 = p.join(tmp.path, 'expected3.db');
        final patch23 = p.join(tmp.path, 'patch-2-3.db');
        _writeSchema4SourceDb(expected3, version: 3, sourceName: 'newer');
        _writeSourcePatch(
          patch23,
          fromVersion: 2,
          toVersion: 3,
          sourceName: 'newer',
        );
        final edge23 = _schema4Edge(
          fromVersion: 2,
          toVersion: 3,
          patchName: 'patch-2-3.db',
          fromHash: plan.deltaSteps.single.manifest.toContentHash,
          toHash: _logicalHash(expected3),
        );
        final twoSteps = _schema4DeltaPlan([plan.deltaSteps.single, edge23]);
        final refresh = _NoopRefreshService();

        await expectLater(
          buildRepository(
            applier: const _BusyApplier(busyToVersion: 3),
            patches: {'patch-1-2.db': patchPath, 'patch-2-3.db': patch23},
            refreshService: refresh,
          ).applyDeltaPlan(twoSteps),
          throwsA(busyException('apply')),
        );
        expect(const LocalDbVersionReader().read(dbPath).dbVersion, 1);
        expect(_readSourceName(dbPath), 'old');
        expect(refresh.called, isFalse);
        expect(File(patchPath).existsSync(), isTrue);
        expect(File(patch23).existsSync(), isTrue);

        final resumed = await buildRepository(
          patches: {'patch-1-2.db': patchPath, 'patch-2-3.db': patch23},
        ).applyDeltaPlan(twoSteps);

        expect(resumed.appliedSteps, 2);
        expect(const LocalDbVersionReader().read(dbPath).dbVersion, 3);
        expect(_readSourceName(dbPath), 'newer');
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );
  });

  group('הבאה מקדימה של ה-patch הבא', () {
    late String dbPath;
    late String patch12;
    late String patch23;
    late LibraryUpdatePlan twoSteps;
    final events = <LibraryUpdateProgress>[];
    final order = <String>[];

    setUp(() {
      events.clear();
      order.clear();
      AppPaths.debugOverrideDataRootPath(tmp.path);
      dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      final expected2 = p.join(tmp.path, 'expected2.db');
      final expected3 = p.join(tmp.path, 'expected3.db');
      patch12 = p.join(tmp.path, 'patch-1-2.db');
      patch23 = p.join(tmp.path, 'patch-2-3.db');
      _writeSchema4SourceDb(dbPath, version: 1, sourceName: 'old');
      _writeSchema4SourceDb(expected2, version: 2, sourceName: 'new');
      _writeSchema4SourceDb(expected3, version: 3, sourceName: 'newer');
      _writeSourcePatch(
        patch12,
        fromVersion: 1,
        toVersion: 2,
        sourceName: 'new',
      );
      _writeSourcePatch(
        patch23,
        fromVersion: 2,
        toVersion: 3,
        sourceName: 'newer',
      );
      twoSteps = _schema4DeltaPlan([
        _schema4Edge(
          fromVersion: 1,
          toVersion: 2,
          patchName: 'patch-1-2.db',
          toHash: _logicalHash(expected2),
        ),
        _schema4Edge(
          fromVersion: 2,
          toVersion: 3,
          patchName: 'patch-2-3.db',
          fromHash: _logicalHash(expected2),
          toHash: _logicalHash(expected3),
        ),
      ]);
    });

    tearDown(() async {
      // שורת ה-timing נכתבת ברקע; בלי המתנה היא יוצרת logs/ אחרי ניקוי התיקייה.
      await ErrorLogFile.flushPending(timeout: const Duration(seconds: 30));
      AppPaths.debugOverrideDataRootPath(null);
    });

    _StagingDownloader downloader({
      Future<void> Function(String file, bool Function()? isCancelled)? onFetch,
    }) => _StagingDownloader(
      {
        'patch-1-2.db': patch12,
        'patch-2-3.db': patch23,
      },
      onFetch: onFetch,
      order: order,
    );

    LibraryUpdateRepository build(
      PatchDownloader downloader, {
      LibraryUpdatePipeline pipeline = LibraryUpdatePipeline.overlapped,
      LibraryDbRecoveryService recovery = const LibraryDbRecoveryService(),
      PatchApplier? applier,
      Future<DiskSpaceInfo> Function(String)? diskSpace,
      LibraryAccessGate? accessGate,
      int? freshDbBytes,
    }) => LibraryUpdateRepository(
      fullDbSizeProbe: (_) async => freshDbBytes,
      plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
      downloader: downloader,
      refreshService: _NoopRefreshService(),
      recovery: recovery,
      accessGate: accessGate,
      dbPathProvider: () => dbPath,
      dataRootProvider: () async => tmp.path,
      nowTimestamp: () => '2026-11-28T00:00:00Z',
      pipeline: pipeline,
      diskSpaceProvider:
          diskSpace ??
          (_) async => const DiskSpaceInfo(volumeId: 'V:', freeBytes: 1 << 40),
      applierProvider: applier == null ? null : () async => applier,
    );

    Future<String> readLog() async {
      await ErrorLogFile.flushPending(timeout: const Duration(seconds: 30));
      final file = ErrorLogFile.resolveFile();
      return file.existsSync() ? file.readAsStringSync() : '';
    }

    group('ספרייה שה-patches ניפחו', () {
      late int swollenSize;
      late int freshSize;
      late LibraryUpdatePlan plan;

      setUp(() {
        // טבלה שנמחקה משאירה דפים פנויים, כמו migration.
        final db = sqlite3.sqlite3.open(dbPath);
        db.execute('CREATE TABLE junk (value BLOB)');
        db.execute('INSERT INTO junk VALUES (zeroblob(2000000))');
        db.execute('DROP TABLE junk');
        db.close();
        swollenSize = File(dbPath).lengthSync();
        freshSize = File(p.join(tmp.path, 'expected3.db')).lengthSync();
        plan = _schema4DeltaPlan(
          twoSteps.deltaSteps,
          fullDbAsset: const ReleaseAsset(
            name: DatabaseConstants.databaseArchiveFileName,
            downloadUrl: 'https://x/seforim.db.zst',
            size: 1,
          ),
        );
      });

      /// השער האמיתי, עם [onSuspend] לפני שהספרייה נסגרת.
      LibraryAccessGate gate(void Function() onSuspend) => LibraryAccessGate(
        selfAccess: LibraryAccessRoutine(
          suspend: () async {
            onSuspend();
            await SqliteDataProvider.instance.closeForExternalWrite();
          },
          resume: (_) => SqliteDataProvider.instance.reopenAfterExternalWrite(),
        ),
      );

      test('מוחלפת אחרי העדכון בעותק קטן, זהה בתוכנו', () async {
        final stages = <String?>[];
        await build(
          downloader(),
          freshDbBytes: freshSize,
        ).applyDeltaPlan(plan, onProgress: (e) => stages.add(e.stage));

        expect(stages, contains('compact'));
        expect(File(dbPath).lengthSync(), lessThan(swollenSize ~/ 10));
        expect(
          _logicalHash(dbPath),
          _logicalHash(p.join(tmp.path, 'expected3.db')),
        );
        expect(File('$dbPath.new').existsSync(), isFalse);
      });

      test('כתיבה של תוכנה אחרת בזמן ההעתקה מבטלת את ההחלפה', () async {
        var wrote = false;
        final result = await build(
          downloader(),
          freshDbBytes: freshSize,
          accessGate: gate(() {
            if (!File('$dbPath.new').existsSync()) return;
            wrote = true;
            final db = sqlite3.sqlite3.open(dbPath);
            db.execute("UPDATE source SET name = 'other program'");
            db.close();
            File(dbPath).setLastModifiedSync(DateTime(2030));
          }),
        ).applyDeltaPlan(plan);

        expect(wrote, isTrue);
        expect(result.appliedSteps, 2);
        expect(_readSourceName(dbPath), 'other program');
        expect(File('$dbPath.new').existsSync(), isFalse);
      });

      test('כתיבה באותו גודל ובאותה חותמת זמן אינה נדרסת', () async {
        var wrote = false;
        await build(
          downloader(),
          freshDbBytes: freshSize,
          accessGate: gate(() {
            if (!File('$dbPath.new').existsSync()) return;
            final before = File(dbPath).statSync();
            final db = sqlite3.sqlite3.open(dbPath);
            db.execute("UPDATE source SET name = 'other program'");
            db.close();
            // מדמה מערכת קבצים שבה שתי כתיבות מקבלות אותה חותמת זמן.
            File(dbPath).setLastModifiedSync(before.modified);
            expect(File(dbPath).lengthSync(), before.size);
            wrote = true;
          }),
        ).applyDeltaPlan(plan);

        expect(wrote, isTrue);
        expect(_readSourceName(dbPath), 'other program');
        expect(File('$dbPath.new').existsSync(), isFalse);
      });

      test('קובץ תפוס נשאר כמו שהוא, והעדכון מצליח', () async {
        final result = await build(
          downloader(),
          freshDbBytes: freshSize,
          accessGate: gate(() => throw StateError('held')),
        ).applyDeltaPlan(plan);

        expect(result.appliedSteps, 2);
        expect(File(dbPath).lengthSync(), swollenSize);
        expect(await readLog(), contains('compaction skipped'));
      });

      for (final (name, fresh, freeBytes) in [
        ('הבזבוז קטן', () => swollenSize ~/ 1.05, 1 << 40),
        ('גודל ההורדה המלאה אינו ידוע', () => null, 1 << 40),
        ('המקום הפנוי אינו ידוע', () => freshSize, -1),
      ]) {
        test('הקוראים אינם נסגרים כש$name', () async {
          var closed = false;
          await build(
            downloader(),
            freshDbBytes: fresh(),
            diskSpace: (_) async =>
                DiskSpaceInfo(volumeId: 'V:', freeBytes: freeBytes),
            accessGate: gate(() => closed = true),
          ).applyDeltaPlan(plan);

          expect(closed, isFalse);
          expect(File(dbPath).lengthSync(), swollenSize);
        });
      }
    });

    for (final pipeline in LibraryUpdatePipeline.values) {
      for (final scenario in [
        (
          name: 'מסד ב-FAT32 ומטמון בכונן אחר',
          db: const DiskSpaceInfo(
            volumeId: 'DB',
            freeBytes: 1 << 40,
            supportsLargeFiles: false,
          ),
          cache: const DiskSpaceInfo(volumeId: 'CACHE', freeBytes: 1 << 40),
          limit: 0xFFFFFFFF,
        ),
        (
          name: 'רק המטמון ב-FAT32',
          db: const DiskSpaceInfo(volumeId: 'DB', freeBytes: 1 << 40),
          cache: const DiskSpaceInfo(
            volumeId: 'CACHE',
            freeBytes: 1 << 40,
            supportsLargeFiles: false,
          ),
          limit: null,
        ),
        (
          name: 'סוג כונן המסד אינו ידוע',
          db: DiskSpaceInfo.unknown,
          cache: const DiskSpaceInfo(
            volumeId: 'CACHE',
            freeBytes: 1 << 40,
            supportsLargeFiles: false,
          ),
          limit: null,
        ),
        (
          name: 'FAT32 מזוהה גם כשהמקום הפנוי אינו ידוע',
          db: const DiskSpaceInfo(
            volumeId: 'DB',
            freeBytes: -1,
            supportsLargeFiles: false,
          ),
          cache: const DiskSpaceInfo(volumeId: 'CACHE', freeBytes: 1 << 40),
          limit: 0xFFFFFFFF,
        ),
      ]) {
        test('תקרת FAT32: ${pipeline.name}, ${scenario.name}', () async {
          final applyLog = p.join(tmp.path, 'fat32-apply-log.txt');
          final result = await build(
            downloader(),
            pipeline: pipeline,
            applier: _RecordingApplier(applyLog),
            diskSpace: (dir) async =>
                p.equals(dir, p.dirname(dbPath)) ? scenario.db : scenario.cache,
          ).applyDeltaPlan(twoSteps);

          final suffix = scenario.limit == null
              ? ''
              : ' maxDatabaseBytes=${scenario.limit}';
          expect(File(applyLog).readAsLinesSync(), switch (pipeline) {
            LibraryUpdatePipeline.sequential => [
              '3 from=false to=true partial=true$suffix',
            ],
            LibraryUpdatePipeline.overlapped => [
              '2 from=false to=false partial=false$suffix',
              '3 from=false to=true partial=false$suffix',
            ],
          });
          expect(result.appliedSteps, 2);
          expect(_readSourceName(dbPath), 'newer');
        });
      }

      test(
        'חריגה מתקרת FAT32 מחזירה את המסד לקדמותו: ${pipeline.name}',
        () async {
          final beforeSize = File(dbPath).lengthSync();
          final beforeHash = _logicalHash(dbPath);
          final largeName = 'x' * (2 * beforeSize);
          final expected = p.join(tmp.path, 'grown.db');
          _writeSchema4SourceDb(expected, version: 2, sourceName: largeName);
          File(patch12).deleteSync();
          _writeSourcePatch(
            patch12,
            fromVersion: 1,
            toVersion: 2,
            sourceName: largeName,
          );
          final plan = _schema4DeltaPlan([
            _schema4Edge(
              fromVersion: 1,
              toVersion: 2,
              patchName: 'patch-1-2.db',
              toHash: _logicalHash(expected),
            ),
          ]);

          await expectLater(
            build(
              downloader(),
              pipeline: pipeline,
              applier: _RecordingApplier(
                p.join(tmp.path, 'fat32-apply-log.txt'),
                testDatabaseSizeLimit: beforeSize,
              ),
              diskSpace: (_) async => const DiskSpaceInfo(
                volumeId: 'V:',
                freeBytes: 1 << 40,
                supportsLargeFiles: false,
              ),
            ).applyDeltaPlan(plan),
            throwsA(
              isA<LibraryUpdateFat32SpaceException>()
                  .having(
                    (error) => error.message,
                    'message',
                    contains('FAT32'),
                  )
                  .having((error) => error.cause.resultCode, 'resultCode', 13),
            ),
          );
          expect(_logicalHash(dbPath), beforeHash);
          expect(File(dbPath).lengthSync(), beforeSize);
          expect(_journalMode(dbPath), 'delete');
          expect(File('$dbPath-wal').existsSync(), isFalse);
          expect(File('$dbPath-journal').existsSync(), isFalse);
        },
      );
    }

    test(
      'ה-patch הבא מובא בזמן שהנוכחי מוחל, בלי לדרוס את ההתקדמות שלו',
      () async {
        final gate = _StepGateRecovery(2);
        final fetcher = downloader();
        final update = build(
          fetcher,
          recovery: gate,
        ).applyDeltaPlan(twoSteps, onProgress: events.add);

        await gate.reached.future.timeout(const Duration(seconds: 10));
        await _waitUntil(() => fetcher.settled.contains('patch-2-3.db'));
        // הצעד הראשון עוד מוחזק לפני ההחלה, וההבאה כבר הסתיימה: הדיווח שלה
        // הושתק, והמקור עוד לא משוחרר כי צעד אחד נשאר להחיל.
        expect(fetcher.started, ['patch-1-2.db', 'patch-2-3.db']);
        expect(events.where((e) => e.stepIndex == 1), isEmpty);
        expect(events.any((e) => e.sourceReleased), isFalse);
        expect(_readSourceName(dbPath), 'old');

        gate.release.complete();
        final result = await update;

        expect(result.appliedSteps, 2);
        expect(_readSourceName(dbPath), 'newer');
        expect(events.where((e) => e.stepIndex == 1), isNotEmpty);
        expect(events.last.phase, LibraryUpdatePhase.done);
        expect(events.last.sourceReleased, isTrue);
        expect(File(patch12).existsSync(), isFalse);
        expect(File(patch23).existsSync(), isFalse);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'במסלול הרגיל כל ה-patches של המקטע מובאים לפני ההחלה ואין סימון שחרור',
      () async {
        final gate = _StepGateRecovery(3);
        final fetcher = downloader();
        final update = build(
          fetcher,
          pipeline: LibraryUpdatePipeline.sequential,
          recovery: gate,
        ).applyDeltaPlan(twoSteps, onProgress: events.add);

        await gate.reached.future.timeout(const Duration(seconds: 10));
        order.add('release');
        gate.release.complete();
        final result = await update;

        expect(result.appliedSteps, 2);
        expect(order, [
          'fetch patch-1-2.db',
          'fetch patch-2-3.db',
          'release',
        ]);
        expect(events.every((e) => !e.sourceReleased), isTrue);
        // עדכון מהרשת אינו כותב ל-errors.txt.
        expect(await readLog(), isNot(contains('Library update timing')));
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'כשל בהבאה המוקדמת צף רק כשהצעד שלה מגיע, והצעד הקודם נשמר',
      () async {
        final gate = _StepGateRecovery(2);
        final fetcher = downloader(
          onFetch: (file, _) async {
            if (file == 'patch-2-3.db') throw StateError('prefetch failed');
          },
        );
        final update = build(fetcher, recovery: gate).applyDeltaPlan(twoSteps);
        final surfaced = expectLater(
          update,
          throwsA(
            isA<PartiallyAppliedLibraryDeltaException>()
                .having((e) => e.appliedResult.appliedSteps, 'applied', 1)
                .having((e) => e.cause, 'cause', isA<StateError>()),
          ),
        );

        // הכשל כבר קרה, ועדיין לא הגיע לאף אחד.
        await gate.reached.future.timeout(const Duration(seconds: 10));
        await _waitUntil(() => fetcher.settled.contains('patch-2-3.db'));
        expect(_readSourceName(dbPath), 'old');
        gate.release.complete();
        await surfaced;

        expect(_readSourceName(dbPath), 'new');
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'כשל בהחלה מבטל את ההבאה שברקע וממתין לה לפני שחוזר',
      () async {
        var sawAbort = false;
        final fetcher = downloader(
          onFetch: (file, isCancelled) async {
            if (file != 'patch-2-3.db') return;
            while (!(isCancelled?.call() ?? false)) {
              await Future<void>.delayed(const Duration(milliseconds: 5));
            }
            sawAbort = true;
            throw const PatchDownloadCancelled();
          },
        );

        await expectLater(
          build(
            fetcher,
            applier: const _BusyApplier(busyToVersion: 2),
          ).applyDeltaPlan(twoSteps),
          throwsA(isA<LibraryUpdateDatabaseBusyException>()),
        );

        expect(sawAbort, isTrue);
        expect(fetcher.settled, contains('patch-2-3.db'));
        expect(File(patch12).existsSync(), isTrue);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'הבאה שהסתיימה נמחקת כשהצעד הקודם נכשל',
      () async {
        final gate = _StepGateRecovery(2);
        final fetcher = downloader();
        final update = build(
          fetcher,
          recovery: gate,
          applier: const _BusyApplier(busyToVersion: 2),
        ).applyDeltaPlan(twoSteps);
        final surfaced = expectLater(
          update,
          throwsA(isA<LibraryUpdateDatabaseBusyException>()),
        );

        await gate.reached.future.timeout(const Duration(seconds: 10));
        await _waitUntil(() => fetcher.settled.contains('patch-2-3.db'));
        gate.release.complete();
        await surfaced;

        expect(File(patch23).existsSync(), isFalse);
        expect(File(patch12).existsSync(), isTrue);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'ביטול בזמן ההבאה: הצעד הנוכחי מסתיים והביטול צף בצעד של ההבאה',
      () async {
        var cancelled = false;
        final gate = _StepGateRecovery(2);
        final fetcher = downloader(
          onFetch: (file, isCancelled) async {
            if (file != 'patch-2-3.db') return;
            while (!(isCancelled?.call() ?? false)) {
              await Future<void>.delayed(const Duration(milliseconds: 5));
            }
            throw const PatchDownloadCancelled();
          },
        );
        final update = build(
          fetcher,
          recovery: gate,
        ).applyDeltaPlan(twoSteps, isCancelled: () => cancelled);
        final surfaced = expectLater(
          update,
          throwsA(
            isA<PartiallyAppliedLibraryDeltaException>().having(
              (e) => e.cause,
              'cause',
              isA<PatchDownloadCancelled>(),
            ),
          ),
        );

        await gate.reached.future.timeout(const Duration(seconds: 10));
        await _waitUntil(() => fetcher.started.contains('patch-2-3.db'));
        cancelled = true;
        gate.release.complete();
        await surfaced;

        expect(fetcher.settled, contains('patch-2-3.db'));
        expect(_readSourceName(dbPath), 'new');
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'מקום שלא הוכח לשני ה-patches: אין הבאה מוקדמת והצעד מובא אחר כך',
      () async {
        final gate = _StepGateRecovery(2);
        final fetcher = downloader();
        final update = build(
          fetcher,
          recovery: gate,
          diskSpace: (_) async => DiskSpaceInfo(
            volumeId: 'V:',
            freeBytes: fetcher.started.isNotEmpty && !gate.release.isCompleted
                ? 1
                : 1 << 40,
          ),
        ).applyDeltaPlan(twoSteps);

        await gate.reached.future.timeout(const Duration(seconds: 10));
        order.add('release');
        gate.release.complete();
        final result = await update;

        expect(result.appliedSteps, 2);
        expect(order, [
          'fetch patch-1-2.db',
          'release',
          'fetch patch-2-3.db',
        ]);
        expect(
          await readLog(),
          contains('prefetch skipped: space for two not proven'),
        );
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'מקום פנוי לא ידוע אינו הוכחה: אין הבאה מוקדמת',
      () async {
        final gate = _StepGateRecovery(2);
        final update = build(
          downloader(),
          recovery: gate,
          diskSpace: (_) async => DiskSpaceInfo.unknown,
        ).applyDeltaPlan(twoSteps);

        await gate.reached.future.timeout(const Duration(seconds: 10));
        order.add('release');
        gate.release.complete();

        expect((await update).appliedSteps, 2);
        expect(order, [
          'fetch patch-1-2.db',
          'release',
          'fetch patch-2-3.db',
        ]);
        expect(
          await readLog(),
          contains('prefetch skipped: space for two not proven'),
        );
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'המקור משוחרר רק כשההחלה של הצעד האחרון מתחילה',
      () async {
        final gate = _StepGateRecovery(3);
        final update = build(
          downloader(),
          recovery: gate,
        ).applyDeltaPlan(twoSteps, onProgress: events.add);

        await gate.reached.future.timeout(const Duration(seconds: 10));
        expect(_readSourceName(dbPath), 'new');
        expect(events.any((e) => e.sourceReleased), isTrue);
        gate.release.complete();
        await update;
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'חילוץ ישיר מהכונן אינו סופר עותק דחוס במקום הפנוי',
      () async {
        final emptyMirror = LibraryMirror.parse(tmp.path, {
          'formatVersion': 1,
          'repositories': <String, Object?>{},
          'files': <String, Object?>{},
        });
        Future<void> run(PatchDownloader fetcher) => build(
          fetcher,
          pipeline: LibraryUpdatePipeline.sequential,
          // ישיר: 2000 מחולץ + 2000 WAL; עם עותק דחוס: 1000 נוספים.
          diskSpace: (_) async =>
              const DiskSpaceInfo(volumeId: 'V:', freeBytes: 4500),
        ).applyDeltaPlan(_deltaPlan(size: 1000, uncompressedSize: 2000));

        await expectLater(
          run(
            LibraryMirrorPatchDownloader(
              mirror: emptyMirror,
              httpClient: LibraryMirrorHttpClient(emptyMirror),
            ),
          ),
          throwsA(isNot(isA<LibraryUpdateDiskSpaceException>())),
        );
        await expectLater(
          run(
            StreamingPatchDownloader(
              httpClient: MockClient.streaming(
                (request, bodyStream) async => throw StateError('אסור להוריד'),
              ),
            ),
          ),
          throwsA(isA<LibraryUpdateDiskSpaceException>()),
        );
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'רושם שורת timing אחת עם שלבי ההבאה, ההחלה והריענון',
      () async {
        await build(downloader()).applyDeltaPlan(twoSteps);

        final log = await readLog();
        expect('Library update timing'.allMatches(log), hasLength(1));
        for (final expected in [
          'plan: delta 1->3, 2 steps, pipeline=overlapped',
          'step 1/2 fetch',
          'step 2/2 prefetch (copy+extract)',
          'step 2/2 waited for prefetch',
          'step 1/2 apply.upserts',
          'step 2/2 PatchApplier isolate',
          'step 1/2 journal_mode=WAL',
          'step 1/2 reopenAfterExternalWrite',
          'refresh',
          'total',
        ]) {
          expect(log, contains(expected));
        }
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'ריצה שנכשלה רושמת את הכשל בשורת ה-timing',
      () async {
        await expectLater(
          build(
            downloader(),
            applier: const _BusyApplier(busyToVersion: 2),
          ).applyDeltaPlan(twoSteps),
          throwsA(isA<LibraryUpdateDatabaseBusyException>()),
        );

        expect(
          await readLog(),
          contains('Exception: failed: LibraryUpdateDatabaseBusyException'),
        );
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'ביטול נרשם ב-timing כ-cancelled ולא ככשל',
      () async {
        var cancelled = false;
        final fetcher = downloader(
          onFetch: (file, _) async {
            cancelled = true;
          },
        );

        await expectLater(
          build(fetcher).applyDeltaPlan(twoSteps, isCancelled: () => cancelled),
          throwsA(isA<PatchDownloadCancelled>()),
        );

        final log = await readLog();
        expect(log, contains('Exception: cancelled'));
        expect(log, isNot(contains('failed: PatchDownloadCancelled')));
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );
  });

  group('החלה בטרנזקציה אחת בעדכון מהרשת (#6854)', () {
    late String dbPath;
    late String applyLog;
    late String probeLog;
    late List<String> snapshots;
    late _NoopRefreshService refresh;
    const markers = OfflineLibraryDbRecoveryService();
    final events = <LibraryUpdateProgress>[];

    String markerPath() => markers.unverifiedMarkerPathFor(dbPath);

    setUp(() {
      events.clear();
      refresh = _NoopRefreshService();
      AppPaths.debugOverrideDataRootPath(tmp.path);
      dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      applyLog = p.join(tmp.path, 'apply-log.txt');
      probeLog = p.join(tmp.path, 'probe-log.txt');
      snapshots = [
        for (var v = 1; v <= 11; v++) p.join(tmp.path, 'expected$v.db'),
      ];
      for (var v = 1; v <= 11; v++) {
        _writeSchema4SourceDb(snapshots[v - 1], version: v, sourceName: 'v$v');
      }
      _writeSchema4SourceDb(dbPath, version: 1, sourceName: 'v1');
      for (var v = 1; v <= 10; v++) {
        _writeSourcePatch(
          p.join(tmp.path, 'patch-$v-${v + 1}.db'),
          fromVersion: v,
          toVersion: v + 1,
          sourceName: 'v${v + 1}',
        );
      }
    });

    tearDown(() async {
      await ErrorLogFile.flushPending(timeout: const Duration(seconds: 30));
      AppPaths.debugOverrideDataRootPath(null);
    });

    LibraryUpdatePlan plan({
      int steps = 2,
      String? lastToHash,
      int size = 1,
    }) => _schema4DeltaPlan([
      for (var v = 1; v <= steps; v++)
        _schema4Edge(
          fromVersion: v,
          toVersion: v + 1,
          patchName: 'patch-$v-${v + 1}.db',
          fromHash: _logicalHash(snapshots[v - 1]),
          toHash: v == steps && lastToHash != null
              ? lastToHash
              : _logicalHash(snapshots[v]),
          patchSize: size,
          uncompressedSize: size,
        ),
    ]);

    _StagingDownloader downloader({
      Future<void> Function(String file, bool Function()? isCancelled)? onFetch,
    }) => _StagingDownloader({
      for (var v = 1; v <= 10; v++)
        'patch-$v-${v + 1}.db': p.join(tmp.path, 'patch-$v-${v + 1}.db'),
    }, onFetch: onFetch);

    LibraryUpdateRepository build(
      PatchDownloader downloader, {
      PatchApplier? applier,
      int freeBytes = 1 << 40,
    }) => LibraryUpdateRepository(
      fullDbSizeProbe: (_) async => null,
      plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
      downloader: downloader,
      refreshService: refresh,
      dbPathProvider: () => dbPath,
      dataRootProvider: () async => tmp.path,
      nowTimestamp: () => '2026-12-14T00:00:00Z',
      diskSpaceProvider: (_) async =>
          DiskSpaceInfo(volumeId: 'V:', freeBytes: freeBytes),
      applierProvider: () async => applier ?? _RecordingApplier(applyLog),
    );

    String patchPath(int v) => p.join(tmp.path, 'patch-$v-${v + 1}.db');

    List<String> appliedChains() => File(applyLog).existsSync()
        ? File(applyLog).readAsLinesSync()
        : const [];

    /// הגרסה שקורא חיבור חדש, כפי שקורא רואה אותה.
    int freshReaderVersion(String path) {
      final db = sqlite3.sqlite3.open(path, mode: sqlite3.OpenMode.readOnly);
      try {
        return int.parse(
          db
                  .select(
                    "SELECT value FROM schema_meta WHERE key='db_version'",
                  )
                  .first['value']
              as String,
        );
      } finally {
        db.close();
      }
    }

    void expectUntouched() {
      expect(freshReaderVersion(dbPath), 1);
      expect(_readSourceName(dbPath), 'v1');
      expect(File(markerPath()).existsSync(), isFalse);
      expect(refresh.called, isFalse);
    }

    test(
      'כשל הורדה באמצע המקטע: המסד נשאר בגרסה 1 וריצה חוזרת מגיעה ל-3',
      () async {
        var failing = true;
        final fetcher = downloader(
          onFetch: (file, _) async {
            if (failing && file == 'patch-2-3.db') throw StateError('offline');
          },
        );

        await expectLater(
          build(fetcher).applyDeltaPlan(plan()),
          throwsA(isA<StateError>()),
        );

        expectUntouched();
        expect(appliedChains(), isEmpty);
        expect(File(patchPath(1)).existsSync(), isTrue);

        failing = false;
        final result = await build(fetcher).applyDeltaPlan(plan());

        expect(result.appliedSteps, 2);
        expect(freshReaderVersion(dbPath), 3);
        expect(_readSourceName(dbPath), 'v3');
        expect(appliedChains(), ['3 from=false to=true partial=true']);
        expect(File(patchPath(1)).existsSync(), isFalse);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    for (final cancelAfter in ['patch-1-2.db', 'patch-2-3.db']) {
      test(
        'ביטול אחרי הבאת $cancelAfter: אין שינוי במסד וה-patches נשמרים',
        () async {
          var cancelled = false;
          final fetcher = downloader(
            onFetch: (file, _) async {
              if (file == cancelAfter) cancelled = true;
            },
          );

          await expectLater(
            build(fetcher).applyDeltaPlan(plan(), isCancelled: () => cancelled),
            throwsA(isA<PatchDownloadCancelled>()),
          );

          expectUntouched();
          expect(appliedChains(), isEmpty);
          expect(File(patchPath(1)).existsSync(), isTrue);
        },
        timeout: const Timeout(Duration(seconds: 60)),
      );
    }

    test(
      'קורא רואה את הגרסה שלפני העדכון עד ה-COMMIT, ואז את היעד',
      () async {
        final result = await build(
          downloader(),
          applier: _ProbeApplier(applyLog, probeLog),
        ).applyDeltaPlan(plan());

        expect(result.appliedSteps, 2);
        expect(File(probeLog).readAsLinesSync(), [
          'step 0 reader=1 marker=false',
          'step 1 reader=1 marker=false',
        ]);
        expect(freshReaderVersion(dbPath), 3);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'אי-התאמת toContentHash בסוף המקטע מגלגלת את כל המקטע אחורה',
      () async {
        await expectLater(
          build(downloader()).applyDeltaPlan(plan(lastToHash: 'republished')),
          throwsA(isA<PatchApplyException>()),
        );

        expectUntouched();
        expect(appliedChains(), ['3 from=false to=true partial=true']);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'קריסה באמצע ההחלה משאירה גרסה 1 ו-StartupRecoveryCheck שקט',
      () async {
        final crashDir = Directory(p.join(tmp.path, 'crash'))..createSync();
        final crashDb = p.join(
          crashDir.path,
          DatabaseConstants.databaseFileName,
        );
        const recovery = LibraryDbRecoveryService();
        await build(
          downloader(),
          applier: _ProbeApplier(applyLog, probeLog, crashDbPath: crashDb),
        ).applyDeltaPlan(plan());

        expect(File(recovery.markerPathFor(crashDb)).existsSync(), isTrue);
        expect(freshReaderVersion(crashDb), 1);
        expect(_readSourceName(crashDb), 'v1');

        final printed = <String>[];
        final errors = <String>[];
        final previousPrint = debugPrint;
        debugPrint = (message, {wrapWidth}) => printed.add(message ?? '');
        addTearDown(() => debugPrint = previousPrint);
        final check = StartupRecoveryCheck(
          readPref: (_) => null,
          writePref: (_, _) async {},
          logError: (title, _) => errors.add(title),
        );
        await check.run(crashDb);
        await check.verifyPending();

        expect(errors, isEmpty);
        expect(printed.where((m) => m.contains('unverified')), isEmpty);
        expect(
          File(markers.unverifiedMarkerPathFor(crashDb)).existsSync(),
          isFalse,
        );
        expect(freshReaderVersion(crashDb), 1);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'שרשרת של 10 צעדים: שני מקטעים, אימות אחד לכל מקטע',
      () async {
        final result = await build(
          downloader(),
        ).applyDeltaPlan(plan(steps: 10), onProgress: events.add);

        expect(result.appliedSteps, 10);
        expect(freshReaderVersion(dbPath), 11);
        expect(appliedChains(), [
          '9 from=false to=true partial=true',
          '11 from=false to=true partial=true',
        ]);
        expect(File(markerPath()).existsSync(), isFalse);
        expect(
          events
              .where((e) => e.phase == LibraryUpdatePhase.applying)
              .map(
                (e) => e.stepIndex,
              ),
          containsAll([0, 7, 8, 9]),
        );
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'כשל במקטע השני משאיר את הראשון מאומת ומדווח עליו כמאומת',
      () async {
        await expectLater(
          build(
            downloader(),
          ).applyDeltaPlan(plan(steps: 10, lastToHash: 'republished')),
          throwsA(
            isA<PartiallyAppliedLibraryDeltaException>()
                .having((e) => e.appliedResult.appliedSteps, 'applied', 8)
                .having((e) => e.appliedStepsUnverified, 'unverified', isFalse)
                .having((e) => e.cause, 'cause', isA<PatchApplyException>()),
          ),
        );

        expect(freshReaderVersion(dbPath), 9);
        expect(_readSourceName(dbPath), 'v9');
        expect(File(markerPath()).existsSync(), isFalse);
        expect(refresh.called, isTrue);
        expect(appliedChains(), [
          '9 from=false to=true partial=true',
          '11 from=false to=true partial=true',
        ]);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'מסד שסומן כלא-מאומת: המקטע הראשון מאמת את ההתחלה והסימון נמחק אחרי COMMIT',
      () async {
        File(markerPath()).writeAsStringSync(jsonEncode({'version': 1}));

        final result = await build(
          downloader(),
          applier: _ProbeApplier(applyLog, probeLog, markerPath: markerPath()),
        ).applyDeltaPlan(plan(steps: 10));

        expect(result.appliedSteps, 10);
        expect(appliedChains(), [
          '9 from=true to=true partial=true',
          '11 from=false to=true partial=true',
        ]);
        expect(File(probeLog).readAsLinesSync().map((l) => l.split(' ').last), [
          for (var i = 0; i < 8; i++) 'marker=true',
          'marker=false',
          'marker=false',
        ]);
        expect(File(markerPath()).existsSync(), isFalse);
        expect(freshReaderVersion(dbPath), 11);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'מעט מקום פנוי מקצר את המקטע והעדכון מצליח',
      () async {
        // פנוי 450: צעד בודד דורש 300, שניים 500, שלושה 700.
        final result = await build(
          downloader(),
          freeBytes: 450,
        ).applyDeltaPlan(plan(steps: 3, size: 100));

        expect(result.appliedSteps, 3);
        expect(freshReaderVersion(dbPath), 4);
        expect(appliedChains(), [
          '2 from=false to=true partial=true',
          '3 from=false to=true partial=true',
          '4 from=false to=true partial=true',
        ]);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'מקום שמספיק לשני צעדים בלבד נותן מקטע של שניים',
      () async {
        final result = await build(
          downloader(),
          freeBytes: 650,
        ).applyDeltaPlan(plan(steps: 3, size: 100));

        expect(result.appliedSteps, 3);
        expect(appliedChains(), [
          '3 from=false to=true partial=true',
          '4 from=false to=true partial=true',
        ]);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );
  });

  group('אימות פעם אחת בשרשרת מהכונן', () {
    late String dbPath;
    late String applyLog;
    late List<String> snapshots;
    final events = <LibraryUpdateProgress>[];
    const markers = OfflineLibraryDbRecoveryService();

    String markerPath() => markers.unverifiedMarkerPathFor(dbPath);

    setUp(() {
      events.clear();
      AppPaths.debugOverrideDataRootPath(tmp.path);
      dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      applyLog = p.join(tmp.path, 'apply-log.txt');
      snapshots = [
        for (var v = 1; v <= 4; v++) p.join(tmp.path, 'expected$v.db'),
      ];
      for (var v = 1; v <= 4; v++) {
        _writeSchema4SourceDb(
          snapshots[v - 1],
          version: v,
          sourceName: 'v$v',
          authorName: 'same',
        );
      }
      _writeSchema4SourceDb(
        dbPath,
        version: 1,
        sourceName: 'v1',
        authorName: 'same',
      );
      for (var v = 1; v <= 3; v++) {
        _writeSourcePatch(
          p.join(tmp.path, 'patch-$v-${v + 1}.db'),
          fromVersion: v,
          toVersion: v + 1,
          sourceName: 'v${v + 1}',
        );
      }
    });

    tearDown(() async {
      await ErrorLogFile.flushPending(timeout: const Duration(seconds: 30));
      AppPaths.debugOverrideDataRootPath(null);
    });

    LibraryUpdatePlan plan({
      int steps = 3,
      bool tableMaps = false,
      String? lastToHash,
      int? brokenStep,
    }) => _schema4DeltaPlan([
      for (var v = 1; v <= steps; v++)
        _schema4Edge(
          fromVersion: v,
          toVersion: v + 1,
          patchName: 'patch-$v-${v + 1}.db',
          fromHash: v == brokenStep
              ? 'republished'
              : _logicalHash(snapshots[v - 1]),
          toHash: v == steps && lastToHash != null
              ? lastToHash
              : _logicalHash(snapshots[v]),
          fromTableHashes: tableMaps ? _tableHashes(snapshots[v - 1]) : null,
          toTableHashes: tableMaps ? _tableHashes(snapshots[v]) : null,
        ),
    ]);

    _StagingDownloader downloader({
      Future<void> Function(String file, bool Function()? isCancelled)? onFetch,
    }) => _StagingDownloader({
      for (var v = 1; v <= 3; v++)
        'patch-$v-${v + 1}.db': p.join(tmp.path, 'patch-$v-${v + 1}.db'),
    }, onFetch: onFetch);

    LibraryUpdateRepository build(
      PatchDownloader downloader, {
      LibraryUpdatePipeline pipeline = LibraryUpdatePipeline.overlapped,
      LibraryDbRecoveryService recovery = const LibraryDbRecoveryService(),
      PatchApplier? applier,
    }) => LibraryUpdateRepository(
      fullDbSizeProbe: (_) async => null,
      plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
      downloader: downloader,
      refreshService: _NoopRefreshService(),
      recovery: recovery,
      dbPathProvider: () => dbPath,
      dataRootProvider: () async => tmp.path,
      nowTimestamp: () => '2026-12-02T00:00:00Z',
      pipeline: pipeline,
      diskSpaceProvider: (_) async =>
          const DiskSpaceInfo(volumeId: 'V:', freeBytes: 1 << 40),
      applierProvider: () async => applier ?? _RecordingApplier(applyLog),
    );

    List<String> appliedSteps() => File(applyLog).readAsLinesSync();

    Future<String> readLog() async {
      await ErrorLogFile.flushPending(timeout: const Duration(seconds: 30));
      final file = ErrorLogFile.resolveFile();
      return file.existsSync() ? file.readAsStringSync() : '';
    }

    test(
      'קריאה מכונן אינה ממתינה ל-WiFi גם כשההורדות מוגבלות אליו',
      () async {
        final previous = DownloadNetworkPolicy.instance;
        final policy = DownloadNetworkPolicy(
          isAndroid: true,
          wifiOnlyReader: () => true,
          wifiChanges: () => const Stream<bool>.empty(),
        );
        DownloadNetworkPolicy.instance = policy;
        addTearDown(() async {
          DownloadNetworkPolicy.instance = previous;
          await policy.dispose();
        });

        final result = await build(
          _DriveDownloader(downloader()),
        ).applyDeltaPlan(plan(), onProgress: events.add);

        expect(result.appliedSteps, 3);
        expect(events.any((e) => e.waitingForWifi), isFalse);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'צעדי ביניים אינם מאמתים, והצעד האחרון מאמת את כל המסד פעם אחת',
      () async {
        final result = await build(
          downloader(),
        ).applyDeltaPlan(plan(), onProgress: events.add);

        expect(result.appliedSteps, 3);
        expect(_readSourceName(dbPath), 'v4');
        expect(appliedSteps(), [
          '2 from=false to=false partial=false',
          '3 from=false to=false partial=false',
          '4 from=false to=true partial=false',
        ]);
        expect(
          {
            for (final e in events)
              if (e.stage == 'verifyToHash') e.stepIndex,
          },
          {2},
        );
        expect(File(markerPath()).existsSync(), isFalse);
        final log = await readLog();
        expect(log, contains('verify (last step, full)'));
        expect(log, contains('step 1/3 mark unverified'));
        expect(log, contains('step 2/3 mark unverified'));
        expect(log, isNot(contains('step 3/3 mark unverified')));
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'עם hash לכל טבלה הצעד האחרון עדיין מאמת את המסד כולו',
      () async {
        await build(
          downloader(),
        ).applyDeltaPlan(plan(tableMaps: true), onProgress: events.add);

        expect(appliedSteps().last, '4 from=false to=true partial=false');
        expect(events.map((e) => e.stage), isNot(contains('verifyDeferred')));
        final log = await readLog();
        expect(log, contains('verify (last step, full)'));
        expect(log, isNot(contains('deferred verification')));
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'סטייה בטבלה שאף צעד לא נגע בה מזוהה לפני ה-commit האחרון',
      () async {
        File(dbPath).deleteSync();
        _writeSchema4SourceDb(
          dbPath,
          version: 1,
          sourceName: 'v1',
          authorName: 'סוטה',
        );

        await expectLater(
          build(downloader()).applyDeltaPlan(
            plan(tableMaps: true),
            onProgress: events.add,
          ),
          throwsA(
            isA<PartiallyAppliedLibraryDeltaException>()
                .having((e) => e.appliedResult.appliedSteps, 'applied', 2)
                .having((e) => e.appliedStepsUnverified, 'unverified', true),
          ),
        );
        expect(markers.unverifiedVersion(dbPath), 3);
        expect(_readSourceName(dbPath), 'v3');
        expect(events.map((e) => e.stage), isNot(contains('verifyDeferred')));
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    for (final (gateVersion, markedVersion) in [(3, 2), (4, 3)]) {
      test(
        'הסימון נשאר בגרסת הצעד האחרון שלא אומת בזמן החלת צעד $gateVersion',
        () async {
          final gate = _StepGateRecovery(gateVersion);
          final update = build(
            downloader(),
            recovery: gate,
          ).applyDeltaPlan(plan());

          await gate.reached.future.timeout(const Duration(seconds: 10));
          expect(markers.unverifiedVersion(dbPath), markedVersion);
          expect(_readSourceName(dbPath), 'v$markedVersion');
          gate.release.complete();
          await update;

          expect(File(markerPath()).existsSync(), isFalse);
        },
        timeout: const Timeout(Duration(seconds: 60)),
      );
    }

    test(
      'כשל באימות האחרון משאיר את הסימון וצף כחריגה שה-BLoC מכיר',
      () async {
        await expectLater(
          build(downloader()).applyDeltaPlan(plan(lastToHash: 'bad')),
          throwsA(
            isA<PartiallyAppliedLibraryDeltaException>()
                .having((e) => e.appliedResult.appliedSteps, 'applied', 2)
                .having((e) => e.appliedStepsUnverified, 'unverified', true)
                .having(
                  (e) => e.cause,
                  'cause',
                  isA<PatchApplyException>().having(
                    (c) => c.isContentMismatch,
                    'isContentMismatch',
                    isTrue,
                  ),
                ),
          ),
        );

        expect(markers.unverifiedVersion(dbPath), 3);
        expect(_readSourceName(dbPath), 'v3');
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'שרשרת של צעד אחד: כשל באימות זורק את החריגה עצמה, בלי סימון',
      () async {
        await expectLater(
          build(
            downloader(),
          ).applyDeltaPlan(plan(steps: 1, lastToHash: 'bad')),
          throwsA(
            isA<PatchApplyException>().having(
              (e) => e.isContentMismatch,
              'isContentMismatch',
              isTrue,
            ),
          ),
        );

        expect(File(markerPath()).existsSync(), isFalse);
        expect(_readSourceName(dbPath), 'v1');
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'שרשרת של צעד אחד מאמתת ואינה כותבת סימון',
      () async {
        await build(downloader()).applyDeltaPlan(plan(steps: 1));

        expect(appliedSteps(), ['2 from=false to=true partial=false']);
        expect(await readLog(), isNot(contains('mark unverified')));
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'הבאה שנכשלה בין צעדים משאירה את הסימון ואת הצעדים שהוחלו',
      () async {
        final fetcher = downloader(
          onFetch: (file, _) async {
            if (file == 'patch-3-4.db') throw StateError('fetch failed');
          },
        );

        await expectLater(
          build(fetcher).applyDeltaPlan(plan()),
          throwsA(
            isA<PartiallyAppliedLibraryDeltaException>()
                .having((e) => e.appliedResult.appliedSteps, 'applied', 2)
                .having((e) => e.cause, 'cause', isA<StateError>()),
          ),
        );

        expect(markers.unverifiedVersion(dbPath), 3);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'ריצה שמתחילה עם סימון מאמתת את מצב ההתחלה ומוחקת את הסימון רק בסוף',
      () async {
        markers.markUnverified(dbPath, 7);
        final gate = _StepGateRecovery(4);
        final update = build(
          downloader(),
          recovery: gate,
        ).applyDeltaPlan(plan());

        await gate.reached.future.timeout(const Duration(seconds: 10));
        expect(File(markerPath()).existsSync(), isTrue);
        gate.release.complete();
        await update;

        expect(appliedSteps(), [
          '2 from=true to=false partial=false',
          '3 from=false to=false partial=false',
          '4 from=false to=true partial=false',
        ]);
        expect(File(markerPath()).existsSync(), isFalse);
        expect(await readLog(), contains('start state: unverified'));
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'סימון ומצב התחלה שסטה: האימות המקדים נכשל, והסימון נשאר',
      () async {
        File(dbPath).deleteSync();
        _writeSchema4SourceDb(
          dbPath,
          version: 1,
          sourceName: 'v1',
          authorName: 'סוטה',
        );
        markers.markUnverified(dbPath, 7);

        await expectLater(
          build(downloader()).applyDeltaPlan(plan()),
          throwsA(
            isA<PatchApplyException>().having(
              (e) => e.hashMismatchStage,
              'stage',
              PatchHashMismatchStage.fromContentHash,
            ),
          ),
        );

        expect(File(markerPath()).existsSync(), isTrue);
        expect(_readSourceName(dbPath), 'v1');
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'עדכון מהרשת: מקטע אחד מאמת פעם אחת, ואין סימון',
      () async {
        final gate = _StepGateRecovery(3);
        final update = build(
          downloader(),
          pipeline: LibraryUpdatePipeline.sequential,
          recovery: gate,
        ).applyDeltaPlan(plan(steps: 2));

        await gate.reached.future.timeout(const Duration(seconds: 10));
        expect(File(markerPath()).existsSync(), isFalse);
        gate.release.complete();
        await update;

        expect(appliedSteps(), ['3 from=false to=true partial=true']);
        expect(File(markerPath()).existsSync(), isFalse);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'עדכון מהרשת עם סימון: המקטע מאמת התחלה והסימון נמחק רק אחרי ה-COMMIT',
      () async {
        markers.markUnverified(dbPath, 7);
        final gate = _StepGateRecovery(3);
        final update = build(
          downloader(),
          pipeline: LibraryUpdatePipeline.sequential,
          recovery: gate,
        ).applyDeltaPlan(plan(steps: 2));

        await gate.reached.future.timeout(const Duration(seconds: 10));
        expect(File(markerPath()).existsSync(), isTrue);
        gate.release.complete();
        await update;

        expect(appliedSteps(), ['3 from=true to=true partial=true']);
        expect(File(markerPath()).existsSync(), isFalse);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'כשל busy בצעד הראשון על התחלה מהימנה: אין סימון, והניסיון הבא לא מאמת',
      () async {
        await expectLater(
          build(
            downloader(),
            applier: const _BusyApplier(busyToVersion: 2),
          ).applyDeltaPlan(plan()),
          throwsA(isA<LibraryUpdateDatabaseBusyException>()),
        );

        expect(File(markerPath()).existsSync(), isFalse);
        expect(_readSourceName(dbPath), 'v1');

        await build(downloader()).applyDeltaPlan(plan(steps: 1));
        expect(appliedSteps(), ['2 from=false to=true partial=false']);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'כשל busy בצעד מאוחר אחרי שצעד הוחל: הסימון נשאר',
      () async {
        await expectLater(
          build(
            downloader(),
            applier: const _BusyApplier(busyToVersion: 3),
          ).applyDeltaPlan(plan()),
          throwsA(
            isA<PartiallyAppliedLibraryDeltaException>()
                .having((e) => e.appliedResult.appliedSteps, 'applied', 1)
                .having(
                  (e) => e.cause,
                  'cause',
                  isA<LibraryUpdateDatabaseBusyException>(),
                ),
          ),
        );

        expect(markers.unverifiedVersion(dbPath), 3);
        expect(_readSourceName(dbPath), 'v2');
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'כשל busy בצעד הראשון כשכבר היה סימון: הסימון נשאר',
      () async {
        markers.markUnverified(dbPath, 7);

        await expectLater(
          build(
            downloader(),
            applier: const _BusyApplier(busyToVersion: 2),
          ).applyDeltaPlan(plan()),
          throwsA(isA<LibraryUpdateDatabaseBusyException>()),
        );

        expect(File(markerPath()).existsSync(), isTrue);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'ביטול באמצע שרשרת מהכונן משאיר את הסימון',
      () async {
        var cancelled = false;
        final gate = _StepGateRecovery(3);
        final update = build(
          downloader(),
          recovery: gate,
        ).applyDeltaPlan(plan(), isCancelled: () => cancelled);
        final surfaced = expectLater(
          update,
          throwsA(
            isA<PartiallyAppliedLibraryDeltaException>()
                .having((e) => e.appliedResult.appliedSteps, 'applied', 2)
                .having(
                  (e) => e.cause,
                  'cause',
                  isA<PatchDownloadCancelled>(),
                ),
          ),
        );

        await gate.reached.future.timeout(const Duration(seconds: 10));
        cancelled = true;
        gate.release.complete();
        await surfaced;

        expect(markers.unverifiedVersion(dbPath), 3);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'סימון + שרשרת של צעד אחד: מאמת התחלה ותוצאה, ומוחק את הסימון',
      () async {
        markers.markUnverified(dbPath, 7);

        await build(downloader()).applyDeltaPlan(plan(steps: 1));

        expect(appliedSteps(), ['2 from=true to=true partial=false']);
        expect(File(markerPath()).existsSync(), isFalse);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'כשל באימות המקטע ברשת: אין סימון, והמסד נשאר בגרסת ההתחלה',
      () async {
        await expectLater(
          build(
            downloader(),
            pipeline: LibraryUpdatePipeline.sequential,
          ).applyDeltaPlan(plan(steps: 2, lastToHash: 'bad')),
          throwsA(isA<PatchApplyException>()),
        );

        expect(File(markerPath()).existsSync(), isFalse);
        expect(_readSourceName(dbPath), 'v1');
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'שרשרת שבורה לפי hash ברמת הריפוזיטורי: מאמתים את כל המסד',
      () async {
        await build(
          downloader(),
        ).applyDeltaPlan(plan(tableMaps: true, brokenStep: 2));

        expect(appliedSteps().last, '4 from=false to=true partial=false');
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'טבלה שצעד מוקדם שינה בפועל נבדקת בסוף גם כשהמפות שבמניפסט זהות',
      () async {
        final patch = sqlite3.sqlite3.open(p.join(tmp.path, 'patch-1-2.db'));
        try {
          patch.execute(
            'CREATE TABLE upsert_author (id INTEGER PRIMARY KEY, name TEXT)',
          );
          patch.execute("INSERT INTO upsert_author VALUES (1, 'drift')");
        } finally {
          patch.close();
        }

        await expectLater(
          build(downloader()).applyDeltaPlan(plan(tableMaps: true)),
          throwsA(
            isA<PartiallyAppliedLibraryDeltaException>().having(
              (e) => e.cause,
              'cause',
              isA<PatchApplyException>().having(
                (c) => c.hashMismatchStage,
                'stage',
                PatchHashMismatchStage.toContentHash,
              ),
            ),
          ),
        );
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'הורדה מלאה מנקה את הסימון, ודלתא שאחריה מתחילה ממצב מהימן',
      () async {
        markers.markUnverified(dbPath, 5);

        await _localFullDownloadRepository(
          tmp: tmp,
          dbPath: dbPath,
          refreshService: _NoopRefreshService(),
          fullDbExtractor:
              (
                archivePath,
                outputPath, {
                required maxOutputBytes,
                isCancelled,
                onProgress,
              }) async {
                File(snapshots[0]).copySync(outputPath);
              },
        ).applyFullDownload(
          LibraryUpdatePlan.fullDownload(
            localVersion: 1,
            targetVersion: 1,
            asset: const ReleaseAsset(
              name: DatabaseConstants.databaseArchiveFileName,
              downloadUrl: 'https://x/seforim.db.zst',
              size: 1,
            ),
            releaseTag: 'v1',
          ),
        );
        expect(File(markerPath()).existsSync(), isFalse);

        await build(downloader()).applyDeltaPlan(plan());

        expect(appliedSteps().first, '2 from=false to=false partial=false');
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );
  });

  group('שחרור המקור בהורדה מלאה', () {
    late String dbPath;

    setUp(() {
      dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');
    });

    Future<List<LibraryUpdateProgress>> run(
      LibraryUpdatePlan plan, {
      required LibraryUpdatePipeline pipeline,
    }) async {
      final events = <LibraryUpdateProgress>[];
      await LibraryUpdateRepository(
        fullDbSizeProbe: (_) async => null,
        plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
        downloader: PatchDownloader(
          httpClient: MockClient.streaming(
            (request, bodyStream) async => http.StreamedResponse(
              Stream.value(const [1]),
              200,
              contentLength: 1,
            ),
          ),
          decompress: (bytes) async => bytes,
        ),
        refreshService: _NoopRefreshService(),
        dbPathProvider: () => dbPath,
        dataRootProvider: () async => tmp.path,
        nowTimestamp: () => '2026-11-28T00:00:00Z',
        diskSpaceProvider: (_) async => DiskSpaceInfo.unknown,
        pipeline: pipeline,
        fullDbExtractor: (
          archivePath,
          outputPath, {
          required maxOutputBytes,
          isCancelled,
          onProgress,
        }) async => _writeDb(outputPath, version: 2, marker: 'new'),
      ).applyFullDownload(plan, onProgress: events.add);
      return events;
    }

    test('מסד מלא בלי השלמה: מסומן כמשוחרר אחרי קריאת הארכיון', () async {
      final events = await run(
        _localFullDownloadPlan(),
        pipeline: LibraryUpdatePipeline.overlapped,
      );

      final firstReleased = events.indexWhere((e) => e.sourceReleased);
      expect(firstReleased, isNonNegative);
      expect(
        events.take(firstReleased).every((e) => !e.sourceReleased),
        isTrue,
      );
      expect(events.skip(firstReleased).every((e) => e.sourceReleased), isTrue);
    });

    test('מסד מלא עם השלמה: עוד קוראים patches, אז לא מסומן', () async {
      final events = await run(
        LibraryUpdatePlan.fullDownload(
          localVersion: 1,
          targetVersion: 2,
          asset: const ReleaseAsset(
            name: DatabaseConstants.databaseArchiveFileName,
            downloadUrl: 'https://x/seforim.db.zst',
            size: 1,
          ),
          releaseTag: 'v2',
          followUpDelta: _deltaPlan(),
        ),
        pipeline: LibraryUpdatePipeline.overlapped,
      );

      expect(events.every((e) => !e.sourceReleased), isTrue);
    });

    test('הורדה מהרשת אינה מסמנת כלום', () async {
      final events = await run(
        _localFullDownloadPlan(),
        pipeline: LibraryUpdatePipeline.sequential,
      );

      expect(events.every((e) => !e.sourceReleased), isTrue);
    });
  });

  test(
    'applyDeltaPlan מסמן reconcile מלא כשמשתנה תוכן שאינו ניתן למיפוי לספר',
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
      // שריד מריצה קודמת שנקטעה — חייב להתנקות בסיום תוכנית מוצלחת.
      final stale = File(
        p.join(tmp.path, 'library_update_cache', 'patch-v9-v10.db'),
      )..createSync(recursive: true);
      final refresh = _NoopRefreshService();
      final repository = LibraryUpdateRepository(
        fullDbSizeProbe: (_) async => null,
        plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
        downloader: _PatchMapDownloader({'patch-1-2.db': patchPath}),
        refreshService: refresh,
        dbPathProvider: () => dbPath,
        dataRootProvider: () async => tmp.path,
        nowTimestamp: () => '2026-09-01T00:00:00Z',
      );

      final result = await repository.applyDeltaPlan(
        _schema4DeltaPlan([
          _schema4Edge(
            fromVersion: 1,
            toVersion: 2,
            patchName: 'patch-1-2.db',
            toHash: _logicalHash(expectedPath),
          ),
        ]),
      );

      expect(result.appliedSteps, 1);
      expect(result.changedBookIds, isEmpty);
      expect(result.requiresFullIndexRefresh, isTrue);
      expect(refresh.called, isTrue);
      expect(const LocalDbVersionReader().read(dbPath).dbVersion, 2);
      expect(stale.existsSync(), isFalse);
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test('כשל ברענון אחרי commit שומר את תוצאת הדלתא להמשך האינדוקס', () async {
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
    final refresh = _ThrowingRefreshService();
    final repository = LibraryUpdateRepository(
      fullDbSizeProbe: (_) async => null,
      plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
      downloader: _PatchMapDownloader({'patch-1-2.db': patchPath}),
      refreshService: refresh,
      dbPathProvider: () => dbPath,
      dataRootProvider: () async => tmp.path,
    );

    await expectLater(
      repository.applyDeltaPlan(
        _schema4DeltaPlan([
          _schema4Edge(
            fromVersion: 1,
            toVersion: 2,
            patchName: 'patch-1-2.db',
            toHash: _logicalHash(expectedPath),
          ),
        ]),
      ),
      throwsA(
        isA<PartiallyAppliedLibraryDeltaException>()
            .having((error) => error.cause, 'cause', isA<StateError>())
            .having(
              (error) => error.appliedResult.appliedSteps,
              'applied steps',
              1,
            )
            .having(
              (error) => error.appliedResult.requiresFullIndexRefresh,
              'requires full index refresh',
              isTrue,
            ),
      ),
    );
    expect(refresh.called, isTrue);
    expect(const LocalDbVersionReader().read(dbPath).dbVersion, 2);
  });

  test(
    'a read worker that does not release after a committed WAL patch does not fail the update',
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
      final repository = LibraryUpdateRepository(
        fullDbSizeProbe: (_) async => null,
        plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
        downloader: _PatchMapDownloader({'patch-1-2.db': patchPath}),
        refreshService: _NoopRefreshService(),
        dbPathProvider: () => dbPath,
        dataRootProvider: () async => tmp.path,
        nowTimestamp: () => '2026-09-28T00:00:00Z',
      );
      // ה-dispose שב-setUp חוסם את ה-worker עד אתחול; כאן רק מעירים אותו.
      DbReadWorker.allowReopen();
      await DbReadWorker.request('open', const {});
      DbReadWorker.lifecycleCommandTimeout = Duration.zero;
      try {
        final result = await repository.applyDeltaPlan(
          _schema4DeltaPlan([
            _schema4Edge(
              fromVersion: 1,
              toVersion: 2,
              patchName: 'patch-1-2.db',
              toHash: _logicalHash(expectedPath),
            ),
          ]),
        );

        expect(result.appliedSteps, 1);
        expect(const LocalDbVersionReader().read(dbPath).dbVersion, 2);
        expect(_journalMode(dbPath), 'delete');
      } finally {
        DbReadWorker.lifecycleCommandTimeout = const Duration(seconds: 4);
        await DbReadWorker.resumeAfterExternalWrite();
        DbReadWorker.disposeForTesting();
      }
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test(
    'איתור מקורות שלא משחרר את המסד אחרי patch שנשמר ב-WAL אינו מכשיל את העדכון (#7876)',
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
      final refresh = _NoopRefreshService();
      final repository = LibraryUpdateRepository(
        fullDbSizeProbe: (_) async => null,
        plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
        downloader: _PatchMapDownloader({'patch-1-2.db': patchPath}),
        refreshService: refresh,
        dbPathProvider: () => dbPath,
        dataRootProvider: () async => tmp.path,
        nowTimestamp: () => '2026-12-23T00:00:00Z',
      );
      // worker איתור חי שלא מאשר את השחרור בזמן (כמו בדיווח: שאילתה ארוכה).
      final findRef = await FindRefDbIsolate.instance();
      FindRefDbIsolate.lifecycleCommandTimeout = Duration.zero;
      try {
        final result = await repository.applyDeltaPlan(
          _schema4DeltaPlan([
            _schema4Edge(
              fromVersion: 1,
              toVersion: 2,
              patchName: 'patch-1-2.db',
              toHash: _logicalHash(expectedPath),
            ),
          ]),
        );

        expect(result.appliedSteps, 1);
        expect(refresh.called, isTrue);
        expect(const LocalDbVersionReader().read(dbPath).dbVersion, 2);
        expect(_journalMode(dbPath), 'delete');
      } finally {
        FindRefDbIsolate.lifecycleCommandTimeout = const Duration(seconds: 10);
        await FindRefDbIsolate.resumeAfterExternalWrite();
        findRef.disposeForTesting();
      }
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test(
    'applyDeltaPlan מדווח התקדמות שורות בשלב ה-upserts',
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
      final repository = LibraryUpdateRepository(
        fullDbSizeProbe: (_) async => null,
        plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
        downloader: _PatchMapDownloader({'patch-1-2.db': patchPath}),
        refreshService: _NoopRefreshService(),
        dbPathProvider: () => dbPath,
        dataRootProvider: () async => tmp.path,
        nowTimestamp: () => '2026-09-01T00:00:00Z',
      );

      final progress = <LibraryUpdateProgress>[];
      await repository.applyDeltaPlan(
        _schema4DeltaPlan([
          _schema4Edge(
            fromVersion: 1,
            toVersion: 2,
            patchName: 'patch-1-2.db',
            toHash: _logicalHash(expectedPath),
          ),
        ]),
        onProgress: progress.add,
      );

      final rowProgress = progress
          .where(
            (e) =>
                e.phase == LibraryUpdatePhase.applying &&
                e.stage == 'upserts' &&
                e.applyProgress != null,
          )
          .toList();
      expect(
        rowProgress,
        isNotEmpty,
        reason: 'בלי מד שורות המשתמש רואה ספינר בלתי-מוגדר לאורך כל ההחלה',
      );
      expect(rowProgress.every((e) => e.applyProgress! >= 0), isTrue);
      expect(rowProgress.last.applyProgress, lessThanOrEqualTo(1.0));
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test('checkForUpdate מעביר ל-planner את גודל ה-DB המקומי', () async {
    final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
    _writeDb(dbPath, version: 1, marker: 'old');
    final planner = _RecordingPlanner();
    final repository = LibraryUpdateRepository(
      fullDbSizeProbe: (_) async => null,
      plans: NetworkLibraryUpdatePlans(_unusedDiscovery(), planner: planner),
      downloader: _PatchMapDownloader(const {}),
      refreshService: _NoopRefreshService(),
      dbPathProvider: () => dbPath,
      dataRootProvider: () async => tmp.path,
      nowTimestamp: () => '2026-09-01T00:00:00Z',
    );

    await repository.checkForUpdate(allowPrerelease: false);

    expect(planner.seenLocalDbSizeBytes, File(dbPath).lengthSync());
  });

  test('checkForUpdate קורא את הגרסה המקומית מחוץ ל-UI isolate', () async {
    final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
    _writeDb(dbPath, version: 1, marker: 'old');
    final planner = _RecordingPlanner();
    final repository = LibraryUpdateRepository(
      fullDbSizeProbe: (_) async => null,
      plans: NetworkLibraryUpdatePlans(_unusedDiscovery(), planner: planner),
      versionReader: _IsolateRecordingReader(Isolate.current.debugName),
      downloader: _PatchMapDownloader(const {}),
      dbPathProvider: () => dbPath,
      dataRootProvider: () async => tmp.path,
    );

    await repository.checkForUpdate(allowPrerelease: false);

    expect(planner.seenLocalVersion, _IsolateRecordingReader.otherIsolate);
  });

  test('מסד שסומן כפגום מקבל הורדה מלאה גם כשהוא בגרסה האחרונה', () async {
    const schema = DatabaseConstants.readableDbSchemaVersion;
    final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
    _writeDb(dbPath, version: 2, marker: 'current');
    final repository = LibraryUpdateRepository(
      fullDbSizeProbe: (_) async => null,
      plans: NetworkLibraryUpdatePlans(
        LibraryUpdateDiscovery(
          supportedDbSchemaVersion: schema,
          client: GithubLibraryReleaseClient(
            httpClient: MockClient(
              (request) async => http.Response(
                jsonEncode([
                  {
                    'tag_name': 'v2',
                    'draft': false,
                    'prerelease': false,
                    'assets': [
                      {
                        'name': 'seforim-schema$schema.db.zst',
                        'browser_download_url': 'https://example.com/full',
                        'size': 100,
                      },
                    ],
                  },
                ]),
                200,
              ),
            ),
          ),
        ),
      ),
      downloader: _PatchMapDownloader(const {}),
      dbPathProvider: () => dbPath,
    );

    final regular = await repository.checkForUpdate(allowPrerelease: false);
    const markers = OfflineLibraryDbRecoveryService();
    markers.markUnverified(dbPath, 2);
    final marked = await repository.checkForUpdate(allowPrerelease: false);
    expect(marked.kind, LibraryUpdatePlanKind.blocked);
    expect(markers.unverifiedVersion(dbPath), 2);
    markers.clearUnverified(dbPath);

    DbReadWorker.corruptDatabaseDetected.value = true;
    addTearDown(() => DbReadWorker.corruptDatabaseDetected.value = false);
    final forced = await repository.checkForUpdate(allowPrerelease: false);

    expect(regular.kind, LibraryUpdatePlanKind.none);
    expect(forced.kind, LibraryUpdatePlanKind.fullDownload);
    expect(forced.targetVersion, 2);
    expect(forced.fullDbAsset?.size, 100);
    final before = File(dbPath).readAsBytesSync();
    final gate = LibraryAccessGate(renameProbe: false);
    await expectLater(
      gate.runExclusive<void>(
        dbPath: dbPath,
        body: (_) async => throw StateError('failed before replacement'),
      ),
      throwsStateError,
    );
    expect(File(dbPath).readAsBytesSync(), before);
    final retry = await repository.checkForUpdate(allowPrerelease: false);
    expect(retry.kind, LibraryUpdatePlanKind.fullDownload);
  });

  test('release בסכמה חדשה ללא דלתא דורש עדכון אפליקציה', () async {
    const newer = DatabaseConstants.readableDbSchemaVersion + 1;
    final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
    _writeDb(dbPath, version: 1, marker: 'old');
    final repository = LibraryUpdateRepository(
      fullDbSizeProbe: (_) async => null,
      plans: NetworkLibraryUpdatePlans(
        LibraryUpdateDiscovery(
          supportedDbSchemaVersion: DatabaseConstants.readableDbSchemaVersion,
          client: GithubLibraryReleaseClient(
            httpClient: MockClient(
              (request) async => http.Response(
                jsonEncode([
                  {
                    'tag_name': 'v2',
                    'draft': false,
                    'prerelease': false,
                    'assets': [
                      {
                        'name': 'seforim-schema$newer.db.zst',
                        'browser_download_url':
                            'https://example.com/schema$newer',
                        'size': 100,
                      },
                    ],
                  },
                ]),
                200,
              ),
            ),
          ),
        ),
      ),
      downloader: _PatchMapDownloader(const {}),
      dbPathProvider: () => dbPath,
    );

    final plan = await repository.checkForUpdate(allowPrerelease: false);
    expect(plan.kind, LibraryUpdatePlanKind.blocked);
    expect(plan.targetVersion, 2);
    expect(plan.reason, contains('נדרש עדכון אפליקציה'));
    expect(plan.reason, contains('DB $newer'));
    expect(plan.fullDbAsset, isNull);
  });

  test(
    'כשל בצעד דלתא מאוחר מדווח את הצעדים שכבר נכתבו ומרענן runtime',
    () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeSchema4SourceDb(dbPath, version: 1, sourceName: 'old');
      final expectedPath = p.join(tmp.path, 'expected.db');
      _writeSchema4SourceDb(expectedPath, version: 2, sourceName: 'new');
      final firstPatch = p.join(tmp.path, 'patch-1-2.db');
      final invalidPatch = p.join(tmp.path, 'patch-2-3.db');
      _writeSourcePatch(
        firstPatch,
        fromVersion: 1,
        toVersion: 2,
        sourceName: 'new',
      );
      _writeSourcePatch(
        invalidPatch,
        fromVersion: 2,
        toVersion: 3,
        sourceName: 'newer',
        patchFormatVersion: 99,
      );
      final refresh = _NoopRefreshService();
      final repository = LibraryUpdateRepository(
        fullDbSizeProbe: (_) async => null,
        plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
        downloader: _PatchMapDownloader({
          'patch-1-2.db': firstPatch,
          'patch-2-3.db': invalidPatch,
        }),
        refreshService: refresh,
        dbPathProvider: () => dbPath,
        dataRootProvider: () async => tmp.path,
        nowTimestamp: () => '2026-09-01T00:00:00Z',
        pipeline: LibraryUpdatePipeline.overlapped,
      );
      final plan = _schema4DeltaPlan([
        _schema4Edge(
          fromVersion: 1,
          toVersion: 2,
          patchName: 'patch-1-2.db',
          toHash: _logicalHash(expectedPath),
        ),
        _schema4Edge(
          fromVersion: 2,
          toVersion: 3,
          patchName: 'patch-2-3.db',
          toHash: 'unused',
        ),
      ]);

      await expectLater(
        repository.applyDeltaPlan(plan),
        throwsA(
          isA<PartiallyAppliedLibraryDeltaException>()
              .having(
                (e) => e.cause,
                'cause',
                isA<PatchApplyException>(),
              )
              .having(
                (e) => e.appliedResult.appliedSteps,
                'appliedSteps',
                1,
              )
              .having(
                (e) => e.appliedResult.requiresFullIndexRefresh,
                'requiresFullIndexRefresh',
                isTrue,
              ),
        ),
      );

      expect(refresh.called, isTrue);
      expect(const LocalDbVersionReader().read(dbPath).dbVersion, 2);
      expect(_readSourceName(dbPath), 'new');
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  group('applierProvider', () {
    LibraryUpdateRepository buildRepository(
      String dbPath,
      String patchPath,
      Future<PatchApplier> Function() applierProvider, {
      Future<void> Function()? sqliteTempDirectoryInitializer,
    }) => LibraryUpdateRepository(
      fullDbSizeProbe: (_) async => null,
      plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
      downloader: _PatchMapDownloader({'patch-1-2.db': patchPath}),
      refreshService: _NoopRefreshService(),
      dbPathProvider: () => dbPath,
      dataRootProvider: () async => tmp.path,
      nowTimestamp: () => '2026-09-29T00:00:00Z',
      applierProvider: applierProvider,
      sqliteTempDirectoryInitializer: sqliteTempDirectoryInitializer,
    );

    LibraryUpdatePlan onePatchPlan(String expectedPath) => _schema4DeltaPlan([
      _schema4Edge(
        fromVersion: 1,
        toVersion: 2,
        patchName: 'patch-1-2.db',
        toHash: _logicalHash(expectedPath),
      ),
    ]);

    test('ה-applier שהוזרק הוא זה שרץ ב-isolate של ה-apply', () async {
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
      var calls = 0;
      // ה-patch בפורמט 4; applier שתומך רק עד 3 נכשל רק אם הוא זה שהופעל.
      final repository = buildRepository(dbPath, patchPath, () async {
        calls++;
        return const PatchApplier(supportedPatchFormatVersion: 3);
      });

      await expectLater(
        repository.applyDeltaPlan(onePatchPlan(expectedPath)),
        throwsA(isA<PatchApplyException>()),
      );

      expect(calls, 1);
      expect(const LocalDbVersionReader().read(dbPath).dbVersion, 1);
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('cache מוקטן של mobile עובר ל-isolate וה-apply מצליח', () async {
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
      var setupCalls = 0;
      final repository = buildRepository(
        dbPath,
        patchPath,
        () async => LibraryUpdateSqliteSetup.applierForPhysicalRam(2048),
        sqliteTempDirectoryInitializer: () async {
          setupCalls++;
        },
      );

      await repository.applyDeltaPlan(onePatchPlan(expectedPath));

      expect(const LocalDbVersionReader().read(dbPath).dbVersion, 2);
      expect(_readSourceName(dbPath), 'new');
      expect(setupCalls, 1);
    }, timeout: const Timeout(Duration(seconds: 30)));
  });

  test(
    'מניפסט עם hash לכל טבלה: אימות חלקי, שלב verifyDeferred, בלי סטייה',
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
      final repository = LibraryUpdateRepository(
        fullDbSizeProbe: (_) async => null,
        plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
        downloader: _PatchMapDownloader({'patch-1-2.db': patchPath}),
        refreshService: _NoopRefreshService(),
        dbPathProvider: () => dbPath,
        dataRootProvider: () async => tmp.path,
        nowTimestamp: () => '2026-09-07T00:00:00Z',
      );
      final stages = <String>[];

      final result = await repository.applyDeltaPlan(
        _schema4DeltaPlan([
          _schema4Edge(
            fromVersion: 1,
            toVersion: 2,
            patchName: 'patch-1-2.db',
            toHash: _logicalHash(expectedPath),
            fromTableHashes: _tableHashes(dbPath),
            toTableHashes: _tableHashes(expectedPath),
          ),
        ]),
        onProgress: (progress) {
          final stage = progress.stage;
          if (stage != null) stages.add(stage);
        },
      );

      expect(result.appliedSteps, 1);
      expect(stages, contains('verifyDeferred'));
      expect(_readSourceName(dbPath), 'new');
      // רמז הבתים לכל טבלה נשמר לריצה הבאה.
      final hintFile = File(
        p.join(tmp.path, 'library_update_cache', 'verify_table_bytes.json'),
      );
      expect(hintFile.existsSync(), isTrue);
      expect(
        (jsonDecode(hintFile.readAsStringSync()) as Map).keys,
        contains('source'),
      );
      expect(
        File(
          p.join(tmp.path, 'library_update_cache', 'verify_total_bytes.txt'),
        ).existsSync(),
        isFalse,
      );
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'סטייה בטבלה שאף צעד לא נגע בה מדווחת אחרי ה-commit ונרשמת ל-errors.txt',
    () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      final pristinePath = p.join(tmp.path, 'pristine.db');
      final expectedPath = p.join(tmp.path, 'expected.db');
      // ה-manifest נבנה מ-DB תקין; המקומי זהה לו פרט ל-author שסטה.
      _writeSchema4SourceDb(
        pristinePath,
        version: 1,
        sourceName: 'old',
        authorName: 'תקין',
      );
      _writeSchema4SourceDb(
        expectedPath,
        version: 2,
        sourceName: 'new',
        authorName: 'תקין',
      );
      _writeSchema4SourceDb(
        dbPath,
        version: 1,
        sourceName: 'old',
        authorName: 'סוטה',
      );
      final patchPath = p.join(tmp.path, 'patch-1-2.db');
      _writeSourcePatch(
        patchPath,
        fromVersion: 1,
        toVersion: 2,
        sourceName: 'new',
      );
      AppPaths.debugOverrideDataRootPath(tmp.path);
      final refresh = _NoopRefreshService();
      final repository = LibraryUpdateRepository(
        fullDbSizeProbe: (_) async => null,
        plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
        downloader: _PatchMapDownloader({'patch-1-2.db': patchPath}),
        refreshService: refresh,
        dbPathProvider: () => dbPath,
        dataRootProvider: () async => tmp.path,
        nowTimestamp: () => '2026-09-07T00:00:00Z',
      );

      try {
        await expectLater(
          repository.applyDeltaPlan(
            _schema4DeltaPlan([
              _schema4Edge(
                fromVersion: 1,
                toVersion: 2,
                patchName: 'patch-1-2.db',
                toHash: _logicalHash(expectedPath),
                fromTableHashes: _tableHashes(pristinePath),
                toTableHashes: _tableHashes(expectedPath),
              ),
            ]),
          ),
          throwsA(
            isA<LibraryDeltaContentDriftException>()
                .having(
                  (e) => e.driftedTables,
                  'driftedTables',
                  contains('author'),
                )
                .having((e) => e.appliedResult.appliedSteps, 'appliedSteps', 1),
          ),
        );

        // העדכון עצמו הוחל ורוענן — הסטייה אינה rollback.
        expect(_readSourceName(dbPath), 'new');
        expect(refresh.called, isTrue);
        await ErrorLogFile.flushPending(timeout: const Duration(seconds: 30));
        expect(
          ErrorLogFile.resolveFile().readAsStringSync(),
          contains('Library Update: content drift in untouched tables'),
        );
      } finally {
        AppPaths.debugOverrideDataRootPath(null);
      }
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'שרשרת שבה צעד אחד בלי hash לכל טבלה: אין שלב verifyDeferred',
    () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeSchema4SourceDb(dbPath, version: 1, sourceName: 'old');
      final expected2 = p.join(tmp.path, 'expected2.db');
      _writeSchema4SourceDb(expected2, version: 2, sourceName: 'new');
      final expected3 = p.join(tmp.path, 'expected3.db');
      _writeSchema4SourceDb(expected3, version: 3, sourceName: 'newer');
      final firstPatch = p.join(tmp.path, 'patch-1-2.db');
      final secondPatch = p.join(tmp.path, 'patch-2-3.db');
      _writeSourcePatch(
        firstPatch,
        fromVersion: 1,
        toVersion: 2,
        sourceName: 'new',
      );
      _writeSourcePatch(
        secondPatch,
        fromVersion: 2,
        toVersion: 3,
        sourceName: 'newer',
      );
      final repository = LibraryUpdateRepository(
        fullDbSizeProbe: (_) async => null,
        plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
        downloader: _PatchMapDownloader({
          'patch-1-2.db': firstPatch,
          'patch-2-3.db': secondPatch,
        }),
        refreshService: _NoopRefreshService(),
        dbPathProvider: () => dbPath,
        dataRootProvider: () async => tmp.path,
        nowTimestamp: () => '2026-09-07T00:00:00Z',
      );
      final stages = <String>[];

      final result = await repository.applyDeltaPlan(
        _schema4DeltaPlan([
          _schema4Edge(
            fromVersion: 1,
            toVersion: 2,
            patchName: 'patch-1-2.db',
            toHash: _logicalHash(expected2),
            fromTableHashes: _tableHashes(dbPath),
            toTableHashes: _tableHashes(expected2),
          ),
          _schema4Edge(
            fromVersion: 2,
            toVersion: 3,
            patchName: 'patch-2-3.db',
            fromHash: _logicalHash(expected2),
            toHash: _logicalHash(expected3),
          ),
        ]),
        onProgress: (progress) {
          final stage = progress.stage;
          if (stage != null) stages.add(stage);
        },
      );

      // הצעד הישן אימת את כל ה-DB, ולכן אין טבלה שנותרה לא-מאומתת.
      expect(result.appliedSteps, 2);
      expect(_readSourceName(dbPath), 'newer');
      expect(stages, isNot(contains('verifyDeferred')));
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'כשל במקטע מאוחר עדיין מדווח סטייה בטבלה שנדחתה במקטע שהושלם',
    () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      final snapshots = [
        for (var v = 1; v <= 9; v++) p.join(tmp.path, 'expected$v.db'),
      ];
      for (var v = 1; v <= 9; v++) {
        _writeSchema4SourceDb(
          snapshots[v - 1],
          version: v,
          sourceName: 'v$v',
          authorName: 'תקין',
        );
      }
      _writeSchema4SourceDb(
        dbPath,
        version: 1,
        sourceName: 'v1',
        authorName: 'סוטה',
      );
      final patches = <String, String>{};
      for (var v = 1; v <= 9; v++) {
        final path = p.join(tmp.path, 'patch-$v-${v + 1}.db');
        _writeSourcePatch(
          path,
          fromVersion: v,
          toVersion: v + 1,
          sourceName: 'v${v + 1}',
          // המקטע הראשון הוא 8 צעדים; הצעד התשיעי נכשל במקטע השני.
          patchFormatVersion: v == 9 ? 99 : 4,
        );
        patches['patch-$v-${v + 1}.db'] = path;
      }
      final repository = LibraryUpdateRepository(
        fullDbSizeProbe: (_) async => null,
        plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
        downloader: _PatchMapDownloader(patches),
        refreshService: _NoopRefreshService(),
        dbPathProvider: () => dbPath,
        dataRootProvider: () async => tmp.path,
        nowTimestamp: () => '2026-09-08T00:00:00Z',
      );

      await expectLater(
        repository.applyDeltaPlan(
          _schema4DeltaPlan([
            for (var v = 1; v <= 9; v++)
              _schema4Edge(
                fromVersion: v,
                toVersion: v + 1,
                patchName: 'patch-$v-${v + 1}.db',
                fromHash: _logicalHash(snapshots[v - 1]),
                toHash: v == 9 ? 'unused' : _logicalHash(snapshots[v]),
                fromTableHashes: v == 9 ? null : _tableHashes(snapshots[v - 1]),
                toTableHashes: v == 9 ? null : _tableHashes(snapshots[v]),
              ),
          ]),
        ),
        throwsA(
          isA<LibraryDeltaContentDriftException>()
              .having(
                (e) => e.driftedTables,
                'driftedTables',
                contains('author'),
              )
              .having((e) => e.appliedResult.appliedSteps, 'appliedSteps', 8),
        ),
      );
      expect(const LocalDbVersionReader().read(dbPath).dbVersion, 9);
      expect(_readSourceName(dbPath), 'v9');
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'מניפסט בלי hash לכל טבלה: אימות DB מלא, בלי שלב verifyDeferred',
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
      final repository = LibraryUpdateRepository(
        fullDbSizeProbe: (_) async => null,
        plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
        downloader: _PatchMapDownloader({'patch-1-2.db': patchPath}),
        refreshService: _NoopRefreshService(),
        dbPathProvider: () => dbPath,
        dataRootProvider: () async => tmp.path,
        nowTimestamp: () => '2026-09-07T00:00:00Z',
      );
      final stages = <String>[];

      final result = await repository.applyDeltaPlan(
        _schema4DeltaPlan([
          _schema4Edge(
            fromVersion: 1,
            toVersion: 2,
            patchName: 'patch-1-2.db',
            toHash: _logicalHash(expectedPath),
          ),
        ]),
        onProgress: (progress) {
          final stage = progress.stage;
          if (stage != null) stages.add(stage);
        },
      );

      expect(result.appliedSteps, 1);
      expect(stages, contains('verifyToHash'));
      expect(stages, isNot(contains('verifyDeferred')));
      expect(
        File(
          p.join(tmp.path, 'library_update_cache', 'verify_table_bytes.json'),
        ).existsSync(),
        isFalse,
      );
      final totalHint = File(
        p.join(tmp.path, 'library_update_cache', 'verify_total_bytes.txt'),
      ).readAsStringSync();
      expect(int.parse(totalHint), greaterThan(0));
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'קורא RO ממשיך לקרוא בזמן כתיבת WAL (הנחת היסוד של עדכון ללא חסימה)',
    () async {
      final dbPath = p.join(tmp.path, DatabaseConstants.databaseFileName);
      _writeDb(dbPath, version: 1, marker: 'old');

      // קורא שנפתח לפני ההמרה ל-WAL — כמו חיבור ה-RO של האפליקציה.
      final reader = sqlite3.sqlite3.open(
        dbPath,
        mode: sqlite3.OpenMode.readOnly,
      );
      final writer = sqlite3.sqlite3.open(dbPath);
      try {
        writer.execute('PRAGMA journal_mode=WAL');
        writer.execute('BEGIN');
        writer.execute("UPDATE marker SET value = 'new' WHERE id = 1");

        // באמצע ה-transaction: הקורא רואה את ה-snapshot הישן, בלי חסימה.
        final during = reader.select('SELECT value FROM marker WHERE id = 1');
        expect(during.first['value'], 'old');

        writer.execute('COMMIT');
        final after = reader.select('SELECT value FROM marker WHERE id = 1');
        expect(after.first['value'], 'new');
      } finally {
        reader.close();
        writer.close();
      }
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );
}

Future<void> _setReadOnly(String path, bool readOnly) async {
  final result = Platform.isWindows
      ? await Process.run('attrib', [readOnly ? '+R' : '-R', path])
      : await Process.run('chmod', [readOnly ? '444' : '644', path]);
  expect(result.exitCode, 0, reason: result.stderr.toString());
}

Future<void> _setMacWriteAcl(String path, {required bool allowWrite}) async {
  final user = Platform.environment['USER']!;
  final result = await Process.run('chmod', [
    '+a',
    'user:$user ${allowWrite ? 'allow' : 'deny'} write,append',
    path,
  ]);
  expect(result.exitCode, 0, reason: result.stderr.toString());
}

Future<void> _clearMacAcl(String path) async {
  final result = await Process.run('chmod', ['-N', path]);
  expect(result.exitCode, 0, reason: result.stderr.toString());
}

String _journalMode(String dbPath) {
  final db = sqlite3.sqlite3.open(dbPath, mode: sqlite3.OpenMode.readOnly);
  try {
    return db
        .select('PRAGMA journal_mode')
        .first
        .values
        .first
        .toString()
        .toLowerCase();
  } finally {
    db.close();
  }
}

/// לוכד את גודל ה-DB המקומי שהריפוזיטורי מעביר ל-planner.
class _RecordingPlanner extends LibraryUpdatePlanner {
  int? seenLocalDbSizeBytes;
  int? seenLocalVersion;

  @override
  LibraryUpdatePlan plan({
    required int localVersion,
    required int? localSchemaVersion,
    required bool hasLocalVersionMeta,
    required int latestVersion,
    int? latestDbSchemaVersion,
    required List<PatchEdge> edges,
    ReleaseAsset? latestFullDbAsset,
    String? latestReleaseTag,
    int? localDbSizeBytes,
  }) {
    seenLocalDbSizeBytes = localDbSizeBytes;
    seenLocalVersion = localVersion;
    return super.plan(
      localVersion: localVersion,
      localSchemaVersion: localSchemaVersion,
      hasLocalVersionMeta: hasLocalVersionMeta,
      latestVersion: latestVersion,
      latestDbSchemaVersion: latestDbSchemaVersion,
      edges: edges,
      latestFullDbAsset: latestFullDbAsset,
      latestReleaseTag: latestReleaseTag,
      localDbSizeBytes: localDbSizeBytes,
    );
  }
}

/// מחזיר גרסה שמקודדת את ה-isolate שבו רץ. sendable (שדה מחרוזת בלבד).
class _IsolateRecordingReader extends LocalDbVersionReader {
  const _IsolateRecordingReader(this.callerName);

  static const int callingIsolate = 1;
  static const int otherIsolate = 2;

  final String? callerName;

  @override
  LocalDbVersion read(String dbPath) => LocalDbVersion(
    dbVersion: Isolate.current.debugName == callerName
        ? callingIsolate
        : otherIsolate,
    schemaVersion: 6,
    hasVersionMeta: true,
  );
}

LibraryUpdateDiscovery _unusedDiscovery() {
  return LibraryUpdateDiscovery(
    client: GithubLibraryReleaseClient(
      httpClient: MockClient((request) async => http.Response('[]', 200)),
    ),
  );
}

DynamicLibrary? _tryOpenSystemLibzstd() {
  const candidates = [
    '/opt/homebrew/lib/libzstd.dylib',
    '/usr/local/lib/libzstd.dylib',
    '/usr/lib/libzstd.dylib',
    'libzstd.so.1',
    'libzstd.so',
    '/usr/lib/x86_64-linux-gnu/libzstd.so.1',
    '/lib/x86_64-linux-gnu/libzstd.so.1',
  ];
  for (final path in candidates) {
    try {
      return DynamicLibrary.open(path);
    } catch (_) {}
  }
  return null;
}

Uint8List _fixtureFullDbArchive() {
  return base64Decode(
    'KLUv/WQAP2UKAMLPOzdQjdIBCMuZpGfaNpmZmeZmQTSK9rsjSWP7ZTsye9njicgi8cxGjCbp'
    '38MUW8v3/WuJhPiY7L1TG/VsacPbEKw9jQouIWXFXzEUwMgrwo2s/CdhFV81oICRkIBT8j'
    'jTV1GijTcyVlI8wk9x/H8F/JccTfPuiWr1clbDxFG3EneY8VgmkaGjkjQd6a2dRruagWG'
    'SHzCTsQDAC4PMYmZdT5ai+iA0IzqEdSQ8GKixCTGzCU9vnKZ7fhw6Wc+sM7EH66ukj3bV'
    'iuj1gJeLZSJBzCFM+czyJXyJgCTcgtH6391wCE/5Ql/afd6o6+U+FBUBISCAgpkklpEH'
    '9QHmA4D1GgBhgACAdQFsNsrHlwFQ4JRBa1MBSJjSKugz9wT4mQZHfIiMgYAjdi3fZw0D'
    '4zDfpq2vfjLU2BCPLng7FIPR0FEGnri5sxLLWXACmkf2Jw==',
  );
}

void _writeDb(String dbPath, {required int version, required String marker}) {
  final db = sqlite3.sqlite3.open(dbPath);
  try {
    db.execute('CREATE TABLE schema_meta (key TEXT PRIMARY KEY, value TEXT)');
    db.execute(
      "INSERT INTO schema_meta VALUES ('db_version', ?), "
      "('db_schema_version', '1')",
      [version.toString()],
    );
    db.execute('CREATE TABLE marker (id INTEGER PRIMARY KEY, value TEXT)');
    db.execute('INSERT INTO marker VALUES (1, ?)', [marker]);
    db.execute('PRAGMA journal_mode=DELETE');
  } finally {
    db.close();
  }
}

String? _readMarker(String dbPath) {
  final db = sqlite3.sqlite3.open(dbPath, mode: sqlite3.OpenMode.readOnly);
  try {
    final rows = db.select('SELECT value FROM marker WHERE id = 1');
    return rows.isEmpty ? null : rows.first['value'] as String?;
  } finally {
    db.close();
  }
}

LibraryUpdatePlan _localFullDownloadPlan() => LibraryUpdatePlan.fullDownload(
  localVersion: 1,
  targetVersion: 2,
  asset: const ReleaseAsset(
    name: DatabaseConstants.databaseArchiveFileName,
    downloadUrl: 'https://x/seforim.db.zst',
    size: 1,
  ),
  releaseTag: 'v2',
);

LibraryUpdateRepository _localFullDownloadRepository({
  required Directory tmp,
  required String dbPath,
  LibraryDbRecoveryService recovery = const LibraryDbRecoveryService(),
  LibraryRuntimeRefreshService refreshService =
      const LibraryRuntimeRefreshService(),
  LibraryAccessGate? accessGate,
  FullDbExtractor? fullDbExtractor,
  int maxFullDbBytes = kDefaultMaxExtractedBytes,
}) => LibraryUpdateRepository(
  fullDbSizeProbe: (_) async => null,
  plans: NetworkLibraryUpdatePlans(_unusedDiscovery()),
  downloader: PatchDownloader(
    httpClient: MockClient.streaming(
      (request, bodyStream) async => http.StreamedResponse(
        Stream.value(const [1]),
        200,
        contentLength: 1,
      ),
    ),
    decompress: (bytes) async => bytes,
  ),
  recovery: recovery,
  accessGate: accessGate,
  refreshService: refreshService,
  dbPathProvider: () => dbPath,
  dataRootProvider: () async => tmp.path,
  nowTimestamp: () => '2026-09-01T00:00:00Z',
  diskSpaceProvider: (_) async => DiskSpaceInfo.unknown,
  maxFullDbBytes: maxFullDbBytes,
  fullDbExtractor:
      fullDbExtractor ??
      (
        archivePath,
        outputPath, {
        required maxOutputBytes,
        isCancelled,
        onProgress,
      }) async {
        _writeDb(outputPath, version: 2, marker: 'new');
      },
);

Future<void> _waitUntil(bool Function() predicate) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timeout while waiting for asynchronous condition');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

class _GatedAfterBeginRecovery extends LibraryDbRecoveryService {
  final beginCompleted = Completer<void>();
  final releaseBegin = Completer<void>();

  @override
  Future<void> beginApply({
    required String dbPath,
    required int fromVersion,
    required int toVersion,
    required String timestamp,
    bool createBackup = true,
  }) async {
    await super.beginApply(
      dbPath: dbPath,
      fromVersion: fromVersion,
      toVersion: toVersion,
      timestamp: timestamp,
      createBackup: createBackup,
    );
    beginCompleted.complete();
    await releaseBegin.future;
  }
}

class _GatedBackupCleanupRecovery extends LibraryDbRecoveryService {
  final cleanupStarted = Completer<void>();
  final releaseCleanup = Completer<void>();

  @override
  Future<void> finishSuccessAsync(String dbPath) {
    File(markerPathFor(dbPath)).deleteSync();
    cleanupStarted.complete();
    return releaseCleanup.future.then((_) => super.finishSuccessAsync(dbPath));
  }
}

class _FailingFinishRecovery extends LibraryDbRecoveryService {
  @override
  Future<void> finishSuccessAsync(String dbPath) =>
      throw StateError('commit failed');
}

class _FailingRollbackRecovery extends LibraryDbRecoveryService {
  @override
  Future<void> rollback(String dbPath) => throw StateError('rollback failed');
}

/// applier שנכשל ב-SQLITE_BUSY אמיתי מחיבור מתחרה, בצעד היעד [busyToVersion]
/// (או בכל צעד); שאר הצעדים מוחלים כרגיל.
class _BusyApplier extends PatchApplier {
  const _BusyApplier({this.busyToVersion});

  final int? busyToVersion;

  @override
  PatchApplyResult applyChain({
    required String dbPath,
    required List<({String patchPath, DeltaManifest manifest})> steps,
    bool verifyFromHash = true,
    bool checkForeignKeys = true,
    bool verifyToHash = true,
    void Function(String stage)? onStage,
    void Function(int hashedBytes, int totalBytes)? onVerifyProgress,
    void Function(int rowsDone, int rowsTotal)? onApplyProgress,
    void Function(int stepIndex)? onStepStart,
    int? verifyTotalBytesHint,
    Map<String, int>? verifyTableBytesHint,
    bool enablePartialTableVerification = false,
    int? maxDatabaseBytes,
  }) {
    if (busyToVersion != null &&
        steps.last.manifest.toVersion != busyToVersion) {
      return super.applyChain(
        dbPath: dbPath,
        steps: steps,
        verifyFromHash: verifyFromHash,
        checkForeignKeys: checkForeignKeys,
        verifyToHash: verifyToHash,
        onStage: onStage,
        onVerifyProgress: onVerifyProgress,
        onApplyProgress: onApplyProgress,
        onStepStart: onStepStart,
        verifyTotalBytesHint: verifyTotalBytesHint,
        verifyTableBytesHint: verifyTableBytesHint,
        enablePartialTableVerification: enablePartialTableVerification,
        maxDatabaseBytes: maxDatabaseBytes,
      );
    }
    onStage?.call('upserts');
    final holder = sqlite3.sqlite3.open(dbPath)..execute('BEGIN EXCLUSIVE');
    try {
      final competitor = sqlite3.sqlite3.open(dbPath)
        ..execute('PRAGMA busy_timeout = 0');
      try {
        competitor.execute('BEGIN IMMEDIATE');
      } finally {
        competitor.close();
      }
    } finally {
      holder
        ..execute('ROLLBACK')
        ..close();
    }
    throw StateError('המתחרה היה אמור להיכשל ב-SQLITE_BUSY');
  }
}

/// מתעד כל קריאת apply בקובץ: ה-apply רץ ב-isolate, וזיכרון אינו חוזר ממנו.
class _RecordingApplier extends PatchApplier {
  const _RecordingApplier(this.logPath, {this.testDatabaseSizeLimit});

  final String logPath;
  final int? testDatabaseSizeLimit;

  @override
  PatchApplyResult applyChain({
    required String dbPath,
    required List<({String patchPath, DeltaManifest manifest})> steps,
    bool verifyFromHash = true,
    bool checkForeignKeys = true,
    bool verifyToHash = true,
    void Function(String stage)? onStage,
    void Function(int hashedBytes, int totalBytes)? onVerifyProgress,
    void Function(int rowsDone, int rowsTotal)? onApplyProgress,
    void Function(int stepIndex)? onStepStart,
    int? verifyTotalBytesHint,
    Map<String, int>? verifyTableBytesHint,
    bool enablePartialTableVerification = false,
    int? maxDatabaseBytes,
  }) {
    File(logPath).writeAsStringSync(
      '${steps.last.manifest.toVersion} from=$verifyFromHash '
      'to=$verifyToHash partial=$enablePartialTableVerification'
      '${maxDatabaseBytes == null ? '' : ' maxDatabaseBytes=$maxDatabaseBytes'}\n',
      mode: FileMode.append,
    );
    return super.applyChain(
      dbPath: dbPath,
      steps: steps,
      verifyFromHash: verifyFromHash,
      checkForeignKeys: checkForeignKeys,
      verifyToHash: verifyToHash,
      onStage: onStage,
      onVerifyProgress: onVerifyProgress,
      onApplyProgress: onApplyProgress,
      onStepStart: onStepStart,
      verifyTotalBytesHint: verifyTotalBytesHint,
      verifyTableBytesHint: verifyTableBytesHint,
      enablePartialTableVerification: enablePartialTableVerification,
      maxDatabaseBytes: maxDatabaseBytes == null
          ? null
          : testDatabaseSizeLimit ?? maxDatabaseBytes,
    );
  }
}

/// כמו [_RecordingApplier], ובתחילת כל צעד בשרשרת (בתוך הטרנזקציה) רושם ל-
/// [probePath] מה חיבור חדש קורא. עם [crashDbPath] מצלם בצעד השני "תמונת קריסה".
class _ProbeApplier extends _RecordingApplier {
  const _ProbeApplier(
    super.logPath,
    this.probePath, {
    this.markerPath,
    this.crashDbPath,
  });

  final String probePath;
  final String? markerPath;
  final String? crashDbPath;

  @override
  PatchApplyResult applyChain({
    required String dbPath,
    required List<({String patchPath, DeltaManifest manifest})> steps,
    bool verifyFromHash = true,
    bool checkForeignKeys = true,
    bool verifyToHash = true,
    void Function(String stage)? onStage,
    void Function(int hashedBytes, int totalBytes)? onVerifyProgress,
    void Function(int rowsDone, int rowsTotal)? onApplyProgress,
    void Function(int stepIndex)? onStepStart,
    int? verifyTotalBytesHint,
    Map<String, int>? verifyTableBytesHint,
    bool enablePartialTableVerification = false,
    int? maxDatabaseBytes,
  }) => super.applyChain(
    dbPath: dbPath,
    steps: steps,
    verifyFromHash: verifyFromHash,
    checkForeignKeys: checkForeignKeys,
    verifyToHash: verifyToHash,
    onStage: onStage,
    onVerifyProgress: onVerifyProgress,
    onApplyProgress: onApplyProgress,
    onStepStart: (index) {
      final reader = sqlite3.sqlite3.open(
        dbPath,
        mode: sqlite3.OpenMode.readOnly,
      );
      final String version;
      try {
        version =
            reader
                    .select(
                      "SELECT value FROM schema_meta WHERE key='db_version'",
                    )
                    .first['value']
                as String;
      } finally {
        reader.close();
      }
      final marker = markerPath;
      File(probePath).writeAsStringSync(
        'step $index reader=$version '
        'marker=${marker != null && File(marker).existsSync()}\n',
        mode: FileMode.append,
      );
      if (index == 1 && crashDbPath != null) _copyCrashImage(dbPath);
      onStepStart?.call(index);
    },
    verifyTotalBytesHint: verifyTotalBytesHint,
    verifyTableBytesHint: verifyTableBytesHint,
    enablePartialTableVerification: enablePartialTableVerification,
    maxDatabaseBytes: maxDatabaseBytes,
  );

  void _copyCrashImage(String dbPath) {
    const recovery = LibraryDbRecoveryService();
    final crash = crashDbPath!;
    File(dbPath).copySync(crash);
    final wal = File('$dbPath-wal');
    if (wal.existsSync()) wal.copySync('$crash-wal');
    File(recovery.markerPathFor(dbPath))
        .copySync(recovery.markerPathFor(crash));
  }
}

class _ThrowingRefreshService extends LibraryRuntimeRefreshService {
  bool called = false;

  @override
  Future<void> refreshAfterDbUpdate() async {
    called = true;
    throw StateError('refresh failed');
  }
}

class _NoopRefreshService extends LibraryRuntimeRefreshService {
  bool called = false;

  @override
  Future<void> refreshAfterDbUpdate() async {
    called = true;
  }
}

/// downloader עם http.Client אמיתי (IOClient לא-sendable), שמחזיר patch מקומי.
class _LocalPatchDownloader extends PatchDownloader {
  _LocalPatchDownloader(
    this.patchPath, {
    this.verifyProgress,
    this.beforeReturn,
  }) : super(decompress: (b) async => b);
  final String patchPath;
  final (int, int)? verifyProgress;
  final Future<void> Function()? beforeReturn;

  @override
  Future<String> downloadAndExtract({
    required PatchFileEntry patchFile,
    required String downloadUrl,
    required Directory destDir,
    void Function(int downloaded, int? total)? onProgress,
    void Function(int bytesDone, int bytesTotal)? onVerifyProgress,
    bool Function()? isCancelled,
  }) async {
    final progress = verifyProgress;
    if (progress != null) onVerifyProgress?.call(progress.$1, progress.$2);
    await beforeReturn?.call();
    return patchPath;
  }
}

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

/// ה-hash לכל טבלה בסדר של סכמה 4 — הבסיס למפות שבמניפסט.
Map<String, String> _tableHashes(String dbPath, {int schemaVersion = 4}) {
  final db = sqlite3.sqlite3.open(dbPath, mode: sqlite3.OpenMode.readOnly);
  try {
    return const LogicalContentHasher()
        .computeReport(
          db,
          tableOrder: hashTableOrderForSchemaVersion(schemaVersion),
          rowOrder: hashRowOrderForSchemaVersion(schemaVersion),
        )
        .tableHashes;
  } finally {
    db.close();
  }
}

/// ה-hash הכולל בסדר של סכמה 4, כמו ה-edges של [_schema4Edge].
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

void _writeSchema4SourceDb(
  String dbPath, {
  required int version,
  required String sourceName,
  String? authorName,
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
    if (authorName != null) {
      db.execute('CREATE TABLE author (id INTEGER PRIMARY KEY, name TEXT)');
      db.execute('INSERT INTO author VALUES (1, ?)', [authorName]);
    }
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
  int patchFormatVersion = 4,
}) {
  final db = sqlite3.sqlite3.open(patchPath);
  try {
    db.execute('CREATE TABLE patch_meta (key TEXT PRIMARY KEY, value TEXT)');
    db.execute(
      "INSERT INTO patch_meta VALUES ('schema_version', ?), "
      "('from_version', ?), ('to_version', ?)",
      [patchFormatVersion, fromVersion, toVersion],
    );
    db.execute(
      'CREATE TABLE migrations (version INTEGER PRIMARY KEY, sql TEXT)',
    );
    db.execute(
      'CREATE TABLE upsert_schema_meta (key TEXT PRIMARY KEY, value TEXT)',
    );
    db.execute(
      "INSERT INTO upsert_schema_meta VALUES ('db_version', ?)",
      [toVersion.toString()],
    );
    db.execute(
      'CREATE TABLE upsert_source (id INTEGER PRIMARY KEY, name TEXT)',
    );
    db.execute('INSERT INTO upsert_source VALUES (1, ?)', [sourceName]);
  } finally {
    db.close();
  }
}

PatchEdge _schema4Edge({
  required int fromVersion,
  required int toVersion,
  required String patchName,
  required String toHash,
  String fromHash = 'unused',
  Map<String, String>? fromTableHashes,
  Map<String, String>? toTableHashes,
  int patchSize = 1,
  int uncompressedSize = 1,
}) {
  final manifest = DeltaManifest.fromJson({
    'fromVersion': fromVersion,
    'toVersion': toVersion,
    'fromSchemaVersion': 4,
    'toSchemaVersion': 4,
    'patchFormatVersion': 4,
    'fromContentHash': fromHash,
    'toContentHash': toHash,
    'fromTableContentHashes': ?fromTableHashes,
    'toTableContentHashes': ?toTableHashes,
    'patchFiles': [
      {
        'file': patchName,
        'compression': 'zstd',
        'sha256': 'aa',
        'size': patchSize,
        'uncompressedSha256': 'bb',
        'uncompressedSize': uncompressedSize,
      },
    ],
  });
  return PatchEdge(
    manifest: manifest,
    patchFileUrls: {patchName: 'https://x/$patchName'},
    manifestUrl: 'https://x/$patchName.manifest.json',
  );
}

LibraryUpdatePlan _schema4DeltaPlan(
  List<PatchEdge> steps, {
  ReleaseAsset? fullDbAsset,
}) => LibraryUpdatePlan.delta(
  localVersion: steps.first.fromVersion,
  targetVersion: steps.last.toVersion,
  steps: steps,
  fullDbAsset: fullDbAsset,
);

String? _readSourceName(String dbPath) {
  final db = sqlite3.sqlite3.open(dbPath, mode: sqlite3.OpenMode.readOnly);
  try {
    return db.select('SELECT name FROM source WHERE id = 1').first['name']
        as String?;
  } finally {
    db.close();
  }
}

LibraryUpdatePlan _deltaPlan({
  String file = 'patch.db.zst',
  int size = 1,
  int uncompressedSize = 1,
  String uncompressedSha256 = 'bb',
}) {
  final manifest = DeltaManifest.fromJson({
    'fromVersion': 1,
    'toVersion': 2,
    'fromSchemaVersion': 1,
    'toSchemaVersion': 1,
    'fromContentHash': 'deadbeef',
    'toContentHash': 'cafef00d',
    'patchFiles': [
      {
        'file': file,
        'compression': 'zstd',
        'sha256': 'aa',
        'size': size,
        'uncompressedSha256': uncompressedSha256,
        'uncompressedSize': uncompressedSize,
      },
    ],
  });
  return LibraryUpdatePlan.delta(
    localVersion: 1,
    targetVersion: 2,
    steps: [
      PatchEdge(
        manifest: manifest,
        patchFileUrls: {file: 'https://x/$file'},
        manifestUrl: 'https://x/manifest.json',
      ),
    ],
  );
}

/// מחזיר patch מקומי לפי שם הקובץ, ורושם מתי כל הבאה התחילה והסתיימה.
class _StagingDownloader extends PatchDownloader {
  _StagingDownloader(this.patchPaths, {this.onFetch, this.order})
    : super(decompress: (b) async => b);

  final Map<String, String> patchPaths;
  final Future<void> Function(String file, bool Function()? isCancelled)?
  onFetch;
  final List<String>? order;
  final started = <String>[];

  /// הבאות שהסתיימו, בהצלחה או בכשל.
  final settled = <String>[];

  @override
  Future<String> downloadAndExtract({
    required PatchFileEntry patchFile,
    required String downloadUrl,
    required Directory destDir,
    void Function(int downloaded, int? total)? onProgress,
    void Function(int bytesDone, int bytesTotal)? onVerifyProgress,
    bool Function()? isCancelled,
  }) async {
    started.add(patchFile.file);
    order?.add('fetch ${patchFile.file}');
    try {
      onProgress?.call(1, 1);
      await onFetch?.call(patchFile.file, isCancelled);
      return patchPaths[patchFile.file]!;
    } finally {
      settled.add(patchFile.file);
    }
  }
}

/// מוריד כמו מראה בכונן: אינו משתמש ברשת, ולכן מדיניות ה-WiFi אינה חלה.
class _DriveDownloader extends StreamingPatchDownloader {
  _DriveDownloader(this._inner)
    : super.withClient(
        MockClient((request) async => throw StateError('אסור להוריד')),
      );

  final _StagingDownloader _inner;

  @override
  bool get usesNetwork => false;

  @override
  Future<String> downloadAndExtract({
    required PatchFileEntry patchFile,
    required String downloadUrl,
    required Directory destDir,
    void Function(int downloaded, int? total)? onProgress,
    void Function(int bytesDone, int bytesTotal)? onVerifyProgress,
    void Function(int bytesWritten, int bytesTotal)? onExtractionProgress,
    bool Function()? isCancelled,
  }) => _inner.downloadAndExtract(
    patchFile: patchFile,
    downloadUrl: downloadUrl,
    destDir: destDir,
    onProgress: onProgress,
    onVerifyProgress: onVerifyProgress,
    isCancelled: isCancelled,
  );
}

/// עוצר את ההחלה של הצעד שמגיע ל-[gateToVersion] מיד אחרי ההכנה, עד
/// ש-[release] מושלם — כך שההבאה המוקדמת רצה בזמן שההחלה תקועה.
class _StepGateRecovery extends LibraryDbRecoveryService {
  _StepGateRecovery(this.gateToVersion);

  final int gateToVersion;
  final reached = Completer<void>();
  final release = Completer<void>();

  @override
  Future<void> beginApply({
    required String dbPath,
    required int fromVersion,
    required int toVersion,
    required String timestamp,
    bool createBackup = true,
  }) async {
    await super.beginApply(
      dbPath: dbPath,
      fromVersion: fromVersion,
      toVersion: toVersion,
      timestamp: timestamp,
      createBackup: createBackup,
    );
    if (toVersion != gateToVersion || reached.isCompleted) return;
    reached.complete();
    await release.future;
  }
}
