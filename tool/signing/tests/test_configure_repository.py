"""configure_repository.py against an in-memory fake of the GitHub API:

  * `plan` and `verify` never mutate anything (the dry run is reliable);
  * `apply` creates exactly what is missing and a second `apply` changes nothing (idempotent);
  * a failure half-way is reported, the finished steps are kept, and a re-run completes the job;
  * `verify` fails until every REQUIRED item (secrets) exists, and only warns about CODEOWNERS and branch rules.
"""
import base64
import importlib.util
import sys
import unittest
from pathlib import Path

SPEC = importlib.util.spec_from_file_location("configure_repository", Path(__file__).resolve().parents[1] / "scripts" / "configure_repository.py")
C = importlib.util.module_from_spec(SPEC)
sys.modules["configure_repository"] = C  # dataclasses look the module up
SPEC.loader.exec_module(C)


class FakeGh:
    def __init__(self, *, secrets=(), codeowners=None, protection=None, fail_on=()):
        self.env = None
        self.branch_policies = []
        self.rulesets = []
        self.immutable = False
        self.variables = {}
        self.secrets = list(secrets)
        self.codeowners = codeowners
        self.protection = protection or {}
        self.fail_on = set(fail_on)
        self.mutations = []

    def get(self, path):
        if path.startswith("users/"):
            return {"id": {"alice": 11, "bob": 22}[path.split("/")[1]]}
        if path.endswith(f"/environments/{C.ENVIRONMENT}"):
            if self.env is None:
                raise C.GhError("Not Found", 404)
            return self.env
        if path.endswith("/deployment-branch-policies"):
            return {"branch_policies": self.branch_policies}
        if path.endswith("/secrets"):
            return {"secrets": [{"name": n} for n in self.secrets]}
        if "/actions/variables/" in path:
            name = path.rsplit("/", 1)[1]
            if name not in self.variables:
                raise C.GhError("Not Found", 404)
            return {"name": name, "value": self.variables[name]}
        if path.endswith("/actions/variables"):
            return {"variables": [{"name": n, "value": v} for n, v in self.variables.items()]}
        if path.endswith("/rulesets"):
            return list(self.rulesets)
        if path.endswith("/immutable-releases"):
            if not self.immutable:
                raise C.GhError("Not Found", 404)
            return {"enabled": True}
        if "/contents/" in path:
            if self.codeowners is None or not path.endswith(".github/CODEOWNERS"):
                raise C.GhError("Not Found", 404)
            return {"content": base64.b64encode(self.codeowners.encode()).decode()}
        if "/branches/" in path:
            branch = path.split("/branches/")[1].split("/")[0]
            if branch not in self.protection:
                raise C.GhError("Not Found", 404)
            return self.protection[branch]
        raise AssertionError("unexpected GET " + path)

    def send(self, method, path, body=None):
        key = f"{method} {path.split('/', 3)[-1]}"
        if any(f in key for f in self.fail_on):
            raise C.GhError("HTTP 500 (simulated)")
        self.mutations.append(key)
        if method == "PUT" and path.endswith(f"/environments/{C.ENVIRONMENT}"):
            self.env = {"deployment_branch_policy": body["deployment_branch_policy"], "protection_rules": [
                {"type": "required_reviewers", "reviewers": [{"reviewer": {"id": r["id"]}} for r in body["reviewers"]]}] if body["reviewers"] else []}
        elif method == "POST" and path.endswith("/deployment-branch-policies"):
            self.branch_policies.append({"name": body["name"], "type": body["type"]})
        elif method == "POST" and path.endswith("/rulesets"):
            self.rulesets.append({"id": 1, "name": body["name"], "enforcement": body["enforcement"], "rules": body["rules"], "target": body["target"]})
        elif method == "PUT" and path.endswith("/immutable-releases"):
            self.immutable = True
        elif method == "POST" and path.endswith("/actions/variables"):
            self.variables[body["name"]] = body["value"]
        elif method == "PATCH" and "/actions/variables/" in path:
            self.variables[body["name"]] = body["value"]
        return {}


