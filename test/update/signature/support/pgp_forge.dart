// Test-only OpenPGP "forge": builds REAL, cryptographically valid RSA keys, key bundles and
// signatures from scratch, with full control over every field (subpackets, critical bits,
// flags, expiries, hash algorithms, back-signatures, MPI encodings ...).
//
// Why: gpg only produces well-formed output. To prove that the verifier rejects a signature
// "for the right reason" (policy, not broken maths) the test needs signatures that verify
// mathematically but violate exactly one rule. The keys are throw-away values derived from a
// seed at test time; nothing secret is stored in the repository.
//
// It is deliberately NOT part of lib/: it signs.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

const int forgeT0 = 1767225600; // 2026-01-01T00:00:00Z

DateTime forgeTime(int epoch) =>
    DateTime.fromMillisecondsSinceEpoch(epoch * 1000, isUtc: true);

// ------------------------------------------------------------------ RSA

class ForgeRsa {
  ForgeRsa._(this.p, this.q, this.e)
    : n = p * q,
      d = e.modInverse((p - BigInt.one) * (q - BigInt.one)),
      dp = e.modInverse(p - BigInt.one),
      dq = e.modInverse(q - BigInt.one),
      qinv = q.modInverse(p);

  final BigInt p, q, e, n, d, dp, dq, qinv;

  int get bits => n.bitLength;

  static final Map<String, ForgeRsa> _cache = {};

  /// Deterministic key for [seed]; cached because prime search is the slow part.
  static ForgeRsa generate(int seed, {int bits = 2048}) {
    return _cache.putIfAbsent('$seed/$bits', () {
      final rng = Random(seed);
      final e = BigInt.from(65537);
      while (true) {
        final p = _prime(rng, bits ~/ 2);
        final q = _prime(rng, bits ~/ 2);
        if (p == q) continue;
        if ((p * q).bitLength != bits) continue;
        if ((p - BigInt.one) % e == BigInt.zero) continue;
        if ((q - BigInt.one) % e == BigInt.zero) continue;
        return ForgeRsa._(p, q, e);
      }
    });
  }

  BigInt sign(BigInt m) {
    final s1 = m.modPow(dp, p);
    final s2 = m.modPow(dq, q);
    var h = (qinv * (s1 - s2)) % p;
    if (h.isNegative) h += p;
    return s2 + h * q;
  }

  static final List<int> _smallPrimes = () {
    final result = <int>[];
    for (var i = 3; result.length < 400; i += 2) {
      if (result.every((p) => i % p != 0)) result.add(i);
    }
    return result;
  }();

  static BigInt _prime(Random rng, int bits) {
    while (true) {
      final bytes = Uint8List(bits ~/ 8);
      for (var i = 0; i < bytes.length; i++) {
        bytes[i] = rng.nextInt(256);
      }
      bytes[0] |= 0xC0; // top two bits: product has the full length
      bytes[bytes.length - 1] |= 1;
      final c = _big(bytes);
      if (_smallPrimes.any((p) => c % BigInt.from(p) == BigInt.zero)) continue;
      if (_millerRabin(c)) return c;
    }
  }

  static bool _millerRabin(BigInt n) {
    final nm1 = n - BigInt.one;
    var d = nm1;
    var r = 0;
    while (d.isEven) {
      d >>= 1;
      r++;
    }
    for (final a in const [2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37]) {
      var x = BigInt.from(a).modPow(d, n);
      if (x == BigInt.one || x == nm1) continue;
      var composite = true;
      for (var i = 1; i < r; i++) {
        x = (x * x) % n;
        if (x == nm1) {
          composite = false;
          break;
        }
      }
      if (composite) return false;
    }
    return true;
  }
}

BigInt _big(List<int> bytes) {
  if (bytes.isEmpty) return BigInt.zero;
  return BigInt.parse(
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
    radix: 16,
  );
}

