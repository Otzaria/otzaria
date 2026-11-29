import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/update/signature/openpgp.dart';

/// Real OpenPGP data made by gpg (tool/signing/tests/make_dart_fixtures.sh): a release key
/// pair as the key script produces it, an attacker's pair, a SHA-1 signature, a revoked
/// subkey and a key with two signing subkeys. Only public material is committed.
String _fixture(String name) =>
    File('test/update/signature/fixtures/$name').readAsStringSync();
Uint8List _bytes(String name) =>
    File('test/update/signature/fixtures/$name').readAsBytesSync();
String _fp(String name) => _fixture(name).trim();

void main() {
  final now = DateTime.now().toUtc();
  final sums = _bytes('SHA256SUMS');
  final key = parsePublicKeyBlock(_fixture('release-key.asc'));

  Uint8List sig(String name) =>
      dearmor(_fixture(name), expectedLabel: 'PGP SIGNATURE');

  group('armor', () {
    test('decodes the real signature and checks the CRC', () {
      expect(sig('SHA256SUMS.asc').length, greaterThan(500));
    });

    test('a damaged checksum line is rejected', () {
      final armored = _fixture('SHA256SUMS.asc');
      final lines = armored.split('\n');
      final crc = lines.indexWhere((l) => l.startsWith('=') && l.length == 5);
      lines[crc] = '=AAAA';
      expect(() => dearmor(lines.join('\n')), throwsA(isA<OpenPgpException>()));
    });

    test('a damaged body is rejected by the CRC', () {
      final lines = _fixture('SHA256SUMS.asc').split('\n');
      final i = lines.indexWhere((l) => l.length > 40);
      lines[i] = (lines[i][0] == 'A' ? 'B' : 'A') + lines[i].substring(1);
      expect(() => dearmor(lines.join('\n')), throwsA(isA<OpenPgpException>()));
    });

    test('wrong block type, missing end line, garbage and empty input are rejected', () {
      expect(
        () => dearmor(
          _fixture('SHA256SUMS.asc'),
          expectedLabel: 'PGP PUBLIC KEY BLOCK',
        ),
        throwsA(isA<OpenPgpException>()),
      );
      expect(
        () => dearmor('-----BEGIN PGP SIGNATURE-----\n\nAAAA\n'),
        throwsA(isA<OpenPgpException>()),
      );
      expect(() => dearmor('hello'), throwsA(isA<OpenPgpException>()));
      expect(() => dearmor(''), throwsA(isA<OpenPgpException>()));
      expect(
        () => dearmor(
          '-----BEGIN PGP SIGNATURE-----\n\n!!!!\n-----END PGP SIGNATURE-----\n',
        ),
        throwsA(isA<OpenPgpException>()),
      );
    });
  });

  group('public key', () {
    test('the fingerprint is computed like gpg does', () {
      expect(key.primary.fingerprint, _fp('release-key.fingerprint'));
      expect(key.subkeyFingerprints, hasLength(1));
    });

    test(
      'normalizeFingerprint accepts the common spellings and nothing else',
      () {
        expect(
          normalizeFingerprint(
            'ba07 ea93 92cb 521d a968  a1e3 6715 85e3 827a a8c2',
          ),
          'BA07EA9392CB521DA968A1E3671585E3827AA8C2',
        );
        expect(
          normalizeFingerprint('0xBA07EA9392CB521DA968A1E3671585E3827AA8C2'),
          'BA07EA9392CB521DA968A1E3671585E3827AA8C2',
        );
        for (final bad in ['', 'xyz', 'BA07', 'Z' * 40, 'A' * 41]) {
          expect(
            () => normalizeFingerprint(bad),
            throwsA(isA<OpenPgpException>()),
            reason: bad,
          );
        }
      },
    );

    test('a block without a key or with a truncated packet is an error', () {
      expect(
        () => OpenPgpKeyBundle.parse(Uint8List(0)),
        throwsA(isA<OpenPgpException>()),
      );
      final binary = dearmor(_fixture('release-key.asc'));
      expect(
        () => OpenPgpKeyBundle.parse(Uint8List.sublistView(binary, 0, 200)),
        throwsA(isA<OpenPgpException>()),
      );
    });
  });

  group('detached signature', () {
    test('the release subkey signature verifies', () {
      final info = key.verifyDetached(
        data: sums,
        signature: sig('SHA256SUMS.asc'),
        now: now,
      );
      expect(info.primaryFingerprint, _fp('release-key.fingerprint'));
      expect(info.signerFingerprint, key.subkeyFingerprints.single);
      expect(
        info.signerFingerprint,
        isNot(info.primaryFingerprint),
        reason: 'signed by the subkey, not the certify-only primary',
      );
    });

    test('a binary (.sig) signature verifies too', () {
      key.verifyDetached(
        data: sums,
        signature: _bytes('SHA256SUMS.sig'),
        now: now,
      );
    });

    test('one changed byte in the signed data is rejected', () {
      final tampered = Uint8List.fromList(sums)..[10] ^= 0x01;
      expect(
        () => key.verifyDetached(
          data: tampered,
          signature: sig('SHA256SUMS.asc'),
          now: now,
        ),
        throwsA(isA<OpenPgpException>()),
      );
    });

    test('appended data is rejected', () {
      final longer = Uint8List.fromList([...sums, ...utf8.encode('x')]);
      expect(
        () => key.verifyDetached(
          data: longer,
          signature: sig('SHA256SUMS.asc'),
          now: now,
        ),
        throwsA(isA<OpenPgpException>()),
      );
    });

    test('a signature that does not match the bytes of ANOTHER document is rejected', () {
      final other = _bytes('otzaria-release-assets.json');
      expect(
        () => key.verifyDetached(
          data: other,
          signature: sig('SHA256SUMS.asc'),
          now: now,
        ),
        throwsA(isA<OpenPgpException>()),
      );
    });

    test('a damaged signature body is rejected', () {
      final damaged = Uint8List.fromList(sig('SHA256SUMS.asc'));
      damaged[damaged.length - 20] ^= 0x40;
      expect(
        () => key.verifyDetached(data: sums, signature: damaged, now: now),
        throwsA(isA<OpenPgpException>()),
      );
    });

    test('truncated, empty and trailing-garbage signatures are rejected', () {
      final s = sig('SHA256SUMS.asc');
      expect(
        () => key.verifyDetached(
          data: sums,
          signature: Uint8List.sublistView(s, 0, s.length - 30),
          now: now,
        ),
        throwsA(isA<OpenPgpException>()),
      );
      expect(
        () => key.verifyDetached(data: sums, signature: Uint8List(0), now: now),
        throwsA(isA<OpenPgpException>()),
      );
      expect(
        () => key.verifyDetached(
          data: sums,
          signature: Uint8List.fromList([...s, ...s]),
          now: now,
        ),
        throwsA(isA<OpenPgpException>()),
      );
    });

    test("an attacker's own key signing the same bytes is not this key's signature", () {
      final attacker = parsePublicKeyBlock(_fixture('attacker-key.asc'));
      // valid under the attacker's key...
      attacker.verifyDetached(
        data: sums,
        signature: sig('SHA256SUMS.attacker.asc'),
        now: now,
      );
      // ...and rejected under the real key.
      expect(
        () => key.verifyDetached(
          data: sums,
          signature: sig('SHA256SUMS.attacker.asc'),
          now: now,
        ),
        throwsA(isA<OpenPgpException>()),
      );
      expect(attacker.primary.fingerprint, isNot(key.primary.fingerprint));
    });

    test('a SHA-1 signature is refused even though the key is right', () {
      expect(
        () => key.verifyDetached(
          data: sums,
          signature: sig('SHA256SUMS.sha1.asc'),
          now: now,
        ),
        throwsA(
          predicate((e) => e is OpenPgpException && e.message.contains('weak')),
        ),
      );
    });

    test('a signature from the future is refused', () {
      expect(
        () => key.verifyDetached(
          data: sums,
          signature: sig('SHA256SUMS.asc'),
          now: now.subtract(const Duration(days: 30)),
        ),
        throwsA(isA<OpenPgpException>()),
      );
    });

    test('an expired signing subkey is refused', () {
      expect(
        () => key.verifyDetached(
          data: sums,
          signature: sig('SHA256SUMS.asc'),
          now: now.add(const Duration(days: 800)),
        ),
        throwsA(
          predicate(
            (e) => e is OpenPgpException && e.message.contains('expired'),
          ),
        ),
      );
    });

    test('a revoked signing subkey is refused, even for a signature made before the revocation', () {
      final revoked = parsePublicKeyBlock(_fixture('revoked-subkey-key.asc'));
      expect(
        revoked.primary.fingerprint,
        _fp('revoked-subkey-key.fingerprint'),
      );
      expect(
        () => revoked.verifyDetached(
          data: sums,
          signature: sig('SHA256SUMS.revoked.asc'),
          now: now,
        ),
        throwsA(
          predicate(
            (e) => e is OpenPgpException && e.message.contains('revoked'),
          ),
        ),
      );
    });

    test('rotation: a key with two signing subkeys accepts a signature by the newer one', () {
      final rotated = parsePublicKeyBlock(_fixture('rotation-key.asc'));
      expect(rotated.subkeyFingerprints, hasLength(2));
      final info = rotated.verifyDetached(
        data: sums,
        signature: sig('SHA256SUMS.rotated.asc'),
        now: now,
      );
      expect(info.signerFingerprint, rotated.subkeyFingerprints.last);
    });

    test('the signed assets manifest verifies and names its release tag', () {
      final manifest = _bytes('otzaria-release-assets.json');
      key.verifyDetached(
        data: manifest,
        signature: sig('otzaria-release-assets.json.asc'),
        now: now,
      );
      expect(jsonDecode(utf8.decode(manifest))['releaseTag'], '1.0.0+5');
    });
  });
}
