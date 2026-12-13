import argparse
import io
import json
from pathlib import Path
import sys
import tempfile
import unittest
import unittest.mock
from urllib.error import HTTPError, URLError

sys.path.insert(0, str(Path(__file__).resolve().parent))
import dispatch_library_index as dli


BUILD_SHA = "4630305390000000000000000000000000000000"
TAG_SHA = "5a8e0b3419000000000000000000000000000000"


class Response(io.BytesIO):
    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False


class FakeGithub:
    """מחזיר תשובות לפי נתיב, ושומר כל בקשה."""

    def __init__(self, routes):
        latest = {"tag_name": APP_TAG, "target_commitish": BUILD_SHA,
                  "draft": False, "prerelease": False, "published_at": "2026-12-12T18:00:00Z"}
        latest.update(routes.get(LATEST, {}))
        self.routes = {**routes, LATEST: latest, DB_LATEST: {
            "tag_name": DB_TAG, "draft": False, "published_at": "2026-12-12T17:00:00Z"}}
        self.requests = []

    def __call__(self, request, timeout):
        path = request.full_url.removeprefix("https://api.github.com/")
        body = json.loads(request.data) if request.data else None
        self.requests.append((request.get_method(), path, body, request.get_header("Authorization")))
        answers = self.routes[path]
        answer = answers.pop(0) if isinstance(answers, list) else answers
        if isinstance(answer, Exception):
            raise answer
        if isinstance(answer, int):
            raise HTTPError(request.full_url, answer, "error", {}, io.BytesIO(b'{"message":"nope"}'))
        return Response(b"" if answer is None else json.dumps(answer).encode())

    def dispatches(self):
        return [body for method, path, body, _ in self.requests if method == "POST"]


DISPATCH = "repos/Otzaria/SeforimLibrary/actions/workflows/build-library-index.yml/dispatches"
LATEST = "repos/Otzaria/otzaria/releases/latest"
DB_LATEST = "repos/Otzaria/SeforimLibrary/releases/latest"
APP_TAG = "0.9.98.3+809"
DB_TAG = "v43-20261212161059"
ENV = {
    "SEFORIM_LIBRARY_DISPATCH_TOKEN": "dispatch-token",
    "GH_TOKEN": "read-token",
    "GITHUB_REPOSITORY": "Otzaria/otzaria",
}


def args(**values):
    return argparse.Namespace(**{"otzaria_sha": None, "published_tag": None, **values})


