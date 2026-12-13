"""Key lifecycle: which public keys/certificates are currently authorized.

keyring.json is the single list verifiers trust. A key is authorized only while
it is `active`, inside its validity window and of the requested environment;
`retired` keys still verify old releases when asked, `revoked` ones never do.
Rotation = add the new key as `active`, later mark the old one `retired` and set
its `replacedBy`; compromise = mark `revoked` (with `revokedAt`); a compromised OpenPGP SIGNING SUBKEY of
a key that stays in use is listed in `revokedSubkeys` (a stale copy of the public key that predates the
revocation then still cannot be used to accept a signature of that subkey).

`keyringVersion` increases with EVERY change of this file. Verifiers remember the highest version they
have seen, and keyring_progress.py (CI) refuses a change that lowers it, drops a revoked key or
re-activates one: removing or reverting a revocation is the rollback attack this prevents.
"""
from __future__ import annotations

import json
from datetime import date
from pathlib import Path
from typing import Any, Iterable

from .provider import SigningError, normalize_fingerprint

KEYRING_PATH = Path(__file__).resolve().parent.parent / "keys" / "keyring.json"
PURPOSES = ("windows", "macos", "release-manifest", "linux-rpm", "android")
STATUSES = ("active", "retired", "revoked")
ENVIRONMENTS = ("production", "test")
# Accepted fingerprint lengths in hex characters: SHA-1 / OpenPGP v4, SHA-256, OpenPGP v6.
FINGERPRINT_LENGTHS = (40, 64)


def _date(value: Any, field: str, problems: list[str], key_id: str) -> date | None:
    try:
        parsed = date.fromisoformat(value)
        if parsed.isoformat() == value:
            return parsed
    except (TypeError, ValueError):
        pass
    problems.append(f"{key_id}: {field} must be YYYY-MM-DD, got {value!r}")
    return None


