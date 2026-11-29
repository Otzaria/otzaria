// A minimal, dependency-light OpenPGP (RFC 4880 / RFC 9580 v4) verifier: exactly what
// the release-signature check needs and nothing more.
//
//   * parse ASCII armor and binary packets;
//   * parse a v4 RSA public key with its subkeys, and validate their self-signatures
//     (user-id certification, subkey binding, key/subkey revocation, key flags, expiry);
//   * verify a detached binary-document signature (type 0x00) made by the primary key
//     or by one of its signing subkeys.
//
// It never signs, never decrypts and never trusts a key by itself: the caller pins the
// PRIMARY key fingerprint. The verifier accepts SHA-256/384/512 and RSA keys
// of 2048–8192 bits, and rejects unsupported critical subpackets.
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

class OpenPgpException implements Exception {
  OpenPgpException(this.message);
  final String message;
  @override
  String toString() => 'OpenPgpException: $message';
}

const int _tagSignature = 2;
const int _tagPublicKey = 6;
const int _tagUserId = 13;
const int _tagPublicSubkey = 14;
const int _tagUserAttribute = 17;

const int _sigBinaryDocument = 0x00;
const int _sigPositiveCert = 0x13;
const int _sigGenericCert = 0x10;
const int _sigSubkeyBinding = 0x18;
const int _sigPrimaryKeyBinding = 0x19;
const int _sigKeyRevocation = 0x20;
const int _sigSubkeyRevocation = 0x28;

const int _subCreation = 2;
const int _subExpiration = 3;
const int _subKeyExpiration = 9;
const int _subIssuer = 16;
const int _subKeyFlags = 27;
const int _subEmbeddedSignature = 32;
const int _subIssuerFingerprint = 33;

const int _flagSign = 0x02;

const int minimumRsaBits = 2048;
const int _maximumRsaBits = 8192;
const Duration _clockSkew = Duration(hours: 24);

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
    case 8:
      return crypto.sha256;
    case 9:
      return crypto.sha384;
    case 10:
      return crypto.sha512;
  }
  throw OpenPgpException('unsupported or weak hash algorithm $algorithm');
}

// ------------------------------------------------------------------ armor

