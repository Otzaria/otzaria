"""Key lifecycle: versioned keyring, revocation, rotation and rollback protection.

Real GnuPG is used for the scenarios (a compromised signing subkey, a primary-key migration)."""
import copy
import json
import re
import shutil
import subprocess
import tempfile
import unittest
from datetime import date
from pathlib import Path

from signing.common import keyring as K
from signing.common import keyring_progress as KP
from signing.common.provider import SigningError
from signing.providers.openpgp import OpenPgpProvider

SCRIPTS = Path(__file__).resolve().parent.parent / "scripts"
BASH = shutil.which("bash")
HAVE_GPG = bool(BASH and shutil.which("gpg"))
FP1, FP2, SUB1 = "A" * 40, "B" * 40, "C" * 40


def ring(*keys, version=1):
    return {"schemaVersion": 1, "keyringVersion": version, "keys": list(keys)}


def key(key_id="k1", fingerprint=FP1, status="active", **extra):
    base = {"id": key_id, "purpose": "release-manifest", "fingerprint": fingerprint, "status": status,
            "environment": "production", "notAfter": "2030-01-01"}
    base.update(extra)
    return base


class KeyringSchemaTest(unittest.TestCase):
    def test_the_repository_keyring_is_versioned(self):
        keyring = K.load_keyring()
        self.assertGreaterEqual(K.keyring_version(keyring), 1)

    def test_a_version_is_required_and_must_be_a_positive_integer(self):
        for bad in (None, 0, -1, "1", True, 1.5):
            document = ring(key())
            if bad is None:
                del document["keyringVersion"]
            else:
                document["keyringVersion"] = bad
            with self.assertRaisesRegex(SigningError, "keyringVersion"):
                K.validate_keyring(document)
        K.validate_keyring(ring(key()))

    def test_a_revoked_key_needs_a_revocation_date_and_only_it_may_have_one(self):
        with self.assertRaisesRegex(SigningError, "needs revokedAt"):
            K.validate_keyring(ring(key(status="revoked")))
        K.validate_keyring(ring(key(status="revoked", revokedAt="2026-06-01")))
        with self.assertRaisesRegex(SigningError, "only valid on a revoked key"):
            K.validate_keyring(ring(key(revokedAt="2026-06-01")))
        with self.assertRaisesRegex(SigningError, "revokedAt"):
            K.validate_keyring(ring(key(status="revoked", revokedAt="yesterday")))

    def test_revoked_subkeys_are_validated_and_collected_per_purpose(self):
        keyring = ring(key(revokedSubkeys=[SUB1]), key("k2", FP2, revokedSubkeys=["d" * 40]))
        K.validate_keyring(keyring)
        self.assertEqual(K.revoked_subkeys(keyring, "release-manifest"), {SUB1, "D" * 40})
        self.assertEqual(K.revoked_subkeys(keyring, "windows"), set())
        with self.assertRaises(SigningError):
            K.validate_keyring(ring(key(revokedSubkeys=["not hex"])))

    def test_a_revoked_key_is_never_authorized_even_when_asked_for_retired_ones(self):
        keyring = ring(key("old", FP1, status="revoked", revokedAt="2026-06-01"), key("new", FP2))
        self.assertEqual(K.authorized_fingerprints(keyring, "release-manifest", date(2026, 7, 1), include_retired=True), {FP2})


