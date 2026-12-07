import importlib.util
import io
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import MagicMock, patch
from urllib.error import HTTPError

sys.path.insert(0, str(Path(__file__).resolve().parent))
import latest_release_policy as policy


_REQUIRE_ENFORCED_GATE = policy.require_enforced_gate


def setUpModule():
    # The publish tests below exercise the version policy, not the gate policy, so they do not depend on the mode
    # the checked-in policy.json happens to have. PublishRequiresEnforcedGateTest restores the real check.
    policy.require_enforced_gate = lambda policy_path=None: None


def tearDownModule():
    policy.require_enforced_gate = _REQUIRE_ENFORCED_GATE


def release(tag="1.0.0+10", id=10, draft=False):
    return {"id": id, "tag_name": tag, "draft": draft, "prerelease": False}


def fake_github(latest):
    github = MagicMock()
    github.latest.return_value = latest
    github.request.return_value = release(draft=True)
    return github


class VersionPolicyTest(unittest.TestCase):
    def test_metadata_does_not_raise_version(self):
        self.assertEqual(policy.version_tuple("v1.0.0+10"), (1, 0, 0, 0))
        self.assertEqual(policy.version_tuple("1.0.0+99"), (1, 0, 0, 0))
        self.assertGreater(policy.version_tuple("1.0.0.2"), policy.version_tuple("1.0.0"))
        self.assertGreater(policy.version_tuple("1.0.1"), policy.version_tuple("1.0.0.99"))

    def test_reject_invalid_tags(self):
        for tag in ["V1", "1.0", "1.0.0-dev", "1.0.0.2.1", "nightly"]:
            with self.subTest(tag=tag), self.assertRaises(ValueError):
                policy.version_tuple(tag)

    def test_publish_same_or_lower_version_is_explicitly_not_latest(self):
        for tag in ["1.0.0+9", "2.0.0+5", "1.0.0.1+1"]:
            github = fake_github(release(tag, id=9))
            self.assertFalse(policy.publish(github, 10, "title", "body"))
            payload = github.request.call_args.kwargs["data"]
            self.assertEqual(payload["make_latest"], "false")
            self.assertFalse(payload["prerelease"])
            self.assertFalse(payload["draft"])

    def test_first_release_and_version_increase_promote(self):
        for latest in [None, release("0.9.99.99+9", id=9)]:
            github = fake_github(latest)
            github.latest.side_effect = [latest, release()]
            self.assertTrue(policy.publish(github, 10, "title", "body"))
            self.assertEqual(github.request.call_args.kwargs["data"]["make_latest"], "true")

    def test_hotfix_promotes(self):
        github = fake_github(release("1.0.0+9", id=9))
        github.request.return_value = release("1.0.0.2+10", draft=True)
        github.latest.side_effect = [release(id=9), release("1.0.0.2+10")]
        self.assertTrue(policy.publish(github, 10, "title", "body"))

    def test_latest_changed_before_publish_prevents_downgrade(self):
        github = fake_github(release("1.1.0+20", id=20))
        self.assertFalse(policy.publish(github, 10, "title", "body"))
        self.assertEqual(github.request.call_args.kwargs["data"]["make_latest"], "false")

    def test_api_failure_never_publishes(self):
        github = fake_github(None)
        github.latest.side_effect = RuntimeError("offline")
        with self.assertRaises(RuntimeError):
            policy.publish(github, 10, "title", "body")
        self.assertEqual(github.request.call_count, 1)

    def test_published_release_is_not_overwritten(self):
        github = fake_github(None)
        github.request.return_value = release()
        with self.assertRaises(ValueError):
            policy.publish(github, 10, "title", "body")
        self.assertEqual(github.request.call_count, 1)

    def test_promotion_requires_observed_latest_id(self):
        github = fake_github(None)
        github.latest.side_effect = [None, release("2.0.0", id=99)]
        self.assertFalse(policy.publish(github, 10, "title", "body"))