def validate_keyring(keyring: Any) -> None:
    problems: list[str] = []
    if not isinstance(keyring, dict) or type(keyring.get("schemaVersion")) is not int or keyring["schemaVersion"] != 1:
        raise SigningError("invalid keyring: schemaVersion must be 1")
    keys = keyring.get("keys")
    if not isinstance(keys, list):
        raise SigningError("invalid keyring: keys must be a list")
    version = keyring.get("keyringVersion")
    if version is None or isinstance(version, bool) or not isinstance(version, int) or version < 1:
        problems.append("keyringVersion must be a positive integer that grows with every change")
    if "updatedAt" in keyring:
        _date(keyring.get("updatedAt"), "updatedAt", problems, "keyring")
    seen_ids: set[str] = set()
    seen_fingerprints: set[tuple[str, str]] = set()
    for index, key in enumerate(keys):
        if not isinstance(key, dict):
            problems.append(f"entry {index} is not an object")
            continue
        key_id = key.get("id")
        if not isinstance(key_id, str) or not key_id.strip():
            problems.append(f"entry {index}: id must be a non-empty string")
            key_id = f"entry {index}"
        elif key_id in seen_ids:
            problems.append(f"{key_id}: duplicate id")
        else:
            seen_ids.add(key_id)
        if key.get("purpose") not in PURPOSES:
            problems.append(f"{key_id}: purpose must be one of {PURPOSES}")
        if key.get("status") not in STATUSES:
            problems.append(f"{key_id}: status must be one of {STATUSES}")
        if key.get("environment") not in ENVIRONMENTS:
            problems.append(f"{key_id}: environment must be one of {ENVIRONMENTS}")
        try:
            fingerprint = key.get("fingerprint")
            if not isinstance(fingerprint, str):
                raise SigningError("fingerprint must be a hex string")
            fingerprint = normalize_fingerprint(fingerprint)
            if len(fingerprint) not in FINGERPRINT_LENGTHS:
                problems.append(f"{key_id}: fingerprint must be {FINGERPRINT_LENGTHS} hex characters")
            pair = (str(key.get("purpose")), fingerprint)
            if pair in seen_fingerprints:
                problems.append(f"{key_id}: fingerprint listed twice for {pair[0]}")
            seen_fingerprints.add(pair)
        except SigningError as error:
            problems.append(f"{key_id}: {error}")
        not_before = _date(key.get("notBefore"), "notBefore", problems, key_id) if "notBefore" in key else None
        not_after = _date(key.get("notAfter"), "notAfter", problems, key_id)
        if not_before and not_after and not_after <= not_before:
            problems.append(f"{key_id}: notAfter must be after notBefore")
        if key.get("status") == "active" and key.get("environment") == "production" and not_after is None:
            problems.append(f"{key_id}: an active production key needs notAfter")
        artifacts = key.get("artifacts")
        if artifacts is not None and (
            key.get("purpose") != "android" or not isinstance(artifacts, list) or not artifacts
            or any(a not in ("apk", "aab-upload", "play-app-signing") for a in artifacts)
        ):
            problems.append(f"{key_id}: artifacts is for android entries only: a non-empty list of apk, aab-upload, play-app-signing")
        if key.get("status") == "revoked":
            if "revokedAt" not in key:
                problems.append(f"{key_id}: a revoked key needs revokedAt (YYYY-MM-DD)")
            else:
                _date(key.get("revokedAt"), "revokedAt", problems, key_id)
        elif "revokedAt" in key:
            problems.append(f"{key_id}: revokedAt is only valid on a revoked key")
        for subkey in key.get("revokedSubkeys", []) or []:
            try:
                if len(normalize_fingerprint(str(subkey))) not in FINGERPRINT_LENGTHS:
                    problems.append(f"{key_id}: revoked subkey fingerprint has the wrong length")
            except SigningError as error:
                problems.append(f"{key_id}: revokedSubkeys: {error}")
    for key in keys:
        if isinstance(key, dict) and "replacedBy" in key:
            replacement = key["replacedBy"]
            if not isinstance(replacement, str) or replacement not in seen_ids or replacement == key.get("id"):
                problems.append(f"{key.get('id')}: replacedBy must name a different key in the keyring")
    if problems:
        raise SigningError("invalid keyring:\n  - " + "\n  - ".join(problems))


def keyring_version(keyring: dict[str, Any]) -> int:
    return int(keyring["keyringVersion"])


def revoked_subkeys(keyring: dict[str, Any], purpose: str) -> set[str]:
    """Signing-subkey fingerprints that must never be accepted for `purpose`, whatever the public
    key bundle in front of a verifier says (a copy older than the revocation does not know it)."""
    result: set[str] = set()
    for key in keyring.get("keys", []):
        if key["purpose"] == purpose:
            result |= {normalize_fingerprint(str(f)) for f in key.get("revokedSubkeys", []) or []}
    return result


def load_keyring(path: Path = KEYRING_PATH) -> dict[str, Any]:
    try:
        keyring = json.loads(Path(path).read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        raise SigningError(f"cannot read keyring {path}: {error}") from error
    validate_keyring(keyring)
    return keyring


def authorized_fingerprints(
    keyring: dict[str, Any],
    purpose: str,
    today: date,
    environments: Iterable[str] = ("production",),
    include_retired: bool = False,
) -> set[str]:
    """Fingerprints a verifier may accept for `purpose` on `today`."""
    statuses = {"active", "retired"} if include_retired else {"active"}
    accepted_environments = set(environments)
    result: set[str] = set()
    for key in keyring.get("keys", []):
        if key["purpose"] != purpose or key["status"] not in statuses:
            continue
        if key["environment"] not in accepted_environments:
            continue
        not_before = date.fromisoformat(key["notBefore"]) if key.get("notBefore") else None
        not_after = date.fromisoformat(key["notAfter"]) if key.get("notAfter") else None
        if not_before and today < not_before:
            continue
        if not_after and today > not_after and key["status"] == "active":
            continue
        result.add(normalize_fingerprint(key["fingerprint"]))
    return result
