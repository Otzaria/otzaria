"""Release assets as reported by the build jobs, and what we know about each.

Every build job uploads its assets straight to the draft release with
tool/release/upload_release_assets.sh, which writes <record>/uploaded-assets.json
({name, size, sha256} per FINAL uploaded file, split parts included). This module
reads those records, so no large file is ever downloaded again.
"""
from __future__ import annotations

import json
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable

from ..common.provider import SigningError

SAFE_NAME = re.compile(r"^[A-Za-z0-9._+-]+$")
SHA256_HEX = re.compile(r"^[0-9a-f]{64}$")
RECORD_FILE = "uploaded-assets.json"

# Files that are the signature material itself: they cannot be listed in the thing they sign.
SUMS_NAME = "SHA256SUMS"
SUMS_SIGNATURE = "SHA256SUMS.asc"
ASSETS_MANIFEST = "otzaria-release-assets.json"
LEGACY_MANIFEST = "otzaria-release-manifest.json"
SIGNING_KEY_NAME = "otzaria-release-signing-key.asc"
EXCLUDED_FROM_SUMS = frozenset({SUMS_NAME, SUMS_SIGNATURE})
EXCLUDED_FROM_ASSETS_MANIFEST = frozenset({SUMS_NAME, SUMS_SIGNATURE, ASSETS_MANIFEST, ASSETS_MANIFEST + ".asc"})


@dataclass(frozen=True)
class Asset:
    name: str
    size: int
    sha256: str


def parse_record(document: object, source: str) -> list[Asset]:
    if not isinstance(document, list):
        raise SigningError(f"{source}: a record must be a JSON list")
    assets = []
    for index, entry in enumerate(document):
        if not isinstance(entry, dict):
            raise SigningError(f"{source}[{index}]: not an object")
        name, size, sha = entry.get("name"), entry.get("size"), entry.get("sha256")
        if not isinstance(name, str) or not SAFE_NAME.fullmatch(name) or name in (".", ".."):
            raise SigningError(f"{source}[{index}]: unsafe asset name {name!r}")
        if not isinstance(size, int) or isinstance(size, bool) or size < 0:
            raise SigningError(f"{source}: {name}: invalid size {size!r}")
        if not isinstance(sha, str) or not SHA256_HEX.fullmatch(sha.lower()):
            raise SigningError(f"{source}: {name}: invalid sha256")
        assets.append(Asset(name, size, sha.lower()))
    return assets


def record_files(record_dirs: Iterable[Path]) -> list[Path]:
    return [path for directory in record_dirs for path in sorted(Path(directory).rglob(RECORD_FILE))]


def read_record(path: Path) -> list[Asset]:
    try:
        return parse_record(json.loads(path.read_text(encoding="utf-8")), str(path))
    except (OSError, ValueError) as error:
        raise SigningError(f"{path}: cannot read release record ({error})") from error


def load_records(record_dirs: Iterable[Path]) -> list[Asset]:
    """All assets of every record under the given directories (recursively), de-duplicated.

    The same file may be reported twice (assemble scripts are uploaded by one job but a
    FULL package's parts may be re-reported on a re-run): identical entries merge; the
    same name with a different digest or size is an error."""
    merged: dict[str, Asset] = {}
    paths = record_files(record_dirs)
    if not paths:
        raise SigningError("no release record (uploaded-assets.json) found")
    for path in paths:
        for asset in read_record(path):
            previous = merged.get(asset.name)
            if previous and previous != asset:
                raise SigningError(
                    f"{asset.name} is reported with two different contents "
                    f"({previous.sha256[:12]} vs {asset.sha256[:12]}): refusing to sign an ambiguous release"
                )
            merged[asset.name] = asset
    return sorted(merged.values(), key=lambda a: a.name)


RECORD_PREFIX = "otzaria-release-record-"


def record_names(record_dirs: Iterable[Path]) -> set[str]:
    """Names of the build jobs that reported (the directory of each uploaded-assets.json)."""
    names: set[str] = set()
    for directory in record_dirs:
        for path in Path(directory).rglob(RECORD_FILE):
            names.add(path.parent.name)
    return names


def record_contents(record_dirs: Iterable[Path]) -> dict[str, list[str]]:
    """Job name -> names of the assets it reported. A job that reported an empty record maps to []."""
    contents: dict[str, list[str]] = {}
    for directory in record_dirs:
        for path in sorted(Path(directory).rglob(RECORD_FILE)):
            contents.setdefault(path.parent.name, []).extend(a.name for a in read_record(path))
    return contents


def arm64_required(result: str) -> bool:
    """Windows ARM64 is part of the release unless the dispatcher did not request it (`skipped`). A job that
    failed or was cancelled is never a waiver, on any track."""
    return result != "skipped"


_PART = r"(?:\.part-\d+)?"


