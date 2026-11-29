#!/usr/bin/env python3
"""Reads the signer certificates out of an APK's v2/v3 signing block.

Used to learn the public SHA-256 fingerprint of the existing Android release
key from an official APK (no keystore needed) and as an independent
cross-check of `apksigner`. It does NOT verify signatures: apksigner does that.
Only certificates (public data) are read.

usage: apk_signer_certs.py FILE.apk   -> one SHA-256 per signer, uppercase hex
"""
from __future__ import annotations

import hashlib
import struct
import sys
import zipfile
from pathlib import Path

APK_SIG_BLOCK_MAGIC = b"APK Sig Block 42"
SCHEME_V2 = 0x7109871A
SCHEME_V3 = 0xF05368C0
SCHEME_V31 = 0x1B93AD61


class ApkFormatError(Exception):
    pass


def _find_central_directory(data: bytes) -> int:
    eocd = data.rfind(b"PK\x05\x06", max(0, len(data) - 65557))
    if eocd < 0:
        raise ApkFormatError("end of central directory not found")
    return struct.unpack_from("<I", data, eocd + 16)[0]


def _signing_block_pairs(data: bytes) -> dict[int, bytes]:
    cd_offset = _find_central_directory(data)
    if data[cd_offset - 16:cd_offset] != APK_SIG_BLOCK_MAGIC:
        raise ApkFormatError("no APK signing block (v1-only or unsigned APK)")
    size = struct.unpack_from("<Q", data, cd_offset - 24)[0]
    start = cd_offset - size - 8
    if start < 0 or struct.unpack_from("<Q", data, start)[0] != size:
        raise ApkFormatError("APK signing block sizes do not match")
    pairs: dict[int, bytes] = {}
    pos, end = start + 8, cd_offset - 24
    while pos < end:
        pair_len = struct.unpack_from("<Q", data, pos)[0]
        pair_id = struct.unpack_from("<I", data, pos + 8)[0]
        pairs[pair_id] = data[pos + 12:pos + 8 + pair_len]
        pos += 8 + pair_len
    return pairs


def _lp(buffer: bytes, pos: int) -> tuple[bytes, int]:
    """Length-prefixed (uint32) field at pos -> (field, next pos)."""
    length = struct.unpack_from("<I", buffer, pos)[0]
    return buffer[pos + 4:pos + 4 + length], pos + 4 + length


def signer_certificates(apk_path: str | Path) -> list[list[bytes]]:
    """DER certificate chains, one list per signer, from the newest scheme present."""
    data = Path(apk_path).read_bytes()
    if not zipfile.is_zipfile(apk_path):
        raise ApkFormatError("not a zip/APK file")
    pairs = _signing_block_pairs(data)
    for scheme in (SCHEME_V31, SCHEME_V3, SCHEME_V2):
        if scheme in pairs:
            break
    else:
        raise ApkFormatError("no v2/v3 signature scheme block found")
    signers_seq, _ = _lp(pairs[scheme], 0)
    result: list[list[bytes]] = []
    pos = 0
    while pos < len(signers_seq):
        signer, pos = _lp(signers_seq, pos)
        signed_data, _ = _lp(signer, 0)
        _digests, after = _lp(signed_data, 0)
        certs_seq, _ = _lp(signed_data, after)
        certs, cpos = [], 0
        while cpos < len(certs_seq):
            cert, cpos = _lp(certs_seq, cpos)
            certs.append(cert)
        result.append(certs)
    return result


def signer_fingerprints(apk_path: str | Path) -> list[str]:
    """SHA-256 (uppercase hex) of each signer's leaf certificate."""
    return [hashlib.sha256(chain[0]).hexdigest().upper() for chain in signer_certificates(apk_path) if chain]


if __name__ == "__main__":
    for fingerprint in signer_fingerprints(sys.argv[1]):
        print(fingerprint)