def run(gh, command, reviewers=("alice",), **kw):
    lines = []
    code = C.run(gh, "o/r", command, list(reviewers), out=lines.append, **kw)
    return code, lines


GOOD_CODEOWNERS = "\n".join(f"{p} @someone" for p in C.CODEOWNERS_PATHS) + "\n"
PROTECTED = {b: {"required_pull_request_reviews": {"require_code_owner_reviews": True}} for b in C.BRANCHES}


class ConfigureRepositoryTest(unittest.TestCase):
    def test_plan_changes_nothing_and_lists_everything_missing(self):
        gh = FakeGh()
        code, lines = run(gh, "plan")
        self.assertEqual(code, 0)
        self.assertEqual(gh.mutations, [], "a dry run must not mutate")
        text = "\n".join(lines)
        for needle in ("environment production-signing", "tag ruleset", "immutable releases", "deployment policy branch:dev",
                       "deployment policy tag:*", "production signing secrets", "CODEOWNERS"):
            self.assertIn(needle, text)
        self.assertIn("nothing was changed", lines[-1])

    def test_the_environment_switch_is_set_only_after_the_secrets_exist(self):
        gh = FakeGh()
        code, lines = run(gh, "apply")
        self.assertEqual(gh.variables, {}, "no secrets yet: the workflow must keep using what works today")
        self.assertTrue(any(l.startswith("warn") and C.SWITCH_VARIABLE in l and "after the secrets" in l for l in lines))
        gh.secrets = list(C.REQUIRED_SECRETS)
        code, lines = run(gh, "plan")
        self.assertTrue(any(l.startswith("CHANGE") and C.SWITCH_VARIABLE in l for l in lines))
        self.assertEqual(gh.variables, {}, "plan never writes")
        run(gh, "apply")
        self.assertEqual(gh.variables, {C.SWITCH_VARIABLE: "true"})
        before = list(gh.mutations)
        run(gh, "apply")
        self.assertEqual(gh.mutations, before, "idempotent")
        gh.variables[C.SWITCH_VARIABLE] = "false"
        run(gh, "apply")
        self.assertEqual(gh.variables[C.SWITCH_VARIABLE], "true", "a wrong value is corrected, not duplicated")

    def test_leftover_test_variables_are_flagged_but_never_deleted(self):
        gh = FakeGh(secrets=C.REQUIRED_SECRETS)
        gh.variables.update({"SIGNING_ENVIRONMENT": "test", "ATTESTATIONS": "off", "UNRELATED": "x"})
        run(gh, "apply")
        _, lines = run(gh, "verify")
        stale = [l for l in lines if l.startswith("warn") and "unused by the release workflow" in l]
        self.assertEqual(len(stale), 2)
        self.assertEqual(set(gh.variables) & {"SIGNING_ENVIRONMENT", "ATTESTATIONS", "UNRELATED"}, {"SIGNING_ENVIRONMENT", "ATTESTATIONS", "UNRELATED"})

    def test_apply_creates_what_is_missing_and_a_second_apply_changes_nothing(self):
        gh = FakeGh(secrets=C.REQUIRED_SECRETS, codeowners=GOOD_CODEOWNERS, protection=PROTECTED)
        code, lines = run(gh, "apply")
        self.assertEqual(code, 0, "\n".join(lines))
        self.assertTrue(gh.immutable)
        self.assertEqual({(p["type"], p["name"]) for p in gh.branch_policies}, {("branch", "dev"), ("branch", "main"), ("tag", "*")})
        self.assertEqual([r["name"] for r in gh.rulesets], [C.RULESET_NAME])
        first = list(gh.mutations)
        code, lines = run(gh, "apply")
        self.assertEqual(code, 0)
        self.assertEqual(gh.mutations, first, "the second run must not touch anything")

    def test_reviewers_are_applied_and_a_change_of_reviewers_is_detected(self):
        gh = FakeGh(secrets=C.REQUIRED_SECRETS, codeowners=GOOD_CODEOWNERS, protection=PROTECTED)
        run(gh, "apply", reviewers=("alice",))
        code, lines = run(gh, "verify", reviewers=("alice",))
        self.assertEqual(code, 0, "\n".join(lines))
        code, lines = run(gh, "verify", reviewers=("alice", "bob"))
        self.assertEqual(code, 1)
        self.assertTrue(any("reviewers or branch policy differ" in l for l in lines))

    def test_a_partial_failure_is_reported_and_a_rerun_finishes_the_job(self):
        gh = FakeGh(secrets=C.REQUIRED_SECRETS, codeowners=GOOD_CODEOWNERS, protection=PROTECTED, fail_on=("rulesets",))
        code, lines = run(gh, "apply")
        self.assertEqual(code, 1)
        self.assertTrue(any(l.startswith("FAILED") and "tag ruleset" in l for l in lines))
        self.assertTrue(any("re-run `apply`" in l for l in lines))
        self.assertTrue(gh.immutable and gh.env is not None, "the steps before and after the failure were still done")
        gh.fail_on = set()
        before = len(gh.mutations)
        code, lines = run(gh, "apply")
        self.assertEqual(code, 0, "\n".join(lines))
        self.assertEqual(gh.mutations[before:], ["POST rulesets"], "only the failed step is repeated")

    def test_verify_requires_secrets_but_only_warns_about_codeowners_and_branches(self):
        gh = FakeGh()
        run(gh, "apply")
        code, lines = run(gh, "verify")
        self.assertEqual(code, 1)
        self.assertTrue(any(l.startswith("MISSING") and "production signing secrets" in l for l in lines))
        gh.secrets = list(C.REQUIRED_SECRETS)
        code, lines = run(gh, "verify")
        self.assertEqual(code, 1, "the secrets are in, but the owner's switch is still off: not ready")
        self.assertTrue(any(l.startswith("CHANGE") and C.SWITCH_VARIABLE in l for l in lines))
        run(gh, "apply")
        code, lines = run(gh, "verify")
        self.assertEqual(code, 0, "\n".join(lines))
        self.assertTrue(any(l.startswith("warn") and "CODEOWNERS" in l for l in lines))
        self.assertTrue(any(l.startswith("warn") and "branch dev" in l for l in lines))
        self.assertTrue(lines[-1] == "VERIFIED")

    def test_codeowners_with_missing_paths_is_reported_without_inventing_owners(self):
        gh = FakeGh(codeowners="/tool/signing/ @someone\n")
        _, lines = run(gh, "plan")
        warn = next(l for l in lines if "CODEOWNERS" in l)
        self.assertIn("/.github/workflows/", warn)
        self.assertNotIn("@", warn.replace("CODEOWNERS", ""))

    def test_an_extra_deployment_policy_is_flagged(self):
        gh = FakeGh()
        run(gh, "apply")
        gh.branch_policies.append({"name": "feature/x", "type": "branch"})
        _, lines = run(gh, "plan")
        self.assertTrue(any(l.startswith("warn") and "branch:feature/x" in l for l in lines))

    def test_the_tag_ruleset_never_blocks_the_release_workflow_by_default(self):
        body = C._ruleset_body(False)
        self.assertEqual({r["type"] for r in body["rules"]}, {"deletion", "update", "non_fast_forward"})
        self.assertIn("creation", {r["type"] for r in C._ruleset_body(True)["rules"]})

    def test_no_reviewers_must_be_explicit(self):
        gh = FakeGh()
        _, lines = run(gh, "plan", reviewers=())
        self.assertTrue(any("required reviewers" in l and l.startswith("warn") for l in lines))
        _, lines = run(gh, "plan", reviewers=(), no_reviewers=True)
        self.assertFalse(any("required reviewers" in l for l in lines))


if __name__ == "__main__":
    unittest.main()
