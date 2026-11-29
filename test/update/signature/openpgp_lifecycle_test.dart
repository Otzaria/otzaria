// Key semantics and key-lifecycle scenarios of the OpenPGP verifier, with forged but
// cryptographically valid keys (support/pgp_forge.dart): subkey binding and back-signature,
// key flags, expiry, revocation (release vs historical policy), rotation, two pinned primaries,
// stale key bundles and rollback helpers. The gpg-made counterparts are in the matrix test.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/update/signature/openpgp.dart';

import 'support/pgp_forge.dart';

final _data = Uint8List.fromList(utf8.encode('SHA256SUMS content\n'));
const int _day = 86400;
int day(int n) => forgeT0 + n * _day;
DateTime at(int n) => forgeTime(day(n));

ForgedKey _key(int seed, [int created = forgeT0, int bits = 2048]) =>
    ForgedKey(ForgeRsa.generate(seed, bits: bits), created);

Matcher _rejects([String? contains]) => throwsA(
  predicate(
    (e) =>
        e is OpenPgpException &&
        (contains == null || e.message.contains(contains)),
    'OpenPgpException${contains == null ? '' : ' containing "$contains"'}',
  ),
);

Uint8List _sig(
  ForgedKey signer,
  int created, {
  int hash = 8,
  List<List<int>> extra = const [],
}) => forgeDetached(
  signer: signer,
  data: _data,
  created: created,
  hash: hash,
  extraHashed: extra,
);

OpenPgpSignatureInfo _verify(
  Uint8List keyPackets,
  Uint8List sig,
  DateTime now, {
  OpenPgpPolicy policy = OpenPgpPolicy.release,
  DateTime? minimumKeyUpdate,
}) => OpenPgpKeyBundle.parse(keyPackets).verifyDetached(
  data: _data,
  signature: sig,
  now: now,
  policy: policy,
  minimumKeyUpdate: minimumKeyUpdate,
);

