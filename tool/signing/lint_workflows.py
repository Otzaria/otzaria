#!/usr/bin/env python3
"""Security lint for GitHub workflows that touch signing material.

usage: python3 tool/signing/lint_workflows.py [--workflows DIR]
requires: PyYAML==6.0.2

Rules (each a finding that fails the check):
  secret-scope     signing secrets only in reviewed release workflows, never in a workflow that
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

import yaml

WORKFLOWS = Path(__file__).resolve().parents[2] / ".github" / "workflows"
SECRET_NAME = r"(?:WINDOWS_SIGNING_\w+|MACOS_SIGNING_\w+|LINUX_RPM_SIGNING_\w+|RELEASE_GPG_\w+)"
SIGNING_SECRET = re.compile(rf"\bsecrets(?:\s*\.\s*{SECRET_NAME}|\s*\[\s*'{SECRET_NAME}'\s*\])", re.I)
# The only way a secret may appear outside a signing script's env: a presence test (`SIGN_X: ${{ secrets.X != '' }}`),
# optionally for a manual run and optionally OR-ed with the signing-validation switch (whose keys are not secrets).
SECRET_PRESENCE = re.compile(
    rf"(?: {{6}}| {{10}})(?:SIGN|HAVE)_[A-Z_]+: \$\{{\{{ (?:github\.event_name == 'workflow_dispatch' && )?"
    rf"(?:secrets\.{SECRET_NAME} != ''|\(inputs\.signing_validation == true \|\| secrets\.{SECRET_NAME} != ''\)) \}}\}}"
)
LIBRARY_SYNC = "library-release-sync.yml"
LIBRARY_LEDGER = "library-ledger.yml"
SECRET_FILES = {"build-and-announce.yml", LIBRARY_SYNC, LIBRARY_LEDGER}
LEDGER_PLAN_CONDITION = (
    "github.repository == 'Otzaria/otzaria' && github.ref == 'refs/heads/dev' && "
    "vars.OTZARIA_LIBRARY_METADATA == 'true'"
)
LEDGER_PUBLISH_CONDITION = (
    "needs.plan.outputs.issue == 'true' && " + LEDGER_PLAN_CONDITION +
    " && vars.SIGNING_USE_PRODUCTION_ENVIRONMENT == 'true'"
)
LIBRARY_SYNC_EVENTS = {"schedule", "workflow_dispatch", "release"}
LIBRARY_PLAN_CONDITION = "needs.reconcile.outputs.refresh == 'true' || needs.reconcile.outputs.repair == 'true'"
LIBRARY_REFRESH_CONDITION = (
    "(needs.reconcile.outputs.refresh == 'true' || needs.reconcile.outputs.repair == 'true') && "
    "needs.plan_refresh.outputs.needed == 'true' && "
    "(needs.reconcile.outputs.signed == 'false' || "
    "(needs.reconcile.outputs.signed == 'true' && github.ref == 'refs/heads/dev' && "
    "vars.SIGNING_USE_PRODUCTION_ENVIRONMENT == 'true'))"
)
LIBRARY_ENVIRONMENT = "${{ needs.reconcile.outputs.signed == 'true' && 'production-signing' || '' }}"
MANIFEST_SECRETS = {
    key: f"${{{{ needs.reconcile.outputs.signed == 'true' && secrets.{key} || '' }}}}"
    for key in ("RELEASE_GPG_PRIVATE_SUBKEY", "RELEASE_GPG_PASSPHRASE")
}
MANIFEST_COMMAND = (
    'python3 tool/release/refresh_release_metadata.py \\\n'
    '  "$RUNNER_TEMP/assistant-refresh/release.json" "$RUNNER_TEMP/assistant-refresh"'
)
SEMANTIC_REFRESH_CONDITION = "needs.reconcile.outputs.semantic_refresh == 'true'"
SEMANTIC_PLAN_CONDITION = (
    SEMANTIC_REFRESH_CONDITION + " && needs.reconcile.outputs.index_append != 'true' && "
    "needs.reconcile.outputs.append_pending != 'true' && needs.reconcile.outputs.repair != 'true'"
)
REPAIR_CONDITION = "needs.reconcile.outputs.repair == 'true'"
REPAIR_COMMAND = MANIFEST_COMMAND.replace("assistant-refresh", "assistant-repair")
INDEX_APPEND_CONDITION = ("needs.reconcile.outputs.index_append == 'true' || "
                          "needs.reconcile.outputs.append_pending == 'true'")
INDEX_APPEND_COMMAND = (
    'python3 tool/release/publish_deferred_library_index.py prepare \\\n'
    '  "$APP_TAG" "$LIBRARY_TAG" "$RUNNER_TEMP/index-append"'
)
CHECKOUT_ACTIONS = {
    "actions/checkout@v7.0.1",
    "actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1",
}
SIGNING_SCRIPTS = ("tool/signing/", "tool/release/refresh_release_metadata.py",
                   "tool/release/publish_deferred_library_index.py",
                   "tool/release/ledger/ledger_sync.py")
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


class _WorkflowLoader(yaml.BaseLoader):
    """Keep the workflow key 'on' as a string and reject ambiguous mappings."""

    def compose_node(self, parent, index):
        if self.check_event(yaml.AliasEvent):
            raise yaml.YAMLError("YAML aliases need signing policy review")
        return super().compose_node(parent, index)

    def construct_mapping(self, node, deep=False):
        mapping = super().construct_mapping(node, deep=deep)
        if len(mapping) != len(node.value) or "<<" in mapping:
            raise yaml.YAMLError("duplicate or merge key")
        return mapping


def _secret_references(value):
    if isinstance(value, dict):
        for key, item in value.items():
            yield from _secret_references(key)
            yield from _secret_references(item)
    elif isinstance(value, list):
        for item in value:
            yield from _secret_references(item)
    elif any(re.search(r"\bsecrets\b", expression, re.I)
             for expression in re.findall(r"\$\{\{.*?\}\}", value, re.S)):
        yield value


def _trusted_checkout(step, *, condition=None, **options):
    return (str(step.get("uses")) in CHECKOUT_ACTIONS
            and step.keys() <= {"name", "uses", "with", "if"}
            and step.get("if") == condition
            and step.get("with") == {"persist-credentials": "false", **options})


def _model_checkout(step, condition):
    return (step.get("if") in (None, condition)
            and _trusted_checkout(step, condition=step.get("if"),
                                  ref="${{ needs.reconcile.outputs.app_sha }}",
                                  path="released-app", **{"sparse-checkout": "assets/semantic"}))


def _manifest_signer(step):
    if (step.keys() - {"name", "env", "run", "if"} or not isinstance(step.get("run"), str)
            or step.get("if") not in (None, SEMANTIC_REFRESH_CONDITION)):
        return False
    production = {**MANIFEST_SECRETS, "SIGNING_ENVIRONMENT": "production"}
    return step["run"].rstrip("\n") == MANIFEST_COMMAND and step.get("env") == production


def _repair_signer(step):
    production = {**MANIFEST_SECRETS, "SIGNING_ENVIRONMENT": "production"}
    return (not step.keys() - {"name", "env", "run", "if"}
            and step.get("if") == REPAIR_CONDITION
            and isinstance(step.get("run"), str)
            and step["run"].rstrip("\n") == REPAIR_COMMAND
            and step.get("env") == production)


def _index_append_signer(step):
    production = {**MANIFEST_SECRETS, "SIGNING_ENVIRONMENT": "production"}
    return (not step.keys() - {"name", "id", "env", "run", "if"}
            and step.get("id") == "index_append"
            and step.get("if") == INDEX_APPEND_CONDITION
            and isinstance(step.get("run"), str)
            and step["run"].rstrip("\n") == INDEX_APPEND_COMMAND
            and step.get("env") == production)


def _checkout_steps(steps):
    return [step for step in steps if str(step.get("uses", "")).lower().startswith("actions/checkout@")]


def _lint_library_sync(text: str) -> list[Finding]:
    try:
        workflow = yaml.load(text, Loader=_WorkflowLoader)
        events = workflow["on"]
        reconcile = workflow["jobs"]["reconcile"]
        refresh = workflow["jobs"]["refresh_assistant"]
        plan = workflow["jobs"]["plan_refresh"]
        plan_steps = plan["steps"]
        reconcile_steps = reconcile["steps"]
        steps = refresh["steps"]
        if (not isinstance(events, dict) or not isinstance(steps, list)
                or not isinstance(reconcile_steps, list)
                or not isinstance(plan_steps, list)
                or not all(isinstance(step, dict) for step in reconcile_steps + steps + plan_steps)):
            raise ValueError("unexpected workflow structure")
    except (yaml.YAMLError, KeyError, TypeError, ValueError):
        return [Finding("secret-scope", LIBRARY_SYNC, "cannot verify library release sync structure")]

    findings = []
    if (not events or not events.keys() <= LIBRARY_SYNC_EVENTS
            or ("release" in events and events["release"] != {"types": ["published", "edited"]})
            or reconcile.get("if") != "github.repository == 'Otzaria/otzaria'"
            or refresh.get("needs") != ["reconcile", "plan_refresh"]
            or refresh.get("if") != LIBRARY_REFRESH_CONDITION
            or refresh.get("environment") != LIBRARY_ENVIRONMENT):
        findings.append(Finding("secret-scope", LIBRARY_SYNC, "uses unreviewed triggers or repository context"))

    # The planning job decides before the signing environment: it may read and compute, never sign or write.
    if (plan.get("needs") != "reconcile" or plan.get("if") != LIBRARY_PLAN_CONDITION
            or "environment" in plan or plan.get("permissions") != {"contents": "read"}
            or "defaults" in plan or any("secrets" in str(step) for step in plan_steps)
            or [step for step in plan_steps if _trusted_checkout(step, ref="dev")] != plan_steps[:1]
            or len(_checkout_steps(plan_steps)) != 2
            or not _model_checkout(_checkout_steps(plan_steps)[1], SEMANTIC_PLAN_CONDITION)):
        findings.append(Finding("secret-scope", LIBRARY_SYNC, "the planning job must run before the environment, read-only and without secrets"))

    checkouts = _checkout_steps(steps)
    if (len(_checkout_steps(reconcile_steps)) != 1 or not _trusted_checkout(reconcile_steps[0], ref="dev")
            or len(checkouts) != 2 or checkouts[0] != steps[0]
            or not _trusted_checkout(checkouts[0], ref="dev")
            or not _model_checkout(checkouts[1], SEMANTIC_REFRESH_CONDITION)
            or any("defaults" in scope for scope in (workflow, reconcile, refresh))):
        findings.append(Finding("secret-scope", LIBRARY_SYNC, "does not use the reviewed dev and data-only checkouts"))

    signer_steps = [step for step in steps if _manifest_signer(step)]
    append_steps = [step for step in steps if _index_append_signer(step)]
    repair_steps = [step for step in steps if _repair_signer(step)]
    expected = Counter({value: 1 + len(append_steps) + len(repair_steps) for value in MANIFEST_SECRETS.values()})
    dispatch = "${{ secrets.SEFORIM_LIBRARY_DISPATCH_TOKEN }}"
    for step in reconcile_steps:
        env = step.get("env")
        if (step.get("run") == "python3 tool/release/sync_library_release.py"
                and isinstance(env, dict) and env.get("SEFORIM_LIBRARY_DISPATCH_TOKEN") == dispatch):
            expected[dispatch] = 1
    if (len(signer_steps) != 1 or len(append_steps) > 1 or len(repair_steps) > 1 or len(checkouts) != 2
            or any(steps.index(step) < steps.index(checkouts[1]) for step in signer_steps + append_steps)
            or Counter(_secret_references(workflow)) != expected):
        findings.append(Finding("secret-use", LIBRARY_SYNC, "expected the two manifest secrets only in the reviewed metadata signer steps"))
    return findings


def _lint_library_ledger(text: str) -> list[Finding]:
    """The planner has no credentials; only the reviewed dev publisher gets keys."""
    try:
        workflow = yaml.load(text, Loader=_WorkflowLoader)
        events = workflow["on"]
        jobs = workflow["jobs"]
        plan, dispatch, publish = (jobs[name] for name in ("plan", "dispatch", "publish"))
        if (not isinstance(events, dict) or set(jobs) != {"plan", "dispatch", "publish"}
                or not all(isinstance(job.get("steps"), list) for job in (plan, dispatch, publish))
                or not all(isinstance(step, dict) for job in (plan, dispatch, publish)
                           for step in job["steps"])):
            raise ValueError("unexpected workflow structure")
    except (yaml.YAMLError, KeyError, TypeError, ValueError):
        return [Finding("secret-scope", LIBRARY_LEDGER, "cannot verify scoped metadata workflow structure")]

    findings = []
    if (set(events) != {"workflow_call", "workflow_dispatch", "schedule"}
            or any(events[name] not in ("", None) for name in ("workflow_call", "workflow_dispatch"))
            or workflow.get("permissions") != {"contents": "read"}
            or plan.get("if") != LEDGER_PLAN_CONDITION
            or publish.get("if") != LEDGER_PUBLISH_CONDITION
            or dispatch.get("if") != "needs.plan.outputs.requests == 'true'"
            or publish.get("needs") != "plan" or dispatch.get("needs") != "plan"
            or publish.get("environment") != "production-signing"
            or any("environment" in job for job in (plan, dispatch))
            or publish.get("concurrency") != {"group": "publish-release", "cancel-in-progress": "false", "queue": "max"}
            or dispatch.get("concurrency") != {"group": "reconcile-released-library-data-dispatch", "cancel-in-progress": "false"}
            or any("defaults" in scope for scope in (workflow, plan, dispatch, publish))
            or "env" in workflow or "env" in dispatch or "env" in publish
            or plan.get("env") != {"GH_TOKEN": "${{ github.token }}", "SIGNING_ENVIRONMENT": "production"}
            or any("continue-on-error" in job for job in (plan, dispatch, publish))
            or any("permissions" in job for job in (plan, dispatch, publish))):
        findings.append(Finding("secret-scope", LIBRARY_LEDGER, "unreviewed trigger, signing route, permissions or writer serialization"))

    for name, job in (("plan", plan), ("dispatch", dispatch), ("publish", publish)):
        steps = job["steps"]
        checkouts = _checkout_steps(steps)
        if (not steps or len(checkouts) != 1 or checkouts[0] != steps[0]
                or not _trusted_checkout(steps[0], ref="dev")):
            findings.append(Finding("secret-scope", LIBRARY_LEDGER, f"{name} must execute only the reviewed dev checkout"))
        if name != "plan":
            downloads = [step for step in steps if str(step.get("uses", "")).startswith("actions/download-artifact@")]
            if (len(downloads) != 1 or downloads[0].get("with") != {
                    "name": "library-ledger-plan", "digest-mismatch": "error"}):
                findings.append(Finding("secret-scope", LIBRARY_LEDGER, f"{name} must use its own digest-checked plan artifact"))

    expected_env = {
        "GH_TOKEN": "${{ secrets.LIBRARY_LEDGER_PUBLISH_TOKEN }}",
        "RELEASE_GPG_PRIVATE_SUBKEY": "${{ secrets.RELEASE_GPG_PRIVATE_SUBKEY }}",
        "RELEASE_GPG_PASSPHRASE": "${{ secrets.RELEASE_GPG_PASSPHRASE }}",
        "LEDGER_PUBLIC_KEY_FILE": "${{ github.workspace }}/tool/signing/keys/otzaria-release-signing-key.asc",
        "SIGNING_ENVIRONMENT": "production",
    }
    signer = [step for step in publish["steps"]
              if step.get("run") == "python3 tool/release/ledger/ledger_sync.py publish --file ledger-plan.json"
              and step.keys() <= {"name", "env", "run"} and step.get("env") == expected_env]
    dispatch_secret = "${{ secrets.SEFORIM_LIBRARY_DISPATCH_TOKEN }}"
    dispatcher = [step for step in dispatch["steps"]
                  if step.get("run") == "python3 tool/release/ledger/ledger_sync.py dispatch --file ledger-plan.json"
                  and step.keys() <= {"name", "env", "run"}
                  and step.get("env") == {"GH_TOKEN": "${{ github.token }}",
                                          "SEFORIM_LIBRARY_DISPATCH_TOKEN": dispatch_secret}]
    expected = Counter(value for value in expected_env.values() if "secrets." in value)
    expected[dispatch_secret] = 1
    if (len(signer) != 1 or len(dispatcher) != 1
            or Counter(_secret_references(workflow)) != expected
            or list(_secret_references(plan))):
        findings.append(Finding("secret-use", LIBRARY_LEDGER, "credentials must appear once in their reviewed publisher or dispatcher step"))
    return findings


def _is_signing_step(body: str) -> bool:
    return any(s.rstrip("/") in body for s in SIGNING_SCRIPTS) or SIGNING_SECRET.search(body) is not None or "SIGN_" in body


def _run_section(body: str) -> str:
    match = re.search(r"^        run:(.*)", body, re.S | re.M)
    return match.group(1) if match else ""


def lint_text(name: str, text: str) -> list[Finding]:
    findings = (_lint_library_sync(text) if name == LIBRARY_SYNC else
                _lint_library_ledger(text) if name == LIBRARY_LEDGER else [])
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
        if name not in {LIBRARY_SYNC, LIBRARY_LEDGER} and any(s in run for s in SIGNING_SCRIPTS):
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
    if name in {LIBRARY_SYNC, LIBRARY_LEDGER}:
        return findings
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
