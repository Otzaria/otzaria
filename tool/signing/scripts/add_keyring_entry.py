#!/usr/bin/env python3
"""Adds the public record of a freshly generated key to tool/signing/keys/keyring.json.

usage: add_keyring_entry.py ENTRY.json [--public-file FILE]... [--keyring FILE] [--dry-run]

ENTRY.json is the `keyring-entry.json` that new_openpgp_keys.sh / new_windows_certificate.ps1 /
new_macos_identity.sh write next to the key. `--public-file` copies a public certificate or key
(.asc/.cer/.crt.pem) into tool/signing/keys/ (never a private file: refused by name and content).
The result is validated like every other keyring load; nothing is written when it is invalid.
"""
from __future__ import annotations

import argparse
import json
import shutil
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))

from signing.common import secret_guard  # noqa: E402
from signing.common.keyring import KEYRING_PATH, validate_keyring  # noqa: E402
from signing.common.provider import SigningError  # noqa: E402

PUBLIC_SUFFIXES = (".asc", ".cer", ".crt", ".pem")
def add_entry(entry: dict, keyring: dict) -> dict:
    """The keyring with `entry` appended; an entry with an existing id is refused."""
    validate_keyring(keyring)
    if not isinstance(entry, dict):
        raise SigningError("the keyring entry must be an object")
    updated = {**keyring, "keys": list(keyring.get("keys", []))}
    if any(k.get("id") == entry.get("id") for k in updated["keys"]):
        raise SigningError(f"a key with id {entry.get('id')!r} is already in the keyring")
    updated["keys"].append(entry)
    # every change of the keyring raises its version (rollback protection: signing/common/keyring_progress.py)
    updated["keyringVersion"] = int(keyring.get("keyringVersion", 0)) + 1
    validate_keyring(updated)
    return updated


def check_public_file(path: Path) -> None:
    if path.suffix.lower() not in PUBLIC_SUFFIXES:
        raise SigningError(f"{path.name}: only public files ({', '.join(PUBLIC_SUFFIXES)}) may be copied into the repository")
    findings = secret_guard.scan_bytes(path.name, path.read_bytes())
    if findings:
        raise SigningError("refusing to copy a file with private key material: " + "; ".join(findings))


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("entry")
    parser.add_argument("--public-file", action="append", default=[])
    parser.add_argument("--keyring", default=str(KEYRING_PATH))
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args(argv)
    try:
        entry = json.loads(Path(args.entry).read_text(encoding="utf-8"))
        keyring_path = Path(args.keyring)
        keyring = json.loads(keyring_path.read_text(encoding="utf-8"))
        updated = add_entry(entry, keyring)
        files = [Path(f) for f in args.public_file]
        for file in files:
            check_public_file(file)
    except (SigningError, ValueError, OSError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    if args.dry_run:
        print(f"dry run: would add {entry['id']} ({entry['purpose']}, {entry['environment']}) and copy {len(files)} file(s)")
        return 0
    for file in files:
        shutil.copy(file, keyring_path.parent / file.name)
    keyring_path.write_text(json.dumps(updated, indent=2, ensure_ascii=False) + "\n", encoding="utf-8", newline="\n")
    print(f"added {entry['id']} to {keyring_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
