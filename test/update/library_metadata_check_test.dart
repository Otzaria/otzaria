import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/update/library_metadata_check.dart';
import 'package:otzaria/update/library_metadata_service.dart';
import 'package:otzaria/update/library_metadata_store.dart';

const _dir = 'test/update/signature/fixtures/library_metadata';
const _app = '0.9.98.3+809';
final _now = DateTime.utc(2026, 12, 8, 12);

Uint8List _bytes(String name) => File('$_dir/$name').readAsBytesSync();

void main() {
  late Directory temp;
  late String fingerprint;
  late List<Uri> requested;
  late int ledgerRequests;
  late int services;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('library_metadata_check');
    requested = [];
    ledgerRequests = 0;
    services = 0;
    fingerprint =
        (jsonDecode(File('$_dir/vectors.json').readAsStringSync())
                as Map)['fingerprint']
            as String;
  });
  tearDown(() => temp.deleteSync(recursive: true));

  LibraryMetadataCheck check({
    String? tag = _app,
    bool releaseAvailable = true,
    bool ledgerAvailable = true,
    String doc = 'd5',
    bool enabled = true,
    int minimumSequence = 1,
  }) {
    return LibraryMetadataCheck(
      enabled: enabled,
      minimumSequence: minimumSequence,
      installedAppTag: () async => tag,
      releaseBase: 'https://example.invalid/releases/',
      fetchAsset: (url, max) async {
        requested.add(url);
        if (!releaseAvailable) throw const SocketException('offline');
        return switch (url.pathSegments.last) {
          'SHA256SUMS' => _bytes('SHA256SUMS'),
          'SHA256SUMS.asc' => _bytes('SHA256SUMS.asc'),
          'otzaria-release-signing-key.asc' => _bytes('key.asc'),
          'otzaria-release-manifest.json' => _bytes(
            'otzaria-release-manifest.json',
          ),
          _ => throw StateError('unexpected ${url.path}'),
        };
      },
      createService: () async {
        services++;
        return LibraryMetadataService(
          store: LibraryMetadataStateStore(File('${temp.path}/state.json')),
          clock: () => _now,
          pinnedFingerprints: [fingerprint],
          minimumSequence: minimumSequence,
          latestTag: () async => 'meta-5',
          fetch: (url) async {
            ledgerRequests++;
            if (!ledgerAvailable) return null;
            return switch (url.pathSegments.last) {
              'otzaria-library-metadata.json' => _bytes('docs/$doc.json'),
              'otzaria-library-metadata.json.asc' => _bytes(
                'docs/$doc.json.asc',
              ),
              _ => _bytes('key.asc'),
            };
          },
        );
      },
    );
  }

  test('a verified document for the installed release is used', () async {
    final outcome = await check().run();
    expect(outcome.usesPermanentManifestOnly, isFalse);
    expect(outcome.verdict!.allowAutomaticUpdate, isTrue);
    expect(requested.first.path, contains(Uri.encodeComponent(_app)));
    expect(requested.map((url) => url.pathSegments.last).toSet(), {
      'SHA256SUMS',
      'SHA256SUMS.asc',
      'otzaria-release-signing-key.asc',
      'otzaria-release-manifest.json',
    });
  });

  test('an unknown installed tag skips the check without a download', () async {
    final outcome = await check(tag: null).run();
    expect(outcome.fallbackReason, 'no-installed-tag');
    expect(requested, isEmpty);
  });

  test('a ledger without a document uses the permanent manifest', () async {
    final outcome = await check(ledgerAvailable: false).run();
    expect(outcome.usesPermanentManifestOnly, isTrue);
    expect(outcome.fallbackReason, 'no-document');
    expect(
      requested,
      isEmpty,
      reason: 'no release files are needed without an issuance',
    );
  });

  test('a failed release download falls back instead of throwing', () async {
    final outcome = await check(releaseAvailable: false).run();
    expect(outcome.usesPermanentManifestOnly, isTrue);
    expect(outcome.fallbackReason, 'unavailable');
  });

  test('a document bound to another release falls back', () async {
    final outcome = await check(doc: 'd-other-app').run();
    expect(outcome.usesPermanentManifestOnly, isTrue);
    expect(outcome.fallbackReason, isNot('no-document'));
  });

  test('a tampered document falls back and leaves the state alone', () async {
    final outcome = await check(doc: 'd-tampered').run();
    expect(outcome.usesPermanentManifestOnly, isTrue);
    expect(File('${temp.path}/state.json').existsSync(), isFalse);
  });

  test('disabled or unconfigured consumers do no work', () async {
    expect((await check(enabled: false).run()).fallbackReason, 'disabled');
    expect(
      (await check(minimumSequence: 0).run()).fallbackReason,
      'not-configured',
    );
    expect(services, 0);
    expect(requested, isEmpty);
    expect(ledgerRequests, 0);
  });

  test(
    'simultaneous and repeated reads share downloads and service state',
    () async {
      final consumer = check();
      final outcomes = await Future.wait([consumer.run(), consumer.run()]);
      expect(
        outcomes.every((outcome) => !outcome.usesPermanentManifestOnly),
        isTrue,
      );
      expect((await consumer.run()).usesPermanentManifestOnly, isFalse);
      expect(services, 1);
      expect(requested, hasLength(4));
      expect(ledgerRequests, 3);
    },
  );
}