class GithubTransportTest(unittest.TestCase):
    def test_only_latest_404_means_first_release(self):
        for status in [401, 403, 404, 429, 500]:
            with self.subTest(status=status):
                error = HTTPError("url", status, "error", {}, None)
                with patch.object(policy, "urlopen", side_effect=error):
                    github = policy.Github("Otzaria/otzaria")
                    if status == 404:
                        self.assertIsNone(github.latest())
                    else:
                        with self.assertRaises(HTTPError):
                            github.latest()
                    with self.assertRaises(HTTPError):
                        github.request("releases/10")
                error.close()

    def test_timeout_and_latest_endpoint(self):
        response = MagicMock()
        response.__enter__.return_value = io.StringIO(json.dumps(release()))
        with patch.object(policy, "urlopen", return_value=response) as request:
            self.assertEqual(policy.Github("Otzaria/otzaria").latest(), release())
            self.assertEqual(request.call_args.kwargs["timeout"], 30)
            self.assertTrue(request.call_args.args[0].full_url.endswith("/releases/latest"))

    def test_patch_uses_json_content_type(self):
        response = MagicMock()
        response.__enter__.return_value = io.StringIO("{}")
        with patch.object(policy, "urlopen", return_value=response) as call:
            policy.Github("Otzaria/otzaria").request("releases/1", method="PATCH", data={"draft": False})
            request = call.call_args.args[0]
            self.assertEqual(request.get_header("Content-type"), "application/json")
            self.assertEqual(json.loads(request.data), {"draft": False})

    def test_reject_draft_or_prerelease_as_latest(self):
        for field in ["draft", "prerelease"]:
            github = policy.Github("Otzaria/otzaria")
            github.request = MagicMock(return_value={**release(), field: True})
            with self.assertRaises(ValueError):
                github.latest()


class DeploymentTest(unittest.TestCase):
    def test_checkout_must_match_commit_of_latest_tag(self):
        github = fake_github(release())
        github.request.return_value = {"sha": "approved"}
        with patch.object(policy.subprocess, "check_output", return_value="other\n"):
            with self.assertRaises(ValueError):
                policy.assert_current_checkout(github)
        with patch.object(policy.subprocess, "check_output", return_value="approved\n"):
            policy.assert_current_checkout(github)
        github.request.assert_called_with("commits/1.0.0+10")

    def test_no_latest_never_deploys(self):
        with self.assertRaises(ValueError):
            policy.assert_current_checkout(fake_github(None))


class AnnouncementTest(unittest.TestCase):
    def test_manual_non_latest_release_skips_before_credentials(self):
        path = Path(__file__).resolve().parents[2] / "webhooks" / "main.py"
        spec = importlib.util.spec_from_file_location("announcement_test", path)
        announcement = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(announcement)
        with tempfile.TemporaryDirectory() as directory:
            event = Path(directory) / "event.json"
            event.write_text(json.dumps({"release": release("9.0.0", id=99)}))
            with patch.dict(announcement.os.environ, {"RELEASE_EVENT_PATH": str(event)}), \
                 patch.object(announcement, "Github", return_value=fake_github(release())), \
                 patch.object(announcement, "require_env") as credentials:
                announcement.main()
                credentials.assert_not_called()

    def test_same_tag_with_wrong_id_is_not_latest(self):
        self.assertFalse(policy.is_latest_release(release(id=99), fake_github(release())))

    def test_latest_id_matches(self):
        self.assertTrue(policy.is_latest_release(release(), fake_github(release())))

    def test_failed_api_cannot_authorize_announcement(self):
        github = fake_github(None)
        github.latest.side_effect = RuntimeError("offline")
        with self.assertRaises(RuntimeError):
            policy.is_latest_release(release(), github)


