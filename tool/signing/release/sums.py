"""SHA256SUMS, the signed assets manifest and the attestation subject list.

All three are generated from the build jobs' records: streaming-free and O(number of
assets), never from the (multi-GB) files themselves. Output is byte-stable: sorted by
name, UTF-8, LF, one trailing newline, so the signature covers exact, reproducible bytes.
"""
from __future__ import annotations

import hashlib
import json
import re
from pathlib import Path
from typing import Iterable, Mapping

from ..common.provider import SigningError
from .assets import (
    EXCLUDED_FROM_ASSETS_MANIFEST,
    EXCLUDED_FROM_SUMS,
    SAFE_NAME,
    Asset,
    classify,
)

_SUMS_LINE = re.compile(r"^([0-9a-f]{64})  (\S+)$")


def _format_checksums(assets: Iterable[Asset]) -> str:
    return "".join(f"{a.sha256}  {a.name}\n" for a in sorted(assets, key=lambda a: a.name))


def build_sums(assets: Iterable[Asset]) -> str:
    """`sha256sum`-compatible text, covering every asset except the signature material."""
    checksums = _format_checksums(a for a in assets if a.name not in EXCLUDED_FROM_SUMS)
    if not checksums:
        raise SigningError("nothing to put in SHA256SUMS")
    return checksums


def parse_sums(text: str) -> dict[str, str]:
    result: dict[str, str] = {}
    for number, line in enumerate(text.splitlines(), 1):
        match = _SUMS_LINE.match(line)
        if not match:
            raise SigningError(f"SHA256SUMS line {number} is malformed: {line[:60]!r}")
        digest, name = match.groups()
        if not SAFE_NAME.fullmatch(name) or name in (".", ".."):
            raise SigningError(f"SHA256SUMS line {number}: unsafe file name {name!r}")
        if name in result:
            raise SigningError(f"SHA256SUMS lists {name} twice")
        result[name] = digest
    return result


def build_attest_subjects(assets: Iterable[Asset]) -> str:
<<<<<<< upstream/dev
    """Input of actions/attest `subject-checksums`: the same `digest  name` format."""
    return _format_checksums(assets)
=======
    """Input of actions/attest `subject-checksums`: the same `digest  name` format, but for EVERY
    file, SHA256SUMS and its signature included. They cannot be listed in SHA256SUMS itself, yet
    they need provenance like everything else (the release gate requires an attestation for each)."""
    lines = [f"{a.sha256}  {a.name}" for a in sorted(assets, key=lambda a: a.name)]
    if not lines:
        raise SigningError("nothing to attest")
    return "\n".join(lines) + "\n"
>>>>>>> f259ec1fc


def build_assets_manifest(
    assets: Iterable[Asset],
    *,
    repository: str,
    release_tag: str,
    source_commit: str,
    trigger_commit: str,
    workflow_run_id: str,
    workflow_ref: str,
    signing_policy: str,
    keyring_version: int | None = None,
) -> str:
    """Plan-shaped manifest of EVERY release asset (names, sizes, digests, classification).

    Separate from the legacy otzaria-release-manifest.json, which the Download Assistant
    reads and which stays as it is (it only gains a detached signature)."""
    rows = []
    for asset in sorted(assets, key=lambda a: a.name):
        if asset.name in EXCLUDED_FROM_ASSETS_MANIFEST:
            continue
        info = classify(asset.name)
        rows.append(
            {
                "name": asset.name,
                "platform": info["platform"],
                "architecture": info["architecture"],
                "kind": info["kind"],
                "size": asset.size,
                "sha256": asset.sha256,
                "nativeSignature": info["nativeSignature"],
                "signatureType": "signed-manifest",
            }
        )
    document = {
        "schemaVersion": 1,
        "project": "Otzaria",
        "publisher": "otzaria.org",
        "repository": repository,
        "releaseTag": release_tag,
        "sourceCommit": source_commit,
        "triggerCommit": trigger_commit,
        "workflowRunId": workflow_run_id,
        "workflowRef": workflow_ref,
        "signingPolicy": signing_policy,
        "assets": rows,
    }
    if keyring_version is not None:
        # The verifiers' rollback protection: a manifest signed under an older keyring is refused.
        document["keyringVersion"] = keyring_version
    return json.dumps(document, indent=2, ensure_ascii=False, sort_keys=True) + "\n"


def sha256_file(path: str | Path) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def compare_with_github(assets: Iterable[Asset], github_assets: list[Mapping[str, object]]) -> list[str]:
    """Problems between the records and what GitHub says is in the draft release.

    GitHub computes `digest` itself when an upload finishes, so it is an independent
    witness of the bytes that were really uploaded."""
    expected = {a.name: a for a in assets}
    actual = {str(a["name"]): a for a in github_assets}
    problems = []
    for name, asset in expected.items():
        remote = actual.get(name)
        if remote is None:
            problems.append(f"{name} is listed in the records but is not in the release")
            continue
        if remote.get("state") != "uploaded":
            problems.append(f"{name} is not fully uploaded (state {remote.get('state')})")
        if remote.get("size") != asset.size:
            problems.append(f"{name}: size {remote.get('size')} in the release, {asset.size} in the record")
        digest = remote.get("digest")
        if digest != f"sha256:{asset.sha256}":
            problems.append(f"{name}: GitHub digest {digest} does not match the record sha256:{asset.sha256}")
    for name in actual:
        if name not in expected:
            problems.append(f"{name} is in the release but in no record: it would go out unsigned")
    return problems


def check_files_against_sums(sums: Mapping[str, str], directory: Path, only: Iterable[str] | None = None) -> list[str]:
    """Hash local files and compare with SHA256SUMS (the user-side check)."""
    problems = []
    names = list(only) if only is not None else sorted(sums)
    for name in names:
        if name not in sums:
            problems.append(f"{name} is not listed in SHA256SUMS")
            continue
        path = directory / name
        if not path.is_file():
            if only is not None:
                problems.append(f"{name} not found next to SHA256SUMS")
            continue
        if sha256_file(path) != sums[name]:
            problems.append(f"{name}: SHA-256 does not match SHA256SUMS")
    return problems
