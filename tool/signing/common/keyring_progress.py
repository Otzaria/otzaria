"""Rollback protection for keys/keyring.json: a change may only move FORWARD.

A verifier trusts this file, so the attacks that matter are the quiet ones: deleting the entry of a
compromised key (it is simply not authorized any more... or is it re-added later), turning a revoked
key back into an active one, un-revoking a signing subkey, or restoring an old copy of the file.
`check_progress(old, new)` returns the violations between two versions; CI runs it between the base of a
pull request and its head (`python -m signing.common.keyring_progress --base-ref <sha>`).

Rules:
  1. keyringVersion never decreases, and increases by at least one whenever anything else changed;
  2. a key that existed is never removed (a revoked or retired key stays in the file for good);
  3. a revoked key never becomes anything else, and keeps its revokedAt;
  4. a retired key never becomes active again (rotate by adding a new key);
  5. revokedSubkeys only grow;
  6. the fingerprint of a key id never changes (a new key gets a new id).
"""
from __future__ import annotations

import argparse
import json
import subprocess
import sys
from pathlib import Path
from typing import Any

from .keyring import KEYRING_PATH, validate_keyring
from .provider import SigningError, normalize_fingerprint


def _by_id(keyring: dict[str, Any]) -> dict[str, dict[str, Any]]:
    return {k["id"]: k for k in keyring.get("keys", [])}


def check_progress(old: dict[str, Any], new: dict[str, Any]) -> list[str]:
    problems: list[str] = []
    old_version, new_version = int(old.get("keyringVersion", 0)), int(new.get("keyringVersion", 0))
    if new_version < old_version:
        problems.append(f"keyringVersion went back from {old_version} to {new_version}")
    elif new_version == old_version and json.dumps(old, sort_keys=True) != json.dumps(new, sort_keys=True):
        problems.append(f"the keyring changed but keyringVersion is still {old_version}: increase it")
    old_keys, new_keys = _by_id(old), _by_id(new)
    for key_id, before in old_keys.items():
        after = new_keys.get(key_id)
        if after is None:
            problems.append(f"{key_id}: removed (a key, above all a revoked one, stays in the keyring)")
            continue
        if normalize_fingerprint(before["fingerprint"]) != normalize_fingerprint(after["fingerprint"]):
            problems.append(f"{key_id}: the fingerprint changed (add a new key with a new id instead)")
        if before["status"] == "revoked":
            if after["status"] != "revoked":
                problems.append(f"{key_id}: a revoked key was set back to {after['status']}")
            if after.get("revokedAt") != before.get("revokedAt"):
                problems.append(f"{key_id}: revokedAt changed")
        if before["status"] == "retired" and after["status"] == "active":
            problems.append(f"{key_id}: a retired key was made active again")
        lost = {normalize_fingerprint(str(f)) for f in before.get("revokedSubkeys", []) or []} - {
            normalize_fingerprint(str(f)) for f in after.get("revokedSubkeys", []) or []
        }
        if lost:
            problems.append(f"{key_id}: revoked subkey(s) un-revoked: {', '.join(sorted(lost))}")
    return problems


def _load_at(ref: str, path: Path, repo_root: Path) -> dict[str, Any] | None:
    relative = path.resolve().relative_to(repo_root.resolve()).as_posix()
    result = subprocess.run(["git", "-C", str(repo_root), "show", f"{ref}:{relative}"], capture_output=True)
    if result.returncode != 0:
        return None  # the file did not exist at the base: nothing to protect yet
    return json.loads(result.stdout.decode("utf-8"))


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--base-ref", required=True, help="git ref of the version to compare against (e.g. the PR base)")
    parser.add_argument("--keyring", default=str(KEYRING_PATH))
    parser.add_argument("--repo-root", default=".")
    args = parser.parse_args(argv)
    new_path = Path(args.keyring)
    try:
        new = json.loads(new_path.read_text(encoding="utf-8"))
        validate_keyring(new)
        old = _load_at(args.base_ref, new_path, Path(args.repo_root))
    except (OSError, ValueError, SigningError) as error:
        print(f"::error::{error}")
        return 1
    if old is None:
        print("keyring: no previous version at the base, nothing to compare")
        return 0
    if "keyringVersion" not in old:
        old = dict(old, keyringVersion=0)  # the first versioned file may start at 1
    problems = check_progress(old, new)
    for problem in problems:
        print(f"::error::keyring rollback protection: {problem}")
    print(f"keyring version {old['keyringVersion']} -> {new['keyringVersion']}: " + ("OK" if not problems else f"{len(problems)} violation(s)"))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
