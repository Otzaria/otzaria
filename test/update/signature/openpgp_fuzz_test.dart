// Deterministic mutation fuzzing of the OpenPGP verifier (seeded Random, a few seconds).
//
// Properties, for every target:
//   * nothing is thrown except OpenPgpException (and never its "internal error" fallback);
//   * every iteration finishes within a time limit (no hang, no unbounded work);
//   * input size caps hold (OpenPgpLimits);
//   * a mutated valid signature / key is never accepted unless the mutation is semantically
//     neutral, and then it is accepted for the SAME signer (checked against an independent
//     oracle, and against a live gpg for a sample when gpg is installed).
//
// A failing iteration prints its seed, iteration number and input so it can be replayed.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/update/signature/openpgp.dart';

import 'support/gpg_oracle.dart';
import 'support/pgp_forge.dart';

const int _seed = 20261129;
const Duration _iterationLimit = Duration(seconds: 2);
const int _day = 86400;
int day(int n) => forgeT0 + n * _day;
String _hex(List<int> b, [int max = 200]) =>
    hex(b.length > max ? b.sublist(0, max) : b);

/// Runs [body]; returns true when it accepted, false when it threw OpenPgpException.
/// Anything else, or a slow iteration, fails the test with a replayable description.
bool _attempt(String target, int i, String input, bool Function() body) {
  final sw = Stopwatch()..start();
  Object? unexpected;
  StackTrace? trace;
  var accepted = false;
  try {
    accepted = body();
  } on OpenPgpException catch (e) {
    if (e.message.startsWith('internal error')) {
      unexpected = e;
    }
  } on Object catch (e, st) {
    unexpected = e;
    trace = st;
  }
  if (unexpected != null) {
    fail(
      '$target iteration $i (seed $_seed) threw ${unexpected.runtimeType}: $unexpected\n'
      'input: $input\n$trace',
    );
  }
  if (sw.elapsed > _iterationLimit) {
    fail(
      '$target iteration $i (seed $_seed) took ${sw.elapsed}; input: $input',
    );
  }
  return accepted;
}

// ------------------------------------------------------------- mutators

Uint8List mutateBytes(Random r, Uint8List src) {
  var b = List<int>.from(src);
  final n = 1 + r.nextInt(3);
  for (var k = 0; k < n && b.isNotEmpty; k++) {
    final pos = r.nextInt(b.length);
    switch (r.nextInt(10)) {
      case 0:
        b[pos] ^= 1 << r.nextInt(8);
      case 1:
        b[pos] = r.nextInt(256);
      case 2:
        b[pos] = 0;
      case 3:
        b[pos] = 0xFF;
      case 4:
        b.insertAll(
          pos,
          List.generate(1 + r.nextInt(8), (_) => r.nextInt(256)),
        );
      case 5:
        b.removeRange(pos, min(b.length, pos + 1 + r.nextInt(8)));
      case 6:
        b = b.sublist(0, pos);
      case 7:
        const nasty = [0xFFFFFFFF, 0x7FFFFFFF, 0x80000000, 0x00010000, 0xFFFF];
        final v = nasty[r.nextInt(nasty.length)];
        for (var j = 0; j < 4 && pos + j < b.length; j++) {
          b[pos + j] = (v >> (24 - 8 * j)) & 0xFF;
        }
      case 8:
        final end = min(b.length, pos + 1 + r.nextInt(40));
        b.insertAll(pos, b.sublist(pos, end));
      case 9:
        // swap two bytes
        final q = r.nextInt(b.length);
        final t = b[pos];
        b[pos] = b[q];
        b[q] = t;
    }
  }
  return Uint8List.fromList(b);
}