class SigningValidationNeverPublishesTest(unittest.TestCase):
    def test_a_validation_run_cannot_publish_even_a_draft_with_a_real_looking_tag(self):
        github = fake_github(release("1.0.0+10", id=9))
        github.request.return_value = release("2.0.0+5", id=11, draft=True)
        with patch.dict("os.environ", {"SIGNING_VALIDATION": "true"}):
            with self.assertRaises(ValueError):
                policy.publish(github, 11, "t", "b")
        patched = [c for c in github.request.call_args_list if c.kwargs.get("method") == "PATCH"]
        self.assertEqual(patched, [], "nothing may have been changed")

    def test_a_validation_tagged_draft_is_never_published_in_any_mode(self):
        github = fake_github(release("1.0.0+10", id=9))
        github.request.return_value = release("signing-validation-123-1", id=11, draft=True)
        with patch.dict("os.environ", {"SIGNING_VALIDATION": "false"}):
            with self.assertRaisesRegex(ValueError, "signing-validation"):
                policy.publish(github, 11, "t", "b")

    def test_a_draft_marked_prerelease_is_never_published_whatever_its_tag(self):
        github = fake_github(release("1.0.0+10", id=9))
        draft = release("2.0.0+5", id=11, draft=True)
        draft["prerelease"] = True
        github.request.return_value = draft
        with patch.dict("os.environ", {"SIGNING_VALIDATION": "false"}):
            with self.assertRaisesRegex(ValueError, "prerelease"):
                policy.publish(github, 11, "t", "b")
        patched = [c for c in github.request.call_args_list if c.kwargs.get("method") == "PATCH"]
        self.assertEqual(patched, [], "nothing may have been changed")

    def test_a_normal_release_still_publishes(self):
        github = fake_github(release("1.0.0+10", id=9))
        github.request.return_value = release("2.0.0+5", id=11, draft=True)
        with patch.dict("os.environ", {"SIGNING_VALIDATION": "false"}):
            policy.publish(github, 11, "t", "b")
        self.assertTrue([c for c in github.request.call_args_list if c.kwargs.get("method") == "PATCH"])


POLICY_JSON = Path(__file__).resolve().parents[1] / "signing" / "policy.json"


