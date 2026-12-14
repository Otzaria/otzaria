import base64
import json
import subprocess
import sys
import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import ledger_sync as sync
import library_release_routing as routing

APP, APP2, LIBRARY, OLD = "1+1", "2+2", "v50-20261214000000", "v49-20261213000000"
ENTRY = {"sourceCommit": "a" * 40, "appSha256sumsDigest": "b" * 64, "permanentManifestDigest": "c" * 64}
POLICY = {"schemaVersion": 1, "ledgerRepository": "Otzaria/otzaria-library-metadata",
          "applications": {APP: ENTRY, APP2: dict(ENTRY, sourceCommit="d" * 40)}}
NOW = datetime.now(timezone.utc)


class ReconciliationTests(unittest.TestCase):
    def test_no_enrollment_is_a_public_noop_without_network_or_signing(self):
        gh = Mock()
        result = sync.plan_all(gh, policy=routing.empty_policy(), now=NOW, pinned=[], revoked=set())
        self.assertEqual(result, {"schemaVersion": 1, "issue": False, "requests": [], "plans": []})
        gh.get.assert_not_called()

    def test_latest_library_is_prepared_for_each_registered_app_with_its_own_catalog_and_old_scopes_renew(self):
        gh = Mock()
        gh.get.return_value = {"tag_name": LIBRARY, "draft": False, "prerelease": False}
        produced, planned = [], []
        def produce(gh, **kw):
            produced.append((kw["catalog"], kw["library_tag"]))
            return {"libraryReleaseTag": kw["library_tag"], "components": [{"catalog": kw["catalog"].decode()}]}
        def plan(gh, repo, app_repo, **kw):
            planned.append((kw["app_tag"], kw["library_tag"], kw["content"]))
            return {"issue": True, "appTag": kw["app_tag"], "libraryTag": kw["library_tag"],
                    "content": kw["content"], "baseline": ENTRY}
        with patch.object(sync.lp, "fetch_permanent", return_value=({"libraryReleaseTag": LIBRARY}, "a" * 40)), \
             patch.object(sync, "target_catalog", side_effect=lambda gh, repo, sha: (sha.encode(), "vectors-model-")), \
             patch.object(sync, "scoped_libraries", return_value={OLD}), patch.object(sync.lp, "plan", side_effect=plan):
            result = sync.plan_all(gh, policy=POLICY, now=NOW, pinned=[], revoked=set(), produce=produce)
        self.assertEqual(set(produced), {(b"a" * 40, LIBRARY), (b"d" * 40, LIBRARY),
                                        (b"a" * 40, OLD), (b"d" * 40, OLD)})
        self.assertEqual({(app, lib) for app, lib, _ in planned}, {(APP, LIBRARY), (APP, OLD), (APP2, LIBRARY), (APP2, OLD)})
        self.assertTrue(all(content["libraryReleaseTag"] == lib for _, lib, content in planned))
        self.assertEqual(len(result["plans"]), 4)

    def test_missing_vectors_request_the_exact_source_and_do_not_discard_renewals(self):
        gh = Mock()
        gh.get.return_value = {"tag_name": LIBRARY, "draft": False, "prerelease": False}
        with patch.object(sync.lp, "fetch_permanent", return_value=({"libraryReleaseTag": LIBRARY}, "a" * 40)), \
             patch.object(sync, "target_catalog", return_value=(b"catalog", "vectors-model-")), \
             patch.object(sync, "scoped_libraries", return_value={OLD}), \
             patch.object(sync.lp, "latest_verified", return_value=({"sequence": 1}, False)), \
             patch.object(sync.lp, "plan", side_effect=lambda *args, **kw: {"issue": kw["library_tag"] == OLD, "libraryTag": kw["library_tag"]}):
            result = sync.plan_all(gh, policy=POLICY, now=NOW, pinned=[], revoked=set(),
                produce=lambda *a, **kw: None if kw["library_tag"] == LIBRARY else {"libraryReleaseTag": OLD, "components": []})
        self.assertEqual({row["sourceCommit"] for row in result["requests"]}, {"a" * 40, "d" * 40})
        self.assertEqual(len(result["plans"]), 2)
        self.assertTrue(result["issue"])

    def test_identical_catalog_bytes_share_content_generation_between_app_commits(self):
        gh = Mock()
        gh.get.return_value = {"tag_name": LIBRARY, "draft": False, "prerelease": False}
        produce = Mock(return_value={"libraryReleaseTag": LIBRARY, "components": []})
        with patch.object(sync.lp, "fetch_permanent", return_value=({"libraryReleaseTag": LIBRARY}, "a" * 40)), \
             patch.object(sync, "target_catalog", return_value=(b"same-catalog", ["vectors-model-"])), \
             patch.object(sync, "scoped_libraries", return_value=set()), \
             patch.object(sync.lp, "plan", return_value={"issue": False}):
            sync.plan_all(gh, policy=POLICY, now=NOW, pinned=[], revoked=set(), produce=produce)
        produce.assert_called_once()

    def test_public_planning_budget_fails_before_a_partial_plan_can_reach_signing(self):
        gh = Mock()
        gh.get.return_value = {"tag_name": LIBRARY, "draft": False, "prerelease": False}
        with patch.object(sync.time, "monotonic", side_effect=[0, sync.PLANNING_SECONDS]), \
             patch.object(sync.lp, "fetch_permanent") as fetch:
            with self.assertRaisesRegex(ValueError, "no partial plan"):
                sync.plan_all(gh, policy=POLICY, now=NOW, pinned=[], revoked=set())
        fetch.assert_not_called()

    def test_a_broken_newest_scope_stops_all_planning_instead_of_enabling_legacy(self):
        gh = Mock()
        gh.get.return_value = {"tag_name": LIBRARY, "draft": False, "prerelease": False}
        with patch.object(sync.lp, "fetch_permanent", return_value=({"libraryReleaseTag": LIBRARY}, "a" * 40)), \
             patch.object(sync, "target_catalog", return_value=(b"catalog", "vectors-model-")), \
             patch.object(sync, "scoped_libraries", side_effect=ValueError("newest signature invalid")):
            with self.assertRaisesRegex(ValueError, "signature invalid"):
                sync.plan_all(gh, policy=POLICY, now=NOW, pinned=[], revoked=set())

    def test_catalog_and_reader_are_loaded_as_data_from_the_pinned_commit(self):
        raw = json.dumps({"schemaVersion": 1, "replaceLegacySelection": True, "recommended": "model", "profiles": [
            {"id": "model", "vectorReleasePrefix": "vectors-my-model-"}]}).encode()
        paths = []
        def get(path):
            paths.append(path)
            data = raw if "/assets/" in path else b"json['schemaVersion'] != 1"
            return {"type": "file", "encoding": "base64", "size": len(data), "content": base64.b64encode(data).decode()}
        gh = Mock()
        gh.get.side_effect = get
        self.assertEqual(sync.target_catalog(gh, "Otzaria/otzaria", "a" * 40), (raw, ["vectors-my-model-"]))
        self.assertTrue(all(path.endswith("?ref=" + "a" * 40) for path in paths))
        with patch.object(sync, "source_file", side_effect=[raw, b"unsupported reader"]):
            with self.assertRaisesRegex(ValueError, "unsupported catalog reader"):
                sync.target_catalog(gh, "Otzaria/otzaria", "a" * 40)

    def test_missing_vectors_are_distinguished_from_a_malformed_published_release(self):
        gh = Mock()
        with tempfile.TemporaryDirectory() as tmp:
            gh.get.return_value = None
            self.assertIsNone(sync.components_for(gh, library_tag=LIBRARY, catalog=b"{}", prefixes=["vectors-model-"], work=Path(tmp)))
            gh.get.return_value = {"tag_name": "wrong", "draft": False, "prerelease": False}
            with self.assertRaises(ValueError):
                sync.components_for(gh, library_tag=LIBRARY, catalog=b"{}", prefixes=["vectors-model-"], work=Path(tmp))

    def test_a_failed_strict_producer_never_publishes_empty_components(self):
        gh = Mock()
        gh.get.return_value = {"tag_name": "vectors-model-" + LIBRARY, "draft": False, "prerelease": False}
        with tempfile.TemporaryDirectory() as tmp:
            run = Mock(side_effect=subprocess.CalledProcessError(1, ["dart"]))
            with self.assertRaises(subprocess.CalledProcessError):
                sync.components_for(gh, library_tag=LIBRARY, catalog=b"{}", prefixes=["vectors-model-"], work=Path(tmp), run=run)
            self.assertIn("--strict", run.call_args.args[0])
            self.assertIn("--all-profiles", run.call_args.args[0])

    def test_missing_second_profile_does_not_publish_the_first_profile_alone(self):
        gh = Mock()
        gh.get.side_effect = [
            {"tag_name": "vectors-first-" + LIBRARY, "draft": False, "prerelease": False},
            None,
        ]
        run = Mock()
        with tempfile.TemporaryDirectory() as tmp:
            result = sync.components_for(gh, library_tag=LIBRARY, catalog=b"{}",
                prefixes=["vectors-first-", "vectors-second-"], work=Path(tmp), run=run)
        self.assertIsNone(result)
        run.assert_not_called()

    def test_source_catalog_cannot_leave_selectable_legacy_models_uncovered(self):
        raw = json.dumps({"schemaVersion": 1, "replaceLegacySelection": False, "recommended": "model",
                          "profiles": [{"id": "model", "vectorReleasePrefix": "vectors-model-"}]}).encode()
        with patch.object(sync, "source_file", side_effect=[raw, b"json['schemaVersion'] != 1"]):
            with self.assertRaisesRegex(ValueError, "unsupported target"):
                sync.target_catalog(Mock(), "Otzaria/otzaria", "a" * 40)


if __name__ == "__main__":
    unittest.main()
