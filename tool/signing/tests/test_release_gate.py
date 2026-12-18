"""The Release Verification Gate against a realistic fake draft release.

A real signed release folder (gpg, TEST keys) is served by a fake GitHub; attestation results are mocked at the
boundary of the GitHub CLI (`gh attestation verify` does the cryptography, tested for real in
test_attestation_gh.py). The mocked results have the shape of the real `gh ... --format json` output (a real
one is tool/signing/tests/fixtures/attestation/gh-verify-output.json), so the gate's identity checks run on
the same fields. Each row of the plan's "check -> on failure" table is exercised, in both report and enforce mode."""
import hashlib
import json
import re
import shutil
import subprocess
import tempfile
import unittest
from copy import deepcopy
from unittest.mock import patch
from datetime import date
from pathlib import Path

from signing.common.provider import SigningError
from signing.providers.openpgp import OpenPgpProvider
from signing.release import assets as A
from signing.release import cli as release_cli
from signing.release import gate as G
from signing.release.github_api import GitHub
from signing.release import sums as S

SCRIPTS = Path(__file__).resolve().parent.parent / "scripts"
BASH = shutil.which("bash")
HAVE_GPG = bool(BASH and shutil.which("gpg"))

REPO = "Otzaria/otzaria"
REPO_ID = "123456789"
TAG = "1.0+5"
TRIGGER = "t" * 40
SOURCE = "s" * 40
RUN = "777"
REF = "refs/heads/dev"
WORKFLOW = G.WORKFLOW_PATH
PINNED = {"id": 42, "tag_name": TAG, "target_commitish": "dev"}


def gh_result(subjects, *, repo=REPO, repo_id=REPO_ID, workflow=WORKFLOW, ref=REF, commit=TRIGGER, run=RUN, attempt=1,
              runner="github-hosted", issuer=G.OIDC_ISSUER, predicate=G.PROVENANCE_TYPE, statement_repo=None,
              statement_workflow=None, statement_ref=None, statement_commit=None, statement_run=None):
    """One item of `gh attestation verify --format json`: the verified certificate fields and the statement."""
    url = f"https://github.com/{repo}"
    return {
        "attestation": {"bundle": {"mediaType": "application/vnd.dev.sigstore.bundle.v0.3+json"}},
        "verificationResult": {
            "signature": {"certificate": {
                "issuer": issuer,
                "sourceRepositoryURI": url,
                "sourceRepositoryDigest": commit,
                "sourceRepositoryRef": ref,
                "sourceRepositoryIdentifier": repo_id,
                "buildSignerURI": f"{url}/{workflow}@{ref}",
                "runnerEnvironment": runner,
                "runInvocationURI": f"{url}/actions/runs/{run}/attempts/{attempt}",
            }},
            "statement": {
                "subject": [{"name": name, "digest": {"sha256": sha}} for name, sha in subjects],
                "predicateType": predicate,
                "predicate": {
                    "buildDefinition": {
                        "externalParameters": {"workflow": {
                            "repository": statement_repo or url, "path": statement_workflow or workflow, "ref": statement_ref or ref}},
                        "resolvedDependencies": [{"digest": {"gitCommit": statement_commit or commit}}],
                    },
                    "runDetails": {"metadata": {"invocationId": statement_run or f"{url}/actions/runs/{run}/attempts/{attempt}"}},
                },
            },
        },
    }


def record_subjects(path, *, with_record=True, with_evidence=True):
    """What the build job attests for one record: its assets, the record file, the job's evidence file."""
    subjects = [(a.name, a.sha256) for a in A.read_record(path)]
    if with_record:
        subjects.append((path.name, S.sha256_file(path)))
    evidence = path.parent / G.EVIDENCE_FILE
    if with_evidence and evidence.is_file():
        subjects.append((evidence.name, S.sha256_file(evidence)))
    return subjects


def verified_result(path, **kwargs):
    return gh_result(record_subjects(path), **kwargs)


class FakeGitHub:
    def __init__(self, folder: Path, extra_assets=()):
        self.folder = folder
        self.assets = []
        self.verified = {}
        for index, path in enumerate(sorted(p for p in folder.iterdir() if p.is_file())):
            digest = hashlib.sha256(path.read_bytes()).hexdigest()
            self.assets.append({"id": index + 1, "name": path.name, "size": path.stat().st_size,
                                "digest": f"sha256:{digest}", "state": "uploaded"})
        self.assets += list(extra_assets)

    def release(self):
        return {"id": 42, "tag_name": TAG, "target_commitish": "dev", "draft": True}

    def list_assets(self):
        return [dict(a) for a in self.assets]

    def download_asset(self, asset, destination):
        shutil.copy(self.folder / asset["name"], destination)

    def verify_attestations(self, path, **expected):
        return self.verified.get(path, [])


def real_assets(folder: Path):
    return [A.Asset(p.name, p.stat().st_size, hashlib.sha256(p.read_bytes()).hexdigest())
            for p in sorted(folder.iterdir()) if p.is_file() and p.name not in A.EXCLUDED_FROM_SUMS]


