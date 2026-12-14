"""Scoped publication, ownership and renewal with real throw-away signing keys."""
import copy
import json
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE.parent))
sys.path.insert(0, str(HERE.parents[1]))
import ledger_publish as lp
import library_metadata as lm
import library_release_routing as routing
from signing.providers.openpgp import OpenPgpProvider
from signing.release import assets as A, sums as S

APP_REPO, LEDGER, APP = "Otzaria/otzaria", "Otzaria/otzaria-library-metadata", "0.9.98.3+809"
LIBRARY, OTHER_LIBRARY = "v42-20261206004418", "v43-20261207000000"
NOW = datetime.now(timezone.utc).replace(microsecond=0)
SHA = "a" * 40
CONTENT = {"libraryReleaseTag": LIBRARY, "components": [{"type": "semantic-model", "size": 3}]}


class FakeGh:
    def __init__(self, permanent):
        self.permanent, self.releases, self.tags, self.calls = permanent, {}, set(), []
        self.refs = {"heads/main": SHA}
        self.commits = {SHA: {"sha": SHA, "message": "initial", "tree": {"sha": "b" * 40}, "parents": []}}
        self.fail_draft = self.taken_on_first_tag = False

    @staticmethod
    def descriptor(tag, files, release_id=1, draft=False):
        return {"id": release_id, "tag_name": tag, "draft": draft, "prerelease": False, "immutable": not draft,
                "assets": [{"id": index, "name": n, "size": len(b), "state": "uploaded", "digest": "sha256:" + lm.sha256_hex(b)}
                           for index, (n, b) in enumerate(files.items(), 1)]}

    def get(self, path, **kwargs):
        if "/actions/runs?" in path:
            return {"total_count": 0, "workflow_runs": []}
        if path == f"repos/{LEDGER}/immutable-releases":
            return {"enabled": True}
        if path.startswith(f"repos/{LEDGER}/git/commits/"):
            return self.commits[path.rsplit("/", 1)[1]]
        if path.startswith(f"repos/{LEDGER}/git/ref/"):
            from urllib.parse import unquote
            name = unquote(path.split("/git/ref/", 1)[1])
            sha = self.refs.get(name)
            if sha is None and name.startswith("tags/") and name[5:] in self.tags:
                sha = SHA
            return {"object": {"type": "commit", "sha": sha}} if sha else None
        if path.startswith(f"repos/{APP_REPO}/git/ref/tags/"):
            return {"object": {"type": "commit", "sha": SHA}}
        if path.startswith(f"repos/{LEDGER}/git/matching-refs/tags/"):
            prefix = path.split("tags/", 1)[1]
            return [{"ref": f"refs/tags/{t}"} for t in sorted(self.tags) if t.startswith(prefix)]
        if path.startswith(f"repos/{LEDGER}/releases/tags/"):
            tag = path.split("tags/", 1)[1]
            release = self.releases.get(tag)
            return self.descriptor(tag, release["assets"], 2, release["draft"]) if release else None
        if path == f"repos/{LEDGER}":
            return {"default_branch": "main"}
        if path == f"repos/{LEDGER}/git/ref/heads/main":
            return {"object": {"sha": SHA}}
        if path.startswith(f"repos/{APP_REPO}/releases/tags/"):
            from urllib.parse import unquote
            tag = unquote(path.split("tags/", 1)[1])
            return self.descriptor(tag, self.permanent[tag])
        if path == f"repos/{APP_REPO}/releases/1":
            return self.descriptor(APP, self.permanent[APP])
        raise AssertionError(path)

    def create_tag(self, repo, tag, sha):
        self.calls.append(("create_tag", tag))
        if self.taken_on_first_tag and lp.TAG_PATTERN.fullmatch(tag):
            self.taken_on_first_tag = False
            self.tags.add(tag)
            self.refs["tags/" + tag] = sha
            raise lp.TagExists(tag)
        if tag in self.tags:
            raise lp.TagExists(tag)
        self.tags.add(tag)
        self.refs["tags/" + tag] = sha

    def create_commit(self, repo, message, tree, parent):
        value = {"message": message, "tree": {"sha": tree}, "parents": [{"sha": parent}]}
        sha = lm.sha256_hex(json.dumps(value, sort_keys=True).encode())[:40]
        self.commits[sha] = dict(value, sha=sha)
        return sha

    def create_counter(self, repo, name, sha):
        if "heads/" + name in self.refs:
            raise RuntimeError("counter already exists")
        self.refs["heads/" + name] = sha

    def advance_counter(self, repo, name, sha):
        key = "heads/" + name
        if self.refs[key] not in (sha, self.commits[sha]["parents"][0]["sha"]):
            return False
        self.refs[key] = sha
        return True

    def download(self, repo, tag, names, directory):
        source = self.permanent[tag] if repo == APP_REPO else self.releases[tag]["assets"]
        for name in names:
            (directory / name).write_bytes(source[name])

    def create_draft(self, repo, tag, title, notes, files):
        self.calls.append(("create_draft", tag))
        if self.fail_draft:
            raise RuntimeError("upload failed")
        self.releases[tag] = {"draft": True, "assets": {p.name: p.read_bytes() for p in files}}

    def publish(self, repo, tag):
        self.calls.append(("publish", tag))
        self.releases[tag]["draft"] = False


