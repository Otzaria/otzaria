"""Ledger planning and publishing, against an in-memory GitHub and real throw-away TEST keys."""
import json
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE.parent))
sys.path.insert(0, str(HERE.parents[1]))
import ledger_publish as lp
import library_metadata as lm
from signing.providers.openpgp import OpenPgpProvider
from signing.release import assets as A
from signing.release import sums as S

BASH = shutil.which("bash")
HAVE_GPG = bool(BASH and shutil.which("gpg"))
APP_REPO, LEDGER, APP = "Otzaria/otzaria", "Otzaria/otzaria-library-metadata", "0.9.98.3+809"
NOW = datetime(2026, 12, 8, 12, 0, 0, tzinfo=timezone.utc)
CONTENT_A = {"libraryReleaseTag": "v42-20261206004418", "components": [{"type": "semantic-model", "size": 3}]}
CONTENT_B = {"libraryReleaseTag": "v43-20261207000000", "components": [{"type": "semantic-vectors", "size": 9}]}
MANIFEST = b'{"schemaVersion":1,"releaseTag":"0.9.98.3+809"}\n'


class FakeGh:
    def __init__(self, permanent_files):
        self.permanent = permanent_files  # {tag: {name: bytes}}
        self.releases, self.tags, self.calls = {}, set(), []
        self.fail_draft = False
        self.taken_on_first_tag = False

    def get(self, path):
        if path == f"repos/{LEDGER}/releases/latest":
            latest = [t for t, r in self.releases.items() if r["latest"]]
            if not latest:
                return None
            tag = latest[-1]
            return {"tag_name": tag, "draft": False, "prerelease": False,
                    "assets": [{"name": n} for n in self.releases[tag]["assets"]]}
        if path.startswith(f"repos/{LEDGER}/git/matching-refs/tags/"):
            return [{"ref": f"refs/tags/{t}"} for t in sorted(self.tags)]
        if path.startswith(f"repos/{LEDGER}/releases?"):
            return [{"tag_name": t, "draft": r["draft"]} for t, r in self.releases.items()]
        if path == f"repos/{LEDGER}":
            return {"default_branch": "main"}
        if path == f"repos/{LEDGER}/git/ref/heads/main":
            return {"object": {"sha": "a" * 40}}
        if path == f"repos/{APP_REPO}/releases/latest":
            return {"tag_name": APP}
        raise AssertionError(path)

    def create_tag(self, repo, tag, sha):
        self.calls.append(("create_tag", tag))
        if self.taken_on_first_tag:
            self.taken_on_first_tag = False
            self.tags.add(tag)
            raise lp.TagExists(tag)
        if tag in self.tags:
            raise lp.TagExists(tag)
        self.tags.add(tag)

    def download(self, repo, tag, names, directory):
        source = self.permanent[tag] if repo == APP_REPO else self.releases[tag]["assets"]
        for name in names:
            if name in source:
                (Path(directory) / name).write_bytes(source[name])

    def create_draft(self, repo, tag, title, notes, files):
        self.calls.append(("create_draft", tag))
        if self.fail_draft:
            raise RuntimeError("upload failed")
        self.releases[tag] = {"draft": True, "latest": False, "assets": {Path(f).name: Path(f).read_bytes() for f in files}}

    def set_latest(self, repo, tag):
        self.calls.append(("set_latest", tag))
        for release in self.releases.values():
            release["latest"] = False
        self.releases[tag]["latest"] = True

    def delete_release(self, tag):
        """What a writer can do even with Immutable Releases: the release goes, the tag stays burnt."""
        was_latest = self.releases.pop(tag)["latest"]
        if was_latest:
            remaining = sorted((int(t[5:]), t) for t, r in self.releases.items() if not r["draft"])
            if remaining:
                self.releases[remaining[-1][1]]["latest"] = True

    def publish(self, repo, tag):
        self.calls.append(("publish", tag))
        for release in self.releases.values():
            release["latest"] = False
        self.releases[tag].update(draft=False, latest=True)


