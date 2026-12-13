"""The Apple Developer ID path and the ad-hoc provider, with FAKES only.

    The Developer ID path is IMPLEMENTED, NOT EXERCISED against Apple (no Apple Developer account).
    No test here calls Apple or uses a real secret: the providers get a fake command runner, and
    notarize.sh runs against fake `xcrun` / `plutil` / `spctl` tools placed first on PATH.
"""
import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from signing.common.policy import load_policy
from signing.common.provider import SigningError, create_provider, registered_providers
from signing.providers import ad_hoc, apple_developer_id  # noqa: F401  (register the providers)
from signing.providers.ad_hoc import AdHocProvider
from signing.tests.shell import usable_bash
from signing.providers.apple_developer_id import AppleDeveloperIdProvider

MACOS = Path(__file__).resolve().parents[1] / "macos"
FINGERPRINT = "AB" * 32
CONFIG = {
    "identity": "Developer ID Application: Otzaria Project (ABCDE12345)",
    "teamId": "ABCDE12345",
    "authorizedFingerprints": [FINGERPRINT],
}
SECRETS = {
    "MACOS_SIGNING_P12_BASE64": "P12-SECRET-VALUE",
    "MACOS_SIGNING_P12_PASSWORD": "P12-PASSWORD-VALUE",
    "APPLE_API_KEY_P8_BASE64": "UDgtU0VDUkVULVZBTFVF",  # base64("P8-SECRET-VALUE")
    "APPLE_API_KEY_ID": "KEYID-VALUE",
    "APPLE_API_ISSUER_ID": "ISSUER-VALUE",
}


class Recorder:
    def __init__(self, code=0, stdout="", stderr=""):
        self.calls = []
        self.code, self.stdout, self.stderr = code, stdout, stderr

    def __call__(self, command, env=None):
        self.calls.append((list(command), dict(env or {})))
        return subprocess.CompletedProcess(command, self.code, self.stdout, self.stderr)


def developer_id(environ=None, config=None, runner=None):
    return AppleDeveloperIdProvider(
        config if config is not None else CONFIG,
        runner=runner or Recorder(),
        environ=SECRETS if environ is None else environ,
    )


class DeveloperIdConfigurationTest(unittest.TestCase):
    def test_a_complete_configuration_validates(self):
        developer_id().validate_configuration()
        developer_id({**SECRETS, "APPLE_API_KEY_P8_BASE64": "", "APPLE_API_KEY_ID": "", "APPLE_API_ISSUER_ID": "",
                      "APPLE_ID": "a@example.org", "APPLE_APP_SPECIFIC_PASSWORD": "x", "APPLE_TEAM_ID": "ABCDE12345"}).validate_configuration()

    def test_every_missing_secret_is_named_and_never_falls_back(self):
        for missing in ("MACOS_SIGNING_P12_BASE64", "MACOS_SIGNING_P12_PASSWORD"):
            env = {k: v for k, v in SECRETS.items() if k != missing}
            runner = Recorder()
            provider = developer_id(env, runner=runner)
            for operation in (provider.validate_configuration, provider.initialize, lambda: provider.sign(Path("X.app")),
                              lambda: provider.verify(Path("X.app")), lambda: provider.notarize(Path("X.dmg"))):
                with self.assertRaises(SigningError) as raised:
                    operation()
                self.assertIn(missing, str(raised.exception))
                self.assertIn("Refusing to fall back to a self-signed or ad-hoc signature", str(raised.exception))
            self.assertEqual(runner.calls, [], "nothing may run when the configuration is incomplete")

    def test_missing_notary_credentials_are_named(self):
        env = {k: v for k, v in SECRETS.items() if not k.startswith("APPLE_")}
        with self.assertRaisesRegex(SigningError, "APPLE_API_KEY_P8_BASE64.*APPLE_APP_SPECIFIC_PASSWORD"):
            developer_id(env).validate_configuration()

    def test_a_partial_api_key_is_not_enough(self):
        env = {**SECRETS, "APPLE_API_ISSUER_ID": ""}
        with self.assertRaisesRegex(SigningError, "notary credentials"):
            developer_id(env).validate_configuration()

    def test_identity_team_and_fingerprint_are_required(self):
        for field, text in (("identity", "macos.identity"), ("teamId", "macos.teamId"), ("authorizedFingerprints", "macos.authorizedFingerprints")):
            config = {k: v for k, v in CONFIG.items() if k != field}
            with self.assertRaisesRegex(SigningError, text):
                developer_id(config=config).validate_configuration()
        with self.assertRaisesRegex(SigningError, "macos.identity"):
            developer_id(config={**CONFIG, "identity": "otzaria.org"}).validate_configuration()  # a self-signed name is not a Developer ID

    def test_error_messages_never_contain_secret_values(self):
        env = {k: v for k, v in SECRETS.items() if k != "MACOS_SIGNING_P12_BASE64"}
        with self.assertRaises(SigningError) as raised:
            developer_id(env).validate_configuration()
        for value in SECRETS.values():
            self.assertNotIn(value, str(raised.exception))

    def test_the_provider_is_registered_and_known_to_the_policy(self):
        self.assertIn("apple_developer_id", registered_providers())
        self.assertIn("apple_developer_id", registered_providers("macos"))
        self.assertIsInstance(create_provider("apple_developer_id", CONFIG), AppleDeveloperIdProvider)


