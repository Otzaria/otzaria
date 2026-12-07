#!/usr/bin/env python3
"""Owner tool: the repository settings that the release security depends on.

  plan    read-only: what `apply` would change (the default; changes nothing)
  apply   make the changes. Idempotent: every step looks at the current state first, so it can be
          re-run after a partial failure (a network error, a missing permission) and finishes the job.
  verify  read-only check of the finished state; exit status 1 when something REQUIRED is missing.

Run with `gh` logged in as a repository ADMIN:

  python tool/signing/scripts/configure_repository.py plan   --reviewer LOGIN
  python tool/signing/scripts/configure_repository.py apply  --reviewer LOGIN
  python tool/signing/scripts/configure_repository.py verify

What it configures (names of secrets are checked, values are never read or written here: use
set_signing_secrets.sh, which streams them from files):

  1. Environment `production-signing`: the only place the production signing secrets live; reachable
     only from the dev branch. A release may use required reviewers or run unattended.
  2. A tag ruleset that stops published release tags from being moved or deleted.
  3. Immutable releases only with --enable-immutable-releases. Locking release assets prevents the
     library reconciliation workflow from refreshing the signed assistant manifest after publication.
     Blocked until the library metadata is separated: docs/security/library-sync-immutable.md.
  4. The owner's switch, the repository variable SIGNING_USE_PRODUCTION_ENVIRONMENT=true: the release workflow
     uses the environment (and so reaches the production keys) only once it is "true". It is set ONLY after
     the secrets are in the environment, never before, so a half-configured repository cannot lose its signing.
  5. Checks (no change): leftover test-mode variables, the secrets exist, CODEOWNERS covers the signing paths, and dev requires
     review by code owners. These depend on what the organisation can do and who the owners are, so the
     tool reports them and never invents names.
"""
from __future__ import annotations

import argparse
import base64
import json
import subprocess
import sys
from dataclasses import dataclass, field

ENVIRONMENT = "production-signing"
BRANCHES = ("dev",)
RULESET_NAME = "otzaria-release-tags"
SWITCH_VARIABLE = "SIGNING_USE_PRODUCTION_ENVIRONMENT"
# Variables of the test setup that the release workflow no longer reads (the signing mode comes from the run's
# inputs); one left in the official repository only misleads.
STALE_VARIABLES = ("SIGNING_ENVIRONMENT", "SIGNING_TEST_FINGERPRINTS_WINDOWS", "SIGNING_TEST_FINGERPRINTS_MACOS",
                   "SIGNING_TEST_FINGERPRINTS_LINUX_RPM", "SIGNING_TEST_FINGERPRINTS_RELEASE_MANIFEST",
                   "SIGNING_TEST_FINGERPRINTS_ANDROID", "ATTESTATIONS")
REQUIRED_SECRETS = (
    "WINDOWS_SIGNING_PFX_BASE64", "WINDOWS_SIGNING_PFX_PASSWORD",
    "MACOS_SIGNING_P12_BASE64", "MACOS_SIGNING_P12_PASSWORD",
    "RELEASE_GPG_PRIVATE_SUBKEY", "RELEASE_GPG_PASSPHRASE",
    "LINUX_RPM_SIGNING_KEY", "LINUX_RPM_SIGNING_PASSPHRASE",
)
CODEOWNERS_PATHS = ("/.github/workflows/", "/.github/actions/", "/tool/signing/", "/tool/release/", "/docs/security/", "/lib/update/")
# Repository role "admin" (5) may bypass the tag rules: nobody else can move or delete a release tag.
ADMIN_ROLE_ID = 5


class GhError(Exception):
    def __init__(self, message: str, status: int | None = None):
        super().__init__(message)
        self.status = status


class Gh:
    """The `gh api` calls this tool makes. A test double replaces this class."""

    def get(self, path: str):
        result = subprocess.run(["gh", "api", path], capture_output=True)
        if result.returncode != 0:
            text = result.stderr.decode("utf-8", "replace").strip()
            raise GhError(text, 404 if "404" in text or "Not Found" in text else None)
        out = result.stdout.decode("utf-8").strip()
        return json.loads(out) if out else {}

    def send(self, method: str, path: str, body: dict | None = None):
        cmd = ["gh", "api", "-X", method, path]
        if body is not None:
            cmd += ["--input", "-"]
        result = subprocess.run(cmd, input=json.dumps(body).encode() if body is not None else None, capture_output=True)
        if result.returncode != 0:
            raise GhError(result.stderr.decode("utf-8", "replace").strip())
        out = result.stdout.decode("utf-8").strip()
        return json.loads(out) if out else {}