@unittest.skipUnless(HAVE_GPG, "bash and gpg are required")
class Ledger(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        base = Path(cls.tmp.name)
        done = subprocess.run([BASH, str(HERE.parents[1] / "signing/scripts/new_openpgp_keys.sh"), "--test", "--out", str(base / "keys"),
                               "--subkey-expiry", "10y"], capture_output=True, text=True)
        assert done.returncode == 0, done.stderr
        cls.keys = base / "keys"
        cls.primary = re.search(r"primary key\s+(\w+)", (cls.keys / "fingerprints.txt").read_text()).group(1)
        folder = base / "permanent"
        folder.mkdir()
        (folder / A.LEGACY_MANIFEST).write_bytes(MANIFEST)
        (folder / "app.zip").write_bytes(b"zip")
        records = [A.Asset(p.name, p.stat().st_size, S.sha256_file(p)) for p in folder.iterdir()]
        (folder / A.SUMS_NAME).write_bytes(S.build_sums(records).encode())
        cls.sign(folder / A.SUMS_NAME)
        shutil.copy(cls.keys / A.SIGNING_KEY_NAME, folder / A.SIGNING_KEY_NAME)
        cls.permanent = {n: (folder / n).read_bytes() for n in lp.PERMANENT_FILES}

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    @classmethod
    def sign(cls, path, not_after=None):
        provider = OpenPgpProvider({"authorizedFingerprints": [cls.primary], "passphrase": "",
                                    "secretKey": (cls.keys / "release-signing-subkey.secret.asc").read_text()})
        try:
            if not_after is None:
                provider.sign(path)
            else:
                lm.sign_document(path, provider, not_after=not_after)
        finally:
            provider.cleanup()

    def setUp(self):
        self.gh = FakeGh({APP: self.permanent})
        self.work = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.work, ignore_errors=True)
        (self.work / "signing-key.asc").write_bytes((self.keys / A.SIGNING_KEY_NAME).read_bytes())

    def plan(self, content=CONTENT_A, now=NOW, app_tag=APP):
        return lp.plan(self.gh, LEDGER, APP_REPO, app_tag=app_tag, content=content, now=now, pinned=[self.primary], revoked=set())

    def publish(self, content=CONTENT_A, now=NOW, app_tag=APP):
        folder = Path(tempfile.mkdtemp(dir=self.work))
        shutil.copy(self.work / "signing-key.asc", folder / "signing-key.asc")
        return lp.publish(self.gh, LEDGER, APP_REPO, app_tag=app_tag, content=content, now=now, pinned=[self.primary],
                          revoked=set(), sign=self.sign, work=folder)

    def test_an_empty_ledger_issues_sequence_one_with_tag_then_draft_then_publish(self):
        self.assertEqual(self.plan(), {"issue": True, "reason": "first", "appTag": APP, "content": CONTENT_A})
        self.assertEqual(self.publish(), "meta-1")
        self.assertEqual(self.gh.calls, [("create_tag", "meta-1"), ("create_draft", "meta-1"), ("publish", "meta-1")])
        release = self.gh.releases["meta-1"]
        self.assertEqual(sorted(release["assets"]), sorted(lp.LEDGER_ASSETS))
        self.assertTrue(release["latest"] and not release["draft"])

    def test_new_content_gets_the_next_sequence_and_the_old_one_is_untouched(self):
        self.publish()
        first = dict(self.gh.releases["meta-1"]["assets"])
        self.assertEqual(self.plan(CONTENT_B)["reason"], "content")
        self.assertEqual(self.publish(CONTENT_B), "meta-2")
        self.assertEqual(self.gh.releases["meta-1"]["assets"], first)
        self.assertTrue(self.gh.releases["meta-2"]["latest"] and not self.gh.releases["meta-1"]["latest"])

    def test_nothing_is_issued_while_the_latest_is_current_and_content_unchanged(self):
        self.publish()
        decision = self.plan(now=NOW + timedelta(days=3))
        self.assertEqual((decision["issue"], decision["reason"]), (False, "current"))

    def test_renewal_is_a_new_sequence_with_the_same_content(self):
        self.publish()
        later = NOW + timedelta(days=10)
        self.assertEqual(self.plan(None, now=later)["reason"], "renewal")
        self.assertEqual(self.publish(CONTENT_A, now=later), "meta-2")
        old, new = (lm.parse_document(self.gh.releases[t]["assets"][lm.METADATA_NAME]) for t in ("meta-1", "meta-2"))
        self.assertEqual((old["contentDigest"], new["sequence"]), (new["contentDigest"], 2))
        self.assertNotEqual(old["notAfter"], new["notAfter"])

    def test_without_content_a_renewal_run_reuses_the_latest_content(self):
        self.publish(CONTENT_B)
        decision = self.plan(None, now=NOW + timedelta(days=10))
        self.assertEqual(decision["content"], CONTENT_B)

    def test_without_content_and_without_a_document_for_this_application_there_is_nothing_to_do(self):
        self.assertEqual(self.plan(None)["reason"], "no-content")

    def test_a_new_application_release_starts_its_own_document(self):
        self.publish()
        self.gh.permanent["0.9.99+1"] = self.permanent
        self.assertEqual(self.plan(CONTENT_A, app_tag="0.9.99+1")["reason"], "new-application-release")
        self.assertEqual(self.plan(None, app_tag="0.9.99+1")["reason"], "no-content")

    def test_a_burnt_tag_is_a_gap_not_a_failure(self):
        self.publish()
        self.gh.tags.add("meta-4")
        self.assertEqual(self.publish(CONTENT_B), "meta-5")

    def test_a_tag_taken_in_the_meantime_moves_to_the_next_sequence(self):
        self.gh.taken_on_first_tag = True
        self.assertEqual(self.publish(), "meta-2")
        self.assertEqual([c for c in self.gh.calls if c[0] == "create_tag"], [("create_tag", "meta-1"), ("create_tag", "meta-2")])

    def test_a_failed_upload_burns_the_sequence_and_publishes_nothing(self):
        self.gh.fail_draft = True
        with self.assertRaises(RuntimeError):
            self.publish()
        self.assertNotIn(("publish", "meta-1"), self.gh.calls)
        self.gh.fail_draft = False
        self.gh.releases.clear()
        self.assertEqual(self.publish(), "meta-2")

    def test_an_unverifiable_latest_stops_everything_before_any_tag_is_created(self):
        self.publish()
        asset = self.gh.releases["meta-1"]["assets"][lm.METADATA_NAME]
        self.gh.releases["meta-1"]["assets"][lm.METADATA_NAME] = asset.replace(b"v42", b"v99")
        self.gh.calls.clear()
        with self.assertRaisesRegex(ValueError, "does not verify"):
            self.plan(CONTENT_B)
        with self.assertRaisesRegex(ValueError, "does not verify"):
            self.publish(CONTENT_B)
        self.assertEqual(self.gh.calls, [])

    def test_orphan_tags_in_an_empty_ledger_only_move_the_sequence_forward(self):
        self.gh.tags.add("meta-3")
        self.assertEqual(self.plan()["reason"], "first")
        self.assertEqual(self.publish(), "meta-4")

    def test_a_latest_release_with_unexpected_assets_is_refused(self):
        self.publish()
        self.gh.releases["meta-1"]["assets"]["extra.txt"] = b"x"
        with self.assertRaisesRegex(ValueError, "not a well-formed issuance"):
            self.plan(CONTENT_B)

    def test_a_latest_whose_tag_does_not_match_its_sequence_is_refused(self):
        self.publish()
        self.gh.releases["meta-7"] = self.gh.releases.pop("meta-1")
        with self.assertRaisesRegex(ValueError, "does not match the signed sequence"):
            self.plan(CONTENT_B)


