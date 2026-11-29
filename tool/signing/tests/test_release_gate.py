"""The Release Verification Gate against a realistic fake draft release.

A real signed release folder (gpg, TEST keys) is served by a fake GitHub; attestations are
synthetic in-toto statements shaped like GitHub's SLSA build provenance. Each row of the
plan's "check -> on failure" table is exercised, in both report and enforce mode."""
import base64
import hashlib
import json
import re
import shutil
import subprocess
import tempfile
import unittest
from datetime import date
from pathlib import Path

from signing.common.provider import SigningError
from signing.providers.openpgp import OpenPgpProvider
from signing.release import assets as A
from signing.release import cli as release_cli
from signing.release import gate as G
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


def statement(asset, *, repo=REPO, path=G.WORKFLOW_PATH, ref=REF, commit=TRIGGER, run=RUN, sha=None, ptype=G.PROVENANCE_TYPE):
    return {
        "_type": "https://in-toto.io/Statement/v1",
        "subject": [{"name": asset.name, "digest": {"sha256": sha or asset.sha256}}],
        "predicateType": ptype,
        "predicate": {
            "buildDefinition": {
                "externalParameters": {"workflow": {"ref": ref, "repository": f"https://github.com/{repo}", "path": path}},
                "resolvedDependencies": [{"uri": f"git+https://github.com/{repo}@{ref}", "digest": {"gitCommit": commit}}],
            },
            "runDetails": {"metadata": {"invocationId": f"https://github.com/{repo}/actions/runs/{run}/attempts/1"}},
        },
    }


class FakeGitHub:
    def __init__(self, folder: Path, extra_assets=()):
        self.folder = folder
        self.assets = []
        self.statements = {}
        for index, path in enumerate(sorted(p for p in folder.iterdir() if p.is_file())):
            digest = hashlib.sha256(path.read_bytes()).hexdigest()
            self.assets.append({"id": index + 1, "name": path.name, "size": path.stat().st_size,
                                "digest": f"sha256:{digest}", "state": "uploaded"})
        self.assets += list(extra_assets)

    def list_assets(self):
        return [dict(a) for a in self.assets]

    def download_asset(self, asset, destination):
        shutil.copy(self.folder / asset["name"], destination)

    def attestations(self, sha256):
        return self.statements.get(sha256, [])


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

    def test_required_build_jobs(self):
        self.assertEqual(G.check_required_records(["a", "b"], ["a"]), [])
        self.assertTrue(G.check_required_records(["a"], ["a", "windows"]))

    def test_attestation_rules(self):
        asset = A.Asset("a.zip", 1, "a" * 64)
        kw = dict(repository=REPO, allowed_refs=[REF], trigger_commit=TRIGGER, run_id=RUN)
        self.assertEqual(G.check_attestation(asset, [statement(asset)], **kw), [])
        cases = {
            "no attestation": [],
            "other repository": [statement(asset, repo="evil/otzaria")],
            "other workflow": [statement(asset, path=".github/workflows/evil.yml")],
            "other ref": [statement(asset, ref="refs/heads/feature")],
            "other commit": [statement(asset, commit="e" * 40)],
            "other run": [statement(asset, run="1")],
            "other subject": [statement(asset, sha="b" * 64)],
            "other predicate": [statement(asset, ptype="https://example.com/other")],
            "empty statement": [{}],
        }
        for name, statements in cases.items():
            self.assertTrue(G.check_attestation(asset, statements, **kw), name)
        # one good attestation among bad ones is enough
        self.assertEqual(G.check_attestation(asset, [statement(asset, repo="evil/x"), statement(asset)], **kw), [])

    def test_api_response_parsing_ignores_garbage(self):
        asset = A.Asset("a.zip", 1, "a" * 64)
        good = {"bundle": {"dsseEnvelope": {"payload": base64.b64encode(json.dumps(statement(asset)).encode()).decode()}}}
        response = {"attestations": [good, {"bundle": {}}, {"nope": 1}, {"bundle": {"dsseEnvelope": {"payload": "!!!"}}}]}
        self.assertEqual(len(G.statements_from_api_response(response)), 1)
        self.assertEqual(G.statements_from_api_response({}), [])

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


