import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search_feedback/search_feedback_api.dart';
import 'package:otzaria/semantic_search/models/semantic_availability.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/models/semantic_model_identity.dart';
import 'package:otzaria/semantic_search/models/semantic_vectors_family.dart';
import 'package:otzaria/semantic_search/repository/semantic_library_metadata.dart';
import 'package:otzaria/update/signature/library_metadata.dart';

import 'semantic_test_support.dart';

const _tag = 'v30-20260930165019';
const _vectorsTag = 'vectors-qa491-$_tag';
const _manifestName = 'otzaria-vectors-qa491-v30-base.manifest.json';
const _payloadName = 'otzaria-vectors-qa491-v30-base.oxv.zst';

class _Fixture {
  _Fixture() {
    final identity = SemanticModelIdentity.parse(bundledModelJson());
    candidates = [
      (
        family: SemanticVectorsFamily.anchor,
        modelFamilyId: identity.familyId,
        chunkingIdentity: identity.chunkingIdentity,
      ),
    ];
    manifest = Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'kind': 'base',
          'toLibraryVersion': 30,
          'fromLibraryVersion': 0,
          'libraryReleaseTag': _tag,
          'identityDigest': 'ab' * 32,
          'identity': {
            'model': {
              'family_id': identity.familyId,
              'chunking_identity': identity.chunkingIdentity,
            },
          },
          'segment': {'size': 10},
          'files': [
            {
              'file': _payloadName,
              'size': 1,
              'sha256': sha256Hex([120]),
            },
          ],
        }),
      ),
    );
    final model = testModelReleases[SemanticQuantization.int8]!;
    final modelAssets = [
      for (final file in [
        model.graph,
        model.tokenizer,
        model.identity,
        model.license,
      ])
        asset(
          file.name,
          file.size,
          file.sha256,
          repository: 'Otzaria/otzaria-semantic-search',
          tag: 'model-meivin-qa491-int8-v1',
        ),
    ];
    final vectorsAssets = [
      asset(_manifestName, manifest.length, sha256Hex(manifest)),
      asset(_payloadName, 1, sha256Hex([120])),
    ];
    components = [
      {
        'id': 'semantic-model-linux',
        'type': 'semantic-model',
        'platform': 'linux',
        'compatibility': <String, Object?>{
          'libraryReleaseTag': _tag,
          'modelFamilyId': identity.familyId,
        },
        'downloadSize': modelAssets.fold<int>(
          0,
          (sum, a) => sum + (a['size'] as int),
        ),
        'assets': modelAssets,
      },
      {
        'id': 'semantic-vectors-linux',
        'type': 'semantic-vectors',
        'platform': 'linux',
        'compatibility': <String, Object?>{
          'libraryReleaseTag': _tag,
          'libraryVersion': 30,
          'modelFamilyId': identity.familyId,
          'vectorsManifestSha256': sha256Hex(manifest),
        },
        'downloadSize': manifest.length + 1,
        'assets': vectorsAssets,
      },
    ];
  }
  late Uint8List manifest;
  late List<Map<String, Object?>> components;
  late List<SemanticVectorsCandidate> candidates;
  final List<Uri> fetches = [];
  bool tamper = false;

  Map<String, Object?> asset(
    String name,
    int size,
    String sha, {
    String repository = 'Otzaria/SeforimLibrary',
    String tag = _vectorsTag,
  }) => {
    'kind': 'single',
    'repository': repository,
    'releaseTag': tag,
    'name': name,
    'size': size,
    'sha256': sha,
  };

  SemanticLibraryMetadata metadata({
    int libraryVersion = 30,
    String? modelFamilyId,
    LibraryMetadataFreshness freshness = LibraryMetadataFreshness.fresh,
  }) {
    final document = LibraryMetadataDocument.parse(
      canonicalJsonBytes({
        'schemaVersion': 1,
        'project': 'Otzaria',
        'repository': 'Otzaria/otzaria',
        'appReleaseTag': '1.0.0+99',
        'appSha256sumsDigest': '00' * 32,
        'permanentManifestDigest': '11' * 32,
        'sequence': 5,
        'issuedAt': '2026-12-14T00:00:00Z',
        'notAfter': '2026-12-28T00:00:00Z',
        'libraryReleaseTag': _tag,
        'components': components,
        'contentDigest': libraryContentDigest(_tag, components),
      }),
    );
    return SemanticLibraryMetadata.fromVerified(
      LibraryMetadataVerdict.accepted(
        kind: LibraryMetadataKind.first,
        freshness: freshness,
        state: null,
        document: document,
      ),
      libraryVersion: libraryVersion,
      modelFamilyId: modelFamilyId ?? candidates.single.modelFamilyId,
      platform: 'linux',
      fetchAsset: (url, maxBytes) async {
        fetches.add(url);
        expect(url.pathSegments.last, _manifestName);
        expect(maxBytes, manifest.length);
        return tamper ? Uint8List.fromList([...manifest]..[0] = 32) : manifest;
      },
    );
  }
}