/// Decodes ASCII armor. [expectedLabel] (e.g. `PGP SIGNATURE`, `PGP PUBLIC KEY BLOCK`)
/// must match the BEGIN line. The CRC-24 line, when present, must be correct.
Uint8List dearmor(String armored, {String? expectedLabel}) {
  final lines = const LineSplitter().convert(armored.replaceAll('\r', ''));
  var i = 0;
  while (i < lines.length && !lines[i].startsWith('-----BEGIN PGP ')) {
    i++;
  }
  if (i >= lines.length) throw OpenPgpException('no armored block found');
  final begin = RegExp(r'^-----BEGIN (PGP [A-Z ]+)-----\s*$')
      .firstMatch(lines[i]);
  if (begin == null) throw OpenPgpException('malformed armor header');
  final label = begin.group(1)!;
  if (expectedLabel != null && label != expectedLabel) {
    throw OpenPgpException('expected "$expectedLabel" but found "$label"');
  }
  i++;
  while (i < lines.length && lines[i].trim().isNotEmpty) {
    i++; // armor headers (Version:, Comment:) up to the blank line
  }
  i++;
  final body = StringBuffer();
  int? crc;
  var ended = false;
  for (; i < lines.length; i++) {
    final line = lines[i].trim();
    if (line == '-----END $label-----') {
      ended = true;
      break;
    }
    if (line.startsWith('=') && line.length == 5) {
      final raw = base64.decode(line.substring(1));
      crc = (raw[0] << 16) | (raw[1] << 8) | raw[2];
      continue;
    }
    if (line.isNotEmpty) body.write(line);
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
  return data;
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
  final packets = <_Packet>[];
  var pos = 0;
  while (pos < data.length) {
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
        throw OpenPgpException('partial-length packets are not supported');
      }
    } else {
      tag = (first >> 2) & 0x0F;
      final type = first & 0x03;
      if (type == 3) {
        throw OpenPgpException(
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
    throw OpenPgpException('noncanonical MPI bit length');
  }
  return (value: value, next: next);
}

// ------------------------------------------------------------------- keys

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
      throw OpenPgpException(
        'unsupported public key version $version (only v4)',
      );
    }
    final created = DateTime.fromMillisecondsSinceEpoch(
      ByteData.sublistView(body, 1, 5).getUint32(0) * 1000,
      isUtc: true,
    );
    final algorithm = body[5];
    if (algorithm != 1 && algorithm != 3) {
      throw OpenPgpException(
        'unsupported public key algorithm $algorithm (only RSA)',
      );
    }
    final n = _readMpi(body, 6);
    final e = _readMpi(body, n.next, maxBits: 32);
    if (e.next != body.length || n.value.isEven) {
      throw OpenPgpException('invalid RSA public key');
    }
    if (n.value.bitLength < minimumRsaBits) {
      throw OpenPgpException(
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
      fingerprintBytes
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join()
          .toUpperCase(),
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
  });

  final int type;
  final int algorithm;
  final int hashAlgorithm;
  final Uint8List hashedArea; // version..hashed subpackets, as hashed
  final Map<int, List<Uint8List>> hashedSubpackets;
  final Map<int, List<Uint8List>> unhashedSubpackets;
  final int leftBits;
  final BigInt value;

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
    if (b == null || b.length != 4) return null;
    final s = ByteData.sublistView(b).getUint32(0);
    return s == 0 ? null : Duration(seconds: s);
  }

  int? get keyFlags {
    final f = hashedSubpackets[_subKeyFlags]?.first;
    return (f == null || f.isEmpty) ? null : f[0];
  }

  String? get issuerFingerprint {
    final f =
        hashedSubpackets[_subIssuerFingerprint]?.first ??
        unhashedSubpackets[_subIssuerFingerprint]?.first;
    if (f == null || f.length != 21 || f[0] != 4) return null;
    return f
        .sublist(1)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join()
        .toUpperCase();
  }

  String? get issuerKeyId {
    final f =
        hashedSubpackets[_subIssuer]?.first ??
        unhashedSubpackets[_subIssuer]?.first;
    if (f == null || f.length != 8) return null;
    return f
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join()
        .toUpperCase();
  }

  bool issuedBy(OpenPgpPublicKey key) {
    final fingerprint = issuerFingerprint;
    if (fingerprint != null) return fingerprint == key.fingerprint;
    final id = issuerKeyId;
    return id != null && id == key.keyId;
  }
}

Map<int, List<Uint8List>> _parseSubpackets(Uint8List area) {
  final result = <int, List<Uint8List>>{};
  var pos = 0;
  while (pos < area.length) {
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
    pos += length;
  }
  return result;
}

