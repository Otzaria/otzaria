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
Files above the per-file scan limit are reported as unscanned. Public keys
and certificates are fine.
"""
from __future__ import annotations

import argparse
import base64
import os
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
    """Findings for one file's content."""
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
        for blob in _BASE64_BLOB.finditer(data):
            # Only the decoded container header is needed (160 bytes).
            decoded = base64.b64decode(data[blob.start():blob.start() + 216])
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
        path = root / name
        try:
            if path.is_symlink():
                data = str(path.readlink()).encode("utf-8", "surrogateescape")
            elif not path.is_file():
                continue
            else:
                with path.open("rb") as handle:
                    # read(n) allocates n bytes up front, even for a small file.
                    read_size = min(os.fstat(handle.fileno()).st_size, MAX_SCAN_BYTES) + 1
                    data = handle.read(read_size)
                    if len(data) == read_size and read_size <= MAX_SCAN_BYTES:
                        data += handle.read(MAX_SCAN_BYTES + 1 - read_size)
        except OSError:
            continue
        if len(data) > MAX_SCAN_BYTES:
            findings.append(f"{name}: exceeds the {MAX_SCAN_BYTES // (1024 * 1024)} MiB scan limit")
            continue
        findings.extend(scan_bytes(name, data))
    return findings


def scan_history(root: Path, revision_range: str) -> list[str]:
    """Everything the commits in the range ever added, including later deletions."""
    git = ["git", "-C", str(root)]
    changes = subprocess.run(
        [*git, "log", "--format=", "--raw", "-z", "--no-abbrev", "--no-renames",
         "--no-color", "--diff-filter=AMT", "--diff-merges=first-parent", "--root",
         "--end-of-options", revision_range, "--"],
        capture_output=True, check=True,
    ).stdout.split(b"\0")
    blobs: dict[bytes, str] = {}
    forbidden_names: set[str] = set()
    for metadata, path in zip(changes[::2], changes[1::2]):
        _, mode, _, oid, _ = metadata.split()
        name = path.decode("utf-8", "surrogateescape")
        if name.lower().endswith(FORBIDDEN_SUFFIXES):
            forbidden_names.add(name)
        if mode != b"160000":  # submodules are commit IDs, not blobs
            blobs.setdefault(oid, name)

    findings = [f"{name}: key container file type is not allowed in the repository" for name in sorted(forbidden_names)]
    sizes = subprocess.run(
        [*git, "cat-file", "--batch-check=%(objectname) %(objectsize)"],
        input=b"".join(oid + b"\n" for oid in blobs), capture_output=True, check=True,
    ).stdout.splitlines()
    for line in sizes:
        oid, size = line.split()
        name = blobs[oid]
        if int(size) > MAX_SCAN_BYTES:
            findings.append(f"{name}: exceeds the {MAX_SCAN_BYTES // (1024 * 1024)} MiB scan limit")
            continue
        blob = subprocess.run([*git, "cat-file", "blob", oid.decode("ascii")], capture_output=True, check=True)
        findings.extend(scan_bytes(name, blob.stdout))
    return [f"(in {revision_range} history) {finding}" for finding in dict.fromkeys(findings)]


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
        escaped = finding.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")
        print(f"::error::{escaped}")
    if findings:
        print("Private key material must never be committed. Rotate anything that was.", file=sys.stderr)
        return 1
    print(f"secret guard: {len(names)} tracked files, no private key material")
    return 0


if __name__ == "__main__":
    sys.exit(main())
