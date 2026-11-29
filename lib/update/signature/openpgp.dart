// A minimal, dependency-light OpenPGP (RFC 4880 / RFC 9580 v4) verifier: exactly what
// the release-signature check needs and nothing more.
//
//   * parse ASCII armor and binary packets;
//   * parse a v4 RSA public key with its subkeys, and validate their self-signatures
//     (user-id certification, subkey binding, key/subkey revocation, key flags, expiry);
//   * verify a detached binary-document signature (type 0x00) made by one of the signing
//     subkeys of the key (or, only when the caller asks for it, by the primary key itself).
//
// It never signs, never decrypts and never trusts a key by itself: the caller pins the
// PRIMARY key fingerprint. The verifier accepts SHA-256/384/512 and RSA keys
// of 2048–8192 bits, and rejects unsupported critical subpackets.
//
// Security audit (docs/security/openpgp-audit.md): revocations are honoured wherever they sit
// in the key block, in any armor block and whatever their digest; a verified revocation is
// never dropped. Everything that cannot be fully understood about a signature is an error,
// never a silent pass. Every failure is an [OpenPgpException].
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

/// The only exception type this library throws (see [OpenPgpLimits] for the size limits).
class OpenPgpException implements Exception {
  OpenPgpException(this.message);
  final String message;
  @override
  String toString() => 'OpenPgpException: $message';
}

/// Input that is well formed but uses a feature outside the supported subset.
class OpenPgpUnsupportedException extends OpenPgpException {
  OpenPgpUnsupportedException(super.message);
}

/// The key bundle is older than what the caller already knows exists: a rollback or a stale
/// copy that may be missing a later revocation.
class OpenPgpStaleKeyException extends OpenPgpException {
  OpenPgpStaleKeyException(super.message);
}

/// Hard limits that bound CPU and memory for attacker-supplied input.
abstract final class OpenPgpLimits {
  /// Characters of armored text (release key block <= 256 KiB, signature <= 64 KiB).
  static const int maxArmoredChars = 1024 * 1024;
  static const int maxArmorLines = 20000;
  static const int maxArmorLineChars = 1024;
  static const int maxArmorHeaders = 32;
  static const int maxArmorBlocks = 16;

  /// Decoded packet stream of one input.
  static const int maxPacketStreamBytes = 1024 * 1024;
  static const int maxPacketBodyBytes = 256 * 1024;
  static const int maxPackets = 512;
  static const int maxSubpacketsPerArea = 64;
  static const int maxSubkeys = 64;
  static const int maxForeignCertifications = 16;

  /// RSA modulus / exponent sizes. The modulus floor is [minimumRsaBits].
  static const int maxModulusBits = 8192;
  static const int maxExponentBits = 32;

  /// The signed document (SHA256SUMS and the manifest are far smaller).
  static const int maxSignedDataBytes = 64 * 1024 * 1024;
}

const int _tagSignature = 2;
const int _tagSecretKey = 5;
const int _tagPublicKey = 6;
const int _tagSecretSubkey = 7;
const int _tagMarker = 10;
const int _tagTrust = 12;
const int _tagUserId = 13;
const int _tagPublicSubkey = 14;
const int _tagUserAttribute = 17;

const int _sigBinaryDocument = 0x00;
const int _sigPositiveCert = 0x13;
const int _sigGenericCert = 0x10;
const int _sigSubkeyBinding = 0x18;
const int _sigPrimaryKeyBinding = 0x19;
const int _sigDirectKey = 0x1F;
const int _sigKeyRevocation = 0x20;
const int _sigSubkeyRevocation = 0x28;

const int _subCreation = 2;
const int _subExpiration = 3;
const int _subKeyExpiration = 9;
const int _subIssuer = 16;
const int _subKeyFlags = 27;
const int _subReason = 29;
const int _subEmbeddedSignature = 32;
const int _subIssuerFingerprint = 33;

const int _flagSign = 0x02;

const int minimumRsaBits = 2048;
const int _maximumRsaBits = OpenPgpLimits.maxModulusBits;
const Duration _clockSkew = Duration(hours: 24);