void main() {
  final primary = _key(201);
  final sub = _key(202, day(0));
  final spec = KeySpec(primary: primary, subkey: sub);

  group('who may sign: key flags and the primary key', () {
    test('a certify-only primary never signs; the subkey does', () {
      expect(
        () => _verify(spec.packets(), _sig(primary, day(1)), at(2)),
        _rejects(),
      );
      _verify(spec.packets(), _sig(sub, day(1)), at(2));
    });

    test('policy default: even a cert+sign primary may not sign releases', () {
      final s = KeySpec(primary: primary, subkey: sub, certFlags: 0x03);
      expect(
        () => _verify(s.packets(), _sig(primary, day(1)), at(2)),
        _rejects('not made by a signing key'),
      );
    });

    test('allowPrimaryAsSigner: a cert+sign primary signs, a certify-only one still not', () {
      const allow = OpenPgpPolicy(allowPrimaryAsSigner: true);
      final both = KeySpec(primary: primary, subkey: sub, certFlags: 0x03);
      final info = _verify(
        both.packets(),
        _sig(primary, day(1)),
        at(2),
        policy: allow,
      );
      expect(info.signerFingerprint, primary.fingerprintHex);
      expect(
        () => _verify(
          spec.packets(),
          _sig(primary, day(1)),
          at(2),
          policy: allow,
        ),
        _rejects('not allowed to sign'),
      );
    });

    test('a subkey whose flags do not include signing cannot sign', () {
      final s = KeySpec(
        primary: primary,
        subkey: sub,
        subFlags: 0x04, // encrypt communications only
        backSig: false,
      );
      expect(
        () => _verify(s.packets(), _sig(sub, day(1)), at(2)),
        _rejects(),
      );
    });

    test('key flags that sit only in the UNHASHED area are never trusted', () {
      final t = day(0);
      final back = spec.backSignatureBody();
      final binding = packet(
        2,
        forgeSignatureBody(
          signer: primary.rsa,
          type: 0x18,
          signedData: [...primary.hashPrefixed, ...sub.hashPrefixed],
          hashed: defaultHashed(primary, t),
          unhashed: cat([sFlags(0x02), sEmbedded(back)]),
        ),
      );
      final packets = cat([
        primary.primaryPacket(),
        packet(13, utf8.encode(spec.uid)),
        spec.certPacket(),
        sub.subkeyPacket(),
        binding,
      ]);
      expect(
        () => _verify(packets, _sig(sub, day(1)), at(2)),
        _rejects('not allowed to sign'),
      );
    });

    test(
      'a direct-key signature (0x1F) can carry the primary key properties',
      () {
        final direct = packet(
          2,
          forgeSignatureBody(
            signer: primary.rsa,
            type: 0x1F,
            signedData: primary.hashPrefixed,
            hashed: defaultHashed(primary, day(0), [sFlags(0x01)]),
            unhashed: sIssuerId(primary.keyId),
          ),
        );
        final packets = cat([
          primary.primaryPacket(),
          direct,
          sub.subkeyPacket(),
          spec.bindingPacket(),
        ]);
        _verify(packets, _sig(sub, day(1)), at(2));
      },
    );
  });

  group(
    'hash algorithms, RSA size, quick check, signature type and version',
    () {
      test(
        'SHA-256/384/512 verify; MD5, SHA-1 and SHA-224 are refused as weak',
        () {
          for (final h in [8, 9, 10]) {
            _verify(spec.packets(), _sig(sub, day(1), hash: h), at(2));
          }
          for (final h in [1, 2, 11]) {
            expect(
              () => _verify(spec.packets(), _sig(sub, day(1), hash: h), at(2)),
              _rejects('weak'),
              reason: 'hash $h',
            );
          }
        },
      );

      test('self-signatures made with SHA-1 do not count', () {
        final s = KeySpec(primary: primary, subkey: sub, certHash: 2);
        expect(
          () => _verify(s.packets(), _sig(sub, day(1)), at(2)),
          _rejects('self-signature'),
        );
        final b = KeySpec(primary: primary, subkey: sub, bindHash: 2);
        expect(
          () => _verify(b.packets(), _sig(sub, day(1)), at(2)),
          _rejects(),
        );
      });

      test(
        'an RSA primary below 2048 bits is refused; a small subkey is ignored',
        () {
          final small = _key(203, forgeT0, 1024);
          expect(
            () => OpenPgpKeyBundle.parse(
              cat([small.primaryPacket(), packet(13, utf8.encode('x'))]),
            ),
            _rejects('1024 bits'),
          );
          final s = KeySpec(
            primary: primary,
            subkey: small,
            subFlags: 0x04,
            backSig: false,
          );
          final bundle = OpenPgpKeyBundle.parse(s.packets());
          expect(bundle.subkeyFingerprints, isEmpty);
        },
      );

      test('the 16-bit quick check must match', () {
        final sig = forgeDetached(
          signer: sub,
          data: _data,
          created: day(1),
          leftBitsOverride: 0x1234,
        );
        expect(() => _verify(spec.packets(), sig, at(2)), _rejects());
      });

      test('only binary document signatures (0x00) are accepted', () {
        for (final type in [0x01, 0x10, 0x13, 0x18, 0x1F, 0x40]) {
          final sig = forgeDetached(
            signer: sub,
            data: _data,
            created: day(1),
            type: type,
          );
          expect(
            () => _verify(spec.packets(), sig, at(2)),
            _rejects('not a binary document'),
            reason: 'type $type',
          );
        }
      });

      test('v3 signatures and signatures of other public-key algorithms are unsupported', () {
        final v3 = packet(2, [
          3,
          5,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
        ]);
        expect(
          () => _verify(spec.packets(), v3, at(2)),
          throwsA(isA<OpenPgpUnsupportedException>()),
        );
        final dsa = forgeDetached(
          signer: sub,
          data: _data,
          created: day(1),
          pubAlg: 17,
        );
        expect(
          () => _verify(spec.packets(), dsa, at(2)),
          throwsA(isA<OpenPgpUnsupportedException>()),
        );
      });
    },
  );

  group('the hashed area is the only trusted area', () {
    test('a creation time that is only in the unhashed area is not a creation time', () {
      final sig = forgeDetached(
        signer: sub,
        data: _data,
        created: day(1),
        hashedOverride: sIssuerFpr(sub.fingerprint),
        unhashed: cat([sCreated(day(1)), sIssuerId(sub.keyId)]),
      );
      expect(
        () => _verify(spec.packets(), sig, at(2)),
        _rejects('no creation time'),
      );
    });

    test('an unhashed signature-expiration subpacket is ignored', () {
      final sig = forgeDetached(
        signer: sub,
        data: _data,
        created: day(1),
        unhashed: cat([sSigExpire(1), sIssuerId(sub.keyId)]),
      );
      _verify(spec.packets(), sig, at(20));
    });

    test('the unhashed issuer cannot override a hashed issuer fingerprint', () {
      final other = _key(204);
      final sig = forgeDetached(
        signer: sub,
        data: _data,
        created: day(1),
        hashedOverride: cat([
          sIssuerFpr(other.fingerprint),
          sCreated(day(1)),
        ]),
        unhashed: sIssuerId(sub.keyId),
      );
      expect(
        () => _verify(spec.packets(), sig, at(2)),
        _rejects('not made by a signing key'),
      );
    });

    test('a wrong unhashed issuer id does not matter when the hashed fingerprint is right', () {
      final sig = forgeDetached(
        signer: sub,
        data: _data,
        created: day(1),
        unhashed: sIssuerId(Uint8List(8)),
      );
      _verify(spec.packets(), sig, at(2));
    });

    test(
      'a signature without any issuer is tried against the signing keys',
      () {
        final sig = forgeDetached(
          signer: sub,
          data: _data,
          created: day(1),
          hashedOverride: sCreated(day(1)),
          unhashed: Uint8List(0),
        );
        _verify(spec.packets(), sig, at(2));
      },
    );
  });

  group('time: creation, clock skew, expiry of keys and signatures', () {
    test(
      'clock skew: 23 hours ahead is fine, 25 hours ahead is the future',
      () {
        _verify(spec.packets(), _sig(sub, day(10) + 23 * 3600), at(10));
        expect(
          () => _verify(spec.packets(), _sig(sub, day(10) + 25 * 3600), at(10)),
          _rejects('future'),
        );
      },
    );

    test('a signature older than its key is refused', () {
      final late = _key(205, day(5));
      final s = KeySpec(primary: primary, subkey: late);
      expect(
        () => _verify(s.packets(), _sig(late, day(2)), at(10)),
        _rejects('predates'),
      );
    });

    test('a binding signature dated in the future does not bind yet', () {
      final s = KeySpec(primary: primary, subkey: sub, bindTime: day(10));
      expect(
        () => _verify(s.packets(), _sig(sub, day(1)), at(2)),
        _rejects(),
      );
      _verify(s.packets(), _sig(sub, day(11)), at(12));
    });

    test('an expiring SELF-CERTIFICATION leaves the primary key without a valid self-signature', () {
      final s = KeySpec(
        primary: primary,
        subkey: sub,
        extraCertHashed: [sSigExpire(5 * _day)],
      );
      _verify(s.packets(), _sig(sub, day(1)), at(2));
      expect(
        () => _verify(s.packets(), _sig(sub, day(1)), at(10)),
        _rejects('self-signature'),
      );
    });

    test('subkey expiry counts at signing time AND now (release policy)', () {
      final s = KeySpec(primary: primary, subkey: sub, subExpire: 30 * _day);
      _verify(s.packets(), _sig(sub, day(10)), at(20));
      expect(
        () => _verify(s.packets(), _sig(sub, day(10)), at(45)),
        _rejects('has expired'),
      );
      expect(
        () => _verify(s.packets(), _sig(sub, day(35)), at(36)),
        _rejects('had expired when it signed'),
      );
    });

    test(
      'historical policy: expired since, but valid when it signed, is accepted',
      () {
        final s = KeySpec(primary: primary, subkey: sub, subExpire: 30 * _day);
        _verify(
          s.packets(),
          _sig(sub, day(10)),
          at(45),
          policy: OpenPgpPolicy.historicalRelease,
        );
        expect(
          () => _verify(
            s.packets(),
            _sig(sub, day(35)),
            at(45),
            policy: OpenPgpPolicy.historicalRelease,
          ),
          _rejects('had expired when it signed'),
        );
      },
    );

    test('primary key expiry counts at signing time too', () {
      final s = KeySpec(
        primary: primary,
        subkey: sub,
        primaryExpire: 30 * _day,
      );
      _verify(s.packets(), _sig(sub, day(10)), at(20));
      expect(
        () => _verify(s.packets(), _sig(sub, day(10)), at(45)),
        _rejects('primary key has expired'),
      );
      expect(
        () => _verify(
          s.packets(),
          _sig(sub, day(35)),
          at(45),
          policy: OpenPgpPolicy.historicalRelease,
        ),
        _rejects('had expired when it signed'),
      );
    });

    test('a signature with its own validity period expires', () {
      final sig = _sig(sub, day(10), extra: [sSigExpire(5 * _day)]);
      _verify(spec.packets(), sig, at(12));
      expect(() => _verify(spec.packets(), sig, at(20)), _rejects('expired'));
    });
  });

  group('revocation: release policy vs historical policy', () {
    // subkey revoked on day 25; signatures made on day 20 (before) and day 28 (after)
    Uint8List revokedBundle(int? reason, {bool primaryKey = false}) {
      final rev = primaryKey
          ? spec.primaryRevocationPacket(
              created: day(25),
              reason: reason ?? 0,
            )
          : spec.subkeyRevocationPacket(created: day(25), reason: reason ?? 0);
      return cat([spec.packets(), rev]);
    }

    for (final primaryKey in [false, true]) {
      final what = primaryKey ? 'primary' : 'subkey';
      test(
        '$what revoked: the release policy rejects every signature, before or after',
        () {
          for (final reason in [0, 1, 2, 3]) {
            final b = revokedBundle(reason, primaryKey: primaryKey);
            for (final t in [20, 28]) {
              expect(
                () => _verify(b, _sig(sub, day(t)), at(30)),
                _rejects('revoked'),
                reason: '$what reason $reason signed day $t',
              );
            }
          }
        },
      );

      test(
        '$what revoked: historical policy honours only SOFT reasons, only BEFORE the revocation',
        () {
          const historical = OpenPgpPolicy.historicalRelease;
          for (final soft in [1, 3]) {
            final b = revokedBundle(soft, primaryKey: primaryKey);
            _verify(b, _sig(sub, day(20)), at(30), policy: historical);
            expect(
              () => _verify(b, _sig(sub, day(28)), at(30), policy: historical),
              _rejects('revoked'),
              reason: 'soft reason $soft, signed after',
            );
          }
          for (final hard in [0, 2, 5, 32]) {
            final b = revokedBundle(hard, primaryKey: primaryKey);
            expect(
              () => _verify(b, _sig(sub, day(20)), at(30), policy: historical),
              _rejects('revoked'),
              reason: 'hard reason $hard, signed before',
            );
          }
        },
      );
    }

    test('a revocation without any reason subpacket is hard', () {
      final rev = packet(
        2,
        forgeSignatureBody(
          signer: primary.rsa,
          type: 0x28,
          signedData: [...primary.hashPrefixed, ...sub.hashPrefixed],
          hashed: defaultHashed(primary, day(25)),
          unhashed: sIssuerId(primary.keyId),
        ),
      );
      expect(
        () => _verify(
          cat([spec.packets(), rev]),
          _sig(sub, day(20)),
          at(30),
          policy: OpenPgpPolicy.historicalRelease,
        ),
        _rejects('revoked'),
      );
    });

    test('a forged revocation (bad signature) is ignored: it cannot be used to deny service', () {
      final other = _key(206);
      final fake = packet(
        2,
        forgeSignatureBody(
          signer: other.rsa,
          type: 0x28,
          signedData: [...primary.hashPrefixed, ...sub.hashPrefixed],
          hashed: defaultHashed(primary, day(25), [sReason(2)]),
          unhashed: sIssuerId(primary.keyId),
        ),
      );
      _verify(cat([spec.packets(), fake]), _sig(sub, day(20)), at(30));
    });

    test('revoking one subkey leaves the other usable', () {
      final sub2 = _key(207, day(0));
      final spec2 = KeySpec(primary: primary, subkey: sub2);
      final packets = cat([
        spec.packets(),
        spec.subkeyRevocationPacket(created: day(25)),
        sub2.subkeyPacket(),
        spec2.bindingPacket(),
      ]);
      expect(
        () => _verify(packets, _sig(sub, day(20)), at(30)),
        _rejects('revoked'),
      );
      final info = _verify(packets, _sig(sub2, day(20)), at(30));
      expect(info.signerFingerprint, sub2.fingerprintHex);
    });
  });

  group('rotation of the signing subkey', () {
    final subA = _key(210, day(0));
    final subB = _key(211, day(20));
    Uint8List bundle() {
      final a = KeySpec(primary: primary, subkey: subA, subExpire: 40 * _day);
      final b = KeySpec(primary: primary, subkey: subB, subExpire: 400 * _day);
      return cat([
        a.packets(),
        subB.subkeyPacket(),
        b.bindingPacket(),
      ]);
    }

    test('both subkeys are in the bundle; the new one signs after the old one expired', () {
      final parsed = OpenPgpKeyBundle.parse(bundle());
      expect(parsed.subkeyFingerprints, [
        subA.fingerprintHex,
        subB.fingerprintHex,
      ]);
      final info = _verify(bundle(), _sig(subB, day(60)), at(61));
      expect(info.signerFingerprint, subB.fingerprintHex);
    });

    test('the retired (expired) subkey no longer installs updates', () {
      expect(
        () => _verify(bundle(), _sig(subA, day(10)), at(61)),
        _rejects('has expired'),
      );
      expect(
        () => _verify(bundle(), _sig(subA, day(45)), at(46)),
        _rejects('expired'),
      );
    });

    test('during the overlap both subkeys sign', () {
      _verify(bundle(), _sig(subA, day(25)), at(26));
      _verify(bundle(), _sig(subB, day(25)), at(26));
    });

    test('historical policy still accepts the retired subkey for what it signed in its time', () {
      _verify(
        bundle(),
        _sig(subA, day(10)),
        at(61),
        policy: OpenPgpPolicy.historicalRelease,
      );
    });
  });

  group(
    'rotation of the primary key (two pinned primaries, cross-signature)',
    () {
      final primaryB = _key(220);
      final subB = _key(221, day(0));
      final specB = KeySpec(primary: primaryB, subkey: subB);

      Uint8List crossCertification() => packet(
        2,
        forgeSignatureBody(
          signer: primary.rsa,
          type: 0x10,
          signedData: [
            ...primaryB.hashPrefixed,
            ...userIdData(utf8.encode(specB.uid)),
          ],
          hashed: defaultHashed(primary, day(1)),
          unhashed: sIssuerId(primary.keyId),
        ),
      );

      Uint8List keyBlockB() => cat([
        primaryB.primaryPacket(),
        packet(13, utf8.encode(specB.uid)),
        specB.certPacket(),
        crossCertification(),
        subB.subkeyPacket(),
        specB.bindingPacket(),
      ]);

      final text = armor(spec.packets()) + armor(keyBlockB());
      final keyring = OpenPgpKeyring.parse(text);

      test('both primaries are found in one file', () {
        expect(keyring.bundles, hasLength(2));
      });

      test(
        'pinning only the OLD primary: the new primary\'s signature is refused',
        () {
          expect(
            () => keyring.verifyDetachedPinned(
              pinnedFingerprints: [primary.fingerprintHex],
              data: _data,
              signature: _sig(subB, day(2)),
              now: at(3),
            ),
            _rejects('not made by a signing key'),
          );
        },
      );

      test('pinning both (migration): either primary\'s subkey verifies', () {
        for (final signer in [sub, subB]) {
          final info = keyring.verifyDetachedPinned(
            pinnedFingerprints: [
              primary.fingerprintHex,
              primaryB.fingerprintHex,
            ],
            data: _data,
            signature: _sig(signer, day(2)),
            now: at(3),
          );
          expect(info.signerFingerprint, signer.fingerprintHex);
        }
      });

      test(
        'pinning only the NEW primary: the old subkey no longer verifies',
        () {
          expect(
            () => keyring.verifyDetachedPinned(
              pinnedFingerprints: [primaryB.fingerprintHex],
              data: _data,
              signature: _sig(sub, day(2)),
              now: at(3),
            ),
            _rejects(),
          );
        },
      );

      test(
        'the cross-signature is detected, one way only, and is NOT trust',
        () {
          final oldBundle = keyring.pinned([primary.fingerprintHex]).single;
          final newBundle = keyring.pinned([primaryB.fingerprintHex]).single;
          expect(newBundle.isCertifiedBy(oldBundle), isTrue);
          expect(oldBundle.isCertifiedBy(newBundle), isFalse);
          // certified by the pinned old key, yet refused while only the old key is pinned
          expect(
            () => keyring.verifyDetachedPinned(
              pinnedFingerprints: [primary.fingerprintHex],
              data: _data,
              signature: _sig(subB, day(2)),
              now: at(3),
            ),
            _rejects(),
          );
        },
      );

      test('no pinned primary in the file at all is a refusal, not a pass', () {
        expect(
          () => keyring.verifyDetachedPinned(
            pinnedFingerprints: ['A' * 40],
            data: _data,
            signature: _sig(sub, day(2)),
            now: at(3),
          ),
          _rejects('no pinned primary'),
        );
      });

      test('an attacker key block next to the real one changes nothing', () {
        final evil = _key(222);
        final evilSub = _key(223, day(0));
        final evilSpec = KeySpec(primary: evil, subkey: evilSub);
        final ring = OpenPgpKeyring.parse(
          armor(evilSpec.packets()) + armor(spec.packets()),
        );
        ring.verifyDetachedPinned(
          pinnedFingerprints: [primary.fingerprintHex],
          data: _data,
          signature: _sig(sub, day(2)),
          now: at(3),
        );
        expect(
          () => ring.verifyDetachedPinned(
            pinnedFingerprints: [primary.fingerprintHex],
            data: _data,
            signature: _sig(evilSub, day(2)),
            now: at(3),
          ),
          _rejects(),
        );
      });
    },
  );

  group('merging key blocks and stale bundles', () {
    test('a newer binding in a later block extends the subkey expiry', () {
      final shortLived = KeySpec(
        primary: primary,
        subkey: sub,
        subExpire: 30 * _day,
      );
      final extended = KeySpec(
        primary: primary,
        subkey: sub,
        subExpire: 400 * _day,
        bindTime: day(20),
        backSigCreated: day(20),
      );
      final ring = OpenPgpKeyring.parse(
        armor(shortLived.packets()) +
            armor(
              cat([
                primary.primaryPacket(),
                sub.subkeyPacket(),
                extended.bindingPacket(),
              ]),
            ),
      );
      ring.verifyDetachedPinned(
        pinnedFingerprints: [primary.fingerprintHex],
        data: _data,
        signature: _sig(sub, day(40)),
        now: at(41),
      );
    });

    test('the NEWEST binding wins whatever the order of the blocks (a shortened expiry holds)', () {
      final longOld = KeySpec(
        primary: primary,
        subkey: sub,
        subExpire: 400 * _day,
      );
      final shortNew = KeySpec(
        primary: primary,
        subkey: sub,
        subExpire: 30 * _day,
        bindTime: day(20),
        backSigCreated: day(20),
      );
      final ring = OpenPgpKeyring.parse(
        armor(
              cat([
                primary.primaryPacket(),
                packet(13, utf8.encode(spec.uid)),
                spec.certPacket(),
                sub.subkeyPacket(),
                shortNew.bindingPacket(),
              ]),
            ) +
            armor(longOld.packets()),
      );
      expect(
        () => ring.verifyDetachedPinned(
          pinnedFingerprints: [primary.fingerprintHex],
          data: _data,
          signature: _sig(sub, day(40)),
          now: at(41),
        ),
        _rejects('expired'),
      );
    });

    test('updated is the newest self-signature; minimumKeyUpdate detects a stale copy', () {
      final old = OpenPgpKeyBundle.parse(spec.packets());
      expect(old.updated, forgeTime(forgeT0 + 0));
      final fresh = OpenPgpKeyBundle.parse(
        cat([spec.packets(), spec.subkeyRevocationPacket(created: day(25))]),
      );
      expect(fresh.updated, at(25));

      // the stale copy verifies on its own...
      old.verifyDetached(
        data: _data,
        signature: _sig(sub, day(1)),
        now: at(30),
      );
      // ...but not when the caller already knows a revocation from day 25 exists
      expect(
        () => old.verifyDetached(
          data: _data,
          signature: _sig(sub, day(1)),
          now: at(30),
          minimumKeyUpdate: at(25),
        ),
        throwsA(isA<OpenPgpStaleKeyException>()),
      );
      // an up-to-date copy passes the freshness check (and fails for the revocation)
      expect(
        () => fresh.verifyDetached(
          data: _data,
          signature: _sig(sub, day(1)),
          now: at(30),
          minimumKeyUpdate: at(25),
        ),
        _rejects('revoked'),
      );
      // a fresh-enough bundle without revocation passes
      final info = old.verifyDetached(
        data: _data,
        signature: _sig(sub, day(1)),
        now: at(30),
        minimumKeyUpdate: at(0),
      );
      expect(info.keyBundleUpdated, at(0));
    });

    test('verifyDetachedPinned passes minimumKeyUpdate through', () {
      final ring = OpenPgpKeyring.parse(armor(spec.packets()));
      expect(
        () => ring.verifyDetachedPinned(
          pinnedFingerprints: [primary.fingerprintHex],
          data: _data,
          signature: _sig(sub, day(1)),
          now: at(30),
          minimumKeyUpdate: at(1),
        ),
        throwsA(isA<OpenPgpStaleKeyException>()),
      );
    });

    test('requireMinimumVersion and advanceMonotonic', () {
      requireMinimumVersion(actual: 5, minimum: 5);
      requireMinimumVersion(actual: 6, minimum: 5);
      expect(
        () => requireMinimumVersion(
          actual: 4,
          minimum: 5,
          what: 'keyringVersion',
        ),
        throwsA(
          predicate(
            (e) =>
                e is OpenPgpStaleKeyException &&
                e.message.contains('keyringVersion 4'),
          ),
        ),
      );
      expect(advanceMonotonic(null, 3), 3);
      expect(advanceMonotonic(7, 3), 7);
      expect(advanceMonotonic(3, 7), 7);
    });
  });

  group('keys and packets the verifier cannot use', () {
    test('a subkey with an unsupported algorithm (ECDH, EdDSA, v5) is ignored, not fatal', () {
      Uint8List odd(int version, int algorithm) => cat([
        [version],
        u32(day(0)),
        [algorithm],
        List<int>.filled(40, 7),
      ]);
      final extra = <Uint8List>[];
      for (final body in [odd(4, 18), odd(4, 22), odd(5, 1), odd(4, 16)]) {
        extra
          ..add(packet(14, body))
          ..add(
            packet(
              2,
              forgeSignatureBody(
                signer: primary.rsa,
                type: 0x18,
                signedData: [...primary.hashPrefixed, ...keyHashPrefixed(body)],
                hashed: defaultHashed(primary, day(0), [sFlags(0x02)]),
                unhashed: sIssuerId(primary.keyId),
              ),
            ),
          );
      }
      final bundle = OpenPgpKeyBundle.parse(cat([spec.packets(), ...extra]));
      expect(bundle.subkeyFingerprints, [sub.fingerprintHex]);
      _verify(cat([spec.packets(), ...extra]), _sig(sub, day(1)), at(2));
    });

    test('a primary key that is not RSA v4 is unsupported', () {
      for (final body in [
        cat([
          [4],
          u32(0),
          [22],
          List<int>.filled(40, 7),
        ]),
        cat([
          [5],
          u32(0),
          [1],
          List<int>.filled(40, 7),
        ]),
        cat([
          [6],
          u32(0),
          [27],
          List<int>.filled(40, 7),
        ]),
      ]) {
        expect(
          () => OpenPgpKeyBundle.parse(packet(6, body)),
          throwsA(isA<OpenPgpUnsupportedException>()),
        );
      }
    });

    test('secret key material in a "public" block is refused', () {
      expect(
        () => OpenPgpKeyBundle.parse(
          cat([packet(5, primary.body), packet(13, utf8.encode('x'))]),
        ),
        _rejects('secret key'),
      );
    });

    test('a stray non-revocation signature before any key is refused', () {
      final stray = packet(
        2,
        forgeSignatureBody(
          signer: primary.rsa,
          type: 0x13,
          signedData: [1, 2, 3],
          hashed: defaultHashed(primary, day(0)),
        ),
      );
      expect(
        () => OpenPgpKeyBundle.parse(cat([stray, spec.packets()])),
        _rejects('before the primary key'),
      );
    });

    test('unknown CRITICAL packet tags are refused, high (non-critical) tags are skipped', () {
      expect(
        () => OpenPgpKeyBundle.parse(
          cat([
            spec.packets(),
            packet(9, [1, 2, 3]),
          ]),
        ),
        _rejects('critical packet'),
      );
      _verify(
        cat([
          spec.packets(),
          packet(61, [1, 2, 3]),
          packet(12, [0]),
        ]),
        _sig(sub, day(1)),
        at(2),
      );
    });

    test('old-format packet headers are understood', () {
      final packets = cat([
        packet(6, primary.body, oldFormat: true),
        packet(13, utf8.encode(spec.uid), oldFormat: true),
        spec.certPacket(),
        sub.subkeyPacket(),
        spec.bindingPacket(),
      ]);
      _verify(packets, _sig(sub, day(1)), at(2));
    });

    test('partial-length and indeterminate-length packets are unsupported', () {
      expect(
        () => OpenPgpKeyBundle.parse(Uint8List.fromList([0xC2, 0xE1, 1, 2])),
        throwsA(isA<OpenPgpUnsupportedException>()),
      );
      expect(
        () => OpenPgpKeyBundle.parse(Uint8List.fromList([0x9B, 1, 2])),
        throwsA(isA<OpenPgpUnsupportedException>()),
      );
    });
  });
}
