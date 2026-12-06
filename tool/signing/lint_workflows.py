#!/usr/bin/env python3
"""Security lint for GitHub workflows that touch signing material.

usage: python3 tool/signing/lint_workflows.py [--workflows DIR]

Rules (each a finding that fails the check):
  secret-scope     signing secrets only in the release workflow, never in a workflow that
                   also runs for pull requests, forks or workflow_run
  secret-use       a signing secret value is mapped only into the `env:` of a step that
                   runs OUR script (`run:`): never into a third-party action, never inline
  pr-target        pull_request_target only in the reviewed allowlist, and never with a
                   checkout of the pull request's code
  injection        no `${{ ... }}` expression inside the script of a signing step (values
                   reach scripts through env), except job-result enums
  continue         a signing / verification step is never continue-on-error
  trace            no shell tracing or echo of secret variables in signing steps
  key-artifact     no artifact or cache path that can hold key material
  pin              every external action of a release-critical workflow is pinned to a full commit SHA
"""
from __future__ import annotations

import argparse
import re
import sys
from collections import Counter
from dataclasses import dataclass
from pathlib import Path

WORKFLOWS = Path(__file__).resolve().parents[2] / ".github" / "workflows"
SECRET_NAME = r"(?:WINDOWS_SIGNING_\w+|MACOS_SIGNING_\w+|LINUX_RPM_SIGNING_\w+|RELEASE_GPG_\w+)"
SIGNING_SECRET = re.compile(rf"\bsecrets(?:\s*\.\s*{SECRET_NAME}|\s*\[\s*'{SECRET_NAME}'\s*\])", re.I)
# The only way a secret may appear outside a signing script's env: a presence test (`SIGN_X: ${{ secrets.X != '' }}`),
# optionally for a manual run and optionally OR-ed with the signing-validation switch (whose keys are not secrets).
SECRET_PRESENCE = re.compile(
    rf"(?: {{6}}| {{10}})(?:SIGN|HAVE)_[A-Z_]+: \$\{{\{{ (?:github\.event_name == 'workflow_dispatch' && )?"
    rf"(?:secrets\.{SECRET_NAME} != ''|\(inputs\.signing_validation == true \|\| secrets\.{SECRET_NAME} != ''\)) \}}\}}"
)
# build-and-announce.yml builds, signs and publishes. library-release-sync.yml re-signs the assistant metadata of an
# already published release with the production release key (tool/release/refresh_release_metadata.py).
SECRET_FILES = {"build-and-announce.yml", "library-release-sync.yml"}
SIGNING_SCRIPTS = ("tool/signing/", "tool/release/refresh_release_metadata.py")
# Existing, reviewed pull_request_target workflows: they never check out PR code and hold no signing secrets.
PR_TARGET_ALLOWLIST = {"automerge.yml", "pr_labels.yml", "cleanup_pr_caches.yml"}
KEY_PATH = re.compile(r"(\.pfx|\.p12|\.jks|\.keystore|\.gnupg|gnupg|keychain|secret\.asc|signing-key|/keys/)", re.I)
# Workflows that exist to exercise signing with throw-away TEST keys generated inside the run (never secrets).
TEST_KEY_WORKFLOW_WORDS = ("smoke", "e2e", "install", "validation", "verify")
EXTERNAL_USES = re.compile(r"^\s*(?:-\s+)?uses:\s+(?P<action>[A-Za-z0-9_.-]+/[A-Za-z0-9_./-]+)@(?P<ref>[A-Za-z0-9_.\-/]+)\s*(?:#.*)?$")
FULL_SHA = re.compile(r"^[0-9a-f]{40}$")


def _release_critical(name: str) -> bool:
    """Workflows that build, sign, publish or deploy (and the signing workflows themselves)."""
    return name in SECRET_FILES or name.startswith("deploy-") or name.startswith("signing_")


TRACE = re.compile(r"(set\s+-[a-z]*x|-o\s+xtrace|Set-PSDebug\s+-Trace|ACTIONS_STEP_DEBUG)")
SECRET_ECHO = re.compile(r"(echo|printf|Write-Host|Write-Output)[^\n]*(PFX|P12|PASSPHRASE|PASSWORD|SUBKEY|SIGNING_KEY)", re.I)
# Expressions with restricted values are safe to interpolate into a script.
SAFE_EXPRESSION = re.compile(
    r"\$\{\{\s*(?:needs\.[A-Za-z0-9_]+\.result|github\.(?:run_number|run_id|sha|repository))\s*\}\}"
)


@dataclass(frozen=True)
class Finding:
    rule: str
    file: str
    detail: str

    def __str__(self) -> str:
        return f"{self.file}: [{self.rule}] {self.detail}"


def split_steps(text: str) -> list[tuple[str, str]]:
    """(name, text) for every step (6-space indented list item) of every job."""
    parts = re.split(r"^      - (?=name:|uses:|run:)", text, flags=re.M)[1:]
    out = []
    for part in parts:
        # a step ends where the next job or top-level key begins (less indented than a step)
        part = re.split(r"\n(?=  \S|\S)", part, maxsplit=1)[0]
        match = re.match(r"name:\s*(.+)", part)
        out.append((match.group(1).strip() if match else part.split("\n", 1)[0].strip(), part))
    return out


