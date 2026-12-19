"""Who actually signed an artifact, read from the artifact itself (never from the list of authorized keys).

The evidence a build job records for an APK or an RPM names the signer that was FOUND in the file. An
unreadable file, a signer outside the authorized list or no identifiable signer at all is an error here,
so no evidence is written for it.
"""
from __future__ import annotations

import re
import subprocess
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Iterable, Mapping

from ..android.apk_signer_certs import ApkFormatError, signer_fingerprints
from ..common.provider import SigningError, normalize_fingerprint


@dataclass(frozen=True)
class SignerIdentity:
    signer: str  # the authorized fingerprint the artifact's signature resolves to (APK: certificate SHA-256, RPM: primary key)
    signers: tuple[str, ...]  # every signer found, sorted
    key_ids: tuple[str, ...]  # RPM: the key ids in the package header; APK: empty
    identified_by: str


def identify_apk(path: Path, accepted: Iterable[str]) -> SignerIdentity:
    """The signing certificates of the APK's v2/v3 block. Every signer must be authorized; with several, the
    recorded signer is the smallest fingerprint (deterministic, independent of the keyring's order)."""
    try:
        found = sorted({normalize_fingerprint(f) for f in signer_fingerprints(path)})
    except ApkFormatError as error:
        raise SigningError(f"{path.name}: cannot identify the APK signer: {error}") from error
    if not found:
        raise SigningError(f"{path.name}: the APK has no identifiable signer")
    allowed = {normalize_fingerprint(f) for f in accepted}
    unknown = [f for f in found if f not in allowed]
    if unknown:
        raise SigningError(f"{path.name}: signed by {unknown[0]}, not an authorized apk key")
    return SignerIdentity(found[0], tuple(found), (), "apk-signing-block")


_KEY_ID = re.compile(r"\bkey\s*id\s+([0-9a-f]{16})\b", re.IGNORECASE)
_RPM_QUERY = "%{RSAHEADER:pgpsig}\\n%{DSAHEADER:pgpsig}\\n%{SIGPGP:pgpsig}\\n%{SIGGPG:pgpsig}\\n"


def parse_pgpsig(text: str) -> list[str]:
    """Key ids (16 hex, uppercase) in `rpm --qf '%{RSAHEADER:pgpsig}'` output; '(none)' lines give nothing."""
    return sorted({m.group(1).upper() for m in _KEY_ID.finditer(text)})


def rpm_key_ids(path: Path, run: Callable[..., "subprocess.CompletedProcess[str]"] | None = None) -> list[str]:
    try:
        result = (run or subprocess.run)(["rpm", "-qp", "--qf", _RPM_QUERY, str(path)], capture_output=True, text=True, check=False)
    except OSError as error:
        raise SigningError(f"{path.name}: cannot run rpm to read the signature: {error}") from error
    if result.returncode != 0:
        raise SigningError(f"{path.name}: rpm could not read the package header")
    return parse_pgpsig(result.stdout)


def parse_key_listing(colons: str) -> dict[str, set[str]]:
    """`gpg --show-keys --with-colons` output -> {primary fingerprint: its key ids (primary and subkeys, 16 hex)}."""
    keys: dict[str, set[str]] = {}
    primary = ""
    expecting = ""
    for line in colons.splitlines():
        fields = line.split(":")
        if fields[0] in ("pub", "sub"):
            expecting = fields[0]
        elif fields[0] == "fpr" and expecting and len(fields) > 9:
            fingerprint = fields[9].upper()
            if expecting == "pub":
                primary = fingerprint
            if primary:
                keys.setdefault(primary, set()).add(fingerprint[-16:])
            expecting = ""
    return keys


def public_key_ids(files: Iterable[Path], gpg: str = "gpg") -> dict[str, set[str]]:
    result: dict[str, set[str]] = {}
    for key_file in files:
        listing = subprocess.run([gpg, "--show-keys", "--with-colons", str(key_file)], capture_output=True, text=True, check=False)
        if listing.returncode != 0:
            raise SigningError(f"cannot read the public key {Path(key_file).name}")
        for primary, ids in parse_key_listing(listing.stdout).items():
            result.setdefault(primary, set()).update(ids)
    return result


def identify_rpm(
    path: Path,
    accepted: Iterable[str],
    key_ids: Iterable[str],
    known_keys: Mapping[str, set[str]] | None = None,
    revoked_subkeys: Iterable[str] = (),
) -> SignerIdentity:
    """Resolve the key ids found in the package to authorized primary keys: a key id is either the tail of an
    authorized primary fingerprint or one of its subkeys (from `known_keys`, the public keys). Each key id must
    resolve; the recorded signer is the smallest resolved primary."""
    ids = sorted({k.upper() for k in key_ids})
    if not ids:
        raise SigningError(f"{path.name}: the RPM carries no signature key id")
    allowed = {normalize_fingerprint(f) for f in accepted}
    revoked = {normalize_fingerprint(f)[-16:] for f in revoked_subkeys}
    resolved: set[str] = set()
    for key_id in ids:
        if key_id in revoked:
            raise SigningError(f"{path.name}: signed by a revoked signing subkey ({key_id})")
        # every primary that claims the id (an authorized primary's own tail, or a subkey in the public keys): more
        # than one is an ambiguous signer, never settled by picking the first (a key id is only 64 bits)
        claimants = {p for p in allowed if p.endswith(key_id)}
        claimants |= {normalize_fingerprint(p) for p, sub in (known_keys or {}).items() if key_id in {s.upper() for s in sub}}
        if not claimants & allowed:
            raise SigningError(f"{path.name}: signing key {key_id} does not belong to an authorized rpm key")
        if len(claimants) > 1:
            raise SigningError(f"{path.name}: signing key id {key_id} is ambiguous: it belongs to {', '.join(sorted(claimants))}")
        resolved.add(next(iter(claimants)))
    ordered = sorted(resolved)
    return SignerIdentity(ordered[0], tuple(ordered), tuple(ids), "rpm-header-pgpsig")
