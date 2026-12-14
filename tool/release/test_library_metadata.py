"""Signed library metadata document: schema, ordering rules, expiry policy and signature chain.

The rule tests are pure (no gpg). The signature tests use real gpg with throw-away TEST keys."""
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import library_metadata as lm
from signing.providers.openpgp import OpenPgpProvider
from signing.release import assets as A
from signing.release import sums as S

BASH = shutil.which("bash")
HAVE_GPG = bool(BASH and shutil.which("gpg"))
SCRIPTS = Path(__file__).resolve().parents[1] / "signing" / "scripts"
APP = "0.9.98.3+809"
LIBRARY = "v42-20261206004418"
NOW = datetime(2026, 12, 8, 12, 0, 0, tzinfo=timezone.utc)
COMPONENTS = [{"id": "semantic-model", "size": 3, "compatibility": {"libraryReleaseTag": "v42-20261206004418"}}]
SUMS = ("a" * 64 + "  otzaria-windows.zip\n").encode()
MANIFEST = b'{"schemaVersion":1,"releaseTag":"0.9.98.3+809"}\n'


def make(sequence=5, issued=NOW, lifetime=timedelta(days=14), tag="v42-20261206004418", components=COMPONENTS,
         sums=SUMS, manifest=MANIFEST, app=APP):
    return lm.build_document(app_tag=app, sums=sums, manifest=manifest, sequence=sequence, issued_at=issued,
                             library_release_tag=tag, components=components, lifetime=lifetime)


def evaluate(data, state=None, now=NOW, **kw):
    return lm.evaluate(lm.parse_document(data), hashlib.sha256(data).hexdigest(), state, now=now, **kw)


def rejected(test, code, call):
    with test.assertRaises(lm.Rejected) as context:
        call()
    test.assertEqual(context.exception.code, code, str(context.exception))


class CanonicalJson(unittest.TestCase):
    def test_sorted_keys_no_whitespace_utf8(self):
        self.assertEqual(lm.canonical({"b": [1, "ש"], "a": None}), '{"a":null,"b":[1,"ש"]}'.encode())

    def test_astral_keys_sort_by_code_point(self):
        # U+FF5E sorts before U+1F600 by code point, after it by UTF-16 code unit
        self.assertEqual(lm.canonical({"\U0001F600": 1, "～": 2}), '{"～":2,"😀":1}'.encode())

    def test_control_characters_are_escaped_lowercase(self):
        self.assertEqual(lm.canonical("a\n\x01\"\\\x7f"), b'"a\\n\\u0001\\"\\\\\x7f"')

    def test_floats_and_non_finite_numbers_are_refused(self):
        for value in (1.5, float("nan"), {"a": [2.0]}):
            with self.assertRaises(ValueError):
                lm.canonical(value)

    def test_content_digest_covers_tag_and_components_only(self):
        a = lm.content_digest("v1", [{"x": 1}])
        self.assertEqual(a, hashlib.sha256(b'{"components":[{"x":1}],"libraryReleaseTag":"v1"}').hexdigest())
        self.assertNotEqual(a, lm.content_digest("v2", [{"x": 1}]))
        self.assertNotEqual(a, lm.content_digest("v1", [{"x": 2}]))