@unittest.skipUnless(shutil.which("bash") and shutil.which("gpg"), "bash and gpg required")
class Ledger(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        root = Path(cls.tmp.name)
        cls.keys = root / "keys"
        result = subprocess.run(["bash", str(HERE.parents[1] / "signing/scripts/new_openpgp_keys.sh"),
            "--test", "--out", str(cls.keys), "--subkey-expiry", "10y"], capture_output=True, text=True)
        assert result.returncode == 0, result.stderr
        cls.primary = re.search(r"primary key\s+(\w+)", (cls.keys / "fingerprints.txt").read_text()).group(1)
        folder = root / "permanent"
        folder.mkdir()
        (folder / A.LEGACY_MANIFEST).write_text(json.dumps({"schemaVersion": 1, "releaseTag": APP,
            "libraryReleaseTag": LIBRARY, "components": []}) + "\n")
        (folder / A.ASSETS_MANIFEST).write_text(json.dumps({"repository": APP_REPO, "releaseTag": APP,
            "sourceCommit": SHA}) + "\n")
        shutil.copy(cls.keys / A.SIGNING_KEY_NAME, folder / A.SIGNING_KEY_NAME)
        (folder / "app.zip").write_bytes(b"tiny-test-app")
        for name in (A.LEGACY_MANIFEST, A.ASSETS_MANIFEST):
            cls.sign(folder / name)
        records = [A.Asset(p.name, p.stat().st_size, S.sha256_file(p)) for p in folder.iterdir()]
        (folder / A.SUMS_NAME).write_text(S.build_sums(records))
        cls.sign(folder / A.SUMS_NAME)
        cls.permanent = {p.name: p.read_bytes() for p in folder.iterdir()}

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    @classmethod
    def sign(cls, path, not_after=None):
        provider = OpenPgpProvider({"authorizedFingerprints": [cls.primary], "passphrase": "",
            "secretKey": (cls.keys / "release-signing-subkey.secret.asc").read_text()})
        try:
            if not_after:
                lm.sign_document(path, provider, not_after=not_after)
            else:
                provider.sign(path)
        finally:
            provider.cleanup()

    def setUp(self):
        self.gh = FakeGh({APP: dict(self.permanent)})
        self.policy = {"schemaVersion": 1, "ledgerRepository": LEDGER, "applications": {APP: {
            "sourceCommit": SHA, "appSha256sumsDigest": lm.sha256_hex(self.permanent[A.SUMS_NAME]),
            "permanentManifestDigest": lm.sha256_hex(self.permanent[A.LEGACY_MANIFEST])}}}
        self.tmp_work = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp_work.cleanup)

    def plan(self, content=CONTENT, now=NOW, library=LIBRARY):
        return lp.plan(self.gh, LEDGER, APP_REPO, app_tag=APP, library_tag=library, content=content,
                       now=now, pinned=[self.primary], revoked=set(), policy=self.policy)

    def publish(self, content=CONTENT, now=NOW, library=LIBRARY, **kwargs):
        work = Path(tempfile.mkdtemp(dir=self.tmp_work.name))
        shutil.copy(self.keys / A.SIGNING_KEY_NAME, work / "signing-key.asc")
        return lp.publish(self.gh, LEDGER, APP_REPO, app_tag=APP, library_tag=library, content=content,
                          now=now, pinned=[self.primary], revoked=set(), sign=self.sign, work=work, policy=self.policy, **kwargs)

    def test_reservation_and_scoped_release_are_separate_and_latest_is_not_used(self):
        tag = lm.issuance_tag(APP, LIBRARY, 1)
        self.assertEqual(self.plan()["reason"], "first")
        self.assertEqual(self.publish(), tag)
        visible = [call for call in self.gh.calls if call[1].startswith("meta-")]
        self.assertEqual(visible, [("create_tag", "meta-1"), ("create_tag", tag),
                                        ("create_draft", tag), ("publish", tag)])
        self.assertNotIn("meta-1", self.gh.releases)

    def test_two_libraries_are_independent_but_sequences_are_global(self):
        first = self.publish()
        other = dict(CONTENT, libraryReleaseTag=OTHER_LIBRARY)
        second = self.publish(other, library=OTHER_LIBRARY)
        self.assertEqual(second, lm.issuance_tag(APP, OTHER_LIBRARY, 2))
        self.assertFalse(self.plan()["issue"])
        self.assertEqual(self.plan(None)["content"] if self.plan(None).get("content") else None, None)
        self.assertFalse(self.gh.releases[first]["draft"])

    def test_a_renewal_reuses_exact_content_with_a_new_sequence(self):
        old = self.publish()
        later = NOW + timedelta(days=10)
        decision = self.plan(None, now=later)
        self.assertEqual((decision["reason"], decision["content"]), ("renewal", CONTENT))
        new = self.publish(now=later, expected_previous=decision["previous"], expected_sources=decision["sources"])
        before, after = [lm.parse_document(self.gh.releases[t]["assets"][lm.METADATA_NAME]) for t in (old, new)]
        self.assertEqual(before["contentDigest"], after["contentDigest"])
        self.assertEqual(after["sequence"], 2)
        self.assertNotEqual(before["notAfter"], after["notAfter"])

    def test_an_older_queued_plan_cannot_replace_a_newer_signed_content_revision(self):
        self.publish()
        stale = self.plan(dict(CONTENT, components=[{"type": "semantic-model", "size": 4}]))
        changed = dict(CONTENT, components=[{"type": "semantic-model", "size": 5}])
        self.publish(changed)
        self.gh.calls.clear()
        with self.assertRaises(lp.StalePlan):
            self.publish(stale["content"], expected_previous=stale["previous"])
        self.assertEqual(self.gh.calls, [])

    def test_unchanged_content_is_rechecked_before_allocating_or_signing(self):
        self.publish()
        self.gh.calls.clear()
        self.assertIsNone(self.publish())
        self.assertEqual(self.gh.calls, [])

    def test_content_change_within_the_pair_is_an_update(self):
        self.publish()
        changed = dict(CONTENT, components=[{"type": "semantic-vectors", "size": 9}])
        self.assertEqual(self.plan(changed)["reason"], "content")
        self.assertEqual(self.publish(changed), lm.issuance_tag(APP, LIBRARY, 2))

    def test_content_cannot_be_relabelled_to_a_different_library(self):
        with self.assertRaisesRegex(ValueError, "another library"):
            self.plan(library=OTHER_LIBRARY)
        self.assertEqual(self.gh.calls, [])

    def test_unknown_ownership_and_changed_pins_stop_before_any_mutation(self):
        for policy in (routing.empty_policy(), {**self.policy, "ledgerRepository": "Other/repo"}):
            with patch.object(routing, "load_policy", return_value=policy):
                with self.assertRaises(ValueError):
                    routing.require_ledger_writer(APP, LEDGER)
        self.policy["applications"][APP]["permanentManifestDigest"] = "0" * 64
        with self.assertRaisesRegex(ValueError, "permanent metadata changed"):
            self.publish()
        self.assertEqual(self.gh.calls, [])

    def test_bad_newest_is_never_replaced_by_a_valid_older_document(self):
        self.publish()
        latest = self.publish(now=NOW + timedelta(days=10))
        blob = self.gh.releases[latest]["assets"][lm.METADATA_NAME]
        self.gh.releases[latest]["assets"][lm.METADATA_NAME] = blob.replace(b"semantic-model", b"semantic-other")
        self.gh.calls.clear()
        with self.assertRaisesRegex(ValueError, "does not verify"):
            self.plan(now=NOW + timedelta(days=10))
        self.assertEqual(self.gh.calls, [])

    def test_published_unexpected_asset_is_not_a_discovery_gap(self):
        tag = self.publish()
        self.gh.releases[tag]["assets"]["extra"] = b"x"
        with self.assertRaisesRegex(ValueError, "well-formed"):
            self.plan()

    def test_tag_sequence_must_match_signed_sequence(self):
        tag = self.publish()
        wrong = lm.issuance_tag(APP, LIBRARY, 7)
        self.gh.releases[wrong] = self.gh.releases.pop(tag)
        self.gh.tags.add(wrong)
        with self.assertRaisesRegex(ValueError, "signed sequence"):
            self.plan()

    def test_missing_or_draft_issuances_are_gaps_and_reserved_numbers_remain_burnt(self):
        self.gh.tags.update({"meta-3", lm.issuance_tag(APP, LIBRARY, 3)})
        self.gh.releases[lm.issuance_tag(APP, LIBRARY, 3)] = {"draft": True, "assets": {}}
        self.assertEqual(self.publish(), lm.issuance_tag(APP, LIBRARY, 4))

    def test_atomic_reservation_collision_moves_forward(self):
        self.gh.taken_on_first_tag = True
        self.assertEqual(self.publish(), lm.issuance_tag(APP, LIBRARY, 2))

    def test_failed_draft_burns_both_tags_without_reusing_its_sequence(self):
        self.gh.fail_draft = True
        with self.assertRaises(RuntimeError):
            self.publish()
        self.gh.fail_draft = False
        self.assertEqual(self.publish(), lm.issuance_tag(APP, LIBRARY, 2))

    def test_first_enrollment_authenticates_all_permanent_documents_and_pins_bytes(self):
        with patch("ledger_sync.target_catalog", return_value=(b"catalog", "vectors-model-")):
            proposed = lp.enroll(self.gh, APP_REPO, APP, LEDGER, policy=routing.empty_policy(),
                                pinned=[self.primary], revoked=set())
        self.assertEqual(proposed, self.policy)
        self.assertEqual(self.gh.calls, [])

    def test_renewal_is_allowed_for_expired_but_authentic_latest(self):
        self.publish()
        self.assertEqual(self.plan(None, now=NOW + timedelta(days=20))["reason"], "renewal")


