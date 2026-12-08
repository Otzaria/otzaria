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
    int minimumSequence = 0,
  }) => LibraryMetadataService(
    store: store,
    fetch: fetch,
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
        'https://github.com/Otzaria/otzaria-library-metadata/releases/latest/download/',
      ),
    );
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
}