class PureChecksTest(unittest.TestCase):
    def test_run_policy_official_release_rules(self):
        ok = {"windows": True, "macos": True, "linux-rpm": True, "release-manifest": True}
        self.assertEqual(G.check_run_policy(event="workflow_dispatch", ref="refs/heads/dev", create_release=True, secrets_present=ok), [])
        self.assertEqual(G.check_run_policy(event="workflow_dispatch", ref="refs/tags/1.0", create_release=True, secrets_present=ok), [])
        bad_ref = G.check_run_policy(event="workflow_dispatch", ref="refs/heads/feature-x", create_release=True, secrets_present=ok)
        self.assertEqual([(f.check, f.severity) for f in bad_ref], [("run-policy", "hard")])
        missing = G.check_run_policy(event="workflow_dispatch", ref=REF, create_release=True, secrets_present=dict(ok, windows=False, **{"release-manifest": False}))
        self.assertEqual(len(missing), 2)
        self.assertEqual({f.severity for f in missing}, {"block"})  # completeness: relaxed by report mode

    def test_report_mode_never_lets_production_signing_run_from_an_unauthorised_ref(self):
        ok = {"windows": True}
        findings = G.check_run_policy(event="workflow_dispatch", ref="refs/heads/feature-x", create_release=True, secrets_present=ok)
        allowed, lines = G.decide(findings, "report")
        self.assertFalse(allowed, "report mode must not allow production signing from feature-x")
        self.assertTrue(lines[0].startswith("::error::"))

    def test_run_policy_ignores_runs_that_publish_nothing(self):
        for event, create in (("workflow_dispatch", False), ("pull_request", True), ("release", True)):
            self.assertEqual(G.check_run_policy(event=event, ref="refs/heads/whatever", create_release=create, secrets_present={"windows": False}), [])

    def test_test_keys_are_refused_in_the_official_repository_outside_validation(self):
        findings = G.check_run_policy(event="workflow_dispatch", ref=REF, create_release=False, secrets_present={},
                                      repository="Otzaria/otzaria", signing_environment="test")
        self.assertEqual([f.severity for f in findings], ["hard"])
        # ...but they are fine in a fork / test repository
        self.assertEqual(G.check_run_policy(event="workflow_dispatch", ref=REF, create_release=False, secrets_present={},
                                            repository="someone/fork", signing_environment="test"), [])

    def test_a_signing_validation_run_has_no_release_and_only_test_keys(self):
        ok = G.check_run_policy(event="workflow_dispatch", ref="refs/heads/feature-x", create_release=False, secrets_present={},
                                validation=True, repository="Otzaria/otzaria", signing_environment="test")
        self.assertEqual(ok, [], "validation may run from any ref in the official repository")
        publish = G.check_run_policy(event="workflow_dispatch", ref=REF, create_release=True, secrets_present={}, validation=True, signing_environment="test")
        self.assertEqual([f.severity for f in publish], ["hard"])
        prod = G.check_run_policy(event="workflow_dispatch", ref=REF, create_release=False, secrets_present={}, validation=True, signing_environment="production")
        self.assertEqual([f.severity for f in prod], ["hard"])
        self.assertEqual(G.check_run_policy(event="x", ref=REF, create_release=False, secrets_present={}, signing_environment="staging")[0].severity, "hard")

    def test_allowed_refs(self):
        for good in ("refs/heads/dev", "refs/heads/main", "refs/tags/1.2.3+4"):
            self.assertEqual(G.allowed_refs_for(good), [good])
        for bad in ("refs/heads/dev2", "refs/heads/x/dev", "refs/pull/5/merge", "", "dev"):
            self.assertEqual(G.allowed_refs_for(bad), [], bad)
        self.assertEqual(G.allowed_refs_for("refs/heads/anything", validation=True), ["refs/heads/anything"])

    def test_decide_report_never_blocks_enforce_blocks(self):
        findings = [G.Finding("x", "bad"), G.Finding("y", "meh", severity="warn")]
        allowed, lines = G.decide(findings, "report")
        self.assertTrue(allowed)
        self.assertTrue(all(l.startswith("::warning::") for l in lines))
        allowed, lines = G.decide(findings, "enforce")
        self.assertFalse(allowed)
        self.assertTrue(lines[0].startswith("::error::") and lines[1].startswith("::warning::"))
        self.assertTrue(G.decide([G.Finding("y", "meh", severity="warn")], "enforce")[0])
        self.assertFalse(G.decide([G.Finding("h", "no", severity="hard")], "report")[0])

    def test_signature_files_must_all_be_present(self):
        names = list(G.SIGNATURE_FILES) + ["a.zip"]
        self.assertEqual(G.check_signature_files([{"name": n} for n in names]), [])
        for missing in G.SIGNATURE_FILES:
            findings = G.check_signature_files([{"name": n} for n in names if n != missing])
            self.assertTrue(any(missing in f.message for f in findings), missing)

    def test_the_legacy_release_manifest_and_its_signature_are_mandatory(self):
        self.assertIn(A.LEGACY_MANIFEST, G.SIGNATURE_FILES)
        self.assertIn(A.LEGACY_MANIFEST + ".asc", G.SIGNATURE_FILES)

    def write_record(self, directory: Path, assets, evidence=None) -> Path:
        directory.mkdir(parents=True, exist_ok=True)
        path = directory / A.RECORD_FILE
        path.write_text(json.dumps([vars(a) for a in assets]))
        if evidence is not None:
            (directory / G.EVIDENCE_FILE).write_text(json.dumps(evidence))
        return path

    def attest(self, records, verify, **override):
        params = dict(repository=REPO, ref=REF, trigger_commit=TRIGGER, run_id=RUN)
        params.update(override)
        return G.check_attestations(records, verify, **params)

    def test_attestation_checks_the_certificate_run_and_all_subjects_in_one_result(self):
        with tempfile.TemporaryDirectory() as tmp:
            asset = A.Asset("a.zip", 1, "a" * 64)
            checksums = A.Asset(A.SUMS_NAME, 1, "c" * 64)
            path = self.write_record(Path(tmp), [asset, checksums])
            good = verified_result(path, attempt=2)
            self.assertEqual(self.attest([path], lambda *_a, **_kw: [good]), [])
            subjects = record_subjects(path)
            cases = {
                "no result": [],
                "empty result": [{}],
                "another run": [verified_result(path, run="1")],
                "run id is only a prefix": [verified_result(path, run=RUN + "8")],
                "record file is not a subject": [gh_result(record_subjects(path, with_record=False))],
                "SHA256SUMS is not a subject": [gh_result([s for s in subjects if s[0] != A.SUMS_NAME])],
                "subject under another name": [gh_result([("other.zip", asset.sha256) if s[0] == "a.zip" else s for s in subjects])],
                "subject with another digest": [gh_result([(n, "b" * 64 if n == "a.zip" else d) for n, d in subjects])],
                "two attestations each covering half": [gh_result(subjects[:1]), gh_result(subjects[1:])],
            }
            for name, results in cases.items():
                with self.subTest(name):
                    self.assertEqual(
                        [f.check for f in self.attest([path], lambda *_a, **_kw: results)], ["attestation-invalid"], name,
                    )

    def test_a_valid_attestation_of_the_wrong_origin_is_refused(self):
        """gh verified the bundle; the gate still insists it is THIS run's attestation, field by field."""
        with tempfile.TemporaryDirectory() as tmp:
            path = self.write_record(Path(tmp), [A.Asset("a.zip", 1, "a" * 64)])
            subjects = record_subjects(path)
            cases = {
                "other repository": dict(repo="evil/otzaria"),
                "other repository id": dict(repo_id="1"),
                "other workflow": dict(workflow=".github/workflows/evil.yml"),
                "other ref": dict(ref="refs/heads/feature"),
                "other commit": dict(commit="e" * 40),
                "other run": dict(run="1"),
                "a later attempt than this one": dict(attempt=4),
                "self-hosted runner": dict(runner="self-hosted"),
                "other OIDC issuer": dict(issuer="https://evil.example"),
                "other predicate": dict(predicate="https://example.com/other"),
                "statement names another repository": dict(statement_repo="https://github.com/evil/otzaria"),
                "statement names another workflow": dict(statement_workflow=".github/workflows/evil.yml"),
                "statement names another ref": dict(statement_ref="refs/heads/feature"),
                "statement names another commit": dict(statement_commit="e" * 40),
                "statement names another run": dict(statement_run=f"https://github.com/{REPO}/actions/runs/1/attempts/1"),
            }
            for name, change in cases.items():
                with self.subTest(name):
                    result = gh_result(subjects, **change)
                    findings = self.attest([path], lambda *_a, **_kw: [result], repository_id=REPO_ID, run_attempt=3)
                    self.assertEqual([f.check for f in findings], ["attestation-invalid"], name)
            ok = gh_result(subjects, attempt=3)
            self.assertEqual(self.attest([path], lambda *_a, **_kw: [ok], repository_id=REPO_ID, run_attempt=3), [])
            earlier = gh_result(subjects, attempt=1)
            self.assertEqual(self.attest([path], lambda *_a, **_kw: [earlier], repository_id=REPO_ID, run_attempt=3), [],
                             "a re-run failed jobs: attestations of earlier attempts of the run stay valid")

    def test_one_good_attestation_among_bad_ones_is_enough_in_any_position(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = self.write_record(Path(tmp), [A.Asset("a.zip", 1, "a" * 64)])
            good, bad = verified_result(path), verified_result(path, run="1")
            for results in ([bad, good], [good, bad], [bad, bad, good, bad]):
                self.assertEqual(self.attest([path], lambda *_a, **_kw: results), [])
            self.assertTrue(self.attest([path], lambda *_a, **_kw: [bad, bad]))

    def test_a_record_with_many_assets_and_records_with_one_file_name(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            many = [A.Asset(f"asset-{i:04d}.bin", i, f"{i:064x}") for i in range(1500)]
            big = self.write_record(base / "big", many)
            small = self.write_record(base / "small", [A.Asset("x.zip", 1, "d" * 64)])
            other = self.write_record(base / "other", [A.Asset("y.zip", 1, "e" * 64)])
            self.assertEqual({big.name, small.name, other.name}, {A.RECORD_FILE})  # the same name, three records
            results = {big: [verified_result(big)], small: [verified_result(small)], other: [verified_result(other)]}
            draft = [*many, A.Asset("x.zip", 1, "d" * 64), A.Asset("y.zip", 1, "e" * 64)]
            verified: dict[str, str] = {}
            self.assertEqual(self.attest(list(results), lambda path, **_kw: results[path], draft_assets=draft, verified=verified), [])
            self.assertEqual(len(verified), 1502)
            # one record's attestation missing is reported for THAT record only
            del results[small]
            findings = self.attest(list(results) + [small], lambda path, **_kw: results.get(path, []), draft_assets=draft)
            self.assertEqual(sorted(f.check for f in findings), ["attestation-invalid", "attestation-missing"])
            self.assertIn("x.zip", [f for f in findings if f.check == "attestation-missing"][0].message)

    def test_two_different_assets_with_one_sha256_are_attested_by_name(self):
        with tempfile.TemporaryDirectory() as tmp:
            same = "f" * 64
            path = self.write_record(Path(tmp), [A.Asset("one.bin", 1, same), A.Asset("two.bin", 1, same)])
            subjects = record_subjects(path)
            only_one = gh_result([s for s in subjects if s[0] != "two.bin"])
            self.assertEqual([f.check for f in self.attest([path], lambda *_a, **_kw: [only_one])], ["attestation-invalid"])
            both = verified_result(path)
            self.assertEqual(self.attest([path], lambda *_a, **_kw: [both], draft_assets=A.read_record(path)), [])

    def test_a_draft_file_that_no_verified_attestation_covers_is_found(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = self.write_record(Path(tmp), [A.Asset("a.zip", 1, "a" * 64)])
            verify = lambda *_a, **_kw: [verified_result(path)]
            ghost = A.Asset("ghost.exe", 1, "9" * 64)  # on the release, in no record
            findings = self.attest([path], verify, draft_assets=[A.Asset("a.zip", 1, "a" * 64), ghost])
            self.assertEqual([(f.check, ghost.name in f.message) for f in findings], [("attestation-missing", True)])
            # a file replaced after it was attested: same name, another digest on GitHub
            changed = A.Asset("a.zip", 1, "0" * 64)
            findings = self.attest([path], verify, draft_assets=[changed])
            self.assertEqual([f.check for f in findings], ["attestation-missing"])

    def test_gh_failures_become_findings_not_crashes(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = self.write_record(Path(tmp), [A.Asset("a.zip", 1, "a" * 64)])

            def fail(*_a, **_kw):
                raise SigningError("verifying with issuer sigstore.dev")

            findings = self.attest([path], fail)
            self.assertEqual([f.check for f in findings], ["attestation-invalid"])
            self.assertIn("verifying with issuer", findings[0].message)
            self.assertEqual(self.attest([path], fail, ref="refs/pull/1/merge")[0].message, "release workflow ran on unauthorized ref refs/pull/1/merge")

    def test_the_evidence_file_is_attested_with_its_record(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = self.write_record(Path(tmp), [A.Asset("a.exe", 1, "a" * 64)], evidence=[{"name": "a.exe"}])
            without = gh_result(record_subjects(path, with_evidence=False))
            dirs: set[Path] = set()
            findings = self.attest([path], lambda *_a, **_kw: [without], verified_dirs=dirs)
            self.assertEqual([f.check for f in findings], ["attestation-invalid"], "an unattested evidence file is a failure")
            self.assertEqual(dirs, set(), "...and its evidence is not trusted")
            self.assertEqual(self.attest([path], lambda *_a, **_kw: [verified_result(path)], verified_dirs=dirs), [])
            self.assertEqual(dirs, {path.parent})

    def test_attestation_subject_generation_hashes_nonempty_record_bytes(self):
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp)
            path = directory / A.RECORD_FILE
            path.write_bytes(b'[{"name":"a.zip","size":1,"sha256":"' + b"a" * 64 + b'"}]\r\n')
            output = directory / "subjects"
            self.assertEqual(release_cli.main(["attest-subjects", "--records", tmp, "--out", str(output)]), 0)
            self.assertEqual(S.parse_sums(output.read_text()), {"a.zip": "a" * 64, path.name: S.sha256_file(path)})
            (directory / G.EVIDENCE_FILE).write_text("[]")
            self.assertEqual(release_cli.main(["attest-subjects", "--records", tmp, "--out", str(output)]), 0)
            self.assertEqual(S.parse_sums(output.read_text()),
                             {"a.zip": "a" * 64, path.name: S.sha256_file(path), G.EVIDENCE_FILE: S.sha256_file(directory / G.EVIDENCE_FILE)})
            path.write_text("[]\n")
            self.assertEqual(release_cli.main(["attest-subjects", "--records", tmp, "--out", str(output)]), 0)
            self.assertEqual(output.read_text(), "")

    def test_required_records_list_is_the_official_matrix(self):
        names = A.required_records(windows_arm64=True)
        self.assertIn("otzaria-release-record-windows-arm64", names)
        self.assertNotIn("otzaria-release-record-windows-arm64", A.required_records(windows_arm64=False))
        for kind in ("deb", "rpm", "raw", "full"):
            for arch in ("x86_64", "aarch64"):
                self.assertIn(f"otzaria-release-record-linux-{kind}-{arch}", names)
        self.assertEqual(len(names), len(set(names)))

    def test_the_checked_in_policy_mode_is_a_known_mode(self):
        policy = json.loads((Path(G.__file__).resolve().parents[1] / "policy.json").read_text(encoding="utf-8"))
        self.assertIn(policy["enforcement"]["mode"], ("report", "enforce"))

    def test_gate_code_has_no_unreachable_duplicate_return(self):
        import ast

        tree = ast.parse(Path(G.__file__).read_text(encoding="utf-8"))
        for function in ast.walk(tree):
            if isinstance(function, ast.FunctionDef):
                for first, second in zip(function.body, function.body[1:]):
                    self.assertFalse(isinstance(first, ast.Return) and isinstance(second, ast.Return), function.name)

    def test_an_empty_required_job_record_is_a_finding(self):
        findings = G.check_required_records({"otzaria-release-record-android": []}, ["otzaria-release-record-android"])
        self.assertEqual([f.check for f in findings], ["empty-record"])
        self.assertEqual(G.check_required_records({}, ["x"])[0].check, "missing-record")
        self.assertEqual(G.check_required_records({"x": ["a"]}, ["x"]), [])

    def test_each_job_must_report_its_platform_artifacts(self):
        required = A.required_artifacts
        job = "otzaria-release-record-windows"
        self.assertEqual(G.check_required_records({job: ["otzaria-windows.zip"]}, [job], required)[0].check, "missing-artifact")
        full = {job: ["otzaria-windows.zip", "otzaria-1.0-windows-full.exe.part-001"]}
        self.assertEqual(G.check_required_records(full, [job], required), [])
        # a job that reports only a symbols file has not delivered its platform
        job = "otzaria-release-record-android"
        found = G.check_required_records({job: ["otzaria-dart-symbols-android-arm.debug"]}, [job], required)
        self.assertEqual([f.check for f in found], ["missing-artifact", "missing-artifact"], "the APK and its JSON are both required")
        real = {("deb", "x86_64"): "otzaria-1.0-linux.deb", ("deb", "aarch64"): "otzaria-1.0-linux-arm64.deb",
                ("rpm", "x86_64"): "otzaria-1.0-1.x86_64.rpm", ("rpm", "aarch64"): "otzaria-1.0-1.aarch64.rpm"}
        for kind in ("deb", "rpm"):
            for arch in ("x86_64", "aarch64"):
                job = f"otzaria-release-record-linux-{kind}-{arch}"
                self.assertEqual(G.check_required_records({job: [real[kind, arch]]}, [job], required), [], job)
                self.assertEqual(G.check_required_records({job: ["README.txt"]}, [job], required)[0].check, "missing-artifact")
        # the installer job needs the ARM64 installer exactly when ARM64 is part of the release
        job = "otzaria-release-record-windows-installer"
        contents = {job: ["otzaria-1.0-windows.exe"]}
        self.assertEqual(G.check_required_records(contents, [job], lambda r: A.required_artifacts(r, windows_arm64=False)), [])
        self.assertEqual(G.check_required_records(contents, [job], lambda r: A.required_artifacts(r, windows_arm64=True))[0].check, "missing-artifact")

    def test_deferred_index_requires_supported_complete_metadata(self):
        manifest = {"schemaVersion": 1, "installerCapabilities": {
            "deferredLibraryIndex": {"schemaVersion": 1, "installers": ["otzaria-windows-x64"]},
        }, "components": [
            {"id": "otzaria-windows-x64", "type": "application", "assets": []},
            {"id": "library-full", "type": "library", "installedBy": ["otzaria-windows-x64"], "assets": []},
        ]}
        self.assertTrue(A.allows_deferred_library_index(manifest))
        changes = [
            ("missing capability", lambda m: m.pop("installerCapabilities")),
            ("unsupported manifest", lambda m: m.update(schemaVersion=2)),
            ("boolean manifest version", lambda m: m.update(schemaVersion=True)),
            ("malformed capabilities", lambda m: m.update(installerCapabilities=[])),
            ("malformed declaration", lambda m: m["installerCapabilities"].update(deferredLibraryIndex=True)),
            ("unsupported declaration", lambda m: m["installerCapabilities"]["deferredLibraryIndex"].update(schemaVersion=2)),
            ("boolean declaration version", lambda m: m["installerCapabilities"]["deferredLibraryIndex"].update(schemaVersion=True)),
            ("no installer", lambda m: m["installerCapabilities"]["deferredLibraryIndex"].update(installers=[])),
            ("unknown installer", lambda m: m["installerCapabilities"]["deferredLibraryIndex"].update(installers=["other"])),
            ("duplicate installer", lambda m: m["installerCapabilities"]["deferredLibraryIndex"].update(installers=["otzaria-windows-x64"] * 2)),
            ("malformed installer", lambda m: m["installerCapabilities"]["deferredLibraryIndex"].update(installers=[{}])),
            ("missing installer component", lambda m: m["components"].pop(0)),
            ("missing library component", lambda m: m["components"].pop(1)),
            ("ineligible library installer", lambda m: m["components"][1].update(installedBy=[])),
            ("duplicate component", lambda m: m["components"].append(m["components"][0])),
            ("malformed component", lambda m: m["components"].append(None)),
            ("malformed assets", lambda m: m["components"][1].update(assets=[None])),
            ("declared index", lambda m: m["components"].append({"id": "library-index", "assets": []})),
            ("index type", lambda m: m["components"].append({"id": "another-index", "type": "library-index", "assets": []})),
            ("index asset", lambda m: m["components"][1]["assets"].append({"name": "otzaria-1.0-library-index.tar.zst"})),
        ]
        for label, change in changes:
            with self.subTest(label=label):
                altered = deepcopy(manifest)
                change(altered)
                self.assertFalse(A.allows_deferred_library_index(altered))
        for absent in (None, [], {}, True):
            self.assertFalse(A.allows_deferred_library_index(absent))

    def test_windows_arm64_is_only_waived_when_it_was_not_requested(self):
        for result in ("failure", "cancelled", "", "weird"):
            findings = G.check_windows_arm64(result)
            self.assertEqual([(f.check, f.severity) for f in findings], [("windows-arm64", "hard")], result)
            self.assertFalse(G.decide(findings, "report")[0])
        self.assertEqual(G.check_windows_arm64("success"), [])
        self.assertEqual(G.check_windows_arm64("skipped"), [])
        self.assertFalse(A.arm64_required("skipped"))
        self.assertTrue(A.arm64_required("success"))
        self.assertTrue(A.arm64_required("failure"))

    def test_the_tag_alone_changing_after_verification_blocks(self):
        assets = [{"name": "a.zip", "digest": "sha256:" + "a" * 64}]
        verified = {"releaseAssets": {"a.zip": "sha256:" + "a" * 64}, "release": PINNED}
        for field, value in (("tag_name", "9.9+9"), ("target_commitish", "evil-branch"), ("id", 43)):
            findings = G.recheck_release(dict(PINNED, draft=True, **{field: value}), assets, verified, expect_draft=True)
            self.assertEqual([(f.check, f.severity) for f in findings], [("release-identity", "hard")], field)
            self.assertIn(field, findings[0].message)
            self.assertFalse(G.decide(findings, "report")[0])
        unpinned = G.recheck_release(dict(PINNED, draft=True), assets, {"releaseAssets": verified["releaseAssets"]}, expect_draft=True)
        self.assertEqual([(f.check, f.severity) for f in unpinned], [("release-identity", "hard")], "a verified file without the pin proves nothing")

    def test_recheck_blocks_an_asset_replaced_added_or_removed_after_verification(self):
        verified = {"releaseAssets": {"a.zip": "sha256:" + "a" * 64, "b.zip": "sha256:" + "b" * 64}, "release": PINNED}
        same = [{"name": "a.zip", "digest": "sha256:" + "a" * 64}, {"name": "b.zip", "digest": "sha256:" + "b" * 64}]
        draft = dict(PINNED, draft=True)
        self.assertEqual(G.recheck_release(draft, same, verified, expect_draft=True), [])
        replaced = [dict(same[0], digest="sha256:" + "c" * 64), same[1]]
        added = same + [{"name": "evil.exe", "digest": "sha256:" + "d" * 64}]
        removed = same[:1]
        for assets, check in ((replaced, "asset-replaced"), (added, "asset-added"), (removed, "asset-removed")):
            findings = G.recheck_release(draft, assets, verified, expect_draft=True)
            self.assertEqual([f.check for f in findings], [check])
            self.assertEqual(findings[0].severity, "hard")
            self.assertFalse(G.decide(findings, "report")[0], "report mode must not publish a changed release either")

    def test_recheck_checks_the_state_of_the_release_and_warns_when_it_is_not_immutable(self):
        verified = {"releaseAssets": {"a.zip": "sha256:" + "a" * 64}, "release": PINNED}
        listed = [{"name": "a.zip", "digest": "sha256:" + "a" * 64}]
        self.assertEqual([f.check for f in G.recheck_release(dict(PINNED, draft=False), listed, verified, expect_draft=True)], ["release-state"])
        self.assertEqual([f.check for f in G.recheck_release(dict(PINNED, draft=True), listed, verified, expect_draft=False)], ["release-state", "immutable-release"])
        published = G.recheck_release(dict(PINNED, draft=False, immutable=True), listed, verified, expect_draft=False)
        self.assertEqual(published, [])
        warn = G.recheck_release(dict(PINNED, draft=False, immutable=False), listed, verified, expect_draft=False)
        self.assertEqual([(f.check, f.severity) for f in warn], [("immutable-release", "warn")])
        nothing = G.recheck_release(dict(PINNED, draft=True), [], {"releaseAssets": {}, "release": PINNED}, expect_draft=True)
        self.assertEqual([(f.check, f.severity) for f in nothing], [("release-state", "hard")], "an empty verified list proves nothing")

    def test_a_manifest_signed_under_another_keyring_version_is_refused(self):
        manifest = {"repository": REPO, "releaseTag": TAG, "triggerCommit": TRIGGER, "sourceCommit": SOURCE,
                    "workflowRunId": RUN, "workflowRef": f"{REPO}/{G.WORKFLOW_PATH}@{REF}",
                    "publisher": "otzaria.org", "project": "Otzaria", "assets": [], "keyringVersion": 3, "schemaVersion": 1}
        kw = dict(repository=REPO, release_tag=TAG, trigger_commit=TRIGGER, source_commit=SOURCE, run_id=RUN, ref=REF,
                  sums_text=f"{'a' * 64}  a.zip" + chr(10))
        self.assertEqual([f.message for f in G.check_manifest(manifest, keyring_version=3, **kw) if "keyring" in f.message], [])
        stale = G.check_manifest(manifest, keyring_version=4, **kw)
        self.assertTrue(any("keyringVersion is 3, the keyring is at 4" in f.message for f in stale))
        self.assertFalse(any("keyringVersion" in f.message for f in G.check_manifest(manifest, **kw)), "not enforced when the keyring has no version")

    def test_native_signature_evidence_rules(self):
        exe = A.Asset("otzaria-1.0-windows.exe", 5, "e" * 64)
        rpm = A.Asset("otzaria-1.0-linux-x86_64.rpm", 5, "f" * 64)
        zipf = A.Asset("otzaria-windows.zip", 5, "d" * 64)
        good = {exe.name: {"name": exe.name, "sha256": exe.sha256, "method": "authenticode", "verified": True, "signer": "AA"},
                rpm.name: {"name": rpm.name, "sha256": rpm.sha256, "method": "rpm", "verified": True, "signer": "BB"}}
        auth = {"authenticode": {"AA"}, "rpm": {"BB"}}
        self.assertEqual(G.check_native_signatures([exe, rpm, zipf], good, auth), [])
        missing = G.check_native_signatures([exe, rpm], {exe.name: good[exe.name]}, auth)
        self.assertEqual([f.check for f in missing], ["native-signature"])
        self.assertIn("rpm", missing[0].message)
        swapped = dict(good, **{exe.name: dict(good[exe.name], sha256="0" * 64)})
        self.assertIn("not the file that was uploaded", G.check_native_signatures([exe], swapped, auth)[0].message)
        failed = dict(good, **{exe.name: dict(good[exe.name], verified=False)})
        self.assertIn("did not verify", G.check_native_signatures([exe], failed, auth)[0].message)
        wrong = dict(good, **{exe.name: dict(good[exe.name], signer="CC")})
        self.assertIn("not an authorised", G.check_native_signatures([exe], wrong, auth)[0].message)

    def test_an_empty_authorised_signer_list_fails_instead_of_passing(self):
        exe = A.Asset("otzaria-1.0-windows.exe", 5, "e" * 64)
        evidence = {exe.name: {"name": exe.name, "sha256": exe.sha256, "method": "authenticode", "verified": True, "signer": "AA"}}
        for authorized in ({}, {"authenticode": set()}):
            findings = G.check_native_signatures([exe], evidence, authorized)
            self.assertEqual([f.check for f in findings], ["native-signature"])
            self.assertIn("no authorised authenticode signer", findings[0].message)
        # a validation run uses throw-away keys that differ per job: it cannot know them, and says so by opting out
        self.assertEqual(G.check_native_signatures([exe], evidence, {}, require_authorized=False), [])

    def test_a_binding_run_makes_an_empty_signer_list_hard_for_every_method(self):
        cases = {"authenticode": "otzaria-1.0-windows.exe", "rpm": "otzaria-1.0-1.x86_64.rpm", "apk-v2-v3": "otzaria-android.apk",
                 "codesign": "otzaria-macos.dmg"}
        for method, name in cases.items():
            with self.subTest(method=method):
                asset = A.Asset(name, 5, "e" * 64)
                evidence = {name: {"name": name, "sha256": asset.sha256, "method": method, "verified": True, "signer": "AA"}}
                loose = G.check_native_signatures([asset], evidence, {})
                strict = G.check_native_signatures([asset], evidence, {method: set()}, binding=True)
                self.assertEqual([f.severity for f in loose], ["block"])
                self.assertEqual([f.severity for f in strict], ["hard"])
                self.assertFalse(G.decide(strict, "report")[0], "report mode never accepts it")
                self.assertTrue(G.decide(loose, "report")[0])
                # with the job's own signer handed over it passes, and another signer still fails
                self.assertEqual(G.check_native_signatures([asset], evidence, {method: {"AA"}}, binding=True), [])
                self.assertEqual(len(G.check_native_signatures([asset], evidence, {method: {"BB"}}, binding=True)), 1)

    def test_windows_arm64_decision_matrix(self):
        for result, requested, full, severity in [
            ("success", True, True, None), ("success", False, False, None),
            ("skipped", False, False, None), ("skipped", None, False, None),
            ("skipped", True, False, "hard"), ("skipped", False, True, "hard"), ("skipped", None, True, "hard"),
            ("failure", False, False, "hard"), ("cancelled", None, True, "hard"), ("", False, False, "hard"),
        ]:
            with self.subTest(result=result, requested=requested, full=full):
                findings = G.check_windows_arm64(result, requested=requested, full_distribution=full)
                self.assertEqual([f.severity for f in findings], [severity] if severity else [])
                self.assertEqual(A.arm64_required(result, requested=requested, full_distribution=full), severity is not None or result == "success")

    def test_the_run_policy_stops_a_full_distribution_that_did_not_request_arm64(self):
        ok = {"windows": True}
        common = dict(event="workflow_dispatch", ref=REF, create_release=True, secrets_present=ok)
        self.assertEqual(G.check_run_policy(full_distribution=True, windows_arm64_requested=True, **common), [])
        self.assertEqual(G.check_run_policy(full_distribution=False, windows_arm64_requested=False, **common), [])
        findings = G.check_run_policy(full_distribution=True, windows_arm64_requested=False, **common)
        self.assertEqual([(f.check, f.severity) for f in findings], [("run-policy", "hard")])
        validation = dict(event="workflow_dispatch", ref="refs/heads/x", create_release=False, secrets_present={}, validation=True, signing_environment="test")
        self.assertEqual(G.check_run_policy(full_distribution=True, windows_arm64_requested=True, **validation), [])
        self.assertEqual([f.severity for f in G.check_run_policy(full_distribution=True, windows_arm64_requested=False, **validation)], ["hard"])

    def test_update_packages_are_a_patch_and_files_pair_into_this_release(self):
        job = "otzaria-release-record-update-packages-windows"
        pair = ["otzaria-update-windows-x64-1.0-to-1.1.zip", "otzaria-update-windows-x64-1.0-to-1.1-files.zip"]
        self.assertEqual(G.check_job_contract({job: pair}, release_tag="1.1"), [])
        self.assertEqual(G.check_job_contract({job: []}, release_tag="1.1"), [], "no earlier release with a manifest: nothing is required by name")
        self.assertIn("has no files package", G.check_job_contract({job: pair[:1]}, release_tag="1.1")[0].message)
        self.assertIn("has no patch package", G.check_job_contract({job: pair[1:]}, release_tag="1.1")[0].message)
        self.assertIn("not to this release", G.check_job_contract({job: pair}, release_tag="1.2")[0].message)
        itself = ["otzaria-update-windows-x64-1.1-to-1.1.zip", "otzaria-update-windows-x64-1.1-to-1.1-files.zip"]
        self.assertTrue(any("to itself" in f.message for f in G.check_job_contract({job: itself})))
        # the workflow turns an unsafe tag into underscores
        tagged = ["otzaria-update-windows-x64-1.0-to-1.1_5.zip", "otzaria-update-windows-x64-1.0-to-1.1_5-files.zip"]
        self.assertEqual(G.check_job_contract({job: tagged}, release_tag="1.1+5"), [])
        # ARM64 packages of a release without ARM64 are an inconsistency
        arm = ["otzaria-update-windows-arm64-1.0-to-1.1.zip", "otzaria-update-windows-arm64-1.0-to-1.1-files.zip"]
        self.assertEqual({f.check for f in G.check_job_contract({job: arm}, windows_arm64=False, release_tag="1.1")}, {"unexpected-artifact"})

    def test_split_copies_of_one_manifest_that_differ_are_conflicting(self):
        archive = "otzaria-1.0-library.tar.zst"
        name = archive + ".manifest.json"
        part = A.Asset(archive + ".part-000", 5, "a" * 64)
        document = {"schemaVersion": 1, "archive": archive, "size": 5, "sha256": "b" * 64, "partSizeLimit": 10,
                    "githubAssetLimit": G.GITHUB_ASSET_LIMIT, "parts": [{"name": part.name, "size": 5, "sha256": "a" * 64}]}
        manifest = A.Asset(name, 10, "c" * 64)
        jobs = {"otzaria-release-record-library": [part, manifest]}
        copies = [G.ManifestCopy("otzaria-release-record-library", name, "c" * 64, document),
                  G.ManifestCopy("other", name, "d" * 64, document)]
        findings = G.check_split_archives(jobs, copies)
        self.assertTrue(any("CONFLICTING" in f.message for f in findings), [f.message for f in findings])
        same = G.check_split_archives(jobs, [copies[0], G.ManifestCopy("other", name, "c" * 64, document)])
        self.assertTrue(any("identical" in f.message for f in same))

    def test_evidence_for_another_signature_method_is_not_accepted(self):
        # an .exe whose evidence claims an rpm signature by a key that IS authorised for rpm must not pass
        exe = A.Asset("otzaria-1.0-windows.exe", 5, "e" * 64)
        evidence = {exe.name: {"name": exe.name, "sha256": exe.sha256, "method": "rpm", "verified": True, "signer": "BB"}}
        findings = G.check_native_signatures([exe], evidence, {"authenticode": set(), "rpm": {"BB"}})
        self.assertEqual([f.check for f in findings], ["native-signature"])
        self.assertIn("authenticode", findings[0].message)

    def test_conflicting_evidence_for_one_file_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            one, two = Path(tmp) / "one", Path(tmp) / "two"
            for directory, signer in ((one, "AA"), (two, "BB")):
                directory.mkdir()
                (directory / G.EVIDENCE_FILE).write_text(json.dumps([{
                    "name": "otzaria-1.0-windows.exe", "sha256": "e" * 64, "method": "authenticode", "verified": True, "signer": signer}]))
            evidence = G.load_evidence([one, two])
            exe = A.Asset("otzaria-1.0-windows.exe", 5, "e" * 64)
            findings = G.check_native_signatures([exe], evidence, {"authenticode": {"AA", "BB"}})
            self.assertEqual([f.check for f in findings], ["native-signature"])
            self.assertIn("conflicting", findings[0].message)
            # the same evidence reported twice is not a conflict
            self.assertEqual(G.check_native_signatures([exe], G.load_evidence([one, one]), {"authenticode": {"AA"}}), [])

    def test_split_installer_parts_are_tied_to_the_verified_original(self):
        whole = "otzaria-1.0-windows-full.exe"
        part1, part2 = A.Asset(whole + ".part-001", 5, "1" * 64), A.Asset(whole + ".part-002", 3, "2" * 64)
        evidence = {whole: {"name": whole, "sha256": "8" * 64, "method": "authenticode", "verified": True, "signer": "AA"}}
        auth = {"authenticode": {"AA"}}
        split = {whole: {"archive": whole, "sha256": "8" * 64,
                         "parts": [{"name": p.name, "size": p.size, "sha256": p.sha256} for p in (part1, part2)]}}
        self.assertEqual(G.check_native_signatures([part1, part2], evidence, auth, splits=split), [])
        self.assertTrue(G.check_native_signatures([part1], evidence, auth), "no split manifest: the parts are tied to nothing")
        foreign = A.Asset(whole + ".part-003", 1, "3" * 64)
        self.assertIn("not one of the parts", G.check_native_signatures([foreign], evidence, auth, splits=split)[0].message)
        swapped = A.Asset(part1.name, 5, "7" * 64)
        self.assertIn("not one of the parts", G.check_native_signatures([swapped], evidence, auth, splits=split)[0].message)
        other_whole = dict(evidence, **{whole: dict(evidence[whole], sha256="0" * 64)})
        self.assertIn("split manifest describes", G.check_native_signatures([part1], other_whole, auth, splits=split)[0].message)
        self.assertTrue(G.check_native_signatures([part1], {}, auth, splits=split), "no evidence at all")

    def test_a_split_manifest_copy_that_is_not_the_recorded_file_is_not_trusted(self):
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp)
            manifest = directory / "otzaria-1.0-windows-full.exe.manifest.json"
            manifest.write_text(json.dumps({"archive": "otzaria-1.0-windows-full.exe", "sha256": "8" * 64, "parts": []}))
            recorded = {manifest.name: S.sha256_file(manifest)}
            self.assertEqual(list(G.load_split_manifests([directory], recorded)), ["otzaria-1.0-windows-full.exe"])
            manifest.write_text(json.dumps({"archive": "otzaria-1.0-windows-full.exe", "sha256": "0" * 64, "parts": []}))
            self.assertEqual(G.load_split_manifests([directory], recorded), {}, "edited after it was recorded and attested")
            self.assertEqual(G.load_split_manifests([directory], {}), {}, "a manifest the record does not list")

    def policy_check(self, *args, mode="report"):
        import contextlib
        import io

        base = ["policy-check", "--event", "workflow_dispatch", "--ref", "refs/heads/dev", "--create-release", "true",
                "--windows", "true", "--macos", "true", "--linux", "true", "--release", "true", "--mode", mode]
        # later flags win: argparse keeps the last occurrence
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = release_cli.main(base + list(args))
        return code, out.getvalue()

    def test_the_policy_check_command_over_the_production_and_test_settings(self):
        official = ["--repository", REPO]
        cases = (
            # (description, extra args, mode, expected exit code, text that must appear)
            ("official release, every secret, authorised ref", official, "enforce", 0, "ok"),
            ("a branch that may not release: blocks even in report mode", official + ["--ref", "refs/heads/feature-x"], "report", 1, "BLOCKED"),
            ("one secret group missing: a warning in report mode", official + ["--windows", "false"], "report", 0, "ok"),
            ("one secret group missing: blocks in enforce mode", official + ["--windows", "false"], "enforce", 1, "BLOCKED"),
            ("the test signing environment in the official repository", official + ["--signing-environment", "test"], "report", 1, "BLOCKED"),
            ("a validation run may not create a release", official + ["--validation", "true", "--signing-environment", "test"], "report", 1, "BLOCKED"),
            ("a validation run may not use the production environment", ["--repository", REPO, "--validation", "true", "--create-release", "false"], "report", 1, "BLOCKED"),
            ("a validation run from any branch in the official repository",
             official + ["--validation", "true", "--signing-environment", "test", "--create-release", "false", "--ref", "refs/heads/feature-x"], "report", 0, "ok"),
            ("a fork may use the test environment", ["--repository", "someone/fork", "--signing-environment", "test"], "report", 0, "ok"),
        )
        for description, args, mode, code, text in cases:
            with self.subTest(description):
                got, out = self.policy_check(*args, mode=mode)
                self.assertEqual(got, code, out)
                self.assertIn(text, out.splitlines()[-1])

    def test_the_authorised_native_signers_come_from_the_keyring_per_method(self):
        calls = []

        def fake_authorized(purpose, artifact=None):
            calls.append((purpose, artifact))
            if purpose == "macos":
                raise SigningError("no authorized macos signing key")
            return {f"{purpose}-{artifact or 'any'}".upper()}

        with patch("signing.cli.authorized", fake_authorized):
            got = release_cli._native_fingerprints()
        self.assertEqual(got, {"authenticode": {"WINDOWS-ANY"}, "rpm": {"LINUX-RPM-ANY"}, "apk-v2-v3": {"ANDROID-APK"}, "codesign": set()})
        self.assertIn(("android", "apk"), calls, "an APK is checked against the APK entries only, not the AAB or Play keys")

    def test_the_gate_command_passes_every_workflow_argument_through(self):
        import contextlib
        import io

        captured = {}

        def fake_run_gate(**params):
            captured.update(params)
            return 0, ["release gate (enforce mode): 0 finding(s), publication allowed"]

        class RecordingGitHub:
            def __init__(self, repository, release_id, **kwargs):
                captured["github_args"] = (repository, release_id, kwargs)

        argv = ["gate", "--repository", REPO, "--release-id", "42", "--tag", TAG, "--trigger-commit", TRIGGER,
                "--source-commit", SOURCE, "--run-id", RUN, "--ref", REF, "--records", "a", "b", "--mode", "enforce",
                "--signing-enabled", "false", "--provenance", "false", "--validation", "true", "--windows-arm64", "false", "--windows-arm64-result", "skipped", "--repository-id", REPO_ID,
                "--run-attempt", "3", "--bundle-dir", "bundles", "--trusted-root", "root.jsonl", "--verified-out", "v.json",
                "--workflow-path", ".github/workflows/x.yml", "--required-records", "a", "b"]
        with patch.object(release_cli, "run_gate", fake_run_gate), patch("signing.release.github_api.GitHub", RecordingGitHub),                 patch.object(release_cli, "_native_fingerprints", lambda: {"authenticode": {"TEST-SIGNER"}}), contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(release_cli.main(argv), 0)
        self.assertEqual(captured["github_args"][:2], (REPO, "42"))
        self.assertEqual({k: str(v) for k, v in captured["github_args"][2].items()}, {"bundle_dir": "bundles", "trusted_root": "root.jsonl"})
        self.assertEqual((captured["validation"], captured["signing_enabled"], captured["windows_arm64"]), (True, False, False))
        self.assertIs(captured["provenance"], False)
        self.assertEqual((captured["repository_id"], captured["run_attempt"], captured["workflow_path"]), (REPO_ID, 3, ".github/workflows/x.yml"))
        self.assertEqual((captured["mode"], captured["required_records"], str(captured["verified_out"])), ("enforce", ["a", "b"], "v.json"))
        self.assertEqual(captured["native_fingerprints"], {"authenticode": {"TEST-SIGNER"}}, "a validation run checks the per-job throw-away signers")
        self.assertEqual(captured["windows_arm64_result"], "skipped")

    def test_decide_escapes_annotation_injection(self):
        evil = G.Finding("x", "100% bad\n::error::forged line\r")
        allowed, lines = G.decide([evil], "enforce")
        self.assertFalse(allowed)
        self.assertEqual(len(lines), 1)
        self.assertNotIn("\n", lines[0])
        self.assertNotIn("\r", lines[0])
        self.assertIn("100%25 bad%0A::error::forged line%0D", lines[0])

    def test_refs_must_match_exactly(self):
        for bad in ("refs/heads/dev\n", "refs/heads/dev\nrefs/heads/x", "xrefs/heads/dev", "refs/heads/main/", "refs/heads/devX"):
            self.assertEqual(G.allowed_refs_for(bad), [], repr(bad))
            self.assertEqual(G.allowed_refs_for(bad, validation=False), [], repr(bad))
        self.assertEqual(G.allowed_refs_for("refs/pull/1/merge", validation=True), [], "validation still needs a branch or a tag")
        self.assertEqual(G.allowed_refs_for("", validation=True), [])

    def test_sums_against_github(self):
        github = [{"name": "a.zip", "digest": "sha256:" + "a" * 64}, {"name": "b.zip", "digest": "sha256:" + "b" * 64},
                  {"name": "SHA256SUMS", "digest": None}]
        good = f"{'a' * 64}  a.zip\n{'b' * 64}  b.zip\n"
        self.assertEqual(G.check_sums_against_github(good, github), [])
        self.assertTrue(G.check_sums_against_github(f"{'c' * 64}  a.zip\n{'b' * 64}  b.zip\n", github))
        self.assertTrue(G.check_sums_against_github(f"{'a' * 64}  a.zip\n", github), "b.zip would be unsigned")
        self.assertTrue(G.check_sums_against_github(good + f"{'d' * 64}  ghost.zip\n", github))
        self.assertEqual(G.check_sums_against_github("garbage", github)[0].check, "sums-malformed")

    def test_key_validity(self):
        keyring = {"keys": [{"id": "k", "purpose": "windows", "environment": "production", "status": "active", "notAfter": "2026-06-10"}]}
        self.assertEqual(G.check_key_validity(keyring, date(2026, 1, 1), [90, 60, 30, 7]), [])
        warn = G.check_key_validity(keyring, date(2026, 5, 1), [90, 60, 30, 7])
        self.assertEqual([f.severity for f in warn], ["warn"])
        expired = G.check_key_validity(keyring, date(2026, 7, 1), [90, 60, 30, 7])
        self.assertEqual([f.severity for f in expired], ["block"])
        expires_today = G.check_key_validity(keyring, date(2026, 6, 10), [90, 60, 30, 7])
        self.assertEqual([f.severity for f in expires_today], ["block"])
        keyring["keys"][0]["environment"] = "test"
        expired_test = G.check_key_validity(keyring, date(2026, 7, 1), [90, 60, 30, 7])
        self.assertEqual([f.severity for f in expired_test], ["warn"])


class AttestationVerificationTest(unittest.TestCase):
    flags = dict(workflow=G.WORKFLOW_PATH, source_digest=TRIGGER, source_ref=REF, predicate_type=G.PROVENANCE_TYPE)

    def make(self, responses):
        sleeps = []
        github = GitHub(REPO, "1", retry_budget=30, retry_delay=10, sleep=sleeps.append)
        calls = []

        def fake_gh(args):
            calls.append(args)
            code, body, error = responses(len(calls))
            return subprocess.CompletedProcess(args, code, body, error)

        github._gh = fake_gh
        return github, sleeps, calls

    def test_missing_attestations_share_the_retry_budget_across_records(self):
        github, sleeps, calls = self.make(lambda n: (1, b"", b"No attestations found"))
        for index in range(20):
            with self.assertRaisesRegex(SigningError, "No attestations found"):
                github.verify_attestations(Path(f"record-{index}"), **self.flags)
        self.assertEqual(sum(sleeps), 30)
        self.assertEqual(len(calls), 20 + 3)

    def test_a_late_index_is_found_on_a_retry_and_verification_enforces_identity(self):
        body = b'[{"verificationResult":{}}]'
        github, sleeps, calls = self.make(lambda n: (0, body, b"") if n >= 3 else (1, b"", b"No attestations found"))
        path = Path("r") / A.RECORD_FILE
        self.assertEqual(len(github.verify_attestations(path, **self.flags)), 1)
        self.assertEqual(sleeps, [10, 10])
        self.assertEqual(calls[0], [
            "attestation", "verify", str(path.resolve()), "--repo", REPO,
            "--signer-workflow", f"{REPO}/{G.WORKFLOW_PATH}", "--source-digest", TRIGGER,
            "--source-ref", REF, "--predicate-type", G.PROVENANCE_TYPE, "--limit", "100", "--format", "json",
        ])

    def test_unverified_raw_bundles_are_never_used(self):
        body = b'{"attestations":[{"bundle":{"dsseEnvelope":{"payload":"Zm9v"}}}]}'
        for code, error in ((1, b"signature validation failed"), (0, b"")):
            github, sleeps, calls = self.make(lambda n: (code, body, error))
            with self.assertRaises(SigningError):
                github.verify_attestations(Path(A.RECORD_FILE), **self.flags)
            self.assertEqual(sleeps, [])
            self.assertEqual(len(calls), 1)

    def test_cli_calls_are_bounded(self):
        failure = subprocess.TimeoutExpired(["gh", "api"], 30)
        with patch("signing.release.github_api.subprocess.run", side_effect=failure) as run:
            with self.assertRaisesRegex(SigningError, "timed out"):
                GitHub(REPO, "1").list_assets()
        self.assertEqual(run.call_args.kwargs["timeout"], 30)

    def test_a_network_failure_is_retried_but_a_failed_verification_is_not(self):
        body = b'[{"verificationResult":{}}]'
        github, sleeps, calls = self.make(lambda n: (0, body, b"") if n == 3 else (1, b"", b"error: Get https://api.github.com: connection reset by peer"))
        self.assertEqual(len(github.verify_attestations(Path("r") / A.RECORD_FILE, **self.flags)), 1)
        self.assertEqual((len(calls), sleeps), (3, [10, 10]))
        for reason in (b"verifying with issuer \"sigstore.dev\"", b"the certificate does not match the policy", b"signature validation failed"):
            github, sleeps, calls = self.make(lambda n: (1, b"", reason))
            with self.assertRaises(SigningError):
                github.verify_attestations(Path("r") / A.RECORD_FILE, **self.flags)
            self.assertEqual((len(calls), sleeps), (1, []), reason)

    def test_a_persistent_network_failure_stops_after_the_shared_budget(self):
        github, sleeps, calls = self.make(lambda n: (1, b"", b"request timed out"))
        with self.assertRaisesRegex(SigningError, "timed out"):
            github.verify_attestations(Path("r") / A.RECORD_FILE, **self.flags)
        self.assertEqual(sum(sleeps), 30)

    def test_offline_verification_passes_the_stored_bundle_and_the_trusted_root_to_gh(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            record = base / "r" / A.RECORD_FILE
            record.parent.mkdir()
            record.write_text("[]")
            bundles, root = base / "bundles", base / "root.jsonl"
            bundles.mkdir()
            root.write_text("{}")
            github, _, calls = self.make(lambda n: (0, b"[]", b""))
            github.bundle_dir, github.trusted_root = bundles, root
            with self.assertRaisesRegex(SigningError, "no downloaded attestation bundle"):
                github.verify_attestations(record, **self.flags)
            self.assertEqual(calls, [], "gh is not asked without the bundle")
            stored = bundles / f"sha256-{S.sha256_file(record)}.jsonl"
            stored.write_text("{}")
            github.verify_attestations(record, **self.flags)
            args = calls[0]
            self.assertEqual(args[args.index("--bundle") + 1], str(stored.resolve()))
            self.assertEqual(args[args.index("--custom-trusted-root") + 1], str(root.resolve()))

    def test_attestations_can_be_exported_for_an_offline_audit(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            record = base / A.RECORD_FILE
            record.write_text("[]")
            out = base / "out"
            expected = f"sha256-{S.sha256_file(record)}.jsonl"

            def fake_run(args, **kwargs):
                self.assertEqual(args[:3], ["gh", "attestation", "download"])
                self.assertEqual(Path(kwargs["cwd"]), out)
                (out / expected).write_text("{}")
                return subprocess.CompletedProcess(args, 0, b"", b"")

            with patch("signing.release.github_api.subprocess.run", side_effect=fake_run):
                self.assertEqual(GitHub(REPO, "1").export_attestations(record, out).name, expected)
            failure = subprocess.CompletedProcess([], 1, b"", b"HTTP 404: Not Found")
            with patch("signing.release.github_api.subprocess.run", return_value=failure):
                with self.assertRaisesRegex(SigningError, "404"):
                    GitHub(REPO, "1").export_attestations(record, base / "other")

    def test_a_malformed_release_response_is_an_error(self):
        github = GitHub(REPO, "1")
        for body in (b"not json", b"[]"):
            github._gh = lambda args, body=body: subprocess.CompletedProcess(args, 0, body, b"")
            with self.assertRaisesRegex(SigningError, "invalid release response"):
                github.release()


@unittest.skipUnless(HAVE_GPG, "bash and gpg are required")
class GateScenarioTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        base = Path(cls.tmp.name)
        out = base / "keys"
        result = subprocess.run([BASH, str(SCRIPTS / "new_openpgp_keys.sh"), "--test", "--out", str(out)], capture_output=True, text=True)
        assert result.returncode == 0, result.stderr
        cls.keys = out
        cls.primary = re.search(r"primary key\s+(\w+)", (out / "fingerprints.txt").read_text()).group(1)

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def setUp(self):
        self.work = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.work, ignore_errors=True)
        self.release = self.work / "release"
        self._populate({})

    def _populate(self, jobs, legacy_edit=None):
        """(Re)build the release folder and the job records. `jobs`: record name -> {asset name: bytes}; a
        `*.manifest.json` asset is copied into its record directory (as upload_release_assets.sh does) and described in
        the signed legacy manifest the way build_release_manifest.py does (`legacy_edit` may then tamper with it)."""
        shutil.rmtree(self.release, ignore_errors=True)
        shutil.rmtree(self.work / "records", ignore_errors=True)
        shutil.rmtree(self.work / "gate", ignore_errors=True)
        self.release.mkdir()
        splits = []
        for files in jobs.values():
            for name, content in files.items():
                document = json.loads(content) if name.endswith(".manifest.json") else None
                if isinstance(document, dict) and "archive" in document:
                    splits.append((name, document))
        legacy = {"legacy": True, "components": [{"assets": [
            {"kind": "split", "name": doc["archive"], "size": doc["size"], "sha256": doc["sha256"], "manifestAsset": name, "parts": doc["parts"]}
            for name, doc in splits]}]} if splits else {"legacy": True}
        if legacy_edit:
            legacy_edit(legacy)
        for name, content in {"otzaria-1.0-windows.exe": b"exe" * 50, "otzaria-android.apk": b"apk" * 50, "otzaria-1.0-linux.deb": b"deb" * 50}.items():
            (self.release / name).write_bytes(content)
        (self.release / A.LEGACY_MANIFEST).write_text(json.dumps(legacy) + "\n")
        # job records exactly as upload_release_assets.sh writes them
        records = self.work / "records" / "r1"
        records.mkdir(parents=True)
        (records / A.RECORD_FILE).write_text(json.dumps([{"name": a.name, "size": a.size, "sha256": a.sha256} for a in real_assets(self.release)]))
        self._write_evidence(records)
        for record, files in jobs.items():
            directory = self.work / "records" / record
            directory.mkdir(parents=True)
            for name, content in files.items():
                (self.release / name).write_bytes(content)
                if name.endswith(".json"):
                    (directory / name).write_bytes(content)
            (directory / A.RECORD_FILE).write_text(json.dumps([
                {"name": n, "size": len(c), "sha256": hashlib.sha256(c).hexdigest()} for n, c in files.items()]))
        self._build_and_sign()

    def _write_evidence(self, records):
        methods = {"otzaria-1.0-windows.exe": "authenticode", "otzaria-android.apk": "apk-v2-v3"}
        (records / G.EVIDENCE_FILE).write_text(json.dumps([
            {"name": a.name, "sha256": a.sha256, "method": methods[a.name], "verified": True, "signer": "AB" * 16}
            for a in real_assets(self.release) if a.name in methods]))

    def _build_and_sign(self):
        common = dict(repository=REPO, release_tag=TAG, source_commit=SOURCE, trigger_commit=TRIGGER,
                      workflow_run_id=RUN, workflow_ref=f"{REPO}/{G.WORKFLOW_PATH}@{REF}", signing_policy="self-signed")
        loaded = A.load_records([self.work / "records"])
        (self.release / A.ASSETS_MANIFEST).write_text(S.build_assets_manifest(loaded, **common))
        (self.release / A.SIGNING_KEY_NAME).write_bytes((self.keys / "otzaria-release-signing-key.asc").read_bytes())
        (self.release / G.VERIFY_DOC).write_text("verify me\n")
        provider = OpenPgpProvider({"authorizedFingerprints": [self.primary],
                                    "secretKey": (self.keys / "release-signing-subkey.secret.asc").read_text()})
        try:
            provider.initialize()
            for name in (A.ASSETS_MANIFEST, A.LEGACY_MANIFEST):
                provider.sign(self.release / name)
            signing_record = self.work / "records" / "r2"
            signing_record.mkdir(parents=True, exist_ok=True)
            extra = [self.release / n for n in (A.ASSETS_MANIFEST, A.ASSETS_MANIFEST + ".asc", A.LEGACY_MANIFEST + ".asc", A.SIGNING_KEY_NAME, G.VERIFY_DOC)]
            (signing_record / A.RECORD_FILE).write_text(json.dumps([
                {"name": p.name, "size": p.stat().st_size, "sha256": hashlib.sha256(p.read_bytes()).hexdigest()} for p in extra]))
            (self.release / A.SUMS_NAME).write_text(S.build_sums(A.load_records([self.work / "records"])))
            provider.sign(self.release / A.SUMS_NAME)
            checksums = self.work / "records" / "r3"
            checksums.mkdir(exist_ok=True)
            (checksums / A.RECORD_FILE).write_text(json.dumps([
                vars(A.Asset(name, (self.release / name).stat().st_size, S.sha256_file(self.release / name)))
                for name in (A.SUMS_NAME, A.SUMS_SIGNATURE)
            ]))
        finally:
            provider.cleanup()

    def record(self, name="r1") -> Path:
        return self.work / "records" / name / A.RECORD_FILE

    def github(self):
        github = FakeGitHub(self.release)
        for path in A.record_files([self.work / "records"]):
            github.verified[path] = [verified_result(path)]
        return github

    def gate(self, github=None, mode="enforce", **override):
        github = github or self.github()
        params = dict(
            github=github, repository=REPO, tag=TAG, trigger_commit=TRIGGER, source_commit=SOURCE, run_id=RUN, ref=REF,
            record_dirs=[self.work / "records"], mode=mode, fingerprints={self.primary},
            keyring={"keys": []}, warning_days=[90, 60, 30, 7], today=date(2026, 6, 1), workdir=self.work / "gate",
            reproduce=lambda trigger, source: [], required_records=["r1"],
            native_fingerprints={"authenticode": {"AB" * 16}, "apk-v2-v3": {"AB" * 16}},
        )
        params.update(override)
        shutil.rmtree(params["workdir"], ignore_errors=True)
        import contextlib
        import io

        with contextlib.redirect_stdout(io.StringIO()):
            return release_cli.run_gate(**params)

    def assertBlocked(self, result, needle):
        code, lines = result
        self.assertEqual(code, 1, "\n".join(lines))
        self.assertTrue(any(needle in l for l in lines), f"{needle!r} not in\n" + "\n".join(lines))

    def test_a_production_gate_rejects_an_update_target_tag_that_differs_from_the_release_tag(self):
        self.assertBlocked(self.gate(update_target_tag="9.9+1"), "[update-package-tag]")
        self.assertEqual(self.gate(update_target_tag=TAG)[0], 0)
        self.assertEqual(self.gate(update_target_tag="")[0], 0)

    def test_a_validation_gate_may_target_the_version_tag_of_a_temporary_draft(self):
        code, lines = self.gate(validation=True, update_target_tag="9.9+1")
        self.assertNotIn("[update-package-tag]", "\n".join(lines))

    def test_a_complete_correct_release_passes(self):
        code, lines = self.gate()
        self.assertEqual(code, 0, "\n".join(lines))
        self.assertIn("publication allowed", lines[-1])
        self.assertEqual([l for l in lines if l.startswith("::")], [])

    def test_missing_signature_file_blocks(self):
        github = self.github()
        github.assets = [a for a in github.assets if a["name"] != "SHA256SUMS.asc"]
        self.assertBlocked(self.gate(github), "SHA256SUMS.asc is not in the release")

    def test_missing_manifest_signature_blocks(self):
        github = self.github()
        github.assets = [a for a in github.assets if a["name"] != A.LEGACY_MANIFEST + ".asc"]
        self.assertBlocked(self.gate(github), A.LEGACY_MANIFEST + ".asc is not in the release")

    def test_the_legacy_release_manifest_missing_blocks(self):
        github = self.github()
        github.assets = [a for a in github.assets if a["name"] != A.LEGACY_MANIFEST]
        self.assertBlocked(self.gate(github), f"{A.LEGACY_MANIFEST} is not in the release")

    def test_an_asset_changed_after_signing_blocks(self):
        github = self.github()
        for a in github.assets:
            if a["name"] == "otzaria-1.0-windows.exe":
                a["digest"] = "sha256:" + "0" * 64
        result = self.gate(github)
        self.assertBlocked(result, "otzaria-1.0-windows.exe")

    def test_an_extra_unsigned_asset_in_the_draft_blocks(self):
        github = self.github()
        github.assets.append({"id": 99, "name": "sneaky.exe", "size": 1, "digest": "sha256:" + "9" * 64, "state": "uploaded"})
        (self.release / "sneaky.exe").write_bytes(b"x")
        self.assertBlocked(self.gate(github), "sneaky.exe")

    def test_a_forged_signature_blocks(self):
        sums = self.release / A.SUMS_NAME
        sums.write_text(sums.read_text().replace("a", "b", 1) if "a" in sums.read_text() else sums.read_text() + "\n")
        github = FakeGitHub(self.release)  # GitHub now reports the modified bytes
        for path in A.record_files([self.work / "records"]):
            github.verified[path] = [verified_result(path)]
        self.assertBlocked(self.gate(github), "signature")

    def test_the_wrong_pinned_key_blocks(self):
        self.assertBlocked(self.gate(fingerprints={"AB" * 20}), "unauthorized key")

    def test_no_authorized_key_blocks(self):
        self.assertBlocked(self.gate(fingerprints=set()), "no authorized release key")

    def test_missing_attestation_blocks(self):
        github = self.github()
        del github.verified[self.record()]
        self.assertBlocked(self.gate(github), "no verified attestation")

    def test_the_signature_files_and_sha256sums_need_attestations_too(self):
        for name in ("r2", "r3"):  # the records of the signing steps: manifests, key, VERIFY.md, SHA256SUMS, its signature
            github = self.github()
            del github.verified[self.record(name)]
            result = self.gate(github)
            self.assertBlocked(result, "no verified attestation")
            self.assertBlocked(result, "is not covered by a verified attestation")

    def test_another_run_with_a_matching_predicate_run_blocks(self):
        github = self.github()
        github.verified[self.record()] = [verified_result(self.record(), run="88")]
        self.assertBlocked(self.gate(github), "no verified attestation")

    def test_attestation_from_another_repository_blocks(self):
        github = self.github()
        github.verified[self.record()] = [verified_result(self.record(), repo="evil/otzaria")]
        self.assertBlocked(self.gate(github), "does not match this run")

    def test_attestation_from_another_workflow_blocks(self):
        github = self.github()
        github.verified[self.record()] = [verified_result(self.record(), workflow=".github/workflows/other.yml")]
        self.assertBlocked(self.gate(github), "does not match this run")

    def test_a_valid_attestation_that_does_not_cover_every_asset_blocks(self):
        github = self.github()
        record = self.record()
        github.verified[record] = [gh_result(record_subjects(record)[:-2])]
        self.assertBlocked(self.gate(github), "does not cover every subject")

    def test_report_mode_maps_github_failures_to_warnings(self):
        github = self.github()
        with patch.object(github, "list_assets", side_effect=SigningError("cannot list draft")):
            self.assertBlocked(self.gate(github), "cannot list draft")
            code, lines = self.gate(github, mode="report")
        self.assertEqual(code, 0)
        self.assertTrue(any(l.startswith("::warning::") and "cannot list draft" in l for l in lines))

    def test_manifest_for_another_tag_blocks(self):
        self.assertBlocked(self.gate(tag="2.0+9"), "releaseTag")

    def test_source_commit_that_is_not_the_reproduced_version_bump_blocks(self):
        self.assertBlocked(self.gate(reproduce=lambda t, s: ["content differs in: lib/backdoor.dart"]), "lib/backdoor.dart")

    def test_a_branch_that_is_not_authorised_blocks_attestations(self):
        self.assertBlocked(self.gate(ref="refs/heads/random-branch"), "unauthorized ref")

    def test_a_validation_run_may_use_any_branch_but_still_needs_real_attestations(self):
        branch = "refs/heads/feature/signing-check"
        github = FakeGitHub(self.release)
        for path in A.record_files([self.work / "records"]):
            github.verified[path] = [verified_result(path, ref=branch)]
        manifest = json.loads((self.release / A.ASSETS_MANIFEST).read_text())
        self.assertEqual(manifest["workflowRef"], f"{REPO}/{G.WORKFLOW_PATH}@{REF}")
        # the manifest was signed for dev: only the workflowRef differs, which the gate reports; attestations pass
        code, lines = self.gate(github, ref=branch, validation=True)
        self.assertTrue(any("workflowRef" in l for l in lines), lines)
        self.assertFalse(any("attestation" in l for l in lines), lines)
        github.verified.clear()
        self.assertBlocked(self.gate(github, ref=branch, validation=True), "attestation")

    def test_a_missing_build_record_blocks(self):
        self.assertBlocked(self.gate(required_records=["r1", "otzaria-release-record-windows"]), "otzaria-release-record-windows")

    def test_a_platform_asset_without_native_signature_evidence_blocks(self):
        (self.work / "records" / "r1" / G.EVIDENCE_FILE).unlink()
        self.assertBlocked(self.gate(), "requires a authenticode signature")

    def test_evidence_for_a_different_file_than_the_uploaded_one_blocks(self):
        path = self.work / "records" / "r1" / G.EVIDENCE_FILE
        entries = json.loads(path.read_text())
        entries[0]["sha256"] = "0" * 64
        path.write_text(json.dumps(entries))
        github = self.github()  # the attestation covers the edited evidence file, so only the content check can catch it
        self.assertBlocked(self.gate(github), "not the file that was uploaded")

    def test_evidence_that_was_edited_after_attestation_is_not_trusted(self):
        github = self.github()
        path = self.work / "records" / "r1" / G.EVIDENCE_FILE
        entries = json.loads(path.read_text())
        entries[0]["signer"] = "CD" * 16
        path.write_text(json.dumps(entries))
        result = self.gate(github)  # the attested evidence file has other bytes now
        self.assertBlocked(result, "no verified attestation")
        self.assertBlocked(result, "reported no verification")

    def test_evidence_signed_by_an_unauthorised_key_blocks(self):
        self.assertBlocked(self.gate(native_fingerprints={"authenticode": {"CD" * 16}, "apk-v2-v3": {"CD" * 16}}), "not an authorised")

    def test_no_authorised_native_signer_configured_blocks(self):
        self.assertBlocked(self.gate(native_fingerprints={}), "no authorised authenticode signer")

    def test_the_gate_records_exactly_what_it_verified(self):
        out = self.work / "verified.json"
        code, lines = self.gate(verified_out=out)
        self.assertEqual(code, 0, "\n".join(lines))
        data = json.loads(out.read_text())
        self.assertEqual(set(data["releaseAssets"]), {a["name"] for a in self.github().assets})
        self.assertEqual(set(data["attested"]), set(data["releaseAssets"]))

    def test_an_expired_production_key_blocks(self):
        keyring = {"keys": [{"id": "w", "purpose": "windows", "environment": "production", "status": "active", "notAfter": "2026-05-01"}]}
        self.assertBlocked(self.gate(keyring=keyring), "expired")

    def test_a_key_near_expiry_only_warns(self):
        keyring = {"keys": [{"id": "w", "purpose": "windows", "environment": "production", "status": "active", "notAfter": "2026-06-20"}]}
        code, lines = self.gate(keyring=keyring)
        self.assertEqual(code, 0)
        self.assertTrue(any(l.startswith("::warning::") and "expires in" in l for l in lines))

    def test_report_mode_reports_everything_and_blocks_nothing(self):
        github = self.github()
        github.verified.clear()
        github.assets = [a for a in github.assets if a["name"] != "SHA256SUMS.asc"]
        code, lines = self.gate(github, mode="report")
        self.assertEqual(code, 0)
        self.assertTrue(any("no verified attestation" in l for l in lines))
        self.assertTrue(any("SHA256SUMS.asc" in l for l in lines))
        self.assertFalse(any(l.startswith("::error::") for l in lines))

    def test_signing_disabled_is_reported_and_blocks_only_in_enforce_mode(self):
        github = self.github()
        code, lines = self.gate(github, mode="report", signing_enabled=False)
        self.assertEqual(code, 0)
        self.assertTrue(any("[signing-disabled]" in l for l in lines))
        self.assertEqual(self.gate(github, signing_enabled=False)[0], 1)

    def test_provenance_is_verified_even_when_release_signing_is_off(self):
        """Transition mode: no production keys yet, but the release can already be proven to come from this workflow.
        The attestation check must run (an unattested asset is found) and `signing-disabled` must stay visible:
        a verified attestation is not a signature."""
        github = self.github()
        code, lines = self.gate(github, mode="report", signing_enabled=False)
        self.assertEqual(code, 0, "\n".join(lines))
        self.assertFalse(any("[attestation-missing]" in l or "no verified attestation" in l for l in lines), "\n".join(lines))
        self.assertTrue(any(l.startswith("coverage: provenance verified for ") and "NOT active (transition: provenance only)" in l for l in lines),
                        "\n".join(lines))
        # remove the verification of the attestations: with signing off the gate still notices it
        github.verified.clear()
        self.assertBlocked(self.gate(github, mode="enforce", signing_enabled=False), "no verified attestation")
        code, lines = self.gate(github, mode="report", signing_enabled=False)
        self.assertEqual(code, 0)
        self.assertTrue(any("no verified attestation" in l for l in lines))

    def test_switching_provenance_off_is_its_own_finding_and_does_not_skip_the_signing_checks(self):
        github = self.github()
        code, lines = self.gate(github, mode="report", provenance=False)
        self.assertEqual(code, 0)
        self.assertTrue(any("[attestation-missing]" in l and "switched off" in l for l in lines))
        self.assertTrue(any(l.startswith("coverage: provenance OFF; release signing active") for l in lines))
        self.assertEqual(self.gate(github, provenance=False)[0], 1)
        # signing checks still run: a missing signature file is found
        github.assets = [a for a in github.assets if a["name"] != "SHA256SUMS.asc"]
        self.assertBlocked(self.gate(github, provenance=False), "SHA256SUMS.asc")

    def test_an_empty_required_job_record_blocks_even_though_the_folder_exists(self):
        empty = self.work / "records" / "otzaria-release-record-library"
        empty.mkdir()
        (empty / A.RECORD_FILE).write_text("[]")
        self.assertBlocked(self.gate(required_records=["r1", "otzaria-release-record-library"]), "empty-record")

    def test_a_job_record_without_its_platform_artifacts_blocks(self):
        job = self.work / "records" / "otzaria-release-record-android"
        job.mkdir()
        (job / A.RECORD_FILE).write_text(json.dumps([{"name": "otzaria-dart-symbols-android-arm.debug", "size": 1, "sha256": "1" * 64}]))
        self.assertBlocked(self.gate(required_records=["r1", job.name]), "missing-artifact")

    def test_a_failed_windows_arm64_job_is_not_waived_in_any_mode_or_track(self):
        for validation in (False, True):
            for mode in ("enforce", "report"):
                with self.subTest(validation=validation, mode=mode):
                    self.assertBlocked(self.gate(mode=mode, validation=validation, windows_arm64=False, windows_arm64_result="failure"), "windows-arm64")
        code, lines = self.gate(windows_arm64=False, windows_arm64_result="skipped")
        self.assertEqual(code, 0, "\n".join(lines))

    def test_the_windows_arm64_matrix_through_the_whole_gate(self):
        """(job result, was it requested, full distribution) -> may the release go out. GitHub reports not requested,
        skipped by a condition and skipped by a failed dependency all as `skipped`; only `requested` tells them apart."""
        cases = [
            ("success", True, False, True), ("success", False, True, True), ("success", None, False, True),
            ("skipped", False, False, True),   # a partial dev build that did not ask for ARM64
            ("skipped", None, False, True),    # an older caller that cannot say: the partial-build behaviour
            ("skipped", True, False, False),   # asked for, then skipped by a condition or a failed dependency
            ("skipped", False, True, False),   # a full distribution never waives it
            ("skipped", None, True, False),
            ("skipped", True, True, False),
            ("failure", False, False, False), ("failure", True, True, False),
            ("cancelled", False, False, False), ("cancelled", None, True, False),
        ]
        for result, requested, full, ok in cases:
            for mode in ("enforce", "report"):
                for validation in (False, True):
                    with self.subTest(result=result, requested=requested, full=full, mode=mode, validation=validation):
                        code, lines = self.gate(mode=mode, validation=validation, windows_arm64_result=result,
                                                windows_arm64_requested=requested, full_distribution=full)
                        if ok:
                            self.assertEqual(code, 0, "\n".join(lines))
                        else:
                            self.assertBlocked((code, lines), "windows-arm64")
                            self.assertTrue(any("[windows-arm64]" in l for l in lines))

    def test_a_full_distribution_requires_the_arm64_record(self):
        record = "otzaria-release-record-windows-arm64"
        self.assertBlocked(self.gate(required_records=None, full_distribution=True, windows_arm64_result="success"), record)

    # --- the exact artifact contract, through the whole gate --------------------------------------
    LIBRARY = "otzaria-release-record-library"

    @staticmethod
    def _split(archive, payload, limit=10, doc_edit=None):
        chunks = [payload[i:i + limit] for i in range(0, len(payload), limit)]
        files = {f"{archive}.part-{i:03d}": chunk for i, chunk in enumerate(chunks)}
        doc = {"schemaVersion": 1, "archive": archive, "size": len(payload), "sha256": hashlib.sha256(payload).hexdigest(),
               "partSizeLimit": limit, "githubAssetLimit": G.GITHUB_ASSET_LIMIT,
               "parts": [{"name": n, "size": len(c), "sha256": hashlib.sha256(c).hexdigest()} for n, c in files.items()]}
        if doc_edit:
            doc_edit(doc)
        files[f"{archive}.manifest.json"] = json.dumps(doc).encode()
        return files

    def _library(self, edit=None, doc_edit=None):
        files = {"assemble_split_asset.sh": b"#!/bin/sh\n", "assemble_split_asset.ps1": b"# ps\n"}
        files.update(self._split("otzaria-1.0-library.tar.zst", b"L" * 25, doc_edit=doc_edit))
        files.update(self._split("otzaria-1.0-library-index.tar.zst", b"I" * 23))
        if edit:
            edit(files)
        return files

    def _contract_gate(self, jobs, legacy_edit=None, **override):
        self._populate(jobs, legacy_edit)
        return self.gate(required_records=["r1", *[j for j in jobs if j == self.LIBRARY or j.endswith(("-arm64", "-full"))]], **override)

    def test_a_complete_split_library_passes_without_any_native_signature(self):
        code, lines = self._contract_gate({self.LIBRARY: self._library()})
        self.assertEqual(code, 0, "\n".join(lines))
        for validation in (False, True):
            self.assertEqual(self._contract_gate({self.LIBRARY: self._library()}, validation=validation)[0], 0)

    @staticmethod
    def _declare_deferred_index(legacy):
        assets = [asset for component in legacy.get("components", []) for asset in component.get("assets", [])]
        index = [a for a in assets if "-library-index.tar.zst" in a["name"]]
        legacy.update(schemaVersion=1, installerCapabilities={
            "deferredLibraryIndex": {"schemaVersion": 1, "installers": ["otzaria-windows-x64"]},
        }, components=[
            {"id": "otzaria-windows-x64", "type": "application", "assets": []},
            {"id": "library-full", "type": "library", "installedBy": ["otzaria-windows-x64"],
             "assets": [a for a in assets if a not in index]},
            *([{"id": "library-index", "type": "library-index", "assets": index}] if index else []),
        ])

    def _library_without_index(self):
        return {name: content for name, content in self._library().items() if "-library-index.tar.zst" not in name}

    def test_a_signed_deferred_library_index_allows_publication_without_the_index(self):
        result = self._contract_gate({self.LIBRARY: self._library_without_index()}, self._declare_deferred_index)
        self.assertEqual(result[0], 0, "\n".join(result[1]))

    def test_a_missing_index_without_an_explicit_declaration_blocks(self):
        self.assertBlocked(self._contract_gate({self.LIBRARY: self._library_without_index()}), "the library index archive")

    def test_a_deferred_declaration_does_not_waive_a_published_index(self):
        def declared_index(legacy):
            self._declare_deferred_index(legacy)
            legacy["components"].append({"id": "library-index", "type": "library-index", "assets": []})

        self.assertBlocked(self._contract_gate({self.LIBRARY: self._library_without_index()}, declared_index),
                           "the library index archive")

    def test_a_deferred_declaration_requires_a_verified_signature(self):
        self._populate({self.LIBRARY: self._library_without_index()}, self._declare_deferred_index)
        with patch.object(release_cli, "verify_release_folder", return_value=["fixture signature rejected"]):
            result = self.gate(required_records=[self.LIBRARY])
        self.assertBlocked(result, "[signature]")
        self.assertBlocked(result, "the library index archive")

    def test_deferred_index_still_checks_every_published_part(self):
        files = self._library(lambda f: f.pop("otzaria-1.0-library-index.tar.zst.part-001"))
        self.assertBlocked(self._contract_gate({self.LIBRARY: files}, self._declare_deferred_index),
                           "otzaria-1.0-library-index.tar.zst.part-001 is listed")

    def test_deferred_index_does_not_waive_the_library_or_assembly_scripts(self):
        files = self._library_without_index()
        files.pop("assemble_split_asset.sh")
        result = self._contract_gate({self.LIBRARY: files}, self._declare_deferred_index)
        self.assertBlocked(result, "assemble_split_asset.sh")
        files = {name: content for name, content in self._library_without_index().items() if name.startswith("assemble_")}
        result = self._contract_gate({self.LIBRARY: files}, self._declare_deferred_index)
        self.assertBlocked(result, "the library archive")

    def test_a_library_record_with_only_the_two_scripts_blocks(self):
        files = {"assemble_split_asset.sh": b"#!/bin/sh\n", "assemble_split_asset.ps1": b"# ps\n"}
        code, lines = self._contract_gate({self.LIBRARY: files})
        self.assertBlocked((code, lines), "[missing-artifact]")
        self.assertBlocked((code, lines), "the library archive")
        self.assertBlocked((code, lines), "the library index archive")

    def test_an_arm64_record_with_a_single_zip_part_blocks(self):
        arm = "otzaria-release-record-windows-arm64"
        for files in ({"otzaria-windows_arm64.zip.part-000": b"z" * 7},
                      {"otzaria-windows_arm64.zip.part-000": b"z" * 7, "otzaria-windows_arm64.zip.manifest.json": b"{}"}):
            code, lines = self._contract_gate({self.LIBRARY: self._library(), arm: files}, full_distribution=True, windows_arm64_result="success")
            self.assertBlocked((code, lines), "the portable ARM64 ZIP")
            self.assertBlocked((code, lines), "never split")

    def test_a_missing_part_blocks(self):
        files = self._library(lambda f: f.pop("otzaria-1.0-library.tar.zst.part-001"))
        self.assertBlocked(self._contract_gate({self.LIBRARY: files}), "otzaria-1.0-library.tar.zst.part-001 is listed")

    def test_an_extra_part_blocks(self):
        files = self._library(lambda f: f.update({"otzaria-1.0-library.tar.zst.part-003": b"extra"}))
        self.assertBlocked(self._contract_gate({self.LIBRARY: files}), "an extra part")

    def test_a_part_with_other_bytes_than_the_manifest_lists_blocks(self):
        files = self._library(lambda f: f.update({"otzaria-1.0-library.tar.zst.part-001": b"X" * 10}))
        self.assertBlocked(self._contract_gate({self.LIBRARY: files}), "part-001 differs from")
        files = self._library(lambda f: f.update({"otzaria-1.0-library.tar.zst.part-002": b"Y" * 6}))
        self.assertBlocked(self._contract_gate({self.LIBRARY: files}), "part-002 differs from")

    def test_a_manifest_that_lists_the_parts_out_of_order_or_with_a_wrong_total_blocks(self):
        self.assertBlocked(self._contract_gate({self.LIBRARY: self._library(doc_edit=lambda d: d["parts"].reverse())}), "consecutive, in order")
        self.assertBlocked(self._contract_gate({self.LIBRARY: self._library(doc_edit=lambda d: d.update(size=d["size"] + 1))}), "the parts add up to")

    def test_parts_without_their_manifest_block(self):
        files = self._library(lambda f: f.pop("otzaria-1.0-library.tar.zst.manifest.json"))
        self.assertBlocked(self._contract_gate({self.LIBRARY: files}), "published without otzaria-1.0-library.tar.zst.manifest.json")

    def test_the_archive_published_whole_and_in_parts_blocks(self):
        files = self._library(lambda f: f.update({"otzaria-1.0-library.tar.zst": b"L" * 25}))
        result = self._contract_gate({self.LIBRARY: files})
        self.assertBlocked(result, "only one form may exist")
        self.assertBlocked(result, "must be published in parts")

    def test_the_same_manifest_in_two_build_jobs_is_a_duplicate(self):
        files = self._library()
        manifest = "otzaria-1.0-library.tar.zst.manifest.json"
        result = self._contract_gate({self.LIBRARY: files, "otzaria-release-record-windows": {manifest: files[manifest]}})
        self.assertBlocked(result, "duplicate manifest")

    def test_two_conflicting_manifests_are_refused_before_anything_is_signed(self):
        files = self._library()
        manifest = "otzaria-1.0-library.tar.zst.manifest.json"
        other = json.loads(files[manifest])
        other["sha256"] = "0" * 64
        with self.assertRaisesRegex(SigningError, "two different contents"):
            self._contract_gate({self.LIBRARY: files, "otzaria-release-record-windows": {manifest: json.dumps(other).encode()}})

    def test_the_signed_release_manifest_must_agree_with_the_split_manifest(self):
        def wrong_hash(legacy):
            legacy["components"][0]["assets"][0]["sha256"] = "0" * 64

        def wrong_part(legacy):
            legacy["components"][0]["assets"][0]["parts"][0]["sha256"] = "1" * 64

        def forgotten(legacy):
            legacy["components"][0]["assets"].pop(0)

        for edit, needle in ((wrong_hash, "disagrees with otzaria-1.0-library"), (wrong_part, "about parts"), (forgotten, "does not describe this split archive")):
            with self.subTest(needle=needle):
                self.assertBlocked(self._contract_gate({self.LIBRARY: self._library()}, legacy_edit=edit), needle)

    def test_android_full_volumes_must_be_consecutive(self):
        record = "otzaria-release-record-android-full"
        ok = {"otzaria-android-full-part1.zip": b"a" * 5, "otzaria-android-full-part2.zip": b"b" * 5}
        self.assertEqual(self._contract_gate({self.LIBRARY: self._library(), record: ok})[0], 0)
        gap = {"otzaria-android-full-part1.zip": b"a" * 5, "otzaria-android-full-part3.zip": b"b" * 5}
        self.assertBlocked(self._contract_gate({self.LIBRARY: self._library(), record: gap}), "expected 1..2")
        both = dict(ok, **{"otzaria-android-full.zip": b"w" * 5})
        self.assertBlocked(self._contract_gate({self.LIBRARY: self._library(), record: both}), "both whole")
        single = {"otzaria-android-full-part1.zip": b"a" * 5}
        self.assertBlocked(self._contract_gate({self.LIBRARY: self._library(), record: single}), "at least two")

    def test_a_release_naming_two_versions_blocks(self):
        def newer_index(files):
            for name in [n for n in files if "otzaria-1.0-library-index" in n]:
                del files[name]
            files.update(self._split("otzaria-1.1-library-index.tar.zst", b"I" * 23))

        self.assertBlocked(self._contract_gate({self.LIBRARY: self._library(newer_index)}), "more than one version")

    def test_an_empty_signer_list_is_hard_in_a_binding_validation_run_in_every_mode(self):
        for mode in ("enforce", "report"):
            for method in ("authenticode", "apk-v2-v3"):
                with self.subTest(mode=mode, method=method):
                    native = {"authenticode": {"AB" * 16}, "apk-v2-v3": {"AB" * 16}, method: set()}
                    code, lines = self.gate(mode=mode, validation=True, native_fingerprints=native)
                    self.assertEqual(code, 1, "\n".join(lines))
                    self.assertTrue(any("no authorised" in l and method in l for l in lines), "\n".join(lines))
        # outside a validation run an empty list is only a completeness block, which report mode relaxes
        self.assertEqual(self.gate(mode="report", native_fingerprints={})[0], 0)
        self.assertEqual(self.gate(mode="enforce", native_fingerprints={})[0], 1)

    def test_the_gate_pins_the_release_identity_it_verified(self):
        out = self.work / "verified.json"
        self.assertEqual(self.gate(verified_out=out)[0], 0)
        self.assertEqual(json.loads(out.read_text())["release"], PINNED)

    def test_a_release_that_cannot_be_read_blocks_instead_of_leaving_it_unpinned(self):
        github = self.github()
        with patch.object(github, "release", side_effect=SigningError("cannot read the release: boom")):
            self.assertBlocked(self.gate(github, mode="report"), "cannot read the release")

    def test_a_test_signer_that_is_not_the_job_key_blocks_in_a_validation_run(self):
        wrong = {"authenticode": {"CD" * 16}, "apk-v2-v3": {"CD" * 16}}
        self.assertBlocked(self.gate(validation=True, native_fingerprints=wrong), "not an authorised")

    def _gate_command(self, *extra, validation, patched_native=None):
        import contextlib
        import io

        github = self.github()
        argv = ["gate", "--repository", REPO, "--release-id", "42", "--tag", TAG, "--trigger-commit", TRIGGER,
                "--source-commit", SOURCE, "--run-id", RUN, "--ref", REF, "--records", str(self.work / "records"),
                "--signing-enabled", "false", "--provenance", "true", "--validation", validation, "--windows-arm64", "false",
                "--repository-id", "", "--required-records", "r1", *extra]
        native = patched_native or {"authenticode": {"AB" * 16}, "apk-v2-v3": {"AB" * 16}}
        out = io.StringIO()
        with patch("signing.release.github_api.GitHub", lambda *a, **k: github), \
                patch("signing.common.keyring.load_keyring", lambda: {"keys": []}),                 patch("signing.common.policy.load_policy", lambda **k: {"enforcement": {"mode": "report"}, "expiryWarningDays": [90]}), \
                patch.object(release_cli, "_authorized_release_fingerprints", lambda: {self.primary}), \
                patch.object(release_cli, "_native_fingerprints", lambda: native), \
                patch.object(G, "check_source_commit", lambda *a, **k: []), \
                contextlib.redirect_stdout(out):
            code = release_cli.main(argv)
        return code, out.getvalue()

    def test_a_validation_gate_blocks_on_a_blocking_finding_although_the_policy_says_report(self):
        """policy.json is `report`; the validation run passes no --mode and the real gate still has to fail the job."""
        code, output = self._gate_command(validation="true")
        self.assertEqual(code, 1, output)
        self.assertIn("release gate (enforce mode)", output)
        self.assertIn("PUBLICATION BLOCKED", output)
        self.assertIn("[signing-disabled]", output)
        # it cannot be loosened from the command line either
        code, output = self._gate_command("--mode", "report", validation="true")
        self.assertEqual(code, 1, output)
        # the same finding is only a warning on a run that is not a validation run (the checked-in policy mode)
        code, output = self._gate_command(validation="false")
        self.assertEqual(code, 0, output)
        self.assertIn("release gate (report mode)", output)

    def test_a_validation_gate_checks_the_per_job_test_signers_it_is_given(self):
        wrong = {"authenticode": {"CD" * 16}, "apk-v2-v3": {"CD" * 16}}
        code, output = self._gate_command("--signing-enabled", "true", validation="true", patched_native=wrong)
        self.assertEqual(code, 1, output)
        self.assertIn("not an authorised", output)
        right = {"authenticode": {"AB" * 16}, "apk-v2-v3": {"AB" * 16}}
        code, output = self._gate_command("--signing-enabled", "true", validation="true", patched_native=right)
        self.assertEqual(code, 0, output)

    def test_missing_signature_material_never_crashes_the_gate(self):
        github = self.github()
        github.assets = [a for a in github.assets if a["name"] in ("otzaria-1.0-windows.exe",)]
        code, lines = self.gate(github)
        self.assertEqual(code, 1)

    def test_malformed_records_are_an_error_not_a_pass(self):
        (self.work / "records" / "r1" / A.RECORD_FILE).write_text("{}")
        with self.assertRaises(SigningError):
            self.gate()


if __name__ == "__main__":
    unittest.main()