Uint8List bigToBytes(BigInt v, int length) {
  final out = Uint8List(length);
  var x = v;
  for (var i = length - 1; i >= 0; i--) {
    out[i] = (x & BigInt.from(0xFF)).toInt();
    x >>= 8;
  }
  return out;
}

// ------------------------------------------------------------ encodings

Uint8List cat(Iterable<List<int>> parts) {
  final b = BytesBuilder(copy: false);
  for (final p in parts) {
    b.add(p);
  }
  return b.toBytes();
}

Uint8List u16(int v) => Uint8List.fromList([(v >> 8) & 0xFF, v & 0xFF]);
Uint8List u32(int v) => Uint8List.fromList([
  (v >> 24) & 0xFF,
  (v >> 16) & 0xFF,
  (v >> 8) & 0xFF,
  v & 0xFF,
]);

/// An MPI. [bitsOverride] writes a (lying) bit count instead of the real one.
Uint8List mpi(BigInt v, {int? bitsOverride, int? padZeroBytes}) {
  final bits = v.bitLength;
  final len = (bits + 7) >> 3;
  return cat([
    u16(bitsOverride ?? bits),
    if (padZeroBytes != null) Uint8List(padZeroBytes),
    bigToBytes(v, len),
  ]);
}

Uint8List packet(int tag, List<int> body, {bool oldFormat = false}) {
  if (oldFormat) {
    if (body.length < 256) {
      return cat([
        [0x80 | (tag << 2), body.length],
        body,
      ]);
    }
    return cat([
      [0x80 | (tag << 2) | 1],
      u16(body.length),
      body,
    ]);
  }
  final header = <int>[0xC0 | tag];
  final n = body.length;
  if (n < 192) {
    header.add(n);
  } else if (n < 8384) {
    header
      ..add(((n - 192) >> 8) + 192)
      ..add((n - 192) & 0xFF);
  } else {
    header
      ..add(255)
      ..addAll(u32(n));
  }
  return cat([header, body]);
}

/// A signature subpacket. [type] without the critical bit.
Uint8List subpacket(
  int type,
  List<int> data, {
  bool critical = false,
  bool longLength = false,
}) {
  final n = data.length + 1;
  final length = <int>[];
  if (longLength) {
    length
      ..add(255)
      ..addAll(u32(n));
  } else if (n < 192) {
    length.add(n);
  } else if (n < 16320) {
    length
      ..add(((n - 192) >> 8) + 192)
      ..add((n - 192) & 0xFF);
  } else {
    length
      ..add(255)
      ..addAll(u32(n));
  }
  return cat([
    length,
    [type | (critical ? 0x80 : 0)],
    data,
  ]);
}

Uint8List sCreated(int t, {bool critical = false}) =>
    subpacket(2, u32(t), critical: critical);
Uint8List sSigExpire(int seconds) => subpacket(3, u32(seconds));
Uint8List sKeyExpire(int seconds) => subpacket(9, u32(seconds));
Uint8List sFlags(int flags, {bool critical = false}) =>
    subpacket(27, [flags], critical: critical);
Uint8List sIssuerFpr(List<int> fpr) => subpacket(33, [4, ...fpr]);
Uint8List sIssuerId(List<int> keyId) => subpacket(16, keyId);
Uint8List sReason(int code, [String text = '']) =>
    subpacket(29, [code, ...utf8.encode(text)]);
Uint8List sEmbedded(List<int> sigBody) => subpacket(32, sigBody);

// ------------------------------------------------------------------ keys

Uint8List keyBody(ForgeRsa k, int created, {int algorithm = 1}) => cat([
  [4],
  u32(created),
  [algorithm],
  mpi(k.n),
  mpi(k.e),
]);

Uint8List keyHashPrefixed(Uint8List body) => cat([
  [0x99],
  u16(body.length),
  body,
]);

Uint8List fingerprintBytes(Uint8List body) =>
    Uint8List.fromList(crypto.sha1.convert(keyHashPrefixed(body)).bytes);

