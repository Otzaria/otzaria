// A minimal, dependency-light OpenPGP (RFC 4880 / RFC 9580 v4) VERIFIER: exactly what the
// release-signature check needs and nothing more. Full specification of the supported
// subset, the limits, the policy and the threat model: docs/security/openpgp-audit.md.
//
//   * parse ASCII armor (one or many blocks) and binary packets, with hard size limits;
//   * parse v4 RSA public keys with their subkeys and validate every self-signature
//     (user-id certification, subkey binding + primary-key back-signature, key / subkey
//     revocation, key flags, expiry);
//   * verify a detached binary-document signature (type 0x00) made by a signing subkey of a
//     key whose PRIMARY fingerprint the caller pinned.
//
<<<<<<< upstream/dev
// It never signs, never decrypts and never trusts a key by itself: the caller pins the
// PRIMARY key fingerprint. The verifier accepts SHA-256/384/512 and RSA keys
// of 2048–8192 bits, and rejects unsupported critical subpackets.
=======
// It never signs, never decrypts and never trusts a key by itself. Weak digests (MD5, SHA-1,
// RIPEMD-160, SHA-224), RSA keys below 2048 bits and every algorithm other than RSA are
// refused. Everything that cannot be fully understood is an error, never a silent pass; the
// one deliberate asymmetry: a REVOCATION that verifies is honoured even when it uses a weak
// hash or constructs this code does not understand (ignoring it would fail open).
>>>>>>> f259ec1fc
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
  static const int maxModulusBits = 16384;
  static const int maxExponentBits = 64;

  /// The signed document (SHA256SUMS and the manifest are far smaller).
  static const int maxSignedDataBytes = 64 * 1024 * 1024;
}

const int _tagSignature = 2;
const int _tagSecretKey = 5;
const int _tagPublicKey = 6;
const int _tagSecretSubkey = 7;
const int _tagMarker = 10;
const int _tagUserId = 13;
const int _tagPublicSubkey = 14;
const int _tagTrust = 12;
const int _tagUserAttribute = 17;

const int _sigBinaryDocument = 0x00;
const int _sigGenericCert = 0x10;
const int _sigPositiveCert = 0x13;
const int _sigSubkeyBinding = 0x18;
const int _sigPrimaryKeyBinding = 0x19;
<<<<<<< upstream/dev
=======
const int _sigDirectKey = 0x1F;
>>>>>>> f259ec1fc
const int _sigKeyRevocation = 0x20;
const int _sigSubkeyRevocation = 0x28;

const int _subCreation = 2;
const int _subExpiration = 3;
const int _subKeyExpiration = 9;
const int _subIssuer = 16;
const int _subKeyFlags = 27;
<<<<<<< upstream/dev
const int _subEmbeddedSignature = 32;
=======
const int _subReason = 29;
const int _subEmbedded = 32;
>>>>>>> f259ec1fc
const int _subIssuerFingerprint = 33;

/// Critical subpackets this code interprets, plus preference-only ones that cannot change
/// whether a signature is valid. Any OTHER critical subpacket in a hashed area invalidates
/// the signature (RFC 4880 5.2.3.1).
const Set<int> _understoodCritical = {
  _subCreation,
  _subExpiration,
  _subKeyExpiration,
  _subIssuer,
  _subKeyFlags,
  _subReason,
  _subEmbedded,
  _subIssuerFingerprint,
  4, // exportable certification
  7, // revocable
  11, // preferred symmetric algorithms
  21, // preferred hash algorithms
  22, // preferred compression algorithms
  23, // key server preferences
  25, // primary user id
  30, // features
  34, // preferred AEAD algorithms
  39, // preferred AEAD ciphersuites
};

/// Subpackets that must appear at most once in a hashed area (ambiguity = rejection).
const Set<int> _singletonSubpackets = {
  _subCreation,
  _subExpiration,
  _subKeyExpiration,
  _subKeyFlags,
  _subReason,
  _subIssuerFingerprint,
};

const int _flagSign = 0x02;

const int minimumRsaBits = 2048;
const int _maximumRsaBits = 8192;
const Duration _clockSkew = Duration(hours: 24);

