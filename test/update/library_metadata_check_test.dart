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

  setUp(() {
    temp = Directory.systemTemp.createTempSync('library_metadata_check');
    requested = [];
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
  }) {
    return LibraryMetadataCheck(
      installedAppTag: () async => tag,
      releaseBase: 'https://example.invalid/releases/',
      fetchAsset: (url, max) async {
        requested.add(url);
        if (!releaseAvailable) throw const SocketException('offline');
        return switch (url.pathSegments.last) {
          'SHA256SUMS' => _bytes('SHA256SUMS'),
          'SHA256SUMS.asc' => _bytes('SHA256SUMS.asc'),
          'otzaria-release-signing-key.asc' => _bytes('key.asc'),
          'otzaria-release-assets.json' => _bytes(
            'otzaria-release-manifest.json',
          ),
          _ => throw StateError('unexpected ${url.path}'),
        };
      },
      createService: () async => LibraryMetadataService(
        store: LibraryMetadataStateStore(File('${temp.path}/state.json')),
        clock: () => _now,
        pinnedFingerprints: [fingerprint],
        latestTag: () async => 'meta-5',
        fetch: (url) async {
          if (!ledgerAvailable) return null;
          return switch (url.pathSegments.last) {
            'otzaria-library-metadata.json' => _bytes('docs/$doc.json'),
            'otzaria-library-metadata.json.asc' => _bytes(
              'docs/$doc.json.asc',
            ),
            _ => _bytes('key.asc'),
          };
        },
      ),
    );
  }

  test('a verified document for the installed release is used', () async {
    final outcome = await check().run();
    expect(outcome.usesPermanentManifestOnly, isFalse);
    expect(outcome.verdict!.allowAutomaticUpdate, isTrue);
    expect(requested.first.path, contains(Uri.encodeComponent(_app)));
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
}