class NoMutationOfPublishedReleases(unittest.TestCase):
    def test_the_publisher_never_replaces_or_deletes_anything(self):
        source = (HERE / "ledger_publish.py").read_text(encoding="utf-8")
        for forbidden in ("--clobber", "delete-asset", '"delete"', "release upload", "-X\", \"DELETE", "git/refs/tags"):
            self.assertNotIn(forbidden, source, forbidden)
        edits = re.findall(r'"release", "edit"[^\]]*\]', source)
        self.assertEqual(len(edits), 2)
        self.assertIn("--draft=false", edits[0])
        # the only other edit repairs the Latest pointer; it can touch neither assets nor the draft state
        self.assertIn("--latest", edits[1])
        self.assertNotIn("--draft", edits[1])

    def test_the_workflow_template_is_split_into_a_keyless_plan_and_a_gated_publish(self):
        text = (HERE / "ledger-publish.yml").read_text(encoding="utf-8")
        plan_job, publish_job = text.split("\n  publish:", 1)
        self.assertNotIn("secrets.", plan_job)
        self.assertNotIn("environment:", plan_job)
        self.assertIn("contents: read", plan_job)
        self.assertNotIn("contents: write", plan_job)
        self.assertIn("environment: ledger-signing", publish_job)
        self.assertIn("contents: write", publish_job)
        self.assertIn("if: needs.plan.outputs.issue == 'true'", publish_job)
        self.assertRegex(text, r"concurrency:\s+group: library-metadata-ledger\s+cancel-in-progress: false")
        self.assertNotIn("--clobber", text)
        self.assertNotIn("ref: dev", text)
        self.assertIn("vars.OTZARIA_TOOLS_SHA", text)


