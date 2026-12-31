"""Exercise the RPM signing script's verification decisions with deterministic tool output.

The shell script is real; GnuPG/RPM are doubles so key fingerprints and failure
statuses are reproducible. Cryptographic signing remains covered by native CI.
"""
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

BASH = shutil.which("bash")
SCRIPT = Path(__file__).resolve().parent.parent / "linux" / "sign_rpm.sh"
PRIMARY = "BC36E916E371FAAC5E52476503F55F6EDDBAD448"
SUBKEY = "A90D625C73DAC6CBE882FC81F92A03669E606923"
SIGNATURE = (
    "    Header OpenPGP V4 RSA/SHA512 signature, key fingerprint: "
    + PRIMARY.lower() + ": OK\n"
)
DIGESTS = "    Header SHA256 digest: OK\n    Payload SHA256 digest: OK\n"
HARNESS = r"""
gpg() {
  case " $* " in
    *" --list-secret-keys "*) printf '%s\n' "$TEST_SECRET_LIST" ;;
    *" --import "*) cat >/dev/null ;;
    *" --export "*) printf '%s\n' 'test public key' ;;
    *) return 2 ;;
  esac
}
gpgconf() { return 0; }
rpmsign() { printf '%s\n' "$*" >>sign-called.txt; }
rpmkeys() {
  case " $* " in
    *" --import "*) return 0 ;;
    *" --checksig "*)
      printf '%s\n' "$RPM_CHECK_OUTPUT"
      return "$RPM_CHECK_EXIT"
      ;;
    *) return 2 ;;
  esac
}
source "$1" --authorized "$TEST_PRIMARY" "$2"
"""


def secret_listing():
    records = []
    for kind, fingerprint, capability, secret in (
        ("sec", PRIMARY, "", "#"),
        ("ssb", SUBKEY, "s", "+"),
    ):
        fields = [""] * 15
        fields[0], fields[11], fields[14] = kind, capability, secret
        records.append(":".join(fields))
        fields = [""] * 10
        fields[0], fields[9] = "fpr", fingerprint
        records.append(":".join(fields))
    return "\n".join(records)


@unittest.skipUnless(BASH, "bash is required to exercise sign_rpm.sh")
class RpmVerificationStatusTest(unittest.TestCase):
    def run_script(self, output, *, code=0, package="package.rpm"):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / package).write_bytes(b"deterministic RPM verification fixture")
            env = {
                **os.environ,
                # Homebrew's bash 5.3 crashes now and then when a forked child switches to LC_ALL=C.
                "LC_ALL": "C",
                "TEST_PRIMARY": PRIMARY,
                "TEST_SECRET_LIST": secret_listing(),
                "LINUX_RPM_SIGNING_KEY": "test fixture, not a real private key",
                "LINUX_RPM_SIGNING_PASSPHRASE": "",
                "RPM_CHECK_OUTPUT": output,
                "RPM_CHECK_EXIT": str(code),
            }
            result = subprocess.run(
                [BASH, "-c", HARNESS, "rpm-verification-test",
                 SCRIPT.as_posix(), package],
                cwd=root, env=env, capture_output=True, text=True, timeout=30,
            )
            self.assertTrue((root / "sign-called.txt").is_file(), result.stderr)
            return result

    def test_rpm6_fingerprint_containing_bad_is_a_valid_signature(self):
        result = self.run_script("package.rpm:\n" + SIGNATURE + DIGESTS)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("Signed and verified package.rpm", result.stdout)

    def test_legacy_key_id_containing_bad_is_a_valid_signature(self):
        output = (
            "package.rpm:\n"
            "    Header V4 RSA/SHA256 Signature, key ID deadbad0: OK\n"
            + DIGESTS
        )
        result = self.run_script(output)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_words_in_package_names_are_not_verification_statuses(self):
        for package in ("BAD.rpm", "NOT OK.rpm", "NOKEY.rpm", "MISSING.rpm"):
            with self.subTest(package=package):
                result = self.run_script(
                    package + ":\n" + SIGNATURE + DIGESTS, package=package,
                )
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_bad_digest_refuses_an_otherwise_valid_signature(self):
        for status in ("BAD", "NOT OK", "NOKEY", "MISSING"):
            with self.subTest(status=status):
                result = self.run_script(
                    "package.rpm:\n" + SIGNATURE
                    + "    Payload SHA256 digest: " + status + "\n",
                )
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("signature check failed", result.stdout)
                self.assertNotIn("Signed and verified", result.stdout)

    def test_failed_signature_status_is_refused(self):
        for status in ("BAD", "NOT OK", "NOKEY", "MISSING"):
            with self.subTest(status=status):
                output = SIGNATURE.replace(": OK", ": " + status) + DIGESTS
                result = self.run_script("package.rpm:\n" + output)
                self.assertNotEqual(result.returncode, 0)
                self.assertNotIn("Signed and verified", result.stdout)

    def test_failed_signature_is_refused_even_beside_an_ok_signature(self):
        output = (
            "package.rpm:\n" + SIGNATURE
            + "    Header V4 RSA/SHA256 Signature, key ID 12345678: BAD\n"
            + DIGESTS
        )
        result = self.run_script(output)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("signature check failed", result.stdout)

    def test_digests_without_a_signature_are_not_sufficient(self):
        result = self.run_script("package.rpm:\n" + DIGESTS)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("signature check failed", result.stdout)

    def test_nonzero_rpmkeys_exit_is_refused_even_with_all_ok_lines(self):
        result = self.run_script("package.rpm:\n" + SIGNATURE + DIGESTS, code=1)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("signature check failed", result.stdout)


if __name__ == "__main__":
    unittest.main()
