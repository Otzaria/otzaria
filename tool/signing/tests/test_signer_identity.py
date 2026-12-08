"""The evidence names the signer found in the artifact, not the first authorized key."""
import hashlib
import json
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

from signing.common.provider import SigningError
from signing.release import cli as release_cli
from signing.release import gate as G
from signing.release import signer_identity as ident
from signing.tests.test_android_and_cli import CERT_A, CERT_B, build_apk

FP_A = hashlib.sha256(CERT_A).hexdigest().upper()
FP_B = hashlib.sha256(CERT_B).hexdigest().upper()
LOW, HIGH = sorted([FP_A, FP_B])
CERT_OF = {FP_A: CERT_A, FP_B: CERT_B}

PRIMARY_1 = "1" * 40
PRIMARY_2 = "2" * 24 + "ABCDEF0123456789"
SUBKEY_OF_2 = "ABCD" * 4
SUBKEY_OF_1 = "9999" * 4


def write_apk(directory, *fingerprints):
    path = Path(directory) / "otzaria-android.apk"
    path.write_bytes(build_apk([[CERT_OF[f]] for f in fingerprints]))
    return path


class ApkIdentityTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)

    def test_two_authorized_keys_signed_by_the_second_records_the_second(self):
        # signed by HIGH while LOW would be the first of a sorted authorized list
        found = ident.identify_apk(write_apk(self.tmp.name, HIGH), [LOW, HIGH])
        self.assertEqual(found.signer, HIGH)
        self.assertEqual(found.identified_by, "apk-signing-block")

    def test_signed_by_both_authorized_keys_lists_both_and_is_deterministic(self):
        found = ident.identify_apk(write_apk(self.tmp.name, HIGH, LOW), [HIGH, LOW])
        self.assertEqual(found.signers, (LOW, HIGH))
        self.assertEqual(found.signer, LOW)

    def test_key_rotation_new_key_accepted_and_the_retired_old_key_rejected(self):
        old, new = FP_A, FP_B
        self.assertEqual(ident.identify_apk(write_apk(self.tmp.name, new), [new]).signer, new)
        self.assertEqual(ident.identify_apk(write_apk(self.tmp.name, old), [old, new]).signer, old, "both accepted during the overlap")
        with self.assertRaisesRegex(SigningError, "not an authorized apk key"):
            ident.identify_apk(write_apk(self.tmp.name, old), [new])

    def test_a_second_signer_outside_the_list_rejects_the_apk(self):
        with self.assertRaisesRegex(SigningError, "not an authorized apk key"):
            ident.identify_apk(write_apk(self.tmp.name, LOW, HIGH), [LOW])

    def test_unsigned_apk_has_no_identified_signer(self):
        path = Path(self.tmp.name) / "unsigned.apk"
        path.write_bytes(build_apk([], with_block=False))
        with self.assertRaisesRegex(SigningError, "cannot identify the APK signer"):
            ident.identify_apk(path, [LOW, HIGH])


