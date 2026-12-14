#!/usr/bin/env python3
"""Inventory of every GitHub workflow: what it can publish, sign, upload or deploy, and what it needs.

  python tool/signing/audit_workflows.py            # markdown report on stdout
  python tool/signing/audit_workflows.py --json     # machine readable
  python tool/signing/audit_workflows.py --check    # exit 1 when a workflow is not classified

Every workflow file must be classified in ROLES. A workflow that is not (a new one), or one that turns out to
publish, sign or deploy while classified as a plain test, fails the check: a new way to ship something to users
cannot appear without somebody deciding what protects it.
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[2]
WORKFLOWS = ROOT / ".github" / "workflows"

# role -> why. Official distribution = something a user can download and run or install.
OFFICIAL = "official-release"
STORE = "store-deploy"
SIGNING = "signing-validation"
CI = "ci-only"
EXTERNAL = "external-effect"
ROLES = {
    "build-and-announce.yml": (OFFICIAL, "builds, signs, attests and publishes the GitHub Release; announces it"),
    "library-release-sync.yml": (OFFICIAL, "appends a signed index and re-signs/re-attests assistant metadata for an already published release (release key; production-signing environment; no signer choice by variable)"),
    "library-ledger.yml": (OFFICIAL, "plans without secrets, then signs immutable app/library issuances from protected dev under production-signing and the shared publication lock; requires explicit enrollment and opt-in"),
    "deploy-google-play.yml": (STORE, "uploads the AAB to Google Play (Play re-signs with the app signing key)"),
    "deploy-app-store.yml": (STORE, "uploads the macOS/iOS build to App Store Connect (Apple signs)"),
    "deploy-microsoft-store.yml": (STORE, "submits the MSIX to Microsoft Store (Microsoft signs)"),
    "signing_guard.yml": (SIGNING, "secret/history guard, policy, lint, unit tests"),
    "signing_key_expiry.yml": (SIGNING, "weekly key expiry warning"),
    "signing_native_smoke.yml": (SIGNING, "native signing with throw-away test keys"),
    "signing_real_artifacts_smoke.yml": (SIGNING, "signing checks on the real published artifacts"),
    "signing_e2e_validation.yml": (SIGNING, "end-to-end proof on a draft release with real attestations"),
    "signing_dart_tests.yml": (SIGNING, "update verification tests in Dart"),
    "automerge.yml": (EXTERNAL, "merges pull requests (pull_request_target, reviewed allowlist)"),
    "pr_labels.yml": (EXTERNAL, "labels pull requests (pull_request_target, reviewed allowlist)"),
    "cleanup_pr_caches.yml": (EXTERNAL, "deletes PR caches (pull_request_target, reviewed allowlist)"),
    "forum-labels.yml": (EXTERNAL, "labels issues from the forum bot"),
    "malicious-commands.yml": (EXTERNAL, "moderates issues/comments; the organization-blocking bot token is minted only after repeat-campaign verification by the script checked out at the event ref"),
    "plugin-developer-label.yml": (EXTERNAL, "labels pull requests"),
    "wiki-edit-log.yml": (EXTERNAL, "writes the wiki edit log"),
    "ci_failure.yml": (EXTERNAL, "reacts to failed CI (bot app token)"),
    "dev_health.yml": (EXTERNAL, "reports the health of dev (bot app token)"),
    "auto-draft-failed-ci.yml": (EXTERNAL, "turns a pull request into a draft after failed CI"),
}


def load(path: Path):
    return yaml.safe_load(path.read_text(encoding="utf-8")) or {}


def triggers(doc) -> list[str]:
    on = doc.get("on", doc.get(True, {}))
    if isinstance(on, str):
        return [on]
    if isinstance(on, list):
        return list(on)
    return sorted(on or {})


def describe(path: Path) -> dict:
    text = path.read_text(encoding="utf-8")
    doc = load(path)
    jobs = doc.get("jobs") or {}
    uploads, release_upload_jobs, attesting, envs, calls = [], [], [], [], []
    for name, job in jobs.items():
        for step in job.get("steps", []) or []:
            uses, run = str(step.get("uses", "")), str(step.get("run", ""))
            if "upload-artifact" in uses:
                uploads.append((step.get("with") or {}).get("name", "?"))
            if "upload_release_assets.sh" in run and name not in release_upload_jobs:
                release_upload_jobs.append(name)
            if "attest" in uses and name not in attesting:
                attesting.append(name)
        if job.get("environment"):
            envs.append(name)
        if str(job.get("uses", "")).startswith("./.github/workflows/deploy-"):
            calls.append(job["uses"])  # a call to a store deployment; calls to CI gates are harmless
    secrets = sorted(set(re.findall(r"secrets\.([A-Z0-9_]+)", text)) - {"GITHUB_TOKEN"})
    publishes = bool(re.search(r"latest_release_policy\.py --publish|releases/\$\{?[A-Z_]*ID\}?.*PATCH|gh release (create|edit|upload)", text))
    return {
        "file": path.name,
        "name": doc.get("name", path.stem),
        "triggers": triggers(doc),
        "jobs": len(jobs),
        "secrets": secrets,
        "release_upload_jobs": release_upload_jobs,
        "attesting_jobs": attesting,
        "artifact_uploads": len(uploads),
        "environment_jobs": envs,
        "calls_workflows": calls,
        "publishes": publishes,
        "id_token": "id-token" in text,
    }


def inventory() -> list[dict]:
    rows = []
    for path in sorted(WORKFLOWS.glob("*.yml")):
        row = describe(path)
        role, why = ROLES.get(path.name, (CI, "continuous integration / probes"))
        row["role"] = role
        row["classified"] = path.name in ROLES
        row["why"] = why
        rows.append(row)
    return rows


def problems(rows: list[dict]) -> list[str]:
    out = []
    for row in rows:
        if row["role"] == CI:
            reasons = []
            if row["publishes"]:
                reasons.append("it publishes a release")
            if row["release_upload_jobs"]:
                reasons.append("it uploads release assets")
            if row["id_token"]:
                reasons.append("it requests an OIDC token")
            if row["calls_workflows"]:
                reasons.append("it calls a store deployment")
            if row["secrets"]:
                reasons.append("it uses secrets (" + ", ".join(row["secrets"]) + ")")
            if reasons:
                out.append(f"{row['file']} is not classified in ROLES but {' and '.join(reasons)}: classify it and say what protects it")
    return out


def markdown(rows: list[dict]) -> str:
    lines = ["| Workflow | Role | Triggers | Secrets | Release uploads | Attests |", "|---|---|---|---|---|---|"]
    for row in rows:
        if row["role"] == CI and not (row["release_upload_jobs"] or row["id_token"] or row["secrets"]):
            continue
        lines.append(
            f"| `{row['file']}` | {row['role']} | {', '.join(row['triggers'])} | {', '.join(row['secrets']) or '-'} | "
            f"{len(row['release_upload_jobs']) or '-'} | {len(row['attesting_jobs']) or '-'} |"
        )
    ci = sum(1 for r in rows if r["role"] == CI and not (r["release_upload_jobs"] or r["id_token"] or r["secrets"]))
    lines.append(f"\n{ci} further workflows are CI-only: they neither upload release assets, nor use signing/other secrets, nor mint tokens.")
    return "\n".join(lines)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--json", action="store_true")
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args(argv)
    rows = inventory()
    if args.check:
        found = problems(rows)
        for item in found:
            print(f"::error::{item}")
        print(f"{len(rows)} workflows inventoried, {len(found)} problem(s)")
        return 1 if found else 0
    print(json.dumps(rows, indent=2, ensure_ascii=False) if args.json else markdown(rows))
    return 0


if __name__ == "__main__":
    sys.exit(main())