List<int> _hexBytes(String hex) => [
  for (var i = 0; i < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
];

/// Hash algorithms accepted for signatures (SHA-256/384/512), with their DigestInfo
/// prefixes (RFC 8017 9.2).
final Map<int, List<int>> _digestInfo = {
  8: _hexBytes('3031300d060960864801650304020105000420'),
  9: _hexBytes('3041300d060960864801650304020205000430'),
  10: _hexBytes('3051300d060960864801650304020305000440'),
};

/// Digests that are NEVER accepted for authenticating anything, but may be used to verify a
/// REVOCATION (a forged revocation only costs availability; an ignored real one costs
/// security): MD5, SHA-1, SHA-224.
final Map<int, List<int>> _weakDigestInfo = {
  1: _hexBytes('3020300c06082a864886f70d020505000410'),
  2: _hexBytes('3021300906052b0e03021a05000414'),
  11: _hexBytes('302d300d06096086480165030402040500041c'),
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

/// Decodes ASCII armor that must hold exactly ONE block. [expectedLabel] (e.g.
/// `PGP SIGNATURE`, `PGP PUBLIC KEY BLOCK`) must match the BEGIN line.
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
  if (bytes.isEmpty) return BigInt.zero;
  final hex = StringBuffer();
  for (final b in bytes) {
    hex.write(b.toRadixString(16).padLeft(2, '0'));
  }
  return BigInt.parse(hex.toString(), radix: 16);
}

<<<<<<< upstream/dev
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
    throw OpenPgpException('noncanonical MPI bit length');
  }
  return (value: value, next: next);
