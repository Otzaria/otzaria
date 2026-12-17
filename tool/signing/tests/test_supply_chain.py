"""Supply-chain properties of the release workflows, checked on the parsed YAML (behaviour, not grep).

Covers: GITHUB_TOKEN permissions of every job, git credentials left on disk, third-party actions pinned to
a commit, untrusted triggers, signing secrets reachable only through an Environment or the validation
fallback, and that the lint itself catches each class it claims to."""
import re
import unittest
from pathlib import Path

import yaml

from signing import lint_workflows as L

ROOT = Path(__file__).resolve().parents[3]
WORKFLOWS = ROOT / ".github" / "workflows"
RELEASE = yaml.safe_load((WORKFLOWS / "build-and-announce.yml").read_text(encoding="utf-8"))
JOBS = RELEASE["jobs"]

# job -> the permissions it may hold beyond contents: read, and why
WRITERS = {
    "bump_version": "pushes the version commit",
    "prepare_release": "creates the draft release",
    "build_library_assets": "uploads to the draft release; attests",
    "build_windows": "uploads to the draft release; attests",
    "build_windows_arm64": "uploads to the draft release; attests",
    "build_linux": "uploads to the draft release; attests",
    "build_android": "uploads to the draft release; attests",
    "build_android_full": "uploads to the draft release; attests",
    "build_macos": "uploads to the draft release; attests",
    "build_windows_installer": "uploads to the draft release; attests",
    "update_packages_windows": "uploads to the draft release; attests",
    "update_packages_linux": "uploads to the draft release; attests",
    "update_packages_macos": "uploads to the draft release; attests",
    "create_release": "signs, attests and publishes the release",
    "cleanup_validation_draft": "deletes the temporary draft of a signing-validation run",
}
# trigger_google_play_deploy only passes the permission down: deploy-google-play.yml attests the AAB it uploads
ATTESTING = {j for j, why in WRITERS.items() if "attests" in why or j == "create_release"} | {"trigger_google_play_deploy"}


def critical_files():
    names = sorted(p.name for p in WORKFLOWS.glob("*.yml") if L._release_critical(p.name))
    return [WORKFLOWS / n for n in names]


class TokenPermissionsTest(unittest.TestCase):
    def test_the_workflow_token_is_read_only_by_default(self):
        self.assertEqual(RELEASE["permissions"], {"contents": "read"})

    def test_every_job_states_its_permissions(self):
        for name, job in JOBS.items():
            self.assertIn("permissions", job, f"{name} inherits the workflow token instead of stating what it needs")

    def test_only_the_jobs_that_need_write_access_have_it(self):
        for name, job in JOBS.items():
            perms = job["permissions"]
            if perms.get("contents") == "write":
                self.assertIn(name, WRITERS, f"{name} has contents: write")
            for key, value in perms.items():
                self.assertIn(value, ("read", "write", "none"))
                if key == "pull-requests" and value == "write":
                    self.assertEqual(name, "bump_version", "only version metadata needs a pull request")
                self.assertNotIn(key, ("actions", "packages", "issues", "deployments", "checks", "statuses", "security-events", "pages", "repository-projects")
                                 if value == "write" else (), f"{name} gets {key}: write")
            if perms.get("id-token") == "write" or perms.get("attestations") == "write":
                self.assertIn(name, ATTESTING, f"{name} can mint attestations/OIDC tokens but does not attest")

    def test_jobs_that_attest_hold_exactly_the_two_attestation_permissions(self):
        for name in ATTESTING:
            self.assertEqual(JOBS[name]["permissions"].get("id-token"), "write", name)
            self.assertEqual(JOBS[name]["permissions"].get("attestations"), "write", name)

    def test_deploy_workflows_are_called_with_no_more_than_they_declare(self):
        for name, job in JOBS.items():
            if str(job.get("uses", "")).startswith("./.github/workflows/deploy-"):
                callee = yaml.safe_load((ROOT / job["uses"][2:]).read_text(encoding="utf-8"))
                for key, value in callee.get("permissions", {}).items():
                    self.assertEqual(job["permissions"].get(key), value, f"{name} must grant {key}: {value} explicitly")