String hex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join().toUpperCase();

/// One RSA key as it appears in a transferable key: body, fingerprint, key id.
class ForgedKey {
  ForgedKey(this.rsa, this.created) : body = keyBody(rsa, created) {
    fingerprint = fingerprintBytes(body);
  }

  final ForgeRsa rsa;
  final int created;
  final Uint8List body;
  late final Uint8List fingerprint;

  String get fingerprintHex => hex(fingerprint);
  Uint8List get keyId => Uint8List.sublistView(fingerprint, 12);
  Uint8List get hashPrefixed => keyHashPrefixed(body);
  Uint8List primaryPacket() => packet(6, body);
  Uint8List subkeyPacket() => packet(14, body);
}

Uint8List _emsa(int hashAlg, List<int> digest, int k) {
  const prefixes = <int, List<int>>{
    1: [
      0x30,
      0x20,
      0x30,
      0x0c,
      0x06,
      0x08,
      0x2a,
      0x86,
      0x48,
      0x86,
      0xf7,
      0x0d,
      0x02,
      0x05,
      0x05,
      0x00,
      0x04,
      0x10,
    ],
    2: [
      0x30,
      0x21,
      0x30,
      0x09,
      0x06,
      0x05,
      0x2b,
      0x0e,
      0x03,
      0x02,
      0x1a,
      0x05,
      0x00,
      0x04,
      0x14,
    ],
    8: [
      0x30,
      0x31,
      0x30,
      0x0d,
      0x06,
      0x09,
      0x60,
      0x86,
      0x48,
      0x01,
      0x65,
      0x03,
      0x04,
      0x02,
      0x01,
      0x05,
      0x00,
      0x04,
      0x20,
    ],
    9: [
      0x30,
      0x41,
      0x30,
      0x0d,
      0x06,
      0x09,
      0x60,
      0x86,
      0x48,
      0x01,
      0x65,
      0x03,
      0x04,
      0x02,
      0x02,
      0x05,
      0x00,
      0x04,
      0x30,
    ],
    10: [
      0x30,
      0x51,
      0x30,
      0x0d,
      0x06,
      0x09,
      0x60,
      0x86,
      0x48,
      0x01,
      0x65,
      0x03,
      0x04,
      0x02,
      0x03,
      0x05,
      0x00,
      0x04,
      0x40,
    ],
    11: [
      0x30,
      0x2d,
      0x30,
      0x0d,
      0x06,
      0x09,
      0x60,
      0x86,
      0x48,
      0x01,
      0x65,
      0x03,
      0x04,
      0x02,
      0x04,
      0x05,
      0x00,
      0x04,
      0x1c,
    ],
  };
  final t = [...prefixes[hashAlg]!, ...digest];
  final em = Uint8List(k)
    ..[1] = 1
    ..fillRange(2, k - t.length - 1, 0xFF);
  em.setRange(k - t.length, k, t);
  return em;
}

crypto.Hash _hash(int alg) => switch (alg) {
  1 => crypto.md5,
  2 => crypto.sha1,
  8 => crypto.sha256,
  9 => crypto.sha384,
  10 => crypto.sha512,
  11 => crypto.sha224,
  _ => throw ArgumentError('hash $alg'),
};