class RollbackProtectionTest(unittest.TestCase):
    def test_an_unchanged_or_forward_change_is_accepted(self):
        old = ring(key())
        self.assertEqual(KP.check_progress(old, copy.deepcopy(old)), [])
        new = ring(key(), key("k2", FP2), version=2)
        self.assertEqual(KP.check_progress(old, new), [])

    def test_a_change_without_a_new_version_is_refused(self):
        problems = KP.check_progress(ring(key()), ring(key(), key("k2", FP2)))
        self.assertTrue(any("still 1" in p for p in problems))

    def test_going_back_to_an_older_version_is_refused(self):
        self.assertTrue(any("went back" in p for p in KP.check_progress(ring(key(), version=5), ring(key(), version=4))))

    def test_removing_a_revoked_key_is_refused(self):
        old = ring(key("old", FP1, status="revoked", revokedAt="2026-06-01"), key("new", FP2))
        new = ring(key("new", FP2), version=2)
        self.assertTrue(any("removed" in p for p in KP.check_progress(old, new)))

    def test_re_activating_a_revoked_or_retired_key_is_refused(self):
        revoked = ring(key("old", FP1, status="revoked", revokedAt="2026-06-01"))
        self.assertTrue(any("set back to active" in p for p in KP.check_progress(revoked, ring(key("old", FP1), version=2))))
        retired = ring(key("old", FP1, status="retired"))
        self.assertTrue(any("made active again" in p for p in KP.check_progress(retired, ring(key("old", FP1), version=2))))

    def test_changing_the_revocation_date_or_the_fingerprint_is_refused(self):
        old = ring(key("old", FP1, status="revoked", revokedAt="2026-06-01"))
        later = ring(key("old", FP1, status="revoked", revokedAt="2027-01-01"), version=2)
        self.assertTrue(any("revokedAt changed" in p for p in KP.check_progress(old, later)))
        swapped = ring(key("old", FP2, status="revoked", revokedAt="2026-06-01"), version=2)
        self.assertTrue(any("fingerprint changed" in p for p in KP.check_progress(old, swapped)))

    def test_un_revoking_a_subkey_is_refused_and_revoking_one_is_a_normal_forward_change(self):
        old = ring(key(revokedSubkeys=[SUB1]))
        self.assertTrue(any("un-revoked" in p for p in KP.check_progress(old, ring(key(revokedSubkeys=[]), version=2))))
        forward = KP.check_progress(ring(key()), ring(key(revokedSubkeys=[SUB1]), version=2))
        self.assertEqual(forward, [])

    def test_the_ci_command_compares_with_the_base_ref(self):
        git = shutil.which("git")
        if not git:
            self.skipTest("git is required")
        tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, tmp, ignore_errors=True)
        env = {"GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@e.invalid", "GIT_COMMITTER_NAME": "t", "GIT_COMMITTER_EMAIL": "t@e.invalid"}
        import os

        def g(*args):
            subprocess.run([git, "-C", str(tmp), *args], check=True, capture_output=True, env={**os.environ, **env})

        (tmp / "keys").mkdir()
        path = tmp / "keys" / "keyring.json"
        path.write_text(json.dumps(ring(key("old", FP1, status="revoked", revokedAt="2026-06-01"))), encoding="utf-8")
        g("init", "-q"); g("add", "-A"); g("commit", "-q", "-m", "base")
        path.write_text(json.dumps(ring(key("old", FP1), version=2)), encoding="utf-8")  # a revocation reverted
        import io
        import contextlib

        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = KP.main(["--base-ref", "HEAD", "--keyring", str(path), "--repo-root", str(tmp)])
        self.assertEqual(code, 1, out.getvalue())
        self.assertIn("set back to active", out.getvalue())
        path.write_text(json.dumps(ring(key("old", FP1, status="revoked", revokedAt="2026-06-01"), key("n", FP2), version=2)), encoding="utf-8")
        with contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(KP.main(["--base-ref", "HEAD", "--keyring", str(path), "--repo-root", str(tmp)]), 0)