@dataclass
class Step:
    name: str
    state: str  # ok | change | missing | warn
    detail: str = ""
    apply: object = None  # callable performing the change

    def line(self) -> str:
        mark = {"ok": "ok     ", "change": "CHANGE ", "missing": "MISSING", "warn": "warn   "}[self.state]
        return f"{mark} {self.name}" + (f" - {self.detail}" if self.detail else "")


@dataclass
class Plan:
    steps: list[Step] = field(default_factory=list)

    def add(self, *args, **kwargs) -> Step:
        step = Step(*args, **kwargs)
        self.steps.append(step)
        return step

    @property
    def pending(self) -> list[Step]:
        return [s for s in self.steps if s.state == "change"]

    @property
    def blocking(self) -> list[Step]:
        return [s for s in self.steps if s.state == "missing"]


def _maybe(gh: Gh, path: str):
    try:
        return gh.get(path)
    except GhError as error:
        if error.status == 404:
            return None
        raise


def inspect_state(gh: Gh, repo: str, reviewers: list[str], restrict_tag_creation: bool = False,
                  no_reviewers: bool = False, *, enable_immutable_releases: bool = False,
                  environment: str = ENVIRONMENT, environment_only: bool = False) -> Plan:
    plan = Plan()
    base = f"repos/{repo}"

    # 1. the environment ---------------------------------------------------------------------------------------
    env_path = f"{base}/environments/{environment}"
    env = _maybe(gh, env_path)
    current_reviewers = [
        {"type": r["type"], "id": r["reviewer"]["id"]}
        for rule in (env or {}).get("protection_rules", []) if rule.get("type") == "required_reviewers"
        for r in rule.get("reviewers", [])
    ]
    wanted = current_reviewers
    if reviewers or no_reviewers:
        wanted = [{"type": "User", "id": gh.get(f"users/{login}")["id"]} for login in reviewers]
    policy = (env or {}).get("deployment_branch_policy") or {}
    env_ok = policy.get("custom_branch_policies") is True and (
        {(r["type"], r["id"]) for r in wanted} == {(r["type"], r["id"]) for r in current_reviewers})
    if env_ok:
        plan.add(f"environment {environment}", "ok")
    else:
        plan.add(f"environment {environment}", "change", "reviewers or branch policy differ" if env else "does not exist",
                 lambda: _put_environment(gh, env_path, wanted))
    if not wanted and not no_reviewers:
        plan.add("required reviewers", "warn", "none: any run on dev may use the keys unattended (pass --reviewer, or --no-reviewers to accept this)")

    policies_path = f"{env_path}/deployment-branch-policies"
    policies = _deployment_policies(gh, policies_path) if policy.get("custom_branch_policies") else []
    has_dev = any(p["type"] == "branch" and p["name"] == "dev" for p in policies)
    extras = [p for p in policies if (p["type"], p["name"]) != ("branch", "dev")]
    if has_dev:
        plan.add("deployment policy branch:dev", "ok")
    else:
        plan.add("deployment policy branch:dev", "change", "missing",
                 lambda: gh.send("POST", policies_path, {"name": "dev", "type": "branch"}))
    for extra in extras:
        # Keep at least one policy installed, even if the POST above fails.
        name = f"deployment policy {extra['type']}:{extra['name']}"
        if has_dev:
            plan.add(name, "change", "remove access to production signing",
                     lambda pid=extra["id"]: gh.send("DELETE", f"{policies_path}/{pid}"))
        else:
            plan.add(name, "warn", "will remove after GitHub confirms the dev policy")

    if environment_only:
        return plan

    # 2. tag ruleset ---------------------------------------------------------------------------------------------
    rulesets = gh.get(f"{base}/rulesets") or []
    found = next((r for r in rulesets if r.get("name") == RULESET_NAME), None)
    if found is None:
        plan.add(f"tag ruleset {RULESET_NAME}", "change", "published release tags can still be moved or deleted",
                 lambda: gh.send("POST", f"{base}/rulesets", _ruleset_body(restrict_tag_creation)))
    elif found.get("enforcement") != "active":
        plan.add(f"tag ruleset {RULESET_NAME}", "change", f"enforcement is {found.get('enforcement')}",
                 lambda: gh.send("PUT", f"{base}/rulesets/{found['id']}", _ruleset_body(restrict_tag_creation)))
    else:
        plan.add(f"tag ruleset {RULESET_NAME}", "ok")

    # 3. immutable releases ------------------------------------------------------------------------------------------
    if enable_immutable_releases:
        immutable = _maybe(gh, f"{base}/immutable-releases")
        if (immutable or {}).get("enabled") is True:
            plan.add("immutable releases", "ok")
        else:
            plan.add("immutable releases", "change", "blocks library metadata refresh after publication",
                     lambda: gh.send("PUT", f"{base}/immutable-releases"))
    else:
        immutable = _maybe(gh, f"{base}/immutable-releases")
        if (immutable or {}).get("enabled") is True:
            plan.add("immutable releases", "warn", "enabled, but the library sync replaces assets of published releases and will fail: "
                     f"turn it off (gh api -X DELETE repos/{repo}/immutable-releases) until the metadata is separated (docs/security/library-sync-immutable.md)")
        else:
            plan.add("immutable releases", "ok", "deliberately NOT enabled: blocked until the library metadata is separated (docs/security/library-sync-immutable.md)")

    # 4. checks that never change anything ------------------------------------------------------------------------------
    names = {s["name"] for s in ((_maybe(gh, f"{base}/environments/{ENVIRONMENT}/secrets") or {}).get("secrets", []))} if env is not None else set()
    missing = [n for n in REQUIRED_SECRETS if n not in names]
    if missing:
        plan.add("production signing secrets", "missing", "not set in the environment: " + ", ".join(missing) + " (set_signing_secrets.sh)")
    else:
        plan.add("production signing secrets", "ok")
    plan.steps.extend(_switch_steps(gh, repo, secrets_ready=not missing, refs_ready=env_ok and has_dev and not extras))
    plan.steps.extend(_stale_variable_steps(gh, repo))
    plan.steps.extend(_codeowners_steps(gh, repo))
    plan.steps.extend(_branch_steps(gh, repo))
    return plan


