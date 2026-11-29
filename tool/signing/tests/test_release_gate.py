"""The Release Verification Gate against a realistic fake draft release.

A real signed release folder (gpg, TEST keys) is served by a fake GitHub; attestation
results are mocked at the boundary of GitHub CLI verification. Each row of the
plan's "check -> on failure" table is exercised, in both report and enforce mode."""
import hashlib
import json
import re
import shutil
import subprocess
import tempfile
import unittest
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
TAG = "1.0+5"
TRIGGER = "t" * 40
SOURCE = "s" * 40
RUN = "777"
REF = "refs/heads/dev"


def verified_result(path, *, assets=None, run=RUN, attempt=1, anchor=True):
    assets = list(A.read_record(path) if assets is None else assets)
    if anchor:
        assets.append(A.Asset(path.name, path.stat().st_size, S.sha256_file(path)))
    return {
        "verificationResult": {
            "signature": {"certificate": {
                "runInvocationURI": f"https://github.com/{REPO}/actions/runs/{run}/attempts/{attempt}",
            }},
            "statement": {
                "subject": [{"name": asset.name, "digest": {"sha256": asset.sha256}} for asset in assets],
                "predicateType": G.PROVENANCE_TYPE,
                "predicate": {"runDetails": {"metadata": {
                    "invocationId": f"https://github.com/{REPO}/actions/runs/{RUN}/attempts/1",
                }}},
            },
        },
    }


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
        self.assertEqual([f.check for f in bad_ref], ["run-policy"])
        missing = G.check_run_policy(event="workflow_dispatch", ref=REF, create_release=True, secrets_present=dict(ok, windows=False, **{"release-manifest": False}))
        self.assertEqual(len(missing), 2)

    def test_run_policy_ignores_runs_that_publish_nothing(self):
        for event, create in (("workflow_dispatch", False), ("pull_request", True), ("release", True)):
            self.assertEqual(G.check_run_policy(event=event, ref="refs/heads/whatever", create_release=create, secrets_present={"windows": False}), [])

    def test_allowed_refs(self):
        for good in ("refs/heads/dev", "refs/heads/main", "refs/tags/1.2.3+4"):
            self.assertEqual(G.allowed_refs_for(good), [good])
        for bad in ("refs/heads/dev2", "refs/heads/x/dev", "refs/pull/5/merge", "", "dev"):
            self.assertEqual(G.allowed_refs_for(bad), [], bad)

    def test_decide_report_never_blocks_enforce_blocks(self):
        findings = [G.Finding("x", "bad"), G.Finding("y", "meh", severity="warn")]
        allowed, lines = G.decide(findings, "report")
        self.assertTrue(allowed)
        self.assertTrue(all(l.startswith("::warning::") for l in lines))
        allowed, lines = G.decide(findings, "enforce")
        self.assertFalse(allowed)
        self.assertTrue(lines[0].startswith("::error::") and lines[1].startswith("::warning::"))
        self.assertTrue(G.decide([G.Finding("y", "meh", severity="warn")], "enforce")[0])

    def test_source_commit_only_version_files_may_differ(self):
        same = G.check_source_commit("a" * 40, "a" * 40)
        self.assertEqual(same, [])
        ok = G.check_source_commit("a" * 40, "b" * 40, changed_files=lambda a, b: ["pubspec.yaml", "lib/main.dart", "tool/version/version.json"])
        self.assertEqual(ok, [])
        stray = G.check_source_commit("a" * 40, "b" * 40, changed_files=lambda a, b: ["pubspec.yaml", "lib/evil.dart"])
        self.assertEqual([f.check for f in stray], ["source-commit"])
        self.assertIn("lib/evil.dart", stray[0].message)

        def boom(a, b):
            raise RuntimeError("not an ancestor")

        self.assertTrue(G.check_source_commit("a" * 40, "b" * 40, changed_files=boom))

    def test_signature_files_must_all_be_present(self):
        names = list(G.SIGNATURE_FILES) + ["a.zip"]
        self.assertEqual(G.check_signature_files([{"name": n} for n in names]), [])
        for missing in G.SIGNATURE_FILES:
            findings = G.check_signature_files([{"name": n} for n in names if n != missing])
            self.assertTrue(any(missing in f.message for f in findings), missing)
        legacy = G.check_signature_files([{"name": n} for n in names + [A.LEGACY_MANIFEST]])
        self.assertTrue(any("not signed" in f.message for f in legacy))

    def test_attestation_checks_the_certificate_run_and_all_subjects_in_one_result(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / A.RECORD_FILE
            asset = A.Asset("a.zip", 1, "a" * 64)
            checksums = A.Asset(A.SUMS_NAME, 1, "c" * 64)
            path.write_text(json.dumps([vars(asset), vars(checksums)]))
            expected = dict(repository=REPO, ref=REF, trigger_commit=TRIGGER, run_id=RUN)
            good = verified_result(path, attempt=2)
            self.assertEqual(G.check_attestations([path], lambda *_a, **_kw: [good], **expected), [])
            cases = (
                [],
                [{}],
                [verified_result(path, run="1")],
                [verified_result(path, run=RUN + "8")],
                [verified_result(path, anchor=False)],
                [verified_result(path, assets=[asset])],  # SHA256SUMS is a subject too
                [verified_result(path, assets=[A.Asset("other.zip", asset.size, asset.sha256), checksums])],
                [verified_result(path, assets=[A.Asset(asset.name, asset.size, "b" * 64), checksums])],
                [verified_result(path, assets=[asset]), verified_result(path, assets=[checksums])],
            )
            for results in cases:
                with self.subTest(results=results):
                    self.assertEqual(
                        [f.check for f in G.check_attestations([path], lambda *_a, **_kw: results, **expected)],
                        ["attestation-invalid"],
                    )

    def test_attestation_subject_generation_hashes_nonempty_record_bytes(self):
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp)
            path = directory / A.RECORD_FILE
            path.write_bytes(b'[{"name":"a.zip","size":1,"sha256":"' + b"a" * 64 + b'"}]\r\n')
            output = directory / "subjects"
            self.assertEqual(release_cli.main(["attest-subjects", "--records", tmp, "--out", str(output)]), 0)
            self.assertEqual(S.parse_sums(output.read_text()), {"a.zip": "a" * 64, path.name: S.sha256_file(path)})
            path.write_text("[]\n")
            self.assertEqual(release_cli.main(["attest-subjects", "--records", tmp, "--out", str(output)]), 0)
            self.assertEqual(output.read_text(), "")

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
            "--source-ref", REF, "--predicate-type", G.PROVENANCE_TYPE, "--format", "json",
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
        self.release.mkdir()
        for name, content in {"otzaria-1.0-windows.exe": b"exe" * 50, "otzaria-android.apk": b"apk" * 50, "otzaria-1.0-linux.deb": b"deb" * 50}.items():
            (self.release / name).write_bytes(content)
        (self.release / A.LEGACY_MANIFEST).write_text('{"legacy": true}\n')
        # job records exactly as upload_release_assets.sh writes them
        records = self.work / "records" / "r1"
        records.mkdir(parents=True)
        (records / A.RECORD_FILE).write_text(json.dumps([{"name": a.name, "size": a.size, "sha256": a.sha256} for a in real_assets(self.release)]))
        self._build_and_sign()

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
            changed_files=lambda a, b: ["pubspec.yaml"],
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
        self.assertBlocked(self.gate(github), "is not signed")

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
        del github.verified[self.work / "records" / "r1" / A.RECORD_FILE]
        self.assertBlocked(self.gate(github), "no verified attestation")

    def test_another_run_with_a_matching_predicate_run_blocks(self):
        github = self.github()
        path = self.work / "records" / "r1" / A.RECORD_FILE
        github.verified[path] = [verified_result(path, run="88")]
        self.assertBlocked(self.gate(github), "no verified attestation")

    def test_report_mode_maps_github_failures_to_warnings(self):
        github = self.github()
        with patch.object(github, "list_assets", side_effect=SigningError("cannot list draft")):
            self.assertBlocked(self.gate(github), "cannot list draft")
            code, lines = self.gate(github, mode="report")
        self.assertEqual(code, 0)
        self.assertTrue(any(l.startswith("::warning::") and "cannot list draft" in l for l in lines))

    def test_manifest_for_another_tag_blocks(self):
        self.assertBlocked(self.gate(tag="2.0+9"), "releaseTag")

    def test_source_commit_that_differs_by_more_than_the_version_bump_blocks(self):
        self.assertBlocked(self.gate(changed_files=lambda a, b: ["pubspec.yaml", "lib/backdoor.dart"]), "lib/backdoor.dart")

    def test_a_branch_that_is_not_authorised_blocks_attestations(self):
        self.assertBlocked(self.gate(ref="refs/heads/random-branch"), "unauthorized ref")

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
