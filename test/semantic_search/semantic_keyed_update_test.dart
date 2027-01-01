import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:otzaria/library_update/mirror/library_mirror.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:otzaria/semantic_search/engine/keyed_vectors_updater.dart';
import 'package:otzaria/semantic_search/engine/semantic_engine_backend.dart';
import 'package:otzaria/semantic_search/models/semantic_availability.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/models/semantic_model_catalog.dart';
import 'package:otzaria/semantic_search/models/semantic_model_identity.dart';
import 'package:otzaria/semantic_search/models/semantic_paths.dart';
import 'package:otzaria/semantic_search/models/semantic_update_frequency.dart';
import 'package:otzaria/semantic_search/repository/semantic_catalog_store.dart';
import 'package:otzaria/semantic_search/repository/semantic_data_ownership.dart';
import 'package:otzaria/semantic_search/repository/semantic_mirror_source.dart';
import 'package:otzaria/semantic_search/repository/semantic_prepared_set.dart';
import 'package:otzaria/semantic_search/repository/semantic_search_repository.dart';
import 'package:otzaria/utils/file/disk_free_space.dart';
import 'package:otzaria_search/semantic_search.dart';
import 'package:path/path.dart' as p;

import 'semantic_test_support.dart';

final _catalogue = File('assets/semantic/catalog.json').readAsStringSync();
final _profile = SemanticModelCatalog.parse(_catalogue).preferred!;
final _checksum = _profile.identity
    .packageFor(SemanticQuantization.int8)!
    .checksum;

SemanticUpdateProgress _progress(String phase, int done, int total) =>
    SemanticUpdateProgress.fromJson({
      'state': 'running',
      'phase': phase,
      'packages_total': 1,
      'packages_done': 0,
      'bytes_total': total,
      'bytes_done': done,
    });

SemanticUpdateOutcome _outcome({
  bool updated = true,
  int? unpublished,
  String? offered,
}) => SemanticUpdateOutcome.fromJson({
  'updated': updated,
  'packages': const <Object>[],
  'downloaded_bytes': 0,
  'unpublished_version': unpublished,
  'plan': offered == null
      ? null
      : {
          'releases': [
            {'release_tag': offered, 'to': 44, 'bytes': 1},
          ],
          'bytes': 1,
          'model_bytes': 0,
          'model_label': '',
        },
});

/// המעדכן של המנוע: רושם את הבקשות, וההתקנה שלו כותבת את תיקיית הסט.
class _Updater {
  _Updater(this.backend);

  final FakeBackend backend;
  final requests = <KeyedVectorsRequest>[];
  final phases = <SemanticUpdateProgress>[];
  final sawPointer = <bool>[];
  Completer<void>? gate;
  SemanticFailure? failure;
  SemanticUpdateOutcome? answer;
  SemanticUpdateOutcome? driveAnswer;

  /// כתובת שההתקנה קוראת דרך הלקוח של הבקשה.
  Uri? reads;
  Future<void> Function(KeyedVectorsRequest request)? onRequest;

  Future<SemanticUpdateOutcome> call(KeyedVectorsRequest request) async {
    requests.add(request);
    sawPointer.add(File(p.join(request.vectorsDir, 'CURRENT')).existsSync());
    if (request.checkOnly) return answer ?? _outcome(updated: false);
    for (final progress in phases) {
      request.onProgress?.call(progress);
    }
    final pending = gate;
    if (pending != null) {
      final cancelled = Completer<void>();
      request.cancel.onCancel(cancelled.complete);
      await Future.any([pending.future, cancelled.future]);
      if (request.cancel.isCancelled) {
        throw const SemanticFailure(SemanticFailureKind.cancelled);
      }
    }
    if (reads case final url?) await request.client!.get(url);
    await onRequest?.call(request);
    if (failure case final failure?) throw failure;
    if (answer case final answer?) return answer;
    if (driveAnswer case final answer? when request.fromDrive) return answer;
    File(p.join(request.vectorsDir, 'CURRENT')).writeAsStringSync('keyed');
    final model = Directory(p.join(request.vectorsDir, 'models', _checksum))
      ..createSync(recursive: true);
    File(p.join(model.path, 'LICENSE')).writeAsStringSync('license');
    File(p.join(model.path, 'NOTICE.md')).writeAsStringSync('notice');
    backend.vectors = _installed(request.libraryVersion);
    return _outcome();
  }
}

