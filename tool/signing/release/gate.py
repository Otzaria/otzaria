"""The Release Verification Gate: every check that must pass before a draft is published.

Each check is a pure function that returns a list of Findings, so the policy is testable
without GitHub. Severity:

  block  stops the release in `enforce` mode; in `report` mode it is printed as a warning (the
         staged roll-out: run the gate in report mode on the first official release, read its
         output, then switch policy.json to `enforce` -- docs/security/release-verification.md);
  hard   stops the release in EVERY mode (use of production signing from an unauthorised ref,
         a test key in an official run): `report` never loosens who may sign;
  warn   never stops.
"""
from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
import tempfile
from dataclasses import dataclass
from datetime import date
from pathlib import Path
from typing import Callable, Iterable, Mapping, Sequence

from ..common.key_expiry import evaluate
from ..common.provider import SigningError
from .assets import (
    ALWAYS,
    ASSETS_MANIFEST,
    EXCLUDED_FROM_SUMS,
    LEGACY_MANIFEST,
    NEVER,
    NOT_REQUIRED,
    RECORD_FILE,
    RECORD_PREFIX,
    SIGNING_KEY_NAME,
    SUMS_NAME,
    SUMS_SIGNATURE,
    Asset,
    classify,
    contract,
    read_record,
)
from .sums import parse_sums, sha256_file

WORKFLOW_PATH = ".github/workflows/build-and-announce.yml"
PROVENANCE_TYPE = "https://slsa.dev/provenance/v1"
OIDC_ISSUER = "https://token.actions.githubusercontent.com"
VERIFY_DOC = "VERIFY.md"
# Files that must be in every official signed release (names of the signature material). The
# existing release manifest is a MANDATORY signed artifact: the download assistants read it.
SIGNATURE_FILES = (
    SUMS_NAME,
    SUMS_SIGNATURE,
    SIGNING_KEY_NAME,
    ASSETS_MANIFEST,
    ASSETS_MANIFEST + ".asc",
    LEGACY_MANIFEST,
    LEGACY_MANIFEST + ".asc",
    VERIFY_DOC,
)
EVIDENCE_FILE = "signature-evidence.json"
# What identifies a release besides its assets; pinned by the gate in verified-assets.json and compared again by `recheck`.
RELEASE_PIN_FIELDS = ("id", "tag_name", "target_commitish")


@dataclass(frozen=True)
class Finding:
    check: str
    message: str
    severity: str = "block"  # "block" | "hard" | "warn"

    def __str__(self) -> str:
        return f"[{self.check}] {self.message}"


# --- 1. required files, records and signature material --------------------------------------
def check_signature_files(github_assets: Iterable[Mapping[str, object]]) -> list[Finding]:
    names = {str(a["name"]) for a in github_assets}
    return [Finding("missing-file", f"{n} is not in the release") for n in SIGNATURE_FILES if n not in names]


def check_required_records(
    contents: Mapping[str, Sequence[str]],
    required: Iterable[str],
    expected: Callable[[str], Sequence[tuple[str, str]]] | None = None,
) -> list[Finding]:
    """Every required job reported, its record is not empty, and (`expected`: record name -> [(what, regex)])
    it holds the artifacts of its platform: the name of a record is not proof that it carries anything."""
    findings: list[Finding] = []
    for job in required:
        if job not in contents:
            findings.append(Finding("missing-record", f"the build job '{job}' reported no assets"))
        elif not contents[job]:
            findings.append(Finding("empty-record", f"the build job '{job}' reported an empty record"))
        elif expected is not None:
            for what, pattern in expected(job):
                if not any(re.fullmatch(pattern, name) for name in contents[job]):
                    findings.append(Finding("missing-artifact", f"the build job '{job}' did not report {what} (/{pattern}/)"))
    return findings


def check_windows_arm64(result: str, *, requested: bool | None = None, full_distribution: bool = False) -> list[Finding]:
    """ARM64 can only be left out of a PARTIAL build that did not ask for it (`skipped`). GitHub reports "not
    requested", "skipped by a condition" and "skipped because a dependency failed" all as `skipped`, so what tells
    them apart is `requested` (the dispatcher's input) and `full_distribution` (an official Production release, or a
    validation run declared as a full distribution check): there a skipped build is never a success. A failed or
    cancelled job stops the release in every mode (`hard`) and on every track. `requested=None` is an unknown input
    (an older caller) and keeps the partial-build behaviour."""
    if result == "success":
        return []
    if result == "skipped":
        if full_distribution:
            return [Finding("windows-arm64", "this is a full distribution and the Windows ARM64 build was skipped (not requested, "
                            "skipped by a condition or because a dependency failed): a skipped build is not a success", "hard")]
        if requested is True:
            return [Finding("windows-arm64", "the Windows ARM64 build was requested but skipped (a condition or a failed dependency): "
                            "it cannot be waived", "hard")]
        return []
    return [Finding("windows-arm64", f"the Windows ARM64 build ended as {result or 'unknown'}: a release cannot go out without it", "hard")]


# --- 1b. the exact artifact contract of every build job ----------------------------------------------------
_UPDATE_PACKAGE = re.compile(r"^otzaria-update-(?P<platform>windows|linux|macos)-(?P<arch>x64|arm64|universal)-(?P<frm>.+?)-to-(?P<to>.+?)(?P<files>-files)?\.zip$")
_VOLUME = re.compile(r"^otzaria-android-full-part(?P<n>\d+)\.zip$")
_UNSAFE_TAG = re.compile(r"[^A-Za-z0-9._-]")