class DeveloperIdCommandsTest(unittest.TestCase):
    def test_sign_runs_sign_app_with_the_hardened_runtime(self):
        runner = Recorder()
        developer_id(runner=runner).sign(Path("dist/Otzaria.app"))
        (command, env), = runner.calls
        self.assertEqual(command[0], "bash")
        self.assertTrue(command[1].endswith("sign_app.sh"))
        self.assertEqual(command[2], "dist/Otzaria.app".replace("/", os.sep))
        self.assertEqual(command[3], CONFIG["identity"])
        self.assertTrue(command[4].endswith("Release.entitlements"))
        self.assertEqual(env["MACOS_HARDENED_RUNTIME"], "1")

    def test_verify_checks_signature_gatekeeper_and_the_stapled_ticket(self):
        runner = Recorder()
        identity = developer_id(runner=runner).verify(Path("dist/Otzaria.app"))
        self.assertEqual(identity.fingerprint, FINGERPRINT)
        verify, spctl, stapler = (c for c, _ in runner.calls)
        self.assertTrue(verify[1].endswith("verify_app.sh"))
        self.assertEqual(verify[-1], FINGERPRINT)
        self.assertEqual(runner.calls[0][1]["VERIFY_HARDENED_RUNTIME"], "1")
        self.assertEqual(spctl[:4], ["spctl", "--assess", "--type", "execute"])
        self.assertEqual(stapler[:3], ["xcrun", "stapler", "validate"])

    def test_notarize_runs_the_script(self):
        runner = Recorder()
        developer_id(runner=runner).notarize(Path("otzaria-macos.zip"), Path("Otzaria.app"))
        (command, _), = runner.calls
        self.assertTrue(command[1].endswith("notarize.sh"))
        self.assertEqual(command[2:], ["otzaria-macos.zip", "Otzaria.app"])

    def test_no_secret_value_appears_in_any_command_line(self):
        runner = Recorder()
        provider = developer_id(runner=runner)
        provider.initialize()
        provider.sign(Path("X.app"))
        provider.verify(Path("X.app"))
        provider.notarize(Path("X.dmg"))
        provider.cleanup()
        for command, _ in runner.calls:
            for value in SECRETS.values():
                self.assertNotIn(value, " ".join(command))

    def test_a_failing_command_is_an_error_not_a_silent_downgrade(self):
        provider = developer_id(runner=Recorder(code=1, stderr="rejected"))
        with self.assertRaisesRegex(SigningError, "signing X.app failed"):
            provider.sign(Path("X.app"))

    def test_cleanup_is_safe_twice(self):
        runner = Recorder()
        provider = developer_id(runner=runner)
        provider.cleanup()
        provider.cleanup()
        self.assertEqual(len(runner.calls), 2)


class AdHocProviderTest(unittest.TestCase):
    def test_signs_and_verifies_with_the_dash_identity_and_no_fingerprint(self):
        runner = Recorder()
        provider = AdHocProvider({}, runner=lambda command, env=None: runner(command))
        provider.sign(Path("X.app"))
        identity = provider.verify(Path("X.app"))
        sign, verify = (c for c, _ in runner.calls)
        self.assertEqual(sign[3], "-")
        self.assertEqual(len(verify), 3, "no fingerprint is passed: only the ad-hoc fallback is accepted")
        self.assertEqual(identity.fingerprint, "")
        self.assertIn("integrity only", identity.name)

    def test_refuses_a_real_identity(self):
        with self.assertRaisesRegex(SigningError, "self_signed or apple_developer_id"):
            AdHocProvider({"identity": "otzaria.org"}).validate_configuration()

    def test_registered_and_known_to_the_policy(self):
        self.assertIn("ad_hoc", registered_providers())
        self.assertIn("ad_hoc", registered_providers("macos"))

    def test_failures_are_reported(self):
        provider = AdHocProvider({}, runner=lambda command: subprocess.CompletedProcess(command, 1, "", "bad"))
        with self.assertRaisesRegex(SigningError, "does not verify"):
            provider.verify(Path("X.app"))