SemanticVectorsSummary _installed(int version) => SemanticVectorsSummary(
  present: true,
  identityDigest: 'ab' * 32,
  modelFamilyId: _profile.identity.familyId,
  chunkingIdentity: _profile.identity.chunkingIdentity,
  libraryVersion: version,
  libraryReleaseTag: 'v$version-20261218123905',
  generation: version,
);

void main() {
  late Directory root;
  late FakeBackend backend;
  late FakeSettingsStore settings;
  late _Updater updater;
  late String vectors;
  String? runtime;
  var library = 44;

  SemanticSearchRepository repository() => SemanticSearchRepository(
    backend: RoutingSemanticBackend(
      keyed: backend,
      other: const UnavailableSemanticEngineBackend(),
      isKeyed: (dir) async {
        final current = File(p.join(dir, 'CURRENT'));
        return current.existsSync() && current.readAsStringSync() == 'keyed';
      },
    ),
    vectorsUpdate: updater.call,
    settings: settings,
    consent: FakeConsentStore.new,
    paths: () async => SemanticPaths(p.join(root.path, 'otzaria')),
    libraryVersion: () async => library,
    onnxRuntimePath: () => runtime,
    isPlatformSupported: () => true,
    diskSpace: (_) async =>
        const DiskSpaceInfo(volumeId: 'test', freeBytes: 1 << 40),
    catalogClient: SemanticCatalogClient(
      bundledCatalog: () async => _catalogue,
    ),
  );

  /// הסט של הגרסה הקודמת של התוכנה, והמודל שלו.
  void installSegmentSet({List<int>? graph}) {
    Directory(vectors).createSync(recursive: true);
    File(p.join(vectors, 'CURRENT')).writeAsStringSync('segments');
    File(p.join(vectors, kSemanticOwnerMarker)).createSync();
    final model = Directory(p.join(root.path, 'otzaria', _profile.folder))
      ..createSync(recursive: true);
    File(p.join(model.path, kSemanticOwnerMarker)).createSync();
    File(p.join(model.path, 'model.onnx')).writeAsBytesSync(graph ?? [1]);
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('semantic_keyed_');
    Directory(p.join(root.path, 'otzaria')).createSync();
    vectors = p.join(root.path, 'vectors');
    backend = FakeBackend();
    settings = FakeSettingsStore();
    updater = _Updater(backend);
    runtime = '/app/onnxruntime';
    library = 44;
  });
  tearDown(() => root.deleteSync(recursive: true));

  test(
    'a first download installs the set and the next search opens it',
    () async {
      updater.phases.addAll([
        _progress('index', 0, 0),
        _progress('download', 1 << 20, 3 << 30),
        _progress('download', 1 << 30, 3 << 30),
        _progress('install', 3 << 30, 3 << 30),
      ]);
      final repo = repository();
      final seen = <(SemanticAvailabilityPhase, SemanticDownloadItem?)>[];
      final watch = repo.availabilityChanges.listen(
        (a) => seen.add((a.phase, a.progress?.item)),
      );
      expect(
        (await repo.refresh()).phase,
        SemanticAvailabilityPhase.needsDownload,
      );

      await repo.enableAndDownload();
      await pumpEventQueue();
      await watch.cancel();

      expect(repo.availability.phase, SemanticAvailabilityPhase.ready);
      expect(
        seen,
        containsAllInOrder([
          (SemanticAvailabilityPhase.downloading, SemanticDownloadItem.model),
          (SemanticAvailabilityPhase.downloading, SemanticDownloadItem.vectors),
          (SemanticAvailabilityPhase.installing, SemanticDownloadItem.install),
        ]),
      );
      final request = updater.requests.single;
      expect(request.vectorsDir, vectors);
      expect(request.catalogue, _catalogue);
      expect(settings.lastVectorsUpdate, isNotNull);
      expect(await isSemanticOwnedDirectory(vectors), isTrue);
      expect(
        await repo.readModelLicense(),
        allOf(contains('license'), contains('notice')),
      );
      await repo.ensureOpen();
      expect(backend.openRequests.single.vectorsDir, vectors);
    },
  );

  group('whoever used the earlier set', () {
    test(
      'gets the new one with a library update, without being asked',
      () async {
        installSegmentSet();
        settings.dataEnabled = true;
        final repo = repository();
        expect(
          (await repo.refresh()).phase,
          SemanticAvailabilityPhase.needsDownload,
        );
        repo.scheduleVectorsUpdate();
        await repo.pendingJob;
        expect(updater.requests, hasLength(1));
        expect(repo.availability.phase, SemanticAvailabilityPhase.ready);
      },
    );

    test('waits for a click when updates are manual', () async {
      installSegmentSet();
      settings
        ..dataEnabled = true
        ..updateFrequency = SemanticUpdateFrequency.manual;
      final repo = repository();
      repo.scheduleVectorsUpdate();
      await repo.pendingJob;
      expect(updater.requests, isEmpty);
      await repo.enableAndDownload();
      expect(updater.requests, hasLength(1));
    });

    test('keeps the old files until the new set opened', () async {
      installSegmentSet();
      settings.dataEnabled = true;
      final model = Directory(p.join(root.path, 'otzaria', _profile.folder));
      final repo = repository();
      await repo.enableAndDownload();
      expect(model.existsSync(), isTrue);
      await repo.ensureOpen();
      await waitFor(() => !model.existsSync());
      expect(model.existsSync(), isFalse);
      expect(Directory(vectors).existsSync(), isTrue);
    });

    test('offers the engine only an intact model file', () async {
      installSegmentSet(graph: [1]);
      await repository().enableAndDownload();
      expect(updater.requests.single.localFiles, isEmpty);
    });
  });

  test('an installed set follows the chosen frequency', () async {
    final repo = repository();
    await repo.enableAndDownload();
    library = 45;
    settings.updateFrequency = SemanticUpdateFrequency.monthly;
    repo.scheduleVectorsUpdate();
    await repo.pendingJob;
    expect(updater.requests, hasLength(1));
    settings.updateFrequency = SemanticUpdateFrequency.withLibrary;
    repo.scheduleVectorsUpdate(libraryTag: 'v45-20270101000000');
    await repo.pendingJob;
    expect(updater.requests, hasLength(2));
    expect(updater.requests.last.libraryTag, 'v45-20270101000000');
    // the set is the library's: nothing to ask the network
    repo.scheduleVectorsUpdate();
    await repo.pendingJob;
    expect(updater.requests, hasLength(2));
  });

  test('a cancelled download stays paused until it is asked for', () async {
    updater.gate = Completer<void>();
    final repo = repository();
    final job = repo.enableAndDownload();
    await waitFor(() => updater.requests.isNotEmpty);
    await repo.cancelDownload();
    await job;
    expect(repo.availability.phase, SemanticAvailabilityPhase.needsDownload);
    expect(repo.availability.pausedByUser, isTrue);
    repo.scheduleVectorsUpdate();
    await repo.pendingJob;
    expect(updater.requests, hasLength(1));
    updater.gate = null;
    await repo.enableAndDownload();
    expect(repo.availability.phase, SemanticAvailabilityPhase.ready);
  });

  test('a failure is shown, and the installed set keeps serving', () async {
    final repo = repository();
    await repo.enableAndDownload();
    library = 45;
    updater.failure = const SemanticFailure(SemanticFailureKind.network);
    await repo.enableAndDownload();
    expect(repo.availability.phase, SemanticAvailabilityPhase.failed);
    expect(repo.availability.failure?.kind, SemanticFailureKind.network);
    expect(repo.availability.isUsable, isTrue);
  });

  test('vectors not published yet are reported by version', () async {
    updater.answer = _outcome(updated: false, unpublished: 44);
    final repo = repository();
    await repo.enableAndDownload();
    expect(
      repo.availability.phase,
      SemanticAvailabilityPhase.vectorsNotPublished,
    );
    expect(repo.availability.unpublishedLibraryVersion, 44);
  });

  test('nothing is downloaded when the runtime is missing', () async {
    runtime = null;
    final repo = repository();
    await repo.enableAndDownload();
    expect(updater.requests, isEmpty);
    expect(
      repo.availability.failure?.kind,
      SemanticFailureKind.onnxRuntimeMissing,
    );
  });

  test('a set that does not open is installed again', () async {
    final repo = repository();
    await repo.enableAndDownload();
    backend.openFailure = const SemanticFailure(
      SemanticFailureKind.artifactCorrupt,
    );
    await expectLater(repo.ensureOpen(), throwsA(isA<SemanticFailure>()));
    backend.openFailure = null;
    await repo.enableAndDownload();
    // the engine sees no installed set, so it installs a base
    expect(updater.sawPointer, [false, false]);
    expect(repo.availability.phase, SemanticAvailabilityPhase.ready);
    await repo.ensureOpen();
  });

  test('a set the engine cannot reach is not downloaded again', () async {
    final repo = repository();
    await repo.enableAndDownload();
    backend.openFailure = const SemanticFailure(SemanticFailureKind.internal);
    await expectLater(repo.ensureOpen(), throwsA(isA<SemanticFailure>()));
    expect(repo.availability.phase, SemanticAvailabilityPhase.failed);
    repo.scheduleVectorsUpdate();
    await repo.pendingJob;
    await repo.enableAndDownload();
    expect(updater.requests, hasLength(1));
  });

  test(
    'deleting the data removes the set, and a download brings it back',
    () async {
      final repo = repository();
      await repo.enableAndDownload();
      await repo.removeData();
      expect(Directory(vectors).existsSync(), isFalse);
      expect(settings.dataEnabled, isFalse);
      backend.vectors = SemanticVectorsSummary.absent;
      expect(
        (await repo.refresh()).phase,
        SemanticAvailabilityPhase.needsDownload,
      );
      await repo.enableAndDownload();
      expect(repo.availability.phase, SemanticAvailabilityPhase.ready);
    },
  );

  group('from a drive', () {
    SemanticMirrorSource drive({Map<String, Object?> releases = const {}}) =>
        SemanticMirrorSource(
          mirror: LibraryMirror.parse(root.path, {
            'formatVersion': 1,
            'repositories': releases,
            'files': <String, Object?>{},
          }),
          locator: FakeLocator(null),
          download: FakeDownloads().call,
          client: http.Client(),
        );

    test('offers and installs the drive\'s set', () async {
      settings.dataEnabled = true;
      const tag = 'vectors-daas-p256-keyed-v44-20261218123905';
      updater.answer = _outcome(updated: false, offered: tag);
      final repo = repository();
      final source = drive();
      expect((await repo.mirrorVectorsMarker(source))?.tag, tag);
      updater.answer = null;
      expect(await repo.updateVectorsFromMirror(source: source), isTrue);
      expect(updater.requests.last.fromDrive, isTrue);
      expect(updater.requests.last.client, same(source.client));
      expect(await repo.mirrorVectorsMarker(source), isNull);
    });

    test('a file that cannot be read is the drive\'s failure', () async {
      settings.dataEnabled = true;
      updater.failure = const SemanticFailure(SemanticFailureKind.network);
      await expectLater(
        repository().updateVectorsFromMirror(source: drive()),
        throwsA(isA<CompanionSourceUnreadable>()),
      );
    });

    test('whoever did not enable smart search is offered nothing', () async {
      expect(await repository().mirrorVectorsMarker(drive()), isNull);
      expect(updater.requests, isEmpty);
    });
  });

  group('data prepared next to the library', () {
    late Directory prepared;
    final url = Uri.parse('https://example.org/set.part-000');

    setUp(() {
      prepared = Directory(p.join(root.path, 'semantic-import'))..createSync();
      File(p.join(prepared.path, 'set.part-000')).writeAsStringSync('set');
      File(p.join(prepared.path, 'other.txt')).writeAsStringSync('other');
      File(p.join(prepared.path, LibraryMirror.indexFileName))
          .writeAsStringSync(
            jsonEncode({
              'formatVersion': 1,
              'repositories': <String, Object?>{},
              'files': {
                '$url': {'path': 'set.part-000', 'size': 3},
              },
            }),
          );
      updater.reads = url;
    });

    test('installs without a network and leaves no second copy', () async {
      settings.isOfflineMode = true;
      final repo = repository();
      expect((await repo.refresh()).stagedDataFound, isTrue);
      await repo.enableAndDownload();
      expect(repo.availability.phase, SemanticAvailabilityPhase.ready);
      expect(updater.requests.single.fromDrive, isTrue);
      expect(
        prepared.listSync().map((file) => p.basename(file.path)),
        ['other.txt'],
      );
    });

    test('of another library version gives way to the download', () async {
      updater
        ..reads = null
        ..driveAnswer = _outcome(updated: false);
      final repo = repository();
      await repo.enableAndDownload();
      expect(repo.availability.phase, SemanticAvailabilityPhase.ready);
      expect(updater.requests.map((r) => r.fromDrive), [true, false]);
      expect(prepared.listSync(), hasLength(3));
    });

    List<String> left() => [
      for (final entity in prepared.listSync(recursive: true))
        p.relative(entity.path, from: prepared.path),
    ];

    /// The assistant's folder of the set of library [version].
    void prepare(int version) {
      const files = {
        'sets/set.part-000': 'set',
        'sets/keys.zst': 'keys',
        'releases.json': '',
      };
      for (final MapEntry(key: name, value: text) in files.entries) {
        File(p.join(prepared.path, name))
          ..createSync(recursive: true)
          ..writeAsStringSync(text);
      }
      File(p.join(prepared.path, 'releases.json')).writeAsStringSync(
        jsonEncode([
          {'tag_name': 'vectors-daas-p256-keyed-v$version-20261218123905'},
          {'tag_name': 'model-daas-p256-v1'},
        ]),
      );
      File(
        p.join(prepared.path, LibraryMirror.indexFileName),
      ).writeAsStringSync(
        jsonEncode({
          'formatVersion': 1,
          'repositories': {
            'Otzaria/SeforimLibrary': {'releases': 'releases.json'},
          },
          'files': {
            '$url': {'path': 'sets/set.part-000', 'size': 3},
            'https://example.org/keys.zst': {
              'path': 'sets/keys.zst',
              'size': 4,
            },
          },
        }),
      );
    }

    test('goes also when the set was installed without it', () async {
      final repo = repository();
      prepared.deleteSync(recursive: true);
      updater.reads = null;
      await repo.enableAndDownload();
      prepare(44);
      File(p.join(prepared.path, 'other.txt')).writeAsStringSync('other');
      repo.scheduleVectorsUpdate();
      await repo.pendingJob;
      expect(updater.requests, hasLength(1));
      expect(left(), ['other.txt']);
    });

    test('of a newer library waits for it', () async {
      final repo = repository();
      updater
        ..reads = null
        ..driveAnswer = _outcome(updated: false);
      File(p.join(prepared.path, 'set.part-000')).deleteSync();
      prepare(45);
      await repo.enableAndDownload();
      repo.scheduleVectorsUpdate();
      await repo.pendingJob;
      expect(left(), hasLength(6));

      library = 45;
      updater.driveAnswer = null;
      await repo.enableAndDownload();
      expect(updater.requests.last.fromDrive, isTrue);
      expect(left(), ['other.txt']);
    });

    test(
      'offline, data prepared for a newer library is offered to install',
      () async {
        final repo = repository();
        prepared.deleteSync(recursive: true);
        updater.reads = null;
        await repo.enableAndDownload();
        expect(repo.availability.phase, SemanticAvailabilityPhase.ready);

        library = 45;
        prepare(45);
        settings.isOfflineMode = true;
        final availability = await repo.refresh();
        expect(availability.phase, SemanticAvailabilityPhase.ready);
        expect(availability.stagedDataFound, isTrue);

        // and the button behind it installs the prepared set without a network
        await repo.enableAndDownload();
        expect(updater.requests.last.fromDrive, isTrue);
      },
    );

    test(
      'offline, data prepared for the installed library offers nothing',
      () async {
        final repo = repository();
        prepared.deleteSync(recursive: true);
        updater.reads = null;
        await repo.enableAndDownload();

        prepare(44);
        settings.isOfflineMode = true;
        final availability = await repo.refresh();
        expect(availability.phase, SemanticAvailabilityPhase.ready);
        expect(availability.stagedDataFound, isFalse);
      },
    );

    test('offline, data prepared for a library not installed yet offers '
        'nothing', () async {
      final repo = repository();
      prepared.deleteSync(recursive: true);
      updater.reads = null;
      await repo.enableAndDownload();

      prepare(45);
      settings.isOfflineMode = true;
      expect((await repo.refresh()).stagedDataFound, isFalse);
    });

    test(
      'offline, a newer library without prepared data offers nothing',
      () async {
        final repo = repository();
        prepared.deleteSync(recursive: true);
        updater.reads = null;
        await repo.enableAndDownload();

        library = 45;
        settings.isOfflineMode = true;
        final availability = await repo.refresh();
        expect(availability.phase, SemanticAvailabilityPhase.ready);
        expect(availability.stagedDataFound, isFalse);
      },
    );

    /// The release files of the set of library [version], as the assistant
    /// leaves them: no index.
    void prepareFiles(int version, {bool damagedKeys = false}) {
      prepared.deleteSync(recursive: true);
      final folder = Directory(p.join(prepared.path, 'vectors'))
        ..createSync(recursive: true);
      final tag = 'v$version-20261218123905';
      List<int> keys(String text) {
        final body = utf8.encode(text);
        return [
          ...body,
          ...sha256.convert(damagedKeys ? [0] : body).bytes,
        ];
      }

      final files = <String, List<int>>{
        'otzaria-vectors-bda2b58a-v$version-base.ivf.faiss.zst.part-000': utf8
            .encode('part'),
        'keys.olk': keys('keys'),
        'keys.oka': keys('extras'),
      };
      files['otzaria-vectors-bda2b58a-v$version-base.manifest.json'] = utf8
          .encode(
            jsonEncode({
              'kind': 'base',
              'identity': {'model': jsonDecode(_profile.identity.rawJson)},
              'toLibraryVersion': version,
              'libraryReleaseTag': tag,
              'segment': {'size': 9},
              'ivf': {'nlist': 1},
              'files': [
                {
                  'file': files.keys.first,
                  'size': 4,
                  'sha256': '${sha256.convert(files.values.first)}',
                },
              ],
            }),
          );
      for (final MapEntry(key: name, value: bytes) in files.entries) {
        File(p.join(folder.path, name)).writeAsBytesSync(bytes);
      }
      // Of an earlier model: another size.
      File(p.join(prepared.path, 'meivin-qa491-onnx', 'LICENSE'))
        ..createSync(recursive: true)
        ..writeAsStringSync('mine');
    }

    final kept = [
      'meivin-qa491-onnx',
      p.join('meivin-qa491-onnx', 'LICENSE'),
    ];

    test('as release files installs without a network', () async {
      prepareFiles(44);
      settings.isOfflineMode = true;
      updater.reads = null;
      final tags = <Object?>[];
      final names = <Object?>[];
      updater.onRequest = (request) async {
        Future<Object?> get(String path) async => jsonDecode(
          (await request.client!.get(
            Uri.https(
              'api.github.com',
              '/repos/Otzaria/SeforimLibrary/releases$path',
            ),
          )).body,
        );
        for (final release in await get('') as List) {
          tags.add((release as Map)['tag_name']);
        }
        final release = await get(
          '/tags/vectors-daas-p256-keyed-v44-20261218123905',
        ) as Map;
        for (final asset in (release['assets'] as List).cast<Map>()) {
          final file = await request.client!.get(
            Uri.parse(asset['browser_download_url'] as String),
          );
          expect(file.bodyBytes, hasLength(asset['size'] as int));
          expect(asset['digest'], 'sha256:${sha256.convert(file.bodyBytes)}');
          names.add(asset['name']);
        }
      };
      final repo = repository();
      expect((await repo.refresh()).stagedDataFound, isTrue);
      await repo.enableAndDownload();
      expect(repo.availability.phase, SemanticAvailabilityPhase.ready);
      expect(updater.requests.single.fromDrive, isTrue);
      // The engine finds the library's own tag in the list first.
      expect(tags, contains('v44-20261218123905'));
      expect(names, [
        'otzaria-vectors-bda2b58a-v44-base.ivf.faiss.zst.part-000',
        'keys.olk',
        'keys.oka',
        'otzaria-vectors-bda2b58a-v44-base.manifest.json',
      ]);
      expect(left(), unorderedEquals(kept));
    });

    test(
      'offline, release files of the newer library are offered to install',
      () async {
        final repo = repository();
        prepared.deleteSync(recursive: true);
        updater.reads = null;
        await repo.enableAndDownload();
        expect(repo.availability.phase, SemanticAvailabilityPhase.ready);

        library = 45;
        prepared.createSync();
        prepareFiles(45);
        settings.isOfflineMode = true;
        final availability = await repo.refresh();
        expect(availability.phase, SemanticAvailabilityPhase.ready);
        expect(availability.stagedDataFound, isTrue);
        await repo.enableAndDownload();
        expect(updater.requests.last.fromDrive, isTrue);
      },
    );

    test('with damaged key files publishes no digest for them', () async {
      prepareFiles(44, damagedKeys: true);
      final mirror = await preparedKeyedMirror(prepared.path, _profile, 44);
      final shas = {
        for (final name in ['keys.olk', 'keys.oka'])
          mirror!
              .file(
                Uri.parse(
                  'https://github.com/Otzaria/SeforimLibrary/releases/download/'
                  'vectors-daas-p256-keyed-v44-20261218123905/$name',
                ),
              )!
              .sha256,
      };
      expect(shas, {null});
    });

    test('as release files of a newer library waits for it', () async {
      prepareFiles(45);
      updater.reads = null;
      final repo = repository();
      expect((await repo.refresh()).stagedDataFound, isFalse);
      await repo.enableAndDownload();
      await repo.ensureOpen();
      repo.scheduleVectorsUpdate();
      await repo.pendingJob;
      await pumpEventQueue();
      expect(updater.requests.map((r) => r.fromDrive), [false]);
      expect(left(), hasLength(7));

      library = 45;
      await repo.enableAndDownload();
      expect(updater.requests.last.fromDrive, isTrue);
      expect(left(), unorderedEquals(kept));
    });

    test('for the earlier engine goes once the new set opened', () async {
      final vectors = Directory(p.join(prepared.path, 'vectors'))..createSync();
      const manifest = 'otzaria-vectors-0c3f95be-v44-base.manifest.json';
      for (final (name, text) in [
        ('otzaria-vectors-0c3f95be-v44-base.oxv.zst', 'vectors'),
        ('changed.oxv.zst', 'other size'),
        ('mine.txt', 'mine'),
        (
          manifest,
          jsonEncode({
            'files': [
              {
                'file': 'otzaria-vectors-0c3f95be-v44-base.oxv.zst',
                'size': 7,
              },
              {'file': 'changed.oxv.zst', 'size': 7},
              {'file': '../other.txt', 'size': 5},
            ],
          }),
        ),
      ]) {
        File(p.join(vectors.path, name)).writeAsStringSync(text);
      }
      settings.isOfflineMode = true;
      final repo = repository();
      await repo.enableAndDownload();
      expect(File(p.join(vectors.path, manifest)).existsSync(), isTrue);
      await repo.ensureOpen();
      await waitFor(() => !File(p.join(vectors.path, manifest)).existsSync());
      expect(
        left(),
        unorderedEquals([
          'other.txt',
          'vectors',
          p.join('vectors', 'changed.oxv.zst'),
          p.join('vectors', 'mine.txt'),
        ]),
      );
    });
  });

  test('a stored catalogue accepts the new layout of a known model', () async {
    final file = File(p.join(root.path, 'catalog.json'));
    final old = (jsonDecode(_catalogue) as Map<String, dynamic>)
      ..['revision'] = 2;
    ((old['profiles'] as List).single as Map)['vectorReleasePrefix'] =
        'vectors-daas-p256-windows-';
    SemanticCatalogStore store(String catalogue) => SemanticCatalogStore(
      file,
      SemanticCatalogClient(bundledCatalog: () async => catalogue),
    );
    await store(jsonEncode(old)).refresh();
    final updated = store(_catalogue);
    await updated.refresh();
    expect(updated.current?.revision, 3);
    expect(
      updated.preferred?.family.releaseTagPrefix,
      'vectors-daas-p256-keyed-',
    );

    final otherModel = jsonDecode(_catalogue) as Map<String, dynamic>
      ..['revision'] = 4;
    ((otherModel['profiles'] as List).single as Map)['label'] = 'אחר';
    final refused = store(jsonEncode(otherModel));
    await expectLater(refused.refresh(), throwsA(isA<FormatException>()));
  });
}
