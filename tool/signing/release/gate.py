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

<<<<<<< upstream/dev
=======
import json
import os
>>>>>>> f259ec1fc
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
    ASSETS_MANIFEST,
    EXCLUDED_FROM_SUMS,
    LEGACY_MANIFEST,
    SIGNING_KEY_NAME,
    SUMS_NAME,
    SUMS_SIGNATURE,
<<<<<<< upstream/dev
    read_record,
=======
    Asset,
    classify,
)
from .attestation import (  # noqa: F401  (re-exported: the gate's public surface)
    PROVENANCE_TYPE,
    Expected,
    bundles_from_api_response,
    verify_attestations,
>>>>>>> f259ec1fc
)
from .sums import parse_sums, sha256_file

WORKFLOW_PATH = ".github/workflows/build-and-announce.yml"
VERIFY_DOC = "VERIFY.md"
<<<<<<< upstream/dev
# What the version-bump step (tool/version/update_version.sh) may change between the commit that
# triggered the run and the commit that was built.
VERSION_BUMP_FILES = frozenset(
    {
        ".gitignore",
        "pubspec.yaml",
        "tool/version/version.json",
        "lib/main.dart",
        "assets/יומן שינויים.md",
        "installer/otzaria.iss",
        "installer/otzaria_full.iss",
        "macos/Runner.xcodeproj/project.pbxproj",
    }
)
# Files that must be in every official signed release (names of the signature material).
=======
# Files that must be in every official signed release (names of the signature material). The
# existing release manifest is a MANDATORY signed artifact: the download assistants read it.
>>>>>>> f259ec1fc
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


<<<<<<< upstream/dev
=======
def check_required_records(record_names: Iterable[str], required: Iterable[str]) -> list[Finding]:
    present = set(record_names)
    return [Finding("missing-record", f"the build job '{r}' reported no assets") for r in required if r not in present]


>>>>>>> f259ec1fc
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
        "workflowRef": f"{repository}/{WORKFLOW_PATH}@{ref}",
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
            ["bash", "tool/version/update_version.sh"], cwd=work, capture_output=True, text=True,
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
<<<<<<< upstream/dev
    stray = sorted(set(files) - VERSION_BUMP_FILES)
    if stray:
        return [Finding("source-commit", f"the built commit differs from the triggering commit in more than the version bump: {', '.join(stray[:8])}")]
    return []


def _git_changed_files(base: str, head: str) -> list[str]:
    ancestor = subprocess.run(["git", "merge-base", "--is-ancestor", base, head], capture_output=True)
    if ancestor.returncode != 0:
        raise RuntimeError("the triggering commit is not an ancestor of the built commit")
    out = subprocess.run(["git", "diff", "--no-renames", "--name-only", "-z", f"{base}..{head}"],
                         capture_output=True, check=True).stdout
    return [p for p in out.decode("utf-8", "surrogateescape").split("\0") if p]


# --- 4. attestations ------------------------------------------------------------------------
def _get(mapping: object, *path: str):
    for key in path:
        if not isinstance(mapping, Mapping) or key not in mapping:
            return None
        mapping = mapping[key]
    return mapping


def check_attestations(
    record_files: Iterable[Path],
    verify: Callable[..., Sequence[Mapping[str, object]]],
    *,
    repository: str,
    ref: str,
    trigger_commit: str,
    run_id: str,
) -> list[Finding]:
    """Each record and its assets must appear together in a verified bundle from this run."""
    if not allowed_refs_for(ref):
        return [Finding("attestation-invalid", f"release workflow ran on unauthorized ref {ref}")]
    run_uri = re.compile(re.escape(f"https://github.com/{repository}/actions/runs/{run_id}/attempts/") + r"[1-9][0-9]*", re.I)
    findings: list[Finding] = []
    for path in record_files:
        assets = read_record(path)
        if not assets:
            continue
        expected_subjects = {(a.name, a.sha256) for a in assets}
        expected_subjects.add((path.name, sha256_file(path)))
        try:
            results = verify(path, workflow=WORKFLOW_PATH, source_digest=trigger_commit,
                             source_ref=ref, predicate_type=PROVENANCE_TYPE)
        except SigningError as error:
            findings.append(Finding("attestation-invalid", f"{path.parent.name}: {error}"))
            continue
        for item in results:
            result = item.get("verificationResult")
            invocation = _get(result, "signature", "certificate", "runInvocationURI")
            if not isinstance(invocation, str) or not run_uri.fullmatch(invocation):
                continue
            subjects = _get(result, "statement", "subject")
            if not isinstance(subjects, list):
                continue
            verified_subjects = {
                (_get(subject, "name"), _get(subject, "digest", "sha256"))
                for subject in subjects
                if isinstance(_get(subject, "name"), str) and isinstance(_get(subject, "digest", "sha256"), str)
            }
            if expected_subjects <= verified_subjects:
                break
        else:
            findings.append(Finding("attestation-invalid", f"{path.parent.name}: no verified attestation covers all record subjects from this run"))
=======
    return [Finding("source-commit", problem) for problem in problems]