def _deployment_policies(gh: Gh, path: str) -> list[dict]:
    policies = []
    page = 1
    while True:
        result = gh.get(f"{path}?per_page=100&page={page}")
        chunk = result["branch_policies"]
        policies.extend(chunk)
        if not chunk or len(policies) >= result["total_count"]:
            return policies
        page += 1


def _switch_steps(gh: Gh, repo: str, *, secrets_ready: bool, refs_ready: bool) -> list[Step]:
    path = f"repos/{repo}/actions/variables"
    current = _maybe(gh, f"{path}/{SWITCH_VARIABLE}")
    if current is not None and current.get("value") == "true":
        return [Step(f"variable {SWITCH_VARIABLE}", "ok")]
    if not secrets_ready:
        return [Step(f"variable {SWITCH_VARIABLE}", "warn", "not enabled yet: it is set only after the secrets are in the environment (re-run apply)")]
    if not refs_ready:
        return [Step(f"variable {SWITCH_VARIABLE}", "warn", "waiting for GitHub to confirm the dev-only environment")]
    body = {"name": SWITCH_VARIABLE, "value": "true"}
    if current is None:
        return [Step(f"variable {SWITCH_VARIABLE}", "change", "the release workflow does not use the environment yet",
                     lambda: gh.send("POST", path, body))]
    return [Step(f"variable {SWITCH_VARIABLE}", "change", f"is {current.get('value')!r}, must be 'true'",
                 lambda: gh.send("PATCH", f"{path}/{SWITCH_VARIABLE}", body))]


def _stale_variable_steps(gh: Gh, repo: str) -> list[Step]:
    present = {v.get("name") for v in ((_maybe(gh, f"repos/{repo}/actions/variables") or {}).get("variables", []))}
    return [Step(f"variable {name}", "warn", f"is set but unused by the release workflow: gh variable delete {name} --repo {repo}")
            for name in STALE_VARIABLES if name in present]


def _put_environment(gh: Gh, env_path: str, reviewers: list[dict]):
    body = {
        "wait_timer": 0,
        "prevent_self_review": False,
        "reviewers": reviewers,
        "deployment_branch_policy": {"protected_branches": False, "custom_branch_policies": True},
    }
    return gh.send("PUT", env_path, body)


def _ruleset_body(restrict_creation: bool) -> dict:
    rules = [{"type": "deletion"}, {"type": "update"}, {"type": "non_fast_forward"}]
    if restrict_creation:
        rules.append({"type": "creation"})
    return {
        "name": RULESET_NAME, "target": "tag", "enforcement": "active",
        "conditions": {"ref_name": {"include": ["~ALL"], "exclude": []}},
        "bypass_actors": [{"actor_id": ADMIN_ROLE_ID, "actor_type": "RepositoryRole", "bypass_mode": "always"}],
        "rules": rules,
    }