List<int> _hexBytes(String hex) => [
  for (var i = 0; i < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
];

/// Digests that are NEVER accepted for authenticating anything, but may be used to verify a
/// REVOCATION: a forged revocation only costs availability, an ignored real one costs
/// security. MD5, SHA-1 and SHA-224 (DigestInfo prefixes, RFC 8017 9.2).
final Map<int, List<int>> _weakDigestInfo = {
  1: _hexBytes('3020300c06082a864886f70d020505000410'),
  2: _hexBytes('3021300906052b0e03021a05000414'),
  11: _hexBytes('302d300d06096086480165030402040500041c'),
};

/// Hash algorithms accepted for signatures, with their DigestInfo prefixes (RFC 8017).
const Map<int, List<int>> _digestInfo = {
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
};

crypto.Hash _hashFor(int algorithm) {
  switch (algorithm) {
    case 1:
      return crypto.md5;
    case 2:
      return crypto.sha1;
    case 8:
      return crypto.sha256;
    case 9:
      return crypto.sha384;
    case 10:
      return crypto.sha512;
    case 11:
      return crypto.sha224;
  }
  throw OpenPgpException('unsupported or weak hash algorithm $algorithm');
}

class _DigestSink implements Sink<crypto.Digest> {
  crypto.Digest? value;
  @override
  void add(crypto.Digest data) => value = data;
  @override
  void close() {}
}

/// Hashes [parts] one after another without concatenating them (the document can be big).
List<int> _digest(int algorithm, List<List<int>> parts) {
  final sink = _DigestSink();
  final conversion = _hashFor(algorithm).startChunkedConversion(sink);
  for (final part in parts) {
    conversion.add(part);
  }
  conversion.close();
  return sink.value!.bytes;
}

// ------------------------------------------------------------------ armor

/// One decoded ASCII-armor block.
class OpenPgpArmorBlock {
  OpenPgpArmorBlock(this.label, this.data);
  final String label;
  final Uint8List data;
}

final RegExp _armorBegin = RegExp(r'^-----BEGIN (PGP [A-Z ]+)-----[ \t]*$');
final RegExp _armorHeader = RegExp(r'^[A-Za-z0-9-]+: .*$');
final RegExp _base64Line = RegExp(r'^[A-Za-z0-9+/]+={0,2}$');
final RegExp _crcLine = RegExp(r'^=[A-Za-z0-9+/]{4}$');

/// Decodes every armor block of [armored]. Nothing but blank lines may stand between blocks.
/// The CRC-24 line is optional (RFC 4880 6.1) but, when present, must be correct.
List<OpenPgpArmorBlock> dearmorAll(String armored, {String? expectedLabel}) {
  if (armored.length > OpenPgpLimits.maxArmoredChars) {
    throw OpenPgpException(
      'armored input is too large (${armored.length} characters)',
    );
  }
  final lines = armored.split('\n');
  if (lines.length > OpenPgpLimits.maxArmorLines) {
    throw OpenPgpException(
      'armored input is too large (${lines.length} lines)',
    );
  }
  final blocks = <OpenPgpArmorBlock>[];
  var i = 0;
  String line(int index) {
    var l = lines[index];
    if (l.endsWith('\r')) l = l.substring(0, l.length - 1);
    if (l.length > OpenPgpLimits.maxArmorLineChars) {
      throw OpenPgpException('armor line is too long');
    }
    return l;
  }

  while (i < lines.length) {
    final first = line(i);
    if (first.trim().isEmpty) {
      i++;
      continue;
    }
    final begin = _armorBegin.firstMatch(first);
    if (begin == null) {
      throw OpenPgpException(
        first.startsWith('-----BEGIN')
            ? 'malformed armor header'
            : 'unexpected data outside of an armored block',
      );
    }
    if (blocks.length >= OpenPgpLimits.maxArmorBlocks) {
      throw OpenPgpException('too many armored blocks');
    }
    final label = begin.group(1)!;
    if (expectedLabel != null && label != expectedLabel) {
      throw OpenPgpException('expected "$expectedLabel" but found "$label"');
    }
    i++;
    // Armor headers (Version:, Comment:) up to the mandatory blank line.
    var headers = 0;
    while (true) {
      if (i >= lines.length) {
        throw OpenPgpException('armored block is not terminated');
      }
      final h = line(i);
      i++;
      if (h.trim().isEmpty) break;
      if (!_armorHeader.hasMatch(h)) {
        throw OpenPgpException('malformed armor header line');
      }
      if (++headers > OpenPgpLimits.maxArmorHeaders) {
        throw OpenPgpException('too many armor headers');
      }
    }
    final body = StringBuffer();
    int? crc;
    var ended = false;
    for (; i < lines.length; i++) {
      final l = line(i).trimRight();
      if (l == '-----END $label-----') {
        ended = true;
        i++;
        break;
      }
      if (crc != null) {
        throw OpenPgpException('data after the armor checksum');
      }
      if (l.startsWith('=')) {
        if (!_crcLine.hasMatch(l)) {
          throw OpenPgpException('malformed armor checksum line');
        }
        final raw = base64.decode(l.substring(1));
        crc = (raw[0] << 16) | (raw[1] << 8) | raw[2];
        continue;
      }
      if (!_base64Line.hasMatch(l)) {
        throw OpenPgpException('armored block is not valid base64');
      }
      body.write(l);
    }
    if (!ended) throw OpenPgpException('armored block is not terminated');
    final Uint8List data;
    try {
      data = Uint8List.fromList(base64.decode(body.toString()));
    } on FormatException {
      throw OpenPgpException('armored block is not valid base64');
    }
    if (crc != null && _crc24(data) != crc) {
      throw OpenPgpException('armor checksum mismatch');
    }
    if (data.isEmpty) throw OpenPgpException('armored block is empty');
    blocks.add(OpenPgpArmorBlock(label, data));
  }
  if (blocks.isEmpty) throw OpenPgpException('no armored block found');
  return blocks;
}

/// Decodes ASCII armor that must hold exactly ONE block (a second block in a signature file
/// would be hidden from the check). [expectedLabel] (e.g. `PGP SIGNATURE`,
/// `PGP PUBLIC KEY BLOCK`) must match the BEGIN line. The CRC-24 line, when present, must be
/// correct.
Uint8List dearmor(String armored, {String? expectedLabel}) {
  final blocks = dearmorAll(armored, expectedLabel: expectedLabel);
  if (blocks.length != 1) {
    throw OpenPgpException(
      'expected exactly one armored block, found ${blocks.length}',
    );
  }
  return blocks.single.data;
}

int _crc24(Uint8List data) {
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

// ---------------------------------------------------------------- packets

class _Packet {
  _Packet(this.tag, this.body);
  final int tag;
  final Uint8List body;
}

List<_Packet> _readPackets(Uint8List data) {
  if (data.length > OpenPgpLimits.maxPacketStreamBytes) {
    throw OpenPgpException('packet stream is too large (${data.length} bytes)');
  }
  final packets = <_Packet>[];
  var pos = 0;
  while (pos < data.length) {
    if (packets.length >= OpenPgpLimits.maxPackets) {
      throw OpenPgpException('too many packets');
    }
    final first = data[pos++];
    if (first & 0x80 == 0) throw OpenPgpException('malformed packet header');
    int tag;
    int length;
    if (first & 0x40 != 0) {
      tag = first & 0x3F;
      if (pos >= data.length) throw OpenPgpException('truncated packet');
      final b = data[pos++];
      if (b < 192) {
        length = b;
      } else if (b < 224) {
        if (pos >= data.length) throw OpenPgpException('truncated packet');
        length = ((b - 192) << 8) + data[pos++] + 192;
      } else if (b == 255) {
        if (pos + 4 > data.length) throw OpenPgpException('truncated packet');
        length = ByteData.sublistView(data, pos, pos + 4).getUint32(0);
        pos += 4;
      } else {
        throw OpenPgpUnsupportedException(
          'partial-length packets are not supported',
        );
      }
    } else {
      tag = (first >> 2) & 0x0F;
      final type = first & 0x03;
      if (type == 3) {
        throw OpenPgpUnsupportedException(
          'indeterminate-length packets are not supported',
        );
      }
      final size = 1 << type;
      if (pos + size > data.length) throw OpenPgpException('truncated packet');
      length = 0;
      for (var i = 0; i < size; i++) {
        length = (length << 8) | data[pos++];
      }
    }
    if (tag == 0) throw OpenPgpException('reserved packet tag 0');
    if (length > OpenPgpLimits.maxPacketBodyBytes) {
      throw OpenPgpException('packet is too large ($length bytes)');
    }
    if (length < 0 || pos + length > data.length) {
      throw OpenPgpException('truncated packet');
    }
    packets.add(_Packet(tag, Uint8List.sublistView(data, pos, pos + length)));
    pos += length;
  }
  return packets;
}

BigInt _bigFromBytes(List<int> bytes) {
  var result = BigInt.zero;
  for (final b in bytes) {
    result = (result << 8) | BigInt.from(b);
  }
  return result;
}

({BigInt value, int next}) _readMpi(
  Uint8List data,
  int pos, {
  int maxBits = _maximumRsaBits,
}) {
  if (pos + 2 > data.length) throw OpenPgpException('truncated MPI');
  final bits = (data[pos] << 8) | data[pos + 1];
  if (bits > maxBits) throw OpenPgpException('RSA MPI exceeds $maxBits bits');
  final bytes = (bits + 7) >> 3;
  if (pos + 2 + bytes > data.length) throw OpenPgpException('truncated MPI');
  final next = pos + 2 + bytes;
  final value = _bigFromBytes(Uint8List.sublistView(data, pos + 2, next));
  if (value.bitLength != bits) {
    throw OpenPgpException(
      'non-canonical MPI (the bit length does not match the value)',
    );
  }
  return (value: value, next: next);
}

// ------------------------------------------------------------------- keys

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase();

/// One v4 RSA public key packet (a primary key or a subkey).
class OpenPgpPublicKey {
  OpenPgpPublicKey._(
    this.body,
    this.created,
    this.modulus,
    this.exponent,
    this.fingerprint,
    this.isSubkey,
  );

  factory OpenPgpPublicKey._parse(Uint8List body, {required bool isSubkey}) {
    if (body.length < 6) throw OpenPgpException('truncated public key');
    final version = body[0];
    if (version != 4) {
      throw OpenPgpUnsupportedException(
        'unsupported public key version $version (only v4)',
      );
    }
    final created = DateTime.fromMillisecondsSinceEpoch(
      ByteData.sublistView(body, 1, 5).getUint32(0) * 1000,
      isUtc: true,
    );
    final algorithm = body[5];
    if (algorithm != 1 && algorithm != 3) {
      throw OpenPgpUnsupportedException(
        'unsupported public key algorithm $algorithm (only RSA)',
      );
    }
    final n = _readMpi(body, 6);
    final e = _readMpi(body, n.next, maxBits: OpenPgpLimits.maxExponentBits);
    if (e.next != body.length) {
      throw OpenPgpException(
        'invalid RSA public key: trailing bytes after the exponent',
      );
    }
    if (n.value.isEven) throw OpenPgpException('invalid RSA public key');
    if (n.value.bitLength < minimumRsaBits) {
      throw OpenPgpUnsupportedException(
        'RSA key is only ${n.value.bitLength} bits (minimum $minimumRsaBits)',
      );
    }
    if (e.value.isEven || e.value < BigInt.from(3)) {
      throw OpenPgpException('invalid RSA exponent');
    }
    final prefix = Uint8List.fromList([
      0x99,
      body.length >> 8,
      body.length & 0xFF,
    ]);
    final fingerprintBytes = crypto.sha1.convert([...prefix, ...body]).bytes;
    return OpenPgpPublicKey._(
      body,
      created,
      n.value,
      e.value,
      _hex(fingerprintBytes),
      isSubkey,
    );
  }

  final Uint8List body;
  final DateTime created;
  final BigInt modulus;
  final BigInt exponent;

  /// Uppercase hex SHA-1 fingerprint (v4).
  final String fingerprint;
  final bool isSubkey;

  String get keyId => fingerprint.substring(fingerprint.length - 16);

  /// The bytes both key hashes and fingerprints use: 0x99 || 2-byte length || body.
  Uint8List get hashPrefixed =>
      Uint8List.fromList([0x99, body.length >> 8, body.length & 0xFF, ...body]);
}

class _Signature {
  _Signature({
    required this.type,
    required this.algorithm,
    required this.hashAlgorithm,
    required this.hashedArea,
    required this.hashedSubpackets,
    required this.unhashedSubpackets,
    required this.leftBits,
    required this.value,
    required this.problems,
  });

  final int type;
  final int algorithm;
  final int hashAlgorithm;
  final Uint8List hashedArea; // version..hashed subpackets, as hashed
  final Map<int, List<Uint8List>> hashedSubpackets;
  final Map<int, List<Uint8List>> unhashedSubpackets;
  final int leftBits;
  final BigInt value;

  /// Why this signature cannot be relied on to say what it says (an unknown CRITICAL
  /// subpacket, a duplicated single-valued one). Empty for a clean signature. A document
  /// signature or a self-signature with problems is refused; a REVOCATION with problems is
  /// still a revocation (an ignored real one costs security, a forged one is mathematically
  /// impossible without the key).
  final List<String> problems;

  DateTime? get created {
    final c = hashedSubpackets[_subCreation]?.first;
    if (c == null || c.length != 4) return null;
    return DateTime.fromMillisecondsSinceEpoch(
      ByteData.sublistView(c).getUint32(0) * 1000,
      isUtc: true,
    );
  }

  Duration? get validity => _seconds(hashedSubpackets[_subExpiration]);
  Duration? get keyValidity => _seconds(hashedSubpackets[_subKeyExpiration]);

  Iterable<Uint8List> get embeddedSignatures => [
    ...?hashedSubpackets[_subEmbeddedSignature],
    ...?unhashedSubpackets[_subEmbeddedSignature],
  ];

  static Duration? _seconds(List<Uint8List>? list) {
    final b = list?.first;
    if (b == null || b.length != 4) return null;
    final s = ByteData.sublistView(b).getUint32(0);
    return s == 0 ? null : Duration(seconds: s);
  }

  int? get keyFlags {
    final f = hashedSubpackets[_subKeyFlags]?.first;
    return (f == null || f.isEmpty) ? null : f[0];
  }

  /// Revocation reason code (RFC 4880 5.2.3.23), null when absent.
  int? get reasonCode {
    final r = hashedSubpackets[_subReason]?.first;
    return (r == null || r.isEmpty) ? null : r[0];
  }

  String? get issuerFingerprint {
    final f =
        hashedSubpackets[_subIssuerFingerprint]?.first ??
        unhashedSubpackets[_subIssuerFingerprint]?.first;
    if (f == null || f.length != 21 || f[0] != 4) return null;
    return _hex(f.sublist(1));
  }

  String? get issuerKeyId {
    final f =
        hashedSubpackets[_subIssuer]?.first ??
        unhashedSubpackets[_subIssuer]?.first;
    if (f == null || f.length != 8) return null;
    return _hex(f);
  }

  /// Who the signature CLAIMS to come from. Used only to pick candidate keys; the maths
  /// decides, and the unhashed area is never a security input.
  bool issuedBy(OpenPgpPublicKey key) {
    final fingerprint = issuerFingerprint;
    if (fingerprint != null) return fingerprint == key.fingerprint;
    final id = issuerKeyId;
    return id != null && id == key.keyId;
  }

  bool get hasIssuer => issuerFingerprint != null || issuerKeyId != null;

  /// True when the signature explicitly names another key.
  bool namesOtherThan(OpenPgpPublicKey key) => hasIssuer && !issuedBy(key);
}

/// Splits a subpacket area. Malformed lengths throw; an unknown CRITICAL subpacket and a
/// duplicated single-valued one are recorded in [problems] (the caller decides what they
/// mean for the kind of signature it is reading).
Map<int, List<Uint8List>> _parseSubpackets(
  Uint8List area,
  List<String> problems,
) {
  final result = <int, List<Uint8List>>{};
  var pos = 0;
  var count = 0;
  while (pos < area.length) {
    if (++count > OpenPgpLimits.maxSubpacketsPerArea) {
      throw OpenPgpException('too many signature subpackets');
    }
    int length;
    final b = area[pos++];
    if (b < 192) {
      length = b;
    } else if (b < 255) {
      if (pos >= area.length) {
        throw OpenPgpException('truncated signature subpacket');
      }
      length = ((b - 192) << 8) + area[pos++] + 192;
    } else {
      if (pos + 4 > area.length) {
        throw OpenPgpException('truncated signature subpacket');
      }
      length = ByteData.sublistView(area, pos, pos + 4).getUint32(0);
      pos += 4;
    }
    if (length < 1 || pos + length > area.length) {
      throw OpenPgpException('malformed signature subpacket');
    }
    final type = area[pos] & 0x7F;
    final known = switch (type) {
      _subCreation || _subExpiration || _subKeyExpiration => length == 5,
      _subIssuer => length == 9,
      _subKeyFlags || _subEmbeddedSignature || _subReason => length > 1,
      _subIssuerFingerprint => length == 22 && area[pos + 1] == 4,
      _ => null,
    };
    if (known == false) {
      throw OpenPgpException('invalid signature subpacket $type');
    }
    if (known == null && area[pos] & 0x80 != 0) {
      problems.add('unsupported critical signature subpacket $type');
    }
    if (known == null) {
      pos += length;
      continue;
    }
    if (type != _subEmbeddedSignature && result.containsKey(type)) {
      problems.add('duplicated signature subpacket $type');
    }
    result
        .putIfAbsent(type, () => [])
        .add(Uint8List.sublistView(area, pos + 1, pos + length));
    pos += length;
  }
  return result;
}

/// Parses one v4 RSA signature packet body. With [strict] (the default) a signature that
/// cannot be relied on to say what it says (unknown critical or duplicated subpacket) is an
/// error; without it the reasons are kept in [_Signature.problems].
_Signature _parseSignature(Uint8List body, {bool strict = true}) {
  if (body.isEmpty) throw OpenPgpException('truncated signature');
  if (body[0] != 4) {
    throw OpenPgpUnsupportedException(
      'unsupported signature version ${body[0]} (only v4)',
    );
  }
  if (body.length < 10) throw OpenPgpException('truncated signature');
  final type = body[1];
  final algorithm = body[2];
  final hashAlgorithm = body[3];
  final hashedLength = (body[4] << 8) | body[5];
  if (6 + hashedLength + 2 > body.length) {
    throw OpenPgpException('truncated signature');
  }
  final hashed = Uint8List.sublistView(body, 6, 6 + hashedLength);
  var pos = 6 + hashedLength;
  final unhashedLength = (body[pos] << 8) | body[pos + 1];
  pos += 2;
  if (pos + unhashedLength + 2 > body.length) {
    throw OpenPgpException('truncated signature');
  }
  final unhashed = Uint8List.sublistView(body, pos, pos + unhashedLength);
  pos += unhashedLength;
  final left = (body[pos] << 8) | body[pos + 1];
  pos += 2;
  if (algorithm != 1 && algorithm != 3) {
    throw OpenPgpUnsupportedException(
      'unsupported signature algorithm $algorithm (only RSA)',
    );
  }
  final mpi = _readMpi(body, pos);
  if (mpi.next != body.length) {
    throw OpenPgpException('trailing bytes in RSA signature');
  }
  final problems = <String>[];
  final hashedSubpackets = _parseSubpackets(hashed, problems);
  // Only the hashed area is ever a security input; the unhashed area is parsed (it carries
  // the issuer id and the embedded back-signature) but its oddities do not matter.
  final unhashedSubpackets = _parseSubpackets(unhashed, <String>[]);
  if (strict && problems.isNotEmpty) throw OpenPgpException(problems.first);
  return _Signature(
    type: type,
    algorithm: algorithm,
    hashAlgorithm: hashAlgorithm,
    hashedArea: Uint8List.sublistView(body, 0, 6 + hashedLength),
    hashedSubpackets: hashedSubpackets,
    unhashedSubpackets: unhashedSubpackets,
    leftBits: left,
    value: mpi.value,
    problems: problems,
  );
}

/// The trailer that is hashed after the signed data (RFC 4880 5.2.4).
Uint8List _trailer(_Signature s) {
  final length = s.hashedArea.length;
  return Uint8List.fromList([
    ...s.hashedArea,
    0x04,
    0xFF,
    (length >> 24) & 0xFF,
    (length >> 16) & 0xFF,
    (length >> 8) & 0xFF,
    length & 0xFF,
  ]);
}

/// Checks the RSA signature [s] of [signedData] (hashed part after part) with [key].
/// [allowWeakHash] admits MD5/SHA-1/SHA-224, for the verification of REVOCATIONS only.
bool _verifyRsa(
  OpenPgpPublicKey key,
  _Signature s,
  List<List<int>> signedData, {
  bool allowWeakHash = false,
}) {
  final digestInfo =
      _digestInfo[s.hashAlgorithm] ??
      (allowWeakHash ? _weakDigestInfo[s.hashAlgorithm] : null);
  if (digestInfo == null) {
    throw OpenPgpException(
      'weak or unsupported hash algorithm ${s.hashAlgorithm}',
    );
  }
  final hash = _digest(s.hashAlgorithm, [...signedData, _trailer(s)]);
  if (hash.length < 2 || ((hash[0] << 8) | hash[1]) != s.leftBits) return false;
  final k = (key.modulus.bitLength + 7) >> 3;
  if (s.value >= key.modulus || s.value.sign <= 0) return false;
  final em = s.value.modPow(key.exponent, key.modulus);
  final decoded = Uint8List(k);
  var v = em;
  for (var i = k - 1; i >= 0; i--) {
    decoded[i] = (v & BigInt.from(0xFF)).toInt();
    v >>= 8;
  }
  final tLength = digestInfo.length + hash.length;
  if (k < tLength + 11) return false;
  final expected = Uint8List(k)
    ..[0] = 0
    ..[1] = 1;
  expected.fillRange(2, k - tLength - 1, 0xFF);
  expected[k - tLength - 1] = 0;
  expected.setRange(k - tLength, k - hash.length, digestInfo);
  expected.setRange(k - hash.length, k, hash);
  // Constant-time comparison of the whole encoded message.
  var diff = 0;
  for (var i = 0; i < k; i++) {
    diff |= decoded[i] ^ expected[i];
  }
  return diff == 0;
}

/// A validated self-signature (user-id certification, direct-key signature or subkey
/// binding): what it says about the key it describes, and when it was made.
class _SelfSig {
  _SelfSig(this.created, this.sigExpires, this.keyExpires, this.flags);
  final DateTime created;
  final DateTime? sigExpires;
  final DateTime? keyExpires;
  final int flags;
}

/// A verified revocation. [created] is null when the signature carries no creation time.
class _Revocation {
  _Revocation(this.created, this.reason);
  final DateTime? created;
  final int? reason;

  /// RFC 9580 5.2.3.29: only "superseded" (1) and "retired" (3) leave earlier signatures
  /// valid. No reason, "compromised" (2) and anything unknown are hard revocations.
  bool get soft => reason == 1 || reason == 3;
}

class _SubkeyRecord {
  _SubkeyRecord(this.key);
  final OpenPgpPublicKey key;
  final List<_SelfSig> bindings = [];
  final List<_Revocation> revocations = [];
}

class _ForeignCert {
  _ForeignCert(this.signature, this.userId);
  final _Signature signature;
  final Uint8List userId;
}

class _Builder {
  _Builder(this.primary);
  final OpenPgpPublicKey primary;
  final List<_SelfSig> certs = [];
  final List<_Revocation> revocations = [];
  final Map<String, _SubkeyRecord> subkeys = {};
  final List<_ForeignCert> foreign = [];
  DateTime? updated;

  void touch(DateTime? t) {
    if (t != null && (updated == null || t.isAfter(updated!))) updated = t;
  }
}

/// Which validity rules apply when a signature is checked.
class OpenPgpPolicy {
  const OpenPgpPolicy({
    this.allowPrimaryAsSigner = false,
    this.historical = false,
  });

  /// Accept a signature made by the primary key itself (when its flags allow signing).
  /// Release keys are certify-only with a signing subkey, so the default is false: the
  /// offline primary never signs releases.
  final bool allowPrimaryAsSigner;

  /// Historical verification (an old release): a key that has expired since, or was
  /// retired / superseded (soft revocation) AFTER the signature was made, still counts.
  /// A key revoked as compromised (or without a reason) never does. Never use this for
  /// installing an update.
  final bool historical;

  /// Installing an update: no expired key, no revoked key, whatever the signature date.
  static const OpenPgpPolicy release = OpenPgpPolicy();

  /// Verifying an old release after the fact.
  static const OpenPgpPolicy historicalRelease = OpenPgpPolicy(
    historical: true,
  );
}

/// Runs [body] and turns any unexpected failure into an [OpenPgpException] (fail closed).
T _guard<T>(T Function() body) {
  try {
    return body();
  } on OpenPgpException {
    rethrow;
  } on Object catch (e) {
    throw OpenPgpException('internal error: ${e.runtimeType}');
  }
}

/// A primary key with the subkeys whose binding signatures verified.
class OpenPgpKeyBundle {
  OpenPgpKeyBundle._(
    this.primary,
    this._certs,
    this._primaryRevocations,
    this._subs,
    this._foreign,
    this.updated,
  );

  final OpenPgpPublicKey primary;
  final List<_SelfSig> _certs;
  final List<_Revocation> _primaryRevocations;
  final List<_SubkeyRecord> _subs;
  final List<_ForeignCert> _foreign;

  /// The creation time of the NEWEST verified self-signature or revocation in this bundle.
  /// Only the key owner can create those, so a bundle with an older value than one seen
  /// before is stale (it may lack a later revocation or expiry change).
  final DateTime? updated;

  bool get primaryRevoked => _primaryRevocations.isNotEmpty;

  /// Subkeys with at least one valid binding signature, in key-block order.
  List<String> get subkeyFingerprints => [
    for (final s in _subs)
      if (s.bindings.isNotEmpty) s.key.fingerprint,
  ];

  /// Parses a v4 RSA certificate and checks any pins before validating self-signatures.
  /// Throws if the block holds no v4 RSA primary key, more than one primary key (use
  /// [parseAll] / [OpenPgpKeyring] for several), or a primary key without a valid user
  /// certification. With [now] that certification must also be valid at that time.
  static OpenPgpKeyBundle parse(
    Uint8List packets, {
    Set<String>? pinnedFingerprints,
    DateTime? now,
  }) => _guard(
    () => _single(
      _readPackets(packets),
      pinnedFingerprints: pinnedFingerprints,
      now: now,
    ),
  );

  static OpenPgpKeyBundle _single(
    List<_Packet> packets, {
    Set<String>? pinnedFingerprints,
    DateTime? now,
  }) {
    final all = _build(packets, pinned: pinnedFingerprints, strictPin: true);
    if (all.length != 1) {
      throw OpenPgpException(
        all.isEmpty
            ? 'no primary public key in the block'
            : 'the key block holds more than one primary key',
      );
    }
    final bundle = all.single;
    if (bundle.primaryRevoked) return bundle;
    final certified = now == null
        ? bundle._certs.isNotEmpty
        : _current(bundle._certs, now, _clockSkew) != null;
    if (!certified) {
      throw OpenPgpException(
        'the primary key has no valid user certification (self-signature)',
      );
    }
    return bundle;
  }

  /// Like [parse] for a stream that may hold several primary keys, or the same key several
  /// times (the copies are merged, so a later revocation takes effect). Does not require a
  /// valid certification: [verifyDetached] does.
  static List<OpenPgpKeyBundle> parseAll(
    Uint8List packets, {
    Set<String>? pinnedFingerprints,
  }) => _guard(
    () => _build(_readPackets(packets), pinned: pinnedFingerprints),
  );

  /// Builds a bundle per primary key. With [pinned], primary keys outside the set are
  /// skipped without reading their signatures (or, with [strictPin], refused).
  static List<OpenPgpKeyBundle> _build(
    List<_Packet> packets, {
    Set<String>? pinned,
    bool strictPin = false,
  }) {
    final builders = <String, _Builder>{};
    _Builder? current;
    _SubkeyRecord? sub;
    Uint8List? userId;
    var inUserId = false;
    var skipping = false;
    final orphans = <_Signature>[];

    for (final packet in packets) {
      switch (packet.tag) {
        case _tagSecretKey || _tagSecretSubkey:
          throw OpenPgpException('secret key material in a public key block');
        case _tagPublicKey:
          final key = OpenPgpPublicKey._parse(packet.body, isSubkey: false);
          sub = null;
          userId = null;
          inUserId = false;
          if (pinned != null && !pinned.contains(key.fingerprint)) {
            if (strictPin) {
              throw OpenPgpException(
                'the release key ${key.fingerprint} is not a pinned key',
              );
            }
            skipping = true;
            current = null;
            continue;
          }
          skipping = false;
          current = builders.putIfAbsent(key.fingerprint, () => _Builder(key));
        case _tagPublicSubkey:
          if (skipping) continue;
          if (current == null) {
            throw OpenPgpException('subkey before the primary key');
          }
          userId = null;
          inUserId = false;
          final OpenPgpPublicKey key;
          try {
            key = OpenPgpPublicKey._parse(packet.body, isSubkey: true);
          } on OpenPgpUnsupportedException {
            sub = null; // an encryption / non-RSA subkey: it can never sign
            continue;
          }
          if (!current.subkeys.containsKey(key.fingerprint) &&
              current.subkeys.length >= OpenPgpLimits.maxSubkeys) {
            throw OpenPgpException('too many subkeys');
          }
          sub = current.subkeys.putIfAbsent(
            key.fingerprint,
            () => _SubkeyRecord(key),
          );
        case _tagUserId:
          if (skipping) continue;
          userId = packet.body;
          inUserId = true;
          sub = null;
        case _tagUserAttribute:
          if (skipping) continue;
          userId = null;
          inUserId = false;
          sub = null;
        case _tagSignature:
          if (skipping) continue;
          final _Signature sig;
          try {
            sig = _parseSignature(packet.body, strict: false);
          } on OpenPgpUnsupportedException {
            continue; // a v3/v6 or non-RSA signature by someone else: never ours
          }
          if (current == null) {
            if (sig.type != _sigKeyRevocation) {
              throw OpenPgpException('signature before the primary key');
            }
            orphans.add(sig);
            continue;
          }
          _handleSignature(
            current,
            sig,
            sub: sub,
            userId: inUserId ? userId : null,
          );
        case _tagMarker || _tagTrust:
          break;
        default:
          if (packet.tag < 40) {
            throw OpenPgpUnsupportedException(
              'unsupported critical packet tag ${packet.tag}',
            );
          }
      }
    }

    // A stand-alone revocation certificate (gpg --gen-revoke) is a signature with no key.
    for (final sig in orphans) {
      for (final b in builders.values) {
        if (sig.namesOtherThan(b.primary)) continue;
        if (_check(b.primary, sig, [b.primary.hashPrefixed], weak: true)) {
          b.revocations.add(_Revocation(sig.created, sig.reasonCode));
          b.touch(sig.created);
        }
      }
    }
    return [
      for (final b in builders.values)
        OpenPgpKeyBundle._(
          b.primary,
          b.certs,
          b.revocations,
          b.subkeys.values.toList(),
          b.foreign,
          b.updated,
        ),
    ];
  }

  static bool _check(
    OpenPgpPublicKey signer,
    _Signature sig,
    List<List<int>> signedData, {
    bool weak = false,
  }) {
    try {
      return _verifyRsa(signer, sig, signedData, allowWeakHash: weak);
    } on OpenPgpException {
      return false;
    }
  }

  static void _handleSignature(
    _Builder b,
    _Signature sig, {
    required _SubkeyRecord? sub,
    required Uint8List? userId,
  }) {
    final primary = b.primary;
    switch (sig.type) {
      case _sigKeyRevocation:
        // Honoured whatever it contains, wherever it sits and however weak its hash: the
        // maths decides, never the issuer claim.
        if (_check(primary, sig, [primary.hashPrefixed], weak: true)) {
          b.revocations.add(_Revocation(sig.created, sig.reasonCode));
          b.touch(sig.created);
        }
      case _sigSubkeyRevocation:
        if (sub == null) return;
        if (_check(primary, sig, [
          primary.hashPrefixed,
          sub.key.hashPrefixed,
        ], weak: true)) {
          sub.revocations.add(_Revocation(sig.created, sig.reasonCode));
          b.touch(sig.created);
        }
      case _sigDirectKey:
        if (sig.namesOtherThan(primary)) return;
        final self = _selfSig(sig, primary, notBefore: primary.created);
        if (self != null && _check(primary, sig, [primary.hashPrefixed])) {
          b.certs.add(self);
          b.touch(self.created);
        }
      case >= _sigGenericCert && <= _sigPositiveCert:
        if (userId == null) return;
        final data = [primary.hashPrefixed, _userIdData(userId)];
        if (sig.namesOtherThan(primary)) {
          if (b.foreign.length < OpenPgpLimits.maxForeignCertifications) {
            b.foreign.add(_ForeignCert(sig, userId));
          }
          return;
        }
        final self = _selfSig(sig, primary, notBefore: primary.created);
        if (self != null && _check(primary, sig, data)) {
          b.certs.add(self);
          b.touch(self.created);
        }
      case _sigSubkeyBinding:
        if (sub == null) return;
        final notBefore = primary.created.isAfter(sub.key.created)
            ? primary.created
            : sub.key.created;
        var self = _selfSig(sig, sub.key, notBefore: notBefore);
        if (self == null) return;
        final data = [primary.hashPrefixed, sub.key.hashPrefixed];
        if (!_check(primary, sig, data)) return;
        if (self.flags & _flagSign != 0 &&
            !_hasValidBackSignature(primary, sub.key, sig)) {
          // A signing subkey must prove it consents (RFC 9580 5.2.1.7): without the
          // back-signature the binding stands but the subkey may not sign.
          self = _SelfSig(
            self.created,
            self.sigExpires,
            self.keyExpires,
            self.flags & ~_flagSign,
          );
        }
        sub.bindings.add(self);
        b.touch(self.created);
    }
  }

  static Uint8List _userIdData(Uint8List userId) => Uint8List.fromList([
    0xB4,
    (userId.length >> 24) & 0xFF,
    (userId.length >> 16) & 0xFF,
    (userId.length >> 8) & 0xFF,
    userId.length & 0xFF,
    ...userId,
  ]);

  /// A [_SelfSig] from [sig] when it is structurally fit to describe [described]; null
  /// when it carries an unknown critical subpacket, an ambiguous field, a weak hash, no
  /// creation time or one before [notBefore]. (The maths is checked by the caller.)
  static _SelfSig? _selfSig(
    _Signature sig,
    OpenPgpPublicKey described, {
    required DateTime notBefore,
  }) {
    if (sig.problems.isNotEmpty) return null;
    if (!_digestInfo.containsKey(sig.hashAlgorithm)) return null;
    final created = sig.created;
    if (created == null || created.isBefore(notBefore)) return null;
    final validity = sig.validity;
    final keyValidity = sig.keyValidity;
    return _SelfSig(
      created,
      validity == null ? null : created.add(validity),
      keyValidity == null ? null : described.created.add(keyValidity),
      sig.keyFlags ?? 0,
    );
  }

  /// The primary-key binding signature (0x19) embedded in a subkey binding.
  static bool _hasValidBackSignature(
    OpenPgpPublicKey primary,
    OpenPgpPublicKey subkey,
    _Signature binding,
  ) {
    for (final raw in binding.embeddedSignatures) {
      final _Signature back;
      try {
        back = _parseSignature(raw, strict: false);
      } on OpenPgpException {
        continue; // other embedded signatures can still prove the binding
      }
      if (back.type != _sigPrimaryKeyBinding || back.problems.isNotEmpty) {
        continue;
      }
      final created = back.created;
      if (created == null || created.isBefore(subkey.created)) continue;
      if (back.namesOtherThan(subkey)) continue;
      if (!_digestInfo.containsKey(back.hashAlgorithm)) continue;
      if (_check(subkey, back, [primary.hashPrefixed, subkey.hashPrefixed])) {
        return true;
      }
    }
    return false;
  }

  /// True when [other]'s primary key has certified this key's user id (a cross-signature,
  /// as used when migrating to a new primary key). Informational: nothing here treats a
  /// certification as trust; only pinned fingerprints are trusted.
  bool isCertifiedBy(OpenPgpKeyBundle other) => _guard(() {
    for (final cert in _foreign) {
      final sig = cert.signature;
      if (sig.problems.isNotEmpty ||
          !_digestInfo.containsKey(sig.hashAlgorithm)) {
        continue;
      }
      if (sig.namesOtherThan(other.primary)) continue;
      if (_check(other.primary, sig, [
        primary.hashPrefixed,
        _userIdData(cert.userId),
      ])) {
        return true;
      }
    }
    return false;
  });

  /// The self-signature that is in force at [now]: the NEWEST one that has been made (within
  /// [skew]) and has not itself expired. On equal timestamps the more restrictive one wins.
  static _SelfSig? _current(List<_SelfSig> list, DateTime now, Duration skew) {
    _SelfSig? best;
    for (final s in list) {
      if (s.created.isAfter(now.add(skew))) continue;
      if (s.sigExpires != null && !now.isBefore(s.sigExpires!)) continue;
      if (best == null ||
          s.created.isAfter(best.created) ||
          (s.created == best.created && _stricter(s, best))) {
        best = s;
      }
    }
    return best;
  }

  static bool _stricter(_SelfSig a, _SelfSig b) {
    final ae = a.keyExpires;
    final be = b.keyExpires;
    if (ae != null && (be == null || ae.isBefore(be))) return true;
    return ae == be && (a.flags & ~b.flags) == 0 && a.flags != b.flags;
  }

  /// Verifies a detached signature over [data]; returns who signed and when.
  ///
  /// Rules on top of the maths: the signing key must be a subkey (or the primary when
  /// [policy] allows it) with a valid binding whose flags allow signing; neither it nor the
  /// primary may be revoked; neither may be expired NOW or when the signature was made; the
  /// signature must not be from the future, itself expired, or carry an unknown critical
  /// subpacket; the digest must be SHA-256/384/512. [minimumKeyUpdate] rejects a bundle whose
  /// [updated] is older (stale / rolled-back key bundle). A key whose fingerprint is in
  /// [revokedSubkeys] never signs, whatever this bundle says: the list comes from the
  /// caller's own trusted source (the application), because a bundle served together with a
  /// release may predate the revocation.
  OpenPgpSignatureInfo verifyDetached({
    required Uint8List data,
    required Uint8List signature,
    required DateTime now,
    Duration clockSkew = _clockSkew,
    OpenPgpPolicy policy = OpenPgpPolicy.release,
    DateTime? minimumKeyUpdate,
    Set<String>? revokedSubkeys,
  }) => _guard(
    () => _verifyDetached(
      data: data,
      signature: signature,
      now: now,
      clockSkew: clockSkew,
      policy: policy,
      minimumKeyUpdate: minimumKeyUpdate,
      revokedSubkeys: revokedSubkeys,
    ),
  );

  OpenPgpSignatureInfo _verifyDetached({
    required Uint8List data,
    required Uint8List signature,
    required DateTime now,
    required Duration clockSkew,
    required OpenPgpPolicy policy,
    required DateTime? minimumKeyUpdate,
    required Set<String>? revokedSubkeys,
  }) {
    if (data.length > OpenPgpLimits.maxSignedDataBytes) {
      throw OpenPgpException('the signed document is too large');
    }
    final packets = _readPackets(signature);
    if (packets.length != 1 || packets.single.tag != _tagSignature) {
      throw OpenPgpException(
        'a detached signature must be exactly one signature packet',
      );
    }
    final sig = _parseSignature(packets.single.body);
    if (sig.type != _sigBinaryDocument) {
      throw OpenPgpException(
        'not a binary document signature (type ${sig.type})',
      );
    }
    if (!_digestInfo.containsKey(sig.hashAlgorithm)) {
      throw OpenPgpException(
        'weak or unsupported hash algorithm ${sig.hashAlgorithm}',
      );
    }
    final created = sig.created;
    if (created == null) {
      throw OpenPgpException('the signature has no creation time');
    }
    if (created.isAfter(now.add(clockSkew))) {
      throw OpenPgpException('the signature is from the future');
    }
    final validity = sig.validity;
    if (validity != null && now.isAfter(created.add(validity))) {
      throw OpenPgpException('the signature has expired');
    }
    if (minimumKeyUpdate != null &&
        (updated == null || updated!.isBefore(minimumKeyUpdate))) {
      throw OpenPgpStaleKeyException(
        'the key bundle (last updated ${updated?.toIso8601String()}) is older than '
        'the required ${minimumKeyUpdate.toIso8601String()}',
      );
    }

    final primaryState = _current(_certs, now, clockSkew);
    if (primaryState == null) {
      throw OpenPgpException(
        'the primary key has no valid self-signature at this time',
      );
    }

    final candidates =
        <
          ({
            OpenPgpPublicKey key,
            int flags,
            DateTime? expires,
            List<_Revocation> revocations,
          })
        >[
          if (policy.allowPrimaryAsSigner)
            (
              key: primary,
              flags: primaryState.flags,
              expires: primaryState.keyExpires,
              revocations: _primaryRevocations,
            ),
          for (final s in _subs)
            if (_current(s.bindings, now, clockSkew) case final binding?)
              (
                key: s.key,
                flags: binding.flags,
                expires: binding.keyExpires,
                revocations: [..._primaryRevocations, ...s.revocations],
              ),
        ];
    // A revoked primary key revokes everything it certified, even with no usable subkey.
    if (_primaryRevocations.isNotEmpty &&
        _revocationProblem(_primaryRevocations, created, policy) != null) {
      throw OpenPgpException('the primary key is revoked');
    }
    final matching = [
      for (final c in candidates)
        if (sig.issuedBy(c.key) || !sig.hasIssuer) c,
    ];
    if (matching.isEmpty) {
      throw OpenPgpException(
        'the signature was not made by a signing key of this bundle',
      );
    }
    final primaryExpires = primaryState.keyExpires;
    String? lastProblem;
    for (final c in matching) {
      if (revokedSubkeys != null &&
          revokedSubkeys.contains(c.key.fingerprint)) {
        lastProblem =
            'key ${c.key.keyId} is revoked (on the revocation list of the application)';
        continue;
      }
      final revoked = _revocationProblem(c.revocations, created, policy);
      if (revoked != null) {
        lastProblem = 'key ${c.key.keyId} $revoked';
        continue;
      }
      if (c.flags & _flagSign == 0) {
        lastProblem = 'key ${c.key.keyId} is not allowed to sign';
        continue;
      }
      if (c.key.created.isAfter(now.add(clockSkew)) ||
          created.isBefore(c.key.created)) {
        lastProblem = 'the signature predates key ${c.key.keyId}';
        continue;
      }
      final expiry = _expiryProblem(c.expires, created, now, policy);
      if (expiry != null) {
        lastProblem = 'key ${c.key.keyId} $expiry';
        continue;
      }
      final primaryExpiry = _expiryProblem(
        primaryExpires,
        created,
        now,
        policy,
      );
      if (primaryExpiry != null) {
        lastProblem = 'the primary key $primaryExpiry';
        continue;
      }
      final bool ok;
      try {
        ok = _verifyRsa(c.key, sig, [data]);
      } on OpenPgpException catch (e) {
        lastProblem = e.message;
        continue;
      }
      if (!ok) {
        lastProblem = 'the signature does not verify';
        continue;
      }
      return OpenPgpSignatureInfo(
        primaryFingerprint: primary.fingerprint,
        signerFingerprint: c.key.fingerprint,
        created: created,
        hashAlgorithm: sig.hashAlgorithm,
        keyBundleUpdated: updated,
      );
    }
    throw OpenPgpException(lastProblem ?? 'the signature does not verify');
  }

  static String? _revocationProblem(
    List<_Revocation> revocations,
    DateTime signatureTime,
    OpenPgpPolicy policy,
  ) {
    if (revocations.isEmpty) return null;
    if (policy.historical) {
      final times = [
        for (final r in revocations)
          if (r.soft && r.created != null) r.created!,
      ];
      final allSoft =
          times.length == revocations.length; // none hard, none undated
      if (allSoft &&
          signatureTime.isBefore(
            times.reduce((a, b) => a.isBefore(b) ? a : b),
          )) {
        return null;
      }
    }
    return 'is revoked';
  }

  static String? _expiryProblem(
    DateTime? expires,
    DateTime signatureTime,
    DateTime now,
    OpenPgpPolicy policy,
  ) {
    if (expires == null) return null;
    if (!signatureTime.isBefore(expires)) return 'had expired when it signed';
    if (!policy.historical && !now.isBefore(expires)) return 'has expired';
    return null;
  }
}

class OpenPgpSignatureInfo {
  const OpenPgpSignatureInfo({
    required this.primaryFingerprint,
    required this.signerFingerprint,
    required this.created,
    this.hashAlgorithm,
    this.keyBundleUpdated,
  });
  final String primaryFingerprint;
  final String signerFingerprint;
  final DateTime created;

  /// OpenPGP hash algorithm id (8 = SHA-256, 9 = SHA-384, 10 = SHA-512).
  final int? hashAlgorithm;

  /// [OpenPgpKeyBundle.updated] of the bundle that verified the signature: store the
  /// maximum you have seen and pass it back as `minimumKeyUpdate`.
  final DateTime? keyBundleUpdated;
}

/// All keys of a (possibly attacker-supplied) key file, merged by primary fingerprint, with
/// the pinned-key logic the updater needs.
class OpenPgpKeyring {
  OpenPgpKeyring._(this.bundles);

  /// Parses every armor block of [armored] (concatenated key exports, key + stand-alone
  /// revocation certificate, an updated copy of a key ...). Copies of the same primary key
  /// are merged, so a revocation in a later block takes effect.
  ///
  /// With [pinnedFingerprints] only the pinned primary keys are read: the signatures of any
  /// other key in the file are never looked at.
  factory OpenPgpKeyring.parse(
    String armored, {
    Iterable<String>? pinnedFingerprints,
  }) => _guard(() {
    final pins = pinnedFingerprints == null
        ? null
        : {for (final f in pinnedFingerprints) normalizeFingerprint(f)};
    return OpenPgpKeyring._(
      OpenPgpKeyBundle._build(_packetsOfAllBlocks(armored), pinned: pins),
    );
  });

  final List<OpenPgpKeyBundle> bundles;

  /// The bundles whose PRIMARY fingerprint is in [pinnedFingerprints].
  List<OpenPgpKeyBundle> pinned(Iterable<String> pinnedFingerprints) {
    final pins = {for (final f in pinnedFingerprints) normalizeFingerprint(f)};
    return [
      for (final b in bundles)
        if (pins.contains(b.primary.fingerprint)) b,
    ];
  }

  /// Verifies [signature] with a currently valid, non-revoked signing subkey of a pinned
  /// primary key in this keyring. Other keys of the file are ignored.
  OpenPgpSignatureInfo verifyDetachedPinned({
    required Iterable<String> pinnedFingerprints,
    required Uint8List data,
    required Uint8List signature,
    required DateTime now,
    Duration clockSkew = _clockSkew,
    OpenPgpPolicy policy = OpenPgpPolicy.release,
    DateTime? minimumKeyUpdate,
    Set<String>? revokedSubkeys,
  }) => _guard(() {
    final candidates = pinned(pinnedFingerprints);
    if (candidates.isEmpty) {
      throw OpenPgpException('no pinned primary key in the key bundle');
    }
    OpenPgpException? last;
    for (final b in candidates) {
      try {
        return b.verifyDetached(
          data: data,
          signature: signature,
          now: now,
          clockSkew: clockSkew,
          policy: policy,
          minimumKeyUpdate: minimumKeyUpdate,
          revokedSubkeys: revokedSubkeys,
        );
      } on OpenPgpException catch (e) {
        last = e;
      }
    }
    throw last!;
  });
}

List<_Packet> _packetsOfAllBlocks(String armored) {
  final packets = <_Packet>[];
  for (final block in dearmorAll(
    armored,
    expectedLabel: 'PGP PUBLIC KEY BLOCK',
  )) {
    packets.addAll(_readPackets(block.data));
    if (packets.length > OpenPgpLimits.maxPackets) {
      throw OpenPgpException('too many packets');
    }
  }
  return packets;
}

/// Rollback protection for a monotonic counter (key-bundle serial, keyring version ...):
/// throws [OpenPgpStaleKeyException] when [actual] is below [minimum].
void requireMinimumVersion({
  required int actual,
  required int minimum,
  String what = 'keyring version',
}) {
  if (actual < minimum) {
    throw OpenPgpStaleKeyException(
      '$what $actual is older than the minimum $minimum',
    );
  }
}

/// The value to persist after a successful check: never goes backwards.
int advanceMonotonic(int? stored, int seen) =>
    (stored != null && stored > seen) ? stored : seen;

/// Reads an armored public key block holding exactly one primary key. Every armor block of
/// the text is merged (a stand-alone revocation certificate in a later block takes effect),
/// and any [pinnedFingerprints] are checked as soon as the primary key is read.
OpenPgpKeyBundle parsePublicKeyBlock(
  String armored, {
  Set<String>? pinnedFingerprints,
  DateTime? now,
}) => _guard(
  () => OpenPgpKeyBundle._single(
    _packetsOfAllBlocks(armored),
    pinnedFingerprints: pinnedFingerprints,
    now: now,
  ),
);

/// Normalizes a user-visible fingerprint ("BA07 EA93 …", "0x…") to uppercase hex.
String normalizeFingerprint(String value) {
  var v = value.replaceAll(RegExp(r'[\s:]'), '').toUpperCase();
  if (v.startsWith('0X')) v = v.substring(2);
  if (!RegExp(r'^[0-9A-F]{40}$').hasMatch(v)) {
    throw OpenPgpException('not a 40-hex-digit v4 fingerprint: "$value"');
  }
  return v;
}
