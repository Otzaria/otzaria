import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/models/attached_library_update_status.dart';
import 'package:otzaria/attached_libraries/models/attached_update_manifest.dart';
import 'package:otzaria/attached_libraries/repository/attached_libraries_repository.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_probe.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/attached_libraries/repository/update/attached_library_update_service.dart';
import 'package:otzaria/attached_libraries/repository/update/attached_update_artifact_builder.dart';
import 'package:otzaria/attached_libraries/repository/update/attached_update_artifact_planner.dart';
import 'package:otzaria/attached_libraries/repository/update/attached_update_downloader.dart';
import 'package:otzaria/attached_libraries/repository/update/attached_update_fetcher.dart';
import 'package:otzaria/attached_libraries/repository/update/attached_update_host_policy.dart';
import 'package:otzaria/attached_libraries/repository/update/attached_update_file_swap.dart';
import 'package:otzaria/attached_libraries/repository/update/attached_update_signature.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/download_network_policy.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/plugins/services/plugin_settings_access_policy.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/utils/file/disk_free_space.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart'
    show withFileOperationLock;
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../../helpers/seforim_fixture_db.dart';
import '../../test_helpers/memory_cache_provider.dart';

const _url = 'https://updates.example.org/lib/manifest.json';

class _FakeFetcher extends AttachedUpdateFetcher {
  Uint8List manifest = Uint8List(0);
  Uint8List signature = Uint8List(0);
  int calls = 0;
  Object? failure;
  Future<void>? waitForManifest;

  @override
  Future<({Uint8List manifest, Uint8List signature})> fetchSignedManifest(
    String manifestUrl, {
    AttachedUpdateCancelToken? cancel,
  }) async {
    calls++;
    await waitForManifest;
    if (failure != null) throw failure!;
    return (manifest: manifest, signature: signature);
  }
}

class _PausedPlanner extends AttachedUpdateArtifactPlanner {
  final started = Completer<void>();
  final release = Completer<void>();

  @override
  Future<AttachedUpdatePlan> plan(
    AttachedUpdateManifest manifest, {
    required String installedPath,
    required int installedDbVersion,
  }) async {
    started.complete();
    await release.future;
    return AttachedUpdatePlan(manifest.full);
  }
}

/// Copies a prepared database to the output instead of downloading.
class _FakeDownloader extends AttachedUpdateDownloader {
  String? source;
  int calls = 0;
  Completer<void>? hold;
  final started = Completer<void>();
  final artifacts = <AttachedUpdateArtifact>[];
  final basePaths = <String?>[];
  bool failDelta = false;
  Object? fullFailure;
  void Function()? onDeltaFailure;
  bool ignoreCancel = false;
  bool delayCancel = false;
  AttachedUpdateProgress? reportProgress;
  Object deltaFailure = const AttachedUpdateArtifactMismatch(
    'patch does not apply',
  );

  @override
  Future<void> download(
    AttachedUpdateArtifact artifact, {
    required String combinedPath,
    required String outputPath,
    String? basePath,
    AttachedUpdateProgress? onProgress,
    AttachedUpdateProgress? onExtractionProgress,
    AttachedUpdateCancelToken? cancel,
    void Function()? onWaitingForWifi,
    AttachedUpdateInput input = AttachedUpdateInput.networkAllowed,
  }) async {
    calls++;
    artifacts.add(artifact);
    basePaths.add(basePath);
    if (artifact.compression != AttachedUpdateCompression.zstdPatch &&
        fullFailure != null) {
      throw fullFailure!;
    }
    if (artifact.compression == AttachedUpdateCompression.zstdPatch &&
        failDelta) {
      await File(combinedPath).writeAsBytes([9, 9, 9]);
      onDeltaFailure?.call();
      throw deltaFailure;
    }
    reportProgress = onProgress;
    onProgress?.call(1, 2);
    final gate = hold;
    if (gate != null) {
      await File(combinedPath).writeAsBytes([1, 2, 3]);
      started.complete();
      cancel?.onCancel(() {
        if (gate.isCompleted || delayCancel) return;
        // ignoreCancel mimics the delta apply, which runs to the end once
        // it started and hands back a finished staged file.
        if (ignoreCancel) {
          gate.complete();
        } else {
          gate.completeError(const AttachedUpdateCancelled());
        }
      });
      await gate.future;
    }
    await File(source!).copy(outputPath);
  }
}

/// The real fetcher, with the published part URLs served from loopback.
class _LoopbackPartsFetcher extends AttachedUpdateFetcher {
  _LoopbackPartsFetcher(this.port)
    : super(policy: AttachedUpdateHostPolicy.allowLoopbackForTesting({port}));

  final int port;

  @override
  Future<void> downloadParts(
    List<AttachedUpdatePart> parts,
    String targetPath, {
    void Function(int received, int total)? onProgress,
    AttachedUpdateCancelToken? cancel,
    AttachedUpdateInput input = AttachedUpdateInput.networkAllowed,
  }) => super.downloadParts(
    [
      for (final part in parts)
        AttachedUpdatePart(
          url:
              'http://127.0.0.1:$port/${Uri.parse(part.url).pathSegments.last}',
          size: part.size,
          sha256: part.sha256,
        ),
    ],
    targetPath,
    onProgress: onProgress,
    cancel: cancel,
    input: input,
  );
}

/// Another program holds the database for the first [locks] swaps.
class _LockedSwap extends AttachedUpdateFileSwap {
  _LockedSwap(this.locks) : super(lockRetries: 1);