def check_job_contract(contents: Mapping[str, Sequence[str]], *, windows_arm64: bool = True, release_tag: str = "") -> list[Finding]:
    """What each official build job reported against its exact contract (assets.contract): a file of a platform that
    is not part of this release, a file split where the workflow never splits it (or whole where it is always
    split), Android FULL volumes that are not 1..N, one release naming two versions, and update packages that are not a
    patch + `-files` pair into THIS release. Required artifacts are `check_required_records`' business; a name the
    contract does not list is only a warning (every file is hashed, attested and signed anyway)."""
    findings: list[Finding] = []
    versions: dict[str, set[str]] = {}
    for record, names in sorted(contents.items()):
        expected = contract(record, windows_arm64=windows_arm64)
        if not expected:
            continue
        job = record[len(RECORD_PREFIX):] if record.startswith(RECORD_PREFIX) else record
        if job == "windows-arm64" and not windows_arm64:
            findings.append(Finding("unexpected-record", f"'{record}' reported although Windows ARM64 is not part of this release"))
        volumes: list[int] = []
        wholes: list[str] = []
        for name in sorted(names):
            hit = next(((e, role) for e in expected if (role := e.role(name))), None)
            if hit is None:
                findings.append(Finding("unknown-artifact", f"'{record}' reported {name}, which the contract of this job does not list", "warn"))
                continue
            entry, role = hit
            suffix = {"whole": "", "part": r"\.part-\d+", "manifest": r"\.manifest\.json"}[role]
            match = re.fullmatch(entry.pattern + suffix, name)
            if match and match.groupdict().get("ver"):
                versions.setdefault(match.group("ver"), set()).add(name)
            if entry.level == NOT_REQUIRED:
                findings.append(Finding("unexpected-artifact", f"{name} ({entry.what}) is not part of this release (Windows ARM64 was not requested)"))
            elif entry.volumes:
                volume = _VOLUME.match(name)
                (volumes.append(int(volume.group("n"))) if volume else wholes.append(name))
            elif role == "whole" and entry.split == ALWAYS:
                findings.append(Finding("split-contract", f"{name} ({entry.what}) must be published in parts with a manifest, never whole"))
            elif role in ("part", "manifest") and entry.split == NEVER:
                findings.append(Finding("split-contract", f"{name}: {entry.what} is never split, so it has no {role}"))
        if wholes and volumes:
            findings.append(Finding("split-contract", f"'{record}' has the Android FULL package both whole ({wholes[0]}) and in volumes"))
        if volumes and sorted(volumes) != list(range(1, len(volumes) + 1)):
            findings.append(Finding("split-contract", f"'{record}': the Android FULL volumes are {sorted(volumes)}, expected 1..{len(volumes)} with none missing or repeated"))
        elif len(volumes) == 1:
            findings.append(Finding("split-contract", f"'{record}': a single Android FULL volume ({volumes[0]}): volumes exist only when there are at least two"))
    if len(versions) > 1:
        findings.append(Finding("version-mismatch", "the release's assets name more than one version: " + ", ".join(sorted(versions))))
    findings += _check_update_packages(contents, windows_arm64=windows_arm64, release_tag=release_tag)
    return findings


def _check_update_packages(contents: Mapping[str, Sequence[str]], *, windows_arm64: bool, release_tag: str) -> list[Finding]:
    findings: list[Finding] = []
    packages: dict[tuple[str, str, str, str], set[str]] = {}
    target = _UNSAFE_TAG.sub("_", release_tag.strip()) if release_tag else ""
    for record, names in sorted(contents.items()):
        if not re.fullmatch(RECORD_PREFIX + r"update-packages-(windows|linux|macos)", record):
            continue
        for name in names:
            match = _UPDATE_PACKAGE.match(name)
            if match is None:
                continue
            platform, arch, frm, to = (match.group(k) for k in ("platform", "arch", "frm", "to"))
            if target and to != target:
                findings.append(Finding("update-package", f"{name} updates to {to}, not to this release ({target})"))
            if frm == to:
                findings.append(Finding("update-package", f"{name} updates a release to itself"))
            packages.setdefault((platform, arch, frm, to), set()).add("files" if match.group("files") else "patch")
    for (platform, arch, frm, to), kinds in sorted(packages.items()):
        for missing in sorted({"patch", "files"} - kinds):
            findings.append(Finding("update-package", f"update {platform} {arch} {frm} -> {to} has no {missing} package: every transition ships both"))
    return findings


# --- 1c. split archives: manifest, parts, sizes and hashes -------------------------------------------------
SPLIT_MANIFEST_SUFFIX = ".manifest.json"
GITHUB_ASSET_LIMIT = 2147483648
_SPLIT_PART = re.compile(r"^(?P<archive>.+)\.part-(?P<index>\d+)$")
_HEX64 = re.compile(r"^[0-9a-f]{64}$")


@dataclass(frozen=True)
class ManifestCopy:
    job: str  # the record directory the copy sits in
    name: str
    sha256: str
    document: object  # the parsed JSON, or None when it is not JSON


def load_manifest_copies(record_dirs: Iterable[Path]) -> list[ManifestCopy]:
    """Every `<archive>.manifest.json` that upload_release_assets.sh copied into a job's record directory."""
    import hashlib

    copies: list[ManifestCopy] = []
    for directory in record_dirs:
        for record in sorted(Path(directory).rglob(RECORD_FILE)):
            for path in sorted(record.parent.glob("*" + SPLIT_MANIFEST_SUFFIX)):
                raw = path.read_bytes()
                try:
                    document = json.loads(raw.decode("utf-8"))
                except (ValueError, UnicodeDecodeError):
                    document = None
                copies.append(ManifestCopy(record.parent.name, path.name, hashlib.sha256(raw).hexdigest(), document))
    return copies


def _is_size(value: object, *, positive: bool = True) -> bool:
    return isinstance(value, int) and not isinstance(value, bool) and (value > 0 if positive else value >= 0)