def _is_signing_step(body: str) -> bool:
    return any(s.rstrip("/") in body for s in SIGNING_SCRIPTS) or SIGNING_SECRET.search(body) is not None or "SIGN_" in body


def _run_section(body: str) -> str:
    match = re.search(r"^        run:(.*)", body, re.S | re.M)
    return match.group(1) if match else ""


def lint_text(name: str, text: str) -> list[Finding]:
    findings: list[Finding] = []
    uses_secret = SIGNING_SECRET.search(text) is not None
    on_pr = re.search(r"^  pull_request:", text, re.M) or re.search(r"^  pull_request_target:", text, re.M)
    on_run = re.search(r"^  workflow_run:", text, re.M)

    if _release_critical(name):
        # an action pinned to a tag or a branch can be changed by its owner under a run that holds the keys
        for number, line in enumerate(text.splitlines(), 1):
            m = EXTERNAL_USES.match(line)
            if m and not FULL_SHA.match(m.group("ref")):
                findings.append(Finding("pin", name, f"line {number}: {m.group('action')}@{m.group('ref')} is not pinned to a commit SHA (tool/signing/scripts/pin_actions.py)"))

    if uses_secret and name not in SECRET_FILES:
        findings.append(Finding("secret-scope", name, "uses a signing secret but is not an approved release workflow"))
    if uses_secret and (on_pr or on_run):
        findings.append(Finding("secret-scope", name, "uses signing secrets and also triggers on pull requests / workflow_run"))

    if re.search(r"^  pull_request_target:", text, re.M):
        if name not in PR_TARGET_ALLOWLIST:
            findings.append(Finding("pr-target", name, "pull_request_target is not in the reviewed allowlist"))
        if re.search(r"actions/checkout[^\n]*\n(?:[^\n]*\n){0,6}?[^\n]*ref:[^\n]*(head|pull_request)", text):
            findings.append(Finding("pr-target", name, "pull_request_target checks out the pull request's code"))

    allowed_secrets = Counter(line for line in text.splitlines() if SECRET_PRESENCE.fullmatch(line))
    for step_name, body in split_steps(text):
        label = f"step '{step_name}'"
        run = _run_section(body)
        if any(s in run for s in SIGNING_SCRIPTS):
            env = re.search(r"^        env:\s*\n((?: {10}[^\n]*\n)*)", body, re.M)
            if env:
                allowed_secrets.update(line for line in env[1].splitlines() if SIGNING_SECRET.search(line))
        if _is_signing_step(body):
            for expression in re.findall(r"\$\{\{.*?\}\}", run):
                if not SAFE_EXPRESSION.fullmatch(expression):
                    findings.append(Finding("injection", name, f"{label} puts {expression} inside its script"))
            header = body.split("        run:", 1)[0]
            # An optional artifact's own step may continue on error when its outcome gates the
            # upload (it has an `id:`): a failed signature then means the file is not published.
            if re.search(r"continue-on-error:\s*true", header) and not re.search(r"^        id:", header, re.M):
                findings.append(Finding("continue", name, f"{label} is continue-on-error"))
            traced = [l for l in run.splitlines() if "::add-mask::" not in l]
            smoke = name.startswith("signing_") and any(k in name for k in TEST_KEY_WORKFLOW_WORDS)  # throw-away TEST keys only
            if TRACE.search(run) or (not smoke and SECRET_ECHO.search(chr(10).join(traced))):
                findings.append(Finding("trace", name, f"{label} traces the shell or echoes a secret variable"))
        if re.search(r"(upload-artifact|actions/cache)", body):
            for line in re.findall(r"^\s+path:.*(?:\n\s{12,}.*)*", body, re.M):
                if (uses_secret or "tool/signing" in text) and KEY_PATH.search(line) and "tool/signing" not in line:
                    findings.append(Finding("key-artifact", name, f"{label} uploads/caches a path that can hold key material: {line.strip()[:70]}"))
    for line in text.splitlines():
        if SIGNING_SECRET.search(line):
            if allowed_secrets[line]:
                allowed_secrets[line] -= 1
            else:
                findings.append(Finding("secret-use", name, f"signing secret outside a signing script's env: {line.strip()[:70]}"))
    return findings


def lint(directory: Path = WORKFLOWS) -> list[Finding]:
    findings: list[Finding] = []
    for path in sorted(directory.glob("*.yml")):
        findings += lint_text(path.name, path.read_text(encoding="utf-8"))
    return findings


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--workflows", default=str(WORKFLOWS))
    args = parser.parse_args(argv)
    findings = lint(Path(args.workflows))
    for finding in findings:
        print(f"::error::{finding}")
    print(f"workflow security lint: {len(list(Path(args.workflows).glob('*.yml')))} workflows, {len(findings)} finding(s)")
    return 1 if findings else 0


if __name__ == "__main__":
    sys.exit(main())
