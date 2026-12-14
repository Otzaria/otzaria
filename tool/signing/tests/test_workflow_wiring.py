"""Static guards on how the release workflow uses the signing tooling.

Text based on purpose (PyYAML is not guaranteed on every runner). They fail when
someone later adds an unsigned ISCC call, leaves a certificate imported without
cleanup, puts a signing secret in a script body, or marks a signing step
continue-on-error.
"""
import json
import os
import re
import shutil
import subprocess
import textwrap
import unittest
from pathlib import Path

BASH = shutil.which("bash")
PWSH = shutil.which("pwsh")
WORKFLOW = Path(__file__).resolve().parents[3] / ".github" / "workflows" / "build-and-announce.yml"
SIGNING_SECRETS = re.compile(
    r"secrets\.(WINDOWS_SIGNING_\w+|MACOS_SIGNING_\w+|LINUX_RPM_SIGNING_\w+|RELEASE_GPG_\w+)"
)


def _json_tool_works():
    """release_tag.sh needs jq or python3 inside bash; a Windows python3 App Execution Alias stub does not count."""
    if not BASH:
        return False
    for probe in ("jq --version", "python3 -c pass"):
        if subprocess.run([BASH, "-c", probe], capture_output=True).returncode == 0:
            return True
    return False


def jobs(text):
    """{job name: text of its block}."""
    matches = list(re.finditer(r"^  ([a-z_0-9]+):\s*$", text, re.M))
    out = {}
    for index, match in enumerate(matches):
        end = matches[index + 1].start() if index + 1 < len(matches) else len(text)
        out[match.group(1)] = text[match.start():end]
    return out


def steps(job_text):
    """[(name, text)] of the steps of a job block."""
    parts = re.split(r"^      - name: ", job_text, flags=re.M)[1:]
    return [(part.split("\n", 1)[0].strip(), part) for part in parts]


class WorkflowWiringTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.text = WORKFLOW.read_text(encoding="utf-8")
        cls.jobs = jobs(cls.text)

    def test_rpm_evidence_gets_the_throw_away_public_key_in_a_validation_run(self):
        # The validation RPM is signed by a subkey; only its public key ties the subkey id to the authorized primary.
        action = (WORKFLOW.parents[1] / "actions" / "validation-test-keys" / "action.yml").read_text(encoding="utf-8")
        self.assertIn("VALIDATION_LINUX_RPM_PUBLIC_KEY=$out/otzaria-linux-rpm-signing-key.asc", action)
        step = self.text.split("Record the native signature evidence (build_linux)", 1)[1].split("- name:", 1)[0]
        self.assertIn('--public-key "$VALIDATION_LINUX_RPM_PUBLIC_KEY"', step)
        self.assertIn("--method rpm", step)

    def test_the_gate_checks_update_packages_against_the_version_tag_not_the_temporary_draft_tag(self):
        # A validation draft is tagged signing-validation-<run>-<attempt>; its update packages still target the app's version tag.
        step = self.text.split("cli.py gate --repository", 1)[1].split("--run-attempt", 1)[0]
        self.assertIn('--update-target-tag "$UPDATE_TARGET_TAG"', step)
        self.assertIn("UPDATE_TARGET_TAG=$(bash tool/version/release_tag.sh", self.text)
        cli = (WORKFLOW.parents[2] / "tool" / "signing" / "release" / "cli.py").read_text(encoding="utf-8")
        self.assertIn("release_tag=update_target_tag or tag", cli)

    def _update_target_step(self):
        return self.text.split("- name: Work out the tag the update packages target", 1)[1].split("\n      - name:", 1)[0]

    @staticmethod
    def _pubspec_version(root):
        line = next(l for l in (root / "pubspec.yaml").read_text(encoding="utf-8").splitlines() if l.startswith("version:"))
        return line.split()[1].split("+")[0]

    def test_update_target_tag_is_written_once_from_the_official_version_and_never_from_an_input(self):
        # No input, expression, job or workflow env may supply the value: the single writer is the derivation step.
        self.assertEqual(len(re.findall(r"UPDATE_TARGET_TAG\s*:", self.text)), 0, "UPDATE_TARGET_TAG must not be set through an env mapping")
        self.assertEqual(len(re.findall(r"UPDATE_TARGET_TAG=", self.text)), 1)
        step = self._update_target_step()
        self.assertNotIn("${{", step)
        self.assertNotIn("inputs.", step)
        self.assertIn("grep '^version:' pubspec.yaml", step)
        self.assertIn('bash tool/version/release_tag.sh "$version" "$GITHUB_REF" "$GITHUB_RUN_NUMBER"', step)
        dispatch = self.text.split("workflow_dispatch:", 1)[1].split("\njobs:", 1)[0]
        names = re.findall(r"^      ([a-z_0-9]+):\s*$", dispatch, re.M)
        self.assertTrue(names, "workflow_dispatch inputs not found")
        for name in names:
            self.assertNotRegex(name, r"(?i)update|target", f"input {name} could steer the update target")
        for line in self.text.splitlines():
            if "inputs." in line:
                self.assertNotIn("UPDATE_TARGET_TAG", line)

    @unittest.skipUnless(BASH and _json_tool_works(), "bash with a working jq or python3 needed")
    def test_update_target_tag_step_ignores_a_preset_environment_value(self):
        import os
        import tempfile

        root = WORKFLOW.parents[2]
        script = textwrap.dedent(self._update_target_step().split("run: |\n", 1)[1])
        expected = subprocess.run(
            [BASH, "tool/version/release_tag.sh", self._pubspec_version(root), "refs/heads/dev", "77"],
            cwd=root, capture_output=True, text=True, check=True).stdout.strip()
        with tempfile.TemporaryDirectory() as tmp:
            env_file = Path(tmp) / "github_env"
            env_file.write_text("", encoding="utf-8")
            env = dict(os.environ, GITHUB_ENV=str(env_file), GITHUB_REF="refs/heads/dev", GITHUB_RUN_NUMBER="77",
                       UPDATE_TARGET_TAG="9.9.9+1", INPUT_UPDATE_TARGET_TAG="9.9.9+1", RELEASE_TAG="9.9.9+1")
            subprocess.run([BASH, "-c", script], cwd=root, env=env, check=True, capture_output=True)
            self.assertEqual(env_file.read_text(encoding="utf-8").strip(), f"UPDATE_TARGET_TAG={expected}")
        self.assertNotIn("9.9.9", expected)

    def test_every_iscc_call_goes_through_the_signing_arguments(self):
        calls = [l for l in self.text.splitlines() if '"$env:ISCC"' in l and "&" in l]
        self.assertGreaterEqual(len(calls), 5)
        for line in calls:
            self.assertIn("inno_args.ps1", line, line)

    def test_jobs_that_sign_define_their_switch(self):
        for switch in ("SIGN_WINDOWS", "SIGN_MACOS", "SIGN_LINUX"):
            for name, block in self.jobs.items():
                if f"env.{switch}" in block:
                    self.assertTrue(re.search(rf"^      {switch}: ", block, re.M), f"{name} lacks {switch}")

    def test_every_imported_identity_is_removed_with_always(self):
        for name, block in self.jobs.items():
            for imp, rem in (
                ("Import the Windows signing certificate", "remove_certificate.ps1"),
                ("Import the macOS signing identity", "remove_identity.sh"),
            ):
                if imp in block:
                    removal = [t for n, t in steps(block) if rem in t]
                    self.assertTrue(removal, f"{name}: {imp} without a removal step")
                    self.assertIn("if: always()", removal[0], name)

    def test_signing_secrets_are_only_mapped_into_env_never_in_scripts(self):
        for number, line in enumerate(self.text.splitlines(), 1):
            if SIGNING_SECRETS.search(line):
                self.assertTrue(re.search(r"^[A-Z_0-9]+: \$\{\{ .* \}\}$", line.strip()), f"line {number}: {line.strip()}")

    def test_signing_and_verification_steps_never_continue_on_error(self):
        pattern = re.compile(r"sign|verify|signature|signing identity|signing certificate", re.I)
        checked = 0
        for name, block in self.jobs.items():
            for step_name, body in steps(block):
                if pattern.search(step_name) and ("tool/signing" in body or "SIGN_" in body):
                    checked += 1
                    header = body.split("        run:", 1)[0]
                    self.assertNotIn("continue-on-error", header, f"{name}: {step_name}")
        self.assertGreaterEqual(checked, 12)

    def test_windows_signing_happens_before_the_zip_and_the_manifest(self):
        for job, arch, zip_step, full in (
            ("build_windows", "x64", "Zip Windows build", "Build Inno Setup installer"),
            ("build_windows_arm64", "ARM64", "Zip Windows ARM64 build", "Build Inno Setup FULL installer (ARM64)"),
        ):
            order = [n for n, _ in steps(self.jobs[job])]
            sign = order.index(f"Sign the Windows binaries ({arch})")
            # everything that goes into the tree (zstd.exe included, pinned by components.json) is there BEFORE the
            # final signature, so the signed and verified tree is the packed one (test_windows_components)
            for step in ("Build differential updater helper", "Stamp installed release", "Stage pinned third-party tools"):
                self.assertLess(order.index(f"{step} ({arch})"), sign)
            for step in (zip_step, full, f"Generate application file manifest ({arch})"):
                self.assertLess(sign, order.index(step))
        x64 = dict(steps(self.jobs["build_windows"]))
        self.assertNotIn("Stage zstd for small updates (x64)", x64, "zstd is staged only through the pinned third-party step")
        self.assertIn(r'Compress-Archive -Path "build\windows\x64\runner\Release\*"', x64["Zip Windows build"])

    def test_the_installer_job_verifies_each_tree_with_the_key_that_signed_it(self):
        # signing_validation: build_windows, build_windows_arm64 and build_windows_installer each create their own
        # throw-away key, so the installer job cannot expect ITS key on a tree another job signed
        for job in ("build_windows", "build_windows_arm64"):
            self.assertIn("validation_windows_fingerprint: ${{ steps.validation_windows_key.outputs.fingerprint }}", self.jobs[job], job)
        body = dict(steps(self.jobs["build_windows_installer"]))["Verify the signed trees the installers are built from"]
        self.assertIn("X64_TREE_SIGNER", body)
        self.assertIn("ARM64_TREE_SIGNER", body)
        self.assertNotIn("-ExpectedSha256 $env:WINDOWS_SIGNING_SHA256", body)

    def test_the_patched_engine_is_pinned_in_the_verification(self):
        # flutter_windows.dll is not signed by Otzaria (components.json: class "engine"); the verifier
        # compares it with the hash the build pinned instead of skipping it.
        seen = 0
        for name in ("build_windows", "build_windows_arm64"):
            for step_name, body in steps(self.jobs[name]):
                if step_name.startswith("Sign the Windows binaries"):
                    seen += 1
                    self.assertIn("-EngineSha256 $env:PATCHED_FLUTTER_DLL_SHA256", body)
                    self.assertNotIn("-AllowUnsigned", body)
        self.assertEqual(seen, 2)

    def test_macos_signs_before_manifest_dmg_and_zip(self):
        order = [n for n, _ in steps(self.jobs["build_macos"])]
        resign = order.index("Re-sign and verify the app bundle")
        for later in ("Generate application file manifest (macOS)", "Create DMG installer", "Create macOS update zip"):
            self.assertLess(resign, order.index(later), later)
        self.assertLess(order.index("Create DMG installer"), order.index("Sign the DMG"))

    @unittest.skipUnless(BASH, "bash is unavailable")
    def test_native_signing_steps_parse_as_bash(self):
        for job, step in (
            ("build_macos", "Import the macOS signing identity"),
            ("build_linux", "Sign the RPM package"),
        ):
            body = dict(steps(self.jobs[job]))[step]
            run = body.split("        run: |\n", 1)[1]
            shell_lines = []
            for line in run.splitlines():
                if line and not line.startswith("          "):
                    break
                shell_lines.append(line)
            result = subprocess.run([BASH, "-n"], input=textwrap.dedent("\n".join(shell_lines)).encode("utf-8"),
                                    capture_output=True, check=False)
            output = (result.stdout + result.stderr).decode("utf-8", "replace")
            self.assertEqual(result.returncode, 0, f"{step}: {output}")

    def test_native_and_real_artifact_smoke_obey_the_ci_gate(self):
        for name in ("signing_native_smoke.yml", "signing_real_artifacts_smoke.yml"):
            blocks = jobs(WORKFLOW.with_name(name).read_text(encoding="utf-8"))
            self.assertIn("uses: ./.github/workflows/ci_gate.yml", blocks["gate"])
            for job in ("windows", "macos", "linux", "android"):
                self.assertIn("needs: gate", blocks[job])
                self.assertIn("if: needs.gate.outputs.run == 'true'", blocks[job])

    def test_rpm_is_signed_before_anything_reads_it_back(self):
        order = [n for n, _ in steps(self.jobs["build_linux"])]
        self.assertLess(order.index("Build and Patch Linux RPM package"), order.index("Sign the RPM package"))
        self.assertLess(order.index("Sign the RPM package"), order.index("Find and prepare Linux packages"))

    def test_android_is_verified_before_upload_and_packing(self):
        order = [n for n, _ in steps(self.jobs["build_android"])]
        self.assertLess(order.index("Verify the APK signature"), order.index("Upload apk"))
        full = [n for n, _ in steps(self.jobs["build_android_full"])]
        self.assertLess(full.index("Verify the downloaded APK signature"), full.index("Create Android FULL bundle"))
        body = dict(steps(self.jobs["build_android_full"]))["Create Android FULL bundle"]
        self.assertIn("verify-android-zip", body)

    ATTEST_JOBS = {
        "build_library_assets", "build_windows", "build_windows_arm64", "build_windows_installer", "build_linux",
        "build_android", "build_android_full", "build_macos", "update_packages_windows", "update_packages_linux",
        "update_packages_macos",
    }

    def test_oidc_and_attestation_permissions_are_per_job_and_only_where_needed(self):
        self.assertEqual(len(re.findall(r"^permissions:", self.text, re.M)), 1)  # workflow level unchanged
        top = self.text.split("jobs:", 1)[0]
        self.assertNotIn("id-token", top)
        with_oidc = {n for n, b in self.jobs.items() if "id-token: write" in b}
        # trigger_google_play_deploy only passes the permission down: deploy-google-play.yml (a reusable workflow
        # that now attests the AAB it uploads) cannot be granted more than its caller holds.
        self.assertEqual(with_oidc, self.ATTEST_JOBS | {"create_release", "trigger_google_play_deploy"})
        for name in with_oidc:
            block = self.jobs[name]
            self.assertIn("attestations: write", block, name)
            # job-level permissions replace the inherited ones; the pass-through caller needs no write access
            self.assertIn("contents: read" if name == "trigger_google_play_deploy" else "contents: write", block, name)

    def test_every_uploading_job_attests_its_record(self):
        for name in self.ATTEST_JOBS:
            block = self.jobs[name]
            self.assertIn("tool/release/upload_release_assets.sh", block, name)
            attest = [t for n, t in steps(block) if n == "Attest the uploaded release assets"]
            self.assertEqual(len(attest), 1, name)
            self.assertIn("records: release-record", attest[0])
            # provenance is independent of the signing keys: no signing key, no condition on sign_release
            self.assertNotIn("sign_release", attest[0], name)
            self.assertIn("github.repository == 'Otzaria/otzaria' || env.SIGNING_VALIDATION == 'true'", attest[0])
            self.assertNotIn("continue-on-error", attest[0], name)
            order = [n for n, _ in steps(block)]
            self.assertLess(order.index("Attest the uploaded release assets"), order.index("Upload release record"), name)

    def test_optional_update_attestations_require_an_upload_and_block_signed_failures(self):
        publish = self.jobs["create_release"].split("    outputs:", 1)[0]
        self.assertIn("needs.prepare_release.outputs.sign_release != 'true' ||", publish)
        for name in ("update_packages_windows", "update_packages_linux", "update_packages_macos"):
            self.assertIn(f"needs.{name}.result == 'success'", publish)
            job_steps = dict(steps(self.jobs[name]))
            upload = next(body for step_name, body in job_steps.items()
                          if step_name.startswith("Publish differential update packages"))
            self.assertIn("continue-on-error: ${{ needs.prepare_release.outputs.sign_release != 'true' }}", upload)
            self.assertLess(upload.index("exit 0"), upload.index('echo "uploaded=true"'))
            self.assertLess(upload.index("upload_release_assets.sh"), upload.index('echo "uploaded=true"'))
            self.assertIn("steps.publish_updates.outputs.uploaded == 'true'",
                          job_steps["Attest the uploaded release assets"])

    def test_attest_action_is_pinned_to_a_commit(self):
        action = (WORKFLOW.parents[1] / "actions" / "attest-release-record" / "action.yml").read_text(encoding="utf-8")
        match = re.search(r"uses: actions/attest@([0-9a-f]{40})\s*$", action, re.M)
        self.assertTrue(match, "actions/attest must be pinned to a full commit SHA")
        self.assertNotIn("continue-on-error", action)
        self.assertIn("subject-checksums", action)
        self.assertIn("if: steps.subjects.outputs.present == 'true'", action)

    def test_the_signing_policy_runs_first_so_a_failure_stops_every_downstream_job(self):
        order = [n for n, _ in steps(self.jobs["signing_preflight"])]
        # The rollout guard also runs before version bumps and builds; it cannot be deferred until publication.
        self.assertEqual(order[-3:], ["Check the signing policy for this run", "Decide whether this release is signed",
                                     "Validate library metadata rollout"])
        body = dict(steps(self.jobs["signing_preflight"]))["Check the signing policy for this run"]
        self.assertNotIn("continue-on-error", body.split("run:", 1)[0])
        self.assertNotIn("${{", body.split("run:", 1)[1])  # values reach the script through env only
        # bump_version (which pushes a commit) waits for it; every job that gates on the build stack
        # depends on bump_version, so a failed preflight stops everything before anything is built
        self.assertIn("needs: [signing_preflight]", self.jobs["bump_version"])
        for name in ("build_windows", "build_linux", "build_android", "build_macos", "prepare_release"):
            self.assertIn("bump_version", self.jobs[name].split("steps:", 1)[0], name)

    def test_library_metadata_rollout_is_gated_before_builds_and_identifies_the_exact_release(self):
        guard = dict(steps(self.jobs["signing_preflight"]))["Validate library metadata rollout"]
        self.assertIn("if: vars.OTZARIA_LIBRARY_METADATA == 'true' && env.OFFICIAL_PRODUCTION == 'true' && steps.route.outputs.sign_release == 'true'", guard)
        self.assertIn("python3 tool/release/library_release_routing.py --activation", guard)
        self.assertNotIn("continue-on-error", guard)
        enabled = "--dart-define=OTZARIA_LIBRARY_METADATA=${{ vars.OTZARIA_LIBRARY_METADATA == 'true' && env.OFFICIAL_PRODUCTION == 'true' && needs.prepare_release.outputs.sign_release == 'true' }}"
        tag = "--dart-define=OTZARIA_RELEASE_TAG=${{ needs.prepare_release.outputs.tag }}"
        for name in ("build_windows", "build_windows_arm64", "build_linux", "build_android", "build_macos"):
            block = self.jobs[name]
            self.assertEqual(block.count(enabled), 1, name)
            self.assertEqual(block.count(tag), 1, name)
            self.assertIn("prepare_release", block.split("steps:", 1)[0], name)
        self.assertEqual(self.text.count(enabled), 5)
        self.assertEqual(self.text.count(tag), 5)

    ASSISTANT_BUILD_STEPS = (
        ("build_windows", "Build Download Assistant (non-fatal helper tool)"),
        ("build_linux", "Build Linux Download Assistant (non-fatal helper tool)"),
        ("build_macos", "Build macOS Download Assistant (non-fatal helper tool)"),
    )

    def test_assistants_share_the_application_gate_exact_tag_and_verified_floor(self):
        guard = dict(steps(self.jobs["signing_preflight"]))["Validate library metadata rollout"]
        self.assertIn("id: library_metadata", guard)
        self.assertIn("from tool.release.set_library_metadata_floor import read_source", guard)
        self.assertLess(guard.index("--activation"), guard.index("minimum_sequence={read_source()}"))
        self.assertIn("library_metadata_floor: ${{ steps.library_metadata.outputs.minimum_sequence }}",
                      self.jobs["signing_preflight"].split("    steps:", 1)[0])
        self.assertIn("library_metadata_floor: ${{ needs.signing_preflight.outputs.library_metadata_floor }}",
                      self.jobs["prepare_release"].split("    steps:", 1)[0])
        enabled = "ASSISTANT_LEDGER_ENABLED: ${{ vars.OTZARIA_LIBRARY_METADATA == 'true' && env.OFFICIAL_PRODUCTION == 'true' && needs.prepare_release.outputs.sign_release == 'true' }}"
        for job, step_name in self.ASSISTANT_BUILD_STEPS:
            with self.subTest(job=job):
                body = dict(steps(self.jobs[job]))[step_name]
                self.assertIn(enabled, body)
                self.assertIn("ASSISTANT_RELEASE_TAG: ${{ needs.prepare_release.outputs.tag }}", body)
                self.assertIn("ASSISTANT_LEDGER_FLOOR: ${{ needs.prepare_release.outputs.library_metadata_floor }}", body)
                self.assertIn("requires the exact prepared release tag", body)
                self.assertIn("prepare_release", self.jobs[job].split("    steps:", 1)[0])
        windows = dict(steps(self.jobs["build_windows"]))[self.ASSISTANT_BUILD_STEPS[0][1]]
        self.assertIn('& "$env:ISCC" @ledgerArgs @(& ./tool/signing/windows/inno_args.ps1', windows)
        linux = dict(steps(self.jobs["build_linux"]))[self.ASSISTANT_BUILD_STEPS[1][1]]
        # The build-info tests include empty pins; only the following product build inherits the rollout floor.
        self.assertIn("env -u OTZARIA_ASSISTANT_LEDGER_MINIMUM_SEQUENCE make test\n          make\n", linux)

    @staticmethod
    def _assistant_probe_environment(enabled, floor, tag="1.2.3+77"):
        return dict(os.environ, ASSISTANT_LEDGER_ENABLED=enabled, ASSISTANT_LEDGER_FLOOR=floor,
                    ASSISTANT_RELEASE_TAG=tag, OTZARIA_ASSISTANT_RELEASE_TAG="stale-tag",
                    GITHUB_REF="refs/heads/dev", GITHUB_RUN_NUMBER="77",
                    OTZARIA_ASSISTANT_LEDGER_MINIMUM_SEQUENCE="99")

    @staticmethod
    def _assistant_fallback_tag():
        version = json.loads((WORKFLOW.parents[2] / "tool/version/version.json").read_text(encoding="utf-8"))
        hotfix = version.get("hotfix", 0)
        suffix = f".{hotfix}" if hotfix else ""
        return f"{version['version']}{suffix}+77"

    @staticmethod
    def _assistant_script(body):
        lines = []
        for line in body.split("        run: |\n", 1)[1].splitlines():
            if line and not line.startswith("          "):
                break
            lines.append(line)
        return textwrap.dedent("\n".join(lines))

    @unittest.skipUnless(BASH, "bash is unavailable")
    def test_posix_assistants_enable_only_a_positive_floor_and_clear_it_when_disabled(self):
        probe = """
        python3 - <<'PY'
        import json, os
        print(json.dumps({"tag": os.environ.get("OTZARIA_ASSISTANT_RELEASE_TAG"),
                          "floor": os.environ.get("OTZARIA_ASSISTANT_LEDGER_MINIMUM_SEQUENCE")}))
        PY
        """
        for job, step_name in self.ASSISTANT_BUILD_STEPS[1:]:
            body = dict(steps(self.jobs[job]))[step_name]
            script = self._assistant_script(body)
            # Execute the actual configuration before any build/download command.
            script = script[:script.index("\nfi") + len("\nfi")] + "\n" + textwrap.dedent(probe)
            for enabled, floor, expected in (("false", "5", None), ("true", "5", "5"),
                                             ("true", "9007199254740991", "9007199254740991")):
                with self.subTest(job=job, enabled=enabled, floor=floor):
                    result = subprocess.run([BASH, "-c", script], capture_output=True, text=True,
                                            env=self._assistant_probe_environment(enabled, floor))
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertEqual(json.loads(result.stdout), {"tag": "1.2.3+77", "floor": expected})
            fallback = subprocess.run([BASH, "-c", script], cwd=WORKFLOW.parents[2],
                                      capture_output=True, text=True,
                                      env=self._assistant_probe_environment("false", "5", tag=""))
            self.assertEqual(fallback.returncode, 0, fallback.stderr)
            self.assertEqual(json.loads(fallback.stdout), {"tag": self._assistant_fallback_tag(), "floor": None})
            missing_tag = subprocess.run([BASH, "-c", script], cwd=WORKFLOW.parents[2],
                                         capture_output=True, text=True,
                                         env=self._assistant_probe_environment("true", "5", tag=""))
            self.assertNotEqual(missing_tag.returncode, 0, missing_tag.stdout)
            self.assertIn("requires the exact prepared release tag", missing_tag.stdout)
            for floor in ("", "0", "-1", "01", "not-a-number", "9007199254740992"):
                with self.subTest(job=job, invalid_floor=floor):
                    result = subprocess.run([BASH, "-c", script], capture_output=True, text=True,
                                            env=self._assistant_probe_environment("true", floor))
                    self.assertNotEqual(result.returncode, 0, result.stdout)
                    self.assertNotIn('"tag":', result.stdout, "invalid metadata configuration reached the build")

    @unittest.skipUnless(PWSH, "PowerShell is unavailable")
    def test_windows_assistant_passes_ledger_defines_only_with_a_positive_verified_floor(self):
        body = dict(steps(self.jobs["build_windows"]))[self.ASSISTANT_BUILD_STEPS[0][1]]
        script = self._assistant_script(body)
        script = script.split("\n# ריק =", 1)[0]
        script += '\n[pscustomobject]@{tag=$env:OTZARIA_ASSISTANT_RELEASE_TAG; args=@($ledgerArgs)} | ConvertTo-Json -Compress\n'
        for enabled, floor, expected in (("false", "5", []),
                                        ("true", "5", ["/DLedgerMetadata=1", "/DLedgerMinimumSequence=5"]),
                                        ("true", "9007199254740991", ["/DLedgerMetadata=1", "/DLedgerMinimumSequence=9007199254740991"])):
            with self.subTest(enabled=enabled, floor=floor):
                result = subprocess.run([PWSH, "-NoProfile", "-NonInteractive", "-Command", script],
                                        capture_output=True, text=True,
                                        env=self._assistant_probe_environment(enabled, floor))
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(json.loads(result.stdout.splitlines()[-1]), {"tag": "1.2.3+77", "args": expected})
        fallback = subprocess.run([PWSH, "-NoProfile", "-NonInteractive", "-Command", script],
                                  cwd=WORKFLOW.parents[2], capture_output=True, text=True,
                                  env=self._assistant_probe_environment("false", "5", tag=""))
        self.assertEqual(fallback.returncode, 0, fallback.stderr)
        self.assertEqual(json.loads(fallback.stdout.splitlines()[-1]), {"tag": self._assistant_fallback_tag(), "args": []})
        missing_tag = subprocess.run([PWSH, "-NoProfile", "-NonInteractive", "-Command", script],
                                     cwd=WORKFLOW.parents[2], capture_output=True, text=True,
                                     env=self._assistant_probe_environment("true", "5", tag=""))
        self.assertNotEqual(missing_tag.returncode, 0, missing_tag.stdout)
        self.assertIn("requires the exact prepared release tag", missing_tag.stderr)
        for floor in ("", "0", "-1", "01", "not-a-number", "9007199254740992"):
            with self.subTest(invalid_floor=floor):
                result = subprocess.run([PWSH, "-NoProfile", "-NonInteractive", "-Command", script],
                                        capture_output=True, text=True,
                                        env=self._assistant_probe_environment("true", floor))
                self.assertNotEqual(result.returncode, 0, result.stdout)
                self.assertNotIn('"tag":', result.stdout, "invalid metadata configuration reached ISCC")

    def test_the_gate_runs_after_attestation_and_before_publishing(self):
        order = [n for n, _ in steps(self.jobs["create_release"])]
        gate = order.index("Release verification gate")
        self.assertLess(order.index("Attest the signed manifests and verification files"), gate)
        self.assertLess(gate, order.index("Publish the release"))
        for between in order[gate + 1:order.index("Publish the release")]:
            self.assertNotIn("upload", between.lower(), "nothing may be uploaded after the gate")
        body = dict(steps(self.jobs["create_release"]))["Release verification gate"]
        self.assertNotIn("continue-on-error", body.split("run:", 1)[0])
        self.assertNotIn("${{", body.split("run:", 1)[1])

    def test_draft_only_runs_gate_without_publishing(self):
        publish = dict(steps(self.jobs["create_release"]))["Publish the release"]
        self.assertIn('if: "!inputs.draft_only && env.SIGNING_VALIDATION != \'true\'"', publish)
        published = dict(steps(self.jobs["create_release"]))["Verify the published release is exactly what the gate verified"]
        self.assertIn('if: "!inputs.draft_only && env.SIGNING_VALIDATION != \'true\'"', published)
        self.assertIn("is_latest: ${{ steps.publish.outputs.is_latest }}", self.jobs["create_release"])
        self.assertIn("fetch-depth: 2", self.jobs["create_release"])

    def test_there_is_no_transition_publish_exception_left(self):
        self.assertNotIn("allow_transition_publish", self.text)
        self.assertNotIn("SIGNING_ALLOW_TRANSITION_PUBLISH", self.text)
        root = WORKFLOW.parents[2]
        for relative in ("tool/release/latest_release_policy.py", "tool/signing/release/cli.py", "tool/signing/release/gate.py"):
            body = (root / relative).read_text(encoding="utf-8")
            self.assertNotIn("allow_transition_publish", body, relative)
            self.assertNotIn("ALLOW_TRANSITION", body.upper(), relative)

    def test_publishing_is_one_step_that_neither_a_draft_only_nor_a_validation_run_reaches(self):
        publishers = [n for n, body in steps(self.jobs["create_release"]) if "latest_release_policy.py --publish" in body]
        self.assertEqual(publishers, ["Publish the release"])
        for job_name, job in self.jobs.items():
            if job_name != "create_release":
                for name, body in steps(job):
                    self.assertNotRegex(body, r"(?<![\w-])--publish(?![\w-])", f"{job_name}: {name}")
        publish = dict(steps(self.jobs["create_release"]))["Publish the release"]
        self.assertIn("!inputs.draft_only", publish.split("run:", 1)[0])
        self.assertIn("env.SIGNING_VALIDATION != 'true'", publish.split("run:", 1)[0])
        # the gate's mode comes from policy.json (or is `enforce` in a validation run): no input or variable can lower it
        gate = dict(steps(self.jobs["create_release"]))["Release verification gate"]
        self.assertNotIn("--mode report", gate)
        self.assertNotRegex(self.text.split("jobs:", 1)[0], r"\n      (mode|gate_mode|enforcement)\w*:")

    def test_the_full_distribution_declaration_covers_production_and_a_declared_validation_only(self):
        header = self.text.split("\non:", 1)[0]
        expression = re.search(r"FULL_DISTRIBUTION: \$\{\{(.*?)\}\}\n", header, re.S).group(1)
        for needle in ("github.repository == 'Otzaria/otzaria'", "inputs.create_release", "inputs.signing_validation != true", "inputs.build_windows",
                       "inputs.build_linux", "inputs.build_android", "inputs.build_macos",
                       "inputs.signing_validation == true && inputs.validation_full_distribution == true"):
            self.assertIn(needle, expression)
        self.assertNotIn("inputs.build_windows_arm64", expression, "ARM64 being off must not turn a Production run into a partial one")
        declared = self.text.split("      validation_full_distribution:", 1)[1].split("\n\n", 1)[0]
        self.assertIn("type: boolean", declared)
        self.assertIn("default: false", declared)

    def test_arm64_policy_is_given_to_the_preflight_and_to_the_gate(self):
        preflight = dict(steps(self.jobs["signing_preflight"]))["Check the signing policy for this run"]
        gate = dict(steps(self.jobs["create_release"]))["Release verification gate"]
        for body in (preflight, gate):
            self.assertIn("ARM64_REQUESTED: ${{ github.event_name != 'workflow_dispatch' || inputs.build_windows_arm64 }}", body)
            self.assertIn('--windows-arm64-requested "$ARM64_REQUESTED" --full-distribution "$FULL_DISTRIBUTION"', body)
        self.assertIn('--windows-arm64-result "$ARM64_RESULT"', gate)

    def test_every_native_signer_of_a_validation_run_reaches_the_gate_from_the_job_that_made_it(self):
        gate = dict(steps(self.jobs["create_release"]))["Release verification gate"]
        env = gate.split("run:", 1)[0]
        wanted = {
            "SIGNING_TEST_FINGERPRINTS_ANDROID": ("needs.build_android.outputs.validation_android_fingerprint",),
            "SIGNING_TEST_FINGERPRINTS_WINDOWS": tuple(f"needs.{j}.outputs.validation_windows_fingerprint"
                                                       for j in ("build_windows", "build_windows_arm64", "build_windows_installer")),
            "SIGNING_TEST_FINGERPRINTS_MACOS": ("needs.build_macos.outputs.validation_macos_fingerprint",),
            "SIGNING_TEST_FINGERPRINTS_LINUX_RPM": ("needs.build_linux.outputs.validation_rpm_fingerprint_x86_64",
                                                    "needs.build_linux.outputs.validation_rpm_fingerprint_aarch64"),
        }
        for name, sources in wanted.items():
            line = re.search(rf"^\s+{name}: (.*)$", env, re.M)
            self.assertIsNotNone(line, name)
            for source in sources:
                self.assertIn(source, line.group(1), name)
        for source in ("validation_macos_fingerprint: ${{ steps.validation_macos_key.outputs.fingerprint }}",):
            self.assertIn(source, self.jobs["build_macos"])
        for arch in ("x86_64", "aarch64"):
            self.assertIn(f"validation_rpm_fingerprint_{arch}: ${{{{ matrix.arch == '{arch}' && steps.validation_rpm_key.outputs.fingerprint || '' }}}}",
                          self.jobs["build_linux"])
        macos_key = dict(steps(self.jobs["build_macos"]))["Throw-away test signing key (macos)"]
        rpm_key = dict(steps(self.jobs["build_linux"]))["Throw-away test signing key (linux-rpm)"]
        self.assertIn("id: validation_macos_key", macos_key)
        self.assertIn("id: validation_rpm_key", rpm_key)
        action = (WORKFLOW.parents[1] / "actions" / "validation-test-keys" / "action.yml").read_text(encoding="utf-8")
        for source in ("steps.macos.outputs.fingerprint", "steps.pgp.outputs.fingerprint"):
            self.assertIn(source, action)

    def test_no_test_key_is_in_the_production_keyring(self):
        import json

        keyring = json.loads((WORKFLOW.parents[2] / "tool" / "signing" / "keys" / "keyring.json").read_text(encoding="utf-8"))
        self.assertEqual({k["environment"] for k in keyring["keys"]}, {"production"})
        self.assertEqual(self.text.count("SIGNING_TEST_FINGERPRINTS_MACOS"), 1, "only the gate step takes the macOS test signer from outside the job")

    ENVIRONMENT_JOBS = ("signing_preflight", "build_windows", "build_windows_arm64", "build_windows_installer",
                        "build_macos", "build_linux", "create_release")

    def test_environment_opt_in_covers_secret_checks_and_signing(self):
        route = None
        for name in self.ENVIRONMENT_JOBS:
            with self.subTest(job=name):
                header = self.jobs[name].split("    steps:", 1)[0]
                self.assertIn("vars.SIGNING_USE_PRODUCTION_ENVIRONMENT == 'true'", header)
                self.assertIn("github.repository == 'Otzaria/otzaria'", header)
                self.assertIn("inputs.signing_validation != true", header)
                self.assertIn("'production-signing' || ''", header)
                # one expression, spelled the same in every job (the Linux job adds its RPM-only prefix)
                expression = re.search(r"environment: >-\n\s+\$\{\{(.*?)\}\}", header, re.S).group(1)
                expression = re.sub(r"\s+", " ", expression).replace("matrix.target == 'rpm' && ", "").strip()
                route = route or expression
                self.assertEqual(expression, route, name)

    def test_only_the_jobs_that_hold_secrets_use_the_environment(self):
        """The version PR uses the repository token; only signing jobs need the protected environment."""
        with_environment = {n for n, b in self.jobs.items() if re.search(r"^    environment:", b, re.M)}
        self.assertEqual(with_environment, set(self.ENVIRONMENT_JOBS))
        self.assertNotIn("secrets.", self.jobs["bump_version"])
        self.assertNotIn("secrets.", self.jobs["prepare_release"])
        self.assertIn("needs.signing_preflight.outputs.sign_release", self.jobs["prepare_release"])
        for name in with_environment - {"create_release"}:
            self.assertNotIn("id-token", self.jobs["signing_preflight"])

    def test_release_signing_happens_after_the_manifest_and_before_publishing(self):
        order = [n for n, _ in steps(self.jobs["create_release"])]
        sign = order.index("Sign the release manifests and publish the verification files")
        self.assertLess(order.index("Upload the release manifest"), sign)
        self.assertLess(sign, order.index("Attest the signed manifests and verification files"))
        self.assertLess(sign, order.index("Publish the release"))
        body = dict(steps(self.jobs["create_release"]))["Sign the release manifests and publish the verification files"]
        # SHA256SUMS is built after the other signature files are uploaded, so it covers them
        self.assertIn("tool/signing/release/sign_and_upload.sh", body)
        self.assertNotIn("continue-on-error", body.split("run:", 1)[0])
        # the script is the one the real end-to-end validation workflow runs: SHA256SUMS is built after the
        # other signature files are uploaded, so it covers them
        script = (WORKFLOW.parents[2] / "tool" / "signing" / "release" / "sign_and_upload.sh").read_text(encoding="utf-8")
        self.assertLess(script.index("--only manifest"), script.index("--only sums"))
        self.assertLess(script.index("signing-record-1"), script.index("--only sums"))
        self.assertIn("check-draft", script)
        e2e = (WORKFLOW.parent / "signing_e2e_validation.yml").read_text(encoding="utf-8")
        self.assertIn("tool/signing/release/sign_and_upload.sh", e2e)


if __name__ == "__main__":
    unittest.main()