def _codeowners_steps(gh: Gh, repo: str) -> list[Step]:
    for path in (".github/CODEOWNERS", "CODEOWNERS", "docs/CODEOWNERS"):
        document = _maybe(gh, f"repos/{repo}/contents/{path}")
        if document is not None:
            text = base64.b64decode(document.get("content", "")).decode("utf-8", "replace")
            lines = [l.split()[0] for l in text.splitlines() if l.strip() and not l.lstrip().startswith("#") and len(l.split()) >= 2]
            missing = [p for p in CODEOWNERS_PATHS if p not in lines]
            if missing:
                return [Step("CODEOWNERS", "warn", "no owner for " + ", ".join(missing))]
            return [Step("CODEOWNERS", "ok")]
    return [Step("CODEOWNERS", "warn", "no CODEOWNERS file: signing and workflow files have no mandatory reviewer (docs/security/CODEOWNERS.proposed)")]


def _branch_steps(gh: Gh, repo: str) -> list[Step]:
    steps = []
    for branch in BRANCHES:
        protection = _maybe(gh, f"repos/{repo}/branches/{branch}/protection")
        reviews = (protection or {}).get("required_pull_request_reviews") or {}
        if reviews.get("require_code_owner_reviews"):
            steps.append(Step(f"branch {branch}", "ok"))
            continue
        rules = gh.get(f"repos/{repo}/rules/branches/{branch}")
        if any(r["type"] == "pull_request" and r.get("parameters", {}).get("require_code_owner_review")
               for r in rules):
            steps.append(Step(f"branch {branch}", "ok"))
        else:
            steps.append(Step(f"branch {branch}", "warn", "code owner review is not required"))
    return steps


def run(gh: Gh, repo: str, command: str, reviewers: list[str], *, restrict_tag_creation=False, no_reviewers=False,
        enable_immutable_releases=False, environment=ENVIRONMENT, environment_only=False, out=print) -> int:
    def inspect():
        return inspect_state(gh, repo, reviewers, restrict_tag_creation, no_reviewers,
                             enable_immutable_releases=enable_immutable_releases,
                             environment=environment, environment_only=environment_only)

    plan = inspect()
    for step in plan.steps:
        out(step.line())
    if command == "plan":
        out(f"{len(plan.pending)} change(s) pending; nothing was changed.")
        return 0
    if command == "verify":
        problems = [s for s in plan.steps if s.state in ("change", "missing")]
        out("VERIFIED" if not problems else f"NOT READY: {len(problems)} item(s) above")
        return 1 if problems else 0
    failed = 0
    done: set[str] = set()
    # A later step can become possible only after an earlier one (the switch needs the environment's secrets, which are
    # visible only once the environment exists): look again after each round, at most three rounds.
    for _ in range(3):
        todo = [s for s in plan.pending if s.name not in done]
        if not todo:
            break
        for step in todo:
            done.add(step.name)
            try:
                step.apply()
                out(f"done    {step.name}")
            except GhError as error:
                failed += 1
                out(f"FAILED  {step.name}: {error}")
                out("        re-run `apply` after fixing the cause: the steps already done are skipped.")
        plan = inspect()
    after = inspect()
    left = [s for s in after.steps if s.state == "change"]
    out("applied; verification pass:" if not left else f"applied with {len(left)} step(s) still pending:")
    for step in after.steps:
        out("  " + step.line())
    return 1 if failed or left else 0


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("command", choices=("plan", "apply", "verify"))
    parser.add_argument("--repo", default="Otzaria/otzaria")
    reviewers = parser.add_mutually_exclusive_group()
    reviewers.add_argument("--reviewer", action="append", default=[], help="GitHub login allowed to approve use of the keys (repeatable)")
    reviewers.add_argument("--no-reviewers", action="store_true", help="configure unattended signing without required reviewers")
    parser.add_argument("--restrict-tag-creation", action="store_true", help="also stop non-admins from creating tags (the release workflow's token is then NOT exempt: use only with an exemption for it)")
    parser.add_argument("--enable-immutable-releases", action="store_true",
                        help="also lock published assets; prevents library metadata refresh")
    parser.add_argument("--environment-only", action="store_true", help="configure only the deployment environment and its refs")
    parser.add_argument("--environment", default=ENVIRONMENT, help="environment name for --environment-only")
    args = parser.parse_args(argv)
    if args.environment != ENVIRONMENT and not args.environment_only:
        parser.error("--environment requires --environment-only")
    try:
        return run(Gh(), args.repo, args.command, args.reviewer, restrict_tag_creation=args.restrict_tag_creation, no_reviewers=args.no_reviewers,
                   enable_immutable_releases=args.enable_immutable_releases, environment=args.environment, environment_only=args.environment_only)
    except GhError as error:
        print(f"error: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
