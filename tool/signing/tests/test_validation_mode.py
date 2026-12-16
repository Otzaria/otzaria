"""signing_validation: a run that signs with throw-away keys and can NEVER publish.

These tests evaluate the REAL conditions of .github/workflows/build-and-announce.yml with a small
GitHub-expressions evaluator (gha_expr.py) over every combination of the manual inputs, so the
guarantee is proved by behaviour, not by grepping for a string:

  * no job that publishes, deploys to a store, announces or calls out is enabled in a validation run;
  * the bump step that pushes a commit is never enabled, and a version change is refused;
  * production signing environments are attached only to official releases (never to a validation run);
  * the run's signing mode comes from the inputs, never from a repository variable.
"""
import itertools
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import yaml

from . import gha_expr as X
from .shell import usable_bash

ROOT = Path(__file__).resolve().parents[3]
WORKFLOW = ROOT / ".github" / "workflows" / "build-and-announce.yml"
DOC = yaml.safe_load(WORKFLOW.read_text(encoding="utf-8"))
JOBS = DOC["jobs"]
OFFICIAL_JOBS = ("signing_preflight", "build_windows", "build_windows_arm64", "build_macos", "build_windows_installer", "create_release")


OFFICIAL = "Otzaria/otzaria"


def context(*, validation=False, create_release=True, announce=True, builds=True, new_version="", hotfix="0",
            event="workflow_dispatch", ref="refs/heads/dev", target="rpm", repository=OFFICIAL, use_environment="true", actor_id="216508796"):
    inputs = {
        "build_windows": builds, "build_windows_full": builds, "build_windows_arm64": builds, "build_linux": builds, "build_android": builds,
        "build_macos": builds, "create_release": create_release, "announce_release": announce,
        "new_version": new_version, "hotfix": hotfix, "signing_validation": validation,
        "validation_full_distribution": False,
    }
    ctx = {"github": {"actor_id": actor_id, "event_name": event, "ref": ref, "repository": repository, "event": {"action": "published", "release": {"tag_name": "1.0.0+1"}}},
           "inputs": inputs if event == "workflow_dispatch" else {}, "matrix": {"target": target, "arch": "x86_64"},
           "vars": {"MSSTORE_PRODUCT_ID": "123", "SIGNING_USE_PRODUCTION_ENVIRONMENT": use_environment}, "env": {}}
    top = {k: X.render(v, ctx) for k, v in DOC["env"].items()}
    ctx["env"] = top
    return ctx


def needs_all_success(ctx, latest="true"):
    ctx = dict(ctx)
    ctx["needs"] = {name: {"result": "success", "outputs": {"is_latest": latest}} for name in JOBS}
    return ctx


INPUT_GRID = [dict(create_release=c, announce=a, builds=b) for c, a, b in itertools.product((True, False), repeat=3)]