class _Client extends SemanticLibraryMetadataClient {
  _Client(this.fixture);
  final _Fixture fixture;
  int calls = 0;
  final versions = <int>[];
  Object? error;
  Completer<void>? gate;
  @override
  bool get enabled => true;
  @override
  Future<SemanticLibraryMetadata> load(
    int libraryVersion, {
    required String modelFamilyId,
    String? libraryTag,
  }) async {
    calls++;
    versions.add(libraryVersion);
    if (gate != null) await gate!.future;
    if (error != null) throw error!;
    return fixture.metadata(
      libraryVersion: libraryVersion,
      modelFamilyId: modelFamilyId,
    );
  }
}

void main() {
  late _Fixture fixture;
  setUp(() => fixture = _Fixture());

  test('signed manifest selects exact payload URL, digest and compatible identity', () async {
    final selected = await fixture.metadata().vectors(fixture.candidates);
    expect(selected!.libraryTag, _tag);
    expect(
      selected.files.single.downloadUrl,
      'https://github.com/Otzaria/SeforimLibrary/releases/download/$_vectorsTag/$_payloadName',
    );
    expect(selected.files.single.sha256, sha256Hex([120]));
    expect(selected.publishedManifestSha256, sha256Hex(fixture.manifest));
    expect(selected.identityDigest, 'ab' * 32);
    expect(fixture.fetches, hasLength(1));
  });

  test('tampered manifest is rejected before any payload selection', () async {
    fixture.tamper = true;
    await expectLater(
      fixture.metadata().vectors(fixture.candidates),
      throwsA(
        isA<SemanticFailure>().having(
          (e) => e.kind,
          'kind',
          SemanticFailureKind.releaseUnverified,
        ),
      ),
    );
  });

  test('multiple signed profiles select the requested family, independently of installer preference', () async {
    for (final component in fixture.components) {
      component['id'] = '${component['type']}-selected-linux';
      (component['compatibility'] as Map)
        ..['modelProfileId'] = 'selected'
        ..['preferredForInstaller'] = false;
    }
    fixture.components.first['partOf'] = fixture.components.last['id'];
    fixture.components.last['dependsOn'] = [fixture.components.first['id']];
    final other = (jsonDecode(jsonEncode(fixture.components)) as List)
        .map((value) => Map<String, Object?>.from(value as Map))
        .toList();
    for (final component in other) {
      component['id'] = '${component['type']}-other-linux';
      (component['compatibility'] as Map)
        ..['modelFamilyId'] = 'otzaria/other-model'
        ..['modelProfileId'] = 'other'
        ..['preferredForInstaller'] = true;
    }
    other.first['partOf'] = other.last['id'];
    other.last['dependsOn'] = [other.first['id']];
    ((other.first['assets'] as List).first as Map)['sha256'] = 'cc' * 32;
    fixture.components.insertAll(0, other);
    final metadata = fixture.metadata();
    metadata.validateModel(testModelReleases[SemanticQuantization.int8]!);
    expect(
      (await metadata.vectors(fixture.candidates))!.files.single.name,
      _payloadName,
    );
    expect(fixture.fetches, hasLength(1));
    fixture.fetches.clear();
    expect(
      await fixture
          .metadata(modelFamilyId: 'otzaria/unlisted')
          .vectors(fixture.candidates),
      isNull,
    );
    expect(fixture.fetches, isEmpty);
  });

  test('a profile cannot pair its vectors with another model component', () {
    for (final component in fixture.components) {
      (component['compatibility'] as Map)['modelProfileId'] = 'selected';
    }
    fixture.components.first['partOf'] = fixture.components.last['id'];
    fixture.components.last['dependsOn'] = ['semantic-model-another-linux'];
    expect(fixture.metadata, throwsA(isA<SemanticFailure>()));
    expect(fixture.fetches, isEmpty);
  });

  test(
    'installed library and offline freshness are checked before network',
    () {
      expect(
        () => fixture.metadata(libraryVersion: 31),
        throwsA(isA<SemanticFailure>()),
      );
      expect(
        () =>
            fixture.metadata(freshness: LibraryMetadataFreshness.staleOffline),
        throwsA(isA<SemanticFailure>()),
      );
      expect(fixture.fetches, isEmpty);
    },
  );

  test(
    'another engine chunking cannot select signed but incompatible vectors',
    () async {
      final candidate = fixture.candidates.single;
      await expectLater(
        fixture.metadata().vectors([
          (
            family: candidate.family,
            modelFamilyId: candidate.modelFamilyId,
            chunkingIdentity: candidate.chunkingIdentity + 1,
          ),
        ]),
        throwsA(isA<SemanticFailure>()),
      );
    },
  );

  test(
    'payload digest must agree with the separately signed asset descriptor',
    () async {
      ((fixture.components.last['assets'] as List).last as Map)['sha256'] =
          'cc' * 32;
      await expectLater(
        fixture.metadata().vectors(fixture.candidates),
        throwsA(isA<SemanticFailure>()),
      );
    },
  );

  test(
    'foreign repositories and duplicate platform components are rejected',
    () {
      ((fixture.components.first['assets'] as List).first
              as Map)['repository'] =
          'someone/else';
      expect(fixture.metadata, throwsA(isA<SemanticFailure>()));
      fixture = _Fixture();
      fixture.components.add(fixture.components.first);
      expect(fixture.metadata, throwsA(isA<SemanticFailure>()));
      expect(fixture.fetches, isEmpty);
    },
  );

  test('signed model source must contain the exact model pinned by the application', () {
    final model = testModelReleases[SemanticQuantization.int8]!;
    final metadata = fixture.metadata();
    metadata.validateModel(model);
    expect(
      metadata.modelUrl(model.graph),
      'https://github.com/Otzaria/otzaria-semantic-search/releases/download/'
      'model-meivin-qa491-int8-v1/query.int8.onnx',
    );
    ((fixture.components.first['assets'] as List).first as Map)['sha256'] =
        'aa' * 32;
    expect(
      () => fixture.metadata().validateModel(model),
      throwsA(isA<SemanticFailure>()),
    );
  });

  group('actual repository download job', () {
    late Directory root;
    setUp(
      () => root = Directory.systemTemp.createTempSync('semantic_metadata_'),
    );
    tearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    test('consumes signed vectors and model URLs without unsigned release discovery', () async {
      final client = _Client(fixture);
      final downloads = FakeDownloads();
      final locator = FakeLocator(releaseV30());
      final backend = FakeBackend();
      final repository = buildRepository(
        root: root,
        libraryMetadata: client,
        locator: locator,
        backend: backend,
        download: downloads.call,
      );
      await repository.enableAndDownload();
      expect(repository.availability.phase, SemanticAvailabilityPhase.ready);
      expect(client.versions, [30]);
      expect(locator.lookups, isEmpty);
      expect(locator.chainLookups, isEmpty);
      expect(backend.installRequests, hasLength(1));
      expect(
        backend.installRequests.single.publishedManifestSha256,
        sha256Hex(fixture.manifest),
      );
      expect(downloads.urls.last, endsWith('/$_payloadName'));
      expect(
        downloads.urls.every(
          (url) => url.startsWith('https://github.com/Otzaria/'),
        ),
        isTrue,
      );
    });

    test(
      'unavailable metadata never falls back to the unsigned locator',
      () async {
        final client = _Client(
          fixture,
        )..error = const SemanticFailure(SemanticFailureKind.releaseUnverified);
        final downloads = FakeDownloads();
        final locator = FakeLocator(releaseV30());
        final repository = buildRepository(
          root: root,
          libraryMetadata: client,
          locator: locator,
          download: downloads.call,
        );
        await repository.enableAndDownload();
        expect(downloads.urls, isEmpty);
        expect(locator.lookups, isEmpty);
        expect(
          repository.availability.failure?.kind,
          SemanticFailureKind.releaseUnverified,
        );
      },
    );

    test(
      'offline installed data stays usable without a metadata request',
      () async {
        installModelFiles(root);
        final client = _Client(fixture);
        final backend = FakeBackend()..vectors = installedV30;
        final repository = buildRepository(
          root: root,
          libraryMetadata: client,
          backend: backend,
          settings: FakeSettingsStore()..isOfflineMode = true,
        );
        expect((await repository.refresh()).isUsable, isTrue);
        await repository.ensureOpen();
        expect(client.calls, 0);
      },
    );

    test('no consent means no metadata or payload request', () async {
      final client = _Client(fixture);
      final downloads = FakeDownloads();
      final repository = buildRepository(
        root: root,
        libraryMetadata: client,
        download: downloads.call,
        consent: FakeConsentStore(SearchFeedbackConsent.declined),
      );
      await repository.enableAndDownload();
      expect(client.calls, 0);
      expect(downloads.urls, isEmpty);
    });

    test(
      'revoking consent while metadata loads prevents payload downloads',
      () async {
        final client = _Client(fixture)..gate = Completer<void>();
        final consent = FakeConsentStore();
        final downloads = FakeDownloads();
        final repository = buildRepository(
          root: root,
          libraryMetadata: client,
          consent: consent,
          download: downloads.call,
        );
        final job = repository.enableAndDownload();
        await waitFor(() => client.calls == 1);
        consent.set(SearchFeedbackConsent.declined);
        await pumpEventQueue();
        client.gate!.complete();
        await job;
        expect(downloads.urls, isEmpty);
      },
    );

    test('a library update during verification restarts selection for the new version', () async {
      var version = 30;
      final client = _Client(fixture)..gate = Completer<void>();
      final downloads = FakeDownloads();
      final repository = buildRepository(
        root: root,
        libraryMetadata: client,
        download: downloads.call,
        readLibraryVersion: () async => version,
      );
      final job = repository.enableAndDownload();
      await waitFor(() => client.calls == 1);
      version = 31;
      client.gate!.complete();
      await job;
      expect(client.versions, [30, 31]);
      expect(downloads.urls, isEmpty);
      expect(fixture.fetches, isEmpty);
    });

    test('a library update during payload download prevents installing the old vectors', () async {
      installModelFiles(root);
      var version = 30;
      final client = _Client(fixture);
      final gate = Completer<void>();
      final downloads = FakeDownloads()..gate = gate;
      final backend = FakeBackend();
      final repository = buildRepository(
        root: root,
        libraryMetadata: client,
        backend: backend,
        download: downloads.call,
        readLibraryVersion: () async => version,
      );
      final job = repository.enableAndDownload();
      await waitFor(
        () => downloads.urls.any((url) => url.endsWith('/$_payloadName')),
      );
      version = 31;
      gate.complete();
      await job;
      expect(client.versions, [30, 31]);
      expect(downloads.urls, hasLength(1));
      expect(backend.installRequests, isEmpty);
    });
  });
}
