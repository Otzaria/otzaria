import base64
import copy
import json
import subprocess
import unittest
from unittest.mock import Mock, patch

import library_release_routing as routing


APP = "1.2.3+4"
ENTRY = {"sourceCommit": "a" * 40, "appSha256sumsDigest": "b" * 64, "permanentManifestDigest": "c" * 64}
POLICY = {"schemaVersion": 1, "ledgerRepository": "Otzaria/otzaria-library-metadata", "applications": {APP: ENTRY}}


class RoutingTests(unittest.TestCase):
    def test_default_is_unenrolled_and_disabled_without_new_trust_material(self):
        self.assertEqual(routing.load_policy(), routing.empty_policy())
        with self.assertRaises(ValueError):
            routing.activation_preflight(routing.load_policy(), 0)

    def test_activation_requires_positive_floor_and_enrollment_but_not_the_future_build_tag(self):
        routing.activation_preflight(POLICY, 12)
        for policy, floor in ((POLICY, 0), (routing.empty_policy(), 12)):
            with self.assertRaises(ValueError):
                routing.activation_preflight(policy, floor)

    def test_registry_rejects_ambiguous_or_unbounded_data(self):
        invalid = [b'{"schemaVersion":1,"schemaVersion":1}', b"x" * (routing.MAX_POLICY_BYTES + 1),
                   json.dumps(dict(POLICY, extra=1)).encode(),
                   json.dumps(dict(POLICY, ledgerRepository="")).encode()]
        for data in invalid:
            with self.subTest(length=len(data)), self.assertRaises(ValueError):
                routing.parse_policy(data)

    def test_an_assignment_cannot_be_removed_moved_or_rebound(self):
        changes = [routing.empty_policy(), dict(POLICY, ledgerRepository="Other/ledger")]
        for key in ENTRY:
            changed = copy.deepcopy(POLICY)
            changed["applications"][APP][key] = "0" * len(ENTRY[key])
            changes.append(changed)
        for policy in changes:
            with self.subTest(policy=policy), self.assertRaises(ValueError):
                routing.check_progress(POLICY, policy)
        routing.check_progress(routing.empty_policy(), POLICY)

    def test_legacy_writers_refuse_an_enrolled_app_even_with_activation_off(self):
        with patch.object(routing, "load_policy", return_value=POLICY):
            import refresh_release_metadata as refresh
            import publish_deferred_library_index as append
            with self.assertRaisesRegex(ValueError, "frozen"):
                refresh.prepare({"tag_name": APP}, "/never-created")
            with self.assertRaisesRegex(ValueError, "frozen"):
                refresh.execute({"tag_name": APP}, "/never-created", Mock(), Mock())
            with self.assertRaisesRegex(ValueError, "frozen"):
                append.prepare(APP, "library", "/never-created", Mock(), Mock())

    def test_queued_old_checkout_observes_the_authoritative_enrollment(self):
        raw = json.dumps(POLICY).encode()
        response = json.dumps({"type": "file", "encoding": "base64", "size": len(raw),
                               "content": base64.b64encode(raw).decode()}).encode()
        with patch.dict(routing.os.environ, {"GITHUB_ACTIONS": "true", "GITHUB_REPOSITORY": "Otzaria/otzaria", "SIGNING_ENVIRONMENT": "production"}), \
             patch.object(routing.subprocess, "run", return_value=subprocess.CompletedProcess([], 0, response)):
            with self.assertRaisesRegex(ValueError, "frozen"):
                routing.require_legacy_writer(APP, routing.empty_policy())
            with self.assertRaisesRegex(ValueError, "stale"):
                routing.require_ledger_writer(APP, POLICY["ledgerRepository"], routing.empty_policy())

    def test_authoritative_read_failure_never_reenables_the_legacy_writer(self):
        with patch.dict(routing.os.environ, {"GITHUB_ACTIONS": "true", "GITHUB_REPOSITORY": "Otzaria/otzaria", "SIGNING_ENVIRONMENT": "production"}), \
             patch.object(routing.subprocess, "run", return_value=subprocess.CompletedProcess([], 1, b"")):
            with self.assertRaisesRegex(ValueError, "current protected"):
                routing.require_legacy_writer(APP, routing.empty_policy())

    def test_no_legacy_refresh_is_planned_for_a_ledger_owned_latest(self):
        import sync_library_release as sync
        gh = Mock()
        gh.get.return_value = {"tag_name": APP}
        with patch.object(routing, "load_policy", return_value=POLICY):
            result = sync.reconcile(gh, read_token="", dispatch_token="")
        for key in ("refresh", "repair", "index_append", "append_pending", "semantic_refresh"):
            self.assertEqual(result[key], "false")
        self.assertEqual(result["state"], "ledger-owned")
        gh.get.assert_called_once()


if __name__ == "__main__":
    unittest.main()