class Schema(unittest.TestCase):
    def test_built_document_has_the_designed_fields(self):
        document = json.loads(make())
        self.assertEqual(sorted(document), sorted([
            "schemaVersion", "project", "repository", "appReleaseTag", "appSha256sumsDigest",
            "permanentManifestDigest", "sequence", "issuedAt", "notAfter", "contentDigest",
            "libraryReleaseTag", "components"]))
        self.assertEqual(document["issuedAt"], "2026-12-08T12:00:00Z")
        self.assertEqual(document["notAfter"], "2026-12-22T12:00:00Z")
        self.assertEqual(document["appSha256sumsDigest"], hashlib.sha256(SUMS).hexdigest())
        self.assertEqual(document["permanentManifestDigest"], hashlib.sha256(MANIFEST).hexdigest())
        self.assertEqual(document["contentDigest"], lm.content_digest(document["libraryReleaseTag"], document["components"]))

    def test_the_file_is_exactly_its_canonical_form(self):
        data = make()
        self.assertEqual(data, lm.canonical(json.loads(data)))

    def test_the_issuer_refuses_a_lifetime_over_30_days(self):
        with self.assertRaises(ValueError):
            make(lifetime=timedelta(days=31))
        make(lifetime=timedelta(days=30))

    def test_unknown_missing_and_mistyped_fields_are_refused(self):
        good = json.loads(make())
        cases = [dict(good, extra=1), {k: v for k, v in good.items() if k != "notAfter"},
                 dict(good, schemaVersion=2), dict(good, sequence=True), dict(good, sequence=0),
                 dict(good, issuedAt="2026-12-08 12:00:00"), dict(good, components={}),
                 dict(good, contentDigest="A" * 64), dict(good, appSha256sumsDigest="x")]
        for case in cases:
            rejected(self, "malformed", lambda: lm.parse_document(json.dumps(case).encode()))

    def test_a_non_canonical_file_is_refused(self):
        good = json.loads(make())
        rejected(self, "malformed", lambda: lm.parse_document(json.dumps(good, indent=1).encode()))
        rejected(self, "malformed", lambda: lm.parse_document(b"not json"))
        rejected(self, "malformed", lambda: lm.parse_document(b"x" * (lm.MAX_DOCUMENT_BYTES + 1)))


class OrderingRules(unittest.TestCase):
    def state_after(self, data, **kw):
        return evaluate(data, **kw).state

    def test_first_document_is_accepted_and_recorded(self):
        verdict = evaluate(make(sequence=7))
        self.assertEqual((verdict.result, verdict.kind, verdict.freshness), ("accepted", "first", "fresh"))
        self.assertTrue(verdict.allow_automatic_update)
        self.assertEqual(verdict.state["sequence"], 7)
        self.assertEqual(verdict.state["highWaterIssuedAt"], "2026-12-08T12:00:00Z")

    def test_lower_sequence_is_a_rollback(self):
        state = self.state_after(make(sequence=7))
        rejected(self, "rollback", lambda: evaluate(make(sequence=6), state))

    def test_same_sequence_different_document_is_equivocation(self):
        state = self.state_after(make(sequence=7))
        rejected(self, "equivocation", lambda: evaluate(make(sequence=7, tag="v43-20261207000000"), state))

    def test_renewal_in_place_with_the_same_sequence_is_equivocation(self):
        state = self.state_after(make(sequence=7))
        later = NOW + timedelta(days=9)
        rejected(self, "equivocation", lambda: evaluate(make(sequence=7, issued=later), state, now=later))

    def test_rereading_the_same_document_changes_nothing(self):
        data = make(sequence=7)
        state = self.state_after(data)
        verdict = evaluate(data, state, now=NOW + timedelta(days=1))
        self.assertEqual((verdict.kind, verdict.state), ("unchanged", state))

    def test_renewal_is_a_higher_sequence_with_the_same_content(self):
        state = self.state_after(make(sequence=7))
        later = NOW + timedelta(days=10)
        verdict = evaluate(make(sequence=8, issued=later), state, now=later)
        self.assertEqual(verdict.kind, "renewal")
        self.assertEqual(verdict.state["sequence"], 8)
        self.assertEqual(verdict.state["notAfter"], "2027-01-01T12:00:00Z")
        self.assertEqual(verdict.state["contentDigest"], state["contentDigest"])

    def test_new_content_needs_a_higher_sequence_and_updates_everything(self):
        state = self.state_after(make(sequence=7))
        verdict = evaluate(make(sequence=8, tag="v43-20261207000000"), state)
        self.assertEqual(verdict.kind, "update")
        self.assertNotEqual(verdict.state["contentDigest"], state["contentDigest"])

    def test_gaps_in_the_sequence_are_fine(self):
        state = self.state_after(make(sequence=7))
        self.assertEqual(evaluate(make(sequence=900), state).kind, "renewal")

    def test_the_built_in_floor_rejects_a_first_install_below_it(self):
        rejected(self, "below-floor", lambda: evaluate(make(sequence=4), None, minimum_sequence=5))
        self.assertEqual(evaluate(make(sequence=5), None, minimum_sequence=5).result, "accepted")

    def test_a_rejection_never_changes_the_stored_state(self):
        state = self.state_after(make(sequence=7))
        before = json.dumps(state, sort_keys=True)
        for data in (make(sequence=6), make(sequence=7, tag="v43-20261207000000")):
            with self.assertRaises(lm.Rejected):
                evaluate(data, state)
        self.assertEqual(json.dumps(state, sort_keys=True), before)