  int locks;

  @override
  Future<void> swapIn(String target, String staged) async {
    if (locks-- > 0) throw AttachedUpdateFileLocked(target);
    return super.swapIn(target, staged);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late AttachedLibraryRegistry registry;
  late AttachedLibrariesRepository repository;
  late _FakeFetcher fetcher;
  late _FakeDownloader downloader;
  late String privateKey;
  late String publicKey;
  var counter = 0;
  var freeBytes = 1 << 40;
  var offline = false;
  var enabled = true;
  var due = true;
  var recorded = 0;

  AttachedLibraryUpdateService service({
    AttachedUpdateArtifactPlanner planner =
        const AttachedUpdateArtifactPlanner(),
    AttachedUpdateDownloader? realDownloader,
    AttachedUpdateFileSwap swap = const AttachedUpdateFileSwap(lockRetries: 1),
  }) => AttachedLibraryUpdateService(
    repository: repository,
    planner: planner,
    fetcher: fetcher,
    downloader: realDownloader ?? downloader,
    probe: (path) async => AttachedLibraryProbe.probeSync(path),
    swap: swap,
    diskSpace: (_) async => DiskSpaceInfo(volumeId: 'V', freeBytes: freeBytes),
    workDirectory: () async => p.join(temp.path, 'work'),
    isOfflineMode: () => offline,
    areUpdatesEnabled: () => enabled,
    isAutoCheckDue: () => due,
    recordCheck: () async => recorded++,
  );

  /// A fixture database; [meta] overrides schema_meta rows.
  String database({
    String version = '1',
    String libraryId = 'my-lib',
    String? key,
    String? dir,
  }) {
    final folder = Directory(dir ?? p.join(temp.path, 'db${counter++}'))
      ..createSync(recursive: true);
    final created = SeforimFixtureDb.create(
      Directory(p.join(temp.path, 'raw${counter++}'))..createSync(),
      SeforimFixtureVariant.full,
    );
    final path = p.join(folder.path, 'lib.db');
    File(created).copySync(path);
    final db = sqlite3.sqlite3.open(path);
    final meta = {
      'library_id': libraryId,
      'db_version': version,
      'update_manifest_url': _url,
      'update_public_key': key ?? publicKey,
    };
    for (final entry in meta.entries) {
      db.execute('DELETE FROM schema_meta WHERE key = ?', [entry.key]);
      db.execute('INSERT INTO schema_meta VALUES (?, ?)', [
        entry.key,
        entry.value,
      ]);
    }
    db.close();
    return path;
  }

  void publish(String newDb, {int version = 2, String signWith = ''}) {
    final bytes = File(newDb).readAsBytesSync();
    final manifest = AttachedUpdateManifest(
      libraryId: 'my-lib',
      dbVersion: version,
      releaseNotes: 'notes',
      full: AttachedUpdateArtifact(
        compression: AttachedUpdateCompression.none,
        size: bytes.length,
        sha256: sha256.convert(bytes).toString(),
        parts: [
          AttachedUpdatePart(
            url: 'https://updates.example.org/lib/part1',
            size: bytes.length,
            sha256: sha256.convert(bytes).toString(),
          ),
        ],
      ),
    );
    fetcher.manifest = Uint8List.fromList(
      utf8.encode(jsonEncode(manifest.toJson())),
    );
    fetcher.signature = Uint8List.fromList(
      ascii.encode(
        AttachedUpdateSignature.sign(
          fetcher.manifest,
          signWith.isEmpty ? privateKey : signWith,
        ),
      ),
    );
    downloader.source = newDb;
  }

  Future<AttachedLibrary> attach(
    String path, {
    AttachedLibraryMode? mode,
  }) async {
    final result = await repository.importFile(path, mode: mode);
    expect(result.isOk, isTrue, reason: '${result.problem}');
    return result.library!;
  }

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    temp = await Directory.systemTemp.createTemp('otzaria_attached_upd');
    registry = AttachedLibraryRegistry(idleTimeout: null);
    repository = AttachedLibrariesRepository(
      registry: registry,
      probe: (path) async => AttachedLibraryProbe.probeSync(path),
      copyDirectory: () async => p.join(temp.path, 'copies'),
      copyByDefault: false,
    );
    fetcher = _FakeFetcher();
    downloader = _FakeDownloader();
    privateKey = AttachedUpdateSignature.generatePrivateKey();
    publicKey = AttachedUpdateSignature.publicKeyOf(privateKey);
    freeBytes = 1 << 40;
    offline = false;
    enabled = true;
    due = true;
    recorded = 0;
  });

  tearDown(() async {
    await registry.closeAll();
    try {
      await temp.delete(recursive: true);
    } catch (_) {}
  });

  group('scheduled check', () {
    Future<AttachedLibraryUpdateService> runWith({
      bool off = false,
      bool on = true,
      bool isDue = true,
    }) async {
      await attach(database());
      publish(database(version: '2'));
      offline = off;
      enabled = on;
      due = isDue;
      final svc = service();
      await svc.runScheduledCheck();
      return svc;
    }

    test('offline mode ⇒ no network', () async {
      await runWith(off: true);
      expect(fetcher.calls, 0);
    });

    test('updates disabled ⇒ no network', () async {
      await runWith(on: false);
      expect(fetcher.calls, 0);
    });

    test('not due by cadence ⇒ no network', () async {
      await runWith(isDue: false);
      expect(fetcher.calls, 0);
      expect(recorded, 0);
    });

    test('enabled and due ⇒ offer found and the check recorded', () async {
      final svc = await runWith();
      expect(fetcher.calls, 1);
      expect(recorded, 1);
      final status = svc.statusOf(repository.libraries.single);
      expect(status, isA<AttachedUpdateAvailable>());
    });

    test('a database with a changed source is never contacted', () async {
      final path = database();
      await attach(path);
      final db = sqlite3.sqlite3.open(path);
      db.execute(
        "UPDATE schema_meta SET value = 'https://other.example.net/m.json' "
        "WHERE key = 'update_manifest_url'",
      );
      db.close();
      File(
        path,
      ).setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1)));
      await repository.rescan();
      expect(repository.libraries.single.updateSourceMismatch, isTrue);
      await service().runScheduledCheck();
      expect(fetcher.calls, 0);
    });
  });

  group('manual check', () {
    test(
      'newer signed version ⇒ available, persisted for next session',
      () async {
        final library = await attach(database());
        publish(database(version: '2'));
        final svc = service();
        final status = await svc.check(library);
        expect(status, isA<AttachedUpdateAvailable>());
        expect(status.offer!.dbVersion, 2);
        expect(status.offer!.domain, 'updates.example.org');
        expect(status.offer!.releaseNotes, 'notes');

        final next = service();
        await next.restorePending();
        expect(next.statusForMetadata(library), isA<AttachedUpdateAvailable>());
      },
    );

    test('same version ⇒ up to date', () async {
      final library = await attach(database());
      publish(database(), version: 1);
      expect(await service().check(library), isA<AttachedUpdateUpToDate>());
    });

    test('מצב בדיקה אינו משויך למסד שהחליף את הקובץ באותו נתיב', () async {
      final path = database();
      final original = await attach(path);
      publish(database(), version: 1);
      final svc = service();
      expect(await svc.check(original), isA<AttachedUpdateUpToDate>());
      File(database(version: '2')).copySync(path);
      File(path)
          .setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1)));
      await repository.rescan();
      final replacement = repository.libraries.single;
      expect(replacement.fingerprint?.dbVersion, '2');
      expect(svc.statusForMetadata(replacement), isA<AttachedUpdateIdle>());
    });

    test('בדיקה ממתינה אינה מפרסמת הצעה למסד שהוחלף', () async {
      final path = database();
      final original = await attach(path);
      publish(database(version: '2'));
      final svc = service();
      final gate = Completer<void>();
      fetcher.waitForManifest = gate.future;
      final checking = svc.check(original);
      expect(svc.statusOf(original), isA<AttachedUpdateChecking>());
      await repository.remove(original);
      final replacement = await attach(path);
      expect(replacement.addedAt, isNot(original.addedAt));
      gate.complete();
      expect(await checking, isA<AttachedUpdateIdle>());
      expect(svc.statusForMetadata(replacement), isA<AttachedUpdateIdle>());
      final next = service();
      await next.restorePending();
      expect(next.statusOf(replacement), isA<AttachedUpdateIdle>());
    });

    test('שחזור הצעה ממתין אינו מפרסם אותה למסד שצורף מחדש', () async {
      final path = database();
      final original = await attach(path);
      publish(database(version: '2'));
      expect(await service().check(original), isA<AttachedUpdateAvailable>());

      final planner = _PausedPlanner();
      final next = service(planner: planner);
      final restoring = next.restorePending();
      await planner.started.future;
      await repository.remove(original);
      final replacement = await attach(path);
      planner.release.complete();
      await restoring;
      expect(next.statusOf(replacement), isA<AttachedUpdateIdle>());
    });

    test('signed by another key ⇒ rejected', () async {
      final library = await attach(database());
      publish(
        database(version: '2'),
        signWith: AttachedUpdateSignature.generatePrivateKey(),
      );
      final status = await service().check(library);
      expect(
        status,
        const AttachedUpdateFailed(AttachedUpdateError.badSignature),
      );
    });

    test('offline ⇒ refused without network', () async {
      final library = await attach(database());
      offline = true;
      expect(
        await service().check(library),
        const AttachedUpdateFailed(AttachedUpdateError.offline),
      );
      expect(fetcher.calls, 0);
    });
  });

  test('a missing manifest remains a network failure', () async {
    final library = await attach(database());
    fetcher.failure = const AttachedUpdateHttpException(HttpStatus.notFound);
    expect(
      await service().check(library),
      const AttachedUpdateFailed(AttachedUpdateError.network),
    );
    expect(downloader.calls, 0);
  });

  test('a rejected host is written to errors.txt (issue #4932)', () async {
    AppPaths.debugOverrideDataRootPath(temp.path);
    addTearDown(() => AppPaths.debugOverrideDataRootPath(null));
    final library = await attach(database());
    fetcher.failure = const AttachedUpdateHostRejected('local host name');
    expect(
      await service().check(library),
      const AttachedUpdateFailed(AttachedUpdateError.hostRejected),
    );
    await ErrorLogFile.flushPending(timeout: const Duration(seconds: 30));

    final log = ErrorLogFile.resolveFile().readAsStringSync();
    expect(log, contains('[AttachedUpdates] check ${library.slug}'));
    expect(log, contains('updates.example.org'));
    expect(log, contains('local host name'));
  });

  group('install', () {
    Future<(AttachedLibraryUpdateService, AttachedLibrary)> offered(
      String newDb, {
      AttachedLibraryMode mode = AttachedLibraryMode.link,
      int version = 2,
    }) async {
      final library = await attach(database(), mode: mode);
      publish(newDb, version: version);
      final svc = service();
      expect(await svc.check(library), isA<AttachedUpdateAvailable>());
      return (svc, library);
    }

    void expectNoLeftovers(String target) {
      expect(
        File(AttachedUpdateFileSwap.backupPathFor(target)).existsSync(),
        isFalse,
      );
      expect(
        File(AttachedUpdateFileSwap.stagedPathFor(target)).existsSync(),
        isFalse,
      );
    }

    test('link mode: replaced in place and refreshed', () async {
      final (svc, library) = await offered(database(version: '2'));
      final changed = repository.changes.first;
      await svc.install(library);
      expect(svc.statusOf(library), const AttachedUpdateInstalled(2));
      expect(
        svc.statusForMetadata(repository.libraries.single),
        const AttachedUpdateInstalled(2),
      );
      final updated = repository.libraries.single;
      expect(updated.path, library.path);
      expect(updated.fingerprint!.dbVersion, '2');
      expect(await changed, contains(library.slug));
      expectNoLeftovers(library.path);
      expect(
        AttachedLibraryProbe.probeSync(library.path).fingerprint!.dbVersion,
        '2',
      );
    });

    test('copy mode: replaced inside the managed folder', () async {
      final (svc, library) = await offered(
        database(version: '2'),
        mode: AttachedLibraryMode.copy,
      );
      expect(p.isWithin(p.join(temp.path, 'copies'), library.path), isTrue);
      await svc.install(library);
      expect(svc.statusOf(library), const AttachedUpdateInstalled(2));
      expect(repository.libraries.single.fingerprint!.dbVersion, '2');
      expectNoLeftovers(library.path);
    });

    test('an open handle is released before the swap', () async {
      final (svc, library) = await offered(database(version: '2'));
      expect(await registry.repositoryFor(library.slug), isNotNull);
      expect(registry.isOpen(library.slug), isTrue);
      await svc.install(library);
      expect(svc.statusOf(library), const AttachedUpdateInstalled(2));
    });

    Future<void> expectRejected(String newDb, {int version = 2}) async {
      final (svc, library) = await offered(newDb, version: version);
      final before = File(library.path).readAsBytesSync();
      await svc.install(library);
      final status = svc.statusOf(library);
      expect(status, isA<AttachedUpdateFailed>());
      expect(
        (status as AttachedUpdateFailed).error,
        AttachedUpdateError.verifyFailed,
      );
      expect(status.offer, isNotNull);
      expect(File(library.path).readAsBytesSync(), before);
      expect(repository.libraries.single.fingerprint!.dbVersion, '1');
      expectNoLeftovers(library.path);
    }

    test('the version on disk, not the cached one, blocks a replay', () async {
      final (svc, library) = await offered(database(version: '2'));
      final db = sqlite3.sqlite3.open(library.path);
      db.execute("UPDATE schema_meta SET value = '3' WHERE key = 'db_version'");
      db.close();
      await svc.install(library);
      // Not an error: the stale offer is dropped and nothing is shown.
      expect(svc.statusOf(library), isA<AttachedUpdateIdle>());
      final next = service();
      await next.restorePending();
      expect(next.statusOf(library), isA<AttachedUpdateIdle>());
      expect(
        AttachedLibraryProbe.probeSync(library.path).fingerprint!.dbVersion,
        '3',
      );
    });

    test('a moved manifest URL is re-pinned, not flagged', () async {
      final newDb = database(version: '2');
      final db = sqlite3.sqlite3.open(newDb);
      db.execute(
        "UPDATE schema_meta SET value = 'https://moved.example.org/m.json' "
        "WHERE key = 'update_manifest_url'",
      );
      db.close();
      final (svc, library) = await offered(newDb);
      await svc.install(library);
      expect(svc.statusOf(library), const AttachedUpdateInstalled(2));
      final updated = repository.libraries.single;
      expect(
        updated.updateSource!.manifestUrl,
        'https://moved.example.org/m.json',
      );
      expect(updated.updateSourceMismatch, isFalse);
      expect(AttachedLibraryUpdateService.isEligible(updated), isTrue);
    });

    test('corrupt new file ⇒ old file kept', () async {
      final junk = p.join(temp.path, 'junk.db');
      File(junk).writeAsBytesSync(List.filled(4096, 7));
      await expectRejected(junk);
    });

    test('new file with another key ⇒ old file kept', () async {
      final otherKey = AttachedUpdateSignature.publicKeyOf(
        AttachedUpdateSignature.generatePrivateKey(),
      );
      await expectRejected(database(version: '2', key: otherKey));
    });

    test('new file with another library_id ⇒ old file kept', () async {
      await expectRejected(database(version: '2', libraryId: 'other-lib'));
    });

    test(
      'new file at another version than the manifest ⇒ old file kept',
      () async {
        await expectRejected(database(version: '3'));
      },
    );

    test('not enough disk space ⇒ nothing downloaded', () async {
      final (svc, library) = await offered(database(version: '2'));
      freeBytes = 1024;
      await svc.install(library);
      final status = svc.statusOf(library) as AttachedUpdateFailed;
      expect(status.error, AttachedUpdateError.noSpace);
      expect(status.requiredBytes, greaterThan(1024));
      expect(downloader.calls, 0);
      expectNoLeftovers(library.path);
    });

    test(
      'Android: shared storage and /data are one volume (issue #2821)',
      () async {
        const size = 1000;
        const free = AttachedLibraryUpdateService.spaceMargin + size * 3 ~/ 2;
        // df מדווח שמות שונים לאותה מחיצה; כל צורך לבד נכנס, הסכום לא.
        final svc = AttachedLibraryUpdateService(
          isAndroid: true,
          diskSpace: (path) async => DiskSpaceInfo(
            volumeId: path.startsWith('/data/')
                ? '/dev/block/dm-47'
                : '/dev/fuse',
            freeBytes: free,
          ),
        );
        await expectLater(
          svc.ensureSpace(
            const AttachedUpdateArtifact(
              compression: AttachedUpdateCompression.zstd,
              size: size,
              sha256: '',
              parts: [AttachedUpdatePart(url: '', size: size, sha256: '')],
            ),
            staged: '/storage/emulated/0/ספרים/lib.db.update',
            combined: '/data/user/0/org.otzaria/app_flutter/.updates/lib.zst',
          ),
          throwsA(
            predicate<Object>(
              (e) =>
                  AttachedLibraryUpdateService.errorOf(e) ==
                  AttachedUpdateError.noSpace,
            ),
          ),
        );
      },
    );

    test('missing file (drive gone) ⇒ clear error', () async {
      final (svc, library) = await offered(database(version: '2'));
      File(library.path).deleteSync();
      await svc.install(library);
      expect(
        (svc.statusOf(library) as AttachedUpdateFailed).error,
        AttachedUpdateError.fileMissing,
      );
    });

    test('התקנה שבוטלה אינה דורסת את ההצעה של מסד שצורף מחדש', () async {
      final (svc, library) = await offered(database(version: '2'));
      downloader.hold = Completer<void>();
      downloader.delayCancel = true;
      final running = svc.install(library);
      await downloader.started.future;
      await repository.remove(library);
      await svc.forget(library);
      final replacement = await attach(library.path);
      publish(database(), version: 1);
      expect(await svc.check(replacement), isA<AttachedUpdateUpToDate>());

      downloader.reportProgress!.call(2, 2);
      final afterProgress =
          svc.statusForMetadata(replacement) is AttachedUpdateUpToDate;
      downloader.hold!.completeError(const AttachedUpdateCancelled());
      await running;
      final afterCancel =
          svc.statusForMetadata(replacement) is AttachedUpdateUpToDate;
      expect([afterProgress, afterCancel], [true, true]);
    });

    test('בקשת התקנה שהמתינה בתור אינה מתקינה במסד מצורף אחר', () async {
      final (svc, library) = await offered(database(version: '2'));
      final hold = Completer<void>();
      downloader.hold = hold;
      downloader.delayCancel = true;
      final running = svc.install(library);
      final queued = svc.install(library);
      await downloader.started.future;
      await repository.remove(library);
      await svc.forget(library);
      final replacement = await attach(library.path);
      publish(database(version: '3'), version: 3);
      expect((await svc.check(replacement)).offer?.dbVersion, 3);

      downloader.hold = null;
      hold.completeError(const AttachedUpdateCancelled());
      await running;
      await queued;
      expect(downloader.calls, 1);
      expect(repository.libraries.single.fingerprint?.dbVersion, '1');
      expect(svc.statusForMetadata(replacement).offer?.dbVersion, 3);
    });

    test('cancel mid-download ⇒ offer kept, temp files removed', () async {
      final (svc, library) = await offered(database(version: '2'));
      downloader.hold = Completer<void>();
      final running = svc.install(library);
      await downloader.started.future;
      expect(svc.statusOf(library), isA<AttachedUpdateInProgress>());
      svc.cancel(library);
      await running;
      downloader.reportProgress!.call(2, 2);
      expect(svc.statusOf(library), isA<AttachedUpdateAvailable>());
      expectNoLeftovers(library.path);
      final work = Directory(p.join(temp.path, 'work'));
      expect(
        work.existsSync() ? work.listSync() : const <FileSystemEntity>[],
        isEmpty,
      );
      expect(repository.libraries.single.fingerprint!.dbVersion, '1');
    });

    // #6740: הנעילה מתגלה רק אחרי שההורדה הושלמה ואומתה; ניסיון חוזר אחרי
    // שהתוכנה האחרת נסגרה משתמש בהורדה ששמורה ולא מוריד הכול מחדש.
    test(
      'full-only retry after restart installs while WiFi is unavailable',
      () async {
        final newDb = database(version: '2');
        final library = await attach(database());
        publish(newDb);
        var requests = 0;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        server.listen((request) async {
          requests++;
          final bytes = File(newDb).readAsBytesSync();
          request.response.contentLength = bytes.length;
          request.response.add(bytes);
          await request.response.close();
        });
        final realDownloader = AttachedUpdateDownloader(
          fetcher: _LoopbackPartsFetcher(server.port),
          certificates: () async => const [],
        );
        final svc = service(
          realDownloader: realDownloader,
          swap: _LockedSwap(1),
        );
        expect(await svc.check(library), isA<AttachedUpdateAvailable>());

        await svc.install(library);
        expect(
          svc.statusOf(library),
          isA<AttachedUpdateFailed>().having(
            (s) => s.error,
            'error',
            AttachedUpdateError.fileLocked,
          ),
        );
        expect(requests, 1);

        await server.close(force: true);
        final savedPolicy = DownloadNetworkPolicy.instance;
        final wifiOnly = DownloadNetworkPolicy(
          isAndroid: true,
          wifiOnlyReader: () => true,
          wifiChanges: () => Stream<bool>.value(false),
        );
        DownloadNetworkPolicy.instance = wifiOnly;
        addTearDown(() async {
          DownloadNetworkPolicy.instance = savedPolicy;
          await wifiOnly.dispose();
        });
        expect(wifiOnly.status, DownloadNetworkStatus.waitingForWifi);
        final restarted = service(realDownloader: realDownloader);
        await restarted.restorePending();
        final retry = restarted.install(library);
        try {
          await retry.timeout(const Duration(seconds: 3));
        } finally {
          restarted.cancel(library);
          await retry;
        }
        expect(restarted.statusOf(library), const AttachedUpdateInstalled(2));
        expect(repository.libraries.single.fingerprint!.dbVersion, '2');
        expect(requests, 1);
        expect(
          File(
            AttachedUpdateFileSwap.localDownloadPathFor(library.path),
          ).existsSync(),
          isFalse,
        );
        expectNoLeftovers(library.path);
      },
    );
  });

  group('swap and crash recovery', () {
    test('rejected after the swap ⇒ backup restored', () async {
      final library = await attach(database());
      final before = File(library.path).readAsBytesSync();
      final staged = AttachedUpdateFileSwap.stagedPathFor(library.path);
      File(database(version: '2')).copySync(staged);
      await expectLater(
        repository.installUpdate(library, staged, accept: (_) => false),
        throwsA(isA<AttachedUpdateVerificationFailed>()),
      );
      expect(File(library.path).readAsBytesSync(), before);
      expect(
        File(AttachedUpdateFileSwap.backupPathFor(library.path)).existsSync(),
        isFalse,
      );
    });

    test('crash after the swap ⇒ old file restored on next start', () async {
      final library = await attach(database());
      final before = File(library.path).readAsBytesSync();
      final backup = AttachedUpdateFileSwap.backupPathFor(library.path);
      File(library.path).renameSync(backup);
      File(database(version: '2')).copySync(library.path);
      File('${library.path}-wal').writeAsBytesSync([1]);
      File(
        AttachedUpdateFileSwap.stagedPathFor(library.path),
      ).writeAsBytesSync([1]);

      await repository.recoverInterruptedUpdates();
      expect(File(library.path).readAsBytesSync(), before);
      expect(File(backup).existsSync(), isFalse);
      expect(File('${library.path}-wal').existsSync(), isFalse);
      expect(
        File(AttachedUpdateFileSwap.stagedPathFor(library.path)).existsSync(),
        isFalse,
      );
    });

    test('crash between the two renames ⇒ backup moved back', () async {
      final library = await attach(database());
      final before = File(library.path).readAsBytesSync();
      File(
        library.path,
      ).renameSync(AttachedUpdateFileSwap.backupPathFor(library.path));
      await repository.recoverInterruptedUpdates();
      expect(File(library.path).readAsBytesSync(), before);
    });

    test(
      'crash before the side files moved ⇒ they stay with the old file',
      () async {
        final library = await attach(database());
        File(
          library.path,
        ).renameSync(AttachedUpdateFileSwap.backupPathFor(library.path));
        File('${library.path}-wal').writeAsBytesSync([9]);
        await repository.recoverInterruptedUpdates();
        expect(File('${library.path}-wal').readAsBytesSync(), [9]);
      },
    );

    test('side files of the old database move with the backup', () async {
      final library = await attach(database());
      File('${library.path}-wal').writeAsBytesSync([9]);
      final staged = AttachedUpdateFileSwap.stagedPathFor(library.path);
      File(database(version: '2')).copySync(staged);
      await const AttachedUpdateFileSwap().swapIn(library.path, staged);
      expect(File('${library.path}-wal').existsSync(), isFalse);
      expect(
        File(
          '${AttachedUpdateFileSwap.backupPathFor(library.path)}-wal',
        ).existsSync(),
        isTrue,
      );
    });
  });

  test('OS error codes are read by the platform that raised them', () {
    AttachedUpdateError of(int code) => AttachedLibraryUpdateService.errorOf(
      FileSystemException('x', 'p', OSError('', code)),
    );
    // 21: ERROR_NOT_READY on Windows, EISDIR elsewhere.
    expect(
      of(21),
      Platform.isWindows
          ? AttachedUpdateError.fileMissing
          : AttachedUpdateError.unknown,
    );
    expect(
      of(28),
      Platform.isWindows
          ? AttachedUpdateError.unknown
          : AttachedUpdateError.noSpace,
    );
  });

  test('pending offers are hidden from plugins', () {
    expect(
      PluginSettingsAccessPolicy.isBlocked(
        SettingsRepository.keyAttachedLibraryPendingUpdates,
      ),
      isTrue,
    );
  });

  group('delta artifact', () {
    /// מניפסט עם תיקון דלתא מהקובץ המותקן ל-[newDb].
    void publishWithDelta(
      String newDb,
      String installedPath, {
      int deltaDownloadSize = 1,
    }) {
      final bytes = File(newDb).readAsBytesSync();
      final digest = sha256.convert(bytes).toString();
      final installedSha = sha256
          .convert(File(installedPath).readAsBytesSync())
          .toString();
      final manifest = AttachedUpdateManifest(
        libraryId: 'my-lib',
        dbVersion: 2,
        full: AttachedUpdateArtifact(
          compression: AttachedUpdateCompression.none,
          size: bytes.length,
          sha256: digest,
          parts: [
            AttachedUpdatePart(
              url: 'https://updates.example.org/lib/full',
              size: bytes.length,
              sha256: digest,
            ),
          ],
        ),
        deltas: [
          AttachedUpdateDelta(
            fromDbVersion: 1,
            fromSha256: installedSha,
            artifact: AttachedUpdateArtifact(
              compression: AttachedUpdateCompression.zstdPatch,
              size: bytes.length,
              sha256: digest,
              parts: [
                AttachedUpdatePart(
                  url: 'https://updates.example.org/lib/patch',
                  size: deltaDownloadSize,
                  sha256: digest,
                ),
              ],
            ),
          ),
        ],
      );
      fetcher.manifest = Uint8List.fromList(
        utf8.encode(jsonEncode(manifest.toJson())),
      );
      fetcher.signature = Uint8List.fromList(
        ascii.encode(
          AttachedUpdateSignature.sign(fetcher.manifest, privateKey),
        ),
      );
      downloader.source = newDb;
    }

    Future<(AttachedLibraryUpdateService, AttachedLibrary)> offered({
      int deltaDownloadSize = 1,
    }) async {
      final library = await attach(database(), mode: AttachedLibraryMode.link);
      publishWithDelta(
        database(version: '2'),
        library.path,
        deltaDownloadSize: deltaDownloadSize,
      );
      final svc = service();
      final status = await svc.check(library);
      expect(status, isA<AttachedUpdateAvailable>());
      return (svc, library);
    }

    test('a kept download of another version is pruned (#6740)', () async {
      final (svc, library) = await offered();
      final work = Directory(p.join(temp.path, 'work'))
        ..createSync(recursive: true);
      final stale = File(p.join(work.path, '${library.slug}-5.download'))
        ..writeAsBytesSync([1]);
      final other = File(p.join(work.path, 'other-5.download'))
        ..writeAsBytesSync([1]);
      await svc.install(library);
      expect(svc.statusOf(library), const AttachedUpdateInstalled(2));
      expect(stale.existsSync(), isFalse);
      expect(other.existsSync(), isTrue);
    });

    test('pruning skips an older download that another window uses', () async {
      final (svc, library) = await offered();
      final work = Directory(p.join(temp.path, 'work'))..createSync();
      final stale = File(p.join(work.path, '${library.slug}-5.download'))
        ..writeAsBytesSync([1]);
      await withFileOperationLock(stale.path, () async {
        await svc.install(library);
        expect(svc.statusOf(library), const AttachedUpdateInstalled(2));
        expect(stale.readAsBytesSync(), [1]);
      });
    });

    test('removing a duplicate keeps the active copy’s download', () async {
      final (svc, library) = await offered();
      final duplicatePath = database();
      await repository.addFolder(p.dirname(duplicatePath));
      final duplicate = repository.libraries.singleWhere(
        (l) => l.path == duplicatePath,
      );
      expect(duplicate.status, AttachedLibraryStatus.duplicateSlug);
      final gate = downloader.hold = Completer<void>();
      final installing = svc.install(library);
      await downloader.started.future;
      final partial = File(
        p.join(temp.path, 'work', '${library.slug}-2-from1.download'),
      );
      try {
        await repository.remove(duplicate);
        await svc.forget(duplicate);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(partial.readAsBytesSync(), [1, 2, 3]);
      } finally {
        gate.complete();
        await installing;
      }
    });

    test(
      'the smaller delta is downloaded against the installed file',
      () async {
        final (svc, library) = await offered();
        expect(svc.statusOf(library).offer!.downloadSize, 1);
        await svc.install(library);
        expect(svc.statusOf(library), const AttachedUpdateInstalled(2));
        expect(downloader.calls, 1);
        expect(
          downloader.artifacts.single.compression,
          AttachedUpdateCompression.zstdPatch,
        );
        expect(downloader.basePaths.single, library.path);
      },
    );

    test('a delta that is not smaller is not offered', () async {
      final (svc, library) = await offered(deltaDownloadSize: 1 << 20);
      expect(
        svc.statusOf(library).offer!.downloadSize,
        File(library.path).lengthSync(),
      );
      await svc.install(library);
      expect(
        downloader.artifacts.single.compression,
        AttachedUpdateCompression.none,
      );
    });

    test('a failed delta falls back to the full artifact', () async {
      final (svc, library) = await offered();
      downloader.failDelta = true;
      await svc.install(library);
      expect(svc.statusOf(library), const AttachedUpdateInstalled(2));
      expect(downloader.calls, 2);
      expect(
        downloader.artifacts.last.compression,
        AttachedUpdateCompression.none,
      );
      expect(downloader.basePaths.last, isNull);
      expect(
        Directory(p.join(temp.path, 'work')).existsSync()
            ? Directory(p.join(temp.path, 'work')).listSync()
            : const [],
        isEmpty,
      );
    });

    test(
      'a restored offer reuses the locked full fallback without network',
      () async {
        final library = await attach(database());
        final newDb = database(version: '2');
        publishWithDelta(newDb, library.path);
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final requests = <String>[];
        server.listen((request) async {
          requests.add(request.uri.path);
          if (request.uri.path == '/patch') {
            request.response.statusCode = requests.length == 1
                ? HttpStatus.notFound
                : HttpStatus.serviceUnavailable;
          } else {
            final bytes = File(newDb).readAsBytesSync();
            request.response.contentLength = bytes.length;
            request.response.add(bytes);
          }
          await request.response.close();
        });
        final realDownloader = AttachedUpdateDownloader(
          fetcher: _LoopbackPartsFetcher(server.port),
          certificates: () async => const [],
        );
        final svc = service(
          realDownloader: realDownloader,
          swap: _LockedSwap(1),
        );
        expect(await svc.check(library), isA<AttachedUpdateAvailable>());
        await svc.install(library);
        expect(
          svc.statusOf(library),
          isA<AttachedUpdateFailed>().having(
            (s) => s.error,
            'error',
            AttachedUpdateError.fileLocked,
          ),
        );
        expect(requests, ['/patch', '/full']);
        await server.close(force: true);
        final restarted = service(realDownloader: realDownloader);
        await restarted.restorePending();
        await restarted.install(library);
        expect(restarted.statusOf(library), const AttachedUpdateInstalled(2));
        expect(requests, ['/patch', '/full']);
      },
    );

    test(
      'removing an unupdated linked library preserves its neighbor',
      () async {
        final library = await attach(
          database(),
          mode: AttachedLibraryMode.link,
        );
        final neighbor = File(
          AttachedUpdateFileSwap.localDownloadPathFor(library.path),
        )..writeAsStringSync('user file');
        await repository.remove(library);
        await service().forget(library);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(neighbor.readAsStringSync(), 'user file');
      },
    );

    test('a missing delta falls back to the full artifact', () async {
      final (svc, library) = await offered();
      downloader.failDelta = true;
      downloader.deltaFailure = const AttachedUpdateHttpException(
        HttpStatus.notFound,
      );
      await svc.install(library);
      expect(svc.statusOf(library), const AttachedUpdateInstalled(2));
      expect(downloader.calls, 2);
      expect(
        downloader.artifacts.last.compression,
        AttachedUpdateCompression.none,
      );
      expect(Directory(p.join(temp.path, 'work')).listSync(), isEmpty);
    });

    for (final failure in [
      const AttachedUpdateHttpException(HttpStatus.unauthorized),
      const AttachedUpdateHttpException(HttpStatus.forbidden),
      const AttachedUpdateHttpException(HttpStatus.internalServerError),
      const AttachedUpdateHostRejected('private address'),
    ]) {
      test('delta failure $failure does not fall back to full', () async {
        final (svc, library) = await offered();
        downloader.failDelta = true;
        downloader.deltaFailure = failure;
        await svc.install(library);
        expect(
          svc.statusOf(library),
          isA<AttachedUpdateFailed>().having(
            (s) => s.error,
            'error',
            failure is AttachedUpdateHostRejected
                ? AttachedUpdateError.hostRejected
                : AttachedUpdateError.network,
          ),
        );
        expect(downloader.calls, 1);
      });
    }

    test('a missing full artifact remains a network failure', () async {
      final library = await attach(database());
      publish(database(version: '2'));
      final svc = service();
      await svc.check(library);
      downloader.fullFailure = const AttachedUpdateHttpException(
        HttpStatus.notFound,
      );
      await svc.install(library);
      expect(
        svc.statusOf(library),
        isA<AttachedUpdateFailed>().having(
          (s) => s.error,
          'error',
          AttachedUpdateError.network,
        ),
      );
      expect(downloader.calls, 1);
      expect(
        downloader.artifacts.single.compression,
        AttachedUpdateCompression.none,
      );
    });

    test('cancellation takes precedence over a missing delta', () async {
      final (svc, library) = await offered();
      downloader.failDelta = true;
      downloader.deltaFailure = const AttachedUpdateHttpException(
        HttpStatus.notFound,
      );
      downloader.onDeltaFailure = () => svc.cancel(library);
      await svc.install(library);
      expect(downloader.calls, 1);
      expect(
        downloader.artifacts.single.compression,
        AttachedUpdateCompression.zstdPatch,
      );
      expect(repository.libraries.single.fingerprint!.dbVersion, '1');
      expect(
        File(AttachedUpdateFileSwap.stagedPathFor(library.path)).existsSync(),
        isFalse,
      );
    });

    test('a network failure is reported once, and keeps the partial', () async {
      final (svc, library) = await offered();
      downloader.failDelta = true;
      downloader.deltaFailure = const AttachedUpdateNetworkException('offline');
      await svc.install(library);
      expect(
        svc.statusOf(library),
        isA<AttachedUpdateFailed>().having(
          (s) => s.error,
          'error',
          AttachedUpdateError.network,
        ),
      );
      // The full artifact is not retried in the same run, and the partial
      // download of the patch stays for a resume.
      expect(downloader.calls, 1);
      expect(Directory(p.join(temp.path, 'work')).listSync(), isNotEmpty);
    });

    test('cancel while the patch is applied leaves nothing staged', () async {
      final (svc, library) = await offered();
      downloader.hold = Completer<void>();
      downloader.ignoreCancel = true;
      final running = svc.install(library);
      await downloader.started.future;
      svc.cancel(library);
      await running;
      expect(svc.statusOf(library), isA<AttachedUpdateAvailable>());
      expect(
        File(AttachedUpdateFileSwap.stagedPathFor(library.path)).existsSync(),
        isFalse,
      );
      expect(repository.libraries.single.fingerprint!.dbVersion, '1');
    });
  });
}