def split_manifest_problems(document: object, archive: str) -> list[str]:
    """Is the manifest well formed and self-consistent: names `<archive>.part-000`, `-001`, ... in order, sizes that
    add up to the archive, every part but the last exactly `partSizeLimit` (as split_release_asset.sh cuts them)."""
    if not isinstance(document, Mapping):
        return ["it is not a JSON object"]
    problems: list[str] = []
    if document.get("schemaVersion") != 1:
        problems.append(f"schemaVersion is {document.get('schemaVersion')!r}, expected 1")
    if document.get("archive") != archive:
        problems.append(f"it describes {document.get('archive')!r}, not {archive!r}")
    if not _is_size(document.get("size")):
        problems.append("the archive size is not a positive integer")
    if not (isinstance(document.get("sha256"), str) and _HEX64.fullmatch(document["sha256"])):
        problems.append("the archive sha256 is not 64 lowercase hex characters")
    limit = document.get("partSizeLimit")
    if not _is_size(limit):
        problems.append("partSizeLimit is not a positive integer")
    github_limit = document.get("githubAssetLimit", GITHUB_ASSET_LIMIT)
    if github_limit != GITHUB_ASSET_LIMIT:
        problems.append(f"githubAssetLimit is {github_limit!r}, expected {GITHUB_ASSET_LIMIT}")
    parts = document.get("parts")
    if not isinstance(parts, list) or not parts:
        return problems + ["it lists no parts"]
    total = 0
    for index, part in enumerate(parts):
        if not isinstance(part, Mapping):
            problems.append(f"part {index} is not an object")
            continue
        expected_name = f"{archive}.part-{index:03d}"
        if part.get("name") != expected_name:
            problems.append(f"part {index} is named {part.get('name')!r}, expected {expected_name!r} (consecutive, in order, from .part-000)")
        size = part.get("size")
        if not _is_size(size):
            problems.append(f"{expected_name}: the size is not a positive integer")
            continue
        total += size
        if size >= GITHUB_ASSET_LIMIT:
            problems.append(f"{expected_name}: {size} bytes exceeds GitHub's per-asset limit")
        if _is_size(limit):
            if size > limit or (index < len(parts) - 1 and size != limit):
                problems.append(f"{expected_name}: {size} bytes does not fit the part size limit {limit} (all parts but the last are exactly that big)")
        if not (isinstance(part.get("sha256"), str) and _HEX64.fullmatch(part["sha256"])):
            problems.append(f"{expected_name}: the sha256 is not 64 lowercase hex characters")
    if _is_size(document.get("size")) and total != document["size"]:
        problems.append(f"the parts add up to {total} bytes, the archive is {document['size']}")
    return problems


def _legacy_split_entries(legacy: object) -> dict[str, Mapping[str, object]]:
    entries: dict[str, Mapping[str, object]] = {}
    components = legacy.get("components") if isinstance(legacy, Mapping) else None
    for component in components if isinstance(components, list) else []:
        for asset in component.get("assets", []) if isinstance(component, Mapping) else []:
            if isinstance(asset, Mapping) and asset.get("kind") == "split" and isinstance(asset.get("name"), str):
                entries[asset["name"]] = asset
    return entries


def check_split_archives(
    job_assets: Mapping[str, Sequence[Asset]], copies: Sequence[ManifestCopy], *, legacy_manifest: object | None = None,
) -> list[Finding]:
    """Every split archive (anything published as `<archive>.part-NNN`, or with an `<archive>.manifest.json`) against
    its manifest: the manifest is the one attested copy of the job that built the archive and describes it; every
    listed part is in the records with the listed size and sha256; no part is missing, extra or repeated; the archive is
    not also published whole; and the whole-file sha256 and the parts agree with the OpenPGP-signed release manifest
    (`legacy_manifest`, None when it could not be read: that is its own finding). This holds for every archive, with
    or without a native signature (the native-signature check ties its evidence to the same whole-file hash)."""
    findings: list[Finding] = []
    parts_of: dict[str, dict[str, Asset]] = {}
    part_jobs: dict[str, set[str]] = {}
    manifest_jobs: dict[str, list[tuple[str, Asset]]] = {}
    whole_jobs: dict[str, list[str]] = {}
    for job, assets in job_assets.items():
        for asset in assets:
            part = _SPLIT_PART.match(asset.name)
            if part:
                parts_of.setdefault(part.group("archive"), {})[asset.name] = asset
                part_jobs.setdefault(part.group("archive"), set()).add(job)
            elif asset.name.endswith(SPLIT_MANIFEST_SUFFIX) and len(asset.name) > len(SPLIT_MANIFEST_SUFFIX):
                manifest_jobs.setdefault(asset.name[: -len(SPLIT_MANIFEST_SUFFIX)], []).append((job, asset))
            whole_jobs.setdefault(asset.name, []).append(job)
    copies_by_name: dict[str, list[ManifestCopy]] = {}
    for copy in copies:
        copies_by_name.setdefault(copy.name, []).append(copy)
    legacy = _legacy_split_entries(legacy_manifest) if legacy_manifest is not None else None
    for archive in sorted(set(parts_of) | set(manifest_jobs)):
        name = archive + SPLIT_MANIFEST_SUFFIX
        recorded = manifest_jobs.get(archive, [])
        found = parts_of.get(archive, {})

        def bad(message: str) -> None:
            findings.append(Finding("split-archive", f"{archive}: {message}"))

        if archive in whole_jobs:
            bad("it is published whole and also in parts / with a manifest: only one form may exist")
        if not recorded:
            bad(f"its parts are published without {name}")
            continue
        if len(recorded) > 1:
            bad(f"{name} is reported by more than one build job ({', '.join(sorted(j for j, _ in recorded))}): duplicate manifest")
            continue
        job, asset = recorded[0]
        mine = copies_by_name.get(name, [])
        if len(mine) > 1:
            same = len({c.sha256 for c in mine}) == 1
            bad(f"{name} exists in {len(mine)} record directories ({'identical' if same else 'CONFLICTING'} copies): a duplicate manifest")
            continue
        if not mine:
            bad(f"{name} is recorded but its bytes are not in the job's record directory")
            continue
        copy = mine[0]
        if copy.sha256 != asset.sha256:
            bad(f"the copy of {name} is not the file the job uploaded")
            continue
        problems = split_manifest_problems(copy.document, archive)
        for problem in problems:
            bad(f"{name}: {problem}")
        if problems:
            continue
        document = copy.document  # type: ignore[assignment]
        listed = {p["name"]: p for p in document["parts"]}  # type: ignore[index]
        for part_name, part in listed.items():
            have = found.get(part_name)
            if have is None:
                bad(f"{part_name} is listed in {name} but is not in the release")
            elif (have.size, have.sha256) != (part["size"], part["sha256"]):
                bad(f"{part_name} differs from {name} (reported {have.size} bytes / {have.sha256[:12]}, listed {part['size']} bytes / {part['sha256'][:12]})")
        for part_name in sorted(set(found) - set(listed)):
            bad(f"{part_name} is in the release but {name} does not list it: an extra part")
        owners = part_jobs.get(archive, set()) | {job}
        if len(owners) > 1:
            bad(f"its parts and manifest come from different build jobs ({', '.join(sorted(owners))})")
        if legacy is not None:
            entry = legacy.get(archive)
            if entry is None:
                bad("the signed release manifest does not describe this split archive")
            else:
                wanted = {"size": document["size"], "sha256": document["sha256"], "manifestAsset": name,  # type: ignore[index]
                          "parts": [{"name": p["name"], "size": p["size"], "sha256": p["sha256"]} for p in document["parts"]]}  # type: ignore[index]
                for key, value in wanted.items():
                    if entry.get(key) != value:
                        bad(f"the signed release manifest disagrees with {name} about {key}")
    return findings


