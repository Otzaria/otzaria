import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/update/signature/openpgp.dart';
import 'package:otzaria/update/signature/release_verification.dart';

const _dir = 'test/update/signature/fixtures/release';
Uint8List _bytes(String name) => File('$_dir/$name').readAsBytesSync();
String _fp(String name) => File('$_dir/$name').readAsStringSync().trim();

const _tag = '1.0.0+5';
final _fixtureTime = DateTime.utc(2026, 11, 30);

/// A fake GitHub release whose asset files are fixture files; [overrides] replaces the
/// content served under an asset name, [missing] hides an asset.
class _Release {
  _Release({
    Map<String, Uint8List> overrides = const {},
    Set<String> missing = const {},
  }) : overrides = Map.of(overrides),
       missing = Set.of(missing);

  final Map<String, Uint8List> overrides;
  final Set<String> missing;
  final Map<String, int> fetches = {};

  static const names = {
    'SHA256SUMS': 'SHA256SUMS',
    'SHA256SUMS.asc': 'SHA256SUMS.asc',
    'otzaria-release-signing-key.asc': 'key.asc',
    'otzaria-release-assets.json': 'otzaria-release-assets.json',
    'otzaria-release-assets.json.asc': 'otzaria-release-assets.json.asc',
  };

  List<Map<String, dynamic>> get assets => [
    for (final name in names.keys)
      if (!missing.contains(name))
        {'name': name, 'browser_download_url': 'https://example.invalid/$name'},
  ];

  Future<Uint8List> fetch(Uri url, {required int maxBytes}) async {
    final name = url.pathSegments.last;
    fetches[name] = (fetches[name] ?? 0) + 1;
    final data = overrides[name] ?? _bytes(names[name]!);
    if (data.length > maxBytes) throw StateError('too large');
    return data;
  }

  ReleaseVerifier verifier({
    List<String>? pins,
    String tag = _tag,
    DateTime? now,
  }) => ReleaseVerifier(
    releaseTag: tag,
    releaseAssets: assets,
    fetch: fetch,
<<<<<<< upstream/dev
    pinnedFingerprints: pins ?? [_fp('release-key.fingerprint')],
    now: () => now ?? _fixtureTime,
=======
    pinnedFingerprints: pins ?? [_fp('key.fingerprint')],
    now: now == null ? null : () => now,
>>>>>>> f259ec1fc
  );
}

Future<void> expectFailure(
  Future<void> Function() run,
  ReleaseVerificationFailure code,
) async {
  try {
    await run();
  } on ReleaseVerificationException catch (e) {
    expect(e.code, code, reason: e.toString());
    expect(e.userMessageHe, isNotEmpty);
    expect(e.userMessageEn, isNotEmpty);
    return;
  }
  fail('expected ReleaseVerificationException($code) but nothing was thrown');
}

