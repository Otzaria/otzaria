#!/usr/bin/env python3
"""Fails when private key material is tracked in git or added by a pull request.

usage: secret_guard.py [--root DIR] [--list-from-stdin] [--history BASE..HEAD]

Detection does not rely on file names alone:
  * PEM / OpenSSH / PGP private key blocks, also when base64-encoded (config
    values and "secrets in a JSON" are commonly stored that way);
  * binary key containers by content: PKCS#12/PFX, Java keystores (JKS/JCEKS),
    whatever the file is called;
  * long base64 blobs that decode to a PKCS#12/PFX;
  * GitHub access tokens;
  * key container file names (.pfx .p12 .jks .keystore ...), even when empty.
--history scans everything the commits in BASE..HEAD ever added, so a key that
was committed and deleted again in the same pull request is still caught.
Public keys, certificates and the allowlisted third-party paths are fine.
"""
from __future__ import annotations

import argparse
import base64
import re
import subprocess
import sys
from pathlib import Path

# Built from pieces so that this file does not match its own patterns.
_BEGIN = "-----" + "BEGIN "
_KINDS = (
    "PRIVATE KEY",
    "RSA PRIVATE KEY",
    "EC PRIVATE KEY",
    "DSA PRIVATE KEY",
    "ENCRYPTED PRIVATE KEY",
    "OPENSSH PRIVATE KEY",
    "PGP PRIVATE KEY BLOCK",
)
PRIVATE_KEY_MARKERS = tuple(_BEGIN + kind + "-----" for kind in _KINDS)
FORBIDDEN_SUFFIXES = (".pfx", ".p12", ".jks", ".keystore", ".gpg", ".kdbx", ".key.pem")
# Third-party public material that is legitimately tracked.
ALLOWED_PATHS = ("assets/ca/",)
MAX_SCAN_BYTES = 64 * 1024 * 1024

JKS_MAGIC = (b"\xfe\xed\xfe\xed", b"\xce\xce\xce\xce")  # JKS, JCEKS
# PKCS#12: SEQUENCE { INTEGER 3, ... } and the PKCS#7 `data` OID in the header.
_PKCS7_DATA_OID = bytes.fromhex("2a864886f70d010701")
_BASE64_BLOB = re.compile(rb"[A-Za-z0-9+/]{1000,}={0,2}")
_TOKEN = re.compile(rb"\b(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{50,})\b")


def _b64_needles(marker: str) -> list[bytes]:
    """The base64 text a marker produces at each of the three byte alignments."""
    needles = []
    raw = marker.encode()
    for shift in range(3):
        encoded = base64.b64encode(b"x" * shift + raw)
        # Drop the characters that mix in the padding bytes at either end.
        needles.append(encoded[4:-4])
    return needles


_B64_MARKERS = {
    marker: _b64_needles(marker) for marker in PRIVATE_KEY_MARKERS
}


def looks_like_pkcs12(data: bytes) -> bool:
    head = data[:96]
    return head[:1] == b"\x30" and b"\x02\x01\x03" in head[:12] and _PKCS7_DATA_OID in data[:160]


def scan_bytes(name: str, data: bytes) -> list[str]:
    """Findings for one file's (or one added hunk's) content."""
    findings: list[str] = []
    if name.lower().endswith(FORBIDDEN_SUFFIXES):
        findings.append(f"{name}: key container file type is not allowed in the repository")
    for marker in PRIVATE_KEY_MARKERS:
        if marker.encode() in data:
            findings.append(f"{name}: contains a private key block ({marker})")
            break
    else:
        for marker, needles in _B64_MARKERS.items():
            if any(n in data for n in needles):
                findings.append(f"{name}: contains a base64-encoded private key block ({marker})")
                break
    if data[:4] in JKS_MAGIC:
        findings.append(f"{name}: is a Java keystore (by content)")
    elif looks_like_pkcs12(data):
        findings.append(f"{name}: is a PKCS#12/PFX container (by content)")
    else:
        for blob in _BASE64_BLOB.findall(data):
            try:
                decoded = base64.b64decode(blob + b"=" * (-len(blob) % 4), validate=False)
            except ValueError:
                continue
            if looks_like_pkcs12(decoded) or decoded[:4] in JKS_MAGIC:
                findings.append(f"{name}: contains a base64-encoded key container")
                break
    if _TOKEN.search(data):
        findings.append(f"{name}: contains what looks like a GitHub access token")
    return findings


def tracked_files(root: Path) -> list[str]:
    out = subprocess.run(
        ["git", "-C", str(root), "ls-files", "-z"], capture_output=True, check=True
    ).stdout
    return [p for p in out.decode("utf-8", "surrogateescape").split("\0") if p]


def scan(root: Path, names: list[str]) -> list[str]:
    findings: list[str] = []
    for name in names:
        if name.startswith(ALLOWED_PATHS):
            continue
        path = root / name
        try:
            if not path.is_file():
                continue
            data = path.read_bytes() if path.stat().st_size <= MAX_SCAN_BYTES else b""
        except OSError:
            continue
        findings.extend(scan_bytes(name, data))
    return findings


def scan_history(root: Path, revision_range: str) -> list[str]:
    """Everything the commits in the range ever added, including later deletions."""
    names = subprocess.run(
        ["git", "-C", str(root), "log", "--format=", "--name-only", "--diff-filter=AMR", "-z", revision_range],
        capture_output=True, check=True,
    ).stdout.decode("utf-8", "surrogateescape").split("\0")
    findings = [
        f"{n} (in {revision_range} history): key container file type"
        for n in set(names)
        if n and n.lower().endswith(FORBIDDEN_SUFFIXES) and not n.startswith(ALLOWED_PATHS)
    ]
    patch = subprocess.run(
        ["git", "-C", str(root), "log", "-p", "--format=commit %H", "--no-color", "--binary", revision_range],
        capture_output=True, check=True,
    ).stdout
    # Only added lines count; --binary patches are base64 and still carry the needles.
    added = b"\n".join(line[1:] for line in patch.split(b"\n") if line.startswith(b"+") and not line.startswith(b"+++"))
    findings.extend(f"(in {revision_range} history) {f}" for f in scan_bytes("added content", added))
    return findings


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", default=".")
    parser.add_argument("--list-from-stdin", action="store_true")
    parser.add_argument("--history", metavar="BASE..HEAD")
    args = parser.parse_args(argv)
    root = Path(args.root).resolve()
    names = [line.strip() for line in sys.stdin] if args.list_from_stdin else tracked_files(root)
    names = [n for n in names if n]
    findings = scan(root, names)
    if args.history:
        findings += scan_history(root, args.history)
    for finding in findings:
        print(f"::error::{finding}")
    if findings:
        print("Private key material must never be committed. Rotate anything that was.", file=sys.stderr)
        return 1
    print(f"secret guard: {len(names)} tracked files, no private key material")
    return 0


if __name__ == "__main__":
    sys.exit(main())
