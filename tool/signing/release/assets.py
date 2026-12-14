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


def record_assets(record_dirs: Iterable[Path]) -> dict[str, list[Asset]]:
    """Job name -> the assets it reported (name, size, sha256), for the checks that compare sizes and hashes."""
    assets: dict[str, list[Asset]] = {}
    for directory in record_dirs:
        for path in sorted(Path(directory).rglob(RECORD_FILE)):
            assets.setdefault(path.parent.name, []).extend(read_record(path))
    return assets


def arm64_required(result: str, *, requested: bool | None = None, full_distribution: bool = False) -> bool:
    """Is Windows ARM64 part of this release? Only a job that was not requested (`skipped`, and the dispatcher did not
    ask for it) may be left out, and never in a full distribution. A job that failed or was cancelled is never a
    waiver, and neither is one that was requested but skipped (a condition or a failed dependency)."""
    if full_distribution:
        return True
    if result == "skipped":
        return requested is True
    return True


# --- the artifact contract: exactly what each build job must report --------------------------------------
# Derived from .github/workflows/build-and-announce.yml (each job's `Upload release assets` step) and from
# tool/release/upload_release_assets.sh / split_oversized_assets.sh (what is split, and into which names).
REQUIRED, OPTIONAL, NOT_REQUIRED = "required", "optional", "not-required"
NEVER, ALLOWED, ALWAYS = "never", "allowed", "always"  # may the file be published in `.part-NNN` pieces?
_PART_SUFFIX = r"\.part-\d+"
_MANIFEST_SUFFIX = r"\.manifest\.json"
VERSION = r"(?P<ver>\d+(?:\.\d+)*)"


@dataclass(frozen=True)
class Expected:
    """One artifact (by the name of the WHOLE file) a job reports.

    level: required (the job fails the release without it), optional (a helper or symbols file the workflow
    uploads best-effort; checked when present), not-required (belongs to a platform that is not part of this
    release: its presence is an inconsistency).
    split: never (a `.part-NNN` of it is an error), allowed (whole, or parts + manifest above the split
    threshold), always (only parts + manifest are ever uploaded)."""

    what: str
    pattern: str
    level: str = REQUIRED
    split: str = NEVER
    volumes: bool = False  # Android FULL: standalone `-partN.zip` volumes, no manifest

    def role(self, name: str) -> str | None:
        if re.fullmatch(self.pattern, name):
            return "whole"
        if re.fullmatch(self.pattern + _PART_SUFFIX, name):
            return "part"
        if re.fullmatch(self.pattern + _MANIFEST_SUFFIX, name):
            return "manifest"
        return None

    def required_pattern(self) -> str:
        if self.split == ALWAYS:
            return self.pattern + _PART_SUFFIX
        if self.split == ALLOWED:
            return self.pattern + "(?:" + _PART_SUFFIX + ")?"
        return self.pattern


def allows_deferred_library_index(manifest: object) -> bool:
    """Only a verified manifest with a supported installer capability can omit an unlisted index."""
    if not isinstance(manifest, dict) or type(manifest.get("schemaVersion")) is not int or manifest["schemaVersion"] != 1:
        return False
    components = manifest.get("components")
    if not isinstance(components, list) or not all(isinstance(c, dict) and isinstance(c.get("id"), str) for c in components):
        return False
    by_id = {c["id"]: c for c in components}
    if len(by_id) != len(components) or any(c.get("id") == "library-index" or c.get("type") == "library-index" for c in components):
        return False
    for component in components:
        entries = component.get("assets")
        if not isinstance(entries, list) or not all(isinstance(a, dict) and isinstance(a.get("name"), str) for a in entries):
            return False
        if any("-library-index.tar.zst" in a["name"] for a in entries):
            return False
    capabilities = manifest.get("installerCapabilities")
    deferred = capabilities.get("deferredLibraryIndex") if isinstance(capabilities, dict) else None
    if not isinstance(deferred, dict) or type(deferred.get("schemaVersion")) is not int or deferred["schemaVersion"] != 1:
        return False
    installers = deferred.get("installers")
    if (not isinstance(installers, list) or not installers
            or any(not isinstance(i, str) or i not in {"otzaria-windows-x64", "otzaria-windows-arm64"} for i in installers)
            or len(set(installers)) != len(installers)):
        return False
    library = by_id.get("library-full", {})
    installed_by = library.get("installedBy")
    return (library.get("type") == "library" and isinstance(installed_by, list)
            and all(i in installed_by and by_id.get(i, {}).get("type") == "application" for i in installers))