# --- 2. digests ----------------------------------------------------------------------------
def check_sums_against_github(sums_text: str, github_assets: Sequence[Mapping[str, object]]) -> list[Finding]:
    """SHA256SUMS must describe exactly what is in the draft, byte for byte as GitHub hashed it."""
    findings: list[Finding] = []
    try:
        sums = parse_sums(sums_text)
    except Exception as error:  # noqa: BLE001 - any parse problem blocks
        return [Finding("sums-malformed", str(error))]
    remote = {str(a["name"]): a for a in github_assets}
    for name, digest in sums.items():
        asset = remote.get(name)
        if asset is None:
            findings.append(Finding("sha256-mismatch", f"SHA256SUMS lists {name} but the release has no such file"))
        elif asset.get("digest") != f"sha256:{digest}":
            findings.append(Finding("sha256-mismatch", f"{name}: SHA256SUMS says {digest}, GitHub computed {asset.get('digest')}"))
    for name in remote:
        if name not in sums and name not in EXCLUDED_FROM_SUMS:
            findings.append(Finding("sha256-mismatch", f"{name} is in the release but not in SHA256SUMS (it would be unsigned)"))
    return findings


# --- 3. the signed manifest describes this run ---------------------------------------------
def check_manifest(
    manifest: Mapping[str, object],
    *,
    repository: str,
    release_tag: str,
    trigger_commit: str,
    source_commit: str,
    run_id: str,
    ref: str,
    sums_text: str,
    keyring_version: int | None = None,
    workflow_path: str = WORKFLOW_PATH,
) -> list[Finding]:
    if not isinstance(manifest, Mapping):
        return [Finding("manifest-mismatch", "the signed manifest must be an object")]
    findings: list[Finding] = []
    if keyring_version is not None and manifest.get("keyringVersion") != keyring_version:
        # signed under another keyring: a manifest from before a revocation must not be accepted as current
        findings.append(Finding("manifest-mismatch", f"keyringVersion is {manifest.get('keyringVersion')!r}, the keyring is at {keyring_version}"))
    expected = {
        "schemaVersion": 1,
        "repository": repository,
        "releaseTag": release_tag,
        "triggerCommit": trigger_commit,
        "sourceCommit": source_commit,
        "workflowRunId": run_id,
        "workflowRef": f"{repository}/{workflow_path}@{ref}",
        "publisher": "otzaria.org",
        "project": "Otzaria",
    }
    for key, value in expected.items():
        if manifest.get(key) != value:
            findings.append(Finding("manifest-mismatch", f"{key} is {manifest.get(key)!r}, expected {value!r}"))
    sums = parse_sums(sums_text)
    rows = manifest.get("assets")
    if not isinstance(rows, list) or any(not isinstance(a, dict) or not isinstance(a.get("name"), str) for a in rows):
        return findings + [Finding("manifest-mismatch", "the signed manifest must contain named asset entries")]
    listed = {a["name"]: a for a in rows}
    if len(listed) != len(rows):
        findings.append(Finding("manifest-mismatch", "the signed manifest lists an asset more than once"))
    for name in sorted(listed.keys() - sums.keys()):
        findings.append(Finding("manifest-mismatch", f"{name} is in the signed manifest but not in SHA256SUMS"))
    for name, digest in sums.items():
        entry = listed.get(name)
        # The manifest is built before the signature files exist, so those are listed only in SHA256SUMS.
        if entry is None:
            if name in SIGNATURE_FILES or name == LEGACY_MANIFEST + ".asc":
                continue
            findings.append(Finding("manifest-mismatch", f"{name} is in SHA256SUMS but not in the signed manifest"))
        elif entry.get("sha256") != digest:
            findings.append(Finding("manifest-mismatch", f"{name}: manifest and SHA256SUMS disagree"))
    return findings