_Signature _parseSignature(Uint8List body) {
  if (body.length < 10) throw OpenPgpException('truncated signature');
  if (body[0] != 4) {
    throw OpenPgpException(
      'unsupported signature version ${body[0]} (only v4)',
    );
  }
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
    throw OpenPgpException(
      'unsupported signature algorithm $algorithm (only RSA)',
    );
  }
  final mpi = _readMpi(body, pos);
  if (mpi.next != body.length) {
    throw OpenPgpException('trailing bytes in RSA signature');
  }
  return _Signature(
    type: type,
    algorithm: algorithm,
    hashAlgorithm: hashAlgorithm,
    hashedArea: Uint8List.sublistView(body, 0, 6 + hashedLength),
    hashedSubpackets: _parseSubpackets(hashed),
    unhashedSubpackets: _parseSubpackets(unhashed),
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

bool _verifyRsa(OpenPgpPublicKey key, _Signature s, List<int> signedData) {
  final digestInfo = _digestInfo[s.hashAlgorithm];
  if (digestInfo == null) {
    throw OpenPgpException(
      'weak or unsupported hash algorithm ${s.hashAlgorithm}',
    );
  }
  final trailer = _trailer(s);
  final input = Uint8List(signedData.length + trailer.length)
    ..setAll(0, signedData)
    ..setAll(signedData.length, trailer);
  final hash = _hashFor(s.hashAlgorithm).convert(input).bytes;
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

class _SubkeyRecord {
  _SubkeyRecord(this.key);
  final OpenPgpPublicKey key;
  _Signature? binding; // newest valid binding signature
  bool revoked = false;
  int flags = 0;
  DateTime? expires;
}

/// A primary key with the subkeys whose binding signatures verified.
class OpenPgpKeyBundle {
  OpenPgpKeyBundle._(
    this.primary,
    this._subkeys,
    this._primaryExpires,
    this._primaryFlags,
    this.primaryRevoked,
  );

  final OpenPgpPublicKey primary;
  final List<_SubkeyRecord> _subkeys;
  final DateTime? _primaryExpires;
  final int _primaryFlags;
  final bool primaryRevoked;

  List<String> get subkeyFingerprints => [
    for (final s in _subkeys) s.key.fingerprint,
  ];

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

    for (final packet in list) {
      switch (packet.tag) {
        case _tagPublicKey:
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
        case _tagPublicSubkey:
          if (primary == null) {
            throw OpenPgpException('subkey before the primary key');
          }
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
            }
          }
      }
    }
    if (primary == null) {
      throw OpenPgpException('no primary public key in the block');
    }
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
    OpenPgpPublicKey signer,
    _Signature sig,
    List<int> signedData,
  ) {
    try {
      return _verifyRsa(signer, sig, signedData);
    } on OpenPgpException {
      return false;
    }
  }

  /// Verifies a detached signature over [data]; returns who signed and when.
  ///
  /// Rules on top of the math: the signing key (primary or subkey) must be allowed to sign,
  /// not revoked, not expired NOW and not expired when the signature was made, and the
  /// signature must not be from the future or itself expired.
  OpenPgpSignatureInfo verifyDetached({
    required Uint8List data,
    required Uint8List signature,
    required DateTime now,
    Duration clockSkew = _clockSkew,
  }) {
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
    if (primaryRevoked) throw OpenPgpException('the primary key is revoked');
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
    if (_primaryExpires != null &&
        (!now.isBefore(_primaryExpires) ||
            !created.isBefore(_primaryExpires))) {
      throw OpenPgpException('the primary key has expired');
    }

    final candidates =
        <({OpenPgpPublicKey key, int flags, DateTime? expires, bool revoked})>[
          (
            key: primary,
            flags: _primaryFlags,
            expires: _primaryExpires,
            revoked: primaryRevoked,
          ),
          for (final s in _subkeys)
            (
              key: s.key,
              flags: s.flags,
              expires: s.expires,
              revoked: s.revoked,
            ),
        ];
    final matching = [
      for (final c in candidates)
        if (sig.issuedBy(c.key) ||
            (sig.issuerFingerprint == null && sig.issuerKeyId == null))
          c,
    ];
    if (matching.isEmpty) {
      throw OpenPgpException(
        'the signature was not made by a key of this bundle',
      );
    }
    String? lastProblem;
    for (final c in matching) {
      if (c.revoked) {
        lastProblem = 'the signing subkey ${c.key.keyId} is revoked';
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
      if (c.expires != null &&
          (!now.isBefore(c.expires!) || !created.isBefore(c.expires!))) {
        lastProblem = 'key ${c.key.keyId} has expired';
        continue;
      }
      final bool ok;
      try {
        ok = _verifyRsa(c.key, sig, data);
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
      );
    }
    throw OpenPgpException(lastProblem ?? 'the signature does not verify');
  }
}

class OpenPgpSignatureInfo {
  const OpenPgpSignatureInfo({
    required this.primaryFingerprint,
    required this.signerFingerprint,
    required this.created,
  });
  final String primaryFingerprint;
  final String signerFingerprint;
  final DateTime created;
}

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

/// Normalizes a user-visible fingerprint ("BA07 EA93 …", "0x…") to uppercase hex.
String normalizeFingerprint(String value) {
  var v = value.replaceAll(RegExp(r'[\s:]'), '').toUpperCase();
  if (v.startsWith('0X')) v = v.substring(2);
  if (!RegExp(r'^[0-9A-F]{40}$').hasMatch(v)) {
    throw OpenPgpException('not a 40-hex-digit v4 fingerprint: "$value"');
  }
  return v;
}