/// Builds a v4 signature BODY (no packet header) that verifies mathematically.
///
/// [signedData] is what precedes the trailer (document, or key/uid material).
/// [hashed] / [unhashed] are concatenations of [subpacket]s; the creation time and the issuer
/// are NOT added automatically (pass [sCreated] / [sIssuerFpr] yourself or use [defaultHashed]).
Uint8List forgeSignatureBody({
  required ForgeRsa signer,
  required int type,
  required List<int> signedData,
  int hash = 8,
  List<int> hashed = const [],
  List<int> unhashed = const [],
  int version = 4,
  int pubAlg = 1,
  bool badSignature = false,
  int? leftBitsOverride,
  List<int> trailingBytes = const [],
  int? signatureMpiBits,
  int? signatureMpiPad,
}) {
  final hashedArea = cat([
    [version, type, pubAlg, hash],
    u16(hashed.length),
    hashed,
  ]);
  final trailer = cat([
    hashedArea,
    [0x04, 0xFF],
    u32(hashedArea.length),
  ]);
  final digest = _hash(hash).convert([...signedData, ...trailer]).bytes;
  final k = (signer.n.bitLength + 7) >> 3;
  final em = _emsa(hash, digest, k);
  var s = signer.sign(_big(em));
  if (badSignature) s = s ^ BigInt.one;
  return cat([
    hashedArea,
    u16(unhashed.length),
    unhashed,
    u16(leftBitsOverride ?? ((digest[0] << 8) | digest[1])),
    mpi(s, bitsOverride: signatureMpiBits, padZeroBytes: signatureMpiPad),
    trailingBytes,
  ]);
}

/// A standard hashed area: issuer fingerprint + creation time + extras.
Uint8List defaultHashed(
  ForgedKey issuer,
  int created, [
  List<List<int>> extra = const [],
]) => cat([sIssuerFpr(issuer.fingerprint), sCreated(created), ...extra]);

Uint8List userIdData(List<int> uid) => cat([
  [0xB4],
  u32(uid.length),
  uid,
]);

/// Everything needed to describe one transferable public key.
class KeySpec {
  KeySpec({
    required this.primary,
    required this.subkey,
    this.uid = 'Forge <forge@example.invalid>',
    this.certFlags = 0x01,
    this.subFlags = 0x02,
    this.primaryExpire,
    this.subExpire,
    this.certTime,
    this.bindTime,
    this.backSig = true,
    this.backSigInHashed = false,
    this.certHash = 8,
    this.bindHash = 8,
    this.extraCertHashed = const [],
    this.extraBindHashed = const [],
    this.backSigHash = 8,
    this.backSigCreated,
    this.backSigType = 0x19,
  });

  final ForgedKey primary;
  final ForgedKey subkey;
  final String uid;
  final int certFlags;
  final int subFlags;
  final int? primaryExpire;
  final int? subExpire;
  final int? certTime;
  final int? bindTime;
  final bool backSig;
  final bool backSigInHashed;
  final int certHash;
  final int bindHash;
  final List<List<int>> extraCertHashed;
  final List<List<int>> extraBindHashed;
  final int backSigHash;
  final int? backSigCreated;
  final int backSigType;

  /// The self-certification packet over the user id.
  Uint8List certPacket() {
    final t = certTime ?? primary.created;
    final sig = forgeSignatureBody(
      signer: primary.rsa,
      type: 0x13,
      signedData: [
        ...primary.hashPrefixed,
        ...userIdData(utf8.encode(uid)),
      ],
      hash: certHash,
      hashed: defaultHashed(primary, t, [
        sFlags(certFlags),
        if (primaryExpire != null) sKeyExpire(primaryExpire!),
        ...extraCertHashed,
      ]),
      unhashed: sIssuerId(primary.keyId),
    );
    return packet(2, sig);
  }

  Uint8List backSignatureBody() => forgeSignatureBody(
    signer: subkey.rsa,
    type: backSigType,
    signedData: [...primary.hashPrefixed, ...subkey.hashPrefixed],
    hash: backSigHash,
    hashed: cat([
      sIssuerFpr(subkey.fingerprint),
      sCreated(backSigCreated ?? bindTime ?? subkey.created),
    ]),
    unhashed: sIssuerId(subkey.keyId),
  );