# --- 4. attestations (cryptographic) ----------------------------------------------------------
def check_attestations(
    assets: Iterable[Asset],
    lookup: Callable[[str], Sequence[Mapping[str, object]]],
    expected: Expected,
    verifier,
    *,
    verified: dict[str, str] | None = None,
) -> list[Finding]:
    """EVERY release asset (the signature files and SHA256SUMS included) needs at least one
    attestation whose Sigstore bundle verifies completely. `lookup(sha256)` returns bundles."""
    findings: list[Finding] = []
    cache: dict[str, tuple[bool, list[str]]] = {}
    for asset in assets:
        if asset.sha256 not in cache:
            bundles = lookup(asset.sha256)
            cache[asset.sha256] = verify_attestations(asset.name, asset.sha256, bundles, expected, verifier)
        ok, reasons = cache[asset.sha256]
        if ok:
            if verified is not None:
                verified[asset.name] = asset.sha256
        elif reasons == ["no attestation"]:
            findings.append(Finding("attestation-missing", f"{asset.name} has no attestation"))
        else:
            findings.append(Finding("attestation-invalid", f"{asset.name}: no verifying attestation ({'; '.join(reasons)})"))
    return findings


# --- 4b. native signature evidence for every platform asset ----------------------------------
def load_evidence(record_dirs: Iterable[Path]) -> dict[str, dict]:
    evidence: dict[str, dict] = {}
    for directory in record_dirs:
        for path in sorted(Path(directory).rglob(EVIDENCE_FILE)):
            try:
                entries = json.loads(path.read_text(encoding="utf-8"))
            except ValueError:
                continue
            for entry in entries if isinstance(entries, list) else []:
                if isinstance(entry, dict) and isinstance(entry.get("name"), str):
                    evidence[entry["name"]] = entry
    return evidence


_PART = re.compile(r"^(?P<logical>.+)\.part-\d+$")


def check_native_signatures(
    assets: Iterable[Asset], evidence: Mapping[str, Mapping[str, object]], authorized: Mapping[str, set[str]],
) -> list[Finding]:
    """An asset whose platform requires a native signature (.exe Authenticode, .rpm, .apk, .dmg)
    must come with evidence, from the job that built it, that this exact file (same sha256 as
    uploaded) verified against an authorised signer. `authorized` maps method -> fingerprints."""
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
        if not logical and entry.get("sha256") != asset.sha256:
            findings.append(Finding("native-signature", f"{name}: the file that was verified is not the file that was uploaded"))
            continue
        if entry.get("verified") is not True:
            findings.append(Finding("native-signature", f"{name}: the {method} signature did not verify"))
            continue
        accepted = authorized.get(method) or authorized.get(str(entry.get("method"))) or set()
        signer = str(entry.get("signer", "")).upper()
        if accepted and signer not in accepted:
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
    if bool(release.get("draft")) != expect_draft:
        findings.append(Finding("release-state", f"the release is {'a draft' if release.get('draft') else 'published'}, expected {'a draft' if expect_draft else 'published'}", "hard"))
    expected = dict(verified.get("releaseAssets") or {})  # type: ignore[arg-type]
    actual = {str(a["name"]): a.get("digest") for a in assets}
    for name in sorted(set(expected) | set(actual)):
        if name not in actual:
            findings.append(Finding("asset-removed", f"{name} was verified but is no longer in the release", "hard"))
        elif name not in expected:
            findings.append(Finding("asset-added", f"{name} was added after the gate verified the release", "hard"))
        elif expected[name] != actual[name]:
            findings.append(Finding("asset-replaced", f"{name} was replaced after verification ({expected[name]} -> {actual[name]})", "hard"))
    if not expect_draft and release.get("immutable") is not True:
        findings.append(Finding("immutable-release", "the published release is not immutable: enable Immutable releases in the repository settings so its assets and tag can no longer change", "warn"))
>>>>>>> f259ec1fc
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
<<<<<<< upstream/dev
        level = "error" if finding.severity == "block" and mode == "enforce" else "warning"
        message = str(finding).replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")
        lines.append(f"::{level}::{message}")
        if finding.severity == "block":
            blocked = True
    return (not blocked or mode != "enforce"), lines


def allowed_refs_for(ref: str) -> list[str]:
    """The refs an official release may be built on."""
    return [ref] if re.fullmatch(r"refs/(heads/(dev|main)|tags/.+)", ref) else []
=======
        stops = finding.severity == "hard" or (finding.severity == "block" and mode == "enforce")
        lines.append(f"::{'error' if stops else 'warning'}::{finding}")
        blocked = blocked or stops
    return (not blocked), lines


def allowed_refs_for(ref: str, *, validation: bool = False) -> list[str]:
    """The refs an official release may be built on. A signing-validation run never publishes,
    so it may run from any ref; it can never reach production keys (see check_run_policy)."""
    if validation:
        return [ref]
    return [ref] if re.match(r"^refs/(heads/(dev|main)|tags/.+)$", ref) else []
>>>>>>> f259ec1fc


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
