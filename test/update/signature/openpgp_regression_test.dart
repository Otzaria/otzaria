// Regression tests for the bugs found by the security audit of openpgp.dart
// (docs/security/openpgp-audit.md, section "Findings"). Every test builds a cryptographically
// VALID key / signature with the test forge and violates exactly ONE rule, so a rejection
// proves the rule and not broken mathematics. Each test failed against the pre-audit code.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/update/signature/openpgp.dart';

import 'support/pgp_forge.dart';

final _data = Uint8List.fromList(utf8.encode('SHA256SUMS content\n'));

ForgedKey _primary() => ForgedKey(ForgeRsa.generate(101), forgeT0);
ForgedKey _sub() => ForgedKey(ForgeRsa.generate(102), forgeT0 + 10);
ForgedKey _other() => ForgedKey(ForgeRsa.generate(103), forgeT0);

final DateTime _now = forgeTime(forgeT0 + 86400 * 30);
const int _sigTime = forgeT0 + 86400 * 20;

OpenPgpKeyBundle _bundle(Uint8List packets) => OpenPgpKeyBundle.parse(packets);

Matcher _rejects([String? contains]) => throwsA(
  predicate(
    (e) =>
        e is OpenPgpException &&
        (contains == null || e.message.contains(contains)),
    'OpenPgpException${contains == null ? '' : ' containing "$contains"'}',
  ),
);

OpenPgpSignatureInfo _verify(
  OpenPgpKeyBundle b,
  Uint8List sig, {
  DateTime? now,
  Uint8List? data,
}) => b.verifyDetached(
  data: data ?? _data,
  signature: sig,
  now: now ?? _now,
);

Uint8List _goodSig(ForgedKey signer, {List<List<int>> extra = const []}) =>
    forgeDetached(
      signer: signer,
      data: _data,
      created: _sigTime,
      extraHashed: extra,
    );

