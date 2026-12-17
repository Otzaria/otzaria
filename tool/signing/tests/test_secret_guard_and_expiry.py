import json
import tempfile
import unittest
from contextlib import contextmanager
from datetime import date
from pathlib import Path
from unittest.mock import patch

from signing.common import key_expiry, secret_guard

BEGIN = "-----" + "BEGIN "


class SecretGuardTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        self.root = Path(self.dir.name)

    def write(self, name, content):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content if isinstance(content, bytes) else content.encode())
        return name

    def test_flags_a_pem_private_key(self):
        name = self.write("a/key.txt", f"x\n{BEGIN}PRIVATE KEY-----\nabc\n")
        self.assertEqual(len(secret_guard.scan(self.root, [name])), 1)

    def test_flags_a_pgp_private_block(self):
        name = self.write("notes.md", f"{BEGIN}PGP PRIVATE KEY BLOCK-----\n")
        self.assertEqual(len(secret_guard.scan(self.root, [name])), 1)

    def test_flags_key_container_extensions_even_when_empty(self):
        names = [self.write(n, b"") for n in ("a.pfx", "b.P12", "c.jks", "d.keystore")]
        self.assertEqual(len(secret_guard.scan(self.root, names)), 4)

    def test_public_material_passes(self):
        names = [
            self.write("pub.asc", f"{BEGIN}PGP PUBLIC KEY BLOCK-----\n"),
            self.write("cert.cer", b"\x30\x82"),
            self.write("cert.pem", f"{BEGIN}CERTIFICATE-----\n"),
        ]
        self.assertEqual(secret_guard.scan(self.root, names), [])

    def test_ca_directory_allows_certificates_but_detects_private_material(self):
        cert = self.write("assets/ca/public.pem", f"{BEGIN}CERTIFICATE-----\n")
        key = self.write("assets/ca/private.pem", f"{BEGIN}PRIVATE KEY-----\n")
        findings = secret_guard.scan(self.root, [cert, key])
        self.assertEqual(len(findings), 1)
        self.assertIn(key, findings[0])

    def test_missing_file_is_ignored(self):
        self.assertEqual(secret_guard.scan(self.root, ["gone.txt"]), [])

    def test_a_small_file_is_read_without_a_scan_limit_sized_buffer(self):
        name = self.write("small.txt", b"hello")
        reads = []
        real_open = Path.open

        @contextmanager
        def record_reads(path, *args, **kwargs):
            with real_open(path, *args, **kwargs) as handle:
                with patch.object(handle, "read", wraps=handle.read) as read:
                    reads.append(read)
                    yield handle

        with patch.object(Path, "open", record_reads):
            self.assertEqual(secret_guard.scan(self.root, [name]), [])
        self.assertEqual(len(reads), 1)
        reads[0].assert_called_once_with(6)

    def test_a_file_over_the_limit_is_still_reported(self):
        name = self.write("large.bin", b"\0" * 101)
        with patch.object(secret_guard, "MAX_SCAN_BYTES", 100):
            findings = secret_guard.scan(self.root, [name])
        self.assertEqual(len(findings), 1)
        self.assertIn("scan limit", findings[0])

    def test_a_file_that_grows_during_the_scan_is_read_up_to_the_limit(self):
        initial = b"hello\n"
        tail = f"{BEGIN}PRIVATE KEY-----\n".encode()
        limit = len(initial) + len(tail)
        real_open = Path.open

        for extra, expected in ((b"", "private key block"), (b"\0", "scan limit")):
            with self.subTest(extra=extra):
                name = self.write("growing.txt", initial)

                @contextmanager
                def open_growing_file(path, *args, **kwargs):
                    with real_open(path, *args, **kwargs) as handle:
                        read = handle.read

                        def grow_and_read(size):
                            if handle.tell() == 0:
                                with real_open(path, "ab") as writer:
                                    writer.write(tail + extra)
                            return read(size)

                        with patch.object(handle, "read", side_effect=grow_and_read):
                            yield handle

                with patch.object(Path, "open", open_growing_file), patch.object(secret_guard, "MAX_SCAN_BYTES", limit):
                    findings = secret_guard.scan(self.root, [name])
                self.assertEqual(len(findings), 1)
                self.assertIn(expected, findings[0])

    def test_repository_has_no_tracked_private_keys(self):
        repo = Path(__file__).resolve().parents[3]
        names = secret_guard.tracked_files(repo)
        self.assertGreater(len(names), 100)
        self.assertEqual(secret_guard.scan(repo, names), [])


class KeyExpiryTest(unittest.TestCase):
    WINDOWS = [90, 60, 30, 7]

    def key(self, not_after, env="production", status="active"):
        return {"id": "k", "purpose": "windows", "environment": env, "status": status, "notAfter": not_after}

    def run_eval(self, key, today="2026-06-01", fail_within=0):
        return key_expiry.evaluate([key], date.fromisoformat(today), self.WINDOWS, fail_within)

    def test_far_future_is_silent(self):
        self.assertEqual(self.run_eval(self.key("2028-01-01")), ([], False))

    def test_inside_widest_window_warns(self):
        messages, failed = self.run_eval(self.key("2026-08-15"))  # 75 days
        self.assertEqual([m[0] for m in messages], ["warning"])
        self.assertFalse(failed)

    def test_inside_seven_days_is_an_error_but_not_a_failure_by_default(self):
        messages, failed = self.run_eval(self.key("2026-06-05"))
        self.assertEqual([m[0] for m in messages], ["error"])
        self.assertFalse(failed)

    def test_fail_within_makes_a_production_key_fail(self):
        _, failed = self.run_eval(self.key("2026-06-05"), fail_within=7)
        self.assertTrue(failed)

    def test_custom_failure_threshold_can_exceed_the_narrowest_warning(self):
        messages, failed = self.run_eval(self.key("2026-06-21"), fail_within=30)
        self.assertEqual(messages[0][0], "error")
        self.assertTrue(failed)

    def test_expired_production_key_fails(self):
        messages, failed = self.run_eval(self.key("2026-05-31"))
        self.assertIn("expired", messages[0][1])
        self.assertTrue(failed)

    def test_expired_test_key_never_fails(self):
        _, failed = self.run_eval(self.key("2026-05-01", env="test"))
        self.assertFalse(failed)

    def test_retired_and_revoked_keys_are_ignored(self):
        for status in ("retired", "revoked"):
            self.assertEqual(self.run_eval(self.key("2026-05-01", status=status)), ([], False))

    def test_boundaries_are_inclusive(self):
        for days_left, level in ((90, "warning"), (7, "error")):
            today = date(2026, 6, 1)
            not_after = date.fromordinal(today.toordinal() + days_left).isoformat()
            messages, _ = self.run_eval(self.key(not_after))
            self.assertEqual(messages[0][0], level, days_left)

    def test_shipped_keyring_parses_and_main_succeeds(self):
        self.assertEqual(key_expiry.main(["--today", "2026-06-01"]), 0)
        data = json.loads(key_expiry.DEFAULT_KEYRING.read_text(encoding="utf-8"))
        self.assertEqual(data["schemaVersion"], 1)


if __name__ == "__main__":
    unittest.main()
