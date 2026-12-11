"""Static guards on the macOS job of the release workflow and on the macOS scripts.

What they protect:
  * every bash script of the macOS jobs PARSES (a literal "\\n" where a line continuation was meant once
    made the identity-import step a syntax error: signed macOS builds could never have started);
  * nothing writes into the .app after its final signature, and every artifact made from it
    (DMG, update zip, FULL tar.zst, Download Assistant) is verified before it is uploaded;
  * the signing provider comes from tool/signing/policy.json, and an unsupported choice fails the job.
"""
import re
import shutil
import subprocess
import sys
import textwrap
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
WORKFLOW = ROOT / ".github" / "workflows" / "build-and-announce.yml"
sys.path.insert(0, str(Path(__file__).parent))
from test_workflow_wiring import jobs, steps  # noqa: E402


def find_bash():
    """bash for `bash -n`. On Windows `bash` may be the WSL launcher: use Git for Windows' bash or nothing."""
    if sys.platform == "win32":
        for candidate in (r"C:\Program Files\Git\bin\bash.exe", r"C:\Program Files\Git\usr\bin\bash.exe"):
            if Path(candidate).exists():
                return candidate
        return None
    return shutil.which("bash")


BASH = find_bash()


def stderr_of(done):
    return done.stderr.decode("utf-8", "replace").strip()


def run_bodies(step_text):
    """The script of a `run: |` step (dedented), or None."""
    match = re.search(r"^        run: \|\n((?:          .*\n|\n)+)", step_text + "\n", re.M)
    if not match:
        return None
    return textwrap.dedent(match.group(1))


def neutralize_expressions(script):
    return re.sub(r"\$\{\{.*?\}\}", "X", script)


class MacosWorkflowTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.text = WORKFLOW.read_text(encoding="utf-8")
        cls.job = jobs(cls.text)["build_macos"]
        cls.steps = steps(cls.job)
        cls.order = [name for name, _ in cls.steps]
        cls.body = dict(cls.steps)

    @unittest.skipIf(BASH is None, "needs bash")
    def test_every_bash_script_of_the_macos_jobs_parses(self):
        checked = 0
        for job_name in ("build_macos", "update_packages_macos"):
            for name, body in steps(jobs(self.text)[job_name]):
                script = run_bodies(body)
                if script is None or "shell: pwsh" in body:
                    continue
                checked += 1
                done = subprocess.run([BASH, "-n"], input=neutralize_expressions(script).encode("utf-8"), capture_output=True)
                self.assertEqual(done.returncode, 0, f"{job_name}: step {name!r} is not valid bash: {stderr_of(done)}")
        self.assertGreater(checked, 15)

    @unittest.skipIf(BASH is None, "needs bash")
    def test_the_signing_workflows_bash_scripts_parse(self):
        checked = 0
        for path in (ROOT / ".github" / "workflows").glob("signing_*macos*.yml"):
            text = path.read_text(encoding="utf-8")
            for job_name, job_text in jobs(text).items():
                for name, body in steps(job_text):
                    script = run_bodies(body)
                    if script is None:
                        continue
                    checked += 1
                    done = subprocess.run([BASH, "-n"], input=neutralize_expressions(script).encode("utf-8"), capture_output=True)
                    self.assertEqual(done.returncode, 0, f"{path.name} {job_name}: step {name!r}: {stderr_of(done)}")
        self.assertGreater(checked, 10)

    def test_the_import_step_reads_the_fingerprints_so_that_a_failure_stops_the_job(self):
        """The list is captured by a plain assignment (under `set -e` a failing `authorized` aborts the step) and fed
        to the loop as a here-string. A process substitution would swallow its failure, and a literal "\n" in place of a
        line continuation was a real syntax error once (test_workflow_scripts_syntax)."""
        body = self.body["Import the macOS signing identity"]
        self.assertNotRegex(body, r"done \n")
        self.assertIn("authorized=$(python3 tool/signing/cli.py authorized --purpose macos --require)", body)
        self.assertIn('done <<< "$authorized"', body)
        self.assertNotIn("< <(python3", body)

    def test_everything_that_goes_into_the_bundle_comes_before_the_final_signature(self):
        sign = self.order.index("Re-sign and verify the app bundle")
        for name in (
            "Build Flutter macOS app (Universal Binary, with retry)",  # frameworks, ONNX Runtime, plug-ins (Xcode)
            "Bundle plugins into the app bundle",
            "Build bundled zstd (macOS)",
            "Build atomic updater (macOS)",
            "Stamp installed release (macOS)",
        ):
            self.assertIn(name, self.order)
            self.assertLess(self.order.index(name), sign, f"{name} runs after the final signature")

    def test_no_step_after_the_final_signature_writes_into_the_app(self):
        sign = self.order.index("Re-sign and verify the app bundle")
        allowed = {"Notarize and staple the app (Developer ID only, not exercised)"}  # stapling adds the ticket, then everything is derived
        for name in self.order[sign + 1:]:
            if name in allowed:
                continue
            body = self.body[name]
            for pattern in (r'"\$APP_PATH/Contents[^"]*"\s*(<<|>)', r">\s*\"?\$APP_PATH", r"cp (-R )?[^\n]* \"\$APP_PATH[^\"]*\"\s*$",r"codesign [^\n]*\"\$APP_PATH\"",
                            r"touch [^\n]*\$APP_PATH", r"--stamp", r"rm [^\n]*\$APP_PATH"):
                self.assertIsNone(re.search(pattern, body), f"{name!r} modifies the .app after its final signature ({pattern})")
        # and the manifest, DMG, zip and FULL package are all derived afterwards
        for later in ("Generate application file manifest (macOS)", "Create DMG installer", "Create macOS update zip", "Create macOS FULL portable bundle"):
            self.assertLess(sign, self.order.index(later), later)

    def test_every_packaged_copy_of_the_app_is_verified_before_upload(self):
        verify = self.order.index("Verify the signed app inside the DMG, the update zip and the FULL bundle")
        for earlier in ("Sign the DMG", "Create macOS update zip", "Create macOS FULL portable bundle"):
            self.assertLess(self.order.index(earlier), verify, earlier)
        for upload in ("Upload macOS DMG", "Upload macOS update zip", "Upload macOS FULL bundle", "Upload release assets"):
            self.assertLess(verify, self.order.index(upload), upload)
        body = self.body["Verify the signed app inside the DMG, the update zip and the FULL bundle"]
        for needle in ("hdiutil attach", "ditto -x -k otzaria-macos.zip", "bsdtar -xf otzaria-macos.zip", "zstd -dc --long=27 otzaria-macos-full.tar.zst", "VERIFY_UNIVERSAL=1", "VERIFY_ENTITLEMENTS_FILE"):
            self.assertIn(needle, body)
        self.assertNotIn("continue-on-error", body.split("        run:", 1)[0])

    def test_the_assistant_is_verified_in_its_own_non_fatal_step(self):
        body = self.body["Build macOS Download Assistant (non-fatal helper tool)"]
        self.assertIn("verify_app.sh", body)
        self.assertLess(body.index("build_app.sh"), body.index("verify_app.sh"))

    def test_the_signing_provider_is_resolved_from_the_policy_and_gates_the_identity_steps(self):
        order = self.order
        resolve = order.index("Resolve the macOS signing provider")
        self.assertLess(resolve, order.index("Import the macOS signing identity"))
        body = self.body["Resolve the macOS signing provider"]
        self.assertIn("tool/signing/cli.py provider --purpose macos --require-registered", body)
        for provider in ("self_signed", "ad_hoc", "apple_developer_id"):
            self.assertIn(provider, body)
        self.assertIn("refusing to fall back to a weaker signature", body)
        for name in ("Import the macOS signing identity", "Sign the DMG", "Remove the macOS signing identity"):
            self.assertIn("SIGN_MACOS_ACTIVE == 'true'", self.body[name].split("        run:", 1)[0], name)

    def test_notarization_exists_only_for_developer_id_and_before_the_copies(self):
        order = self.order
        app = "Notarize and staple the app (Developer ID only, not exercised)"
        dmg = "Notarize and staple the DMG (Developer ID only, not exercised)"
        for name in (app, dmg):
            self.assertIn("env.MACOS_PROVIDER == 'apple_developer_id'", self.body[name].split("        run:", 1)[0])
        self.assertLess(order.index("Re-sign and verify the app bundle"), order.index(app))
        self.assertLess(order.index(app), order.index("Generate application file manifest (macOS)"))
        self.assertLess(order.index(app), order.index("Create DMG installer"))
        self.assertLess(order.index("Sign the DMG"), order.index(dmg))

    def test_apple_secrets_reach_only_the_notarization_script_environment(self):
        for number, line in enumerate(self.text.splitlines(), 1):
            if re.search(r"secrets\.APPLE_", line):
                self.assertRegex(line.strip(), r"^APPLE_[A-Z0-9_]+: \$\{\{ secrets\.APPLE_[A-Z0-9_]+ \}\}$", f"line {number}")