# --- 3b. the built commit is the triggering commit plus the version bump, proven by content -----
def _git(repo: Path, *args: str, check: bool = True, env: Mapping[str, str] | None = None) -> str:
    result = subprocess.run(
        ["git", "-C", str(repo), *args], capture_output=True, text=True, encoding="utf-8", errors="replace",
        env={**os.environ, **(env or {})},
    )
    if check and result.returncode != 0:
        raise RuntimeError(f"git {' '.join(args)} failed: {result.stderr.strip() or result.stdout.strip()}")
    return result.stdout.strip()


def reproduce_version_bump(repo: Path, trigger_commit: str, source_commit: str) -> list[str]:
    """Problems proving that `source_commit` is exactly `trigger_commit` + the repository's own
    version-bump script. Not a list of 'allowed files' (a file name says nothing about what was
    changed in it): the bump is REPRODUCED from the trigger commit, with the version.json the
    source commit carries, and the two TREES must be identical object for object."""
    parents = _git(repo, "rev-list", "--parents", "-n", "1", source_commit).split()[1:]
    if parents != [trigger_commit]:
        return [f"the built commit must be a direct child of the triggering commit (parents: {parents or 'none'})"]
    version_json = _git(repo, "show", f"{source_commit}:tool/version/version.json", check=False)
    try:
        declared = json.loads(version_json)
        if not isinstance(declared.get("version"), str):
            raise ValueError("no version")
    except ValueError:
        return ["tool/version/version.json of the built commit is missing or not valid"]
    scratch = Path(tempfile.mkdtemp(prefix="otzaria-bump-"))
    work = scratch / "tree"
    try:
        _git(repo, "worktree", "add", "--detach", "--force", str(work), trigger_commit)
        (work / "tool" / "version").mkdir(parents=True, exist_ok=True)
        (work / "tool" / "version" / "version.json").write_text(version_json + "\n", encoding="utf-8", newline="\n")
        identity = {
            "GIT_AUTHOR_NAME": "bump", "GIT_AUTHOR_EMAIL": "bump@example.invalid",
            "GIT_COMMITTER_NAME": "bump", "GIT_COMMITTER_EMAIL": "bump@example.invalid",
            "GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_SYSTEM": os.devnull,
        }
        run = subprocess.run(
            [shutil.which("bash") or "bash", "tool/version/update_version.sh"], cwd=work, capture_output=True, text=True,
            encoding="utf-8", errors="replace", env={**os.environ, **identity},
        )
        if run.returncode != 0:
            return [f"the version script failed when reproducing the bump: {(run.stderr or run.stdout).strip()[-300:]}"]
        reproduced = _git(work, "rev-parse", "HEAD^{tree}")
        actual = _git(repo, "rev-parse", f"{source_commit}^{{tree}}")
        if reproduced == actual:
            return []
        differing = _git(repo, "diff", "--name-only", reproduced, actual, check=False).splitlines()
        # `reproduced` lives in the worktree object db, which is the same repository: git diff works.
        return [
            "the built commit is not the triggering commit plus the version bump; "
            f"content differs in: {', '.join(differing[:8]) or '(tree ids differ)'}"
        ]
    except RuntimeError as error:
        return [str(error)]
    finally:
        subprocess.run(["git", "-C", str(repo), "worktree", "remove", "--force", str(work)], capture_output=True)
        shutil.rmtree(scratch, ignore_errors=True)


def check_source_commit(
    trigger_commit: str,
    source_commit: str,
    *,
    reproduce: Callable[[str, str], list[str]] | None = None,
    repo: Path | None = None,
) -> list[Finding]:
    """The commit that was built is the triggering commit, or its exact version-bump child.

    bump_version pushes a commit before the build, so GITHUB_SHA (what attestations name)
    differs from what was built; this proves, by reproducing the bump, that the difference is
    only the version and nothing else (docs/security/release-verification.md)."""
    if trigger_commit == source_commit:
        return []
    reproduce = reproduce or (lambda t, s: reproduce_version_bump(repo or Path("."), t, s))
    try:
        problems = reproduce(trigger_commit, source_commit)
    except Exception as error:  # noqa: BLE001
        return [Finding("source-commit", f"cannot compare {trigger_commit[:12]}..{source_commit[:12]}: {error}")]
    return [Finding("source-commit", problem) for problem in problems]


# --- 4. attestations (verified by the GitHub CLI) ---------------------------------------------
def _get(mapping: object, *path: str):
    for key in path:
        if not isinstance(mapping, Mapping) or key not in mapping:
            return None
        mapping = mapping[key]
    return mapping


def _run_uri(repository: str, run_id: str, run_attempt: int | None) -> "re.Pattern[str]":
    """The invocation URI of this run. A "Re-run failed jobs" keeps the run id and raises the attempt, so
    attempts 1..N are accepted (N = the current attempt); an unknown N accepts any attempt of this run."""
    prefix = re.escape(f"https://github.com/{repository}/actions/runs/{run_id}/attempts/")
    attempts = "|".join(str(n) for n in range(1, run_attempt + 1)) if run_attempt else "[1-9][0-9]*"
    return re.compile(prefix + f"(?:{attempts})", re.I)


