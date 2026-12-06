"""Hostile and malformed inputs: policy, keyring lifecycle, secret detection by content."""
import base64
import copy
import json
import subprocess
import tempfile
import unittest
from datetime import date
from pathlib import Path
from unittest.mock import patch

from signing.common import key_expiry, keyring as kr, secret_guard
from signing.common.policy import load_policy, validate_policy
from signing.common.provider import SigningError

BEGIN = "-----" + "BEGIN "
PFX_HEADER = bytes.fromhex("3082") + b"\x0b\xa2" + b"\x02\x01\x03" + bytes.fromhex("3082") + b"\x0b\x6c" + b"\x06\x09" + bytes.fromhex("2a864886f70d010701")


class MalformedPolicyTest(unittest.TestCase):
    def good(self):
        return copy.deepcopy(load_policy())

    def test_non_object_documents(self):
        for bad in ([], "x", 3, None):
            with self.assertRaises(SigningError):
                validate_policy(bad)

    def test_sections_of_the_wrong_type_report_instead_of_crashing(self):
        for section in ("publisher", "signing", "enforcement", "attestations"):
            policy = self.good()
            policy[section] = ["not", "an", "object"]
            with self.assertRaises(SigningError, msg=section):
                validate_policy(policy)

    def test_platform_entry_of_the_wrong_type(self):
        policy = self.good()
        policy["signing"]["windows"] = "self_signed"
        with self.assertRaisesRegex(SigningError, "signing.windows"):
            validate_policy(policy)

    def test_provider_of_the_wrong_type_is_rejected(self):
        policy = self.good()
        policy["signing"]["windows"]["provider"] = ["self_signed"]
        with self.assertRaisesRegex(SigningError, "signing.windows.provider"):
            validate_policy(policy)

    def test_windows_identity_is_required(self):
        policy = self.good()
        del policy["signing"]["windows"]["identity"]
        with self.assertRaisesRegex(SigningError, "identity"):
            validate_policy(policy)

    def test_attestations_cannot_be_switched_off(self):
        policy = self.good()
        policy["attestations"]["enabled"] = False
        with self.assertRaisesRegex(SigningError, "attestations"):
            validate_policy(policy)

    def test_bad_warning_days(self):
        for days in ([], [True], [0], [-5], ["30"], "30", None):
            policy = self.good()
            policy["expiryWarningDays"] = days
            with self.assertRaises(SigningError, msg=repr(days)):
                validate_policy(policy)

    def test_load_reports_unreadable_and_invalid_json(self):
        with tempfile.TemporaryDirectory() as tmp:
            broken = Path(tmp) / "p.json"
            broken.write_text("{not json")
            with self.assertRaisesRegex(SigningError, "cannot read"):
                load_policy(broken)
            with self.assertRaisesRegex(SigningError, "cannot read"):
                load_policy(Path(tmp) / "missing.json")

    def test_every_problem_is_listed_at_once(self):
        policy = self.good()
        policy["signing"]["linux"]["provider"] = "x"
        policy["enforcement"]["mode"] = "x"
        with self.assertRaises(SigningError) as ctx:
            validate_policy(policy)
        self.assertIn("signing.linux", str(ctx.exception))
        self.assertIn("enforcement.mode", str(ctx.exception))


def entry(**over):
    base = {
        "id": "win-1", "purpose": "windows", "fingerprint": "AB" * 32, "status": "active",
        "environment": "production", "notBefore": "2026-01-01", "notAfter": "2029-01-01",
    }
    base.update(over)
    return base


def ring(*keys):
    return {"schemaVersion": 1, "keyringVersion": 1, "keys": list(keys)}