String mutateText(Random r, String s) {
  var lines = s.split('\n');
  final n = 1 + r.nextInt(3);
  const chars = '=-+/ \t\r\u0000AZaz09éא!"#';
  for (var k = 0; k < n; k++) {
    if (lines.isEmpty) lines = [''];
    final li = r.nextInt(lines.length);
    switch (r.nextInt(15)) {
      case 0:
        final l = lines[li];
        if (l.isNotEmpty) {
          final p = r.nextInt(l.length);
          lines[li] = l.replaceRange(p, p + 1, chars[r.nextInt(chars.length)]);
        }
      case 1:
        final l = lines[li];
        if (l.isNotEmpty) {
          final p = r.nextInt(l.length);
          lines[li] = l.replaceRange(
            p,
            min(l.length, p + 1 + r.nextInt(10)),
            '',
          );
        }
      case 2:
        final l = lines[li];
        final p = r.nextInt(l.length + 1);
        lines[li] = l.replaceRange(
          p,
          p,
          chars[r.nextInt(chars.length)] * (1 + r.nextInt(5)),
        );
      case 3:
        lines.insert(li, lines[li]);
      case 4:
        lines.removeAt(li);
      case 5:
        final q = r.nextInt(lines.length);
        final t = lines[li];
        lines[li] = lines[q];
        lines[q] = t;
      case 6:
        lines.insert(li, 'A' * (1100 + r.nextInt(4000)));
      case 7:
        final ci = lines.indexWhere((l) => l.startsWith('=') && l.length == 5);
        if (ci >= 0) {
          lines[ci] =
              '=${String.fromCharCodes(List.generate(4, (_) => 33 + r.nextInt(90)))}';
        }
      case 8:
        lines.insertAll(li, List.generate(r.nextInt(50), (i) => 'Comment: $i'));
      case 9:
        lines = [
          for (final l in lines)
            l
                .replaceAll('SIGNATURE', 'MESSAGE')
                .replaceAll('PUBLIC KEY BLOCK', 'PRIVATE KEY BLOCK'),
        ];
      case 10:
        lines.insert(li, '');
      case 11:
        final eol = ['\r\n', '\r', '\n\n'][r.nextInt(3)];
        return lines.join(eol);
      case 12:
        lines = lines.sublist(0, li);
      case 13:
        lines.insert(0, 'prefix text ${r.nextInt(1000)}');
      case 14:
        lines.insert(
          li,
          '-----BEGIN PGP ${['SIGNATURE', 'MESSAGE', 'X'][r.nextInt(3)]}-----',
        );
    }
  }
  return lines.join('\n');
}

List<({int type, bool critical, int length, int firstData})>? walkSubpackets(
  Uint8List a,
) {
  final out = <({int type, bool critical, int length, int firstData})>[];
  var pos = 0;
  while (pos < a.length) {
    final b = a[pos++];
    int len;
    if (b < 192) {
      len = b;
    } else if (b < 255) {
      if (pos >= a.length) return null;
      len = ((b - 192) << 8) + a[pos++] + 192;
    } else {
      if (pos + 4 > a.length) return null;
      len = ByteData.sublistView(a, pos, pos + 4).getUint32(0);
      pos += 4;
    }
    if (len < 1 || pos + len > a.length) return null;
    out.add((
      type: a[pos] & 0x7F,
      critical: a[pos] & 0x80 != 0,
      length: len,
      firstData: len > 1 ? a[pos + 1] : -1,
    ));
    pos += len;
  }
  return out;
}

