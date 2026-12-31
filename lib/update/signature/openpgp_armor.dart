import 'dart:convert';
import 'dart:typed_data';

import 'openpgp.dart';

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