class ClockAndExpiry(unittest.TestCase):
    def test_issued_more_than_24_hours_ahead_is_refused(self):
        rejected(self, "future-issued-at", lambda: evaluate(make(issued=NOW + timedelta(hours=25))))
        self.assertEqual(evaluate(make(issued=NOW + timedelta(hours=23))).result, "accepted")

    def test_a_lifetime_over_30_days_is_refused_by_the_verifier(self):
        data = lm.canonical(dict(json.loads(make()), notAfter="2027-01-20T12:00:00Z"))
        rejected(self, "lifetime", lambda: evaluate(data))
        data = lm.canonical(dict(json.loads(make()), notAfter="2026-12-08T12:00:00Z"))
        rejected(self, "lifetime", lambda: evaluate(data))

    def test_an_expired_document_is_ignored_online_and_state_is_kept(self):
        data = make(sequence=7)
        late = NOW + timedelta(days=15)
        verdict = evaluate(data, None, now=late)
        self.assertEqual((verdict.result, verdict.code), ("ignored", "expired"))
        self.assertFalse(verdict.allow_automatic_update)
        self.assertIsNone(verdict.state)
        state = evaluate(data).state
        self.assertIsNone(evaluate(data, state, now=late).state)

    def test_an_untrusted_clock_set_back_cannot_revive_an_expired_document(self):
        old = make(sequence=7)
        state = evaluate(old).state
        newer = NOW + timedelta(days=20)
        later = evaluate(make(sequence=8, issued=newer, tag="v43-20261207000000"), state, now=newer).state
        clock_back = NOW  # the untrusted clock says "day 0" although a day-20 document was accepted
        verdict = evaluate(make(sequence=8, issued=newer, tag="v43-20261207000000"), later, now=clock_back)
        self.assertEqual(verdict.kind, "unchanged")
        # expiry is judged against max(clock, high-water mark), so a never-seen older document stays expired
        fresh_old = make(sequence=9, issued=NOW, tag="v44-20261201000000")
        verdict = evaluate(fresh_old, later, now=clock_back)
        self.assertEqual((verdict.result, verdict.code), ("ignored", "expired"))

    def test_offline_never_claims_freshness(self):
        verdict = evaluate(make(), offline=True)
        self.assertEqual((verdict.result, verdict.freshness), ("accepted", "unverified-offline"))
        self.assertFalse(verdict.allow_automatic_update)
        self.assertIsNone(verdict.warning)

    def test_offline_expired_is_used_with_a_stale_warning_and_still_advances_state(self):
        data = make(sequence=7)
        verdict = evaluate(data, None, now=NOW + timedelta(days=40), offline=True)
        self.assertEqual((verdict.result, verdict.freshness), ("accepted", "stale-offline"))
        self.assertFalse(verdict.allow_automatic_update)
        self.assertIn("may not be current", verdict.warning)
        self.assertEqual(verdict.state["sequence"], 7)

    def test_offline_still_applies_rollback_protection(self):
        state = evaluate(make(sequence=7)).state
        rejected(self, "rollback", lambda: evaluate(make(sequence=6), state, offline=True))