void main() {
  final spec = KeySpec(primary: _primary(), subkey: _sub());

  test('baseline: the forged key and signature verify', () {
    final info = _verify(_bundle(spec.packets()), _goodSig(spec.subkey));
    expect(info.primaryFingerprint, spec.primary.fingerprintHex);
    expect(info.signerFingerprint, spec.subkey.fingerprintHex);
  });

  group('signature subpackets (RFC 4880 5.2.3.1)', () {
    test('an unknown CRITICAL subpacket in the signature is a rejection', () {
      final sig = _goodSig(
        spec.subkey,
        extra: [
          subpacket(99, [1, 2, 3], critical: true),
        ],
      );
      expect(() => _verify(_bundle(spec.packets()), sig), _rejects('critical'));
    });

    test('an unknown NON-critical subpacket is ignored', () {
      final sig = _goodSig(
        spec.subkey,
        extra: [
          subpacket(99, [1, 2, 3]),
        ],
      );
      _verify(_bundle(spec.packets()), sig);
    });

    test('duplicate creation-time subpackets are ambiguous and rejected', () {
      final sig = _goodSig(spec.subkey, extra: [sCreated(_sigTime - 5)]);
      expect(
        () => _verify(_bundle(spec.packets()), sig),
        _rejects('duplicated'),
      );
    });

    test(
      'a subkey binding with an unknown critical subpacket does not bind',
      () {
        final s = KeySpec(
          primary: spec.primary,
          subkey: spec.subkey,
          extraBindHashed: [
            subpacket(99, [1], critical: true),
          ],
        );
        expect(
          () => _verify(_bundle(s.packets()), _goodSig(spec.subkey)),
          _rejects(),
        );
      },
    );
  });

  group('back-signature (primary key binding, type 0x19)', () {
    test('a signing subkey without a back-signature is refused', () {
      final s = KeySpec(
        primary: spec.primary,
        subkey: spec.subkey,
        backSig: false,
      );
      expect(
        () => _verify(_bundle(s.packets()), _goodSig(spec.subkey)),
        _rejects(),
      );
    });

    test('a back-signature made by a DIFFERENT key is refused', () {
      // Binding embeds a 0x19 signature made by an unrelated key.
      final other = _other();
      final back = forgeSignatureBody(
        signer: other.rsa,
        type: 0x19,
        signedData: [...spec.primary.hashPrefixed, ...spec.subkey.hashPrefixed],
        hashed: defaultHashed(other, forgeT0 + 10),
        unhashed: sIssuerId(other.keyId),
      );
      final binding = packet(
        2,
        forgeSignatureBody(
          signer: spec.primary.rsa,
          type: 0x18,
          signedData: [
            ...spec.primary.hashPrefixed,
            ...spec.subkey.hashPrefixed,
          ],
          hashed: defaultHashed(spec.primary, forgeT0 + 10, [sFlags(0x02)]),
          unhashed: sEmbedded(back),
        ),
      );
      final packets = cat([
        spec.primary.primaryPacket(),
        packet(13, utf8.encode(spec.uid)),
        spec.certPacket(),
        spec.subkey.subkeyPacket(),
        binding,
      ]);
      expect(
        () => _verify(_bundle(packets), _goodSig(spec.subkey)),
        _rejects(),
      );
    });

    test('a back-signature of the wrong type (0x00) is refused', () {
      final s = KeySpec(
        primary: spec.primary,
        subkey: spec.subkey,
        backSigType: 0x00,
      );
      expect(
        () => _verify(_bundle(s.packets()), _goodSig(spec.subkey)),
        _rejects(),
      );
    });

    test('a back-signature in the hashed area is accepted too', () {
      final s = KeySpec(
        primary: spec.primary,
        subkey: spec.subkey,
        backSigInHashed: true,
      );
      _verify(_bundle(s.packets()), _goodSig(spec.subkey));
    });
  });

  group('revocations are never silently dropped', () {
    test('a subkey revocation signed with SHA-1 still revokes (fail safe)', () {
      final packets = cat([
        spec.packets(),
        spec.subkeyRevocationPacket(created: forgeT0 + 86400 * 25, hash: 2),
      ]);
      expect(
        () => _verify(_bundle(packets), _goodSig(spec.subkey)),
        _rejects('revoked'),
      );
    });

    test('a primary revocation signed with SHA-1 still revokes', () {
      final packets = cat([
        spec.packets(),
        spec.primaryRevocationPacket(created: forgeT0 + 86400 * 25, hash: 2),
      ]);
      expect(
        () => _verify(_bundle(packets), _goodSig(spec.subkey)),
        _rejects('revoked'),
      );
    });

    test('a primary revocation placed AFTER the user id still revokes', () {
      final packets = cat([
        spec.primary.primaryPacket(),
        packet(13, utf8.encode(spec.uid)),
        spec.certPacket(),
        spec.primaryRevocationPacket(created: forgeT0 + 86400 * 25),
        spec.subkey.subkeyPacket(),
        spec.bindingPacket(),
      ]);
      expect(
        () => _verify(_bundle(packets), _goodSig(spec.subkey)),
        _rejects('revoked'),
      );
    });

    test('a revocation with an unknown critical subpacket still revokes', () {
      final packets = cat([
        spec.packets(),
        spec.subkeyRevocationPacket(
          created: forgeT0 + 86400 * 25,
          extra: [
            subpacket(99, [1], critical: true),
          ],
        ),
      ]);
      expect(
        () => _verify(_bundle(packets), _goodSig(spec.subkey)),
        _rejects('revoked'),
      );
    });

    test(
      'a stand-alone revocation certificate in a LATER armor block revokes',
      () {
        // gpg --gen-revoke writes a "PUBLIC KEY BLOCK" holding only the signature.
        final revocationOnly = packet(
          2,
          forgeSignatureBody(
            signer: spec.primary.rsa,
            type: 0x20,
            signedData: spec.primary.hashPrefixed,
            hashed: defaultHashed(spec.primary, forgeT0 + 86400 * 25, [
              sReason(2),
            ]),
            unhashed: sIssuerId(spec.primary.keyId),
          ),
        );
        final text = armor(spec.packets()) + armor(revocationOnly);
        final bundle = parsePublicKeyBlock(text);
        expect(
          () => _verify(bundle, _goodSig(spec.subkey)),
          _rejects('revoked'),
        );
      },
    );

    test(
      'the same key repeated in a later block with a subkey revocation revokes',
      () {
        final text =
            armor(spec.packets()) +
            armor(
              cat([
                spec.primary.primaryPacket(),
                spec.subkey.subkeyPacket(),
                spec.subkeyRevocationPacket(created: forgeT0 + 86400 * 25),
              ]),
            );
        final bundle = parsePublicKeyBlock(text);
        expect(
          () => _verify(bundle, _goodSig(spec.subkey)),
          _rejects('revoked'),
        );
      },
    );
  });

  group('key validity rules', () {
    test('a primary key without ANY valid self-signature is unusable', () {
      final packets = cat([
        spec.primary.primaryPacket(),
        packet(13, utf8.encode(spec.uid)),
        spec.subkey.subkeyPacket(),
        spec.bindingPacket(),
      ]);
      expect(
        () => _verify(_bundle(packets), _goodSig(spec.subkey)),
        _rejects('self-signature'),
      );
    });

    test('an expired binding signature (signature-expiration subpacket) does not bind', () {
      final s = KeySpec(
        primary: spec.primary,
        subkey: spec.subkey,
        extraBindHashed: [sSigExpire(86400)],
      );
      expect(
        () => _verify(_bundle(s.packets()), _goodSig(spec.subkey)),
        _rejects(),
      );
    });

    test('trailing bytes after the exponent of a key packet are refused', () {
      final body = cat([
        spec.primary.body,
        [0, 0, 0],
      ]);
      final packets = cat([
        packet(6, body),
        packet(13, utf8.encode(spec.uid)),
        spec.certPacket(),
      ]);
      expect(() => _bundle(packets), _rejects('trailing'));
    });
  });

  group('encodings', () {
    test('a signature MPI with trailing bytes is refused', () {
      final sig = forgeDetached(
        signer: spec.subkey,
        data: _data,
        created: _sigTime,
        trailingBytes: [0x00, 0x01],
      );
      expect(() => _verify(_bundle(spec.packets()), sig), _rejects('trailing'));
    });

    test('a signature MPI that lies about its bit length is refused', () {
      final body = forgeSignatureBody(
        signer: spec.subkey.rsa,
        type: 0,
        signedData: _data,
        hashed: defaultHashed(spec.subkey, _sigTime),
        unhashed: sIssuerId(spec.subkey.keyId),
        signatureMpiBits: 2040,
      );
      expect(
        () => _verify(_bundle(spec.packets()), packet(2, body)),
        throwsA(
          predicate(
            (e) =>
                e is OpenPgpException &&
                (e.message.contains('non-canonical') ||
                    e.message.contains('trailing')),
          ),
        ),
      );
    });

    test(
      'a signature MPI with a leading zero byte is refused (non-canonical)',
      () {
        final body = forgeSignatureBody(
          signer: spec.subkey.rsa,
          type: 0,
          signedData: _data,
          hashed: defaultHashed(spec.subkey, _sigTime),
          unhashed: sIssuerId(spec.subkey.keyId),
          signatureMpiPad: 1,
        );
        expect(
          () => _verify(_bundle(spec.packets()), packet(2, body)),
          _rejects(),
        );
      },
    );
  });

  group('armor', () {
    final goodSig = _goodSig(spec.subkey);

    test(
      'garbage in the CRC line is an OpenPgpException, not a FormatException',
      () {
        final text = armor(goodSig, label: 'PGP SIGNATURE').replaceFirst(
          RegExp(r'^=[A-Za-z0-9+/]{4}$', multiLine: true),
          '=!!!!',
        );
        expect(
          () => dearmor(text, expectedLabel: 'PGP SIGNATURE'),
          throwsA(isA<OpenPgpException>()),
        );
      },
    );

    test('a signature file with a second armor block is refused', () {
      final twoBlocks =
          armor(goodSig, label: 'PGP SIGNATURE') +
          armor(
            _goodSig(spec.subkey, extra: [sCreated(1)]),
            label: 'PGP SIGNATURE',
          );
      expect(
        () => dearmor(twoBlocks, expectedLabel: 'PGP SIGNATURE'),
        throwsA(isA<OpenPgpException>()),
      );
    });

    test('an oversized armored input is refused before it is decoded', () {
      final huge =
          '-----BEGIN PGP SIGNATURE-----\n\n${'A' * (6 * 1024 * 1024)}\n-----END PGP SIGNATURE-----\n';
      expect(
        () => dearmor(huge),
        throwsA(
          predicate(
            (e) => e is OpenPgpException && e.message.contains('too large'),
          ),
        ),
      );
    });
  });
}