class AttestationLookupBudgetTest(unittest.TestCase):
    """A repository without attestations (or a slow index) must not cost minutes per asset."""

    def make(self, responses):
        from signing.release.github_api import GitHub

        sleeps = []
        github = GitHub("o/r", "1", retry_budget=30, retry_delay=10, sleep=sleeps.append)
        calls = []

        def fake_gh(args, check=True):
            calls.append(args)
            code, body = responses(len(calls))
            return subprocess.CompletedProcess(args, code, body, b"")

        github._gh = fake_gh
        return github, sleeps, calls

    def test_a_missing_attestation_costs_at_most_the_shared_budget_across_all_assets(self):
        github, sleeps, calls = self.make(lambda n: (1, b""))
        for index in range(100):
            self.assertEqual(github.attestations(f"{index:064x}"), [])
        self.assertEqual(sum(sleeps), 30)  # the whole release waited 30 s, not 100 x 30 s
        self.assertEqual(len(calls), 100 + 3)

    def test_a_late_index_is_found_on_a_retry(self):
        asset = A.Asset("a.zip", 1, "a" * 64)
        body = json.dumps({"attestations": [{"bundle": {"dsseEnvelope": {"payload": base64.b64encode(json.dumps(statement(asset)).encode()).decode()}}}]}).encode()
        github, sleeps, calls = self.make(lambda n: (0, body) if n >= 3 else (1, b""))
        self.assertEqual(len(github.attestations(asset.sha256)), 1)
        self.assertEqual(sleeps, [10, 10])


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
        finally:
            provider.cleanup()

    def github(self):
        github = FakeGitHub(self.release)
        for asset in A.load_records([self.work / "records"]):
            github.statements[asset.sha256] = [statement(asset)]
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
        for asset in A.load_records([self.work / "records"]):
            github.statements[asset.sha256] = [statement(asset)]
        self.assertBlocked(self.gate(github), "signature")

    def test_the_wrong_pinned_key_blocks(self):
        self.assertBlocked(self.gate(fingerprints={"AB" * 20}), "unauthorized key")

    def test_no_authorized_key_blocks(self):
        self.assertBlocked(self.gate(fingerprints=set()), "no authorized release key")

    def test_missing_attestation_blocks(self):
        github = self.github()
        victim = real_assets(self.release)[0]
        github.statements.pop(victim.sha256)
        self.assertBlocked(self.gate(github), f"{victim.name} has no attestation")

    def test_attestation_from_another_repository_blocks(self):
        github = self.github()
        victim = real_assets(self.release)[0]
        github.statements[victim.sha256] = [statement(victim, repo="evil/otzaria")]
        self.assertBlocked(self.gate(github), "built by repository")

    def test_attestation_from_another_workflow_blocks(self):
        github = self.github()
        victim = real_assets(self.release)[0]
        github.statements[victim.sha256] = [statement(victim, path=".github/workflows/other.yml")]
        self.assertBlocked(self.gate(github), "built by workflow")

    def test_manifest_for_another_tag_blocks(self):
        self.assertBlocked(self.gate(tag="2.0+9"), "releaseTag")

    def test_source_commit_that_differs_by_more_than_the_version_bump_blocks(self):
        self.assertBlocked(self.gate(changed_files=lambda a, b: ["pubspec.yaml", "lib/backdoor.dart"]), "lib/backdoor.dart")

    def test_a_branch_that_is_not_authorised_blocks_attestations(self):
        self.assertBlocked(self.gate(ref="refs/heads/random-branch"), "built on ref")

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
        github.statements.clear()
        github.assets = [a for a in github.assets if a["name"] != "SHA256SUMS.asc"]
        code, lines = self.gate(github, mode="report")
        self.assertEqual(code, 0)
        self.assertTrue(any("no attestation" in l for l in lines))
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