class PolicyChoiceTest(unittest.TestCase):
    def test_the_policy_can_select_each_macos_provider_by_configuration(self):
        import copy
        from signing.common.policy import validate_policy

        for provider, identity in (("self_signed", "otzaria.org"), ("ad_hoc", "-"), ("apple_developer_id", "Developer ID Application: x (T)")):
            policy = copy.deepcopy(load_policy())
            policy["signing"]["macos"] = {"provider": provider, "identity": identity}
            validate_policy(policy)  # raises on an unknown provider


class CliProviderCommandTest(unittest.TestCase):
    """`cli.py provider`, which build_macos reads to decide how to sign."""

    def run_cli(self, *argv):
        import contextlib
        import io
        from signing import cli

        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = cli.main(list(argv))
        return code, out.getvalue().strip(), err.getvalue()

    def test_prints_the_configured_provider(self):
        code, out, _ = self.run_cli("provider", "--purpose", "macos")
        self.assertEqual(code, 0)
        self.assertEqual(out, load_policy()["signing"]["macos"]["provider"])

    def test_a_provider_without_an_implementation_is_refused_when_asked(self):
        from unittest import mock

        policy = load_policy()
        policy["signing"]["macos"] = {"provider": "trusted_cloud", "identity": "x"}
        with mock.patch("signing.cli.load_policy", return_value=policy):
            code, out, err = self.run_cli("provider", "--purpose", "macos", "--require-registered")
        self.assertEqual(code, 1)
        self.assertIn("has no implementation", err)

    def test_the_registered_macos_providers_are_accepted(self):
        from unittest import mock

        for provider in ("ad_hoc", "apple_developer_id", "self_signed"):
            policy = load_policy()
            policy["signing"]["macos"] = {"provider": provider, "identity": "x"}
            with mock.patch("signing.cli.load_policy", return_value=policy):
                code, out, _ = self.run_cli("provider", "--purpose", "macos", "--require-registered")
            self.assertEqual((code, out), (0, provider))


def _write_tool(directory: Path, name: str, body: str) -> None:
    path = directory / name
    path.write_text("#!/bin/sh\n" + body, encoding="utf-8", newline="\n")
    path.chmod(path.stat().st_mode | stat.S_IEXEC)