class MacosScriptsTest(unittest.TestCase):
    def test_policy_selects_a_provider_the_workflow_understands(self):
        from signing.common.policy import load_policy
        provider = load_policy()["signing"]["macos"]["provider"]
        self.assertIn(provider, ("self_signed", "ad_hoc", "apple_developer_id"))

    def test_the_universal_check_tests_each_slice_on_its_own(self):
        # A glob like *" arm64 "*" x86_64 "* cannot match "x86_64 arm64": the separating space is shared. Every
        # nested object was reported as "not universal" in the first CI run because of it.
        text = (ROOT / "tool" / "signing" / "macos" / "verify_app.sh").read_text(encoding="utf-8")
        self.assertNotIn('*" arm64 "*" x86_64 "*', text)
        self.assertNotIn('*" x86_64 "*" arm64 "*', text)
        self.assertIn('case " $nested_archs " in *" arm64 "*) has_arm64=1', text)
        self.assertIn('case " $nested_archs " in *" x86_64 "*) has_x86_64=1', text)

    @unittest.skipIf(BASH is None, "needs bash")
    def test_all_macos_scripts_parse(self):
        for script in sorted((ROOT / "tool" / "signing" / "macos").glob("*.sh")) + [ROOT / "tool" / "signing" / "tests" / "macos_gatekeeper_matrix.sh"]:
            done = subprocess.run([BASH, "-n", str(script)], capture_output=True, text=True)
            self.assertEqual(done.returncode, 0, f"{script.name}: {done.stderr}")


if __name__ == "__main__":
    unittest.main()


class MacosProviderDocsAgreeWithPolicyTest(unittest.TestCase):
    """policy.json is the source of truth; the docs must name the same macOS provider and never present the other as current."""

    DOCS = ("code-signing.md", "OWNER-ACTIONS.md", "signing-coverage.md", "fix-round-report.md")

    def test_every_doc_that_states_the_macos_choice_names_the_policy_provider(self):
        import json
        policy = json.loads((ROOT / "tool" / "signing" / "policy.json").read_text(encoding="utf-8"))
        provider = policy["signing"]["macos"]["provider"]
        for name in self.DOCS:
            text = (ROOT / "docs" / "security" / name).read_text(encoding="utf-8")
            self.assertIn(provider, text, f"{name} does not mention the macOS provider from policy.json ({provider})")

    def test_the_owner_actions_do_not_present_ad_hoc_as_the_macos_route(self):
        text = (ROOT / "docs" / "security" / "OWNER-ACTIONS.md").read_text(encoding="utf-8")
        line = next(l for l in text.splitlines() if l.startswith("* **macOS:**"))
        self.assertIn("self_signed", line)
        self.assertNotIn("המסלול הוא `ad_hoc`", line)
