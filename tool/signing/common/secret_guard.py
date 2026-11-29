#!/usr/bin/env python3
"""Fails when a private key or a key container is tracked in git.

usage: secret_guard.py [--root DIR] [--list-from-stdin]
Scans `git ls-files` (or file names read from stdin). Public keys, certificates
(.cer/.crt) and the allowlisted third-party paths are fine.
"""
from __future__ import annotations

import argparse
import subprocess
import sys
from pathlib import Path

# Built from pieces so that this file does not match its own patterns.
_BEGIN = "-----" + "BEGIN "
PRIVATE_KEY_MARKERS = (
    _BEGIN + "PRIVATE KEY-----",
    _BEGIN + "RSA PRIVATE KEY-----",
    _BEGIN + "EC PRIVATE KEY-----",
    _BEGIN + "ENCRYPTED PRIVATE KEY-----",
    _BEGIN + "OPENSSH PRIVATE KEY-----",
    _BEGIN + "PGP PRIVATE KEY BLOCK-----",
)
FORBIDDEN_SUFFIXES = (".pfx", ".p12", ".jks", ".keystore", ".gpg", ".kdbx")
# Third-party public material that is legitimately tracked.
ALLOWED_PATHS = ("assets/ca/",)
MAX_SCAN_BYTES = 2 * 1024 * 1024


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
        if name.lower().endswith(FORBIDDEN_SUFFIXES):
            findings.append(f"{name}: key container file type is not allowed in the repository")
            continue
        try:
            if not path.is_file() or path.stat().st_size > MAX_SCAN_BYTES:
                continue
            text = path.read_bytes().decode("utf-8", "ignore")
        except OSError:
            continue
        for marker in PRIVATE_KEY_MARKERS:
            if marker in text:
                findings.append(f"{name}: contains a private key block ({marker})")
                break
    return findings


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", default=".")
    parser.add_argument("--list-from-stdin", action="store_true")
    args = parser.parse_args(argv)
    root = Path(args.root).resolve()
    names = [line.strip() for line in sys.stdin] if args.list_from_stdin else tracked_files(root)
    names = [n for n in names if n]
    findings = scan(root, names)
    for finding in findings:
        print(f"::error::{finding}")
    if findings:
        print("Private key material must never be committed. Rotate anything that was.", file=sys.stderr)
        return 1
    print(f"secret guard: {len(names)} tracked files, no private key material")
    return 0


if __name__ == "__main__":
    sys.exit(main())
