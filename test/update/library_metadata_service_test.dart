import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/update/library_metadata_service.dart';
import 'package:otzaria/update/library_metadata_store.dart';
import 'package:otzaria/update/signature/library_metadata.dart';

const _dir = 'test/update/signature/fixtures/library_metadata';
const _app = '0.9.98.3+809';
final _d0 = DateTime.utc(2026, 12, 8, 12);

Uint8List _bytes(String name) => File('$_dir/$name').readAsBytesSync();

LibraryMetadataBundle _bundle(String doc) => LibraryMetadataBundle(
  document: _bytes('docs/$doc.json'),
  signature: _bytes('docs/$doc.json.asc'),
  key: _bytes('key.asc'),
);

void main() {
  late Directory temp;
  late LibraryMetadataStateStore store;
  late String fingerprint;
  late PermanentReleaseFiles release;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('library_metadata_test');
    store = LibraryMetadataStateStore(
      File('${temp.path}/state/library_metadata_state.json'),
    );
    fingerprint =
        (jsonDecode(File('$_dir/vectors.json').readAsStringSync())
                as Map)['fingerprint']
            as String;
    release = PermanentReleaseFiles(
      appTag: _app,
      sums: _bytes('SHA256SUMS'),
      sumsSignature: _bytes('SHA256SUMS.asc'),
      sumsKey: _bytes('key.asc'),
      manifest: _bytes('otzaria-release-manifest.json'),
    );
  });
  tearDown(() => temp.deleteSync(recursive: true));

  LibraryMetadataService service({
    DateTime? now,
    LibraryMetadataFetch? fetch,
    LibraryMetadataLatestTag? latestTag,
    int minimumSequence = 1,
  }) => LibraryMetadataService(
    store: store,
    fetch: fetch,
    latestTag: latestTag ?? (fetch == null ? null : () async => 'meta-5'),
    clock: () => now ?? _d0,
    pinnedFingerprints: [fingerprint],
    minimumSequence: minimumSequence,
  );

  test('a fresh issuance is used online and its state is persisted', () async {
    final urls = <String>[];
    final outcome = await service(
      fetch: (url) async {
        urls.add(url.toString());
        final doc = _bundle('d5');
        return switch (url.pathSegments.last) {
          'otzaria-library-metadata.json' => doc.document,
          'otzaria-library-metadata.json.asc' => doc.signature,
          _ => doc.key,
        };
      },
    ).resolve(release);
    expect(outcome.usesPermanentManifestOnly, isFalse);
    expect(outcome.verdict!.allowAutomaticUpdate, isTrue);
    expect(
      urls.first,
      startsWith(
        'https://github.com/Otzaria/otzaria-library-metadata/releases/download/meta-5/',
      ),
    );
    expect(urls, hasLength(3));
    expect(urls.map((u) => Uri.parse(u).pathSegments[4]).toSet(), {
      'meta-5',
    }, reason: 'all three files come from the one resolved tag');
    expect((await store.read(_app))!.sequence, 5);
  });

  test('a release without ledger entries keeps working from the permanent manifest', () async {
    for (final fetch in <LibraryMetadataFetch>[
      (_) async => null,
      (_) async => throw const SocketException('offline'),
    ]) {
      final outcome = await service(fetch: fetch).resolve(release);
      expect(outcome.usesPermanentManifestOnly, isTrue);
      expect(outcome.fallbackReason, 'no-document');
    }
    expect(await store.read(_app), isNull);
  });

  test(
    'an unconfigured service never downloads or permits automatic use',
    () async {
      var calls = 0;
      final unconfigured = service(
        minimumSequence: 0,
        latestTag: () async {
          calls++;
          return 'meta-5';
        },
        fetch: (_) async {
          calls++;
          return null;
        },
      );
      expect(await unconfigured.fetchLatest(), isNull);
      expect(
        (await unconfigured.resolve(
          release,
          bundle: _bundle('d5'),
        )).fallbackReason,
        'not-configured',
      );
      expect(calls, 0);
      expect(await store.read(_app), isNull);
      final offline = await unconfigured.resolve(
        release,
        bundle: _bundle('d5'),
        offline: true,
      );
      expect(offline.verdict!.allowAutomaticUpdate, isFalse);
    },
  );

  test('rollback is refused and the stored state is not lowered', () async {
    expect(
      (await service().resolve(release, bundle: _bundle('d7-update'))).verdict,
      isNotNull,
    );
    final outcome = await service().resolve(release, bundle: _bundle('d5'));
    expect(outcome.fallbackReason, 'rollback');
    expect((await store.read(_app))!.sequence, 7);
  });

  test(
    'a damaged state file is treated as empty and the floor still applies',
    () async {
      await store.file.parent.create(recursive: true);
      await store.file.writeAsString('{not json');
      expect(await store.read(_app), isNull);
      final outcome = await service(minimumSequence: 6)
          .resolve(release, bundle: _bundle('d5'));
      expect(outcome.fallbackReason, 'below-floor');
    },
  );

  test('an expired document is ignored online and leaves no state', () async {
    final outcome = await service(now: _d0.add(const Duration(days: 15)))
        .resolve(release, bundle: _bundle('d5'));
    expect(outcome.fallbackReason, 'expired');
    expect(await store.read(_app), isNull);
  });

  test('offline without a document never touches the network', () async {
    var called = false;
    final outcome = await service(
      fetch: (_) async {
        called = true;
        return null;
      },
    ).resolve(release, offline: true);
    expect(called, isFalse);
    expect(outcome.fallbackReason, 'no-document');
  });

  test('offline never claims freshness; an expired copy carries a warning and is not automatic', () async {
    final fresh = await service().resolve(
      release,
      bundle: _bundle('d5'),
      offline: true,
    );
    expect(
      fresh.verdict!.freshness,
      LibraryMetadataFreshness.unverifiedOffline,
    );
    expect(fresh.verdict!.allowAutomaticUpdate, isFalse);
    expect(fresh.warning, isNull);
    final stale = await service(now: _d0.add(const Duration(days: 40)))
        .resolve(release, bundle: _bundle('d5'), offline: true);
    expect(stale.verdict!.freshness, LibraryMetadataFreshness.staleOffline);
    expect(stale.verdict!.allowAutomaticUpdate, isFalse);
    expect(stale.warning, kLibraryMetadataStaleWarning);
  });

  test('state is kept per application release and is never lowered', () async {
    LibraryMetadataState state(int sequence) => LibraryMetadataState(
      sequence: sequence,
      documentDigest: 'a' * 64,
      contentDigest: 'b' * 64,
      notAfter: '2026-12-22T12:00:00Z',
      highWaterIssuedAt: '2026-12-08T12:00:00Z',
    );
    await store.write('A', state(4));
    await store.write('B', state(9));
    expect((await store.read('A'))!.sequence, 4);
    expect((await store.read('B'))!.sequence, 9);
    await expectLater(store.write('B', state(8)), throwsStateError);
    expect((await store.read('B'))!.sequence, 9);
    final onDisk = jsonDecode(await store.file.readAsString()) as Map;
    expect(onDisk['schemaVersion'], 1);
    expect((onDisk['releases'] as Map).keys, containsAll(['A', 'B']));
  });

  test('the tag is resolved once; a tag that differs from the signed sequence is refused', () async {
    var resolved = 0;
    final doc = _bundle('d5');
    final outcome = await service(
      latestTag: () async {
        resolved++;
        return 'meta-9';
      },
      fetch: (url) async => switch (url.pathSegments.last) {
        'otzaria-library-metadata.json' => doc.document,
        'otzaria-library-metadata.json.asc' => doc.signature,
        _ => doc.key,
      },
    ).resolve(release);
    expect(resolved, 1);
    expect(outcome.fallbackReason, 'tag-mismatch');
    expect(await store.read(_app), isNull);
  });

  test('an unresolvable or malformed latest tag downloads nothing', () async {
    var fetched = false;
    for (final tag in <String?>[null, 'latest', 'meta-0', '../meta-1']) {
      final outcome = await service(
        latestTag: () async => tag,
        fetch: (_) async {
          fetched = true;
          return null;
        },
      ).resolve(release);
      expect(outcome.fallbackReason, 'no-document');
    }
    expect(fetched, isFalse);
  });

  test(
    'a state that cannot be persisted never lets the document drive an update',
    () async {
      store.beforeRename = () async =>
          throw const FileSystemException('disk full');
      final outcome = await service().resolve(release, bundle: _bundle('d5'));
      expect(outcome.usesPermanentManifestOnly, isTrue);
      expect(outcome.fallbackReason, 'state-unwritable');
      expect(outcome.verdict, isNull);
      expect(await store.read(_app), isNull);
      store.beforeRename = null;
      expect(
        (await service().resolve(
          release,
          bundle: _bundle('d5'),
        )).verdict!.allowAutomaticUpdate,
        isTrue,
      );
    },
  );

  test('every fallback leaves the accepted sequence in place and never offers automatic use', () async {
    await service().resolve(release, bundle: _bundle('d7-update'));
    final cases = <String, Future<LibraryMetadataOutcome>>{
      'rollback': service().resolve(release, bundle: _bundle('d5')),
      'tampered': service().resolve(release, bundle: _bundle('d-tampered')),
      'other-app': service().resolve(release, bundle: _bundle('d-other-app')),
      'no-document': service(fetch: (_) async => null).resolve(release),
      'expired': service(now: _d0.add(const Duration(days: 40)))
          .resolve(release, bundle: _bundle('d7-update')),
    };
    for (final entry in cases.entries) {
      final outcome = await entry.value;
      expect(outcome.usesPermanentManifestOnly, isTrue, reason: entry.key);
      expect(outcome.verdict, isNull, reason: entry.key);
      expect((await store.read(_app))!.sequence, 7, reason: entry.key);
    }
  });

  test(
    'a competing reader verifies against the newly committed sequence',
    () async {
      final entered = Completer<void>();
      final releaseWrite = Completer<void>();
      store.beforeRename = () {
        entered.complete();
        return releaseWrite.future;
      };
      final newer = service().resolve(release, bundle: _bundle('d7-update'));
      await entered.future;
      final other = LibraryMetadataService(
        store: LibraryMetadataStateStore(store.file),
        clock: () => _d0,
        pinnedFingerprints: [fingerprint],
        minimumSequence: 1,
      );
      final older = other.resolve(release, bundle: _bundle('d5'));
      releaseWrite.complete();
      expect((await newer).verdict?.document?.sequence, 7);
      expect((await older).fallbackReason, 'rollback');
      expect((await store.read(_app))!.sequence, 7);
    },
  );

  test(
    'the issuance files are fetched concurrently and cached by their fixed tag',
    () async {
      var tagReads = 0;
      var downloads = 0;
      final allStarted = Completer<void>();
      final releaseFiles = Completer<void>();
      final bundle = _bundle('d5');
      var now = _d0;
      final resolver = LibraryMetadataService(
        store: store,
        clock: () => now,
        pinnedFingerprints: [fingerprint],
        minimumSequence: 1,
        latestTag: () async {
          tagReads++;
          return 'meta-5';
        },
        fetch: (url) async {
          downloads++;
          if (downloads == 3) allStarted.complete();
          await releaseFiles.future;
          return switch (url.pathSegments.last) {
            kLibraryMetadataAsset => bundle.document,
            kLibraryMetadataSignatureAsset => bundle.signature,
            kLibraryMetadataKeyAsset => bundle.key,
            _ => throw StateError('unexpected asset'),
          };
        },
      );
      final pending = resolver.resolve(release);
      try {
        await allStarted.future.timeout(const Duration(seconds: 5));
      } finally {
        releaseFiles.complete();
      }
      expect((await pending).verdict, isNotNull);
      expect((await resolver.resolve(release)).verdict, isNotNull);
      expect((tagReads, downloads), (1, 3));
      now = _d0.add(const Duration(days: 15));
      expect((await resolver.resolve(release)).fallbackReason, 'expired');
      expect(
        (tagReads, downloads),
        (2, 3),
        reason: 'cached bytes still undergo time and state checks',
      );
    },
  );
}