void main() {
  late Directory tmp;
  late File installer;
  late File delta;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('release_verify_');
    installer = File('${tmp.path}/otzaria-windows.exe')
      ..writeAsBytesSync(_bytes('otzaria-windows.exe'));
    delta = File('${tmp.path}/delta.zip')
      ..writeAsBytesSync(
        _bytes('otzaria-update-windows-x64-0_9_0-to-1_0_0-5.zip'),
      );
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  group('not configured (no pinned key yet)', () {
    test('verification is a no-op and downloads nothing', () async {
      final release = _Release();
      final verifier = release.verifier(pins: const []);
      expect(verifier.enforced, isFalse);
      await verifier.verifyRelease();
      installer.writeAsBytesSync([
        1,
        2,
        3,
      ]); // even a wrong file passes: nothing can be checked
      await verifier.verifyFile(installer, 'otzaria-windows.exe');
      expect(release.fetches, isEmpty);
    });
  });

  group('enforced', () {
    test('a correctly signed release and file verify', () async {
      final release = _Release();
      final verifier = release.verifier();
      expect(verifier.enforced, isTrue);
      await verifier.verifyFile(installer, 'otzaria-windows.exe');
      await verifier.verifyFile(
        delta,
        'otzaria-update-windows-x64-0_9_0-to-1_0_0-5.zip',
      );
    });

    test(
      'the signed files are downloaded once for any number of files',
      () async {
        final release = _Release();
        final verifier = release.verifier();
        await verifier.verifyFile(installer, 'otzaria-windows.exe');
        await verifier.verifyFile(
          delta,
          'otzaria-update-windows-x64-0_9_0-to-1_0_0-5.zip',
        );
        await verifier.verifyRelease();
        expect(
          release.fetches.values.every((n) => n == 1),
          isTrue,
          reason: '${release.fetches}',
        );
      },
    );

    test('a file changed after signing is refused', () async {
      installer.writeAsBytesSync([...installer.readAsBytesSync(), 0]);
      await expectFailure(
        () => _Release().verifier().verifyFile(
          installer,
          'otzaria-windows.exe',
        ),
        ReleaseVerificationFailure.mismatch,
      );
    });

    test('a file that the signed list does not contain is refused', () async {
      await expectFailure(
        () => _Release().verifier().verifyFile(installer, 'surprise.exe'),
        ReleaseVerificationFailure.mismatch,
      );
    });

    test('a file swapped for another listed file is refused', () async {
      await expectFailure(
        () => _Release().verifier().verifyFile(
          delta,
          'otzaria-windows.exe',
        ),
        ReleaseVerificationFailure.mismatch,
      );
    });

    test(
      'a deleted SHA256SUMS.asc cannot be used to skip verification',
      () async {
        await expectFailure(
          () =>
              _Release(missing: {'SHA256SUMS.asc'})
                  .verifier()
                  .verifyFile(installer, 'otzaria-windows.exe'),
          ReleaseVerificationFailure.unsigned,
        );
      },
    );

    test('every missing signing asset blocks the update', () async {
      for (final name in _Release.names.keys) {
        await expectFailure(
          () =>
              _Release(missing: {name})
                  .verifier()
                  .verifyFile(installer, 'otzaria-windows.exe'),
          ReleaseVerificationFailure.unsigned,
        );
      }
    });

    test('a changed SHA256SUMS no longer matches its signature', () async {
      final forged = Uint8List.fromList(_bytes('SHA256SUMS'))
        ..[0] = '0'.codeUnitAt(0);
      await expectFailure(
        () =>
            _Release(overrides: {'SHA256SUMS': forged})
                .verifier()
                .verifyFile(installer, 'otzaria-windows.exe'),
        ReleaseVerificationFailure.badSignature,
      );
    });

    test(
      'a signature by an attacker key over the same bytes is refused',
      () async {
        await expectFailure(
          () => _Release(
            overrides: {'SHA256SUMS.asc': _bytes('SHA256SUMS.attacker.asc')},
          ).verifier().verifyFile(installer, 'otzaria-windows.exe'),
          ReleaseVerificationFailure.badSignature,
        );
      },
    );

    test(
      "an attacker's own key shipped with the release is not the pinned key",
      () async {
        await expectFailure(
          () => _Release(
            overrides: {
              'otzaria-release-signing-key.asc': _bytes('attacker-key.asc'),
              'SHA256SUMS.asc': _bytes('SHA256SUMS.attacker.asc'),
            },
          ).verifier().verifyFile(installer, 'otzaria-windows.exe'),
          ReleaseVerificationFailure.untrustedKey,
        );
      },
    );

    test(
      'the right key but pinned to another fingerprint is refused',
      () async {
        await expectFailure(
          () => _Release()
              .verifier(pins: [_fp('attacker-key.fingerprint')])
              .verifyFile(installer, 'otzaria-windows.exe'),
          ReleaseVerificationFailure.untrustedKey,
        );
      },
    );

    test('the pinned fingerprint is what matters: during migration either of two works', () async {
      final verifier = _Release().verifier(
        pins: [_fp('attacker-key.fingerprint'), _fp('key.fingerprint')],
      );
      await verifier.verifyFile(installer, 'otzaria-windows.exe');
    });

    test(
      'signed files of an OLDER release replayed under a newer tag are refused',
      () async {
        await expectFailure(
          () => _Release(
            overrides: {
              'otzaria-release-assets.json': _bytes(
                'otzaria-release-assets.old.json',
              ),
              'otzaria-release-assets.json.asc': _bytes(
                'otzaria-release-assets.old.json.asc',
              ),
            },
          ).verifier().verifyFile(installer, 'otzaria-windows.exe'),
          ReleaseVerificationFailure.wrongRelease,
        );
      },
    );

    test('the release tag must match the signed manifest', () async {
      await expectFailure(
        () => _Release()
            .verifier(tag: '2.0.0+9')
            .verifyFile(installer, 'otzaria-windows.exe'),
        ReleaseVerificationFailure.wrongRelease,
      );
    });

    test('an expired signing key is refused', () async {
      await expectFailure(
        () => _Release()
            .verifier(
<<<<<<< upstream/dev
              now: _fixtureTime.add(const Duration(days: 800)),
=======
              now: DateTime.now().toUtc().add(const Duration(days: 8000)),
>>>>>>> f259ec1fc
            )
            .verifyFile(installer, 'otzaria-windows.exe'),
        ReleaseVerificationFailure.badSignature,
      );
    });

    test(
      'a network failure is reported as such, not as a silent pass',
      () async {
        final verifier = ReleaseVerifier(
          releaseTag: _tag,
          releaseAssets: _Release().assets,
          fetch: (url, {required maxBytes}) async =>
              throw const SocketException('offline'),
          pinnedFingerprints: [_fp('key.fingerprint')],
        );
        await expectFailure(
          () => verifier.verifyFile(installer, 'otzaria-windows.exe'),
          ReleaseVerificationFailure.network,
        );
      },
    );

    test('a garbage key block is refused as untrusted', () async {
      await expectFailure(
        () => _Release(
          overrides: {
            'otzaria-release-signing-key.asc': Uint8List.fromList(
              'not a key'.codeUnits,
            ),
          },
        ).verifier().verifyFile(installer, 'otzaria-windows.exe'),
        ReleaseVerificationFailure.untrustedKey,
      );
    });
  });

  group('parseSums', () {
    test('accepts sha256sum output', () {
      final sums = parseSums('${'a' * 64}  one.zip\n${'b' * 64}  two+3.exe\n');
      expect(sums, {'one.zip': 'a' * 64, 'two+3.exe': 'b' * 64});
    });

    test('rejects malformed lines, path tricks and duplicates', () {
      for (final bad in [
        '${'a' * 63}  x.zip',
        '${'A' * 64}  x.zip',
        '${'a' * 64} x.zip',
        '${'a' * 64}  ../x',
        '${'a' * 64}  a b',
        '${'a' * 64}  a.zip\n${'b' * 64}  a.zip',
        '${'a' * 64}  ..',
      ]) {
        expect(
          () => parseSums(bad),
          throwsA(isA<ReleaseVerificationException>()),
          reason: bad,
        );
      }
    });
  });

  group('fetchSmallFile', () {
    late HttpServer server;
    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        if (request.uri.path == '/big') {
          request.response.add(Uint8List(5000));
        } else if (request.uri.path == '/ok') {
          request.response.write('hello');
        } else {
          request.response.statusCode = 404;
        }
        request.response.close();
      });
    });
    tearDown(() => server.close(force: true));

    test(
      'returns the bytes, refuses oversize bodies and non-200 answers',
      () async {
        final base = 'http://127.0.0.1:${server.port}';
        expect(
          String.fromCharCodes(
            await fetchSmallFile(Uri.parse('$base/ok'), maxBytes: 100),
          ),
          'hello',
        );
        await expectFailure(
          () => fetchSmallFile(Uri.parse('$base/big'), maxBytes: 100),
          ReleaseVerificationFailure.badSignature,
        );
        await expectFailure(
          () => fetchSmallFile(Uri.parse('$base/missing'), maxBytes: 100),
          ReleaseVerificationFailure.network,
        );
      },
    );
  });

  test('sha256OfFile streams the right digest', () async {
    final file = File('${tmp.path}/x')..writeAsStringSync('abc');
    expect(
      await sha256OfFile(file),
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
  });

  test('OpenPgpException is not swallowed into a pass', () {
    expect(
      () => normalizeFingerprint('nope'),
      throwsA(isA<OpenPgpException>()),
    );
  });
}