class CredentialsOnDiskTest(unittest.TestCase):
    def test_no_checkout_keeps_the_token_except_the_one_that_pushes(self):
        keepers = []
        for name, job in JOBS.items():
            for step in job.get("steps", []):
                if str(step.get("uses", "")).startswith("actions/checkout@"):
                    if (step.get("with") or {}).get("persist-credentials") is not False:
                        keepers.append((name, step.get("name")))
        self.assertEqual(keepers, [("bump_version", "Clone branch")])
        push = [s for s in JOBS["bump_version"]["steps"] if "git push" in s.get("run", "")]
        self.assertEqual(len(push), 1)

    def test_other_release_critical_workflows_do_not_keep_it_either(self):
        for path in critical_files():
            doc = yaml.safe_load(path.read_text(encoding="utf-8"))
            for job_name, job in (doc.get("jobs") or {}).items():
                for step in job.get("steps", []) or []:
                    if str(step.get("uses", "")).startswith("actions/checkout@") and path.name != "build-and-announce.yml":
                        self.assertIs((step.get("with") or {}).get("persist-credentials"), False, f"{path.name}:{job_name}")


class PinningAndTriggersTest(unittest.TestCase):
    def test_every_external_action_of_a_release_critical_workflow_is_pinned_to_a_commit(self):
        for path in critical_files() + sorted((ROOT / ".github" / "actions").glob("*/action.yml")):
            for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
                m = L.EXTERNAL_USES.match(line)
                if m:
                    self.assertRegex(m.group("ref"), r"^[0-9a-f]{40}$", f"{path.name}:{number} {m.group('action')}@{m.group('ref')}")

    def test_a_pinned_reference_keeps_its_version_in_a_comment(self):
        text = (WORKFLOWS / "build-and-announce.yml").read_text(encoding="utf-8")
        for line in text.splitlines():
            if L.EXTERNAL_USES.match(line) and "#" not in line:
                self.fail(f"a pinned action without a version comment: {line.strip()}")

    def test_release_critical_workflows_have_no_untrusted_triggers(self):
        for path in critical_files():
            doc = yaml.safe_load(path.read_text(encoding="utf-8"))
            triggers = doc.get("on") or doc.get(True) or {}
            for bad in ("pull_request_target", "workflow_run", "issue_comment", "issues", "pull_request_review", "pull_request_review_comment"):
                self.assertNotIn(bad, triggers, f"{path.name} triggers on {bad}")

    def test_publication_and_announcement_share_the_verified_dispatch(self):
        triggers = RELEASE.get("on") or RELEASE.get(True)
        self.assertEqual(set(triggers), {"workflow_dispatch"})

    def test_signing_secrets_are_only_used_where_the_lint_allows(self):
        findings = L.lint(WORKFLOWS)
        self.assertEqual([str(f) for f in findings], [])


class LintCatchesEachClassTest(unittest.TestCase):
    def test_an_unpinned_action_in_a_release_workflow_is_a_finding(self):
        bad = "name: x\non:\n  workflow_dispatch:\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n      - uses: someone/action@v1\n"
        findings = L.lint_text("build-and-announce.yml", bad)
        self.assertEqual([f.rule for f in findings], ["pin"])
        good = bad.replace("@v1", "@" + "a" * 40 + " # v1")
        self.assertEqual(L.lint_text("build-and-announce.yml", good), [])
        self.assertEqual(L.lint_text("unrelated.yml", bad), [], "ordinary workflows are not forced to pin")

    def test_a_signing_secret_in_a_third_party_action_is_a_finding(self):
        bad = ("name: x\non:\n  workflow_dispatch:\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n"
               "      - name: s\n        uses: someone/action@" + "a" * 40 + "\n        env:\n          WINDOWS_SIGNING_PFX_BASE64: ${{ secrets.WINDOWS_SIGNING_PFX_BASE64 }}\n")
        self.assertIn("secret-use", [f.rule for f in L.lint_text("build-and-announce.yml", bad)])


if __name__ == "__main__":
    unittest.main()
