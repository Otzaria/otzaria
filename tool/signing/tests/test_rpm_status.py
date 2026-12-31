"""Exercise the RPM helper's status parsing; native smoke tests cover real signatures."""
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
CI_OUTPUT = """/home/runner/work/_temp/signed.rpm:
    Header OpenPGP V4 RSA/SHA512 signature, key fingerprint: bc36e916e371faac5e52476503f55f6eddbad448: OK
    Header SHA3-256 digest: OK
    Header SHA256 digest: OK
    Payload SHA3-256 digest: OK
    Payload SHA512 digest: OK
    Payload SHA256 digest: OK
"""
VALID_OUTPUT = CI_OUTPUT.replace(PRIMARY.lower(), "ab" * 20)

# Only the external signing tools are doubled; run the complete production helper.
SHELL = r"""
gpg() {
  case " $* " in
    *" --import "*) cat >/dev/null ;;
    *" --list-secret-keys "*) printf '%s\n' "$RPM_TEST_SECRET_KEYS" ;;
    *" --export "*) printf 'fixture public key\n' ;;
    *) return 90 ;;
  esac
}
gpgconf() { return 0; }
rpmsign() { return 0; }
rpmkeys() {
  case " $* " in
    *" --import "*) return 0 ;;
    *" --checksig "*) printf '%s\n' "$RPM_TEST_OUTPUT"; return "$RPM_TEST_STATUS" ;;
    *) return 91 ;;
  esac
}
source "$1" --authorized "$RPM_TEST_AUTHORIZED" "$RPM_TEST_PACKAGE"
"""


def shell_path(path):
    path = Path(path).as_posix()
    if len(path) > 1 and path[1] == ":":
        return "/" + path[0].lower() + path[2:]
    return path


def key_record(kind, capability, secret):
    fields = [""] * 15
    fields[0], fields[11], fields[14] = kind, capability, secret
    return ":".join(fields)


@unittest.skipUnless(BASH, "bash is required")
class RpmStatusTest(unittest.TestCase):
    def verify(self, output, status=0, authorized=PRIMARY):
        with tempfile.TemporaryDirectory() as tmp:
            package = Path(tmp) / "signed.rpm"
            package.write_bytes(b"fixture")
            env = {
                **os.environ,
                # Homebrew's bash 5.3 crashes now and then when a forked child switches to LC_ALL=C.
                "LC_ALL": "C",
                "LINUX_RPM_SIGNING_KEY": "fixture secret subkey",
                "LINUX_RPM_SIGNING_PASSPHRASE": "",
                "RPM_TEST_PACKAGE": shell_path(package),
                "RPM_TEST_AUTHORIZED": authorized,
                "RPM_TEST_OUTPUT": output,
                "RPM_TEST_STATUS": str(status),
                "RPM_TEST_SECRET_KEYS": "\n".join([
                    key_record("sec", "c", "#"),
                    f"fpr:::::::::{PRIMARY}:",
                    key_record("ssb", "s", "+"),
                    f"fpr:::::::::{SUBKEY}:",
                ]),
            }
            return subprocess.run(
                [BASH, "-c", SHELL, "rpm-status-test", shell_path(SCRIPT)],
                env=env, text=True, capture_output=True, timeout=20,
            )

    def assert_rejected(self, result):
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertNotIn("Signed and verified", result.stdout)

    def test_valid_fingerprint_containing_bad_is_not_a_failure_status(self):
        result = self.verify(CI_OUTPUT)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("Signed and verified", result.stdout)

    def test_key_id_and_fingerprint_output_formats_are_accepted(self):
        for identity in ("ID ddbad448", "fingerprint " + PRIMARY, "fingerprint: " + PRIMARY):
            with self.subTest(identity=identity):
                result = self.verify(f"    Header V4 RSA/SHA256 Signature, key {identity}: OK\n")
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_failure_statuses_reject_even_with_an_ok_signature_and_zero_exit(self):
        for status in ("NOT OK", "NOKEY", "BAD", "MISSING", "BAD (Expected abc != def)"):
            with self.subTest(status=status):
                self.assert_rejected(self.verify(VALID_OUTPUT + f"    Payload SHA256 digest: {status}\n"))

    def test_wrong_key_status_is_rejected(self):
        self.assert_rejected(self.verify(VALID_OUTPUT.replace(": OK", ": NOKEY", 1), status=1))

    def test_damaged_signature_is_rejected(self):
        self.assert_rejected(self.verify(VALID_OUTPUT.replace(": OK", ": BAD", 1), status=1))

    def test_unsigned_digest_only_output_is_rejected(self):
        digests = "\n".join(line for line in VALID_OUTPUT.splitlines() if "signature" not in line)
        self.assert_rejected(self.verify(digests))

    def test_nonzero_exit_is_rejected_even_if_every_printed_status_is_ok(self):
        self.assert_rejected(self.verify(VALID_OUTPUT, status=1))

    def test_unauthorized_signing_identity_is_rejected_before_verification(self):
        result = self.verify(VALID_OUTPUT, authorized="ab" * 20)
        self.assert_rejected(result)
        self.assertIn("not an authorized RPM signing identity", result.stderr)


if __name__ == "__main__":
    unittest.main()
