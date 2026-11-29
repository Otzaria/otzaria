import subprocess
import unittest
from pathlib import Path

from signing.common.provider import SigningError, create_provider
from signing.providers import existing_keystore  # noqa: F401  (registers the provider)
from signing.providers.existing_keystore import ExistingKeystoreProvider, parse_apksigner_output

OFFICIAL = "AA:BB:CC:DD:EE:FF:00:11:22:33:44:55:66:77:88:99:AA:BB:CC:DD:EE:FF:00:11:22:33:44:55:66:77:88:99"
OTHER = "11" * 32

GOOD_OUTPUT = f"""Verifies
Verified using v1 scheme (JAR signing): true
Verified using v2 scheme (APK Signature Scheme v2): true
Verified using v3 scheme (APK Signature Scheme v3): true
Number of signers: 1
Signer #1 certificate DN: CN=Otzaria, O=Otzaria Project
Signer #1 certificate SHA-256 digest: {OFFICIAL.replace(':', '').lower()}
Signer #1 certificate SHA-1 digest: 0000000000000000000000000000000000000000
"""

V1_ONLY = GOOD_OUTPUT.replace("v2 scheme (APK Signature Scheme v2): true", "v2 scheme (APK Signature Scheme v2): false").replace(
    "v3 scheme (APK Signature Scheme v3): true", "v3 scheme (APK Signature Scheme v3): false"
)


V3_FORMAT = GOOD_OUTPUT.replace("Signer #1 certificate", "Signer (minSdkVersion=24, maxSdkVersion=2147483647) certificate")


def runner(stdout="", stderr="", code=0):
    def run(command):
        return subprocess.CompletedProcess(command, code, stdout, stderr)

    return run


def provider(output=GOOD_OUTPUT, fingerprints=(OFFICIAL,), code=0, stderr=""):
    return ExistingKeystoreProvider(
        {"authorizedFingerprints": list(fingerprints)}, runner=runner(output, stderr, code)
    )


class ExistingKeystoreTest(unittest.TestCase):
    def test_accepts_the_authorized_key(self):
        identity = provider().verify(Path("otzaria.apk"))
        self.assertEqual(identity.fingerprint, OFFICIAL.replace(":", ""))

    def test_rejects_a_valid_signature_from_another_key(self):
        with self.assertRaisesRegex(SigningError, "unauthorized key"):
            provider(fingerprints=(OTHER,)).verify(Path("otzaria.apk"))

    def test_refuses_to_verify_without_an_authorized_fingerprint(self):
        with self.assertRaisesRegex(SigningError, "authorizedFingerprints is empty"):
            provider(fingerprints=()).verify(Path("otzaria.apk"))

    def test_apksigner_failure_is_a_failure(self):
        with self.assertRaisesRegex(SigningError, "rejected"):
            provider(output="", code=1, stderr="DOES NOT VERIFY").verify(Path("otzaria.apk"))

    def test_v1_only_apk_is_rejected(self):
        with self.assertRaisesRegex(SigningError, "v2 or newer"):
            provider(output=V1_ONLY).verify(Path("otzaria.apk"))

    def test_output_without_verifies_is_rejected(self):
        with self.assertRaises(SigningError):
            parse_apksigner_output("Signer #1 certificate SHA-256 digest: " + "aa" * 32)

    def test_newer_apksigner_signer_line_format(self):
        identity = provider(output=V3_FORMAT).verify(Path("otzaria.apk"))
        self.assertEqual(identity.fingerprint, OFFICIAL.replace(":", ""))
        self.assertIn("CN=Otzaria", identity.name)

    def test_apksigner_37_format_with_repeated_scheme_signers(self):
        fp = OFFICIAL.replace(":", "").lower()
        output = (
            "Verifies\n"
            "Verified using v2 scheme (APK Signature Scheme v2): true\n"
            "Verified using v3 scheme (APK Signature Scheme v3): true\n"
            f"V2 Signer #1: certificate DN: CN=Otzaria\nV2 Signer #1: certificate SHA-256 digest: {fp}\n"
            f"V3.0 Signer: certificate DN: CN=Otzaria\nV3.0 Signer: certificate SHA-256 digest: {fp}\n"
        )
        identity = provider(output=output).verify(Path("otzaria.apk"))
        self.assertEqual(identity.fingerprint, OFFICIAL.replace(":", ""))

    def test_second_signer_with_unauthorized_key_is_rejected(self):
        two = GOOD_OUTPUT + "Signer #2 certificate SHA-256 digest: " + OTHER + "\n"
        with self.assertRaisesRegex(SigningError, "unauthorized key"):
            provider(output=two).verify(Path("otzaria.apk"))

    def test_signing_is_not_done_here(self):
        with self.assertRaisesRegex(SigningError, "Gradle"):
            provider().sign(Path("otzaria.apk"))

    def test_registered_under_the_policy_name(self):
        p = create_provider("existing_keystore", {"authorizedFingerprints": [OFFICIAL]})
        self.assertIsInstance(p, ExistingKeystoreProvider)


if __name__ == "__main__":
    unittest.main()