def attestation_identity_problem(
    item: object,
    *,
    repository: str,
    workflow_path: str,
    allowed_refs: Sequence[str],
    trigger_commit: str,
    run_id: str,
    run_attempt: int | None = None,
    repository_id: str = "",
) -> str | None:
    """One attestation that `gh attestation verify` ALREADY verified cryptographically (signature, Fulcio chain,
    transparency log, and the --repo / --signer-workflow / --source-digest / --source-ref it was given) is checked
    once more against the identity of THIS run, from the certificate and the signed statement. gh decides
    whether the bundle is genuine; this decides whether it is the attestation we expect (never a second
    cryptographic verifier). Returns the reason it is not, or None."""
    if not isinstance(item, Mapping):
        return "malformed verification result"
    result = item.get("verificationResult")
    certificate = _get(result, "signature", "certificate")
    if not isinstance(certificate, Mapping):
        return "the verification result has no certificate"
    repo_url = f"https://github.com/{repository}"
    expectations = (
        ("issuer", certificate.get("issuer") == OIDC_ISSUER),
        ("repository", certificate.get("sourceRepositoryURI") == repo_url),
        ("commit", certificate.get("sourceRepositoryDigest") == trigger_commit),
        ("ref", certificate.get("sourceRepositoryRef") in allowed_refs),
        ("workflow", certificate.get("buildSignerURI") in {f"{repo_url}/{workflow_path}@{r}" for r in allowed_refs}),
        ("runner", certificate.get("runnerEnvironment") == "github-hosted"),
        ("repository id", not repository_id or certificate.get("sourceRepositoryIdentifier") == str(repository_id)),
    )
    wrong = [name for name, ok in expectations if not ok]
    if wrong:
        return "the certificate does not match this run (" + ", ".join(wrong) + ")"
    invocation = certificate.get("runInvocationURI")
    if not isinstance(invocation, str) or not _run_uri(repository, run_id, run_attempt).fullmatch(invocation):
        return "made in a different workflow run"
    statement = _get(result, "statement")
    if not isinstance(statement, Mapping) or statement.get("predicateType") != PROVENANCE_TYPE:
        return "not a SLSA build provenance statement"
    workflow = _get(statement, "predicate", "buildDefinition", "externalParameters", "workflow")
    if not isinstance(workflow, Mapping) or (workflow.get("repository"), workflow.get("path")) != (repo_url, workflow_path) \
            or workflow.get("ref") not in allowed_refs:
        return "the signed statement names another workflow, repository or ref"
    dependencies = _get(statement, "predicate", "buildDefinition", "resolvedDependencies")
    if not isinstance(dependencies, list) or not any(_get(d, "digest", "gitCommit") == trigger_commit for d in dependencies):
        return "the signed statement names another commit"
    statement_run = _get(statement, "predicate", "runDetails", "metadata", "invocationId")
    if not isinstance(statement_run, str) or not _run_uri(repository, run_id, run_attempt).fullmatch(statement_run):
        return "the signed statement names another workflow run"
    return None


def attested_subjects(item: Mapping[str, object]) -> set[tuple[str, str]]:
    """(name, sha256) of every subject of one verified attestation."""
    subjects = _get(item, "verificationResult", "statement", "subject")
    result: set[tuple[str, str]] = set()
    for subject in subjects if isinstance(subjects, list) else []:
        name, digest = _get(subject, "name"), _get(subject, "digest", "sha256")
        if isinstance(name, str) and isinstance(digest, str):
            result.add((name, digest.lower()))
    return result


def evidence_file_of(record: Path) -> Path | None:
    candidate = record.parent / EVIDENCE_FILE
    return candidate if candidate.is_file() else None


def check_attestations(
    record_files: Iterable[Path],
    verify: Callable[..., Sequence[Mapping[str, object]]],
    *,
    repository: str,
    ref: str,
    trigger_commit: str,
    run_id: str,
    run_attempt: int | None = None,
    repository_id: str = "",
    validation: bool = False,
    workflow_path: str = WORKFLOW_PATH,
    draft_assets: Iterable[Asset] = (),
    verified_dirs: set[Path] | None = None,
    verified: dict[str, str] | None = None,
) -> list[Finding]:
    """Every record, and every asset it lists, must appear together (one attestation, with the record file itself
    and the job's native-signature evidence file) in an attestation of THIS run that `gh attestation verify`
    accepted. Then EVERY file of the draft, as GitHub itself hashed it (SHA256SUMS, its signature and the manifests
    included), must be a subject of one of those attestations: a file nobody attested cannot hide because a
    record does not list it. `verified_dirs` gets the record directories that passed (their evidence file is
    trusted only then); `verified` gets name -> sha256 of every covered asset."""
    allowed_refs = allowed_refs_for(ref, validation=validation)
    if not allowed_refs:
        return [Finding("attestation-invalid", f"release workflow ran on unauthorized ref {ref}")]
    identity = dict(repository=repository, workflow_path=workflow_path, allowed_refs=allowed_refs,
                    trigger_commit=trigger_commit, run_id=run_id, run_attempt=run_attempt, repository_id=repository_id)
    findings: list[Finding] = []
    covered: set[tuple[str, str]] = set()
    for path in record_files:
        assets = read_record(path)
        if not assets:
            continue
        expected_subjects = {(a.name, a.sha256) for a in assets}
        expected_subjects.add((path.name, sha256_file(path)))
        evidence = evidence_file_of(path)
        if evidence is not None:
            expected_subjects.add((evidence.name, sha256_file(evidence)))
        try:
            results = verify(path, workflow=workflow_path, source_digest=trigger_commit,
                             source_ref=ref, predicate_type=PROVENANCE_TYPE)
        except SigningError as error:
            findings.append(Finding("attestation-invalid", f"{path.parent.name}: {error}"))
            continue
        reasons: list[str] = []
        for item in results:
            problem = attestation_identity_problem(item, **identity)
            if problem:
                reasons.append(problem)
            elif expected_subjects <= attested_subjects(item):
                covered |= expected_subjects
                if verified_dirs is not None:
                    verified_dirs.add(path.parent)
                break
            else:
                reasons.append("a valid attestation does not cover every subject")
        else:
            detail = f" ({'; '.join(sorted(set(reasons)))})" if reasons else ""
            findings.append(Finding("attestation-invalid", f"{path.parent.name}: no verified attestation covers all record subjects from this run{detail}"))
    for asset in draft_assets:
        if (asset.name, asset.sha256) in covered:
            if verified is not None:
                verified[asset.name] = asset.sha256
        else:
            findings.append(Finding("attestation-missing", f"{asset.name} ({asset.sha256[:12]}) is not covered by a verified attestation of this run"))
    return findings