class KeyringLifecycleTest(unittest.TestCase):
    TODAY = date(2026, 6, 1)

    def auth(self, *keys, **kw):
        return kr.authorized_fingerprints(ring(*keys), kw.pop("purpose", "windows"), kw.pop("today", self.TODAY), **kw)

    def test_active_key_is_authorized_inside_its_window(self):
        self.assertEqual(self.auth(entry()), {"AB" * 32})

    def test_not_yet_valid_and_expired_keys_are_not_authorized(self):
        self.assertEqual(self.auth(entry(notBefore="2026-07-01")), set())
        self.assertEqual(self.auth(entry(notAfter="2026-05-31")), set())

    def test_expiry_day_itself_is_still_valid(self):
        self.assertEqual(self.auth(entry(notAfter="2026-06-01")), {"AB" * 32})

    def test_revoked_is_never_authorized_even_for_old_releases(self):
        self.assertEqual(self.auth(entry(status="revoked"), include_retired=True), set())

    def test_retired_verifies_old_releases_only_when_asked(self):
        key = entry(status="retired", notAfter="2026-01-02")
        self.assertEqual(self.auth(key), set())
        self.assertEqual(self.auth(key, include_retired=True), {"AB" * 32})

    def test_rotation_old_and_new_authorized_together_then_old_retired(self):
        old = entry(id="old", fingerprint="11" * 32, replacedBy="new")
        new = entry(id="new", fingerprint="22" * 32)
        self.assertEqual(self.auth(old, new), {"11" * 32, "22" * 32})
        old["status"] = "retired"
        self.assertEqual(self.auth(old, new), {"22" * 32})

    def test_test_keys_never_count_as_production(self):
        self.assertEqual(self.auth(entry(environment="test")), set())
        self.assertEqual(self.auth(entry(environment="test"), environments=("test",)), {"AB" * 32})

    def test_environment_iterators_are_used_for_all_keys(self):
        second = entry(id="second", fingerprint="CD" * 32)
        self.assertEqual(self.auth(entry(), second, environments=iter(["production"])), {"AB" * 32, "CD" * 32})

    def test_purposes_are_separate(self):
        self.assertEqual(self.auth(entry(), purpose="macos"), set())

    def test_validation_rejects_bad_entries(self):
        cases = {
            "duplicate id": ring(entry(), entry(fingerprint="CD" * 32)),
            "id must be": ring(entry(id=["win-1"])),
            "fingerprint must be": ring(entry(fingerprint="ABCD")),
            "hex string": ring(entry(fingerprint=int("12" * 32))),
            "not a hex": ring(entry(fingerprint="zz")),
            "purpose must be": ring(entry(purpose="ios")),
            "status must be": ring(entry(status="gone")),
            "environment must be": ring(entry(environment="staging")),
            "YYYY-MM-DD": ring(entry(notAfter="01/01/2029")),
            "notBefore must be YYYY-MM-DD": ring(entry(notBefore="20260101")),
            "after notBefore": ring(entry(notAfter="2025-01-01")),
            "needs notAfter": ring({k: v for k, v in entry().items() if k != "notAfter"}),
            "replacedBy": ring(entry(replacedBy="nope")),
            "replacedBy must name": ring(entry(replacedBy=["win-1"])),
            "listed twice": ring(entry(), entry(id="other")),
        }
        for needle, document in cases.items():
            with self.assertRaisesRegex(SigningError, needle):
                kr.validate_keyring(document)

    def test_validation_rejects_wrong_shapes(self):
        for bad in ([], {"schemaVersion": 2, "keys": []}, {"schemaVersion": 1, "keys": {}}, {"schemaVersion": 1, "keys": ["x"]}):
            with self.assertRaises(SigningError):
                kr.validate_keyring(bad)

    def test_expiry_cli_fails_on_a_malformed_keyring(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "k.json"
            path.write_text(json.dumps(ring(entry(status="gone"))))
            with self.assertRaises(SigningError):
                key_expiry.main(["--keyring", str(path)])

    def test_expiry_cli_end_to_end(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "k.json"
            path.write_text(json.dumps(ring(entry(notAfter="2026-06-20"))))
            self.assertEqual(key_expiry.main(["--keyring", str(path), "--today", "2026-06-01"]), 0)
            path.write_text(json.dumps(ring(entry(notAfter="2026-05-01"))))
            self.assertEqual(key_expiry.main(["--keyring", str(path), "--today", "2026-06-01"]), 1)


class SecretDetectionByContentTest(unittest.TestCase):
    def test_base64_encoded_pem_in_a_config_file(self):
        for kind in ("PRIVATE KEY", "RSA PRIVATE KEY", "PGP PRIVATE KEY BLOCK"):
            block = f"{BEGIN}{kind}-----\nMIIE...\n".encode()
            for prefix in (b"", b"a", b"ab"):  # all three base64 alignments
                blob = base64.b64encode(prefix + block)
                self.assertTrue(secret_guard.scan_bytes("config.json", b'{"k": "' + blob + b'"}'), (kind, prefix))

    def test_pkcs12_is_found_by_content_under_an_innocent_name(self):
        data = PFX_HEADER + b"\x00" * 200
        self.assertTrue(any("PKCS#12" in f for f in secret_guard.scan_bytes("logo.png", data)))

    def test_pkcs12_inside_base64_text(self):
        blob = base64.b64encode(PFX_HEADER + b"\x01" * 2000)
        self.assertTrue(any("base64-encoded key container" in f for f in secret_guard.scan_bytes("secrets.txt", b"X=" + blob)))

    def test_java_keystore_by_magic(self):
        for magic in secret_guard.JKS_MAGIC:
            self.assertTrue(secret_guard.scan_bytes("data.bin", magic + b"\x00\x00\x00\x02"))

    def test_github_token(self):
        self.assertTrue(secret_guard.scan_bytes("a.sh", b"TOKEN=ghp_" + b"a" * 36))
        self.assertTrue(secret_guard.scan_bytes("a.sh", b"github_pat_" + b"A1_" * 20))

    def test_normal_content_is_not_flagged(self):
        samples = [
            b"hello world\n" * 100,
            b"\x30\x82\x01\x00 plain DER certificate bytes " * 3,
            ("A" * 1500).encode(),  # a long base64-looking run that is not a container
            f"{BEGIN}CERTIFICATE-----\nMIIB...\n-----END CERTIFICATE-----\n".encode(),
            f"{BEGIN}PUBLIC KEY-----\nMIIB\n".encode(),
            b"ghp_short",
        ]
        for data in samples:
            self.assertEqual(secret_guard.scan_bytes("x.txt", data), [], data[:30])

    def test_files_larger_than_the_old_limit_are_still_scanned(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "big.dat"
            path.write_bytes(b"\0" * (3 * 1024 * 1024) + f"{BEGIN}PRIVATE KEY-----".encode())
            self.assertEqual(len(secret_guard.scan(Path(tmp), ["big.dat"])), 1)


class HistoryScanTest(unittest.TestCase):
    def git(self, *args):
        return subprocess.run(["git", "-C", self.root, *args], capture_output=True, text=True, check=True).stdout

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = self.tmp.name
        self.git("init", "-q")
        self.git("config", "user.email", "t@example.invalid")
        self.git("config", "user.name", "t")
        self.git("config", "commit.gpgsign", "false")
        (Path(self.root) / "a.txt").write_text("a")
        self.git("add", "-A")
        self.git("commit", "-qm", "base")
        self.base = self.git("rev-parse", "HEAD").strip()

    def test_a_key_added_and_deleted_inside_the_range_is_still_caught(self):
        (Path(self.root) / "k.txt").write_text(f"{BEGIN}PRIVATE KEY-----\nabc\n")
        self.git("add", "-A")
        self.git("commit", "-qm", "oops")
        (Path(self.root) / "k.txt").unlink()
        self.git("add", "-A")
        self.git("commit", "-qm", "remove it")
        self.assertEqual(secret_guard.scan(Path(self.root), secret_guard.tracked_files(Path(self.root))), [])
        findings = secret_guard.scan_history(Path(self.root), f"{self.base}..HEAD")
        self.assertTrue(findings)

    def test_a_deleted_key_container_by_name(self):
        (Path(self.root) / "x.pfx").write_bytes(b"\x00")
        self.git("add", "-A")
        self.git("commit", "-qm", "pfx")
        (Path(self.root) / "x.pfx").unlink()
        self.git("add", "-A")
        self.git("commit", "-qm", "gone")
        self.assertTrue(secret_guard.scan_history(Path(self.root), f"{self.base}..HEAD"))

    def test_deleted_binary_key_containers_are_scanned_once_per_blob(self):
        root = Path(self.root)
        names = ("asset.bin", "second.bin", "data.bin")
        for name in names[:2]:
            (root / name).write_bytes(PFX_HEADER + b"\0" * 200)
        (root / names[2]).write_bytes(secret_guard.JKS_MAGIC[0] + b"\0" * 200)
        self.git("add", "-A")
        self.git("commit", "-qm", "add synthetic binary containers")
        self.git("rm", "--", *names)
        self.git("commit", "-qm", "remove them")

        self.assertEqual(secret_guard.scan(root, secret_guard.tracked_files(root)), [])
        findings = secret_guard.scan_history(root, f"{self.base}..HEAD")
        self.assertEqual(len(findings), 2)
        self.assertTrue(any("asset.bin" in f and "PKCS#12" in f for f in findings))
        self.assertTrue(any("data.bin" in f and "Java keystore" in f for f in findings))

    def test_content_added_by_a_merge_and_deleted_later_is_scanned(self):
        branch = self.git("branch", "--show-current").strip()
        self.git("branch", "side")
        self.git("switch", "-q", "side")
        self.git("commit", "-qm", "clean side commit", "--allow-empty")
        self.git("switch", "-q", branch)
        self.git("merge", "-q", "--no-ff", "--no-commit", "side")
        (Path(self.root) / "logo.bin").write_bytes(PFX_HEADER + b"\0" * 100)
        self.git("add", "-A")
        self.git("commit", "-qm", "merge result")
        self.git("rm", "--", "logo.bin")
        self.git("commit", "-qm", "remove it")

        findings = secret_guard.scan_history(Path(self.root), f"{self.base}..HEAD")
        self.assertTrue(any("logo.bin" in f and "PKCS#12" in f for f in findings))

    def test_large_blob_is_reported_without_reading_it(self):
        (Path(self.root) / "large.bin").write_bytes(b"\0" * 101)
        self.git("add", "-A")
        self.git("commit", "-qm", "large blob")
        with patch.object(secret_guard, "MAX_SCAN_BYTES", 100), patch.object(secret_guard, "scan_bytes") as scan:
            findings = secret_guard.scan_history(Path(self.root), f"{self.base}..HEAD")
        scan.assert_not_called()
        self.assertTrue(any("large.bin" in f for f in findings))

    def test_clean_range_passes(self):
        (Path(self.root) / "b.txt").write_text("b")
        self.git("add", "-A")
        self.git("commit", "-qm", "clean")
        self.assertEqual(secret_guard.scan_history(Path(self.root), f"{self.base}..HEAD"), [])


if __name__ == "__main__":
    unittest.main()
