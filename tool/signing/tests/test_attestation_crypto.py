"""Cryptographic verification of a REAL GitHub Artifact Attestation, fully offline.

The fixture is the attestation GitHub issued in a real run of signing_e2e_validation.yml (public
repository, Sigstore public-good instance) for the file `SHA256SUMS` next to it, plus the Sigstore
trusted root that the verifier fetched through TUF in that run. Everything below is verified by the
`sigstore` library: DSSE signature, Fulcio certificate chain, transparency-log proof, and the
OIDC identity extensions of the certificate -- not by decoding the payload and reading JSON.

Negative cases are built by mutating the REAL bundle (payload, signature, certificate, log proof)
and by expecting a different origin than the one that really signed it.
"""
import base64
import copy
import hashlib
import json
import unittest
from pathlib import Path

from signing.release import attestation as AT

FIXTURES = Path(__file__).resolve().parent / "fixtures" / "attestation"

try:
    import sigstore  # noqa: F401

    HAVE_SIGSTORE = True
except ImportError:  # pragma: no cover
    HAVE_SIGSTORE = False


@unittest.skipUnless(HAVE_SIGSTORE, "the 'sigstore' package is not installed (pip install --require-hashes -r tool/signing/requirements-attest.txt); these tests prove the cryptographic verification and must run in CI")
class RealAttestationTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        meta = json.loads((FIXTURES / "expected.json").read_text(encoding="utf-8"))
        cls.meta = meta
        cls.sums = (FIXTURES / "SHA256SUMS").read_bytes()
        cls.sha = hashlib.sha256(cls.sums).hexdigest()
        response = json.loads((FIXTURES / "attestation-api-response.json").read_text(encoding="utf-8"))
        cls.bundle = AT.bundles_from_api_response(response)[0]
        cls.verifier = AT.make_verifier(FIXTURES / "trusted_root.json")

    def expected(self, **override):
        base = dict(
            repository=self.meta["repository"], workflow_path=self.meta["workflow"], allowed_refs=[self.meta["ref"]],
            trigger_commit=self.meta["commit"], run_id=self.meta["runId"], repository_id=self.meta["repositoryId"],
        )
        base.update(override)
        return AT.Expected(**base)

    def verify(self, bundle=None, *, sha=None, name="SHA256SUMS", **override):
        return AT.verify_bundle(bundle if bundle is not None else self.bundle, name, sha or self.sha, self.expected(**override), self.verifier)

    # ---- the real attestation verifies ----------------------------------------------------------------
    def test_the_real_attestation_verifies_completely(self):
        self.assertIsNone(self.verify())

    def test_the_fixture_really_is_what_it_claims(self):
        self.assertEqual(self.bundle["dsseEnvelope"]["payloadType"], "application/vnd.in-toto+json")
        statement = json.loads(base64.b64decode(self.bundle["dsseEnvelope"]["payload"]))
        self.assertEqual(statement["predicateType"], "https://slsa.dev/provenance/v1")
        self.assertIn({"name": "SHA256SUMS", "digest": {"sha256": self.sha}}, statement["subject"])
        self.assertTrue(self.bundle["verificationMaterial"]["tlogEntries"], "a transparency-log entry is part of the bundle")

    def test_a_later_attempt_of_the_same_run_is_accepted_and_an_earlier_one_is_not_assumed(self):
        self.assertIsNone(self.verify(run_attempt=3))

    # ---- a VALID attestation from the wrong origin is refused (the identity policy) ----------------------
    def test_a_valid_attestation_for_another_repository_is_refused(self):
        self.assertIn("signature/identity check failed", self.verify(repository="Otzaria/otzaria"))

    def test_a_valid_attestation_for_another_repository_id_is_refused(self):
        self.assertIn("identity", self.verify(repository_id="123456"))

    def test_a_valid_attestation_from_another_workflow_is_refused(self):
        self.assertIn("identity", self.verify(workflow_path=".github/workflows/build-and-announce.yml"))

    def test_a_valid_attestation_from_another_ref_is_refused(self):
        self.assertIn("identity", self.verify(allowed_refs=["refs/heads/dev", "refs/heads/main"]))
        self.assertIn("no ref is allowed", self.verify(allowed_refs=[]))

    def test_a_valid_attestation_for_another_commit_is_refused(self):
        self.assertIn("identity", self.verify(trigger_commit="0" * 40))

    def test_a_valid_attestation_from_another_run_is_refused(self):
        self.assertIn("identity", self.verify(run_id="1"))

    def test_a_valid_attestation_from_a_self_hosted_runner_expectation_is_refused(self):
        self.assertIn("identity", self.verify(runner_environment="self-hosted"))

    def test_a_valid_attestation_names_exactly_one_file(self):
        self.assertIn("subject name/digest", self.verify(sha="f" * 64))
        self.assertIn("subject name/digest", self.verify(name="otzaria-windows.zip"))

    # ---- a damaged attestation is refused (the cryptography) ----------------------------------------------
    def mutated(self, edit):
        bundle = copy.deepcopy(self.bundle)
        edit(bundle)
        return bundle

    def test_a_modified_payload_is_refused(self):
        def edit(b):
            statement = json.loads(base64.b64decode(b["dsseEnvelope"]["payload"]))
            statement["subject"][0]["digest"]["sha256"] = "f" * 64
            b["dsseEnvelope"]["payload"] = base64.b64encode(json.dumps(statement).encode()).decode()

        self.assertIn("signature/identity check failed", self.verify(self.mutated(edit), sha="f" * 64))

    def test_a_corrupted_signature_is_refused(self):
        def edit(b):
            sig = bytearray(base64.b64decode(b["dsseEnvelope"]["signatures"][0]["sig"]))
            sig[10] ^= 0xFF
            b["dsseEnvelope"]["signatures"][0]["sig"] = base64.b64encode(bytes(sig)).decode()

        self.assertIn("signature/identity check failed", self.verify(self.mutated(edit)))

    def test_a_damaged_certificate_is_refused(self):
        def edit(b):
            cert = bytearray(base64.b64decode(b["verificationMaterial"]["certificate"]["rawBytes"]))
            cert[len(cert) // 2] ^= 0x01
            b["verificationMaterial"]["certificate"]["rawBytes"] = base64.b64encode(bytes(cert)).decode()

        self.assertIsNotNone(self.verify(self.mutated(edit)))

    def test_a_bundle_without_a_transparency_log_proof_is_refused(self):
        def edit(b):
            b["verificationMaterial"]["tlogEntries"] = []

        self.assertIsNotNone(self.verify(self.mutated(edit)))

    def test_a_bundle_whose_log_entry_was_altered_is_refused(self):
        def edit(b):
            entry = b["verificationMaterial"]["tlogEntries"][0]
            entry["logIndex"] = str(int(entry["logIndex"]) + 1)

        self.assertIsNotNone(self.verify(self.mutated(edit)))

    def test_garbage_is_refused_not_a_crash(self):
        for garbage in ({}, {"mediaType": "x"}, {"dsseEnvelope": "nope"}, {"a": [1, 2, 3]}):
            self.assertIsNotNone(self.verify(garbage), garbage)

    def test_several_attestations_one_good_is_enough_and_all_bad_is_not(self):
        bad = self.mutated(lambda b: b["dsseEnvelope"]["signatures"][0].update(sig=base64.b64encode(b"x" * 64).decode()))
        ok, reasons = AT.verify_attestations("SHA256SUMS", self.sha, [bad, self.bundle, bad], self.expected(), self.verifier)
        self.assertTrue(ok, reasons)
        ok, reasons = AT.verify_attestations("SHA256SUMS", self.sha, [bad, bad], self.expected(), self.verifier)
        self.assertFalse(ok)
        self.assertTrue(reasons)
        ok, reasons = AT.verify_attestations("SHA256SUMS", self.sha, [], self.expected(), self.verifier)
        self.assertEqual((ok, reasons), (False, ["no attestation"]))


if __name__ == "__main__":
    unittest.main()
