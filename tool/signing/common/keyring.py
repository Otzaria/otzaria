"""Key lifecycle: which public keys/certificates are currently authorized.

keyring.json is the single list verifiers trust. A key is authorized only while
it is `active`, inside its validity window and of the requested environment;
`retired` keys still verify old releases when asked, `revoked` ones never do.
Rotation = add the new key as `active`, later mark the old one `retired` and set
its `replacedBy`; compromise = mark `revoked`.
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
    for key in keys:
        if isinstance(key, dict) and "replacedBy" in key:
            replacement = key["replacedBy"]
            if not isinstance(replacement, str) or replacement not in seen_ids or replacement == key.get("id"):
                problems.append(f"{key.get('id')}: replacedBy must name a different key in the keyring")
    if problems:
        raise SigningError("invalid keyring:\n  - " + "\n  - ".join(problems))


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