=======
/// Reads one MPI. The stated bit count must be the real one (canonical encoding) and must
/// not exceed [maxBits]; a zero-length MPI is the value zero.
({BigInt value, int next}) _readMpi(
  Uint8List data,
  int pos, {
  int maxBits = OpenPgpLimits.maxModulusBits,
}) {
  if (pos + 2 > data.length) throw OpenPgpException('truncated MPI');
  final bits = (data[pos] << 8) | data[pos + 1];
  if (bits > maxBits) {
    throw OpenPgpException('MPI of $bits bits is too large (limit $maxBits)');
  }
  final bytes = (bits + 7) >> 3;
  if (pos + 2 + bytes > data.length) throw OpenPgpException('truncated MPI');
  if (bytes > 0) {
    final top = data[pos + 2];
    final actual = (bytes - 1) * 8 + top.bitLength;
    if (top == 0 || actual != bits) {
      throw OpenPgpException('non-canonical MPI (claims $bits bits)');
    }
  }
  return (
    value: _bigFromBytes(Uint8List.sublistView(data, pos + 2, pos + 2 + bytes)),
    next: pos + 2 + bytes,
  );
>>>>>>> f259ec1fc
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
<<<<<<< upstream/dev
    final e = _readMpi(body, n.next, maxBits: 32);
    if (e.next != body.length || n.value.isEven) {
      throw OpenPgpException('invalid RSA public key');
=======
    final e = _readMpi(body, n.next, maxBits: OpenPgpLimits.maxExponentBits);
    if (e.next != body.length) {
      throw OpenPgpException('trailing bytes after the RSA public key');
>>>>>>> f259ec1fc
    }
    if (n.value.bitLength < minimumRsaBits) {
      throw OpenPgpUnsupportedException(
        'RSA key is only ${n.value.bitLength} bits (minimum $minimumRsaBits)',
      );
    }
    if (n.value.isEven) throw OpenPgpException('invalid RSA modulus');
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

class _Sub {
  _Sub(this.type, this.critical, this.data);
  final int type;
  final bool critical;
  final Uint8List data;
}

class _Signature {
  _Signature({
    required this.type,
    required this.algorithm,
    required this.hashAlgorithm,
    required this.hashedArea,
    required this.hashed,
    required this.unhashed,
    required this.leftBits,
    required this.value,
  }) {
    for (final s in hashed) {
      if (s.critical && !_understoodCritical.contains(s.type)) {
        unknownCritical = true;
      }
    }
    final seen = <int>{};
    for (final s in hashed) {
      if (_singletonSubpackets.contains(s.type) && !seen.add(s.type)) {
        ambiguous = true;
      }
    }
  }

  final int type;
  final int algorithm;
  final int hashAlgorithm;
  final Uint8List hashedArea; // version..hashed subpackets, as hashed
  final List<_Sub> hashed;
  final List<_Sub> unhashed;
  final int leftBits;
  final BigInt value;

  /// A critical hashed subpacket this code does not understand.
  bool unknownCritical = false;

  /// A subpacket that must be unique appears twice in the hashed area.
  bool ambiguous = false;

  Uint8List? _first(List<_Sub> list, int type) {
    for (final s in list) {
      if (s.type == type) return s.data;
    }
    return null;
  }

  DateTime? get created {
    final c = _first(hashed, _subCreation);
    if (c == null || c.length != 4) return null;
    return DateTime.fromMillisecondsSinceEpoch(
      ByteData.sublistView(c).getUint32(0) * 1000,
      isUtc: true,
    );
  }

  Duration? get validity => _seconds(_first(hashed, _subExpiration));
  Duration? get keyValidity => _seconds(_first(hashed, _subKeyExpiration));

<<<<<<< upstream/dev
  bool isCurrent(DateTime now, DateTime earliest) {
    final made = created;
    if (made == null ||
        made.isBefore(earliest) ||
        made.isAfter(now.add(_clockSkew))) {
      return false;
    }
    final lifetime = validity;
    return lifetime == null || now.isBefore(made.add(lifetime));
  }

  Iterable<Uint8List> get embeddedSignatures => [
    ...?hashedSubpackets[_subEmbeddedSignature],
    ...?unhashedSubpackets[_subEmbeddedSignature],
  ];

  static Duration? _seconds(List<Uint8List>? list) {
    final b = list?.first;
=======
  static Duration? _seconds(Uint8List? b) {
>>>>>>> f259ec1fc
    if (b == null || b.length != 4) return null;
    final s = ByteData.sublistView(b).getUint32(0);
    return s == 0 ? null : Duration(seconds: s);
  }

  int? get keyFlags {
    final f = _first(hashed, _subKeyFlags);
    return (f == null || f.isEmpty) ? null : f[0];
  }

  /// Revocation reason code (RFC 4880 5.2.3.23), null when absent.
  int? get reasonCode {
    final r = _first(hashed, _subReason);
    return (r == null || r.isEmpty) ? null : r[0];
  }

  /// Embedded signatures (back-signatures live here), hashed or unhashed.
  List<Uint8List> get embedded => [
    for (final s in hashed)
      if (s.type == _subEmbedded) s.data,
    for (final s in unhashed)
      if (s.type == _subEmbedded) s.data,
  ];

  String? get issuerFingerprint {
    final f =
        _first(hashed, _subIssuerFingerprint) ??
        _first(unhashed, _subIssuerFingerprint);
    if (f == null || f.length != 21 || f[0] != 4) return null;
    return _hex(f.sublist(1));
  }

  String? get issuerKeyId {
    final f = _first(hashed, _subIssuer) ?? _first(unhashed, _subIssuer);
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

List<_Sub> _parseSubpackets(Uint8List area) {
  final result = <_Sub>[];
  var pos = 0;
  while (pos < area.length) {
    if (result.length >= OpenPgpLimits.maxSubpacketsPerArea) {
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
<<<<<<< upstream/dev
    final type = area[pos] & 0x7F;
    final known = switch (type) {
      _subCreation || _subExpiration || _subKeyExpiration => length == 5,
      _subIssuer => length == 9,
      _subKeyFlags || _subEmbeddedSignature => length > 1,
      _subIssuerFingerprint => length == 22 && area[pos + 1] == 4,
      _ => null,
    };
    if (known == false) {
      throw OpenPgpException('invalid signature subpacket $type');
    }
    if (known == null && area[pos] & 0x80 != 0) {
      throw OpenPgpException('unsupported critical signature subpacket $type');
    }
    if (known == null) {
      pos += length;
      continue;
    }
    if (type != _subEmbeddedSignature && result.containsKey(type)) {
      throw OpenPgpException('duplicate signature subpacket $type');
    }
    result
        .putIfAbsent(type, () => [])
        .add(Uint8List.sublistView(area, pos + 1, pos + length));
=======
    final raw = area[pos];
    result.add(
      _Sub(
        raw & 0x7F,
        raw & 0x80 != 0,
        Uint8List.sublistView(area, pos + 1, pos + length),
      ),
    );
>>>>>>> f259ec1fc
    pos += length;
  }
  return result;
}

_Signature _parseSignature(Uint8List body) {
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
<<<<<<< upstream/dev
    throw OpenPgpException('trailing bytes in RSA signature');
=======
    throw OpenPgpException('trailing bytes after the signature value');
>>>>>>> f259ec1fc
  }
  return _Signature(
    type: type,
    algorithm: algorithm,
    hashAlgorithm: hashAlgorithm,
    hashedArea: Uint8List.sublistView(body, 0, 6 + hashedLength),
    hashed: _parseSubpackets(hashed),
    unhashed: _parseSubpackets(unhashed),
    leftBits: left,
    value: mpi.value,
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

/// RSASSA-PKCS1-v1_5 verification of [s] over [signedData] (a list of byte chunks).
/// With [allowWeakHash] (revocations only) SHA-1/SHA-224/MD5 digests are verified too.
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
<<<<<<< upstream/dev
  final trailer = _trailer(s);
  final input = Uint8List(signedData.length + trailer.length)
    ..setAll(0, signedData)
    ..setAll(signedData.length, trailer);
  final hash = _hashFor(s.hashAlgorithm).convert(input).bytes;
=======
  final hash = _digest(s.hashAlgorithm, [...signedData, _trailer(s)]);
>>>>>>> f259ec1fc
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

// ------------------------------------------------------------ key bundles

/// What a verified self-signature (certification, direct-key or binding) says about a key.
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

<<<<<<< upstream/dev
  /// Parses a v4 RSA certificate and checks any pins before validating self-signatures.
  static OpenPgpKeyBundle parse(
    Uint8List packets, {
    Set<String>? pinnedFingerprints,
    DateTime? now,
  }) {
    final verificationTime = now ?? DateTime.now().toUtc();
    final list = _readPackets(packets);
    OpenPgpPublicKey? primary;
    final subkeys = <String, _SubkeyRecord>{};
    _SubkeyRecord? currentSub;
    Uint8List? userBytes;
    var afterPrimary = false;
    var primaryRevoked = false;
    DateTime? primaryExpires;
    var primaryFlags = 0;
    DateTime? newestCert;
=======
  /// Parses and validates every self-signature. Throws if the block holds no v4 RSA primary
  /// key or more than one primary key (use [parseAll] / [OpenPgpKeyring] for several).
  static OpenPgpKeyBundle parse(Uint8List packets) => _guard(() {
    final all = _build(_readPackets(packets));
    if (all.length != 1) {
      throw OpenPgpException(
        all.isEmpty
            ? 'no primary public key in the block'
            : 'the key block holds more than one primary key',
      );
    }
    return all.single;
  });
>>>>>>> f259ec1fc

  /// Like [parse] for a stream that may hold several primary keys, or the same key several
  /// times (the copies are merged, so a later revocation takes effect).
  static List<OpenPgpKeyBundle> parseAll(Uint8List packets) =>
      _guard(() => _build(_readPackets(packets)));

  static List<OpenPgpKeyBundle> _build(List<_Packet> packets) {
    final builders = <String, _Builder>{};
    _Builder? current;
    _SubkeyRecord? sub;
    Uint8List? userId;
    var inUserId = false;
    final orphans = <_Signature>[];

    for (final packet in packets) {
      switch (packet.tag) {
        case _tagSecretKey || _tagSecretSubkey:
          throw OpenPgpException('secret key material in a public key block');
        case _tagPublicKey:
<<<<<<< upstream/dev
          if (primary != null) {
            throw OpenPgpException(
              'the key block holds more than one primary key',
            );
          }
          primary = OpenPgpPublicKey._parse(packet.body, isSubkey: false);
          if (pinnedFingerprints != null &&
              !pinnedFingerprints.contains(primary.fingerprint)) {
            throw OpenPgpException(
              'the release key ${primary.fingerprint} is not a pinned key',
            );
          }
          afterPrimary = true;
=======
          final key = OpenPgpPublicKey._parse(packet.body, isSubkey: false);
          current = builders.putIfAbsent(key.fingerprint, () => _Builder(key));
          sub = null;
          userId = null;
          inUserId = false;
>>>>>>> f259ec1fc
        case _tagPublicSubkey:
          if (current == null) {
            throw OpenPgpException('subkey before the primary key');
          }
<<<<<<< upstream/dev
          final subkey = OpenPgpPublicKey._parse(packet.body, isSubkey: true);
          currentSub = subkeys.putIfAbsent(
            subkey.fingerprint,
            () => _SubkeyRecord(subkey),
          );
          userBytes = null;
          afterPrimary = false;
        case _tagUserId:
          userBytes = packet.body;
          currentSub = null;
          afterPrimary = false;
        case _tagUserAttribute:
          userBytes = null;
          currentSub = null;
          afterPrimary = false;
        case _tagSignature:
          if (primary == null) {
            throw OpenPgpException('signature before the primary key');
          }
          final sig = _parseSignature(packet.body);
          if (sig.type == _sigKeyRevocation && afterPrimary) {
            if (_checkKey(primary, sig, primary.hashPrefixed)) {
              primaryRevoked = true;
            }
          } else if (currentSub != null && sig.type == _sigSubkeyBinding) {
            final bindingData = [
              ...primary.hashPrefixed,
              ...currentSub.key.hashPrefixed,
            ];
            if (sig.isCurrent(verificationTime, primary.created) &&
                sig.isCurrent(verificationTime, currentSub.key.created) &&
                _checkKey(primary, sig, bindingData)) {
              final previous = currentSub.binding;
              if (previous == null || sig.created!.isAfter(previous.created!)) {
                currentSub.binding = sig;
                currentSub.flags = sig.keyFlags ?? 0;
                if (currentSub.flags & _flagSign != 0 &&
                    !_hasPrimaryKeyBinding(
                      currentSub.key,
                      sig,
                      bindingData,
                      verificationTime,
                    )) {
                  currentSub.flags &= ~_flagSign;
                }
                final validity = sig.keyValidity;
                currentSub.expires = validity == null
                    ? null
                    : currentSub.key.created.add(validity);
              }
            }
          } else if (currentSub != null && sig.type == _sigSubkeyRevocation) {
            if (_checkKey(primary, sig, [
              ...primary.hashPrefixed,
              ...currentSub.key.hashPrefixed,
            ])) {
              currentSub.revoked = true;
            }
          } else if (userBytes != null &&
              (sig.type == _sigPositiveCert ||
                  sig.type == _sigGenericCert ||
                  sig.type == 0x11 ||
                  sig.type == 0x12)) {
            final data = [
              ...primary.hashPrefixed,
              0xB4,
              (userBytes.length >> 24) & 0xFF,
              (userBytes.length >> 16) & 0xFF,
              (userBytes.length >> 8) & 0xFF,
              userBytes.length & 0xFF,
              ...userBytes,
            ];
            if (sig.isCurrent(verificationTime, primary.created) &&
                _checkKey(primary, sig, data)) {
              final created = sig.created!;
              if (newestCert == null || created.isAfter(newestCert)) {
                newestCert = created;
                final validity = sig.keyValidity;
                primaryExpires = validity == null
                    ? null
                    : primary.created.add(validity);
                primaryFlags = sig.keyFlags ?? 0;
              }
=======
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
          userId = packet.body;
          inUserId = true;
          sub = null;
        case _tagUserAttribute:
          userId = null;
          inUserId = false;
          sub = null;
        case _tagSignature:
          final _Signature sig;
          try {
            sig = _parseSignature(packet.body);
          } on OpenPgpUnsupportedException {
            continue; // a v3/v6 or non-RSA signature by someone else: never ours
          }
          if (current == null) {
            if (sig.type != _sigKeyRevocation) {
              throw OpenPgpException('signature before the primary key');
>>>>>>> f259ec1fc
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
<<<<<<< upstream/dev
    if (newestCert == null && !primaryRevoked) {
      throw OpenPgpException('the primary key has no valid user certification');
    }
    return OpenPgpKeyBundle._(
      primary,
      subkeys.values.where((s) => s.binding != null).toList(),
      primaryExpires,
      primaryFlags,
      primaryRevoked,
    );
  }

  static bool _hasPrimaryKeyBinding(
    OpenPgpPublicKey subkey,
    _Signature binding,
    List<int> signedData,
    DateTime now,
  ) {
    for (final embedded in binding.embeddedSignatures) {
      try {
        final signature = _parseSignature(embedded);
        if (signature.type == _sigPrimaryKeyBinding &&
            signature.isCurrent(now, subkey.created) &&
            _checkKey(subkey, signature, signedData)) {
          return true;
        }
      } on OpenPgpException {
        // Other embedded signatures can still prove the binding.
      }
    }
    return false;
  }

  static bool _checkKey(
=======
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
>>>>>>> f259ec1fc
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
        if (sig.namesOtherThan(primary)) return;
        // Honoured whatever it contains, wherever it sits and however weak its hash.
        if (_check(primary, sig, [primary.hashPrefixed], weak: true)) {
          b.revocations.add(_Revocation(sig.created, sig.reasonCode));
          b.touch(sig.created);
        }
      case _sigSubkeyRevocation:
        if (sub == null || sig.namesOtherThan(primary)) return;
        if (_check(primary, sig, [
          primary.hashPrefixed,
          sub.key.hashPrefixed,
        ], weak: true)) {
          sub.revocations.add(_Revocation(sig.created, sig.reasonCode));
          b.touch(sig.created);
        }
      case _sigDirectKey:
        if (sig.namesOtherThan(primary)) return;
        final self = _selfSig(sig, primary);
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
        final self = _selfSig(sig, primary);
        if (self != null && _check(primary, sig, data)) {
          b.certs.add(self);
          b.touch(self.created);
        }
      case _sigSubkeyBinding:
        if (sub == null || sig.namesOtherThan(primary)) return;
        final self = _selfSig(sig, sub.key);
        if (self == null) return;
        final data = [primary.hashPrefixed, sub.key.hashPrefixed];
        if (!_check(primary, sig, data)) return;
        if (self.flags & _flagSign != 0 &&
            !_hasValidBackSignature(primary, sub.key, sig)) {
          return; // a signing subkey must prove it consents (RFC 9580 5.2.1.7)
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
  /// when it carries an unknown critical subpacket, an ambiguous field, a weak hash or no
  /// creation time. (The maths is checked by the caller.)
  static _SelfSig? _selfSig(_Signature sig, OpenPgpPublicKey described) {
    if (sig.unknownCritical || sig.ambiguous) return null;
    if (!_digestInfo.containsKey(sig.hashAlgorithm)) return null;
    final created = sig.created;
    if (created == null) return null;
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
    for (final raw in binding.embedded) {
      final _Signature back;
      try {
        back = _parseSignature(raw);
      } on OpenPgpException {
        continue;
      }
      if (back.type != _sigPrimaryKeyBinding) continue;
      if (back.unknownCritical || back.ambiguous || back.created == null) {
        continue;
      }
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
      if (sig.unknownCritical ||
          sig.ambiguous ||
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

  static _SelfSig? _current(List<_SelfSig> list, DateTime now, Duration skew) {
    _SelfSig? best;
    for (final s in list) {
      if (s.created.isAfter(now.add(skew))) continue;
      if (s.sigExpires != null && now.isAfter(s.sigExpires!)) continue;
      if (best == null ||
          s.created.isAfter(best.created) ||
          (s.created == best.created && _stricter(s, best))) {
        best = s;
      }
    }
    return best;
  }

  /// On equal timestamps the more restrictive self-signature wins.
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
  /// [updated] is older (stale / rolled-back key bundle).
  OpenPgpSignatureInfo verifyDetached({
    required Uint8List data,
    required Uint8List signature,
    required DateTime now,
<<<<<<< upstream/dev
    Duration clockSkew = _clockSkew,
=======
    Duration clockSkew = const Duration(hours: 24),
    OpenPgpPolicy policy = OpenPgpPolicy.release,
    DateTime? minimumKeyUpdate,
  }) => _guard(
    () => _verifyDetached(
      data: data,
      signature: signature,
      now: now,
      clockSkew: clockSkew,
      policy: policy,
      minimumKeyUpdate: minimumKeyUpdate,
    ),
  );

  OpenPgpSignatureInfo _verifyDetached({
    required Uint8List data,
    required Uint8List signature,
    required DateTime now,
    required Duration clockSkew,
    required OpenPgpPolicy policy,
    required DateTime? minimumKeyUpdate,
>>>>>>> f259ec1fc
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
    if (sig.unknownCritical) {
      throw OpenPgpException(
        'the signature has a critical subpacket this verifier does not understand',
      );
    }
    if (sig.ambiguous) {
      throw OpenPgpException('the signature has duplicated subpackets');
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
<<<<<<< upstream/dev
    if (_primaryExpires != null &&
        (!now.isBefore(_primaryExpires) ||
            !created.isBefore(_primaryExpires))) {
      throw OpenPgpException('the primary key has expired');
=======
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
>>>>>>> f259ec1fc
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
<<<<<<< upstream/dev
      if (c.expires != null &&
          (!now.isBefore(c.expires!) || !created.isBefore(c.expires!))) {
        lastProblem = 'key ${c.key.keyId} has expired';
        continue;
      }
=======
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
>>>>>>> f259ec1fc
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
    if (signatureTime.isAfter(expires)) return 'had expired when it signed';
    if (!policy.historical && now.isAfter(expires)) return 'has expired';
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

<<<<<<< upstream/dev
/// Reads an armored public key block.
OpenPgpKeyBundle parsePublicKeyBlock(
  String armored, {
  Set<String>? pinnedFingerprints,
  DateTime? now,
}) => OpenPgpKeyBundle.parse(
  dearmor(armored, expectedLabel: 'PGP PUBLIC KEY BLOCK'),
  pinnedFingerprints: pinnedFingerprints,
  now: now,
);
=======
/// All keys of a (possibly attacker-supplied) key file, merged by primary fingerprint, with
/// the pinned-key logic the updater needs.
class OpenPgpKeyring {
  OpenPgpKeyring._(this.bundles);

  /// Parses every armor block of [armored] (concatenated key exports, key + stand-alone
  /// revocation certificate, an updated copy of a key ...). Copies of the same primary key
  /// are merged, so a revocation in a later block takes effect.
  factory OpenPgpKeyring.parse(String armored) => _guard(() {
    final blocks = dearmorAll(armored, expectedLabel: 'PGP PUBLIC KEY BLOCK');
    final packets = <_Packet>[];
    for (final block in blocks) {
      packets.addAll(_readPackets(block.data));
      if (packets.length > OpenPgpLimits.maxPackets) {
        throw OpenPgpException('too many packets');
      }
    }
    return OpenPgpKeyring._(OpenPgpKeyBundle._build(packets));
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
    Duration clockSkew = const Duration(hours: 24),
    OpenPgpPolicy policy = OpenPgpPolicy.release,
    DateTime? minimumKeyUpdate,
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
        );
      } on OpenPgpException catch (e) {
        last = e;
      }
    }
    throw last!;
  });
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

/// Reads a (possibly armored) public key block holding exactly one primary key.
OpenPgpKeyBundle parsePublicKeyBlock(String armored) => _guard(() {
  final keyring = OpenPgpKeyring.parse(armored);
  if (keyring.bundles.length != 1) {
    throw OpenPgpException(
      keyring.bundles.isEmpty
          ? 'no primary public key in the block'
          : 'the key block holds more than one primary key',
    );
  }
  return keyring.bundles.single;
});
>>>>>>> f259ec1fc

/// Normalizes a user-visible fingerprint ("BA07 EA93 …", "0x…") to uppercase hex.
String normalizeFingerprint(String value) {
  var v = value.replaceAll(RegExp(r'[\s:]'), '').toUpperCase();
  if (v.startsWith('0X')) v = v.substring(2);
  if (!RegExp(r'^[0-9A-F]{40}$').hasMatch(v)) {
    throw OpenPgpException('not a 40-hex-digit v4 fingerprint: "$value"');
  }
  return v;
}