@unittest.skipIf(sys.platform == "win32" or shutil.which("bash") is None or shutil.which("python3") is None, "needs bash and python3")
class NotarizeScriptTest(unittest.TestCase):
    """notarize.sh against fake xcrun / plutil / spctl: the command sequence and the secret handling."""

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="notarize-test-"))
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.bin = self.tmp / "bin"
        self.bin.mkdir()
        self.log = self.tmp / "calls.log"
        status = "Accepted"
        _write_tool(self.bin, "xcrun", f'''echo "xcrun $*" >> "{self.log}"
if [ "$1 $2" = "notarytool submit" ]; then echo '{{"id":"sub-1","status":"__STATUS__"}}'; fi
exit 0
'''.replace("__STATUS__", status))
        _write_tool(self.bin, "spctl", f'echo "spctl $*" >> "{self.log}"\nexit 0\n')
        _write_tool(self.bin, "plutil", 'python3 -c "import json,sys; print(json.load(open(sys.argv[-1]))[sys.argv[2]])" "$@"\n')
        self.artifact = self.tmp / "otzaria-macos.dmg"
        self.artifact.write_bytes(b"dmg")
        self.app = self.tmp / "Otzaria.app"
        self.app.mkdir()

    def run_script(self, *args, env=None, status="Accepted"):
        if status != "Accepted":
            text = (self.bin / "xcrun").read_text(encoding="utf-8").replace('"status":"Accepted"', f'"status":"{status}"')
            (self.bin / "xcrun").write_text(text, encoding="utf-8", newline="\n")
        environment = {"PATH": f"{self.bin}{os.pathsep}{os.environ['PATH']}", "HOME": str(self.tmp), "TMPDIR": str(self.tmp)}
        environment.update(env or {})
        done = subprocess.run(["bash", str(MACOS / "notarize.sh"), *map(str, args)], capture_output=True, text=True,
                              encoding="utf-8", errors="replace", env=environment, timeout=60)
        calls = self.log.read_text(encoding="utf-8").splitlines() if self.log.exists() else []
        return done.returncode, done.stdout + done.stderr, calls

    API = {"APPLE_API_KEY_P8_BASE64": "UDgtU0VDUkVULVZBTFVF", "APPLE_API_KEY_ID": "KEYID-VALUE", "APPLE_API_ISSUER_ID": "ISSUER-VALUE"}
    APPLE_ID = {"APPLE_ID": "dev@example.org", "APPLE_APP_SPECIFIC_PASSWORD": "APP-PASSWORD-VALUE", "APPLE_TEAM_ID": "ABCDE12345"}

    def test_without_credentials_it_fails_and_calls_nothing(self):
        code, out, calls = self.run_script(self.artifact)
        self.assertEqual(code, 1, out)
        self.assertIn("credentials are incomplete", out)
        self.assertIn("APPLE_API_KEY_P8_BASE64", out)
        self.assertIn("APPLE_APP_SPECIFIC_PASSWORD", out)
        self.assertEqual(calls, [])

    def test_a_partial_api_key_fails(self):
        partial = {k: v for k, v in self.API.items() if k != "APPLE_API_ISSUER_ID"}
        code, out, calls = self.run_script(self.artifact, env=partial)
        self.assertEqual(code, 1, out)
        self.assertEqual(calls, [])

    def test_dry_run_prints_redacted_commands_and_calls_nothing(self):
        code, out, calls = self.run_script(self.artifact, env={**self.API, "NOTARIZE_DRY_RUN": "1"})
        self.assertEqual(code, 0, out)
        self.assertIn("notarytool submit", out)
        self.assertIn("--wait", out)
        self.assertIn("stapler staple", out)
        for value in self.API.values():
            self.assertNotIn(value, out)
        self.assertEqual(calls, [])

    def test_accepted_submission_is_stapled_validated_and_assessed(self):
        code, out, calls = self.run_script(self.artifact, env=self.API)
        self.assertEqual(code, 0, out)
        submit = [c for c in calls if c.startswith("xcrun notarytool submit")][0]
        self.assertIn("--wait", submit)
        self.assertIn("--key-id KEYID-VALUE", submit)
        self.assertIn("--issuer ISSUER-VALUE", submit)
        self.assertIn(str(self.artifact), submit)
        self.assertIn(f"xcrun stapler staple {self.artifact}", calls)
        self.assertIn(f"xcrun stapler validate {self.artifact}", calls)
        self.assertTrue(any(c.startswith("spctl --assess --type open") for c in calls), calls)
        for value in self.API.values():
            self.assertNotIn(value, out)
        # the decoded key file is deleted again
        key_path = submit.split("--key ")[1].split(" ")[0]
        self.assertFalse(Path(key_path).exists())

    def test_apple_id_credentials_are_used_without_being_printed(self):
        code, out, calls = self.run_script(self.artifact, env=self.APPLE_ID)
        self.assertEqual(code, 0, out)
        submit = [c for c in calls if c.startswith("xcrun notarytool submit")][0]
        self.assertIn("--apple-id dev@example.org", submit)
        self.assertIn("--team-id ABCDE12345", submit)
        self.assertNotIn("APP-PASSWORD-VALUE", out)

    def test_a_rejected_submission_fails_fetches_the_log_and_does_not_staple(self):
        code, out, calls = self.run_script(self.artifact, env=self.API, status="Invalid")
        self.assertEqual(code, 1, out)
        self.assertTrue(any(c.startswith("xcrun notarytool log sub-1") for c in calls), calls)
        self.assertFalse(any("stapler staple" in c for c in calls), calls)

    def test_a_zip_needs_the_app_to_staple(self):
        zipped = self.tmp / "otzaria-macos.zip"
        zipped.write_bytes(b"zip")
        code, out, _ = self.run_script(zipped, env=self.API)
        self.assertEqual(code, 1, out)
        self.assertIn("pass it as the second argument", out)
        code, out, calls = self.run_script(zipped, self.app, env=self.API)
        self.assertEqual(code, 0, out)
        self.assertIn(f"xcrun stapler staple {self.app}", calls)
        self.assertTrue(any(c.startswith("spctl --assess --type execute") for c in calls), calls)

    def test_other_file_types_are_refused(self):
        other = self.tmp / "notes.txt"
        other.write_text("x")
        code, out, _ = self.run_script(other, env=self.API)
        self.assertEqual(code, 1, out)
        self.assertIn("only a .zip, .dmg or .pkg", out)