class ValidationModeCannotPublishTest(unittest.TestCase):
    def test_no_job_that_publishes_deploys_or_announces_runs_in_a_validation_run(self):
        guarded = ("trigger_google_play_deploy", "trigger_app_store_deploy", "trigger_microsoft_store_deploy", "announce_release")
        for kwargs in INPUT_GRID:
            for latest in ("true", ""):
                ctx = needs_all_success(context(validation=True, **kwargs), latest)
                for job in guarded:
                    self.assertFalse(X.condition(JOBS[job]["if"], ctx), f"{job} enabled in validation {kwargs} latest={latest!r}")

    def test_the_same_jobs_do_run_in_an_official_release(self):
        """Guard against a test that proves nothing: the evaluator must say yes where it should."""
        ctx = needs_all_success(context(validation=False, create_release=True, announce=True))
        for job in ("trigger_google_play_deploy", "trigger_app_store_deploy", "trigger_microsoft_store_deploy", "announce_release"):
            self.assertTrue(X.condition(JOBS[job]["if"], ctx), job)

    def test_out_of_band_release_events_do_not_distribute_builds(self):
        ctx = needs_all_success(context(event="release"))
        ctx["github"]["event"]["release"]["tag_name"] = "signing-validation-123-1"
        self.assertFalse(X.condition(JOBS["announce_release"]["if"], ctx))
        ctx["github"]["event"]["release"]["tag_name"] = "1.2.3+4"
        for job in ("announce_release", "dispatch_library_index"):
            self.assertFalse(X.condition(JOBS[job]["if"], ctx), job)

    def test_every_job_that_calls_a_deploy_workflow_is_gated(self):
        callers = [n for n, j in JOBS.items() if str(j.get("uses", "")).startswith("./.github/workflows/deploy-")]
        self.assertEqual(len(callers), 3)
        for name in callers:
            self.assertIn("inputs.signing_validation != true", JOBS[name]["if"], name)

    def test_the_commit_pushing_bump_never_runs_and_a_version_change_is_refused(self):
        steps = {s.get("name"): s for s in JOBS["bump_version"]["steps"]}
        push = steps["Run version script and push"]
        clone = steps["Clone branch"]
        for new_version in ("", "1.2.3", "9.9.9"):
            ctx = context(validation=True, new_version=new_version, hotfix="2")
            self.assertFalse(X.condition(push["if"], ctx), new_version)
            self.assertFalse(X.condition(clone["if"], ctx), new_version)
        self.assertTrue(X.condition(push["if"], context(validation=False, new_version="1.2.3")))
        validate = steps["Validate requested version"]
        self.assertTrue(X.condition(validate["if"], context(validation=True)), "the refusal must run in validation mode")
        self.assertIn("signing_validation לא מעלה גרסה", validate["run"])
        self.assertIn('[ "$SIGNING_VALIDATION" = true ] && { [ -n "$NEW_VERSION" ] || [ "$HOTFIX" != 0 ]; }', validate["run"])

    def test_the_publish_step_is_skipped_in_validation_and_runs_otherwise(self):
        steps = {s.get("name"): s for s in JOBS["create_release"]["steps"]}
        publish = steps["Publish the release"]
        self.assertFalse(X.condition(publish["if"], context(validation=True)))
        self.assertTrue(X.condition(publish["if"], context(validation=False)))
        # the only step that calls the publishing script
        callers = [n for n, st in steps.items() if "latest_release_policy.py --publish" in st.get("run", "")]
        self.assertEqual(callers, ["Publish the release"])

    def test_only_validation_overrides_the_gate_mode(self):
        import os
        import shutil
        import subprocess

        bash = shutil.which("bash")
        if not bash:
            self.skipTest("bash is not available")
        gate = next(s for s in JOBS["create_release"]["steps"] if s.get("name") == "Release verification gate")
        # Capture the actual CLI arguments without running the gate or accessing a release.
        script = 'python3() { printf "%s\\n" "$@"; }\n' + gate["run"]
        names = ("RUNNER_TEMP", "ARM64_RESULT", "GITHUB_REPOSITORY", "RELEASE_ID", "RELEASE_TAG",
                 "TRIGGER_COMMIT", "SOURCE_COMMIT", "GITHUB_RUN_ID", "RUN_REF", "SIGN_RELEASE",
                 "PROVENANCE", "GITHUB_REPOSITORY_ID", "GITHUB_RUN_ATTEMPT", "ARM64_REQUESTED", "FULL_DISTRIBUTION", "UPDATE_TARGET_TAG")
        for validation in (True, False):
            with self.subTest(validation=validation):
                env = {**os.environ, **dict.fromkeys(names, "fixture")}
                env["SIGNING_VALIDATION"] = str(validation).lower()
                result = subprocess.run([bash, "-c", script], env=env, capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)
                args = result.stdout.splitlines()
                if validation:
                    self.assertEqual(args[args.index("--mode") + 1], "enforce")
                else:
                    self.assertNotIn("--mode", args)

    def _captured_cli_args(self, step, names, **extra):
        import shutil

        bash = shutil.which("bash")
        if not bash:
            self.skipTest("bash is not available")
        script = 'python3() { printf "%s\\n" "$@"; }\n' + step["run"]
        env = {**os.environ, **dict.fromkeys(names, "fixture"), **extra}
        result = subprocess.run([bash, "-c", script], env=env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout.splitlines()

    def test_the_policy_check_of_a_validation_run_is_enforced_too(self):
        step = next(s for s in JOBS["signing_preflight"]["steps"] if s.get("name") == "Check the signing policy for this run")
        names = ("EVENT_NAME", "RUN_REF", "HAVE_WINDOWS", "HAVE_MACOS", "HAVE_LINUX", "HAVE_RELEASE", "OFFICIAL_RELEASE",
                 "REQUESTED_RELEASE", "GITHUB_REPOSITORY", "SIGNING_ENVIRONMENT", "ARM64_REQUESTED", "FULL_DISTRIBUTION")
        for validation in (True, False):
            with self.subTest(validation=validation):
                args = self._captured_cli_args(step, names, SIGNING_VALIDATION=str(validation).lower())
                if validation:
                    self.assertEqual(args[args.index("--mode") + 1], "enforce")
                else:
                    self.assertNotIn("--mode", args)

    def test_the_gate_step_hands_the_per_job_test_signers_and_the_arm64_result_to_the_gate(self):
        gate = next(s for s in JOBS["create_release"]["steps"] if s.get("name") == "Release verification gate")
        self.assertIn("--windows-arm64-result", gate["run"])
        self.assertIn('"$ARM64_RESULT"', gate["run"])
        env = gate["env"]
        windows = env["SIGNING_TEST_FINGERPRINTS_WINDOWS"]
        for job in ("build_windows", "build_windows_arm64", "build_windows_installer"):
            self.assertIn(f"needs.{job}.outputs.validation_windows_fingerprint", windows)
        self.assertIn("validation_android_fingerprint", env["SIGNING_TEST_FINGERPRINTS_ANDROID"])
        for job in ("build_windows_installer",):
            self.assertIn("validation_windows_fingerprint", JOBS[job]["outputs"])
        # macOS and the two RPM jobs hand their throw-away signer over as job outputs too (an empty list is never accepted)
        self.assertIn("needs.build_macos.outputs.validation_macos_fingerprint", env["SIGNING_TEST_FINGERPRINTS_MACOS"])
        self.assertIn("validation_macos_fingerprint", JOBS["build_macos"]["outputs"])
        for arch in ("x86_64", "aarch64"):
            self.assertIn(f"needs.build_linux.outputs.validation_rpm_fingerprint_{arch}", env["SIGNING_TEST_FINGERPRINTS_LINUX_RPM"])
            self.assertIn(f"validation_rpm_fingerprint_{arch}", JOBS["build_linux"]["outputs"])

    def test_nothing_else_in_the_workflow_can_publish_a_release_or_move_a_tag(self):
        text = WORKFLOW.read_text(encoding="utf-8")
        for pattern in (r"gh release (edit|create)", r"--draft=false", r"draft:\s*false", r"git tag\b", r"git push --tags", r"make_latest"):
            self.assertIsNone(re.search(pattern, text), pattern)
        # the one `git push` is the version bump, which a validation run never reaches
        self.assertEqual(len(re.findall(r"git push", text)), 1)

    def test_the_external_library_dispatch_is_skipped_in_validation(self):
        for validation in (True, False):
            ctx = needs_all_success(context(validation=validation))
            self.assertEqual(X.condition(JOBS["dispatch_library_index"]["if"], ctx), not validation)
        packaging = next(s for s in JOBS["build_library_assets"]["steps"]
                         if s.get("name") == "Pack library and search index assets")
        self.assertNotIn("SEFORIM_LIBRARY_DISPATCH_TOKEN", packaging.get("env", {}))
        self.assertNotIn("/dispatches", packaging["run"])

    def test_the_draft_of_a_validation_run_has_a_tag_that_cannot_be_a_real_version(self):
        step = next(s for s in JOBS["prepare_release"]["steps"] if s.get("id") == "version")
        self.assertIn('TAG="signing-validation-${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT}"', step["run"])
        draft = next(s for s in JOBS["prepare_release"]["steps"] if s.get("id") == "draft")
        self.assertIn('prerelease="$PRERELEASE"', draft["run"])

    def test_a_validation_run_creates_the_draft_even_without_create_release(self):
        ctx = context(validation=True, create_release=False)
        value = X.render(JOBS["prepare_release"]["env"]["CREATE_RELEASE"], ctx)
        self.assertIs(X.truthy(value), True)
        self.assertFalse(X.truthy(X.render(JOBS["prepare_release"]["env"]["CREATE_RELEASE"], context(validation=False, create_release=False))))

    def test_a_run_without_the_windows_full_installer_is_partial(self):
        # A release must carry the FULL installer, so turning it off creates no draft and no production run.
        for validation in (False, True):
            ctx = context(validation=validation)
            self.assertTrue(X.truthy(X.render(JOBS["prepare_release"]["env"]["CREATE_RELEASE"], ctx)))
            self.assertTrue(X.truthy(X.render(JOBS["build_windows"]["env"]["BUILD_WINDOWS_FULL"], ctx)))
            ctx["inputs"]["build_windows_full"] = False
            ctx["env"] = {k: X.render(v, ctx) for k, v in DOC["env"].items()}
            self.assertFalse(X.truthy(X.render(JOBS["prepare_release"]["env"]["CREATE_RELEASE"], ctx)))
            self.assertFalse(X.truthy(X.render(JOBS["build_windows"]["env"]["BUILD_WINDOWS_FULL"], ctx)))
            self.assertEqual(ctx["env"]["OFFICIAL_PRODUCTION"], "false")
        self.assertTrue(X.truthy(X.render(JOBS["build_windows"]["env"]["BUILD_WINDOWS_FULL"], context(event="push"))))


    def test_the_draft_is_deleted_even_when_create_release_does_not_run(self):
        job = JOBS["cleanup_validation_draft"]
        self.assertIn("create_release", job["needs"])
        self.assertIn("prepare_release", job["needs"])
        ctx = context(validation=True, create_release=False)
        ctx["needs"] = {"prepare_release": {"outputs": {"release_id": "9"}}, "create_release": {"result": "skipped"}}
        self.assertTrue(X.condition(job["if"], ctx), "must run when create_release was skipped")
        ctx["needs"]["prepare_release"]["outputs"]["release_id"] = ""
        self.assertFalse(X.condition(job["if"], ctx), "nothing to delete without a draft")
        ctx = context(validation=False, create_release=True)
        ctx["needs"] = {"prepare_release": {"outputs": {"release_id": "9"}}, "create_release": {"result": "skipped"}}
        self.assertFalse(X.condition(job["if"], ctx), "an official run never deletes its draft here")
        self.assertIn("-X DELETE", job["steps"][0]["run"])


class AttestationsCannotBeSwitchedOffInTheOfficialRepositoryTest(unittest.TestCase):
    def attest_steps(self):
        steps = []
        for name, job in JOBS.items():
            for step in job.get("steps", []):
                if "attest" in str(step.get("uses", "")) or step.get("name", "").startswith("Attest "):
                    steps.append((name, step))
        return steps

    def test_vars_attestations_off_is_ignored_in_the_official_repository_and_in_a_validation_run(self):
        steps = self.attest_steps()
        self.assertGreaterEqual(len(steps), 12)
        cases = (
            # repository, validation, ATTESTATIONS, signed release, expected
            ("Otzaria/otzaria", False, "off", "true", True),     # the official repository ignores the switch
            ("someone/fork", False, "off", "true", False),       # a fork without the feature may turn it off
            ("someone/fork", False, "", "true", True),
            ("someone/fork", True, "off", "true", True),         # a validation run needs REAL attestations anywhere
            ("Otzaria/otzaria", False, "", "false", True),       # transition: no signing keys yet, provenance is still produced
            ("Otzaria/otzaria", False, "off", "false", True),    # and cannot be switched off in the official repository
            ("someone/fork", True, "", "false", True),           # a validation run attests with or without signing
        )
        for name, step in steps:
            for repo, validation, off, signed, expected in cases:
                ctx = context(validation=validation, repository=repo)
                ctx["vars"] = {"ATTESTATIONS": off}
                ctx["needs"] = {"prepare_release": {"outputs": {"release_id": "5", "sign_release": signed}}}
                ctx["steps"] = {"publish_updates": {"outputs": {"uploaded": "true"}}}
                ctx["env"]["SIGN_RELEASE"] = signed
                # the signed manifests and verification files exist only when signing is active; every other
                # attestation (build assets, update packages, AAB) is provenance and does not depend on signing
                wanted = expected and (signed == "true" if step["name"].startswith("Attest the signed manifests") else True)
                self.assertEqual(X.condition(step["if"], ctx), wanted,
                                 f"{name}: {step['name']} in {repo} validation={validation} ATTESTATIONS={off!r} signed={signed}")


class NativeSignatureEvidenceWiringTest(unittest.TestCase):
    """Every job that uploads a natively signed asset records, BEFORE it uploads, that the final file verified."""

    def test_evidence_is_recorded_before_the_first_upload_of_each_signing_job(self):
        for job in ("build_windows", "build_windows_arm64", "build_windows_installer", "build_macos", "build_linux", "build_android"):
            steps = JOBS[job]["steps"]
            evidence = [i for i, st in enumerate(steps) if st.get("name", "").startswith("Record the native signature evidence")]
            uploads = [i for i, st in enumerate(steps) if "upload_release_assets.sh" in str(st.get("run", ""))]
            self.assertEqual(len(evidence), 1, job)
            self.assertLess(evidence[0], uploads[0], job)
            self.assertIn("evidence", steps[evidence[0]]["run"])

    def test_the_evidence_follows_the_signing_flag_and_the_linux_one_only_the_rpm_leg(self):
        steps = {st["name"]: st for st in JOBS["build_linux"]["steps"] if st.get("name", "").startswith("Record the native")}
        step = next(iter(steps.values()))
        self.assertIn("matrix.target == 'rpm'", step["if"])
        ctx = context()
        ctx["needs"] = {"prepare_release": {"outputs": {"release_id": "9"}}}
        ctx["env"]["SIGN_LINUX"] = "true"
        for target, expected in (("rpm", True), ("deb", False), ("raw", False), ("full", False)):
            ctx["matrix"]["target"] = target
            self.assertEqual(X.condition(step["if"], ctx), expected, target)


class UniqueKeyLoader(yaml.SafeLoader):
    """PyYAML silently keeps the LAST of two equal keys; GitHub rejects the file. A merge once left two `environment:`
    and two `if:` keys in a job, which this loader (unlike yaml.safe_load) refuses."""

    def construct_mapping(self, node, deep=False):
        seen = set()
        for key_node, _ in node.value:
            key = self.construct_object(key_node, deep=deep)
            if key in seen:
                raise yaml.constructor.ConstructorError(None, None, f"duplicate key {key!r}", key_node.start_mark)
            seen.add(key)
        return super().construct_mapping(node, deep)


class PolicyCheckRunsWhereItMustTest(unittest.TestCase):
    @staticmethod
    def as_env(value):
        """A job `env:` value reaches the step as the string GitHub renders ("true"/"false")."""
        return str(value).lower() if isinstance(value, bool) else str(value)

    def test_the_policy_check_runs_for_an_official_release_and_for_a_validation_run_only(self):
        steps = {s.get("name"): s for s in JOBS["signing_preflight"]["steps"]}
        for name in ("Clone repository (signing policy)", "Check the signing policy for this run"):
            condition = steps[name]["if"]
            ctx = context(validation=False, create_release=True)
            ctx["env"]["OFFICIAL_RELEASE"] = self.as_env(X.render(JOBS["signing_preflight"]["env"]["OFFICIAL_RELEASE"], ctx))
            self.assertTrue(X.condition(condition, ctx), f"{name}: an official release must be checked")
            ctx = context(validation=True, create_release=False)
            ctx["env"]["OFFICIAL_RELEASE"] = self.as_env(X.render(JOBS["signing_preflight"]["env"]["OFFICIAL_RELEASE"], ctx))
            self.assertTrue(X.condition(condition, ctx), f"{name}: a validation run must be checked too (it must not create a release or use production)")
            ctx = context(validation=False, create_release=False)
            ctx["env"]["OFFICIAL_RELEASE"] = self.as_env(X.render(JOBS["signing_preflight"]["env"]["OFFICIAL_RELEASE"], ctx))
            self.assertFalse(X.condition(condition, ctx), f"{name}: an ordinary build checks nothing")

    def test_full_distribution_validation_cannot_skip_the_x64_full_installer(self):
        bash = usable_bash()
        if not bash:
            self.skipTest("bash is not available")
        job = JOBS["signing_preflight"]
        step = next(s for s in job["steps"] if s.get("name") == "Check the signing policy for this run")
        script = 'python3() { "$OTZARIA_TEST_PYTHON" "$@"; }\n' + step["run"]
        for full_distribution, build_windows_full in ((True, False), (True, True), (False, False)):
            with self.subTest(full_distribution=full_distribution, build_windows_full=build_windows_full):
                ctx = context(validation=True, create_release=False, announce=False)
                ctx["inputs"].update(validation_full_distribution=full_distribution, build_windows_full=build_windows_full)
                ctx["env"] = {k: self.as_env(X.render(v, ctx)) for k, v in DOC["env"].items()}
                ctx["env"].update({k: self.as_env(X.render(v, ctx)) for k, v in job["env"].items()})
                self.assertTrue(X.condition(step["if"], ctx))
                step_env = {k: self.as_env(X.render(v, ctx)) for k, v in step["env"].items()}
                result = subprocess.run(
                    [bash, "-ec", script], cwd=ROOT,
                    env={**os.environ, **ctx["env"], **step_env, "GITHUB_REPOSITORY": OFFICIAL,
                         "OTZARIA_TEST_PYTHON": Path(sys.executable).as_posix()},
                    capture_output=True, text=True,
                )
                if full_distribution and not build_windows_full:
                    self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                    self.assertIn("enable build_windows_full", result.stdout)
                else:
                    self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_the_signing_decision_is_published_as_a_job_output_for_the_jobs_without_secrets(self):
        self.assertEqual(JOBS["signing_preflight"]["outputs"], {"sign_release": "${{ steps.route.outputs.sign_release }}"})
        step = next(st for st in JOBS["signing_preflight"]["steps"] if st.get("id") == "route")
        self.assertEqual(
            step["env"]["SIGN_RELEASE"],
            "${{ (inputs.signing_validation == true || secrets.RELEASE_GPG_PRIVATE_SUBKEY != '') }}",
        )
        self.assertEqual(JOBS["prepare_release"]["needs"], ["signing_preflight", "bump_version"])

    def test_preflight_checks_production_secret_presence_only_outside_validation(self):
        job = JOBS["signing_preflight"]
        secrets = {
            "WINDOWS_SIGNING_PFX_BASE64": "windows",
            "MACOS_SIGNING_P12_BASE64": "macos",
            "LINUX_RPM_SIGNING_KEY": "linux",
            "RELEASE_GPG_PRIVATE_SUBKEY": "release",
        }
        self.assertTrue(all("secrets." not in value for value in job["env"].values()))
        policy = next(step for step in job["steps"] if step.get("name") == "Check the signing policy for this run")
        route = next(step for step in job["steps"] if step.get("id") == "route")

        bash = usable_bash()
        if not bash:
            self.skipTest("bash is not available")
        cases = [(True, secrets, True), (True, (), True), (False, secrets, True), (False, (), False)]
        cases.extend((False, (secret,), flag == "release") for secret, flag in secrets.items())
        for validation, present, signed in cases:
            with self.subTest(validation=validation, present=tuple(present)), tempfile.TemporaryDirectory() as tmp:
                ctx = context(validation=validation, create_release=not validation)
                ctx["secrets"] = {secret: "fixture-only" if secret in present else "" for secret in secrets}
                output = Path(tmp) / "output"
                ctx["env"].update({key: self.as_env(X.render(value, ctx)) for key, value in job["env"].items()})
                job_env = {**os.environ, **{k: self.as_env(v) for k, v in ctx["env"].items()}, "GITHUB_OUTPUT": output.as_posix(), "GITHUB_REPOSITORY": OFFICIAL}
                policy_env = {key: self.as_env(X.render(value, ctx)) for key, value in policy["env"].items()}
                policy_args = subprocess.check_output(
                    [bash, "-ec", 'python3() { printf "%s\\n" "$@"; }\n' + policy["run"]],
                    env={**job_env, **policy_env}, text=True,
                ).splitlines()
                args = dict(zip(policy_args[2::2], policy_args[3::2], strict=True))
                for secret, flag in secrets.items():
                    self.assertEqual(args[f"--{flag}"], self.as_env(not validation and secret in present))
                route_env = {key: self.as_env(X.render(value, ctx)) for key, value in route["env"].items()}
                subprocess.run([bash, "-ec", route["run"]], env={**job_env, **route_env}, check=True)
                self.assertEqual(output.read_text(encoding="utf-8").strip(), f"sign_release={self.as_env(signed)}")


class WorkflowShapeTest(unittest.TestCase):
    def test_no_release_critical_workflow_has_a_duplicate_key(self):
        workflows = ROOT / ".github" / "workflows"
        for name in ("build-and-announce.yml", "signing_guard.yml", "signing_e2e_validation.yml", "deploy-google-play.yml"):
            with self.subTest(name):
                yaml.load((workflows / name).read_text(encoding="utf-8"), Loader=UniqueKeyLoader)

    """GitHub rejects what PyYAML accepts: an empty `env:` ("Unexpected value ''") broke the first dispatch."""

    def test_no_job_or_step_has_an_empty_mapping_key(self):
        for name, job in JOBS.items():
            for key in ("env", "with", "permissions", "outputs"):
                if key in job:
                    self.assertTrue(job[key], f"{name}.{key} is empty")
            for step in job.get("steps", []):
                for key in ("env", "with"):
                    if key in step:
                        self.assertTrue(step[key], f"{name}: step {step.get('name')!r} has an empty {key}")


class SigningModeTest(unittest.TestCase):
    def test_the_mode_comes_from_the_inputs_never_from_a_repository_variable(self):
        text = WORKFLOW.read_text(encoding="utf-8")
        self.assertNotIn("vars.SIGNING_ENVIRONMENT", text)
        self.assertNotIn("vars.SIGNING_TEST_FINGERPRINTS", text)
        for validation, expected_mode in ((True, "test"), (False, "production")):
            ctx = context(validation=validation)
            self.assertEqual(ctx["env"]["SIGNING_ENVIRONMENT"], expected_mode)
            self.assertEqual(ctx["env"]["SIGNING_VALIDATION"], "true" if validation else "false")
        for event in ("pull_request", "release", "push"):
            ctx = context(event=event, validation=True)
            self.assertEqual(ctx["env"]["SIGNING_ENVIRONMENT"], "production", event)
            self.assertEqual(ctx["env"]["SIGNING_VALIDATION"], "false", event)

    def test_no_workflow_lets_a_repository_variable_choose_the_signer_in_the_official_repository(self):
        """`vars.SIGNING_ENVIRONMENT` / `vars.SIGNING_TEST_FINGERPRINTS_*` would let whoever edits repository variables
        authorise a test key: wherever a workflow still reads them (the Google Play deploy, for a fork's own test),
        the official repository must ignore them."""
        workflows = ROOT / ".github" / "workflows"
        for path in sorted(workflows.glob("*.yml")):
            for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
                if re.search(r"vars\.SIGNING_(ENVIRONMENT|TEST_FINGERPRINTS)", line):
                    self.assertRegex(line, r"github\.repository [=!]= 'Otzaria/otzaria'", f"{path.name}:{number}: {line.strip()}")
        play = yaml.safe_load((workflows / "deploy-google-play.yml").read_text(encoding="utf-8"))
        step = next(st for st in play["jobs"]["deploy_play"]["steps"] if st.get("name") == "Verify the AAB signature (upload key)")
        self.assertEqual(step["env"], {"SIGNING_ENVIRONMENT": "production"}, "the Play upload key is checked against production only")

    def test_production_environment_only_for_an_official_release(self):
        """The environment holds the production signing secrets: only an official release gets it. A plain manual run
        is not enough: official repository, the owner's switch, every build selected, create_release, an authorised ref."""
        for job in OFFICIAL_JOBS:
            env = JOBS[job]["environment"]
            for kwargs in INPUT_GRID:
                for validation in (True, False):
                    ctx = context(validation=validation, **kwargs)
                    value = X.render(env, ctx)
                    official = (not validation) and kwargs["create_release"] and kwargs["builds"]
                    self.assertEqual(value, "production-signing" if official else "", f"{job} {kwargs} validation={validation}")
            # a plain manual run that is not an official release (no create_release, or a partial build) never gets it
            for kwargs in (dict(create_release=False), dict(builds=False), dict(announce=False, create_release=False)):
                self.assertEqual(X.render(env, context(**kwargs)), "", (job, kwargs))
            # nor does a run from an unauthorised branch, a fork, a pull request, a release event, or without the opt-in
            for ref in ("refs/heads/feature-x", "refs/pull/5/merge", "refs/heads/dev2", "refs/heads/main", "refs/tags/1.2.3+4"):
                self.assertEqual(X.render(env, context(ref=ref)), "", (job, ref))
            for owner in ("216508796", "116633732"):
                self.assertEqual(X.render(env, context(actor_id=owner)), "production-signing", (job, owner))
            self.assertEqual(X.render(env, context(actor_id="1")), "", job)
            self.assertEqual(X.render(env, context(repository="someone/otzaria")), "", job)
            self.assertEqual(X.render(env, context(use_environment="")), "", job)
            self.assertEqual(X.render(env, context(use_environment="false")), "", job)
            for event in ("pull_request", "release"):
                self.assertEqual(X.render(env, context(event=event)), "", (job, event))

    def test_version_bump_uses_a_normal_pr_only_for_an_official_dev_release(self):
        job = JOBS["bump_version"]
        self.assertNotIn("environment", job)
        steps = {step.get("name"): step for step in job["steps"]}
        reject = steps["Require a protected production run for a dev version bump"]["if"]
        for kwargs, refused in (
            ({"new_version": "1.2.3"}, False),
            ({}, False),
            ({"new_version": "1.2.3", "create_release": False}, True),
            ({"new_version": "1.2.3", "validation": True}, False),
            ({"new_version": "1.2.3", "repository": "fork/otzaria", "create_release": False}, False),
            ({"new_version": "1.2.3", "builds": False}, True),
        ):
            self.assertEqual(X.condition(reject, context(**kwargs)), refused, kwargs)
        authorize = "Authorize this production signing attempt"
        push = "Run version script and push"
        self.assertLess(list(steps).index(authorize), list(steps).index(push))
        self.assertNotIn("ssh-key", steps["Clone branch"]["with"])
        script = steps[push]["run"]
        self.assertLess(script.index("check-source"), script.index("merge_version_bump.py"))
        self.assertRegex(script, r'else\n\s+git push origin "HEAD:\$BRANCH"')
        self.assertEqual(job["permissions"]["pull-requests"], "write")

    def test_only_the_rpm_legs_of_the_linux_matrix_get_the_production_environment(self):
        env = JOBS["build_linux"]["environment"]
        for target in ("deb", "rpm", "raw", "full"):
            value = X.render(env, context(target=target))
            self.assertEqual(value, "production-signing" if target == "rpm" else "", target)
            self.assertEqual(X.render(env, context(target=target, validation=True)), "", target)

    def test_a_validation_run_takes_throw_away_keys_instead_of_secrets(self):
        inputs_by_job = {
            "build_windows": ("Import the Windows signing certificate",),
            "build_windows_arm64": ("Import the Windows signing certificate",),
            "build_windows_installer": ("Import the Windows signing certificate",),
            "build_macos": ("Import the macOS signing identity",),
            "build_linux": ("Sign the RPM package",),
            "build_android": ("Setup Android signing", "Build Android APK"),
            "create_release": ("Sign the release manifests and publish the verification files",),
        }
        for job, step_names in inputs_by_job.items():
            steps = {s.get("name"): s for s in JOBS[job]["steps"]}
            for step_name in step_names:
                expressions = [
                    (expr, match[1])
                    for expr in steps[step_name]["env"].values()
                    if (match := re.search(r"secrets\.(\w+)", expr))
                ]
                self.assertTrue(expressions, step_name)
                for expr, secret in expressions:
                    with self.subTest(job=job, step=step_name, secret=secret):
                        replacement = re.search(r"env\.(VALIDATION_\w+)", expr)[1]
                        for validation, generated, production, expected in (
                            (True, "fixture-test", "fixture-prod", "fixture-test"),
                            (True, "", "fixture-prod", ""),
                            (False, "fixture-test", "fixture-prod", "fixture-prod"),
                            (False, "fixture-test", "", ""),
                        ):
                            ctx = context(validation=validation)
                            ctx["env"][replacement] = generated
                            ctx["secrets"] = {secret: production}
                            self.assertEqual(X.render(expr, ctx), expected)

    def test_android_setup_stops_before_writing_when_a_validation_input_is_missing(self):
        import os
        import shutil
        import subprocess

        bash = shutil.which("bash")
        if not bash:
            self.skipTest("bash is not available")
        setup = next(s for s in JOBS["build_android"]["steps"] if s.get("name") == "Setup Android signing")
        script = 'mkdir() { echo "reached keystore setup"; exit 0; }\n' + setup["run"]
        keys = [name for name in setup["env"] if name != "ANDROID_KEYSTORE_PATH"]
        for missing in keys:
            with self.subTest(missing=missing):
                env = {**os.environ, **dict.fromkeys(keys, "fixture")}
                env.update({missing: "", "SIGNING_VALIDATION": "true"})
                result = subprocess.run([bash, "-c", script], env=env, capture_output=True, text=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("missing validation Android", result.stderr)
                self.assertNotIn("reached keystore setup", result.stdout)

    def test_macos_notarization_credentials_are_used_only_outside_validation(self):
        steps = [s for s in JOBS["build_macos"]["steps"] if s.get("name", "").startswith("Notarize and staple")]
        self.assertEqual(len(steps), 2)
        for validation in (True, False):
            ctx = context(validation=validation)
            ctx["env"]["MACOS_PROVIDER"] = "apple_developer_id"
            for step in steps:
                self.assertEqual(X.condition(step["if"], ctx), not validation)

    def test_every_signing_job_creates_its_test_key_before_it_signs(self):
        for job, kind in (("build_windows", "windows"), ("build_windows_arm64", "windows"), ("build_windows_installer", "windows"),
                          ("build_macos", "macos"), ("build_linux", "linux-rpm"), ("build_android", "android"), ("create_release", "release")):
            steps = JOBS[job]["steps"]
            index = [i for i, s in enumerate(steps) if str(s.get("uses", "")).endswith("validation-test-keys") and s["with"]["kind"] == kind]
            self.assertEqual(len(index), 1, (job, kind))
            self.assertIn("SIGNING_VALIDATION", steps[index[0]]["if"])

    def test_the_canonical_manifest_is_mandatory_for_every_published_binary(self):
        step = next(s for s in JOBS["create_release"]["steps"] if s.get("id") == "release_manifest")
        self.assertFalse(step.get("continue-on-error", False))


class LibraryTagOverrideTest(unittest.TestCase):
    """`library_tag` pins the SeforimLibrary release for a validation run only; a real release always uses Latest."""

    @classmethod
    def setUpClass(cls):
        step = next(s for s in JOBS["bump_version"]["steps"] if s.get("id") == "library_release")
        cls.script = step["run"]
        cls.env_expr = step["env"]["LIBRARY_TAG"]

    def run_step(self, *, library_tag, validation):
        import os
        import shutil
        import subprocess
        import tempfile

        bash = shutil.which("bash")
        if not bash:
            self.skipTest("bash is not available")
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            stub = tmp / "gh"
            stub.write_text(
                "#!/bin/sh\n"
                'case "$2" in\n'
                "  */releases/latest) echo v42-20261206004418 ;;\n"
                '  */releases/tags/*) echo "${2##*/}" ;;\n'
                "esac\n",
                encoding="utf-8", newline="\n",
            )
            stub.chmod(0o755)  # on Linux and macOS a script that is not executable is skipped on PATH
            out = tmp / "output"
            out.write_text("", encoding="utf-8")
            env = dict(os.environ, PATH=f"{tmp.as_posix()}{os.pathsep}{os.environ['PATH']}", GH_TOKEN="x",
                       LIBRARY_TAG=library_tag, SIGNING_VALIDATION="true" if validation else "false", GITHUB_OUTPUT=str(out))
            result = subprocess.run([bash, "-c", self.script], env=env, capture_output=True, text=True, encoding="utf-8")
            return result.returncode, out.read_text(encoding="utf-8").strip(), result.stdout + result.stderr

    def test_the_input_only_reaches_the_step_from_a_manual_run(self):
        self.assertIn("github.event_name == 'workflow_dispatch'", self.env_expr)
        self.assertIn("inputs.library_tag", self.env_expr)

    def test_without_a_pin_the_latest_library_release_is_used(self):
        for validation in (False, True):
            code, output, log = self.run_step(library_tag="", validation=validation)
            self.assertEqual((code, output), (0, "tag=v42-20261206004418"), log)

    def test_a_validation_run_can_pin_a_library_release(self):
        code, output, log = self.run_step(library_tag="v41-20261126162443", validation=True)
        self.assertEqual((code, output), (0, "tag=v41-20261126162443"), log)

    def test_a_real_release_refuses_a_pinned_library_release(self):
        code, output, log = self.run_step(library_tag="v41-20261126162443", validation=False)
        self.assertNotEqual(code, 0, log)
        self.assertEqual(output, "")
        self.assertIn("only allowed in a signing_validation run", log)

    def test_a_malformed_pin_is_refused(self):
        for bad in ("latest", "v41", "v41-20261126162443; rm -rf /", "../v41-20261126162443"):
            code, output, log = self.run_step(library_tag=bad, validation=True)
            self.assertNotEqual(code, 0, bad)
            self.assertEqual(output, "", bad)


class OptionalLibraryIndexTest(unittest.TestCase):
    """A missing optional index permits publication; corrupt supplied bytes remain fatal."""

    @classmethod
    def setUpClass(cls):
        step = next(s for s in JOBS["build_library_assets"]["steps"] if s.get("name") == "Pack library and search index assets")
        text = step["run"]
        begin, end = "# optional-prebuilt-index-begin", "# optional-prebuilt-index-end"
        cls.snippet = text[text.index(begin):text.index(end) + len(end)]

    def run_snippet(self, *, status, validation):
        import os
        import shutil
        import subprocess
        import tempfile

        bash = shutil.which("bash")
        if not bash:
            self.skipTest("bash is not available")
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            helper = root / "tool/release/fetch_prebuilt_library_index.sh"
            helper.parent.mkdir(parents=True)
            helper.write_text('if [ "$TEST_STATUS" = 0 ]; then mkdir -p "$1"; fi\nexit "$TEST_STATUS"\n')
            env = dict(os.environ, TEST_STATUS=str(status), SIGNING_VALIDATION="true" if validation else "false",
                       LIBRARY_ROOT=root.as_posix())
            result = subprocess.run([bash, "-c", "set -euo pipefail" + chr(10) + self.snippet + chr(10) + "echo reached"],
                                    cwd=root, env=env, capture_output=True, text=True, encoding="utf-8")
            marker = root / "index" / ".otzaria_prebuilt_index"
            placeholder = root / "index" / "PLACEHOLDER-NOT-A-SEARCH-INDEX.txt"
            self.assertFalse(placeholder.exists())
            return result.returncode, "reached" in result.stdout, marker.exists(), result.stdout + result.stderr

    def test_missing_index_allows_real_and_validation_publication_without_a_placeholder(self):
        for validation in (False, True):
            code, reached, marker, log = self.run_snippet(status=3, validation=validation)
            self.assertEqual((code, reached, marker), (0, True, False), log)
            self.assertIn("without an optional prebuilt index", log)

    def test_any_other_failure_stops_both_modes(self):
        for status in (1, 2, 4):
            for validation in (False, True):
                code, reached, marker, log = self.run_snippet(status=status, validation=validation)
                self.assertEqual((code, reached, marker), (status, False, False), log)

    def test_present_verified_index_is_marked_for_installers(self):
        for validation in (False, True):
            code, reached, marker, log = self.run_snippet(status=0, validation=validation)
            self.assertEqual((code, reached, marker), (0, True, True), log)


class AndroidVerificationKnowsTheValidationKeyTest(unittest.TestCase):
    """In a signing_validation run the APK is signed with a throw-away key that build_android creates. Every later
    step that checks the APK against the authorised signers must be told that key's public fingerprint, or it
    rejects the very APK the run built (found by the validation run: 'signed by an unauthorized key' in the
    FULL bundle step, which runs verify-android-zip)."""

    def test_every_android_verification_after_build_android_gets_the_test_fingerprint(self):
        workflow = yaml.load(WORKFLOW.read_text(encoding="utf-8"), Loader=UniqueKeyLoader)
        checked = 0
        for job_name, job in workflow["jobs"].items():
            if job_name == "build_android":
                continue  # the job that creates the key
            for step in job.get("steps", []):
                run = step.get("run", "") or ""
                if "cli.py verify-android" not in run:
                    continue
                checked += 1
                env = step.get("env", {}) or {}
                self.assertIn("SIGNING_TEST_FINGERPRINTS_ANDROID", env, f"{job_name}: {step.get('name')}")
                self.assertIn("validation_android_fingerprint", str(env["SIGNING_TEST_FINGERPRINTS_ANDROID"]),
                              f"{job_name}: {step.get('name')}")
        self.assertGreaterEqual(checked, 2)


class ExpressionEvaluatorTest(unittest.TestCase):
    """The evaluator is itself test infrastructure: pin its semantics to the documentation."""

    def ev(self, text, **ctx):
        return X.evaluate(text, ctx)

    def test_operators_return_operands(self):
        self.assertEqual(self.ev("'a' && 'b'"), "b")
        self.assertEqual(self.ev("'' && 'b'"), "")
        self.assertEqual(self.ev("'' || 'c'"), "c")
        self.assertEqual(self.ev("true && '' || 'fallback'"), "fallback", "the documented pitfall")

    def test_comparison_is_case_insensitive_and_type_coercing(self):
        self.assertTrue(self.ev("'ABC' == 'abc'"))
        self.assertTrue(self.ev("inputs.x == true", inputs={"x": True}))
        self.assertFalse(self.ev("inputs.x == true", inputs={"x": False}))
        self.assertTrue(self.ev("inputs.missing != true", inputs={}))
        self.assertTrue(self.ev("!inputs.missing", inputs={}))

    def test_functions_and_precedence(self):
        self.assertTrue(self.ev("startsWith('signing-validation-1', 'signing-validation-')"))
        self.assertTrue(self.ev("!cancelled() && (1 == 1 || 0 == 1)", _cancelled=False))
        with self.assertRaises(X.ExpressionError):
            self.ev("fromJSON('x')")


if __name__ == "__main__":
    unittest.main()
