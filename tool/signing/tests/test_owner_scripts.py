"""The scripts the owner runs after the key ceremony: they must refuse bad input and never write half-done state."""
from contextlib import redirect_stderr
import importlib.util
import io
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parent.parent / "scripts"


def load(name):
    spec = importlib.util.spec_from_file_location(name, SCRIPTS / f"{name}.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


add = load("add_keyring_entry")
pin = load("pin_release_key")

FPR = "BA07EA9392CB521DA968A1E3671585E3827AA8C2"
ENTRY = {"id": "release-signing-2027-production", "purpose": "release-manifest", "fingerprint": FPR,
         "notAfter": "2031-01-01", "status": "active", "environment": "production"}
DART = """/// doc
const List<String> kTrustedReleaseKeyFingerprints = <String>[];

const String kReleaseSumsAsset = 'SHA256SUMS';
"""


class AddKeyringEntryTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.dir = Path(self.tmp.name)
        self.keyring = self.dir / "keyring.json"
        self.keyring.write_text(json.dumps({"schemaVersion": 1, "keyringVersion": 1, "keys": []}))
        self.entry = self.dir / "entry.json"
        self.entry.write_text(json.dumps(ENTRY))

    def run_script(self, *extra):
        return add.main([str(self.entry), "--keyring", str(self.keyring), *extra])

    def test_adds_a_valid_entry_and_copies_a_public_file(self):
        (self.dir / "incoming").mkdir()
        pub = self.dir / "incoming" / "release-key.asc"
        pub.write_text("-----BEGIN PGP PUBLIC KEY BLOCK-----\nabc\n-----END PGP PUBLIC KEY BLOCK-----\n")
        self.assertEqual(self.run_script("--public-file", str(pub)), 0)
        data = json.loads(self.keyring.read_text())
        self.assertEqual([k["id"] for k in data["keys"]], [ENTRY["id"]])
        self.assertTrue((self.dir / "release-key.asc").exists())

    def test_dry_run_writes_nothing(self):
        self.assertEqual(self.run_script("--dry-run"), 0)
        self.assertEqual(json.loads(self.keyring.read_text())["keys"], [])

    def test_a_duplicate_id_is_refused_and_the_keyring_is_untouched(self):
        self.assertEqual(self.run_script(), 0)
        before = self.keyring.read_text()
        self.assertEqual(self.run_script(), 1)
        self.assertEqual(self.keyring.read_text(), before)

    def test_an_invalid_entry_is_refused(self):
        for bad in ({**ENTRY, "fingerprint": "xyz"}, {**ENTRY, "status": "gone"}, {**ENTRY, "purpose": "ios"},
                    {k: v for k, v in ENTRY.items() if k != "notAfter"}):
            self.entry.write_text(json.dumps(bad))
            self.assertEqual(self.run_script(), 1, bad)
        self.assertEqual(json.loads(self.keyring.read_text())["keys"], [])

    def test_private_or_non_public_files_are_never_copied(self):
        secret = self.dir / "release.asc"
        secret.write_text("-----" + "BEGIN PGP PRIVATE KEY BLOCK-----\nx\n")
        self.assertEqual(self.run_script("--public-file", str(secret)), 1)
        pfx = self.dir / "cert.pfx"
        pfx.write_bytes(b"x")
        self.assertEqual(self.run_script("--public-file", str(pfx)), 1)
        self.assertEqual(json.loads(self.keyring.read_text())["keys"], [])


class PinReleaseKeyTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.dir = Path(self.tmp.name)
        self.dart = self.dir / "keys.dart"
        self.dart.write_text(DART)
        self.keyring = self.dir / "keyring.json"

    def write_keyring(self, *keys):
        self.keyring.write_text(json.dumps({"schemaVersion": 1, "keyringVersion": 1, "keys": list(keys)}))

    def run_script(self, *extra):
        return pin.main(["--keyring", str(self.keyring), "--dart", str(self.dart), *extra])

    def test_empty_keyring_keeps_the_list_empty(self):
        self.write_keyring()
        self.assertEqual(self.run_script("--check"), 0)
        self.assertEqual(self.run_script(), 0)
        self.assertEqual(self.dart.read_text(), DART)

    def test_pins_the_active_production_release_key_only(self):
        self.write_keyring(
            ENTRY,
            {**ENTRY, "id": "t", "environment": "test", "fingerprint": "AA" * 20},
            {**ENTRY, "id": "r", "status": "retired", "fingerprint": "BB" * 20},
            {**ENTRY, "id": "w", "purpose": "windows", "fingerprint": "CC" * 32},
        )
        self.assertEqual(self.run_script("--check"), 1)  # drift detected, nothing written
        self.assertIn("<String>[];", self.dart.read_text())
        self.assertEqual(self.run_script(), 0)
        text = self.dart.read_text()
        self.assertIn(f"'{FPR}'", text)
        for other in ("A" * 40, "B" * 40, "C" * 40):
            self.assertNotIn(other, text)
        self.assertIn("kReleaseSumsAsset", text)  # the rest of the file is untouched
        self.assertEqual(self.run_script("--check"), 0)

    def test_two_active_keys_during_a_migration(self):
        self.write_keyring(ENTRY, {**ENTRY, "id": "next", "fingerprint": "DD" * 20})
        self.assertEqual(self.run_script(), 0)
        text = self.dart.read_text()
        self.assertIn(FPR, text)
        self.assertIn("D" * 40, text)
        self.assertEqual(self.run_script("--check"), 0)

    def test_a_retired_key_is_removed_when_a_replacement_is_active(self):
        self.write_keyring(ENTRY)
        self.assertEqual(self.run_script(), 0)
        replacement = {**ENTRY, "id": "next", "fingerprint": "DD" * 20}
        self.write_keyring({**ENTRY, "status": "retired"}, replacement)
        self.assertEqual(self.run_script(), 0)
        self.assertNotIn(FPR, self.dart.read_text())
        self.assertIn(replacement["fingerprint"], self.dart.read_text())
        self.assertEqual(self.run_script("--check"), 0)

    def test_refuses_to_clear_the_last_pin_when_no_valid_key_remains(self):
        self.write_keyring(ENTRY)
        self.assertEqual(self.run_script(), 0)
        before = self.dart.read_bytes()
        for keys in ((), ({**ENTRY, "status": "revoked", "revokedAt": "2026-01-01"},), ({**ENTRY, "notAfter": "2001-01-01"},)):
            self.write_keyring(*keys)
            for args in ((), ("--check",)):
                with self.subTest(keys=keys, args=args), redirect_stderr(io.StringIO()) as errors:
                    self.dart.write_bytes(before)
                    self.assertEqual(self.run_script(*args), 1)
                    self.assertIn("add a valid production release key", errors.getvalue())
                    self.assertEqual(self.dart.read_bytes(), before)

    def test_a_non_openpgp_fingerprint_is_refused(self):
        self.write_keyring({**ENTRY, "fingerprint": "AB" * 32})
        before = self.dart.read_text()
        self.assertEqual(self.run_script(), 1)
        self.assertEqual(self.dart.read_text(), before)

    def test_a_dart_file_without_the_list_is_refused(self):
        self.write_keyring(ENTRY)
        self.dart.write_text("nothing here")
        self.assertEqual(self.run_script(), 1)

    def test_the_real_repository_is_in_sync(self):
        self.assertEqual(pin.main(["--check"]), 0)


class ShellScriptsTest(unittest.TestCase):
    def test_owner_shell_scripts_parse(self):
        import shutil

        bash = shutil.which("bash")
        if not bash:
            self.skipTest("bash is required")
        for script in ("setup_github_environment.sh", "set_signing_secrets.sh", "setup_fork_test_secrets.sh"):
            result = subprocess.run([bash, "-n", str(SCRIPTS / script)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, f"{script}: {result.stderr}")


if __name__ == "__main__":
    unittest.main()