def required_artifacts(record: str, *, windows_arm64: bool = True) -> list[tuple[str, str]]:
    """(description, full-match regex) for what a build job's record must contain; one entry per artifact.
    Only artifacts the job cannot succeed without are listed (symbols, app-file manifests and the download
    assistants of the other jobs are optional uploads). A split package is matched by its `.part-NNN` names.
    The same sets apply to an official release and to a signing-validation run: both are complete releases."""
    job = record[len(RECORD_PREFIX):] if record.startswith(RECORD_PREFIX) else record
    if job == "library":
        return [("assemble_split_asset.sh", r"assemble_split_asset\.sh"), ("assemble_split_asset.ps1", r"assemble_split_asset\.ps1")]
    if job == "windows":
        return [("the portable ZIP", r"otzaria-windows\.zip" + _PART), ("the FULL installer", r"otzaria-.+-windows-full\.exe" + _PART)]
    if job == "windows-arm64":
        return [("the portable ARM64 ZIP", r"otzaria-windows_arm64\.zip" + _PART)]
    if job == "windows-installer":
        wanted = [("the x64 installer", r"otzaria-.+-windows\.exe")]
        if windows_arm64:
            wanted.append(("the ARM64 installer", r"otzaria-.+-windows_arm64\.exe"))
        return wanted
    if job == "android":
        return [("the APK", r"otzaria-android\.apk"), ("the APK description", r"otzaria-android\.json")]
    if job == "android-full":
        return [("the FULL package", r"otzaria-android-full.*\.zip" + _PART)]
    if job == "macos":
        return [("the DMG", r"otzaria-macos\.dmg"), ("the ZIP", r"otzaria-macos\.zip" + _PART),
                ("the FULL package", r"otzaria-macos-full\.tar\.zst" + _PART)]
    match = re.fullmatch(r"linux-(deb|rpm|raw|full)-(x86_64|aarch64)", job)
    if match:
        kind, arch = match.groups()
        short = "x64" if arch == "x86_64" else "arm64"
        if kind in ("deb", "rpm"):
            return [(f"the {kind.upper()} package", r".+\." + kind)]
        if kind == "raw":
            return [("the download assistant", rf"Otzaria-Download-Assistant-linux-{short}\.tar\.gz")]
        full = "otzaria-linux-full" if short == "x64" else "otzaria-linux-full-arm64"
        return [("the FULL package", re.escape(full) + r"\.tar\.zst" + _PART)]
    return []


def required_records(*, windows_arm64: bool) -> list[str]:
    """The build jobs of an official release, as `otzaria-release-record-<target>`; one source of
    truth for the workflow's draft check and for the release gate."""
    targets = ["library", "windows", "windows-installer", "android", "android-full", "macos"]
    for kind in ("deb", "rpm", "raw", "full"):
        for arch in ("x86_64", "aarch64"):
            targets.append(f"linux-{kind}-{arch}")
    if windows_arm64:
        targets.append("windows-arm64")
    return [RECORD_PREFIX + t for t in targets]


# --- classification --------------------------------------------------------------------
def classify(name: str) -> dict[str, str]:
    """platform / architecture / kind / native signature, from the asset name alone."""
    n = name.lower()
    platform = "shared"
    for key in ("windows", "linux", "macos", "android"):
        if key in n:
            platform = key
            break
    if n.endswith((".deb", ".rpm")):
        platform = "linux"
    if n.endswith(".apk"):
        platform = "android"

    if "arm64" in n or "aarch64" in n:
        arch = "arm64"
    elif platform == "android" and n.endswith("-arm.debug"):
        arch = "arm"
    elif platform == "macos":
        arch = "universal"
    elif any(t in n for t in ("x64", "x86_64", "amd64")):
        arch = "x64"
    elif platform in ("windows", "linux"):
        arch = "x64"  # unlabeled Windows/Linux assets are the x64 builds
    else:
        arch = "any"

    native = "none"
    if platform == "windows" and n.endswith(".exe"):
        native = "authenticode"
    elif n.endswith(".rpm"):
        native = "rpm"
    elif n.endswith(".apk"):
        native = "apk-v2-v3"
    elif n.endswith(".dmg"):
        native = "codesign"
    if n.startswith("otzaria-download-assistant") or n.startswith("assemble_split_asset"):
        native = "authenticode" if n.endswith(".exe") else ("codesign" if platform == "macos" else "none")

    if n.endswith(".json") or n.endswith(".asc") or n == SUMS_NAME.lower():
        kind = "manifest" if n.endswith(".json") else "signature"
    elif "-full" in n or ".part-" in n:
        kind = "split-part" if ".part-" in n else "full-package"
    elif n.endswith((".deb", ".rpm", ".apk")) or (platform == "windows" and n.endswith(".exe")) or n.endswith(".dmg"):
        kind = "installer"
    elif n.endswith((".debug", "symbols.zip")) or "symbols" in n:
        kind = "symbols"
    elif n.startswith("otzaria-update-"):
        kind = "update-package"
    elif n.endswith((".zip", ".tar.gz", ".tar.zst")):
        kind = "archive"
    else:
        kind = "data"
    if n.startswith("otzaria-download-assistant"):
        kind = "download-assistant"
    return {"platform": platform, "architecture": arch, "kind": kind, "nativeSignature": native}
