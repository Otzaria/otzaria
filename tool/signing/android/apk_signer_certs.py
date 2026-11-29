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
from os import SEEK_END
from pathlib import Path
from typing import BinaryIO

APK_SIG_BLOCK_MAGIC = b"APK Sig Block 42"
SCHEME_V2 = 0x7109871A
SCHEME_V3 = 0xF05368C0
SCHEME_V31 = 0x1B93AD61


class ApkFormatError(Exception):
    pass


def _find_central_directory(apk: BinaryIO) -> int:
    tail_size = min(apk.seek(0, SEEK_END), 65557)
    tail_start = apk.seek(-tail_size, SEEK_END)
    tail = apk.read(tail_size)
    eocd = tail.rfind(b"PK\x05\x06", 0, max(0, len(tail) - 18))
    while eocd >= 0:
        comment_size = struct.unpack_from("<H", tail, eocd + 20)[0]
        if eocd + 22 + comment_size == len(tail):
            offset = struct.unpack_from("<I", tail, eocd + 16)[0]
            if offset <= tail_start + eocd:
                return offset
        eocd = tail.rfind(b"PK\x05\x06", 0, eocd)
    raise ApkFormatError("end of central directory not found")


def _signing_block_pairs(apk: BinaryIO) -> dict[int, bytes]:
    cd_offset = _find_central_directory(apk)
    apk.seek(max(0, cd_offset - 24))
    footer = apk.read(24)
    if cd_offset < 24 or footer[8:] != APK_SIG_BLOCK_MAGIC:
        raise ApkFormatError("no APK signing block (v1-only or unsigned APK)")
    size = struct.unpack_from("<Q", footer)[0]
    start = cd_offset - size - 8
    if size < 24 or start < 0:
        raise ApkFormatError("APK signing block sizes do not match")
    apk.seek(start)
    if struct.unpack("<Q", apk.read(8))[0] != size:
        raise ApkFormatError("APK signing block sizes do not match")
    pairs: dict[int, bytes] = {}
    pos, end = start + 8, cd_offset - 24
    while pos < end:
        if end - pos < 12:
            raise ApkFormatError("truncated APK signing block entry")
        apk.seek(pos)
        pair_len, pair_id = struct.unpack("<QI", apk.read(12))
        next_pos = pos + 8 + pair_len
        if pair_len < 4 or next_pos > end:
            raise ApkFormatError("invalid APK signing block entry length")
        if pair_id in (SCHEME_V2, SCHEME_V3, SCHEME_V31):
            if pair_id in pairs:
                raise ApkFormatError("duplicate APK signature scheme block")
            pairs[pair_id] = apk.read(pair_len - 4)
        pos = next_pos
    return pairs


def _lp(buffer: bytes, pos: int) -> tuple[bytes, int]:
    """Length-prefixed (uint32) field at pos -> (field, next pos)."""
    if pos + 4 > len(buffer):
        raise ApkFormatError("truncated length-prefixed APK signer field")
    length = struct.unpack_from("<I", buffer, pos)[0]
    if pos + 4 + length > len(buffer):
        raise ApkFormatError("truncated length-prefixed APK signer field")
    return buffer[pos + 4:pos + 4 + length], pos + 4 + length


def signer_certificates(apk_path: str | Path) -> list[list[bytes]]:
    """DER certificate chains, one list per signer, from the newest scheme present."""
    with Path(apk_path).open("rb") as apk:
        pairs = _signing_block_pairs(apk)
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
        if not certs or not all(certs):
            raise ApkFormatError("APK signer has no certificate")
        result.append(certs)
    return result


def signer_fingerprints(apk_path: str | Path) -> list[str]:
    """SHA-256 (uppercase hex) of each signer's leaf certificate."""
    return [hashlib.sha256(chain[0]).hexdigest().upper() for chain in signer_certificates(apk_path) if chain]


if __name__ == "__main__":
    for fingerprint in signer_fingerprints(sys.argv[1]):
        print(fingerprint)
