"""בדיקות הכרזה בלי רשת: python -m unittest discover -s webhooks."""

import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import main
import yemot
from forum import ForumRejected, NodeBBClient


class FakeResponse:
    def __init__(self, body, status=200):
        self.status_code = status
        self._body = body

    def json(self):
        return self._body


class FakeLine:
    def __init__(self, files, *, folder_type="playfile", order="max"):
        self.files = dict(files)
        self.folder_type = folder_type
        self.order = order
        self.uploads = []
        self.calls = []
        self.ext_status = 200
        self.tzintuk = FakeResponse({"responseStatus": "OK", "callsCount": 3, "errors": {}})

    def get(self, url, params, headers, timeout):
        assert headers == {"authorization": "test-token"}
        assert timeout == 60
        if url.endswith("GetIVR2DirStats"):
            numbered = [
                (int(match.group(1)), name)
                for name in self.files
                if "-Title" not in name and (match := yemot.NUMBERED_FILE_RE.fullmatch(name))
            ]
            last = max(numbered)[1] if numbered else None
            return FakeResponse({
                "responseStatus": "OK", "type": self.folder_type,
                "maxFile": {"name": last, "exists": True} if last else None,
            })
        assert url.endswith("GetTextFile"), url
        prefix, name = params["what"].rsplit("/", 1)
        assert prefix == "ivr2:/2"
        if name != "ext.ini":
            if name not in self.files:
                return FakeResponse({"responseStatus": "ERROR"})
            return FakeResponse({"responseStatus": "OK", "contents": self.files[name]})
        return FakeResponse(
            {"responseStatus": "OK", "contents": f"type={self.folder_type}\nstart={self.order}\n"},
            self.ext_status,
        )

    def post(self, url, timeout, data=None, json=None):
        assert timeout == 60
        if url.endswith("RunTzintuk"):
            assert json == {
                "token": "test-token", "phones": "tzl:", "tzintukLists": [main.TZINTUK_LIST],
                "callerId": main.TZINTUK_CALLER_ID, "TzintukTimeOut": 16,
            }
            self.calls.append("tzintuk")
            if isinstance(self.tzintuk, Exception):
                raise self.tzintuk
            return self.tzintuk
        assert url.endswith("UploadTextFile"), url
        name = data["what"].rsplit("/", 1)[1]
        self.files[name] = data["contents"]
        self.uploads.append(name)
        self.calls.append(name)
        return FakeResponse({"responseStatus": "OK"})


class SpeechTest(unittest.TestCase):
    def test_markdown_is_stripped(self):
        md = "- **תיקון תקיעות:** הממשק\n  - [לדף](https://x.y) ו-`קוד` https://a.b/c\n\n- תיקוני באגים רבים!"
        self.assertEqual(yemot.to_speech(md), "תיקון תקיעות: הממשק\nלדף ו-קוד\nתיקוני באגים רבים!")
        self.assertEqual(
            yemot.to_speech("![תמונה](https://example.test/a_(b))\n[מדריך](https://example.test/(c))\n<https://example.test>"),
            "מדריך",
        )

    def test_release_version_and_links(self):
        version = main.extract_version("v0.9.98.3+809")
        title, speech = main.build_yemot_message(version, "[למדריך](https://example.test)", "תאריך")
        forum = main.build_forum_message(
            version, "Otzaria", "https://example.test", "פרטים",
            ["[קובץ](https://example.test/installer)"], "תאריך",
        )
        self.assertIn("אוצריא גרסה 0 נקודה 9 נקודה 98 נקודה 3", title)
        self.assertIn("למדריך", speech)
        self.assertNotIn("https://", speech)
        self.assertIn("https://example.test/installer", forum)


class PlanTest(unittest.TestCase):
    def test_first_part_gets_highest_number_and_title(self):
        speech = "א" * 2000 + "\n" + "ב" * 100
        plan = yemot.upload_plan(speech, "כותרת", 998)
        self.assertEqual(plan, [("999", "ב" * 100), ("1000", "א" * 2000), ("1000-Title", "כותרת")])

    def test_empty_is_refused(self):
        with self.assertRaises(yemot.YemotError):
            yemot.upload_plan("  \n ", "כותרת", 1)