class Planning(unittest.TestCase):
    def latest(self, sequence=5, issued=NOW):
        return json.loads(make(sequence=sequence, issued=issued))

    def test_no_latest_document_means_the_first_issue(self):
        plan = lm.plan_issue(None, "d" * 64, NOW, ledger_is_empty=True)
        self.assertEqual((plan.issue, plan.sequence, plan.reason), (True, 1, "first"))

    def test_an_unverifiable_latest_is_a_loud_failure_not_a_guess(self):
        with self.assertRaises(ValueError):
            lm.plan_issue(None, "d" * 64, NOW, ledger_is_empty=False)

    def test_nothing_to_do_while_content_is_unchanged_and_the_window_is_young(self):
        latest = self.latest()
        plan = lm.plan_issue(latest, latest["contentDigest"], NOW + timedelta(days=8))
        self.assertFalse(plan.issue)

    def test_renew_when_less_than_a_third_of_the_window_remains(self):
        latest = self.latest()
        plan = lm.plan_issue(latest, latest["contentDigest"], NOW + timedelta(days=9, hours=1))
        self.assertEqual((plan.issue, plan.sequence, plan.reason), (True, 6, "renewal"))

    def test_changed_content_is_issued_at_once(self):
        latest = self.latest(sequence=118)
        plan = lm.plan_issue(latest, "e" * 64, NOW)
        self.assertEqual((plan.issue, plan.sequence, plan.reason), (True, 119, "content"))

    def test_an_expired_latest_is_renewed(self):
        latest = self.latest()
        plan = lm.plan_issue(latest, latest["contentDigest"], NOW + timedelta(days=30))
        self.assertEqual((plan.issue, plan.reason), (True, "renewal"))

    def test_allocation_skips_burnt_tags(self):
        self.assertEqual(lm.next_sequence(5, [3, 6, 9]), 10)
        self.assertEqual(lm.next_sequence(None, []), 1)
        self.assertEqual(lm.next_sequence(12, [3]), 13)


def run(args, **kw):
    return subprocess.run(args, capture_output=True, text=True, **kw)


def new_keys(base, name, *extra):
    result = run([BASH, str(SCRIPTS / "new_openpgp_keys.sh"), "--test", "--out", str(base / name), *extra])
    assert result.returncode == 0, result.stderr
    text = (base / name / "fingerprints.txt").read_text()
    return (base / name, re.search(r"primary key\s+(\w+)", text).group(1), re.search(r"signing key\s+(\w+)", text).group(1))


