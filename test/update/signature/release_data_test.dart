import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/update/signature/release_data.dart';
import 'package:otzaria/update/signature/release_verification.dart'
    show ReleaseVerifier;

const _dir = 'test/update/signature/fixtures/release';
Uint8List _bytes(String name) => File('$_dir/$name').readAsBytesSync();
String _fp() => File('$_dir/key.fingerprint').readAsStringSync().trim();
const _tag = '1.0.0+5';
// a fixed clock: the fixtures were signed in November 2026 and their signing subkey lives a year
final _now = DateTime.utc(2026, 11, 30);

Uint8List _json(Map<String, Object?> document) =>
    Uint8List.fromList(utf8.encode(jsonEncode(document)));

Map<String, Object?> _manifest({
  Object? schemaVersion = 1,
  Object? project = 'Otzaria',
  Object? repository = 'Otzaria/otzaria',
  Object? tag = _tag,
  Object? assets,
}) => {
  'schemaVersion': schemaVersion,
  'project': project,
  'repository': repository,
  'releaseTag': tag,
  'assets':
      assets ??
      [
        {'name': 'a.exe', 'sha256': 'a' * 64, 'size': 1},
      ],
};

void expectFailure(
  void Function() run,
  ReleaseVerificationFailure code, {
  String? reason,
}) {
  try {
    run();
  } on ReleaseVerificationException catch (e) {
    expect(e.code, code, reason: '${reason ?? ''} $e');
    return;
  }
  fail('expected ${code.name} ($reason) but nothing was thrown');
}

SignedRelease _verify({
  String sums = 'SHA256SUMS',
  String sumsSig = 'SHA256SUMS.asc',
  String manifest = 'otzaria-release-assets.json',
  String? manifestSig,
  String key = 'key.asc',
  List<String>? pins,
  String? expectedTag = _tag,
  String? installed,
  String repository = 'Otzaria/otzaria',
}) => verifySignedRelease(
  sums: _bytes(sums),
  sumsSignature: _bytes(sumsSig),
  keyBlock: _bytes(key),
  manifest: _bytes(manifest),
  manifestSignature: _bytes(manifestSig ?? '$manifest.asc'),
  pinnedFingerprints: pins ?? [_fp()],
  now: _now,
  expectedTag: expectedTag,
  installedVersion: installed,
  expectedRepository: repository,
);

