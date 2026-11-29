"""The Release Verification Gate: every check that must pass before a draft is published.

Each check is a pure function that returns a list of Findings, so the policy is testable
without GitHub. Severity "block" stops the release in `enforce` mode; in `report` mode every
finding is printed as a warning and nothing is blocked (the staged roll-out: run the gate in
report mode on the first official release, read its output, then switch policy.json to
`enforce` -- docs/security/release-verification.md).
"""
from __future__ import annotations

import re
import subprocess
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
    read_record,
)
from .sums import parse_sums, sha256_file

WORKFLOW_PATH = ".github/workflows/build-and-announce.yml"
PROVENANCE_TYPE = "https://slsa.dev/provenance/v1"
VERIFY_DOC = "VERIFY.md"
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
SIGNATURE_FILES = (
    SUMS_NAME,
    SUMS_SIGNATURE,
    SIGNING_KEY_NAME,
    ASSETS_MANIFEST,
    ASSETS_MANIFEST + ".asc",
    VERIFY_DOC,
)


@dataclass(frozen=True)
class Finding:
    check: str
    message: str
    severity: str = "block"  # "block" | "warn"

    def __str__(self) -> str:
        return f"[{self.check}] {self.message}"


# --- 1. required files and signature material -----------------------------------------------
def check_signature_files(github_assets: Iterable[Mapping[str, object]]) -> list[Finding]:
    names = {str(a["name"]) for a in github_assets}
    findings = [Finding("missing-file", f"{n} is not in the release") for n in SIGNATURE_FILES if n not in names]
    if LEGACY_MANIFEST in names and LEGACY_MANIFEST + ".asc" not in names:
        findings.append(Finding("missing-signature", f"{LEGACY_MANIFEST} is not signed ({LEGACY_MANIFEST}.asc missing)"))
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
) -> list[Finding]:
    if not isinstance(manifest, Mapping):
        return [Finding("manifest-mismatch", "the signed manifest must be an object")]
    findings: list[Finding] = []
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


def check_source_commit(
    trigger_commit: str,
    source_commit: str,
    *,
    changed_files: Callable[[str, str], list[str]] | None = None,
) -> list[Finding]:
    """The commit that was built must be the triggering commit plus the version bump, nothing else.

    bump_version pushes a commit before the build, so GITHUB_SHA (what attestations name)
    differs from what was built; this proves the difference is only the version files."""
    if trigger_commit == source_commit:
        return []
    changed_files = changed_files or _git_changed_files
    try:
        files = changed_files(trigger_commit, source_commit)
    except Exception as error:  # noqa: BLE001
        return [Finding("source-commit", f"cannot compare {trigger_commit[:12]}..{source_commit[:12]}: {error}")]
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
    """(publish allowed, annotation lines). `report` never blocks; `enforce` blocks on any 'block'."""
    lines = []
    blocked = False
    for finding in findings:
        level = "error" if finding.severity == "block" and mode == "enforce" else "warning"
        message = str(finding).replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")
        lines.append(f"::{level}::{message}")
        if finding.severity == "block":
            blocked = True
    return (not blocked or mode != "enforce"), lines


def allowed_refs_for(ref: str) -> list[str]:
    """The refs an official release may be built on."""
    return [ref] if re.fullmatch(r"refs/(heads/(dev|main)|tags/.+)", ref) else []


# --- 6. run policy: which runs may sign / publish ---------------------------------------------
def check_run_policy(
    *,
    event: str,
    ref: str,
    create_release: bool,
    secrets_present: Mapping[str, bool],
) -> list[Finding]:
    """Official releases (manual run that creates a release) must come from an authorised branch
    or tag and must have every signing secret. Anything else never signs with production keys."""
    if event != "workflow_dispatch" or not create_release:
        return []  # a build that publishes nothing: no production-signing requirement
    findings = []
    if not allowed_refs_for(ref):
        findings.append(
            Finding("run-policy", f"an official release may only be created from dev, main or a tag, not from {ref}")
        )
    for name, present in sorted(secrets_present.items()):
        if not present:
            findings.append(Finding("run-policy", f"the signing secret group '{name}' is not configured"))
    return findings
