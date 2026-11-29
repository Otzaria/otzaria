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

// GnuPG writes these fixtures with legacy-format, definite-length headers.
List<Uint8List> _keyPackets(String name) {
  final bytes = dearmor(_fixture(name));
  final packets = <Uint8List>[];
  var start = 0;
  while (start < bytes.length) {
    final lengthBytes = 1 << (bytes[start] & 3);
    var size = 0;
    for (var i = start + 1; i <= start + lengthBytes; i++) {
      size = (size << 8) | bytes[i];
    }
    final end = start + 1 + lengthBytes + size;
    packets.add(Uint8List.sublistView(bytes, start, end));
    start = end;
  }
  return packets;
}

void main() {
<<<<<<< upstream/dev
  final now = DateTime.utc(2026, 11, 30);
=======
  // The fixtures were signed at epoch 1795945182 (2026-11-29) and their signing subkey lives
  // one year: a pinned clock keeps these tests valid after the fixtures' expiry.
  final now = DateTime.fromMillisecondsSinceEpoch(
    (1795945182 + 3600) * 1000,
    isUtc: true,
  );
>>>>>>> f259ec1fc
  final sums = _bytes('SHA256SUMS');
  final key = parsePublicKeyBlock(_fixture('release-key.asc'), now: now);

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

    test('an unpinned primary is rejected before reading its signatures', () {
      final block = Uint8List.fromList([
        ..._keyPackets('release-key.asc').first,
        0xC2, 0, // Empty signature packet.
      ]);
      expect(
        () => OpenPgpKeyBundle.parse(
          block,
          pinnedFingerprints: {_fp('attacker-key.fingerprint')},
          now: now,
        ),
        throwsA(
          isA<OpenPgpException>().having(
            (error) => error.message,
            'message',
            contains('not a pinned key'),
          ),
        ),
      );
    });

    test('a bound subkey still requires the primary certification', () {
      final packets = _keyPackets('release-key.asc');
      final block = Uint8List.fromList([
        ...packets.first,
        ...packets.skip(3).expand((packet) => packet),
      ]);
      expect(
        () => OpenPgpKeyBundle.parse(block, now: now),
        throwsA(
          isA<OpenPgpException>().having(
            (error) => error.message,
            'message',
            contains('no valid user certification'),
          ),
        ),
      );
    });

    test('oversize RSA input is rejected before allocating its integer', () {
      final oversized = Uint8List.fromList([
        0xC6, 8, 4, 0, 0, 0, 0, 1, 0x20, 1, // 8193-bit modulus header.
      ]);
      expect(
        () => OpenPgpKeyBundle.parse(oversized, now: now),
        throwsA(
          isA<OpenPgpException>().having(
            (error) => error.message,
            'message',
            contains('MPI exceeds'),
          ),
        ),
      );
    });
  });

  group('detached signature', () {
    test('an unknown critical signature subpacket is refused', () {
      final malformed = Uint8List.fromList([
        0xC2, 14, // Signature packet header.
        4, 0, 1, 8, // v4 binary-document signature, RSA and SHA-256.
        0, 2, 1, 0x91, // Hashed area with unknown critical type 17.
        0, 0, // Empty unhashed area.
        0, 0, 0, 0, // Empty hash prefix and MPI.
      ]);
      expect(
        () => key.verifyDetached(data: sums, signature: malformed, now: now),
        throwsA(
          isA<OpenPgpException>().having(
            (error) => error.message,
            'message',
            contains('unsupported critical signature subpacket 17'),
          ),
        ),
      );
    });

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
      final attacker = parsePublicKeyBlock(
        _fixture('attacker-key.asc'),
        now: now,
      );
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
      final revoked = parsePublicKeyBlock(
        _fixture('revoked-subkey-key.asc'),
        now: now,
      );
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

    test('a duplicated subkey packet does not discard its revocation', () {
      final packets = _keyPackets('revoked-subkey-key.asc');
      final repeated = Uint8List.fromList([
        ...packets.expand((packet) => packet),
        ...packets[3], // Subkey packet.
        ...packets.last, // Original binding packet.
      ]);
      final revoked = OpenPgpKeyBundle.parse(repeated, now: now);
      expect(revoked.subkeyFingerprints, hasLength(1));
      expect(
        () => revoked.verifyDetached(
          data: sums,
          signature: sig('SHA256SUMS.revoked.asc'),
          now: now,
        ),
        throwsA(
          isA<OpenPgpException>().having(
            (error) => error.message,
            'message',
            contains('revoked'),
          ),
        ),
      );
    });

    test('a damaged embedded signature disables signing with the subkey', () {
      final packets = _keyPackets('release-key.asc');
      final binding = packets.last;
      final body = 1 + (1 << (binding.first & 3));
      final hashedLength = (binding[body + 4] << 8) | binding[body + 5];
      final unhashedOffset = body + 6 + hashedLength;
      final unhashedLength =
          (binding[unhashedOffset] << 8) | binding[unhashedOffset + 1];
      // GnuPG puts the embedded signature in the last unhashed subpacket.
      binding[unhashedOffset + 2 + unhashedLength - 1] ^= 1;
      final bundle = OpenPgpKeyBundle.parse(
        Uint8List.fromList(packets.expand((packet) => packet).toList()),
        now: now,
      );
      expect(
        () => bundle.verifyDetached(
          data: sums,
          signature: sig('SHA256SUMS.asc'),
          now: now,
        ),
        throwsA(
          isA<OpenPgpException>().having(
            (error) => error.message,
            'message',
            contains('not allowed to sign'),
          ),
        ),
      );
    });

    test('rotation: a key with two signing subkeys accepts a signature by the newer one', () {
      final rotated = parsePublicKeyBlock(
        _fixture('rotation-key.asc'),
        now: now,
      );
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
