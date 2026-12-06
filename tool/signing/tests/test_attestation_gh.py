"""A REAL GitHub Artifact Attestation, verified by the real GitHub CLI, fully offline.

The fixtures are the attestation GitHub issued in a real run of signing_e2e_validation.yml (public repository,
Sigstore public-good instance) for the file `SHA256SUMS` next to it (`gh attestation download`), the Sigstore
trusted root of that time (JSON lines, for `gh --custom-trusted-root`) and `gh-verify-output.json`, what
`gh attestation verify --format json` printed for it.

`gh attestation verify` does ALL the cryptography (DSSE signature, Fulcio chain, transparency log, repo / workflow /
commit / ref policy); the gate's only extra job is the identity of the RUN, checked on gh's output. Both halves are
tested here: with gh (skipped, loudly, when gh is not installed; OTZARIA_REQUIRE_GH=1 turns the skip into a
failure, which is what CI sets) and without gh, on the recorded output.

Negative cases are built by mutating the REAL bundle (payload, signature, certificate, log proof) and by asking
for a different origin than the one that really signed it."""
import base64
import copy
import hashlib
import json
import os
import shutil
import tempfile
import unittest
from pathlib import Path

from signing.common.provider import SigningError
from signing.release import gate as G
from signing.release.github_api import GitHub, bundle_file_name

FIXTURES = Path(__file__).resolve().parent / "fixtures" / "attestation"
META = json.loads((FIXTURES / "expected.json").read_text(encoding="utf-8"))
SUMS = FIXTURES / "SHA256SUMS"
SUMS_SHA = hashlib.sha256(SUMS.read_bytes()).hexdigest()
RECORDED = json.loads((FIXTURES / "gh-verify-output.json").read_text(encoding="utf-8"))

IDENTITY = dict(
    repository=META["repository"], workflow_path=META["workflow"], allowed_refs=[META["ref"]],
    trigger_commit=META["commit"], run_id=META["runId"], repository_id=META["repositoryId"],
)


def gh_works() -> bool:
    return shutil.which("gh") is not None


class RecordedOutputTest(unittest.TestCase):
    """What the gate adds to gh, on the recorded real output (no gh needed)."""

    def problem(self, item=None, **override):
        return G.attestation_identity_problem(RECORDED[0] if item is None else item, **{**IDENTITY, **override})

    def test_the_real_output_matches_its_own_origin(self):
        self.assertIsNone(self.problem())
        self.assertIsNone(self.problem(run_attempt=3))  # attempts 1..3 of the run are fine, this one was attempt 1

    def test_the_real_output_is_refused_for_any_other_origin(self):
        for name, change in {
            "repository": dict(repository="Otzaria/otzaria"),
            "repository id": dict(repository_id="123456"),
            "workflow": dict(workflow_path=".github/workflows/build-and-announce.yml"),
            "ref": dict(allowed_refs=["refs/heads/dev", "refs/heads/main"]),
            "no ref allowed": dict(allowed_refs=[]),
            "commit": dict(trigger_commit="0" * 40),
            "run": dict(run_id="1"),
        }.items():
            with self.subTest(name):
                self.assertIsNotNone(self.problem(**change))

    def test_the_real_output_names_exactly_the_attested_files(self):
        subjects = G.attested_subjects(RECORDED[0])
        self.assertIn(("SHA256SUMS", SUMS_SHA), subjects)
        self.assertIn(("SHA256SUMS.asc", "bd43f37ae8008582d40144d265e98ce2bb5ac7fcf0af17e28e63c31db3383ec0"), subjects)
        self.assertNotIn(("SHA256SUMS", "f" * 64), subjects)
        self.assertNotIn(("other.zip", SUMS_SHA), subjects)

    def test_a_tampered_verification_result_is_refused(self):
        def mutated(edit):
            item = copy.deepcopy(RECORDED[0])
            edit(item["verificationResult"])
            return item

        for name, edit in {
            "run uri": lambda r: r["signature"]["certificate"].update(runInvocationURI=r["signature"]["certificate"]["runInvocationURI"].replace(META["runId"], "1")),
            "predicate type": lambda r: r["statement"].update(predicateType="https://example.com/other"),
            "statement commit": lambda r: r["statement"]["predicate"]["buildDefinition"]["resolvedDependencies"][0]["digest"].update(gitCommit="0" * 40),
            "statement run": lambda r: r["statement"]["predicate"]["runDetails"]["metadata"].update(invocationId="https://github.com/x/y/actions/runs/1/attempts/1"),
            "no certificate": lambda r: r["signature"].pop("certificate"),
            "no statement": lambda r: r.pop("statement"),
        }.items():
            with self.subTest(name):
                self.assertIsNotNone(self.problem(mutated(edit)))
        self.assertIsNotNone(self.problem({}))
        self.assertIsNotNone(self.problem("garbage"))  # type: ignore[arg-type]


class RealGhTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if not gh_works():
            if os.environ.get("OTZARIA_REQUIRE_GH") == "1":
                raise AssertionError("OTZARIA_REQUIRE_GH=1 but the GitHub CLI (gh) is not installed")
            raise unittest.SkipTest("the GitHub CLI (gh) is not installed: these tests prove the real verification and run in CI")
        cls.tmp = tempfile.TemporaryDirectory()
        cls.base = Path(cls.tmp.name)
        cls.bundle_text = (FIXTURES / "bundle.jsonl").read_text(encoding="utf-8")
        cls.root = FIXTURES / "trusted_root.jsonl"
        cls.sums = cls.base / "SHA256SUMS"
        cls.sums.write_bytes(SUMS.read_bytes())
        os.environ.setdefault("GODEBUG", "x509negativeserial=1")  # NetFree-filtered networks only; harmless elsewhere

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def github(self, bundle_text=None, repository=None):
        directory = Path(tempfile.mkdtemp(dir=self.base))
        (directory / bundle_file_name(SUMS_SHA)).write_text(self.bundle_text if bundle_text is None else bundle_text, encoding="utf-8", newline="\n")
        return GitHub(repository or META["repository"], "1", retry_budget=0, bundle_dir=directory, trusted_root=self.root)

    def verify(self, github=None, **override):
        flags = dict(workflow=META["workflow"], source_digest=META["commit"], source_ref=META["ref"],
                     predicate_type=G.PROVENANCE_TYPE)
        flags.update(override)
        return (github or self.github()).verify_attestations(self.sums, **flags)

    def mutated(self, edit):
        bundle = json.loads(self.bundle_text)
        edit(bundle)
        return json.dumps(bundle, separators=(",", ":")) + "\n"

    def test_the_real_attestation_verifies_and_matches_the_run(self):
        results = self.verify()
        self.assertEqual(len(results), 1)
        self.assertIsNone(G.attestation_identity_problem(results[0], **IDENTITY))
        self.assertIn(("SHA256SUMS", SUMS_SHA), G.attested_subjects(results[0]))

    def test_the_fixture_really_is_what_it_claims(self):
        bundle = json.loads(self.bundle_text)
        self.assertEqual(bundle["dsseEnvelope"]["payloadType"], "application/vnd.in-toto+json")
        statement = json.loads(base64.b64decode(bundle["dsseEnvelope"]["payload"]))
        self.assertEqual(statement["predicateType"], G.PROVENANCE_TYPE)
        self.assertIn({"name": "SHA256SUMS", "digest": {"sha256": SUMS_SHA}}, statement["subject"])
        self.assertTrue(bundle["verificationMaterial"]["tlogEntries"], "a transparency-log entry is part of the bundle")

    # ---- a VALID attestation from the wrong origin is refused by gh itself ----------------------------------
    def test_a_valid_attestation_for_another_repository_is_refused(self):
        with self.assertRaises(SigningError):
            self.verify(self.github(repository="Otzaria/otzaria"))

    def test_a_valid_attestation_from_another_workflow_is_refused(self):
        with self.assertRaises(SigningError):
            self.verify(workflow=".github/workflows/build-and-announce.yml")

    def test_a_valid_attestation_for_another_commit_or_ref_is_refused(self):
        with self.assertRaises(SigningError):
            self.verify(source_digest="0" * 40)
        with self.assertRaises(SigningError):
            self.verify(source_ref="refs/heads/dev")

    def test_a_valid_attestation_of_another_predicate_type_is_refused(self):
        with self.assertRaises(SigningError):
            self.verify(predicate_type="https://example.com/other")

    def test_an_attestation_does_not_vouch_for_another_file(self):
        other = self.base / "OTHER"
        other.write_bytes(SUMS.read_bytes() + b"\n# changed after upload\n")
        directory = Path(tempfile.mkdtemp(dir=self.base))
        (directory / bundle_file_name(hashlib.sha256(other.read_bytes()).hexdigest())).write_text(self.bundle_text, encoding="utf-8", newline="\n")
        github = GitHub(META["repository"], "1", retry_budget=0, bundle_dir=directory, trusted_root=self.root)
        with self.assertRaises(SigningError):
            github.verify_attestations(other, workflow=META["workflow"], source_digest=META["commit"],
                                       source_ref=META["ref"], predicate_type=G.PROVENANCE_TYPE)

    # ---- a damaged attestation is refused (the cryptography) ------------------------------------------------
    def test_a_modified_payload_is_refused(self):
        def edit(bundle):
            statement = json.loads(base64.b64decode(bundle["dsseEnvelope"]["payload"]))
            statement["subject"][0]["digest"]["sha256"] = "f" * 64
            bundle["dsseEnvelope"]["payload"] = base64.b64encode(json.dumps(statement).encode()).decode()

        with self.assertRaises(SigningError):
            self.verify(self.github(self.mutated(edit)))

    def test_a_corrupted_signature_is_refused(self):
        def edit(bundle):
            signature = bytearray(base64.b64decode(bundle["dsseEnvelope"]["signatures"][0]["sig"]))
            signature[10] ^= 0xFF
            bundle["dsseEnvelope"]["signatures"][0]["sig"] = base64.b64encode(bytes(signature)).decode()

        with self.assertRaises(SigningError):
            self.verify(self.github(self.mutated(edit)))

    def test_a_damaged_certificate_is_refused(self):
        def edit(bundle):
            cert = bytearray(base64.b64decode(bundle["verificationMaterial"]["certificate"]["rawBytes"]))
            cert[len(cert) // 2] ^= 0x01
            bundle["verificationMaterial"]["certificate"]["rawBytes"] = base64.b64encode(bytes(cert)).decode()

        with self.assertRaises(SigningError):
            self.verify(self.github(self.mutated(edit)))

    def test_a_bundle_without_a_transparency_log_proof_is_refused(self):
        with self.assertRaises(SigningError):
            self.verify(self.github(self.mutated(lambda b: b["verificationMaterial"].update(tlogEntries=[]))))

    def test_a_bundle_whose_log_entry_was_altered_is_refused(self):
        def edit(bundle):
            entry = bundle["verificationMaterial"]["tlogEntries"][0]
            entry["logIndex"] = str(int(entry["logIndex"]) + 1)

        with self.assertRaises(SigningError):
            self.verify(self.github(self.mutated(edit)))

    def test_garbage_is_refused_not_a_crash(self):
        for garbage in ("{}\n", '{"mediaType":"x"}\n', "not json\n", ""):
            with self.subTest(garbage):
                with self.assertRaises(SigningError):
                    self.verify(self.github(garbage))

    def test_several_attestations_one_good_is_enough_and_all_bad_is_not(self):
        bad = self.mutated(lambda b: b["dsseEnvelope"]["signatures"][0].update(sig=base64.b64encode(b"x" * 64).decode())).strip()
        good = self.bundle_text.strip()
        results = self.verify(self.github("\n".join([bad, good, bad]) + "\n"))
        self.assertEqual(len(results), 1, "gh returns only the attestations that verified")
        with self.assertRaises(SigningError):
            self.verify(self.github("\n".join([bad, bad]) + "\n"))

    def test_the_whole_gate_check_accepts_the_real_attestation_end_to_end(self):
        directory = self.base / "record"
        directory.mkdir(exist_ok=True)
        record = directory / "uploaded-assets.json"
        subjects = sorted(G.attested_subjects(RECORDED[0]))
        # a record that lists exactly the files this attestation names (the record file itself is not one of them,
        # so the attestation correctly does NOT cover it: that is the finding the gate must report)
        record.write_text(json.dumps([{"name": n, "size": 1, "sha256": d} for n, d in subjects]))
        record_sha = hashlib.sha256(record.read_bytes()).hexdigest()
        findings = G.check_attestations(
            [record], lambda path, **kw: self.verify(), repository=META["repository"], ref=META["ref"],
            trigger_commit=META["commit"], run_id=META["runId"], repository_id=META["repositoryId"],
            workflow_path=META["workflow"], validation=True,
        )
        self.assertEqual([f.check for f in findings], ["attestation-invalid"])
        self.assertIn("does not cover every subject", findings[0].message)
        self.assertNotIn(("uploaded-assets.json", record_sha), G.attested_subjects(RECORDED[0]))


if __name__ == "__main__":
    unittest.main()


class ExportNamingTest(unittest.TestCase):
    """`gh attestation download` names its file after the digest, and the name differs between gh versions and
    systems (`sha256:<hex>.jsonl`, `sha256-<hex>.jsonl`). The export must find it whatever it is called."""

    def export(self, written_name, returncode=0):
        from unittest import mock
        import subprocess as sp
        record = Path(tempfile.mkdtemp()) / "uploaded-assets.json"
        record.write_text('[{"name":"a","size":1,"sha256":"00"}]', encoding="utf-8")
        digest = hashlib.sha256(record.read_bytes()).hexdigest()
        out = Path(tempfile.mkdtemp()) / "bundles"

        def fake_run(args, **kwargs):
            if written_name:
                (Path(kwargs["cwd"]) / written_name.format(digest=digest)).write_text("{}", encoding="utf-8")
            return sp.CompletedProcess(args, returncode, b"", b"")

        with mock.patch("signing.release.github_api.subprocess.run", fake_run):
            return GitHub("o/r", "1").export_attestations(record, out), digest

    def test_the_canonical_name_is_kept(self):
        path, digest = self.export("sha256-{digest}.jsonl")
        self.assertEqual(path.name, bundle_file_name(digest))

    def test_another_spelling_of_the_name_is_renamed_to_the_canonical_one(self):
        path, digest = self.export("sha256_{digest}.jsonl")
        self.assertEqual(path.name, bundle_file_name(digest))
        self.assertTrue(path.is_file())

    def test_a_missing_file_is_an_error(self):
        with self.assertRaises(SigningError):
            self.export(None)