@unittest.skipUnless(HAVE_GPG, "bash and gpg are required")
class Competition(Ledger):
    def test_a_lower_sequence_never_becomes_latest_when_a_higher_one_is_already_published(self):
        original = self.gh.create_draft

        def competing_draft(repo, tag, title, notes, files):
            original(repo, tag, title, notes, files)
            # while meta-1 is a draft, another run allocates and publishes meta-2
            self.gh.releases["meta-2"] = {"draft": False, "latest": True, "assets": {}}
            self.gh.tags.add("meta-2")

        self.gh.create_draft = competing_draft
        with self.assertRaises(lp.Superseded):
            self.publish()
        self.assertNotIn(("publish", "meta-1"), self.gh.calls)
        self.assertTrue(self.gh.releases["meta-2"]["latest"])
        self.assertTrue(self.gh.releases["meta-1"]["draft"])

    def test_latest_is_repaired_when_a_higher_sequence_appears_during_the_publish(self):
        original = self.gh.publish

        def racing_publish(repo, tag):
            self.gh.releases["meta-2"] = {"draft": False, "latest": False, "assets": {}}
            self.gh.tags.add("meta-2")
            original(repo, tag)

        self.gh.publish = racing_publish
        self.assertEqual(self.publish(), "meta-1")
        self.assertIn(("set_latest", "meta-2"), self.gh.calls)
        self.assertTrue(self.gh.releases["meta-2"]["latest"] and not self.gh.releases["meta-1"]["latest"])


@unittest.skipUnless(HAVE_GPG, "bash and gpg are required")
class DeletedLatest(Ledger):
    def test_deleting_the_latest_release_falls_back_and_the_next_sequence_skips_the_burnt_tag(self):
        self.publish()
        self.publish(CONTENT_B)
        self.assertEqual(self.publish(CONTENT_B, now=NOW + timedelta(days=10)), "meta-3")
        self.gh.delete_release("meta-3")
        self.assertTrue(self.gh.releases["meta-2"]["latest"], "Latest falls back to the previous issuance")
        self.assertIn("meta-3", self.gh.tags, "the tag of a deleted release stays")
        decision = self.plan(CONTENT_B, now=NOW + timedelta(days=10))
        self.assertEqual(decision["issue"], True, "the older latest is due for renewal")
        self.assertEqual(self.publish(CONTENT_B, now=NOW + timedelta(days=10)), "meta-4")
        self.assertTrue(self.gh.releases["meta-4"]["latest"])
        self.assertNotIn("meta-3", self.gh.releases)

    def test_deleting_the_only_release_leaves_an_empty_ledger_that_still_skips_the_burnt_tag(self):
        self.publish()
        self.gh.delete_release("meta-1")
        self.assertIsNone(self.gh.get(f"repos/{LEDGER}/releases/latest"))
        self.assertEqual(self.plan()["reason"], "first")
        self.assertEqual(self.publish(), "meta-2")


class PublishAppTag(unittest.TestCase):
    """Found by the first real Actions run: the publish job gets no workflow input, only the plan artifact."""

    def test_an_explicit_plan_tag_is_used_without_asking_for_the_latest_release(self):
        def boom():
            raise AssertionError("must not look up the latest release")
        decided = {"issue": True, "appTag": "0.0.1-test+1", "explicitAppTag": True}
        self.assertEqual(lp.publish_app_tag(decided, None, boom), "0.0.1-test+1")

    def test_an_implicit_plan_is_published_only_while_the_latest_release_is_unchanged(self):
        decided = {"issue": True, "appTag": "1.0.0+1", "explicitAppTag": False}
        self.assertEqual(lp.publish_app_tag(decided, None, lambda: "1.0.0+1"), "1.0.0+1")
        self.assertIsNone(lp.publish_app_tag(decided, None, lambda: "1.0.0+2"))

    def test_a_tag_given_to_publish_must_match_the_plan(self):
        decided = {"issue": True, "appTag": "1.0.0+1", "explicitAppTag": True}
        self.assertEqual(lp.publish_app_tag(decided, "1.0.0+1", lambda: "x"), "1.0.0+1")
        self.assertIsNone(lp.publish_app_tag(decided, "1.0.0+2", lambda: "x"))


if __name__ == "__main__":
    unittest.main()