@unittest.skipUnless(HAVE_GPG, "bash and gpg are required")
class RevocationAndRotationWithRealKeysTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        base = Path(cls.tmp.name)
        cls.sets = []
        for name in ("one", "two"):
            out = base / name
            result = subprocess.run([BASH, str(SCRIPTS / "new_openpgp_keys.sh"), "--test", "--out", str(out)], capture_output=True, text=True)
            assert result.returncode == 0, result.stderr
            text = (out / "fingerprints.txt").read_text()
            cls.sets.append({
                "dir": out,
                "primary": re.search(r"primary key\s+(\w+)", text).group(1),
                "subkey": re.search(r"signing key\s+(\w+)", text).group(1),
            })

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def setUp(self):
        self.work = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.work, ignore_errors=True)
        self.file = self.work / "SHA256SUMS"
        self.file.write_text("deadbeef  a.zip\n")

    def sign(self, which):
        keyset = self.sets[which]
        provider = OpenPgpProvider({"authorizedFingerprints": [keyset["primary"]], "secretKey": (keyset["dir"] / "release-signing-subkey.secret.asc").read_text()})
        try:
            provider.initialize()
            provider.sign(self.file)
        finally:
            provider.cleanup()

    def verify(self, which, authorized, revoked=()):
        keyset = self.sets[which]
        provider = OpenPgpProvider({"authorizedFingerprints": list(authorized), "publicKeyFile": str(keyset["dir"] / "otzaria-release-signing-key.asc"),
                                    "revokedSubkeys": list(revoked)})
        try:
            return provider.verify(self.file)
        finally:
            provider.cleanup()

    def test_a_signature_by_a_subkey_the_keyring_revoked_is_refused_even_with_a_stale_public_key(self):
        """The public key a verifier holds may predate the revocation: the keyring's list still wins."""
        self.sign(0)
        one = self.sets[0]
        self.assertEqual(self.verify(0, [one["primary"]]).fingerprint, one["primary"])
        with self.assertRaisesRegex(SigningError, "revoked signing subkey"):
            self.verify(0, [one["primary"]], revoked=[one["subkey"]])

    def test_the_release_folder_check_of_the_gate_applies_the_keyrings_revoked_subkeys(self):
        """`gate` verifies the downloaded SHA256SUMS through verify_release_folder: the keyring's revokedSubkeys
        must reach it, or a stale public key in the draft would still be accepted."""
        from signing.release.cli import verify_release_folder
        self.file.write_text("0" * 64 + "  a.zip" + chr(10))
        self.sign(0)
        one = self.sets[0]
        key_file = one["dir"] / "otzaria-release-signing-key.asc"
        self.assertEqual(verify_release_folder(self.work, one["primary"], key_file=key_file), [])
        problems = verify_release_folder(self.work, one["primary"], key_file=key_file, revoked_subkeys=[one["subkey"]])
        self.assertTrue(any("revoked signing subkey" in problem for problem in problems), problems)

    def test_a_subkey_revoked_in_the_key_itself_is_refused_by_gnupg(self):
        """Revocation published inside the public key bundle: REVKEYSIG is rejected."""
        self.sign(0)
        one = self.sets[0]
        home = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, home, ignore_errors=True)
        env_gpg = ["gpg", "--homedir", home.as_posix() if not home.drive else "/" + home.drive[0].lower() + home.as_posix()[2:], "--batch", "--no-tty", "--pinentry-mode", "loopback", "--passphrase", ""]
        subprocess.run([*env_gpg, "--import", (one["dir"] / "primary-key.secret.asc").as_posix()], capture_output=True, check=True)
        revoke = subprocess.run([*env_gpg, "--command-fd", "0", "--edit-key", one["primary"], "key 1", "revkey", "save"],
                                input=b"y\n0\n\ny\n", capture_output=True)
        if revoke.returncode != 0:
            self.skipTest("could not revoke the subkey with this gpg: " + revoke.stderr.decode(errors="replace")[:200])
        exported = subprocess.run([*env_gpg, "--armor", "--export", one["primary"]], capture_output=True, check=True).stdout
        revoked_public = self.work / "revoked-public.asc"
        revoked_public.write_bytes(exported)
        provider = OpenPgpProvider({"authorizedFingerprints": [one["primary"]], "publicKeyFile": str(revoked_public)})
        try:
            with self.assertRaises(SigningError):
                provider.verify(self.file)
        finally:
            provider.cleanup()

    def test_rotation_to_a_new_primary_key_needs_both_authorized_during_the_migration(self):
        one, two = self.sets
        self.sign(0)
        self.verify(0, [one["primary"], two["primary"]])  # the migration window: both accepted
        self.verify(0, [one["primary"]])
        with self.assertRaisesRegex(SigningError, "unauthorized key"):
            self.verify(0, [two["primary"]])  # after the old key is retired, the old signature is refused
        self.sign(1)
        self.verify(1, [two["primary"]])
        with self.assertRaisesRegex(SigningError, "unauthorized key"):
            self.verify(1, [one["primary"]])

    def test_the_retired_key_only_verifies_history_when_asked(self):
        keyring = ring(key("old", self.sets[0]["primary"], status="retired"), key("new", self.sets[1]["primary"]))
        today = date(2026, 7, 1)
        self.assertEqual(K.authorized_fingerprints(keyring, "release-manifest", today), {self.sets[1]["primary"]})
        self.assertEqual(K.authorized_fingerprints(keyring, "release-manifest", today, include_retired=True),
                         {self.sets[0]["primary"], self.sets[1]["primary"]})


if __name__ == "__main__":
    unittest.main()