@unittest.skipUnless(HAVE_GPG, "bash and gpg are required")
class SignatureChain(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        base = Path(cls.tmp.name)
        cls.keys, cls.primary, cls.subkey = new_keys(base, "keys", "--subkey-expiry", "10y")
        cls.other, cls.other_primary, _ = new_keys(base, "other", "--subkey-expiry", "10y")
        cls.short, cls.short_primary, _ = new_keys(base, "short", "--subkey-expiry", "2d")

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def setUp(self):
        self.work = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.work, ignore_errors=True)
        self.release = self.work / "release"
        self.release.mkdir()
        (self.release / A.LEGACY_MANIFEST).write_bytes(MANIFEST)
        (self.release / "otzaria-windows.zip").write_bytes(b"zip")
        records = [A.Asset(p.name, p.stat().st_size, S.sha256_file(p)) for p in self.release.iterdir()]
        (self.release / A.SUMS_NAME).write_bytes(S.build_sums(records).encode())
        self.sign(self.release / A.SUMS_NAME)
        shutil.copy(self.keys / A.SIGNING_KEY_NAME, self.release / A.SIGNING_KEY_NAME)
        self.sums = (self.release / A.SUMS_NAME).read_bytes()
        self.document = self.work / lm.METADATA_NAME

    def sign(self, path, keys=None, primary=None, **extra):
        keys = keys or self.keys
        provider = OpenPgpProvider({"authorizedFingerprints": [primary or self.primary],
                                    "secretKey": (keys / "release-signing-subkey.secret.asc").read_text(),
                                    "passphrase": "", **extra})
        try:
            provider.sign(path)
        finally:
            provider.cleanup()

    def issue(self, sequence=5, keys=None, primary=None, **kw):
        data = lm.build_document(app_tag=APP, sums=self.sums, manifest=MANIFEST, sequence=sequence,
                                 issued_at=kw.pop("issued", NOW), library_release_tag="v42-20261206004418",
                                 components=COMPONENTS, **kw)
        self.document.write_bytes(data)
        self.sign(self.document, keys, primary)
        shutil.copy((keys or self.keys) / A.SIGNING_KEY_NAME, self.work / "document-key.asc")

    def verify(self, state=None, **kw):
        args = dict(document=self.document, key_file=self.work / "document-key.asc",
                    sums=self.release / A.SUMS_NAME, sums_key_file=self.release / A.SIGNING_KEY_NAME,
                    manifest=self.release / A.LEGACY_MANIFEST, app_tag=APP, library_tag=LIBRARY, state=state, now=NOW,
                    pinned=[self.primary])
        args.update(kw)
        return lm.verify_files(**args)

    def test_a_signed_document_verifies_against_the_permanent_release(self):
        self.issue()
        verdict = self.verify()
        self.assertEqual((verdict.result, verdict.kind, verdict.freshness), ("accepted", "first", "fresh"))

    def test_a_missing_or_tampered_document_signature_is_refused(self):
        self.issue()
        (self.work / (lm.METADATA_NAME + ".asc")).unlink()
        rejected(self, "bad-signature", self.verify)
        self.issue()
        self.document.write_bytes(self.document.read_bytes().replace(b"v42", b"v99"))
        rejected(self, "bad-signature", self.verify)

    def test_a_key_that_is_not_pinned_is_refused(self):
        self.issue(keys=self.other, primary=self.other_primary)
        rejected(self, "bad-signature", self.verify)

    def test_a_revoked_signing_subkey_is_refused(self):
        self.issue()
        rejected(self, "bad-signature", lambda: self.verify(revoked_subkeys=[self.subkey]))

    def test_a_document_of_another_application_release_is_a_replay(self):
        self.issue()
        rejected(self, "wrong-app-release", lambda: self.verify(app_tag="0.9.98.4+810"))

    def test_a_valid_document_for_another_installed_library_is_refused(self):
        self.issue()
        rejected(self, "wrong-library-release", lambda: self.verify(library_tag="v43-20261207000000"))

    def test_a_document_bound_to_other_checksums_is_refused(self):
        self.issue()
        other = self.work / "other-sums"
        other.mkdir()
        shutil.copy(self.release / A.SUMS_NAME, other / A.SUMS_NAME)
        (other / A.SUMS_NAME).write_bytes(self.sums + b"b" * 64 + b"  extra.zip\n")
        self.sign(other / A.SUMS_NAME)
        rejected(self, "wrong-sums", lambda: self.verify(sums=other / A.SUMS_NAME))

    def test_a_permanent_manifest_that_differs_from_the_bound_digest_is_refused(self):
        self.issue()
        (self.release / A.LEGACY_MANIFEST).write_bytes(MANIFEST + b" ")
        rejected(self, "wrong-manifest", self.verify)

    def test_a_manifest_digest_that_the_signed_checksums_do_not_list_is_refused(self):
        listed = S.parse_sums(self.sums.decode())
        self.assertIn(A.LEGACY_MANIFEST, listed)
        self.issue()
        bad = self.work / "unlisted"
        bad.mkdir()
        (bad / A.SUMS_NAME).write_bytes(b"".join(f"{d}  {n}\n".encode() for n, d in listed.items() if n != A.LEGACY_MANIFEST))
        self.sign(bad / A.SUMS_NAME)
        data = lm.build_document(app_tag=APP, sums=(bad / A.SUMS_NAME).read_bytes(), manifest=MANIFEST, sequence=5,
                                 issued_at=NOW, library_release_tag="v42-20261206004418", components=COMPONENTS)
        self.document.write_bytes(data)
        self.sign(self.document)
        rejected(self, "wrong-manifest", lambda: self.verify(sums=bad / A.SUMS_NAME))

    def test_a_content_digest_that_does_not_match_the_content_is_refused(self):
        document = json.loads(make(app=APP, sums=self.sums))
        document["libraryReleaseTag"] = "v50-20261201000000"
        self.document.write_bytes(lm.canonical(document))
        self.sign(self.document)
        shutil.copy(self.keys / A.SIGNING_KEY_NAME, self.work / "document-key.asc")
        rejected(self, "content-digest", lambda: self.verify(library_tag="v50-20261201000000"))

    def test_sums_signed_by_an_unpinned_key_are_refused(self):
        self.issue()
        self.sign(self.release / A.SUMS_NAME, self.other, self.other_primary)
        shutil.copy(self.other / A.SIGNING_KEY_NAME, self.release / A.SIGNING_KEY_NAME)
        rejected(self, "bad-signature", self.verify)

    def test_rollback_and_state_survive_through_the_file_api(self):
        self.issue(sequence=7)
        state = self.verify().state
        self.issue(sequence=6)
        rejected(self, "rollback", lambda: self.verify(state=state))

    def test_the_issuer_refuses_a_subkey_that_expires_before_notafter(self):
        data = lm.build_document(app_tag=APP, sums=self.sums, manifest=MANIFEST, sequence=5, issued_at=datetime.now(timezone.utc),
                                 library_release_tag="v42-20261206004418", components=COMPONENTS)
        self.document.write_bytes(data)
        provider = OpenPgpProvider({"authorizedFingerprints": [self.short_primary],
                                    "secretKey": (self.short / "release-signing-subkey.secret.asc").read_text(), "passphrase": ""})
        try:
            with self.assertRaisesRegex(ValueError, "expires before"):
                lm.sign_document(self.document, provider, not_after=datetime.now(timezone.utc) + timedelta(days=14))
            lm.sign_document(self.document, provider, not_after=datetime.now(timezone.utc) + timedelta(days=1))
        finally:
            provider.cleanup()
        self.assertTrue((self.work / (lm.METADATA_NAME + ".asc")).is_file())

    def test_a_signed_document_with_the_normal_subkey_passes_the_issuer_check(self):
        self.issue()
        self.assertTrue((self.work / (lm.METADATA_NAME + ".asc")).is_file())

    def test_command_line_verifier_persists_state_and_reports_the_verdict(self):
        self.issue(sequence=7)
        state = self.work / "state.json"
        base = [sys.executable, "-I", str(Path(lm.__file__)), "verify", "--document", str(self.document),
                "--key-file", str(self.work / "document-key.asc"), "--sums", str(self.release / A.SUMS_NAME),
                "--sums-key-file", str(self.release / A.SIGNING_KEY_NAME),
                "--manifest", str(self.release / A.LEGACY_MANIFEST), "--app-tag", APP,
                "--library-tag", LIBRARY, "--fingerprint", self.primary,
                "--state", str(state), "--now", "2026-12-08T12:00:00Z"]
        done = run(base)
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(json.loads(done.stdout)["kind"], "first")
        self.assertEqual(json.loads(state.read_text())["releases"][lm.scope_key(APP, LIBRARY)]["sequence"], 7)
        self.issue(sequence=6)
        before = state.read_text()
        done = run(base)
        self.assertEqual(done.returncode, 1)
        self.assertEqual(json.loads(done.stdout)["code"], "rollback")
        self.assertEqual(state.read_text(), before)
        done = run(base + ["--offline"])
        self.assertEqual(json.loads(done.stdout)["code"], "rollback")