class PublishRequiresEnforcedGateTest(unittest.TestCase):
    """Two modes only: validation (never publishes) and official (publishes only under an `enforce` policy). There is
    no transition exception: no input, variable or environment value lets a `report` policy publish."""

    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        env = patch.dict("os.environ", {"SIGNING_VALIDATION": "false"})
        env.start()
        self.addCleanup(env.stop)
        real = patch.object(policy, "require_enforced_gate", _REQUIRE_ENFORCED_GATE)
        real.start()
        self.addCleanup(real.stop)

    def policy_file(self, mode):
        document = json.loads(POLICY_JSON.read_text(encoding="utf-8"))
        document["enforcement"]["mode"] = mode
        path = Path(self.dir.name) / f"{mode}.json"
        path.write_text(json.dumps(document), encoding="utf-8")
        return path

    def github(self):
        github = fake_github(release("1.0.0+10", id=9))
        github.request.return_value = release("2.0.0+5", id=11, draft=True)
        github.latest.side_effect = [release("1.0.0+10", id=9), release("2.0.0+5", id=11)]
        return github

    def patches(self, github):
        return [c for c in github.request.call_args_list if c.kwargs.get("method") == "PATCH"]

    def test_report_mode_refuses_an_official_publish_and_changes_nothing(self):
        github = self.github()
        with self.assertRaisesRegex(ValueError, "not 'enforce'"):
            policy.publish(github, 11, "t", "b", policy_path=self.policy_file("report"))
        self.assertEqual(self.patches(github), [])

    def test_the_checked_in_policy_is_what_is_read_by_default(self):
        mode = json.loads(POLICY_JSON.read_text(encoding="utf-8"))["enforcement"]["mode"]
        self.assertEqual(policy.gate_policy_mode(), mode)

    def test_enforce_mode_publishes(self):
        github = self.github()
        self.assertTrue(policy.publish(github, 11, "t", "b", policy_path=self.policy_file("enforce")))
        self.assertEqual(len(self.patches(github)), 1)

    def test_the_transition_exception_is_gone_and_no_environment_value_reopens_it(self):
        self.assertFalse(hasattr(policy, "ALLOW_TRANSITION_ENV"))
        self.assertNotIn("TRANSITION", Path(policy.__file__).read_text(encoding="utf-8").upper())
        for name in ("SIGNING_ALLOW_TRANSITION_PUBLISH", "ALLOW_TRANSITION_PUBLISH", "SIGNING_GATE_MODE"):
            for value in ["true", "TRUE", "1", "yes", ""]:
                with self.subTest(name=name, value=value), patch.dict("os.environ", {name: value}):
                    github = self.github()
                    with self.assertRaisesRegex(ValueError, "not 'enforce'"):
                        policy.publish(github, 11, "t", "b", policy_path=self.policy_file("report"))
                    self.assertEqual(self.patches(github), [])

    def test_the_command_line_entry_point_cannot_publish_under_report_either(self):
        github = self.github()
        argv = ["latest_release_policy.py", "--publish", "11", "--title", "t", "--body-file", __file__]
        with patch.object(policy, "Github", lambda *a, **k: github), \
                patch.object(policy, "gate_policy_mode", lambda path=None: "report"), \
                patch.object(sys, "argv", argv), \
                patch.dict("os.environ", {"GITHUB_OUTPUT": str(Path(self.dir.name) / "out"), "SIGNING_ALLOW_TRANSITION_PUBLISH": "true"}):
            with self.assertRaisesRegex(ValueError, "not 'enforce'"):
                policy.main()
        self.assertEqual(self.patches(github), [])

    def test_a_published_release_is_refused_in_every_mode_before_any_change(self):
        for mode in ("report", "enforce"):
            with self.subTest(mode=mode):
                github = self.github()
                github.request.return_value = release("2.0.0+5", id=11, draft=False)
                with self.assertRaisesRegex(ValueError, "Only a draft"):
                    policy.publish(github, 11, "t", "b", policy_path=self.policy_file(mode))
                self.assertEqual(self.patches(github), [])

    def test_validation_never_publishes_in_any_policy_mode(self):
        for mode in ["report", "enforce"]:
            with self.subTest(mode=mode), patch.dict("os.environ", {"SIGNING_VALIDATION": "true"}):
                github = self.github()
                with self.assertRaisesRegex(ValueError, "signing-validation run"):
                    policy.publish(github, 11, "t", "b", policy_path=self.policy_file(mode))
                self.assertEqual(self.patches(github), [])

    def test_a_validation_draft_is_refused_for_its_own_reason_even_when_enforced(self):
        github = self.github()
        github.request.return_value = release("signing-validation-1-1", id=11, draft=True)
        with self.assertRaisesRegex(ValueError, "signing-validation"):
            policy.publish(github, 11, "t", "b", policy_path=self.policy_file("enforce"))
        self.assertEqual(self.patches(github), [])

    def test_an_unreadable_or_invalid_policy_fails_closed(self):
        bad = Path(self.dir.name) / "bad.json"
        bad.write_text("{not json", encoding="utf-8")
        missing_mode = self.policy_file("enforce")
        document = json.loads(missing_mode.read_text(encoding="utf-8"))
        document["enforcement"]["mode"] = "off"
        missing_mode.write_text(json.dumps(document), encoding="utf-8")
        for path in [bad, missing_mode, Path(self.dir.name) / "absent.json"]:
            with self.subTest(path=path.name):
                github = self.github()
                with self.assertRaises(Exception):
                    policy.publish(github, 11, "t", "b", policy_path=path)
                self.assertEqual(self.patches(github), [])


if __name__ == "__main__":
    unittest.main()