class AnnouncementTest(unittest.TestCase):
    def setUp(self):
        scratch = self.enterContext(tempfile.TemporaryDirectory())
        self.path = Path(scratch) / "announcement-progress.json"
        self.line = FakeLine({"998.wav": "ישן"})
        self.forum = Mock()
        self.forum.send_post.side_effect = lambda *_: self.line.calls.append("forum")
        self.make_forum = self.enterContext(patch("forum.NodeBBClient", return_value=self.forum))
        self.enterContext(patch("yemot._session", side_effect=lambda session: session or self.line))

    def announce(self):
        progress, save = main.load_progress(self.path, "run-10", 42)
        main.announce(
            "תוכן לפורום", "כותרת", "א" * 2000 + "\n" + "ב", "user", "password",
            "test-token", progress, save,
        )

    def test_resumes_after_upload_rejection_or_lost_response(self):
        post = self.line.post
        for failed_file in ("999.tts", "1000.tts", "1000-Title.tts"):
            for accepted in (False, True):
                with self.subTest(failed_file=failed_file, accepted=accepted):
                    self.path.unlink(missing_ok=True)
                    self.line.files = {"998.wav": "ישן"}
                    self.line.calls.clear()

                    def upload(url, **kwargs):
                        if kwargs.get("data", {}).get("what", "").endswith("/" + failed_file):
                            if accepted:
                                post(url, **kwargs)
                                raise TimeoutError("response lost")
                            return FakeResponse({"responseStatus": "ERROR"})
                        return post(url, **kwargs)

                    with patch.object(self.line, "post", side_effect=upload):
                        with self.assertRaises(RuntimeError):
                            self.announce()
                    self.assertNotIn("tzintuk", self.line.calls)
                    self.announce()
                    expected = ["forum", "999.tts", "1000.tts", "1000-Title.tts", "tzintuk"]
                    if accepted and failed_file.endswith("-Title.tts"):
                        expected.insert(expected.index(failed_file), failed_file)
                    self.assertEqual(self.line.calls, expected)
                    self.assertEqual(self.line.files["998.wav"], "ישן")
                    self.announce()
                    self.assertEqual(self.line.calls, expected)

    def test_definite_tzintuk_failure_retries_without_another_post_or_upload(self):
        for rejection in (
            FakeResponse({"responseStatus": "ERROR"}),
            FakeResponse({"responseStatus": "FORBIDDEN"}, 403),
            FakeResponse({"responseStatus": "OK", "callsCount": 0, "errors": {}}),
        ):
            with self.subTest(rejection=rejection.json()):
                self.path.unlink(missing_ok=True)
                self.line.files = {"998.wav": "ישן"}
                self.line.calls.clear()
                self.line.tzintuk = rejection
                with self.assertRaisesRegex(RuntimeError, "RunTzintuk"):
                    self.announce()
                self.line.tzintuk = FakeResponse({"responseStatus": "OK", "callsCount": 3, "errors": {}})
                self.announce()
                self.announce()
                self.assertEqual(
                    self.line.calls, ["forum", "999.tts", "1000.tts", "1000-Title.tts", "tzintuk", "tzintuk"],
                )

    def test_unconfirmed_tzintuk_never_automatically_resends(self):
        for result in (
            TimeoutError("response lost"),
            FakeResponse({"responseStatus": "ERROR"}, 500),
            FakeResponse({"responseStatus": "EXCEPTION"}),
            FakeResponse({"responseStatus": "OK"}),
            FakeResponse({"responseStatus": "OK", "callsCount": 2, "errors": {"redacted": "blocked"}}),
        ):
            with self.subTest(result=result):
                self.path.unlink(missing_ok=True)
                self.line.files = {"998.wav": "ישן"}
                self.line.calls.clear()
                self.line.tzintuk = result
                for _ in range(2):
                    with self.assertRaisesRegex(RuntimeError, "check Yemot's campaign log"):
                        self.announce()
                self.assertEqual(
                    self.line.calls, ["forum", "999.tts", "1000.tts", "1000-Title.tts", "tzintuk"],
                )

    def test_unconfirmed_forum_stays_pending_and_does_not_block_line(self):
        self.forum.send_post.side_effect = TimeoutError("response lost")
        for _ in range(2):
            with self.assertRaisesRegex(RuntimeError, "check the topic"):
                self.announce()
        self.make_forum.assert_called_once()
        self.forum.send_post.assert_called_once()
        self.assertEqual(self.line.calls, ["999.tts", "1000.tts", "1000-Title.tts", "tzintuk"])

    def test_definite_forum_failure_retries_without_another_line_announcement(self):
        self.forum.send_post.side_effect = ForumRejected("not accepted")
        with self.assertRaisesRegex(RuntimeError, "not accepted"):
            self.announce()
        self.forum.send_post.side_effect = lambda *_: self.line.calls.append("forum")
        self.announce()
        self.assertEqual(self.line.calls, ["999.tts", "1000.tts", "1000-Title.tts", "tzintuk", "forum"])

    def test_failed_logout_preserves_confirmed_post(self):
        self.forum.logout.side_effect = TimeoutError("offline")
        with self.assertRaisesRegex(RuntimeError, "Forum logout failed"):
            self.announce()
        self.announce()
        self.assertEqual(self.line.calls, ["forum", "999.tts", "1000.tts", "1000-Title.tts", "tzintuk"])

    def test_unsafe_folders_and_metadata_errors_leave_the_line_untouched(self):
        for files, folder_type, order, ext_status, error in (
            ({}, "playfile", "max", 200, "no numbered file"),
            ({"010.tts": "old"}, "menu", "max", 200, "not configured for file playback"),
            ({"010.tts": "old"}, "playfile", "min", 200, "not configured for descending playback"),
            ({"010.tts": "old"}, "playfile", "max", 403, "GetTextFile ext.ini: HTTP 403"),
            ({"010.tts": "old"}, "playfile", "max", 500, "GetTextFile ext.ini: HTTP 500"),
        ):
            with self.subTest(error=error):
                self.path.unlink(missing_ok=True)
                self.line = FakeLine(files, folder_type=folder_type, order=order)
                self.line.ext_status = ext_status
                with self.assertRaisesRegex(RuntimeError, error):
                    self.announce()
                self.assertEqual(self.line.calls, ["forum"])

    def test_wrong_run_or_release_cannot_restore_progress(self):
        _, save = main.load_progress(self.path, "run-10", 42)
        save()
        for run, release in (("run-11", 42), ("run-10", 43)):
            with self.assertRaisesRegex(RuntimeError, "different run or release"):
                main.load_progress(self.path, run, release)

    def test_outside_changes_cannot_advance_a_saved_plan(self):
        with patch.object(self.line, "post", return_value=FakeResponse({"responseStatus": "ERROR"})):
            with self.assertRaises(RuntimeError):
                self.announce()
        self.line.files["1001.tts"] = "outside announcement"
        with self.assertRaisesRegex(RuntimeError, "line contents changed"):
            self.announce()
        self.assertEqual(self.line.calls, ["forum"])

    def test_cannot_overwrite_a_conflicting_file_at_the_next_number(self):
        with patch.object(self.line, "post", return_value=FakeResponse({"responseStatus": "ERROR"})):
            with self.assertRaises(RuntimeError):
                self.announce()
        self.line.files["999.tts"] = "outside announcement"
        with self.assertRaisesRegex(RuntimeError, "new file 999.tts does not match"):
            self.announce()
        self.assertEqual(self.line.files["999.tts"], "outside announcement")
        self.assertEqual(self.line.calls, ["forum"])

    def test_cannot_notify_after_the_uploaded_title_changes(self):
        self.line.tzintuk = FakeResponse({"responseStatus": "ERROR"})
        with self.assertRaisesRegex(RuntimeError, "RunTzintuk"):
            self.announce()
        self.line.files["1000-Title.tts"] = "outside announcement"
        with self.assertRaisesRegex(RuntimeError, "line title no longer matches"):
            self.announce()
        self.assertEqual(self.line.calls.count("tzintuk"), 1)


class ForumTransportTest(unittest.TestCase):
    def test_requires_confirmed_reply(self):
        session = Mock()
        session.post.return_value.status_code = 200
        with patch("forum.requests.Session", return_value=session):
            forum = NodeBBClient("https://example.invalid", "user", "password")
        session.post.return_value.json.return_value = {"status": {"code": "ok"}, "response": {}}
        with self.assertRaisesRegex(RuntimeError, "did not confirm"):
            forum.send_post("test", 1)
        session.post.return_value.json.return_value["response"]["pid"] = 2
        forum.send_post("test", 1)
        self.assertEqual(session.post.call_args.kwargs["timeout"], 60)


if __name__ == "__main__":
    unittest.main()