  Uint8List bindingPacket() {
    final t = bindTime ?? subkey.created;
    final back = backSig ? backSignatureBody() : null;
    final sig = forgeSignatureBody(
      signer: primary.rsa,
      type: 0x18,
      signedData: [...primary.hashPrefixed, ...subkey.hashPrefixed],
      hash: bindHash,
      hashed: defaultHashed(primary, t, [
        sFlags(subFlags),
        if (subExpire != null) sKeyExpire(subExpire!),
        if (back != null && backSigInHashed) sEmbedded(back),
        ...extraBindHashed,
      ]),
      unhashed: cat([
        sIssuerId(primary.keyId),
        if (back != null && !backSigInHashed) sEmbedded(back),
      ]),
    );
    return packet(2, sig);
  }

  /// pub, uid, cert, sub, binding: the usual order.
  Uint8List packets() => cat([
    primary.primaryPacket(),
    packet(13, utf8.encode(uid)),
    certPacket(),
    subkey.subkeyPacket(),
    bindingPacket(),
  ]);

  /// A revocation (0x28) of the subkey, signed by the primary.
  Uint8List subkeyRevocationPacket({
    required int created,
    int reason = 2,
    int hash = 8,
    List<List<int>> extra = const [],
  }) {
    return packet(
      2,
      forgeSignatureBody(
        signer: primary.rsa,
        type: 0x28,
        signedData: [...primary.hashPrefixed, ...subkey.hashPrefixed],
        hash: hash,
        hashed: defaultHashed(primary, created, [sReason(reason), ...extra]),
        unhashed: sIssuerId(primary.keyId),
      ),
    );
  }

  /// A revocation (0x20) of the primary key, signed by the primary.
  Uint8List primaryRevocationPacket({
    required int created,
    int reason = 2,
    int hash = 8,
    List<List<int>> extra = const [],
  }) {
    return packet(
      2,
      forgeSignatureBody(
        signer: primary.rsa,
        type: 0x20,
        signedData: primary.hashPrefixed,
        hash: hash,
        hashed: defaultHashed(primary, created, [sReason(reason), ...extra]),
        unhashed: sIssuerId(primary.keyId),
      ),
    );
  }
}

/// A detached signature PACKET over [data].
Uint8List forgeDetached({
  required ForgedKey signer,
  required List<int> data,
  required int created,
  int hash = 8,
  int type = 0x00,
  List<List<int>> extraHashed = const [],
  List<int>? hashedOverride,
  List<int>? unhashed,
  bool badSignature = false,
  int version = 4,
  int pubAlg = 1,
  int? leftBitsOverride,
  List<int> trailingBytes = const [],
}) {
  return packet(
    2,
    forgeSignatureBody(
      signer: signer.rsa,
      type: type,
      signedData: data,
      hash: hash,
      hashed: hashedOverride ?? defaultHashed(signer, created, extraHashed),
      unhashed: unhashed ?? sIssuerId(signer.keyId),
      badSignature: badSignature,
      version: version,
      pubAlg: pubAlg,
      leftBitsOverride: leftBitsOverride,
      trailingBytes: trailingBytes,
    ),
  );
}

// ---------------------------------------------------------------- armor

int crc24(List<int> data) {
  var crc = 0xB704CE;
  for (final byte in data) {
    crc ^= byte << 16;
    for (var i = 0; i < 8; i++) {
      crc <<= 1;
      if (crc & 0x1000000 != 0) crc ^= 0x1864CFB;
    }
  }
  return crc & 0xFFFFFF;
}

String armor(
  List<int> data, {
  String label = 'PGP PUBLIC KEY BLOCK',
  bool crc = true,
  List<String> headers = const [],
  String eol = '\n',
  int lineLength = 64,
}) {
  final b64 = base64.encode(data);
  final lines = <String>[
    for (var i = 0; i < b64.length; i += lineLength)
      b64.substring(i, min(i + lineLength, b64.length)),
  ];
  final c = crc24(data);
  return [
    '-----BEGIN $label-----',
    ...headers,
    '',
    ...lines,
    if (crc) '=${base64.encode([(c >> 16) & 0xFF, (c >> 8) & 0xFF, c & 0xFF])}',
    '-----END $label-----',
    '',
  ].join(eol);
}