void main() {
  group('SHA256SUMS parser', () {
    final h = 'a' * 64;
    test('accepts the pipeline format', () {
      expect(parseSums('$h  one.zip\n'), {'one.zip': h});
    });

    test('refuses every trap', () {
      final traps = {
        'CRLF': '$h  one.zip\r\n',
        'no final newline': '$h  one.zip',
        'blank line': '$h  one.zip\n\n',
        'empty': '',
        'NUL': '$h  one\u0000.zip\n',
        'upper-case digest': '${'A' * 64}  one.zip\n',
        'one space': '$h one.zip\n',
        'dot dot': '$h  ..\n',
        'dot': '$h  .\n',
        'separator': '$h  dir/one.zip\n',
        'backslash': '$h  dir\\one.zip\n',
        'space in name': '$h  a b.zip\n',
        'unicode name': '$h  א.zip\n',
        'fullwidth look-alike': '$h  one．zip\n',
        'duplicate': '$h  one.zip\n$h  one.zip\n',
        'duplicate differing only in case': '$h  One.zip\n$h  one.zip\n',
        'binary mode marker': '$h *one.zip\n',
        'too long a name': '$h  ${'x' * 300}\n',
      };
      traps.forEach((label, text) {
        expectFailure(
          () => parseSums(text),
          ReleaseVerificationFailure.malformed,
          reason: label,
        );
      });
    });
  });

  group('signed assets manifest schema', () {
    SignedReleaseManifest parse(Map<String, Object?> document) =>
        SignedReleaseManifest.parse(_json(document));

    test('a valid manifest parses', () {
      final m = parse(_manifest());
      expect(m.releaseTag, _tag);
      expect(m.assets['a.exe']!.size, 1);
    });

    test(
      'a manifest of another project or repository is the wrong release',
      () {
        expectFailure(
          () => parse(_manifest(project: 'Other')),
          ReleaseVerificationFailure.wrongRelease,
        );
        expectFailure(
          () => parse(_manifest(repository: 'mmichaelush/otzaria')),
          ReleaseVerificationFailure.wrongRelease,
        );
        expectFailure(
          () => parse(_manifest(repository: 'otzaria/otzaria')),
          ReleaseVerificationFailure.wrongRelease,
          reason: 'case matters',
        );
      },
    );

    test('a fork can be accepted explicitly', () {
      final m = SignedReleaseManifest.parse(
        _json(_manifest(repository: 'me/fork')),
        expectedRepository: 'me/fork',
      );
      expect(m.repository, 'me/fork');
    });

    test('required fields and types', () {
      final bad = <String, Map<String, Object?>>{
        'schema 2': _manifest(schemaVersion: 2),
        'schema string': _manifest(schemaVersion: '1'),
        'no project': _manifest(project: null)..remove('project'),
        'project not a string': _manifest(project: 7),
        'no repository': _manifest(repository: null)..remove('repository'),
        'tag missing': _manifest(tag: null),
        'tag with slash': _manifest(tag: 'a/b'),
        'tag too long': _manifest(tag: 'x' * 200),
        'no assets': _manifest(assets: <Object?>[]),
        'assets not a list': _manifest(assets: {'a': 1}),
        'asset not an object': _manifest(assets: ['a.exe']),
        'name missing': _manifest(
          assets: [
            {'sha256': 'a' * 64, 'size': 1},
          ],
        ),
        'name traversal': _manifest(
          assets: [
            {'name': '../a.exe', 'sha256': 'a' * 64, 'size': 1},
          ],
        ),
        'name unicode': _manifest(
          assets: [
            {'name': 'א.exe', 'sha256': 'a' * 64, 'size': 1},
          ],
        ),
        'digest upper-case': _manifest(
          assets: [
            {'name': 'a.exe', 'sha256': 'A' * 64, 'size': 1},
          ],
        ),
        'digest short': _manifest(
          assets: [
            {'name': 'a.exe', 'sha256': 'a' * 63, 'size': 1},
          ],
        ),
        'size negative': _manifest(
          assets: [
            {'name': 'a.exe', 'sha256': 'a' * 64, 'size': -1},
          ],
        ),
        'size a double': _manifest(
          assets: [
            {'name': 'a.exe', 'sha256': 'a' * 64, 'size': 1.5},
          ],
        ),
        'size a string': _manifest(
          assets: [
            {'name': 'a.exe', 'sha256': 'a' * 64, 'size': '1'},
          ],
        ),
        'size a bool': _manifest(
          assets: [
            {'name': 'a.exe', 'sha256': 'a' * 64, 'size': true},
          ],
        ),
        'duplicate names': _manifest(
          assets: [
            {'name': 'a.exe', 'sha256': 'a' * 64, 'size': 1},
            {'name': 'a.exe', 'sha256': 'b' * 64, 'size': 1},
          ],
        ),
        'names equal up to case': _manifest(
          assets: [
            {'name': 'a.exe', 'sha256': 'a' * 64, 'size': 1},
            {'name': 'A.exe', 'sha256': 'b' * 64, 'size': 1},
          ],
        ),
        'platform not a string': _manifest(
          assets: [
            {'name': 'a.exe', 'sha256': 'a' * 64, 'size': 1, 'platform': 3},
          ],
        ),
      };
      bad.forEach((label, document) {
        expectFailure(
          () => parse(document),
          ReleaseVerificationFailure.malformed,
          reason: label,
        );
      });
    });

    test('not JSON, not an object, not UTF-8 and oversized input', () {
      for (final bytes in [
        Uint8List.fromList(utf8.encode('{')),
        Uint8List.fromList(utf8.encode('[]')),
        Uint8List.fromList([0xff, 0xfe, 0x00]),
        Uint8List(kMaxSignedListBytes + 1),
      ]) {
        expectFailure(
          () => SignedReleaseManifest.parse(bytes),
          ReleaseVerificationFailure.malformed,
        );
      }
    });
  });

  group('release versions', () {
    int cmp(String a, String b) =>
        ReleaseVersion.tryParse(a)!.compareTo(ReleaseVersion.tryParse(b)!);

    test('order', () {
      expect(cmp('0.9.98.3', '0.9.98.2'), greaterThan(0));
      expect(cmp('0.10.0', '0.9.99.9'), greaterThan(0));
      expect(cmp('v1.0.0+6', '1.0.0+5'), greaterThan(0));
      expect(cmp('1.0.0+5', '1.0.0+5'), 0);
      expect(cmp('1.0', '1.0.0.0'), 0);
    });

    test('garbage is not a version', () {
      for (final t in ['', 'latest', '1', '1.0.0-beta', '1..2', 'a.b.c']) {
        expect(ReleaseVersion.tryParse(t), isNull, reason: t);
      }
    });
  });

  group('a whole signed release (real OpenPGP fixtures)', () {
    test('the good release verifies', () {
      final release = _verify();
      expect(release.releaseTag, _tag);
      expect(release.signerFingerprint, _fp());
      expect(
        release
            .expectedFile(
              'otzaria-windows.exe',
              platforms: ['windows'],
              architectures: ['x64'],
            )
            .size,
        27,
      );
    });

    test('REPLAY: the manifest of an older release under a newer tag', () {
      expectFailure(
        () => _verify(manifest: 'otzaria-release-assets.old.json'),
        ReleaseVerificationFailure.wrongRelease,
      );
    });

    test('ROLLBACK: a release that is not newer than the installed one', () {
      expectFailure(
        () => _verify(installed: '1.0.0+5'),
        ReleaseVerificationFailure.rollback,
        reason: 'same version',
      );
      expectFailure(
        () => _verify(installed: '1.2.0'),
        ReleaseVerificationFailure.rollback,
        reason: 'installed is newer',
      );
      expectFailure(
        () => _verify(installed: 'not-a-version'),
        ReleaseVerificationFailure.malformed,
      );
      expect(_verify(installed: '1.0.0+4').releaseTag, _tag);
      expect(_verify(installed: '0.9.98.3').releaseTag, _tag);
    });

    test('a validly signed manifest of another repository or product', () {
      expectFailure(
        () => _verify(manifest: 'otzaria-release-assets.wrongrepo.json'),
        ReleaseVerificationFailure.wrongRelease,
      );
      expectFailure(
        () => _verify(manifest: 'otzaria-release-assets.wrongproject.json'),
        ReleaseVerificationFailure.wrongRelease,
      );
    });

    test('the manifest and SHA256SUMS must agree', () {
      expectFailure(
        () => _verify(manifest: 'otzaria-release-assets.disagree.json'),
        ReleaseVerificationFailure.mismatch,
      );
      expectFailure(
        () => _verify(manifest: 'otzaria-release-assets.notlisted.json'),
        ReleaseVerificationFailure.mismatch,
      );
    });

    test('keys and signatures', () {
      expectFailure(
        () => _verify(sumsSig: 'SHA256SUMS.attacker.asc'),
        ReleaseVerificationFailure.badSignature,
      );
      expectFailure(
        () => _verify(key: 'attacker-key.asc'),
        ReleaseVerificationFailure.untrustedKey,
      );
      expectFailure(
        () => _verify(pins: const []),
        ReleaseVerificationFailure.untrustedKey,
        reason: 'no pinned key must never mean trusted',
      );
    });

    test('the signature of one list does not cover the other', () {
      expectFailure(
        () => _verify(manifestSig: 'SHA256SUMS.asc'),
        ReleaseVerificationFailure.badSignature,
      );
    });

    test('WRONG ARCHITECTURE / PLATFORM / UNLISTED FILE', () {
      final release = _verify();
      expectFailure(
        () => release.expectedFile(
          'otzaria-windows_arm64.exe',
          architectures: ['x64'],
        ),
        ReleaseVerificationFailure.mismatch,
        reason: 'arm64 installer on x64',
      );
      expectFailure(
        () => release.expectedFile(
          'otzaria-windows.exe',
          architectures: ['arm64'],
        ),
        ReleaseVerificationFailure.mismatch,
        reason: 'x64 installer on arm64',
      );
      expectFailure(
        () => release.expectedFile('otzaria-windows.exe', platforms: ['linux']),
        ReleaseVerificationFailure.mismatch,
      );
      expectFailure(
        () => release.expectedFile('surprise.exe'),
        ReleaseVerificationFailure.mismatch,
      );
      expectFailure(
        () => release.expectedFile('OTZARIA-WINDOWS.EXE'),
        ReleaseVerificationFailure.mismatch,
        reason: 'name lookups are exact',
      );
      expect(
        release
            .expectedFile(
              'otzaria-windows_arm64.exe',
              architectures: ['arm64', 'x64'],
            )
            .name,
        'otzaria-windows_arm64.exe',
      );
    });
  });

  group('legacy manifest cross-check', () {
    test('agrees with the signed sums', () {
      final sums = _verify().sums;
      final report = crossCheckLegacyManifest(
        _bytes('otzaria-release-manifest.json'),
        sums,
        releaseTag: _tag,
      );
      expect(report.checked, 3);
      expect(report.external, ['zmanenu.zip']);
    });

    test('a digest that disagrees is refused', () {
      expectFailure(
        () => crossCheckLegacyManifest(
          _bytes('otzaria-release-manifest.tampered.json'),
          _verify().sums,
          releaseTag: _tag,
        ),
        ReleaseVerificationFailure.mismatch,
      );
    });

    test('another release, unknown schema, garbage', () {
      final sums = _verify().sums;
      expectFailure(
        () => crossCheckLegacyManifest(
          _bytes('otzaria-release-manifest.json'),
          sums,
          releaseTag: '2.0.0',
        ),
        ReleaseVerificationFailure.wrongRelease,
      );
      expectFailure(
        () => crossCheckLegacyManifest(
          Uint8List.fromList(utf8.encode('{"schemaVersion":9}')),
          sums,
          releaseTag: _tag,
        ),
        ReleaseVerificationFailure.malformed,
      );
    });
  });

  group('ReleaseVerifier: installed version and architecture', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('rv_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    ReleaseVerifier verifier({String? installed}) => ReleaseVerifier(
      releaseTag: _tag,
      releaseAssets: [
        for (final n in [
          'SHA256SUMS',
          'SHA256SUMS.asc',
          'otzaria-release-signing-key.asc',
          'otzaria-release-assets.json',
          'otzaria-release-assets.json.asc',
        ])
          {'name': n, 'browser_download_url': 'https://x.invalid/$n'},
      ],
      fetch: (url, {required maxBytes}) async => _bytes(
        url.pathSegments.last == 'otzaria-release-signing-key.asc'
            ? 'key.asc'
            : url.pathSegments.last,
      ),
      pinnedFingerprints: [_fp()],
      installedVersion: installed,
    );

    test('an arm64 installer is refused when x64 is needed', () async {
      final file = File('${tmp.path}/otzaria-windows_arm64.exe')
        ..writeAsBytesSync(_bytes('otzaria-windows_arm64.exe'));
      await expectLater(
        verifier().verifyFile(
          file,
          'otzaria-windows_arm64.exe',
          architectures: ['x64'],
        ),
        throwsA(
          isA<ReleaseVerificationException>().having(
            (e) => e.code,
            'code',
            ReleaseVerificationFailure.mismatch,
          ),
        ),
      );
      final ok = await verifier().verifyFile(
        file,
        'otzaria-windows_arm64.exe',
        architectures: ['arm64'],
      );
      expect(ok!.size, file.lengthSync());
    });

    test('a rollback is refused before any file is looked at', () async {
      final file = File('${tmp.path}/otzaria-windows.exe')
        ..writeAsBytesSync(_bytes('otzaria-windows.exe'));
      await expectLater(
        verifier(installed: '1.0.0+9').verifyFile(file, 'otzaria-windows.exe'),
        throwsA(
          isA<ReleaseVerificationException>().having(
            (e) => e.code,
            'code',
            ReleaseVerificationFailure.rollback,
          ),
        ),
      );
    });

    test('another VERSION of a signed file (same name, other bytes)', () async {
      final file = File('${tmp.path}/otzaria-windows.exe')
        ..writeAsStringSync('windows x64 installer OLD');
      await expectLater(
        verifier().verifyFile(file, 'otzaria-windows.exe'),
        throwsA(
          isA<ReleaseVerificationException>().having(
            (e) => e.code,
            'code',
            ReleaseVerificationFailure.mismatch,
          ),
        ),
      );
    });

    test('the verified identity carries the signed size', () async {
      final file = File('${tmp.path}/otzaria-windows.exe')
        ..writeAsBytesSync(_bytes('otzaria-windows.exe'));
      expect(
        (await verifier().verifyFile(file, 'otzaria-windows.exe'))!.size,
        27,
      );
    });
  });
}
