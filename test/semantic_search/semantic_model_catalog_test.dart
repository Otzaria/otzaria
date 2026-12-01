import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/semantic_search/models/semantic_model_catalog.dart';
import 'package:otzaria/semantic_search/models/semantic_model_identity.dart';
import 'package:otzaria/semantic_search/models/semantic_paths.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/repository/semantic_catalog_store.dart';
import 'package:otzaria/semantic_search/repository/semantic_data_ownership.dart';
import 'package:otzaria/semantic_search/repository/semantic_search_repository.dart';
import 'package:otzaria/utils/file/disk_free_space.dart';

import 'semantic_test_support.dart';

Map<String, dynamic> profile() => jsonDecode(
  File('test/semantic_search/fixtures/catalog_profile.json').readAsStringSync(),
) as Map<String, dynamic>;
String catalogue({int revision = 1, bool empty = false}) => jsonEncode({
  'schemaVersion': 1,
  'revision': revision,
  'recommended': empty ? null : profile()['id'],
  'replaceLegacySelection': true,
  'profiles': empty ? [] : [profile()],
});

class CatalogClient extends SemanticCatalogClient {
  String value = catalogue();
  int calls = 0;
  bool fail = false;
  @override
  Future<String> fetch() async {
    calls++;
    if (fail) throw http.ClientException('offline');
    return value;
  }
}

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('semantic_catalog_'));
  tearDown(() => root.deleteSync(recursive: true));

  test('published Daas descriptor binds the exact identity and tokenizer', () {
    final entry = SemanticModelCatalog.parse(catalogue()).preferred!;
    expect(entry.identity.chunkingIdentity, 5649720201833056504);
    expect(entry.release.graph.name, 'model.onnx');
    expect(
      entry.release.graph.sha256,
      '6eefb91b4a9f3f001a9e0ddeac021b03f6f12e26e559513711a8d8ff310797cf',
    );
    expect(entry.family.identityJson, entry.identity.rawJson);
  });
  test('empty initial catalogue keeps the bundled model policy', () {
    expect(
      SemanticModelCatalog.parse(catalogue(empty: true)).preferred,
      isNull,
    );
  });
  for (final bad in ['../escape', '/escape', r'bad\path', 'a%2fb']) {
    test('rejects unsafe profile ID $bad', () {
      final raw = profile()..['id'] = bad;
      expect(() => SemanticCatalogProfile.parse(raw), throwsFormatException);
    });
  }
  for (final origin in [
    'http://github.com/Otzaria/otzaria-semantic-search/releases/download/a',
    'https://github.com/foreign/model/releases/download/a',
    'https://github.com/Otzaria/otzaria-semantic-search/releases/download/%2fescape',
    'https://github.com/Otzaria/otzaria-semantic-search/releases/download/latest',
  ]) {
    test('rejects untrusted or mutable origin $origin', () {
      expect(
        () => SemanticCatalogProfile.parse(profile()..['baseUrl'] = origin),
        throwsFormatException,
      );
    });
  }
  test('rejects altered identity, tokenizer or graph file path', () {
    for (final change in <void Function(Map<String, dynamic>)>[
      (p) => p['identityJson'] = '${p['identityJson']} ',
      (p) => (p['tokenizer'] as Map)['sha256'] = '00' * 32,
      (p) => (p['graph'] as Map)['name'] = '../evil.onnx',
    ]) {
      final p = profile();
      change(p);
      expect(() => SemanticCatalogProfile.parse(p), throwsFormatException);
    }
  });
  test('bad or duplicate recommendation is refused', () {
    final raw = jsonDecode(catalogue()) as Map<String, dynamic>;
    raw['recommended'] = 'missing';
    expect(
      () => SemanticModelCatalog.parse(jsonEncode(raw)),
      throwsFormatException,
    );
    raw['recommended'] = profile()['id'];
    raw['profiles'] = [profile(), profile()];
    expect(
      () => SemanticModelCatalog.parse(jsonEncode(raw)),
      throwsFormatException,
    );
  });
  test(
    'HTTP response is bounded and a failed fetch does not replace cache',
    () async {
      final file = File('${root.path}/catalog.json');
      final source = CatalogClient();
      final store = SemanticCatalogStore(file, source);
      await store.refresh();
      final before = await file.readAsBytes();
      source.fail = true;
      await expectLater(store.refresh(), throwsA(isA<http.ClientException>()));
      expect(await file.readAsBytes(), before);
      final client = SemanticCatalogClient(
        clientFactory: () =>
            MockClient((_) async => http.Response('x' * 262145, 200)),
      );
      await expectLater(client.fetch(), throwsFormatException);
    },
  );
  test(
    'cache survives restart and keeps an installed descriptor after removal',
    () async {
      final file = File('${root.path}/catalog.json');
      final client = CatalogClient();
      final store = SemanticCatalogStore(file, client);
      await store.refresh();
      await store.markMigration();
      client.value = catalogue(revision: 2, empty: true);
      await store.refresh();
      final restarted = SemanticCatalogStore(
        file,
        CatalogClient()..fail = true,
      );
      await restarted.load();
      expect(restarted.preferred, isNull);
      expect(restarted.forFamily('otzaria/Daas-P256-v1')?.id, profile()['id']);
      expect(restarted.migrationRevision, 1);
    },
  );
  test('stale concurrent client cannot roll back another writer', () async {
    final file = File('${root.path}/catalog.json');
    final first = SemanticCatalogStore(
      file,
      CatalogClient()..value = catalogue(revision: 3),
    );
    await first.refresh();
    final stale = SemanticCatalogStore(
      file,
      CatalogClient()..value = catalogue(revision: 2),
    );
    await expectLater(stale.refresh(), throwsFormatException);
    final restarted = SemanticCatalogStore(file, CatalogClient());
    await restarted.load();
    expect(restarted.current!.revision, 3);
  });
  test(
    'a corrupt cache is retained offline and repaired by a verified response',
    () async {
      final file = File('${root.path}/catalog.json');
      await file.writeAsString('{');
      final client = CatalogClient()..fail = true;
      final store = SemanticCatalogStore(file, client);
      await expectLater(store.refresh(), throwsA(isA<http.ClientException>()));
      expect(await file.readAsString(), '{');
      client.fail = false;
      await store.refresh();
      final reopened = SemanticCatalogStore(file, CatalogClient());
      await reopened.load();
      expect(reopened.preferred!.id, profile()['id']);
    },
  );
  test(
    'changing an immutable profile or reusing revision is rejected',
    () async {
      final file = File('${root.path}/catalog.json');
      final client = CatalogClient();
      final store = SemanticCatalogStore(file, client);
      await store.refresh();
      final changed = jsonDecode(catalogue(revision: 2)) as Map;
      ((changed['profiles'] as List).single as Map)['label'] = 'changed';
      client.value = jsonEncode(changed);
      await expectLater(store.refresh(), throwsFormatException);
      client.value = catalogue(empty: true);
      await expectLater(store.refresh(), throwsFormatException);
      expect(store.current!.preferred!.label, 'דעת');
    },
  );

  SemanticSearchRepository repository(
    FakeBackend backend,
    FakeSettingsStore settings,
    CatalogClient catalog,
    FakeLocator locator,
    FakeDownloads downloads,
  ) => SemanticSearchRepository(
    backend: backend,
    settings: settings,
    consent: () => FakeConsentStore(),
    paths: () async => SemanticPaths('${root.path}/otzaria'),
    identityLoader: (family) async => bundledModelJson(family),
    locator: locator,
    download: downloads.call,
    libraryVersion: () async => 30,
    onnxRuntimePath: () => '/app/runtime',
    isPlatformSupported: () => true,
    diskSpace: (_) async =>
        const DiskSpaceInfo(volumeId: 'test', freeBytes: -1),
    catalogClient: catalog,
  );

  test('replacement keeps old search until commit, then reopens from cached profile', () async {
    installModelFiles(root);
    final entry = SemanticModelCatalog.parse(catalogue()).preferred!;
    final backend = FakeBackend()
      ..vectors = installedV30
      ..supportsLongLineWindows = true
      ..installedIdentityDigest = '22' * 32;
    final settings = FakeSettingsStore()..dataEnabled = true;
    final source = CatalogClient();
    final locator = FakeLocator(
      releaseV30(
        family: entry.family,
        identityDigest: '22' * 32,
        chunkingIdentity: entry.identity.chunkingIdentity,
      ),
    );
    final downloads = FakeDownloads()..gate = Completer<void>();
    final gate = downloads.gate!;
    final repo = repository(backend, settings, source, locator, downloads);
    final job = repo.enableAndDownload();
    await waitFor(() => downloads.urls.isNotEmpty);
    expect(downloads.urls, isNotEmpty);
    expect(backend.installRequests, isEmpty);
    await repo.ensureOpen();
    expect(
      SemanticModelIdentity.parse(backend.openRequests.last.modelIdentityJson)
          .familyId,
      kTestModelFamilyId,
    );
    gate.complete();
    await job;
    expect(
      backend.installRequests,
      hasLength(1),
      reason:
          "${repo.availability.failure}; ${backend.calls}; ${downloads.urls}",
    );
    expect(backend.vectors.modelFamilyId, entry.identity.familyId);
    expect(
      File('${root.path}/otzaria/${entry.folder}/model.onnx').existsSync(),
      isTrue,
    );
    final reopened = repository(
      backend,
      settings,
      CatalogClient()..fail = true,
      locator,
      downloads,
    );
    await reopened.refresh();
    await reopened.ensureOpen();
    expect(
      backend.openRequests.last.modelPath,
      endsWith('${entry.folder}/model.onnx'),
    );
    expect(
      SemanticModelIdentity.parse(backend.openRequests.last.modelIdentityJson)
          .familyId,
      entry.identity.familyId,
    );
    expect(
      File('${root.path}/otzaria/meivin-qa491-onnx/query.int8.onnx')
          .existsSync(),
      isTrue,
    );
    await reopened.pendingJob;
  });

  for (final cancel in [true, false]) {
    test(
      'interrupted replacement keeps the installed model: cancel=$cancel',
      () async {
        installModelFiles(root);
        final entry = SemanticModelCatalog.parse(catalogue()).preferred!;
        final backend = FakeBackend()
          ..vectors = installedV30
          ..supportsLongLineWindows = true;
        final settings = FakeSettingsStore()..dataEnabled = true;
        final downloads = FakeDownloads()..gate = Completer<void>();
        final gate = downloads.gate!;
        final repo = repository(
          backend,
          settings,
          CatalogClient(),
          FakeLocator(
            releaseV30(
              family: entry.family,
              chunkingIdentity: entry.identity.chunkingIdentity,
              identityDigest: '22' * 32,
            ),
          ),
          downloads,
        );
        final job = repo.enableAndDownload();
        await waitFor(() => downloads.urls.isNotEmpty);
        expect(downloads.urls, isNotEmpty);
        if (cancel) {
          await repo.cancelDownload();
        } else {
          downloads.error = const SemanticFailure(SemanticFailureKind.internal);
        }
        gate.complete();
        await job;
        expect(backend.installRequests, isEmpty);
        await repo.ensureOpen();
        expect(
          backend.openRequests.last.modelPath,
          endsWith('meivin-qa491-onnx/query.int8.onnx'),
        );
        expect(backend.vectors.modelFamilyId, kTestModelFamilyId);
      },
    );
  }

  test(
    'catalogue policy overrides saved and later local choices',
    () async {
      final settings = FakeSettingsStore()
        ..modelChoice = SemanticModelChoice.pardesQa491;
      final repo = repository(
        FakeBackend()..supportsLongLineWindows = true,
        settings,
        CatalogClient(),
        FakeLocator(),
        FakeDownloads(),
      );
      await repo.enableAndDownload();
      expect(settings.modelChoice, SemanticModelChoice.meivin);
      settings.modelChoice = SemanticModelChoice.pardesQa491;
      await repo.enableAndDownload();
      expect(repo.modelChoice, SemanticModelChoice.meivin);
      await repo.setModelChoice(SemanticModelChoice.pardesQa491);
      expect(repo.modelChoice, SemanticModelChoice.meivin);
      expect(repo.preferredCatalogLabel, 'דעת');
    },
  );
  test(
    'existing updater replaces model and vectors with the library unchanged',
    () async {
      installModelFiles(root);
      final profile = SemanticModelCatalog.parse(catalogue()).preferred!;
      final backend = FakeBackend()
        ..vectors = installedV30
        ..supportsLongLineWindows = true
        ..installedIdentityDigest = '22' * 32;
      final client = CatalogClient();
      final downloads = FakeDownloads();
      final locator = FakeLocator(
        releaseV30(
          family: profile.family,
          identityDigest: '22' * 32,
          chunkingIdentity: profile.identity.chunkingIdentity,
        ),
      );
      final repo = repository(
        backend,
        FakeSettingsStore()..dataEnabled = true,
        client,
        locator,
        downloads,
      );
      repo.scheduleVectorsUpdate();
      await repo.pendingJob;
      expect(locator.lookups, [30]);
      expect(downloads.urls.any((url) => url.endsWith('/model.onnx')), isTrue);
      expect(backend.installRequests, hasLength(1));
      expect(backend.vectors.modelFamilyId, profile.identity.familyId);
    },
  );

  test('offline and disabled refresh never fetch a catalogue', () async {
    final source = CatalogClient();
    final settings = FakeSettingsStore()..isOfflineMode = true;
    final repo = repository(
      FakeBackend(),
      settings,
      source,
      FakeLocator(),
      FakeDownloads(),
    );
    await repo.refresh();
    expect(source.calls, 0);
  });

  test(
    'metadata changes notify the UI even if no vectors were installed',
    () async {
      installModelFiles(root);
      final client = CatalogClient();
      final repo = repository(
        FakeBackend()..vectors = installedV30,
        FakeSettingsStore(),
        client,
        FakeLocator(),
        FakeDownloads(),
      );
      final revisions = <int?>[];
      final subscription = repo.availabilityChanges.listen(
        (value) => revisions.add(value.catalogRevision),
      );
      await repo.enableAndDownload();
      client.value = catalogue(revision: 2, empty: true);
      await repo.enableAndDownload();
      await Future<void>.delayed(Duration.zero);
      expect(revisions, containsAllInOrder([1, 2]));
      expect(repo.preferredCatalogLabel, isNull);
      await subscription.cancel();
    },
  );

  test(
    'remove data includes owned catalogue models and leaves user folders',
    () async {
      final client = CatalogClient();
      final file = File('${root.path}/otzaria/semantic-model-catalog.json');
      final store = SemanticCatalogStore(file, client);
      await store.refresh();
      final owned = Directory(
        '${root.path}/otzaria/${store.preferred!.folder}',
      );
      await markSemanticDirectory(owned.path);
      await File('${owned.path}/model.onnx').writeAsString('model');
      final user = Directory(
        '${root.path}/otzaria/semantic-catalog-user-content',
      );
      await user.create();
      await File('${user.path}/notes.txt').writeAsString('keep');
      final repo = repository(
        FakeBackend(),
        FakeSettingsStore(),
        client,
        FakeLocator(),
        FakeDownloads(),
      );
      await repo.removeData();
      expect(owned.existsSync(), isFalse);
      expect(File('${user.path}/notes.txt').readAsStringSync(), 'keep');
      expect(file.existsSync(), isTrue);
    },
  );
}
