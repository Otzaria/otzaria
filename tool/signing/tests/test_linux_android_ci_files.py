"""Static guards on the scripts and workflows of the Linux/Android verification (no Docker, no Android needed).

The real behavior is proven by CI (signing_install_linux.yml, signing_android_verify.yml); these tests keep
the files syntactically sound, bounded, pinned and free of weakening switches."""
import re
import shutil
import subprocess
import sys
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


if __name__ == "__main__":
    unittest.main()
