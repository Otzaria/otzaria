"""Static guards on the scripts and workflows of the Linux/Android verification (no Docker, no Android needed).

The real behavior is proven by CI (signing_install_linux.yml, signing_android_verify.yml); these tests keep
the files syntactically sound, bounded, pinned and free of weakening switches."""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import textwrap
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[3]
SCRIPTS = sorted([*(REPO / "tool/signing/linux").glob("*.sh"), *(REPO / "tool/signing/android").glob("*.sh")])
WORKFLOWS = [REPO / ".github/workflows/signing_install_linux.yml", REPO / ".github/workflows/signing_android_verify.yml"]


class ScriptsTest(unittest.TestCase):
    def test_there_are_scripts(self):
        names = {p.name for p in SCRIPTS}
        for expected in ("sign_rpm.sh", "check_rpm_package.sh", "check_deb_package.sh", "check_full_and_swap.sh",
                         "check_assistant_tarball.sh", "sample_app.sh", "ci_aab_scenario.sh",
                         "ci_full_bundle_scenario.sh", "emulator_update_scenario.sh"):
            self.assertIn(expected, names)

    @unittest.skipUnless(shutil.which("bash") and sys.platform != "win32", "runs on Linux and macOS (the Windows bash may be the WSL launcher)")
    def test_every_script_parses(self):
        for script in SCRIPTS:
            result = subprocess.run(["bash", "-n", str(script)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, f"{script.name}: {result.stderr}")

    def test_scripts_use_lf_and_no_trace_of_secrets(self):
        for script in SCRIPTS:
            data = script.read_bytes()
            self.assertNotIn(b"\r\n", data, script.name)
            text = data.decode("utf-8")
            self.assertNotRegex(text, r"set\s+-[a-z]*x", script.name)  # no shell tracing near key material
            if script.name == "sign_rpm.sh":
                continue  # it pipes the secret into gpg on purpose; the scenarios must never print one
            # printing the VALUE of a signing secret variable (mentioning its name in a message is fine)
            self.assertNotRegex(text, r"(echo|printf)[^\n]*\$\{?(LINUX_RPM_SIGNING_\w+|RELEASE_GPG_\w+)\b(?!:\?)", script.name)

    def test_test_scripts_never_reference_a_production_key(self):
        for script in SCRIPTS:
            if script.name == "sign_rpm.sh":
                continue
            self.assertNotIn("--production", script.read_text(encoding="utf-8"), script.name)

    def test_the_rpm_scenario_gates_on_the_signature_line_not_the_exit_code(self):
        text = (REPO / "tool/signing/linux/check_rpm_package.sh").read_text(encoding="utf-8")
        self.assertIn("signature, key (ID|fingerprint:?) [0-9a-f]+: OK", text)
        for needle in ("rpm -qplv", "SHA256HEADER", "localpkg_gpgcheck=1", "--dbpath"):
            self.assertIn(needle, text)


class WorkflowsTest(unittest.TestCase):
    def test_actions_are_pinned_jobs_are_bounded_and_nothing_continues_on_error(self):
        for path in WORKFLOWS:
            text = path.read_text(encoding="utf-8")
            self.assertNotIn("continue-on-error", text, path.name)
            self.assertRegex(text, r"(?m)^permissions:\n  contents: read\n", path.name)
            for uses in re.findall(r"(?m)^\s*-?\s*uses: (\S+)", text):
                if uses.startswith("./"):
                    continue
                self.assertRegex(uses, r"^[\w.-]+/[\w./-]+@[0-9a-f]{40}$", f"{path.name}: {uses}")
            jobs = re.findall(r"(?m)^  ([a-z][\w-]*):\n", text.split("\njobs:\n", 1)[1])
            self.assertGreaterEqual(len(jobs), 4, path.name)
            for job in jobs:
                block = text.split(f"\n  {job}:\n", 1)[1]
                block = re.split(r"\n  [a-z][\w-]*:\n", block, maxsplit=1)[0]
                if "    uses: ./.github/workflows/ci_gate.yml\n" in block:
                    # a reusable-workflow call cannot carry timeout-minutes (its own jobs do); it must be the run-ci gate
                    self.assertEqual(job, "gate", f"{path.name}: only the run-ci gate may be a reusable-workflow call")
                    continue
                self.assertIn("timeout-minutes:", block, f"{path.name}: job {job} is unbounded")
                # the heavy jobs wait for the run-ci label like the other CI workflows of the repository
                self.assertIn("    needs: gate\n    if: needs.gate.outputs.run == 'true'\n", block, f"{path.name}: job {job} does not wait for the run-ci gate")

    def test_matrix_values_reach_scripts_only_through_env(self):
        # tool/signing/lint_workflows.py [injection]: no expression inside a run script of a signing step
        for path in WORKFLOWS:
            for run in re.findall(r"(?ms)^        run: ?[|>]?-?\n?(.*?)(?=^      - |^  [a-z]|\Z)", path.read_text(encoding="utf-8")):
                self.assertNotRegex(run, r"\$\{\{\s*matrix\.", path.name)

    def test_the_emulator_action_is_pinned_and_the_runtime_is_capped(self):
        text = WORKFLOWS[1].read_text(encoding="utf-8")
        self.assertRegex(text, r"reactivecircus/android-emulator-runner@[0-9a-f]{40}")
        self.assertRegex(text, r"emulator:\n(?:.*\n)*?    timeout-minutes: \d+")

    def test_bundletool_is_verified_by_hash(self):
        text = WORKFLOWS[1].read_text(encoding="utf-8")
        self.assertRegex(text, r"BUNDLETOOL_SHA256: [0-9a-f]{64}")
        self.assertIn("sha256sum -c -", text)


@unittest.skipUnless(shutil.which("bash") and shutil.which("jq") and sys.platform != "win32",
                     "runs the workflow's Bash/jq step on Linux and macOS")
class ArtifactVisibilityTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        text = WORKFLOWS[0].read_text(encoding="utf-8")
        cls.job = text.split("\n  raw-artifact:\n", 1)[1].split("\n  dart-update-tests:\n", 1)[0]
        step = cls.job.split("      - name: Wait for the uploaded artifact in the run list\n", 1)[1]
        cls.step = step.split("      - uses:", 1)[0]
        run = re.search(r"^        run: \|\n((?:          .*\n|\n)+)", cls.step, re.M)
        cls.script = textwrap.dedent(run.group(1))

    @staticmethod
    def listing(*pages):
        return [{"total_count": sum(map(len, pages)), "artifacts": page} for page in pages]

    def run_wait(self, responses, artifact_id="42", api_exit=0):
        with tempfile.TemporaryDirectory(prefix="artifact-visibility-") as directory:
            root = Path(directory)
            (root / "responses.json").write_text(json.dumps(responses), encoding="utf-8")
            fake_gh = "#!" + sys.executable + "\n" + textwrap.dedent("""\
                import json, os, sys
                from pathlib import Path
                root = Path(os.environ["ARTIFACT_TEST_ROOT"])
                requests = root / "requests.jsonl"
                index = len(requests.read_text().splitlines()) if requests.exists() else 0
                with requests.open("a") as log:
                    log.write(json.dumps(sys.argv[1:]) + "\\n")
                if os.environ["ARTIFACT_TEST_API_EXIT"] != "0":
                    print("HTTP 403: forbidden", file=sys.stderr)
                    sys.exit(int(os.environ["ARTIFACT_TEST_API_EXIT"]))
                responses = json.loads((root / "responses.json").read_text())
                print(json.dumps(responses[min(index, len(responses) - 1)]))
                """)
            (root / "gh").write_text(fake_gh, encoding="utf-8")
            (root / "sleep").write_text('#!/bin/sh\nprintf "%s\\n" "$*" >> "$ARTIFACT_TEST_ROOT/sleeps"\n', encoding="utf-8")
            for command in ("gh", "sleep"):
                (root / command).chmod(0o700)
            env = dict(os.environ, PATH=str(root) + os.pathsep + os.environ["PATH"],
                       GH_TOKEN="artifact-test-token", GITHUB_REPOSITORY="Otzaria/otzaria", GITHUB_RUN_ID="1234",
                       ARTIFACT_ID=artifact_id, ARTIFACT_TEST_ROOT=str(root), ARTIFACT_TEST_API_EXIT=str(api_exit))
            result = subprocess.run([shutil.which("bash"), "-c", self.script], env=env,
                                    capture_output=True, text=True, timeout=10)
            requests = root / "requests.jsonl"
            calls = [json.loads(line) for line in requests.read_text().splitlines()] if requests.exists() else []
            sleeps = (root / "sleeps").read_text().splitlines() if (root / "sleeps").exists() else []
            for call in calls:
                self.assertEqual(call, ["api", "--paginate", "--slurp",
                                       "repos/Otzaria/otzaria/actions/runs/1234/artifacts?per_page=100&page=1"])
            return result, calls, sleeps

    def test_waits_for_exact_upload_id_after_old_same_name_and_later_page(self):
        old = {"id": 41, "name": "raw-probe"}
        wanted = {"id": 42, "name": "raw-probe"}
        other = {"id": 999, "name": "another-job"}
        result, calls, sleeps = self.run_wait([
            self.listing([old]), self.listing([other, old]), self.listing([other, old], [wanted])])
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(calls), 3)
        self.assertEqual(sleeps, ["5", "5"])
        self.assertIn("Artifact 42 is visible in run 1234 (attempt 3)", result.stdout)

    def test_missing_id_times_out_without_accepting_another_artifact(self):
        result, calls, sleeps = self.run_wait([self.listing([{"id": 41, "name": "raw-probe"}])])
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(len(calls), 12)
        self.assertEqual(sleeps, ["5"] * 11)
        self.assertIn("::error::Artifact 42 did not become visible in run 1234", result.stdout)

    def test_exact_id_must_survive_the_download_actions_latest_name_filter(self):
        result, calls, _ = self.run_wait([self.listing([
            {"id": 42, "name": "raw-probe"}, {"id": 43, "name": "raw-probe"}])])
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(len(calls), 12)
        self.assertNotIn("is visible", result.stdout)

    def test_api_failure_is_not_treated_as_visibility_or_silenced(self):
        result, calls, sleeps = self.run_wait([self.listing([])], api_exit=1)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(len(calls), 1)
        self.assertEqual(sleeps, [])
        self.assertIn("HTTP 403", result.stderr)

    def test_missing_or_invalid_upload_id_fails_before_the_api(self):
        for artifact_id in ("", "0", "not-a-number"):
            with self.subTest(artifact_id=artifact_id):
                result, calls, sleeps = self.run_wait([self.listing([])], artifact_id=artifact_id)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual((calls, sleeps), ([], []))

    def test_wait_is_bounded_and_download_keeps_the_original_id_and_strict_digest(self):
        self.assertIn("timeout-minutes: 2", self.step)
        self.assertIn("GH_TOKEN: ${{ github.token }}", self.step)
        self.assertIn("ARTIFACT_ID: ${{ steps.raw_probe.outputs.artifact-id }}", self.step)
        self.assertIn("      contents: read\n      actions: read", self.job)
        self.assertIn("artifact-ids: ${{ steps.raw_probe.outputs.artifact-id }}", self.job)
        self.assertIn("github-token: ${{ github.token }}", self.job)
        self.assertIn("digest-mismatch: error", self.job)
        self.assertLess(self.job.index("id: raw_probe"), self.job.index("Wait for the uploaded artifact"))
        self.assertLess(self.job.index("Wait for the uploaded artifact"), self.job.index("uses: actions/download-artifact@"))


if __name__ == "__main__":
    unittest.main()
