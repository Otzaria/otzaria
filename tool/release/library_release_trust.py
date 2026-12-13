"""Validate the published application before library reconciliation uses it."""
import json
import re
import subprocess
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from signing.cli import authorized
from signing.common.keyring import load_keyring, revoked_subkeys
from signing.release import assets, sums
from signing.release.cli import verify_release_folder

APP = "Otzaria/otzaria"
# Across the 400 published releases at signing activation, these are the largest ID
# and latest publication time (0.9.98.3+809). Drafts do not inherit this exception.
LAST_LEGACY_ID = 431929287
LAST_LEGACY_PUBLICATION = datetime(2026, 11, 2, 21, 54, 17, tzinfo=timezone.utc)
METADATA = {assets.ASSETS_MANIFEST, assets.LEGACY_MANIFEST, assets.SUMS_NAME}
SIGNATURE_FILES = {f"{name}.asc" for name in METADATA} | {assets.SIGNING_KEY_NAME}
SIGNED_FILES = METADATA | SIGNATURE_FILES


def release_is_signed(release):
    names = {row["name"] for row in release["assets"]}
    if SIGNED_FILES <= names:
        return True
    if names & (SIGNED_FILES - {assets.LEGACY_MANIFEST}):
        raise ValueError("incompletely signed release")
    published = release.get("published_at", "")
    if isinstance(published, str) and re.fullmatch(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z", published):
        published_at = datetime.strptime(published, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
        if (type(release.get("id")) is int and 0 < release["id"] <= LAST_LEGACY_ID
                and published_at <= LAST_LEGACY_PUBLICATION and release.get("draft") is False):
            return False
    raise ValueError("new or unidentified release is missing its signing metadata")


def verified_manifest(release, sha):
    uploaded = {row["name"] for row in release["assets"] if row.get("state") == "uploaded"}
    missing = SIGNED_FILES - uploaded
    if missing:
        raise ValueError("release metadata is missing or incomplete: " + ", ".join(sorted(missing)))
    # The release public key is untrusted input. verify_release_folder checks the
    # signing key against dev's production pins and denies revoked subkeys.
    with tempfile.TemporaryDirectory() as temporary:
        directory = Path(temporary)
        command = ["gh", "release", "download", release["tag_name"], "--repo", APP, "--dir", str(directory)]
        for name in sorted(SIGNED_FILES):
            command.extend(["--pattern", name])
        subprocess.run(command, check=True, timeout=120)
        return read_verified_manifest(directory, release, sha)


def read_verified_manifest(directory, release, sha):
    problems = verify_release_folder(directory, authorized("release-manifest", env={"SIGNING_ENVIRONMENT": "production"}),
                                     revoked_subkeys=revoked_subkeys(load_keyring(), "release-manifest"))
    if problems:
        raise ValueError("cannot authenticate release metadata: " + "; ".join(problems))
    signed = json.loads((directory / assets.ASSETS_MANIFEST).read_bytes())
    if (signed.get("repository") != APP or signed.get("releaseTag") != release["tag_name"]
            or signed.get("sourceCommit") != sha):
        raise ValueError("signed metadata differs from the published repository, tag or commit")
    expected = sums.parse_sums((directory / assets.SUMS_NAME).read_text(encoding="utf-8"))
    current = {row["name"]: (row.get("digest") or "").removeprefix("sha256:") for row in release["assets"]
               if row["name"] not in assets.EXCLUDED_FROM_SUMS}
    if current != expected:
        raise ValueError("published release assets differ from signed checksums")
    manifest = json.loads((directory / assets.LEGACY_MANIFEST).read_bytes())
    if manifest.get("releaseTag") != release["tag_name"]:
        raise ValueError("signed assistant metadata belongs to another release")
    return manifest