# --- 4b. native signature evidence for every platform asset ----------------------------------
def load_evidence(record_dirs: Iterable[Path]) -> dict[str, dict]:
    """Evidence entries by asset name, from the `signature-evidence.json` directly inside each given record directory
    (callers pass only directories whose attestation verified). Two different entries for one name are CONFLICTING evidence: the name is
    kept with `conflict` set, and the check below refuses it."""
    evidence: dict[str, dict] = {}
    for directory in record_dirs:
        for path in [Path(directory) / EVIDENCE_FILE]:
            if not path.is_file():
                continue
            try:
                entries = json.loads(path.read_text(encoding="utf-8"))
            except ValueError:
                continue
            for entry in entries if isinstance(entries, list) else []:
                if isinstance(entry, dict) and isinstance(entry.get("name"), str):
                    previous = evidence.get(entry["name"])
                    evidence[entry["name"]] = {**entry, "conflict": True} if previous and previous != entry else entry
    return evidence


_PART = re.compile(r"^(?P<logical>.+)\.part-\d+$")


def load_split_manifests(record_dirs: Iterable[Path], recorded: Mapping[str, str] | None = None) -> dict[str, dict]:
    """`<archive>.manifest.json` files (tool/release/split_release_asset.sh) copied into the job records: they say
    which parts make which whole file, and the whole file's sha256. A copy is trusted only when its bytes are the
    bytes the (attested) record lists for an asset of that name: `recorded` maps asset name -> sha256."""
    manifests: dict[str, dict] = {}
    for directory in record_dirs:
        for path in sorted(Path(directory).glob("*.manifest.json")):
            if recorded is not None and recorded.get(path.name) != sha256_file(path):
                continue
            try:
                document = json.loads(path.read_text(encoding="utf-8"))
            except ValueError:
                continue
            if isinstance(document, dict) and isinstance(document.get("archive"), str):
                manifests[document["archive"]] = document
    return manifests


def check_native_signatures(
    assets: Iterable[Asset], evidence: Mapping[str, Mapping[str, object]], authorized: Mapping[str, set[str]],
    *, require_authorized: bool = True, splits: Mapping[str, Mapping[str, object]] | None = None, binding: bool = False,
) -> list[Finding]:
    """An asset whose platform requires a native signature (.exe Authenticode, .rpm, .apk, .dmg)
    must come with evidence, from the job that built it, that this exact file (same sha256 as
    uploaded) verified against an authorised signer. `authorized` maps method -> fingerprints; an EMPTY
    list for a method that needs one is itself a failure (nobody is authorised: that is not a pass; `binding` makes it
    `hard`, for a signing-validation run).
    Conflicting evidence for one file fails. A split FULL package: each part must be one of the parts its
    split manifest lists, and the evidence must be for that manifest's whole-file sha256. The evidence is trusted only from a record directory whose
    attestation verified (see check_attestations / run_gate)."""
    findings: list[Finding] = []
    for asset in assets:
        logical = _PART.match(asset.name)
        name = logical.group("logical") if logical else asset.name
        method = classify(name)["nativeSignature"]
        if method == "none" or asset.name in EXCLUDED_FROM_SUMS:
            continue
        entry = evidence.get(name)
        if entry is None:
            findings.append(Finding("native-signature", f"{name} requires a {method} signature and the build reported no verification of it"))
            continue
        if entry.get("conflict"):
            findings.append(Finding("native-signature", f"{name}: the builds reported conflicting signature evidence"))
            continue
        if logical:
            split = (splits or {}).get(name)
            parts = split.get("parts") if isinstance(split, Mapping) else None
            listed = {(p.get("name"), p.get("sha256")) for p in parts if isinstance(p, Mapping)} if isinstance(parts, list) else set()
            if not split:
                findings.append(Finding("native-signature", f"{asset.name}: a part of {name} with no split manifest to tie it to the verified file"))
                continue
            if (asset.name, asset.sha256) not in listed:
                findings.append(Finding("native-signature", f"{asset.name} is not one of the parts its split manifest lists"))
                continue
            if entry.get("sha256") != split.get("sha256"):
                findings.append(Finding("native-signature", f"{name}: the file that was verified is not the file the split manifest describes"))
                continue
        elif entry.get("sha256") != asset.sha256:
            findings.append(Finding("native-signature", f"{name}: the file that was verified is not the file that was uploaded"))
            continue
        if entry.get("verified") is not True:
            findings.append(Finding("native-signature", f"{name}: the {method} signature did not verify"))
            continue
        if str(entry.get("method")) != method:
            findings.append(Finding("native-signature", f"{name}: the evidence is for a {entry.get('method')} signature, the asset needs {method}"))
            continue
        accepted = authorized.get(method) or set()
        signer = str(entry.get("signer", "")).upper()
        if not accepted:
            if require_authorized:
                # a binding validation run exists to prove who signed: with nobody to compare to, no mode may accept it
                findings.append(Finding("native-signature", f"{name}: no authorised {method} signer is configured, so the signature cannot be accepted",
                                        "hard" if binding else "block"))
        elif signer not in accepted:
            findings.append(Finding("native-signature", f"{name}: signed by {signer or 'nobody'}, not an authorised {method} key"))
    return findings


