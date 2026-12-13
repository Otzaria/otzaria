"""Authorization for real production keys and single-job reruns."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

import yaml

from .shell import usable_bash

ROOT = Path(__file__).resolve().parents[3]
SCRIPT = ROOT / "tool/signing/release/authorize_production.sh"
BASH = usable_bash()
OWNERS = (216508796, 116633732)


@unittest.skipUnless(BASH and shutil.which("jq"), "requires bash and jq")
class ProductionAttemptTest(unittest.TestCase):
    def run_guard(self, origin, trigger, *, returned_origin=None, attempt=2, mode="enforce", **env):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            policy = root / "tool/signing/policy.json"
            policy.parent.mkdir(parents=True)
            policy.write_text(json.dumps({"enforcement": {"mode": mode}}), encoding="utf-8")
            curl = root / "curl"
            curl.write_text('#!/bin/sh\nprintf "%s\\n" "$ATTEMPT_RESPONSE"\n', encoding="utf-8", newline="\n")
            curl.chmod(0o700)
            response = {"id": 11, "run_attempt": attempt,
                        "actor": {"id": origin if returned_origin is None else returned_origin},
                        "triggering_actor": {"id": trigger}}
            variables = {
                **{key: os.environ[key] for key in ("PATH", "SystemRoot", "TEMP", "TMP") if key in os.environ},
                "GITHUB_REPOSITORY": "Otzaria/otzaria",
                "GITHUB_REF": "refs/heads/dev", "GITHUB_EVENT_NAME": "workflow_dispatch",
                "GITHUB_API_URL": "https://example.invalid", "GITHUB_RUN_ID": "11",
                "GITHUB_RUN_ATTEMPT": "2", "GITHUB_ACTOR_ID": str(origin),
                "USE_SIGNING_ENVIRONMENT": "true", "GH_TOKEN": "fixture", "ATTEMPT_RESPONSE": json.dumps(response),
                **env,
            }
            # Prepend the fixture inside Bash so Git Bash uses its POSIX path
            # and separator after converting the native Windows environment.
            result = subprocess.run(
                [BASH, "-c", 'export PATH="$PWD:$PATH"; source "$1"', "bash", SCRIPT.as_posix()],
                cwd=root,
                env=variables,
                capture_output=True,
            )
            return result

    def test_each_owner_can_start_or_resume_the_other_owners_run(self):
        for original in OWNERS:
            for trigger in OWNERS:
                with self.subTest(original=original, trigger=trigger):
                    result = self.run_guard(original, trigger)
                    self.assertEqual(result.returncode, 0, result.stderr.decode(errors="replace"))

    def test_unauthorized_actors_untrusted_attempts_and_report_mode_are_refused(self):
        for original, trigger, overrides in (
            (90, OWNERS[0], {}), (OWNERS[1], 90, {}), (OWNERS[0], None, {}),
            (OWNERS[0], OWNERS[0], {"attempt": 1}), (OWNERS[0], OWNERS[0], {"returned_origin": OWNERS[1]}),
            (OWNERS[0], OWNERS[1], {"mode": "report"}), (OWNERS[0], OWNERS[1], {"GITHUB_REF": "refs/heads/main"}),
            (OWNERS[0], OWNERS[0], {"USE_SIGNING_ENVIRONMENT": ""}),
        ):
            with self.subTest(original=original, trigger=trigger, overrides=overrides):
                self.assertNotEqual(self.run_guard(original, trigger, **overrides).returncode, 0)

    def test_privileged_jobs_recheck_the_actual_attempt(self):
        workflow = yaml.safe_load((ROOT / ".github/workflows/build-and-announce.yml").read_text(encoding="utf-8"))
        jobs = workflow["jobs"]
        for name in ("signing_preflight", "prepare_release", "bump_version", "build_windows", "build_windows_arm64",
                     "build_windows_installer", "build_macos", "build_linux", "build_android", "create_release"):
            job = jobs[name]
            checks = [i for i, step in enumerate(job["steps"])
                      if step.get("uses", "").endswith("/.github/actions/authorize-production-release")]
            self.assertEqual(len(checks), 1, name)
            self.assertEqual(job["permissions"]["actions"], "read", name)
            following = job["steps"][checks[0]+1:]
            self.assertTrue(following, name)
            if name == "create_release":
                self.assertIn("Publish the release", [step.get("name") for step in following])
