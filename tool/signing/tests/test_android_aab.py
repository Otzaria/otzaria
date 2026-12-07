"""Google Play upload bundle (AAB): signature verification, and the keyring's artifact kinds.

The real-tool tests build a tiny AAB-shaped zip, sign it with a throw-away TEST keystore using the
JDK's own keytool and jarsigner, and run the verifier against the result (skipped without a JDK).
The runner-based tests cover every refusal branch without any tool."""
import hashlib
import os
import shutil
import subprocess
import tempfile
import unittest
import zipfile
from datetime import date
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

from signing import cli
from signing.android import aab_verify as aab
from signing.android.artifacts import (
    DEFAULT_ARTIFACTS,
    authorized_android,
    entry_artifacts,
    keyring_for_artifact,
)
from signing.common.keyring import load_keyring, validate_keyring
from signing.common.provider import SigningError

TODAY = date(2026, 11, 29)
PRODUCTION = "3F8F3260622BCC744645700AD9A0E802BD0AB222E865D51310B82347D23774F3"


def jdk_tool(name):
    home = os.environ.get("JAVA_HOME")
    for candidate in ([os.path.join(home, "bin", name), os.path.join(home, "bin", name + ".exe")] if home else []):
        if os.path.exists(candidate):
            return candidate
    return shutil.which(name)


KEYTOOL, JARSIGNER = jdk_tool("keytool"), jdk_tool("jarsigner")
HAVE_JDK = bool(KEYTOOL and JARSIGNER)


def run(command):
    result = subprocess.run(command, capture_output=True, text=True)
    if result.returncode != 0:
        raise AssertionError(f"{command[0]} failed: {result.stdout}{result.stderr}")
    return result