def contract(record: str, *, windows_arm64: bool = True, deferred_library_index: bool = False) -> list[Expected]:
    """The artifacts a build job's record must (or may) hold; [] for a name that is no official build job."""
    job = record[len(RECORD_PREFIX):] if record.startswith(RECORD_PREFIX) else record
    E = Expected
    if job == "library":
        return [E("the library archive", rf"otzaria-{VERSION}-library\.tar\.zst", REQUIRED, ALWAYS),
                E("the library index archive", rf"otzaria-{VERSION}-library-index\.tar\.zst", OPTIONAL if deferred_library_index else REQUIRED, ALWAYS),
                E("assemble_split_asset.sh", r"assemble_split_asset\.sh"), E("assemble_split_asset.ps1", r"assemble_split_asset\.ps1")]
    if job == "windows":
        return [E("the portable ZIP", r"otzaria-windows\.zip"),
                E("the FULL installer", rf"otzaria-{VERSION}-windows-full\.exe", REQUIRED, ALLOWED),
                E("the Windows download assistant", r"Otzaria-Download-Assistant-windows\.exe", OPTIONAL),
                E("the Dart symbols", r"otzaria-dart-symbols-windows-x64\.debug", OPTIONAL),
                E("the native symbols", r"otzaria-native-symbols-x64\.zip", OPTIONAL),
                E("the application file manifest", r"otzaria-app-files-windows-x64\.json", OPTIONAL)]
    if job == "windows-arm64":
        return [E("the portable ARM64 ZIP", r"otzaria-windows_arm64\.zip"),
                # built last, and the workflow does not let its failure stop the release
                E("the ARM64 FULL installer", rf"otzaria-{VERSION}-windows_arm64-full\.exe", OPTIONAL, ALLOWED),
                E("the Dart symbols", r"otzaria-dart-symbols-windows-arm64\.debug", OPTIONAL),
                E("the native symbols", r"otzaria-native-symbols-arm64\.zip", OPTIONAL),
                E("the application file manifest", r"otzaria-app-files-windows-arm64\.json", OPTIONAL)]
    if job == "windows-installer":
        return [E("the x64 installer", rf"otzaria-{VERSION}-windows\.exe"),
                E("the ARM64 installer", rf"otzaria-{VERSION}-windows_arm64\.exe", REQUIRED if windows_arm64 else NOT_REQUIRED)]
    if job == "android":
        return [E("the APK", r"otzaria-android\.apk"), E("the APK description", r"otzaria-android\.json"),
                E("the Dart symbols", r"otzaria-dart-symbols-android-.+\.debug", OPTIONAL)]
    if job == "android-full":
        return [E("the FULL package", r"otzaria-android-full(?:-part\d+)?\.zip", REQUIRED, NEVER, volumes=True)]
    if job == "macos":
        return [E("the DMG", r"otzaria-macos\.dmg"), E("the ZIP", r"otzaria-macos\.zip"),
                E("the FULL package", r"otzaria-macos-full\.tar\.zst", REQUIRED, ALLOWED),
                E("the macOS download assistant", r"Otzaria-Download-Assistant-macos\.zip", OPTIONAL),
                E("the application file manifest", r"otzaria-app-files-macos-universal\.json", OPTIONAL)]
    match = re.fullmatch(r"linux-(deb|rpm|raw|full)-(x86_64|aarch64)", job)
    if match:
        kind, arch = match.groups()
        short = "x64" if arch == "x86_64" else "arm64"
        if kind == "deb":
            return [E("the DEB package", r"otzaria-.+-linux\.deb" if short == "x64" else r"otzaria-.+-linux-arm64\.deb")]
        if kind == "rpm":
            return [E("the RPM package", rf"otzaria-.+\.{arch}\.rpm")]
        if kind == "raw":
            return [E("the download assistant", rf"Otzaria-Download-Assistant-linux-{short}\.tar\.gz"),
                    E("the portable ZIP", r"otzaria-linux-raw\.zip" if short == "x64" else r"otzaria-linux-raw-arm64\.zip", OPTIONAL)]
        full = "otzaria-linux-full" if short == "x64" else "otzaria-linux-full-arm64"
        return [E("the FULL package", re.escape(full) + r"\.tar\.zst", REQUIRED, ALLOWED),
                E("the application file manifest", rf"otzaria-app-files-linux-{short}\.json", OPTIONAL)]
    match = re.fullmatch(r"update-packages-(windows|linux|macos)", job)
    if match:
        # differential packages exist only against an earlier release that has a manifest: never required by name
        platform = match.group(1)
        arches = {"windows": ("x64", "arm64"), "linux": ("x64", "arm64"), "macos": ("universal",)}[platform]
        return [E(f"the {arch} update packages", rf"otzaria-update-{platform}-{arch}-.+-to-.+?(?:-files)?\.zip",
                  NOT_REQUIRED if (platform == "windows" and arch == "arm64" and not windows_arm64) else OPTIONAL)
                for arch in arches]
    return []


def required_artifacts(record: str, *, windows_arm64: bool = True, deferred_library_index: bool = False) -> list[tuple[str, str]]:
    """(description, full-match regex) for what a build job's record must contain; one entry per REQUIRED artifact.
    Optional uploads (symbols, app-file manifests, helper download assistants of the other jobs) are not listed.
    A split package is matched by its `.part-NNN` names, and only where the workflow really splits it.
    The same sets apply to an official release and to a signing-validation run: both are complete releases."""
    return [(e.what, e.required_pattern()) for e in contract(
        record, windows_arm64=windows_arm64, deferred_library_index=deferred_library_index) if e.level == REQUIRED]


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