class DeveloperIdScriptFlagsTest(unittest.TestCase):
    """The flags of sign_app.sh / verify_app.sh that are static text checks (no macOS needed)."""

    def test_the_hardened_runtime_is_behind_a_flag_and_refuses_ad_hoc(self):
        text = (MACOS / "sign_app.sh").read_text(encoding="utf-8")
        self.assertIn('MACOS_HARDENED_RUNTIME:-0}" = 1', text)
        self.assertIn("--options runtime", text)
        self.assertIn("--timestamp --options runtime", text)
        self.assertIn("--timestamp=none", text)  # the default path is unchanged
        self.assertIn("needs a real identity, not ad-hoc", text)


@unittest.skipIf(usable_bash() is None, "needs bash")
class VerifyEntitlementsBehaviourTest(unittest.TestCase):
    """verify_app.sh against a fake `codesign`: the signed entitlements must equal the source plist
    as a WHOLE (every key and every value), not only by key names."""

    SOURCE = (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
        '<plist version="1.0"><dict>'
        '<key>com.apple.security.app-sandbox</key><false/>'
        '<key>com.apple.security.network.client</key><true/>'
        '</dict></plist>\n'
    )

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="verify-ents-"))
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.bin = self.tmp / "bin"
        self.bin.mkdir()
        # python3 may be a Store stub on a developer's Windows machine: pin the interpreter running the tests
        _write_tool(self.bin, "python3", f'exec "{Path(sys.executable).as_posix()}" "$@"\n')
        # fake codesign: --verify passes, -dvv reports an ad-hoc signature, -d --entitlements prints $FAKE_ENTITLEMENTS
        _write_tool(self.bin, "codesign", (
            'case "$1" in\n'
            '  --verify) exit 0 ;;\n'
            '  -dvv) echo "Signature=adhoc" >&2; exit 0 ;;\n'
            '  -d) if [ "$2" = "--entitlements" ]; then cat "$FAKE_ENTITLEMENTS"; exit 0; fi; exit 1 ;;\n'
            'esac\nexit 1\n'))
        self.target = self.tmp / "Otzaria"
        self.target.write_bytes(b"not a bundle")
        self.source = self.tmp / "source.plist"
        self.source.write_text(self.SOURCE, encoding="utf-8")

    def verify(self, signed_plist: str):
        signed = self.tmp / "signed.plist"
        signed.write_text(signed_plist, encoding="utf-8")
        environment = {**os.environ, "PATH": f"{self.bin}{os.pathsep}{os.environ['PATH']}", "TMPDIR": str(self.tmp),
                       "FAKE_ENTITLEMENTS": str(signed), "VERIFY_ENTITLEMENTS_FILE": str(self.source)}
        done = subprocess.run([usable_bash(), str(MACOS / "verify_app.sh"), str(self.target)], capture_output=True, text=True,
                              encoding="utf-8", errors="replace", env=environment, timeout=60)
        return done.returncode, done.stdout + done.stderr

    def test_identical_entitlements_pass_even_when_serialised_differently(self):
        reordered = self.SOURCE.replace("<dict>", "<dict>\n  ").replace("</dict>", "\n</dict>")
        code, out = self.verify(reordered)
        self.assertEqual(code, 0, out)

    def test_a_changed_value_fails(self):
        code, out = self.verify(self.SOURCE.replace("<false/>", "<true/>"))
        self.assertEqual(code, 1, out)
        self.assertIn("entitlements of", out)

    def test_an_added_key_fails(self):
        code, out = self.verify(self.SOURCE.replace("</dict>", "<key>com.apple.security.cs.disable-library-validation</key><true/></dict>"))
        self.assertEqual(code, 1, out)

    def test_a_removed_key_fails(self):
        code, out = self.verify(self.SOURCE.replace("<key>com.apple.security.network.client</key><true/>", ""))
        self.assertEqual(code, 1, out)

    def test_entitlements_that_cannot_be_read_fail(self):
        code, out = self.verify("this is not a plist")
        self.assertNotEqual(code, 0, out)


if __name__ == "__main__":
    unittest.main()