def sha256(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest().upper()


@unittest.skipUnless(HAVE_JDK, "needs a JDK (keytool and jarsigner)")
class RealAabTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.dir = Path(cls.tmp.name)
        cls.fingerprint = {}
        for alias in ("upload", "other"):
            run([KEYTOOL, "-genkeypair", "-keystore", str(cls.dir / "ks.jks"), "-storepass", "testpass1",
                 "-keypass", "testpass1", "-alias", alias, "-keyalg", "RSA", "-keysize", "2048",
                 "-validity", "3650", "-dname", f"CN=TEST {alias}, O=Otzaria TEST"])
            out = run([KEYTOOL, "-exportcert", "-keystore", str(cls.dir / "ks.jks"), "-storepass", "testpass1",
                       "-alias", alias, "-file", str(cls.dir / f"{alias}.cer")])
            cls.fingerprint[alias] = sha256(cls.dir / f"{alias}.cer")

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def make(self, name="app.aab", aliases=("upload",), extra=None):
        path = self.dir / name
        with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as z:
            z.writestr("BundleConfig.pb", b"\x0a\x02\x08\x01")
            z.writestr("base/manifest/AndroidManifest.xml", b"<manifest/>")
            z.writestr("base/dex/classes.dex", b"dex\n035" + bytes(range(200)))
            for entry, data in (extra or {}).items():
                z.writestr(entry, data)
        for alias in aliases:
            run([JARSIGNER, "-keystore", str(self.dir / "ks.jks"), "-storepass", "testpass1",
                 "-keypass", "testpass1", "-digestalg", "SHA-256", "-sigalg", "SHA256withRSA", str(path), alias])
        return path

    def verify(self, path, accepted):
        return aab.verify_aab(path, set(accepted), JARSIGNER, KEYTOOL)

    def test_signed_bundle_is_accepted_and_the_python_reader_agrees_with_keytool(self):
        path = self.make()
        self.assertEqual(self.verify(path, [self.fingerprint["upload"]]), self.fingerprint["upload"])
        self.assertEqual(aab.read_signers(path), [self.fingerprint["upload"]])
        self.assertEqual(aab.keytool_fingerprints(path, KEYTOOL), [self.fingerprint["upload"]])

    def test_a_key_the_keyring_does_not_authorize_is_refused(self):
        path = self.make()
        with self.assertRaisesRegex(SigningError, "unauthorized key"):
            self.verify(path, [self.fingerprint["other"]])

    def test_no_authorized_key_at_all_is_refused(self):
        with self.assertRaisesRegex(SigningError, "no authorized"):
            self.verify(self.make(), [])

    def test_one_changed_byte_in_any_entry_fails(self):
        path = self.make()
        tampered = self.dir / "tampered.aab"
        with zipfile.ZipFile(path) as src, zipfile.ZipFile(tampered, "w", zipfile.ZIP_DEFLATED) as dst:
            for info in src.infolist():
                data = src.read(info.filename)
                if info.filename == "base/dex/classes.dex":
                    data = data[:-1] + b"\xff"
                dst.writestr(info, data)
        with self.assertRaisesRegex(SigningError, "jarsigner rejected"):
            self.verify(tampered, [self.fingerprint["upload"]])

    def test_an_entry_added_after_signing_is_refused(self):
        path = self.make()
        with zipfile.ZipFile(path, "a") as z:
            z.writestr("base/assets/injected.bin", b"evil")
        with self.assertRaises(SigningError) as raised:
            self.verify(path, [self.fingerprint["upload"]])
        self.assertRegex(str(raised.exception), "unsigned entries|not covered")

    def test_unsigned_bundle_is_refused(self):
        path = self.dir / "unsigned.aab"
        with zipfile.ZipFile(path, "w") as z:
            z.writestr("BundleConfig.pb", b"x")
        with self.assertRaises(SigningError):
            self.verify(path, [self.fingerprint["upload"]])

    def test_two_signers_are_refused_even_when_one_is_authorized(self):
        path = self.make("two.aab", aliases=("upload", "other"))
        with self.assertRaisesRegex(SigningError, "exactly one signer"):
            self.verify(path, [self.fingerprint["upload"], self.fingerprint["other"]])

    def test_signature_files_without_their_pair_are_refused(self):
        path = self.make("nosf.aab")
        stripped = self.dir / "nosf2.aab"
        with zipfile.ZipFile(path) as src, zipfile.ZipFile(stripped, "w") as dst:
            for info in src.infolist():
                if not info.filename.endswith(".SF"):
                    dst.writestr(info, src.read(info.filename))
        with self.assertRaises(SigningError):
            aab.read_signers(stripped)

    def test_cli_in_a_test_environment_accepts_the_test_key_and_in_production_refuses_it(self):
        path = self.make("cli.aab")
        base = {"JARSIGNER": JARSIGNER, "KEYTOOL": KEYTOOL}
        env = {**os.environ, **base, "SIGNING_ENVIRONMENT": "test",
               "SIGNING_TEST_FINGERPRINTS_ANDROID_AAB": self.fingerprint["upload"]}
        with mock.patch.dict(os.environ, env, clear=True):
            self.assertEqual(cli.main(["verify-android-aab", "--aab", str(path)]), 0)
        env = {**os.environ, **base, "SIGNING_TEST_FINGERPRINTS_ANDROID_AAB": self.fingerprint["upload"]}
        with mock.patch.dict(os.environ, env, clear=True):
            self.assertEqual(cli.main(["verify-android-aab", "--aab", str(path)]), 1)

    def test_the_apk_test_variable_authorizes_an_aab_too_because_both_share_one_gradle_key(self):
        path = self.make("shared.aab")
        env = {"JARSIGNER": JARSIGNER, "KEYTOOL": KEYTOOL, "SIGNING_ENVIRONMENT": "test",
               "SIGNING_TEST_FINGERPRINTS_ANDROID": self.fingerprint["upload"]}
        with mock.patch.dict(os.environ, env, clear=True):
            self.assertEqual(cli.main(["verify-android-aab", "--aab", str(path)]), 0)

    def test_pkcs7_reader_returns_the_leaf_certificate_of_a_real_block(self):
        path = self.make("block.aab")
        with zipfile.ZipFile(path) as z:
            blocks = [n for n in z.namelist() if n.endswith(".RSA")]
            certs = aab.signer_certificates_from_pkcs7(z.read(blocks[0]))
        self.assertEqual([hashlib.sha256(c).hexdigest().upper() for c in certs], [self.fingerprint["upload"]])


def completed(code=0, out="", err=""):
    return subprocess.CompletedProcess([], code, out, err)


class AabRunnerTest(unittest.TestCase):
    """Refusal branches with canned tool output (no JDK needed)."""

    def test_jarsigner_failure(self):
        with self.assertRaisesRegex(SigningError, "jarsigner rejected"):
            aab.check_jarsigner(Path("a.aab"), "jarsigner", lambda c: completed(1, "", "SHA-256 digest error"))

    def test_unsigned_jar(self):
        with self.assertRaisesRegex(SigningError, "unsigned"):
            aab.check_jarsigner(Path("a.aab"), "jarsigner", lambda c: completed(0, "jar is unsigned."))

    def test_unsigned_entries_warning(self):
        text = "jar verified.\n\nWarning:\nThis jar contains unsigned entries which have not been integrity-checked."
        with self.assertRaisesRegex(SigningError, "unsigned entries"):
            aab.check_jarsigner(Path("a.aab"), "jarsigner", lambda c: completed(0, text))

    def test_missing_verified_line(self):
        with self.assertRaisesRegex(SigningError, "did not report"):
            aab.check_jarsigner(Path("a.aab"), "jarsigner", lambda c: completed(0, "something else"))

    def test_clean_output_passes(self):
        aab.check_jarsigner(Path("a.aab"), "jarsigner", lambda c: completed(0, "jar verified.\n"))

    def test_keytool_parsing_of_a_modern_printcert(self):
        digest = ":".join(["AB"] * 32)
        text = f"Signer #1:\nCertificate fingerprints:\n\t SHA1: {':'.join(['11'] * 20)}\n\t SHA256: {digest}\n"
        self.assertEqual(aab.keytool_fingerprints(Path("a.aab"), "keytool", lambda c: completed(0, text)), ["AB" * 32])

    def test_keytool_failure_and_empty_output(self):
        with self.assertRaises(SigningError):
            aab.keytool_fingerprints(Path("a.aab"), "keytool", lambda c: completed(1, "", "boom"))
        with self.assertRaises(SigningError):
            aab.keytool_fingerprints(Path("a.aab"), "keytool", lambda c: completed(0, "no fingerprints"))

    def test_bundletool_validate_failure(self):
        with self.assertRaisesRegex(SigningError, "bundletool validate"):
            aab.check_bundletool(Path("a.aab"), "bt.jar", runner=lambda c: completed(1, "", "invalid bundle"))

    def test_verify_calls_bundletool_only_when_given(self):
        calls = []

        def runner(command):
            calls.append(command[0])
            return completed(0, "jar verified.\n" if "jarsigner" in command[0] else "")

        with mock.patch.object(aab, "read_signers", return_value=["AA"]), \
                mock.patch.object(aab, "keytool_fingerprints", return_value=["AA"]):
            aab.verify_aab(Path("a.aab"), {"AA"}, "jarsigner", "keytool", None, "java", runner)
            self.assertEqual(calls, ["jarsigner"])
            aab.verify_aab(Path("a.aab"), {"AA"}, "jarsigner", "keytool", "bt.jar", "java", runner)
            self.assertEqual(calls, ["jarsigner", "jarsigner", "java"])

    def test_keytool_and_signature_block_disagreement_is_refused(self):
        with mock.patch.object(aab, "check_jarsigner"), mock.patch.object(aab, "read_signers", return_value=["AA"]), \
                mock.patch.object(aab, "keytool_fingerprints", return_value=["BB"]):
            with self.assertRaisesRegex(SigningError, "disagree"):
                aab.verify_aab(Path("a.aab"), {"AA"})

    def test_not_a_zip(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "x.aab"
            path.write_bytes(b"not a zip" * 20)
            with self.assertRaisesRegex(SigningError, "not a readable"):
                aab.read_signers(path)

    def test_der_reader_rejects_garbage(self):
        for blob in (b"", b"\x30", b"\x30\x80\x00\x00", b"\x30\x05\x01", b"\x31\x00"):
            with self.assertRaises(SigningError, msg=blob):
                aab.signer_certificates_from_pkcs7(blob)


class ArtifactKindsTest(unittest.TestCase):
    def setUp(self):
        self.keyring = load_keyring()

    def key(self, ident, fingerprint, **extra):
        return {"id": ident, "purpose": "android", "fingerprint": fingerprint, "notAfter": "2053-01-01",
                "status": "active", "environment": "production", **extra}

    def test_the_existing_production_entry_is_untouched_and_means_apk_and_aab_upload(self):
        entry = [k for k in self.keyring["keys"] if k["id"] == "android-release-2026"][0]
        self.assertNotIn("artifacts", entry)
        self.assertEqual(entry_artifacts(entry), DEFAULT_ARTIFACTS)
        self.assertEqual(entry["fingerprint"], PRODUCTION)
        for artifact in ("apk", "aab-upload"):
            self.assertEqual(authorized_android(artifact, TODAY, {}), {PRODUCTION})
        self.assertEqual(authorized_android("play-app-signing", TODAY, {}), set())

    def test_a_play_app_signing_entry_is_never_accepted_for_an_apk_or_an_upload(self):
        play = "AB" * 32
        ring = {**self.keyring, "keys": self.keyring["keys"] + [self.key("play", play, artifacts=["play-app-signing"])]}
        validate_keyring(ring)  # the optional field must not break the coordinator's validator
        self.assertEqual(authorized_android("play-app-signing", TODAY, {}, ring), {play})
        self.assertEqual(authorized_android("apk", TODAY, {}, ring), {PRODUCTION})
        self.assertEqual(authorized_android("aab-upload", TODAY, {}, ring), {PRODUCTION})

    def test_an_upload_only_entry_is_not_an_apk_key(self):
        up = "CD" * 32
        ring = {**self.keyring, "keys": [self.key("up", up, artifacts=["aab-upload"])]}
        self.assertEqual(authorized_android("aab-upload", TODAY, {}, ring), {up})
        self.assertEqual(authorized_android("apk", TODAY, {}, ring), set())

    def test_bad_artifacts_values_are_errors(self):
        for bad in ("apk", [], ["apk", "nope"], [1]):
            with self.assertRaises(SigningError, msg=bad):
                entry_artifacts({"id": "x", "artifacts": bad})
        with self.assertRaises(SigningError):
            keyring_for_artifact(self.keyring, "exe")

    def test_test_fingerprints_work_only_in_the_test_environment(self):
        env = {"SIGNING_TEST_FINGERPRINTS_ANDROID_AAB": "ab:cd"}
        self.assertEqual(authorized_android("aab-upload", TODAY, env), {PRODUCTION})
        self.assertEqual(authorized_android("aab-upload", TODAY, {**env, "SIGNING_ENVIRONMENT": "test"}), {"ABCD"})
        # the AAB-only variable does not authorize a GitHub APK
        self.assertEqual(authorized_android("apk", TODAY, {**env, "SIGNING_ENVIRONMENT": "test"}), set())

    def test_apk_validation_accepts_only_test_entries_and_ephemeral_signer(self):
        registered_test = "AB" * 32
        ephemeral_test = "CD" * 32
        ring = {**self.keyring, "keys": [
            *self.keyring["keys"], self.key("test", registered_test, environment="test"),
        ]}
        env = {"SIGNING_ENVIRONMENT": "test", "SIGNING_TEST_FINGERPRINTS_ANDROID": ephemeral_test}
        self.assertEqual(authorized_android("apk", TODAY, env, ring), {registered_test, ephemeral_test})
        self.assertEqual(authorized_android("apk", TODAY, {}, ring), {PRODUCTION})

    def test_cli_authorized_artifact_argument_is_backwards_compatible(self):
        self.assertEqual(cli.authorized("android", TODAY, {}), {PRODUCTION})
        self.assertEqual(cli.authorized("android", TODAY, {}, artifact="aab-upload"), {PRODUCTION})
        with self.assertRaises(SigningError):
            cli.authorized("windows", TODAY, {}, artifact="apk")


if __name__ == "__main__":
    unittest.main()