class DispatchTest(unittest.TestCase):
    def setUp(self):
        self.sleeps = []
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.summary = Path(directory.name) / "summary.md"
        patcher = unittest.mock.patch.dict("os.environ", {"GITHUB_STEP_SUMMARY": str(self.summary)})
        patcher.start()
        self.addCleanup(patcher.stop)

    def run_with(self, github, namespace, env=ENV):
        return dli.run(namespace, env, opener=github, sleep=self.sleeps.append)

    def test_legacy_build_sha_resolves_both_published_tags(self):
        github = FakeGithub({DISPATCH: None})
        with unittest.mock.patch.dict("os.environ", {"GITHUB_SHA": TAG_SHA, "GITHUB_RUN_ID": "41518475322"}):
            self.run_with(github, args(otzaria_sha=BUILD_SHA))
        self.assertEqual(github.dispatches(), [
            {"ref": "otzaria", "inputs": {"otzaria_ref": APP_TAG, "release_tag": DB_TAG}},
        ])
        self.assertEqual(github.requests[-1][3], "Bearer dispatch-token")
        self.assertIn("Dispatched", self.summary.read_text(encoding="utf-8"))

    def test_release_run_rejects_a_branch_name(self):
        with self.assertRaises(dli.DispatchError):
            self.run_with(FakeGithub({}), args(otzaria_sha="dev"))

    def test_published_latest_uses_target_commitish_sha(self):
        github = FakeGithub({
            LATEST: {"tag_name": "0.9.98.3+809", "target_commitish": BUILD_SHA},
            DISPATCH: None,
        })
        self.run_with(github, args(published_tag="0.9.98.3+809"))
        self.assertEqual(github.dispatches(), [{"ref": "otzaria", "inputs": {"otzaria_ref": APP_TAG, "release_tag": DB_TAG}}])
        self.assertEqual(github.requests[0][3], "Bearer read-token")

    def test_published_latest_with_branch_target_resolves_the_tag_commit(self):
        github = FakeGithub({
            LATEST: {"tag_name": "0.9.98+801", "target_commitish": "dev"},
            "repos/Otzaria/otzaria/commits/0.9.98%2B801": {"sha": TAG_SHA},
            DISPATCH: None,
        })
        self.run_with(github, args(published_tag="0.9.98+801"))
        self.assertEqual(github.dispatches(), [{"ref": "otzaria", "inputs": {"otzaria_ref": "0.9.98+801", "release_tag": DB_TAG}}])

    def test_published_release_that_is_not_latest_dispatches_nothing(self):
        github = FakeGithub({LATEST: {"tag_name": "0.9.98.3+809", "target_commitish": BUILD_SHA}})
        self.assertIsNone(self.run_with(github, args(published_tag="0.9.98.2+807")))
        self.assertEqual(github.dispatches(), [])
        self.assertIn("not Latest", self.summary.read_text(encoding="utf-8"))

    def test_server_errors_are_retried(self):
        github = FakeGithub({DISPATCH: [502, URLError("reset"), None]})
        self.run_with(github, args(otzaria_sha=BUILD_SHA))
        self.assertEqual(len(github.dispatches()), 3)
        self.assertEqual(self.sleeps, list(dli.RETRY_DELAYS[:2]))

    def test_unpublished_commit_cannot_dispatch(self):
        github = FakeGithub({DISPATCH: None})
        with self.assertRaisesRegex(dli.DispatchError, "published Latest"):
            self.run_with(github, args(otzaria_sha="f" * 40))
        self.assertEqual(github.dispatches(), [])

    def test_draft_prerelease_and_unpublished_releases_are_refused(self):
        for changes in ({"draft": True}, {"prerelease": True}, {"published_at": None}):
            github = FakeGithub({LATEST: changes, DISPATCH: None})
            with self.subTest(changes=changes), self.assertRaises(dli.DispatchError):
                self.run_with(github, args(published_tag=APP_TAG))
            self.assertEqual(github.dispatches(), [])

    def test_database_tag_is_pinned_before_dispatch(self):
        github = FakeGithub({DISPATCH: None})
        self.run_with(github, args(published_tag=APP_TAG))
        self.assertEqual([p for _, p, _, _ in github.requests], [LATEST, DB_LATEST, DISPATCH])

    def test_server_errors_give_up_after_the_last_retry(self):
        github = FakeGithub({DISPATCH: 503})
        with self.assertRaisesRegex(dli.DispatchError, "after 4 attempts"):
            self.run_with(github, args(otzaria_sha=BUILD_SHA))
        self.assertEqual(self.sleeps, list(dli.RETRY_DELAYS))

    def test_client_errors_fail_at_once_with_the_message(self):
        for code in (401, 403, 404, 422):
            with self.subTest(code=code):
                github = FakeGithub({DISPATCH: code})
                with self.assertRaisesRegex(dli.DispatchError, f"HTTP {code}: .*nope"):
                    self.run_with(github, args(otzaria_sha=BUILD_SHA))
                self.assertEqual(len(github.dispatches()), 1)
        self.assertEqual(self.sleeps, [])

    def test_missing_token_fails_before_any_dispatch(self):
        github = FakeGithub({})
        env = {key: value for key, value in ENV.items() if key != "SEFORIM_LIBRARY_DISPATCH_TOKEN"}
        with self.assertRaisesRegex(dli.DispatchError, "SEFORIM_LIBRARY_DISPATCH_TOKEN"):
            self.run_with(github, args(otzaria_sha=BUILD_SHA), env=env)
        self.assertEqual(github.requests, [])

    def test_main_reports_failure_in_the_summary(self):
        with unittest.mock.patch.dict("os.environ", {"SEFORIM_LIBRARY_DISPATCH_TOKEN": ""}):
            self.assertEqual(dli.main(["--otzaria-sha", BUILD_SHA]), 1)
        self.assertIn("**Failed:**", self.summary.read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