# --- 4c. nothing changed between verification and publication (and after it) ----------------------------
def recheck_release(
    release: Mapping[str, object], assets: Sequence[Mapping[str, object]], verified: Mapping[str, object], *, expect_draft: bool
) -> list[Finding]:
    """The draft (before publishing) or the published release (after) must hold exactly the assets the
    gate verified, with the same digests: an asset replaced, added or removed in between blocks. Always
    `hard`: it is not a completeness check that `report` mode may relax."""
    findings: list[Finding] = []
    pinned = verified.get("release")
    if not isinstance(pinned, Mapping) or not all(pinned.get(k) for k in RELEASE_PIN_FIELDS):
        findings.append(Finding("release-identity", "the gate recorded no release id, tag_name and target_commitish to compare with", "hard"))
    else:
        for field in RELEASE_PIN_FIELDS:
            if str(release.get(field)) != str(pinned[field]):
                findings.append(Finding("release-identity", f"{field} changed after verification ({pinned[field]!r} -> {release.get(field)!r})", "hard"))
    if bool(release.get("draft")) != expect_draft:
        findings.append(Finding("release-state", f"the release is {'a draft' if release.get('draft') else 'published'}, expected {'a draft' if expect_draft else 'published'}", "hard"))
    expected = dict(verified.get("releaseAssets") or {})  # type: ignore[arg-type]
    if not expected:
        findings.append(Finding("release-state", "the gate recorded no verified assets: nothing to compare the release with", "hard"))
    actual = {str(a["name"]): a.get("digest") for a in assets}
    for name in sorted(set(expected) | set(actual)):
        if name not in actual:
            findings.append(Finding("asset-removed", f"{name} was verified but is no longer in the release", "hard"))
        elif name not in expected:
            findings.append(Finding("asset-added", f"{name} was added after the gate verified the release", "hard"))
        elif expected[name] != actual[name]:
            findings.append(Finding("asset-replaced", f"{name} was replaced after verification ({expected[name]} -> {actual[name]})", "hard"))
    if not expect_draft and release.get("immutable") is not True:
        findings.append(Finding(
            "immutable-release",
            "the published release is not immutable: keep Immutable releases disabled while library metadata synchronization "
            "updates release assets; enable it only after mutable library metadata is published separately",
            "warn",
        ))
    return findings


# --- 5. key validity ---------------------------------------------------------------------------
def check_key_validity(keyring: Mapping[str, object], today: date, windows: Sequence[int]) -> list[Finding]:
    findings = []
    for key in keyring.get("keys", []):  # type: ignore[union-attr]
        messages, failed = evaluate([key], today, list(windows), fail_within=0)
        for _, message in messages:
            findings.append(Finding("key-expiry", message, severity="block" if failed else "warn"))
    return findings


# --- decision -------------------------------------------------------------------------------
def decide(findings: Iterable[Finding], mode: str) -> tuple[bool, list[str]]:
    """(publish allowed, annotation lines). `hard` blocks in every mode; `block` only in `enforce`."""
    lines = []
    blocked = False
    for finding in findings:
        stops = finding.severity == "hard" or (finding.severity == "block" and mode == "enforce")
        message = str(finding).replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")
        lines.append(f"::{'error' if stops else 'warning'}::{message}")
        blocked = blocked or stops
    return (not blocked), lines


def allowed_refs_for(ref: str, *, validation: bool = False) -> list[str]:
    """The refs an official release may be built on. A signing-validation run never publishes,
    so it may run from any ref; it can never reach production keys (see check_run_policy)."""
    if validation:
        return [ref] if re.fullmatch(r"refs/(heads|tags)/.+", ref) else []
    return [ref] if re.fullmatch(r"refs/(heads/(dev|main)|tags/.+)", ref) else []


# --- 6. run policy: which runs may sign / publish ---------------------------------------------
def check_run_policy(
    *,
    event: str,
    ref: str,
    create_release: bool,
    secrets_present: Mapping[str, bool],
    validation: bool = False,
    repository: str = "",
    official_repository: str = "Otzaria/otzaria",
    signing_environment: str = "production",
    windows_arm64_requested: bool | None = None,
    full_distribution: bool = False,
) -> list[Finding]:
    """Who may sign with what. The rules about WHO and WHERE are `hard`: `report` mode is a
    roll-out aid for completeness checks, never a way to use production keys from the wrong place.

      * a validation run (`signing_validation`) only ever uses throw-away test keys, never
        creates or changes a release visible to users, and may run from any ref;
      * a production run (manual run that creates a release) must come from dev, main or a tag;
      * test mode in the official repository is refused unless it is a validation run;
      * every production signing secret must exist (block: completeness).
    """
    findings: list[Finding] = []
    if signing_environment not in ("production", "test"):
        return [Finding("run-policy", f"SIGNING_ENVIRONMENT must be production or test, not {signing_environment!r}", "hard")]
    if full_distribution and windows_arm64_requested is False:
        # stopped before anything is built or pushed, not after the gate: the gate would refuse the skipped job anyway
        findings.append(Finding("run-policy", "a full distribution (an official Production release, or a validation run declared as a full "
                                "distribution check) must build Windows ARM64: enable build_windows_arm64", "hard"))
    if validation:
        if create_release:
            findings.append(Finding("run-policy", "a signing-validation run must not create a release", "hard"))
        if signing_environment != "test":
            findings.append(Finding("run-policy", "a signing-validation run must use the test signing environment", "hard"))
        return findings
    if signing_environment == "test" and repository == official_repository:
        findings.append(Finding("run-policy", f"test signing keys are not accepted in {official_repository} outside a signing-validation run", "hard"))
    if event != "workflow_dispatch" or not create_release:
        return findings  # a build that publishes nothing: no production-signing requirement
    if not allowed_refs_for(ref):
        findings.append(
            Finding("run-policy", f"an official release may only be created from dev, main or a tag, not from {ref}", "hard")
        )
    for name, present in sorted(secrets_present.items()):
        if not present:
            findings.append(Finding("run-policy", f"the signing secret group '{name}' is not configured"))
    return findings