class DiscoveryBounds(unittest.TestCase):
    def test_source_snapshot_pins_asset_identity_and_release_body_as_well_as_hashes(self):
        from unittest.mock import Mock
        asset = {"kind": "single", "repository": "Otzaria/models", "releaseTag": "model-1",
                 "name": "model.bin", "size": 3, "sha256": "a" * 64}
        release = {"id": 9, "tag_name": "model-1", "draft": False, "prerelease": False, "body": "manifest digest",
                   "assets": [{"id": 7, "name": "model.bin", "size": 3, "digest": "sha256:" + "a" * 64,
                               "state": "uploaded", "browser_download_url": "https://github.com/Otzaria/models/releases/download/model-1/model.bin"}]}
        gh = Mock()
        gh.get.return_value = release
        content = {"components": [{"assets": [asset]}]}
        first = lp.source_snapshots(gh, content)
        for field, changed in (("id", 8), ("browser_download_url", "other")):
            old = release["assets"][0][field]
            release["assets"][0][field] = changed
            self.assertNotEqual(first, lp.source_snapshots(gh, content))
            release["assets"][0][field] = old
        release["body"] = "changed"
        self.assertNotEqual(first, lp.source_snapshots(gh, content))
        release["assets"][0]["digest"] = "sha256:" + "b" * 64
        with self.assertRaises(lp.StalePlan):
            lp.source_snapshots(gh, content)

    def test_disabling_immutable_releases_stops_before_tag_allocation(self):
        from unittest.mock import Mock
        gh, sign = Mock(), Mock()
        gh.get.return_value = {"enabled": False}
        with patch.object(lp, "plan", return_value={"issue": True, "previous": None}):
            with self.assertRaisesRegex(ValueError, "Immutable Releases"):
                lp.publish(gh, LEDGER, APP_REPO, app_tag=APP, library_tag=LIBRARY, content=CONTENT,
                           now=NOW, pinned=[], revoked=set(), sign=sign, work=Path("unused"), policy={})
        gh.create_tag.assert_not_called()
        sign.assert_not_called()

    def test_unknown_or_truncated_ref_lists_fail(self):
        for rows in (None, {}, [{"ref": "refs/tags/" + lm.issuance_tag(APP, LIBRARY, 1)}] * 512,
                     [{"ref": "refs/tags/foreign"}]):
            with self.subTest(rows_type=type(rows)), patch.object(lp.Gh, "get", return_value=rows):
                with self.assertRaises(ValueError):
                    list(lp.scoped_releases(lp.Gh(), LEDGER, APP, LIBRARY))

    def test_lookup_budget_is_enforced_on_missing_releases(self):
        gh = FakeGh({})
        gh.tags = {lm.issuance_tag(APP, LIBRARY, n) for n in range(1, 66)}
        with self.assertRaisesRegex(ValueError, "budget"):
            list(lp.scoped_releases(gh, LEDGER, APP, LIBRARY))

    def test_transport_rejects_paginated_or_oversized_responses(self):
        for stdout in (b'HTTP/2 200\nLink: next\n\n[]', b'HTTP/2 200\n\n' + b'x' * 20):
            with patch.object(lp.subprocess, "run", return_value=subprocess.CompletedProcess([], 0, stdout, b"")):
                with self.assertRaisesRegex(ValueError, "incomplete or oversized"):
                    lp.Gh().get("unused", max_bytes=10)

    def test_global_allocator_counts_scoped_tags_even_if_reservation_was_removed(self):
        gh = FakeGh({})
        gh.tags = {lm.issuance_tag(APP, LIBRARY, 91), "meta-80"}
        self.assertEqual(sorted(lp.tag_numbers(gh, LEDGER)), [80, 91])

    def test_no_global_latest_or_mutation_of_existing_published_assets(self):
        source = (HERE / "ledger_publish.py").read_text()
        for forbidden in ("releases/latest", "--clobber", "set_latest", '"--latest"'):
            self.assertNotIn(forbidden, source)


if __name__ == "__main__":
    unittest.main()
