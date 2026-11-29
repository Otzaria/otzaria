#!/usr/bin/env python3
"""Pins the production release key(s) from keyring.json into the app.

usage: pin_release_key.py [--keyring FILE] [--dart FILE] [--check]

Rewrites `kTrustedReleaseKeyFingerprints` in lib/update/signature/trusted_release_keys.dart so it
lists exactly the ACTIVE PRODUCTION `release-manifest` keys of keyring.json (the primary-key
fingerprints). With --check nothing is written and the exit code says whether they are in sync
(that is also what tool/signing/tests/test_pinned_key_sync.py enforces in CI).
Once a release key is pinned, clearing the last pin requires adding a valid replacement first.
"""
from __future__ import annotations

import argparse
import re
import sys
from datetime import date
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))

from signing.common.keyring import KEYRING_PATH, authorized_fingerprints, load_keyring  # noqa: E402
from signing.common.provider import SigningError  # noqa: E402

DART = Path(__file__).resolve().parents[3] / "lib" / "update" / "signature" / "trusted_release_keys.dart"
BLOCK = re.compile(r"(const List<String> kTrustedReleaseKeyFingerprints = <String>\[)(.*?)(\];)", re.S)


def render(fingerprints: set[str]) -> str:
    if not fingerprints:
        return ""
    return "\n" + "".join(f"  '{fp}',\n" for fp in sorted(fingerprints))


def sync(dart_text: str, fingerprints: set[str]) -> str:
    block = BLOCK.search(dart_text)
    if not block:
        raise SigningError("kTrustedReleaseKeyFingerprints not found in the Dart file")
    if not fingerprints and block.group(2).strip():
        raise SigningError("refusing to clear the last pinned key: add a valid production release key to the keyring first")
    for fp in fingerprints:
        if not re.fullmatch(r"[0-9A-F]{40}", fp):
            raise SigningError(f"{fp} is not a 40-hex v4 fingerprint (the app pins OpenPGP primary-key fingerprints)")
    return dart_text[:block.start(2)] + render(fingerprints) + dart_text[block.end(2):]


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--keyring", default=str(KEYRING_PATH))
    parser.add_argument("--dart", default=str(DART))
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args(argv)
    try:
        keyring = load_keyring(Path(args.keyring))
        wanted = authorized_fingerprints(keyring, "release-manifest", date.today(), ("production",))
        dart = Path(args.dart)
        current = dart.read_text(encoding="utf-8")
        updated = sync(current, wanted)
    except (SigningError, OSError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    if updated == current:
        print(f"in sync: {len(wanted)} pinned key(s)")
        return 0
    if args.check:
        print("NOT in sync: run tool/signing/scripts/pin_release_key.py", file=sys.stderr)
        return 1
    dart.write_text(updated, encoding="utf-8", newline="\n")
    print(f"pinned {len(wanted)} key(s) in {dart}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