VECTORS = Path(__file__).resolve().parents[2] / "test/update/signature/fixtures/library_metadata"


@unittest.skipUnless(HAVE_GPG, "bash and gpg are required")
class SharedVectors(unittest.TestCase):
    """The same fixtures are verified by test/update/signature/library_metadata_test.dart."""

    def test_fixtures_hold_no_secret_key_material(self):
        for path in VECTORS.rglob("*"):
            if path.is_file():
                self.assertNotIn(b"PRIVATE KEY BLOCK", path.read_bytes(), path.name)

    def test_every_vector_gives_the_expected_verdict(self):
        vectors = json.loads((VECTORS / "vectors.json").read_text(encoding="utf-8"))
        self.assertGreaterEqual(len(vectors["cases"]), 25)
        for case in vectors["cases"]:
            with self.subTest(case["name"]):
                kw = dict(document=VECTORS / case["document"], key_file=VECTORS / case["key"], sums=VECTORS / case["sums"],
                          sums_key_file=VECTORS / case["sumsKey"], manifest=VECTORS / case["manifest"],
                          app_tag=case["appTag"],
                          library_tag=case.get("libraryTag") or json.loads((VECTORS / case["document"]).read_bytes())["libraryReleaseTag"],
                          pinned=[vectors["fingerprint"]], state=case["state"],
                          now=lm._parse_time(case["now"]), offline=case["offline"],
                          minimum_sequence=case["minimumSequence"], revoked_subkeys=case["revokedSubkeys"])
                expect = case["expect"]
                if expect["result"] == "rejected":
                    rejected(self, expect["code"], lambda: lm.verify_files(**kw))
                    continue
                actual = lm.verify_files(**kw).as_json()
                for key, value in expect.items():
                    self.assertEqual(actual[key], value, key)


if __name__ == "__main__":
    unittest.main()