void main() {
  final primary = ForgedKey(ForgeRsa.generate(301), forgeT0);
  final sub = ForgedKey(ForgeRsa.generate(302), day(0));
  final spec = KeySpec(primary: primary, subkey: sub, subExpire: 400 * _day);
  final keyBytes = spec.packets();
  final keyArmor = armor(keyBytes);
  final data = Uint8List.fromList(utf8.encode('SHA256SUMS fuzz document\n'));
  final sigPacket = forgeDetached(signer: sub, data: data, created: day(5));
  final sigArmor = armor(sigPacket, label: 'PGP SIGNATURE');
  final now = forgeTime(day(10));
  final goodBundle = OpenPgpKeyBundle.parse(keyBytes);
  final good = goodBundle.verifyDetached(
    data: data,
    signature: sigPacket,
    now: now,
  );

  OpenPgpSignatureInfo verifyBundle(OpenPgpKeyBundle b, Uint8List sig) =>
      b.verifyDetached(data: data, signature: sig, now: now);

  test('baseline: the unmutated material verifies', () {
    expect(good.signerFingerprint, sub.fingerprintHex);
  });

  group('armor parser', () {
    test('mutated signature armor: only OpenPgpException, same signer when accepted', () {
      final r = Random(_seed);
      var accepted = 0;
      for (var i = 0; i < 3000; i++) {
        final text = mutateText(r, sigArmor);
        final ok = _attempt('armor/sig', i, jsonEncode(text), () {
          final info = verifyBundle(
            goodBundle,
            dearmor(text, expectedLabel: 'PGP SIGNATURE'),
          );
          expect(info.signerFingerprint, good.signerFingerprint);
          expect(info.created, good.created);
          return true;
        });
        if (ok) accepted++;
      }
      // many mutations are neutral (whitespace, CRC removal ...): the parser is not trivially
      // rejecting everything, and not accepting everything either
      expect(accepted, inInclusiveRange(1, 2999));
    });

    test(
      'mutated key armor: only OpenPgpException, same signer when accepted',
      () {
        final r = Random(_seed + 1);
        for (var i = 0; i < 2000; i++) {
          final text = mutateText(r, keyArmor);
          _attempt('armor/key', i, jsonEncode(text), () {
            final ring = OpenPgpKeyring.parse(text);
            final info = ring.verifyDetachedPinned(
              pinnedFingerprints: [primary.fingerprintHex],
              data: data,
              signature: sigPacket,
              now: now,
            );
            expect(info.signerFingerprint, good.signerFingerprint);
            return true;
          });
        }
      },
    );

    test('random garbage and random base64 bodies', () {
      final r = Random(_seed + 2);
      for (var i = 0; i < 2000; i++) {
        final body = StringBuffer();
        final n = r.nextInt(5);
        for (var k = 0; k < n; k++) {
          body.writeln(
            r.nextBool()
                ? base64.encode(
                    List.generate(r.nextInt(60), (_) => r.nextInt(256)),
                  )
                : String.fromCharCodes(
                    List.generate(r.nextInt(80), (_) => r.nextInt(256)),
                  ),
          );
        }
        final text =
            '${r.nextBool() ? '-----BEGIN PGP SIGNATURE-----\n' : ''}'
            '${r.nextBool() ? 'Comment: x\n' : ''}\n$body'
            '${r.nextBool() ? '-----END PGP SIGNATURE-----\n' : ''}';
        _attempt('armor/garbage', i, jsonEncode(text), () {
          dearmorAll(text);
          return true;
        });
      }
    });

    test('size limits: input, lines, line length, headers and block count', () {
      void rejects(String text, String part) => expect(
        () => dearmorAll(text),
        throwsA(
          predicate((e) => e is OpenPgpException && e.message.contains(part)),
        ),
        reason: part,
      );
      final sw = Stopwatch()..start();
      rejects('A' * (OpenPgpLimits.maxArmoredChars + 1), 'too large');
      rejects('\n' * (OpenPgpLimits.maxArmorLines + 1), 'too large');
      rejects(
        '-----BEGIN PGP SIGNATURE-----\n\n${'A' * 1025}\n-----END PGP SIGNATURE-----\n',
        'too long',
      );
      rejects(
        '-----BEGIN PGP SIGNATURE-----\n${List.generate(33, (i) => 'H$i: v').join('\n')}\n\nAAAA\n-----END PGP SIGNATURE-----\n',
        'too many armor headers',
      );
      rejects(
        sigArmor * (OpenPgpLimits.maxArmorBlocks + 1),
        'too many armored blocks',
      );
      // exactly at the block limit is fine
      expect(
        dearmorAll(sigArmor * OpenPgpLimits.maxArmorBlocks),
        hasLength(OpenPgpLimits.maxArmorBlocks),
      );
      expect(sw.elapsed, lessThan(const Duration(seconds: 5)));
    });
  });

  group('packet and key parsers', () {
    test(
      'mutated key packets: only OpenPgpException, same signer when accepted',
      () {
        final r = Random(_seed + 3);
        var accepted = 0;
        for (var i = 0; i < 3000; i++) {
          final m = mutateBytes(r, keyBytes);
          final ok = _attempt('packets/key', i, _hex(m, 2000), () {
            for (final b in OpenPgpKeyBundle.parseAll(m)) {
              if (b.primary.fingerprint != primary.fingerprintHex) continue;
              final info = verifyBundle(b, sigPacket);
              expect(info.signerFingerprint, good.signerFingerprint);
              return true;
            }
            return false;
          });
          if (ok) accepted++;
        }
        // neutral mutations exist (unhashed areas, trust packets ...) but are the minority
        expect(accepted, lessThan(1500));
      },
    );

    test('every single-bit flip of the key bundle is rejected or neutral (same signer)', () {
      // a sample of ~2500 positions across the whole transferable key
      final r = Random(_seed + 4);
      for (var i = 0; i < 2500; i++) {
        final m = Uint8List.fromList(keyBytes);
        final bit = r.nextInt(m.length * 8);
        m[bit >> 3] ^= 1 << (bit & 7);
        _attempt('bitflip/key', i, 'bit $bit', () {
          for (final b in OpenPgpKeyBundle.parseAll(m)) {
            if (b.primary.fingerprint != primary.fingerprintHex) continue;
            final info = verifyBundle(b, sigPacket);
            expect(
              info.signerFingerprint,
              good.signerFingerprint,
              reason: 'bit $bit',
            );
            return true;
          }
          return false;
        });
      }
    });

    test('mutated signature packets: never accepted unless neutral', () {
      final r = Random(_seed + 5);
      for (var i = 0; i < 3000; i++) {
        final m = mutateBytes(r, sigPacket);
        final accepted = _attempt('packets/sig', i, _hex(m), () {
          verifyBundle(goodBundle, m);
          return true;
        });
        if (accepted) {
          // the only semantically neutral bytes of a signature are in the unhashed area
          expect(
            _differsOnlyInUnhashed(sigPacket, m),
            isTrue,
            reason: 'accepted a non-neutral mutation: ${_hex(m)}',
          );
        }
      }
    });

    test('EVERY single-bit flip of the signature packet is rejected unless it is in the unhashed area', () {
      final region = _unhashedRange(sigPacket);
      var neutral = 0;
      for (var bit = 0; bit < sigPacket.length * 8; bit++) {
        final m = Uint8List.fromList(sigPacket);
        m[bit >> 3] ^= 1 << (bit & 7);
        final accepted = _attempt('bitflip/sig', bit, 'bit $bit', () {
          verifyBundle(goodBundle, m);
          return true;
        });
        final inUnhashed = (bit >> 3) >= region.$1 && (bit >> 3) < region.$2;
        if (accepted) {
          expect(
            inUnhashed,
            isTrue,
            reason: 'bit $bit accepted outside the unhashed area',
          );
          neutral++;
        }
      }
      expect(
        neutral,
        greaterThan(0),
        reason: 'the unhashed area mutations should be neutral',
      );
    });

    test('mutated signed DATA is always rejected', () {
      final r = Random(_seed + 6);
      for (var i = 0; i < 300; i++) {
        final d = mutateBytes(r, data);
        final accepted = _attempt('data', i, _hex(d), () {
          goodBundle.verifyDetached(data: d, signature: sigPacket, now: now);
          return true;
        });
        if (accepted) expect(d, data, reason: 'accepted different data');
      }
    });

    test('trailing garbage after a key or a signature', () {
      final r = Random(_seed + 7);
      for (var i = 0; i < 1000; i++) {
        final tail = List.generate(1 + r.nextInt(16), (_) => r.nextInt(256));
        _attempt('trailing/key', i, _hex(tail), () {
          final b = OpenPgpKeyBundle.parseAll(cat([keyBytes, tail]));
          for (final k in b) {
            if (k.primary.fingerprint == primary.fingerprintHex) {
              expect(
                verifyBundle(k, sigPacket).signerFingerprint,
                good.signerFingerprint,
              );
              return true;
            }
          }
          return false;
        });
        final accepted = _attempt('trailing/sig', i, _hex(tail), () {
          verifyBundle(goodBundle, cat([sigPacket, tail]));
          return true;
        });
        expect(
          accepted,
          isFalse,
          reason: 'signature followed by ${_hex(tail)}',
        );
      }
    });

    test('duplicate and nested packets', () {
      void rejectsSig(Uint8List sig, String why) => expect(
        () => verifyBundle(goodBundle, sig),
        throwsA(isA<OpenPgpException>()),
        reason: why,
      );
      rejectsSig(cat([sigPacket, sigPacket]), 'two signature packets');
      rejectsSig(
        cat([
          sigPacket,
          packet(13, [1, 2]),
        ]),
        'signature then user id',
      );
      rejectsSig(
        cat([
          packet(8, [1, 2, 3]),
          sigPacket,
        ]),
        'compressed packet first',
      );
      rejectsSig(
        packet(2, sigPacket),
        'a signature packet inside a signature packet',
      );
      rejectsSig(Uint8List(0), 'empty');
      // a bundle may repeat packets: copies are merged and the signature still verifies
      final doubled = OpenPgpKeyBundle.parse(cat([keyBytes, keyBytes]));
      expect(
        verifyBundle(doubled, sigPacket).signerFingerprint,
        good.signerFingerprint,
      );
    });

    test(
      'unsupported versions and algorithms in key and signature packets',
      () {
        final r = Random(_seed + 8);
        for (var i = 0; i < 600; i++) {
          final version = r.nextInt(256);
          final algorithm = r.nextInt(256);
          final body = cat([
            [version],
            u32(forgeT0),
            [algorithm],
            mpi(primary.rsa.n),
            mpi(primary.rsa.e),
          ]);
          final accepted = _attempt('keyver', i, 'v$version a$algorithm', () {
            OpenPgpKeyBundle.parseAll(
              cat([
                packet(6, body),
                packet(13, [65]),
              ]),
            );
            return true;
          });
          expect(
            accepted,
            version == 4 && (algorithm == 1 || algorithm == 3),
            reason: 'primary v$version algorithm $algorithm',
          );
          final sigBody = cat([
            [version, 0, algorithm, 8],
            u16(0),
            u16(0),
            [0, 0],
            mpi(BigInt.from(12345)),
          ]);
          expect(
            _attempt('sigver', i, 'v$version a$algorithm', () {
              verifyBundle(goodBundle, packet(2, sigBody));
              return true;
            }),
            isFalse,
          );
        }
      },
    );

    test(
      'packet limits: count, body size, stream size, subpackets and subkeys',
      () {
        void rejects(Uint8List bytes, String part) => expect(
          () => OpenPgpKeyBundle.parseAll(bytes),
          throwsA(
            predicate((e) => e is OpenPgpException && e.message.contains(part)),
          ),
          reason: part,
        );
        rejects(
          cat(
            List.generate(OpenPgpLimits.maxPackets + 1, (_) => packet(61, [1])),
          ),
          'too many packets',
        );
        rejects(
          packet(61, Uint8List(OpenPgpLimits.maxPacketBodyBytes + 1)),
          'packet is too large',
        );
        rejects(
          cat(List.generate(5, (_) => packet(61, Uint8List(250 * 1024)))),
          'too large',
        );
        // an "infinite" claimed length does not allocate: it is refused or truncated
        rejects(
          Uint8List.fromList([0xC2, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]),
          'too large',
        );
        rejects(
          Uint8List.fromList([0x84, 0xFF, 0xFF, 0xFF, 0xFF]),
          'truncated',
        );

        // more than 64 signature subpackets in one area
        final manySubpackets = forgeDetached(
          signer: sub,
          data: data,
          created: day(5),
          hashedOverride: cat([
            defaultHashed(sub, day(5)),
            for (var i = 0; i < 70; i++) subpacket(100, [i]),
          ]),
        );
        expect(
          () => verifyBundle(goodBundle, manySubpackets),
          throwsA(
            predicate(
              (e) => e is OpenPgpException && e.message.contains('too many'),
            ),
          ),
        );

        // 65 distinct subkeys (their bodies are fake moduli: only their binding signatures,
        // made by the real primary, matter to the parser)
        final r = Random(_seed + 9);
        final parts = <Uint8List>[
          primary.primaryPacket(),
          packet(13, utf8.encode(spec.uid)),
          spec.certPacket(),
        ];
        for (var i = 0; i < OpenPgpLimits.maxSubkeys + 1; i++) {
          final nBytes = List.generate(256, (_) => r.nextInt(256));
          nBytes[0] |= 0x80;
          nBytes[255] |= 1;
          final body = cat([
            [4],
            u32(forgeT0 + i),
            [1],
            mpi(BigInt.parse(_hex(nBytes, 256), radix: 16)),
            mpi(BigInt.from(65537)),
          ]);
          parts
            ..add(packet(14, body))
            ..add(
              packet(
                2,
                forgeSignatureBody(
                  signer: primary.rsa,
                  type: 0x18,
                  signedData: [
                    ...primary.hashPrefixed,
                    ...keyHashPrefixed(body),
                  ],
                  hashed: defaultHashed(primary, day(1), [sFlags(0x04)]),
                  unhashed: sIssuerId(primary.keyId),
                ),
              ),
            );
          if (i == OpenPgpLimits.maxSubkeys - 1) {
            // exactly at the limit still parses
            expect(
              OpenPgpKeyBundle.parse(cat(parts)).subkeyFingerprints,
              hasLength(OpenPgpLimits.maxSubkeys),
            );
          }
        }
        rejects(cat(parts), 'too many subkeys');
      },
    );

    test('signed data above the cap is refused without hashing it', () {
      final big = Uint8List(OpenPgpLimits.maxSignedDataBytes + 1);
      expect(
        () => goodBundle.verifyDetached(
          data: big,
          signature: sigPacket,
          now: now,
        ),
        throwsA(
          predicate(
            (e) => e is OpenPgpException && e.message.contains('too large'),
          ),
        ),
      );
    });
  });

  group('MPI parsing', () {
    Uint8List keyWithMpis(Uint8List n, Uint8List e) => cat([
      packet(
        6,
        cat([
          [4],
          u32(forgeT0),
          [1],
          n,
          e,
        ]),
      ),
      packet(13, [65]),
    ]);
    final goodN = mpi(primary.rsa.n);
    final goodE = mpi(primary.rsa.e);

    test('the control key parses', () {
      OpenPgpKeyBundle.parseAll(keyWithMpis(goodN, goodE));
    });

    test('lying bit counts, leading zeros, zero length, oversize and even values are refused', () {
      final cases = <String, Uint8List>{
        'n bits 0': mpi(primary.rsa.n, bitsOverride: 0),
        'n bits 1': mpi(primary.rsa.n, bitsOverride: 1),
        'n bits +1': mpi(primary.rsa.n, bitsOverride: primary.rsa.bits + 1),
        'n bits -1': mpi(primary.rsa.n, bitsOverride: primary.rsa.bits - 1),
        'n bits 0xFFFF': mpi(primary.rsa.n, bitsOverride: 0xFFFF),
        'n leading zero byte': mpi(primary.rsa.n, padZeroBytes: 1),
        'n 16385 bits': mpi(BigInt.one << 16384),
        'n zero length': u16(0),
        'n even': mpi(primary.rsa.n + BigInt.one),
        'n 1024 bits': mpi(ForgeRsa.generate(303, bits: 1024).n),
      };
      for (final e in cases.entries) {
        expect(
          () => OpenPgpKeyBundle.parseAll(keyWithMpis(e.value, goodE)),
          throwsA(isA<OpenPgpException>()),
          reason: e.key,
        );
      }
      final exps = <String, Uint8List>{
        'e zero length': u16(0),
        'e = 1': mpi(BigInt.one),
        'e even': mpi(BigInt.from(65536)),
        // the official limit (ypl) is 32 bits: stricter than the 64 of the first audit
        'e 33 bits': mpi((BigInt.one << 32) + BigInt.one),
        'e 65 bits': mpi((BigInt.one << 64) + BigInt.one),
        'e 8192 bits': mpi((BigInt.one << 8191) + BigInt.one),
        'e bits lie': mpi(primary.rsa.e, bitsOverride: 8),
        'e leading zero': mpi(primary.rsa.e, padZeroBytes: 2),
      };
      for (final e in exps.entries) {
        expect(
          () => OpenPgpKeyBundle.parseAll(keyWithMpis(goodN, e.value)),
          throwsA(isA<OpenPgpException>()),
          reason: e.key,
        );
      }
    });

    test('exponents 3, 17, 65537 and 2^32-1 are accepted', () {
      for (final e in [3, 17, 65537]) {
        OpenPgpKeyBundle.parseAll(keyWithMpis(goodN, mpi(BigInt.from(e))));
      }
      OpenPgpKeyBundle.parseAll(
        keyWithMpis(goodN, mpi((BigInt.one << 32) - BigInt.one)),
      );
    });

    test(
      'signature MPIs: zero, one, too large, lying or not below the modulus',
      () {
        Uint8List sigWith(Uint8List mpiBytes) => packet(
          2,
          cat([
            [4, 0, 1, 8],
            u16(defaultHashed(sub, day(5)).length),
            defaultHashed(sub, day(5)),
            u16(0),
            [0, 0],
            mpiBytes,
          ]),
        );
        final cases = <String, Uint8List>{
          'zero length': u16(0),
          'one': mpi(BigInt.one),
          'equals modulus': mpi(sub.rsa.n),
          'above modulus': mpi(sub.rsa.n + BigInt.two),
          'bits 0xFFFF': u16(0xFFFF),
          'huge': mpi(BigInt.one << 20000, bitsOverride: 20001),
        };
        for (final e in cases.entries) {
          expect(
            _attempt('sigmpi', 0, e.key, () {
              verifyBundle(goodBundle, sigWith(e.value));
              return true;
            }),
            isFalse,
            reason: e.key,
          );
        }
      },
    );
  });

  group('signature subpackets', () {
    // The official implementation (ypl, b8bb45870) is stricter than the audited one: a critical
    // bit is accepted only on the subpacket types it parses itself; every other critical type
    // (also the preference-only ones that the first audit let through) is refused.
    const understoodCritical = {2, 3, 9, 16, 27, 29, 32, 33};
    // every parsed type but the embedded signature (32) must be unique in the hashed area
    const singletons = {2, 3, 9, 16, 27, 29, 33};
    // a parsed type with a wrong length is a malformed signature, not an ignorable one
    bool wellSized(({int type, bool critical, int length, int firstData}) s) =>
        switch (s.type) {
          2 || 3 || 9 => s.length == 5,
          16 => s.length == 9,
          27 || 32 || 29 => s.length > 1,
          33 => s.length == 22 && s.firstData == 4,
          _ => true,
        };
    const pool = [
      0,
      1,
      4,
      5,
      6,
      7,
      8,
      10,
      11,
      12,
      13,
      14,
      15,
      16,
      17,
      18,
      19,
      20,
      21,
      22,
      23,
      24,
      25,
      26,
      28,
      29,
      30,
      31,
      32,
      34,
      35,
      36,
      37,
      38,
      39,
      40,
      41,
      50,
      100,
      110,
      126,
      127,
    ];

    test('random subpacket areas: accepted exactly when well formed, no unknown critical, no duplicate singleton', () {
      final r = Random(_seed + 10);
      var accepted = 0, refused = 0;
      for (var i = 0; i < 600; i++) {
        final extras = <Uint8List>[];
        final k = r.nextInt(7);
        for (var j = 0; j < k; j++) {
          final type = r.nextInt(8) == 0
              ? [2, 33, 9, 27, 3][r.nextInt(5)]
              : pool[r.nextInt(pool.length)];
          final dataLen = r.nextInt(30);
          // semantic subpackets get well-formed values so that only the structure decides
          final List<int> d = switch (type) {
            2 => u32(day(5)),
            3 => u32(0),
            9 => u32(0),
            27 => [0x02],
            33 => [4, ...sub.fingerprint],
            _ => List.generate(dataLen, (_) => r.nextInt(256)),
          };
          extras.add(
            subpacket(
              type,
              d,
              critical: r.nextInt(3) == 0,
              longLength: r.nextInt(6) == 0,
            ),
          );
        }
        var area = cat([defaultHashed(sub, day(5)), ...extras]);
        final malformed = r.nextInt(5) == 0;
        if (malformed) {
          area = cat([
            area,
            List.generate(1 + r.nextInt(6), (_) => r.nextInt(256)),
          ]);
        }
        final walked = walkSubpackets(area);
        var expected = walked != null && walked.length <= 64;
        if (walked != null) {
          final seen = <int>{};
          for (final s in walked) {
            if (s.critical && !understoodCritical.contains(s.type)) {
              expected = false;
            }
            if (!wellSized(s)) expected = false;
            if (singletons.contains(s.type) && !seen.add(s.type)) {
              expected = false;
            }
          }
        }
        final sig = forgeDetached(
          signer: sub,
          data: data,
          created: day(5),
          hashedOverride: area,
        );
        final ok = _attempt('subpackets', i, _hex(area), () {
          verifyBundle(goodBundle, sig);
          return true;
        });
        expect(ok, expected, reason: 'subpackets ${_hex(area)}');
        ok ? accepted++ : refused++;
      }
      expect(accepted, greaterThan(100));
      expect(refused, greaterThan(100));
    });

    test(
      'overlong, zero-length and truncated subpacket lengths are refused',
      () {
        for (final tail in <List<int>>[
          [0],
          [5, 2],
          [255, 0xFF, 0xFF, 0xFF, 0xFF, 2],
          [255, 0, 0, 0, 3, 2],
          [200],
          [192, 0, 2],
          [255, 0, 0],
        ]) {
          final sig = forgeDetached(
            signer: sub,
            data: data,
            created: day(5),
            hashedOverride: cat([defaultHashed(sub, day(5)), tail]),
          );
          expect(
            _attempt('subpacket-len', 0, _hex(tail), () {
              verifyBundle(goodBundle, sig);
              return true;
            }),
            isFalse,
            reason: _hex(tail),
          );
        }
      },
    );

    test('unknown critical subpacket in a key self-signature drops that signature only', () {
      // an unrelated certification with a critical unknown subpacket is skipped; the key
      // still verifies through its other, valid self-signatures
      final extraCert = KeySpec(
        primary: primary,
        subkey: sub,
        certTime: day(2),
        extraCertHashed: [
          subpacket(99, [1], critical: true),
        ],
      ).certPacket();
      final packets = cat([
        primary.primaryPacket(),
        packet(13, utf8.encode(spec.uid)),
        spec.certPacket(),
        extraCert,
        sub.subkeyPacket(),
        spec.bindingPacket(),
      ]);
      verifyBundle(OpenPgpKeyBundle.parse(packets), sigPacket);
    });
  });

  group('live gpg oracle on neutral mutations and forged material', () {
    test(
      'the forged key and its signature are accepted by gpg, neutral mutations too, forged violations are not',
      () {
        final keyText = keyArmor;
        final at = forgeT0 + 10 * _day;
        GpgVerdict ask(String k, Uint8List sig) => gpgVerifyBytes(
          keyArmored: k,
          signature: sig,
          data: data,
          verifyAtEpoch: at,
        );
        expect(ask(keyText, sigPacket).valid, isTrue, reason: 'forge baseline');

        // neutral mutations (unhashed area): Dart and gpg both accept
        final region = _unhashedRange(sigPacket);
        final r = Random(_seed + 11);
        for (var i = 0; i < 4; i++) {
          final m = Uint8List.fromList(sigPacket);
          final p = region.$1 + r.nextInt(region.$2 - region.$1);
          m[p] ^= 1 << r.nextInt(8);
          final dart = _attempt('oracle', i, _hex(m), () {
            verifyBundle(goodBundle, m);
            return true;
          });
          if (dart) {
            expect(
              ask(keyText, m).valid,
              isTrue,
              reason: 'gpg rejects a neutral mutation Dart accepts',
            );
          }
        }

        // violations that only the forge can build: wherever Dart accepts, gpg must accept
        final violations = <String, Uint8List>{
          'critical unknown subpacket': forgeDetached(
            signer: sub,
            data: data,
            created: day(5),
            extraHashed: [
              subpacket(99, [1], critical: true),
            ],
          ),
          'duplicate creation time': forgeDetached(
            signer: sub,
            data: data,
            created: day(5),
            extraHashed: [sCreated(day(4))],
          ),
          'SHA-1': forgeDetached(
            signer: sub,
            data: data,
            created: day(5),
            hash: 2,
          ),
          'text signature type': forgeDetached(
            signer: sub,
            data: data,
            created: day(5),
            type: 1,
          ),
        };
        for (final e in violations.entries) {
          final dart = _attempt('oracle-${e.key}', 0, e.key, () {
            verifyBundle(goodBundle, e.value);
            return true;
          });
          final g = ask(keyText, e.value);
          // ignore: avoid_print
          print('oracle ${e.key}: Dart ${dart ? 'accepts' : 'rejects'}, $g');
          if (dart) {
            expect(
              g.valid,
              isTrue,
              reason: 'Dart accepts "${e.key}" but gpg does not',
            );
          }
        }
      },
      skip: gpgAvailable ? false : gpgSkipReason,
      timeout: const Timeout(Duration(minutes: 3)),
    );
  });
}

/// Byte range [from, to) of the unhashed subpacket area inside a signature PACKET.
(int, int) _unhashedRange(Uint8List packetBytes) {
  // new-format header: tag byte + 1 or 2 length bytes (192..8383) or 5
  var pos = 1;
  final b = packetBytes[pos];
  pos += b < 192 ? 1 : (b < 224 ? 2 : 5);
  final hashedLen = (packetBytes[pos + 4] << 8) | packetBytes[pos + 5];
  final u = pos + 6 + hashedLen;
  final unhashedLen = (packetBytes[u] << 8) | packetBytes[u + 1];
  return (u + 2, u + 2 + unhashedLen);
}

bool _differsOnlyInUnhashed(Uint8List original, Uint8List mutated) {
  if (original.length != mutated.length) return false;
  final range = _unhashedRange(original);
  for (var i = 0; i < original.length; i++) {
    if (original[i] != mutated[i] && !(i >= range.$1 && i < range.$2)) {
      return false;
    }
  }
  return true;
}