class RpmIdentityTest(unittest.TestCase):
    PATH = Path("otzaria.rpm")

    def test_pgpsig_output_gives_the_key_ids(self):
        text = "RSA/SHA256, Tue 01 Jan 2030 10:00:00 AM UTC, Key ID abcdabcdabcdabcd\n(none)\n(none)\n(none)\n"
        self.assertEqual(ident.parse_pgpsig(text), ["ABCDABCDABCDABCD"])
        self.assertEqual(ident.parse_pgpsig("(none)\n(none)\n"), [])

    def test_rpm_key_ids_runs_rpm_and_a_failure_is_an_error(self):
        ok = SimpleNamespace(returncode=0, stdout="RSA/SHA256, x, Key ID 0123456789abcdef\n")
        self.assertEqual(ident.rpm_key_ids(self.PATH, run=lambda *a, **k: ok), ["0123456789ABCDEF"])
        with self.assertRaises(SigningError):
            ident.rpm_key_ids(self.PATH, run=lambda *a, **k: SimpleNamespace(returncode=1, stdout=""))

    def test_key_listing_maps_subkeys_to_their_primary(self):
        listing = (f"pub:u:255:22:X:1::::::sc:::::\nfpr:::::::::{PRIMARY_2}:\nsub:u:255:22:Y:1::::::s:::::\n"
                   f"fpr:::::::::{'0' * 24}{SUBKEY_OF_2}:\n")
        self.assertEqual(ident.parse_key_listing(listing), {PRIMARY_2: {PRIMARY_2[-16:], SUBKEY_OF_2}})

    def test_two_authorized_keys_signed_by_the_second_through_its_subkey(self):
        known = {PRIMARY_1: {PRIMARY_1[-16:], SUBKEY_OF_1}, PRIMARY_2: {PRIMARY_2[-16:], SUBKEY_OF_2}}
        found = ident.identify_rpm(self.PATH, [PRIMARY_1, PRIMARY_2], [SUBKEY_OF_2], known)
        self.assertEqual(found.signer, PRIMARY_2)
        self.assertEqual(found.key_ids, (SUBKEY_OF_2,))

    def test_key_id_of_the_primary_itself_resolves_without_public_keys(self):
        self.assertEqual(ident.identify_rpm(self.PATH, [PRIMARY_1, PRIMARY_2], [PRIMARY_2[-16:]]).signer, PRIMARY_2)

    def test_rotation_old_primary_no_longer_authorized_is_rejected(self):
        known = {PRIMARY_1: {SUBKEY_OF_1}, PRIMARY_2: {SUBKEY_OF_2}}
        self.assertEqual(ident.identify_rpm(self.PATH, [PRIMARY_2], [SUBKEY_OF_2], known).signer, PRIMARY_2)
        with self.assertRaisesRegex(SigningError, "does not belong to an authorized rpm key"):
            ident.identify_rpm(self.PATH, [PRIMARY_2], [SUBKEY_OF_1], known)

    def test_unidentified_signer_is_rejected(self):
        with self.assertRaisesRegex(SigningError, "no signature key id"):
            ident.identify_rpm(self.PATH, [PRIMARY_1], [])
        with self.assertRaisesRegex(SigningError, "does not belong"):
            ident.identify_rpm(self.PATH, [PRIMARY_1], ["F" * 16], {})

    def test_a_subkey_of_an_unauthorized_primary_is_rejected(self):
        with self.assertRaisesRegex(SigningError, "does not belong"):
            ident.identify_rpm(self.PATH, [PRIMARY_1], [SUBKEY_OF_2], {PRIMARY_2: {SUBKEY_OF_2}})

    def test_a_revoked_subkey_is_rejected(self):
        known = {PRIMARY_1: {SUBKEY_OF_1}}
        with self.assertRaisesRegex(SigningError, "revoked"):
            ident.identify_rpm(self.PATH, [PRIMARY_1], [SUBKEY_OF_1], known, revoked_subkeys=["0" * 24 + SUBKEY_OF_1])


class RpmAmbiguityAndSubkeyTest(unittest.TestCase):
    PATH = Path("otzaria.rpm")

    def test_primary_with_a_different_signing_subkey_resolves_to_the_primary(self):
        # the package is signed by the subkey, whose id shares nothing with the primary's tail
        self.assertNotEqual(SUBKEY_OF_2, PRIMARY_2[-16:])
        known = {PRIMARY_2: {PRIMARY_2[-16:], SUBKEY_OF_2}}
        found = ident.identify_rpm(self.PATH, [PRIMARY_2], [SUBKEY_OF_2], known)
        self.assertEqual((found.signer, found.signers), (PRIMARY_2, (PRIMARY_2,)))
        with self.assertRaisesRegex(SigningError, "does not belong"):
            ident.identify_rpm(self.PATH, [PRIMARY_2], [SUBKEY_OF_2], {})  # without the public key the subkey is unknown

    def test_a_key_id_claimed_by_two_primaries_is_ambiguous_even_when_both_are_authorized(self):
        known = {PRIMARY_1: {SUBKEY_OF_2}, PRIMARY_2: {SUBKEY_OF_2}}
        with self.assertRaisesRegex(SigningError, "ambiguous"):
            ident.identify_rpm(self.PATH, [PRIMARY_1, PRIMARY_2], [SUBKEY_OF_2], known)

    def test_an_authorized_primary_does_not_hide_an_unauthorized_claimant_of_the_same_id(self):
        known = {PRIMARY_1: {SUBKEY_OF_2}, PRIMARY_2: {SUBKEY_OF_2}}
        with self.assertRaisesRegex(SigningError, "ambiguous"):
            ident.identify_rpm(self.PATH, [PRIMARY_2], [SUBKEY_OF_2], known)

    def test_two_authorized_primaries_each_with_their_own_subkey_resolve_both(self):
        known = {PRIMARY_1: {SUBKEY_OF_1}, PRIMARY_2: {SUBKEY_OF_2}}
        found = ident.identify_rpm(self.PATH, [PRIMARY_1, PRIMARY_2], [SUBKEY_OF_2, SUBKEY_OF_1], known)
        self.assertEqual(found.signers, tuple(sorted((PRIMARY_1, PRIMARY_2))))
        self.assertEqual(found.signer, min(PRIMARY_1, PRIMARY_2))

    def test_a_revoked_subkey_fails_even_next_to_a_valid_one_and_never_resolves_to_its_primary(self):
        known = {PRIMARY_1: {SUBKEY_OF_1}, PRIMARY_2: {SUBKEY_OF_2}}
        with self.assertRaisesRegex(SigningError, "revoked"):
            ident.identify_rpm(self.PATH, [PRIMARY_1, PRIMARY_2], [SUBKEY_OF_2, SUBKEY_OF_1], known, revoked_subkeys=[SUBKEY_OF_1])
        # the primary itself stays usable: only the revoked subkey is refused
        self.assertEqual(ident.identify_rpm(self.PATH, [PRIMARY_1, PRIMARY_2], [SUBKEY_OF_2], known, revoked_subkeys=[SUBKEY_OF_1]).signer, PRIMARY_2)


class EvidenceCommandIdentityTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.record = Path(self.tmp.name) / "record"

    def run_evidence(self, *extra, accepted=None, method="apk-v2-v3", file=None):
        args = ["evidence", "--record-dir", str(self.record), "--file", str(file), "--method", method, *extra]
        auth = {"apk-v2-v3": {LOW, HIGH} if accepted is None else accepted, "authenticode": set(), "rpm": set(), "codesign": set()}
        with mock.patch.object(release_cli, "_native_fingerprints", return_value=auth):
            return release_cli.main(args)

    def entries(self):
        return json.loads((self.record / G.EVIDENCE_FILE).read_text())

    def test_apk_evidence_records_the_actual_signer_method_and_file_hash(self):
        apk = write_apk(self.tmp.name, HIGH)
        self.assertEqual(self.run_evidence(file=apk), 0)
        (entry,) = self.entries()
        self.assertEqual(entry["signer"], HIGH)
        self.assertEqual(entry["method"], "apk-v2-v3")
        self.assertEqual(entry["identifiedBy"], "apk-signing-block")
        self.assertEqual(entry["sha256"], hashlib.sha256(apk.read_bytes()).hexdigest())
        asset = SimpleNamespace(name=apk.name, sha256=entry["sha256"])
        self.assertEqual(G.check_native_signatures([asset], {apk.name: entry}, {"apk-v2-v3": {LOW, HIGH}}), [])

    def test_a_signer_passed_on_the_command_line_is_refused_for_an_apk(self):
        apk = write_apk(self.tmp.name, HIGH)
        self.assertEqual(self.run_evidence("--signer", LOW, file=apk), 1)
        self.assertFalse((self.record / G.EVIDENCE_FILE).exists())

    def test_apk_signed_by_an_unauthorized_key_records_nothing(self):
        self.assertEqual(self.run_evidence(file=write_apk(self.tmp.name, HIGH), accepted={LOW}), 1)
        self.assertFalse((self.record / G.EVIDENCE_FILE).exists())

    def test_nobody_authorized_records_nothing(self):
        self.assertEqual(self.run_evidence(file=write_apk(self.tmp.name, HIGH), accepted=set()), 1)

    def test_evidence_without_a_signer_is_refused_for_the_other_methods_too(self):
        installer = Path(self.tmp.name) / "a.exe"
        installer.write_bytes(b"x")
        self.assertEqual(self.run_evidence(method="authenticode", file=installer), 1)
        self.assertFalse((self.record / G.EVIDENCE_FILE).exists())
        self.assertEqual(self.run_evidence("--signer", "ab" * 32, method="authenticode", file=installer), 0)

    def test_rpm_evidence_reads_the_header_and_resolves_the_subkey(self):
        rpm = Path(self.tmp.name) / "otzaria.rpm"
        rpm.write_bytes(b"rpm bytes")
        out = SimpleNamespace(returncode=0, stdout=f"RSA/SHA256, x, Key ID {SUBKEY_OF_2.lower()}\n")
        known = {PRIMARY_1: {SUBKEY_OF_1}, PRIMARY_2: {SUBKEY_OF_2}}
        auth = {"rpm": {PRIMARY_1, PRIMARY_2}, "apk-v2-v3": set(), "authenticode": set(), "codesign": set()}
        with mock.patch.object(ident.subprocess, "run", return_value=out), \
                mock.patch.object(ident, "public_key_ids", return_value=known), \
                mock.patch.object(release_cli, "_native_fingerprints", return_value=auth):
            code = release_cli.main(["evidence", "--record-dir", str(self.record), "--file", str(rpm), "--method", "rpm"])
        self.assertEqual(code, 0)
        (entry,) = self.entries()
        self.assertEqual((entry["signer"], entry["signerKeyIds"], entry["identifiedBy"]), (PRIMARY_2, [SUBKEY_OF_2], "rpm-header-pgpsig"))


if __name__ == "__main__":
    unittest.main()
