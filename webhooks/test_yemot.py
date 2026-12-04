"""בדיקות להעלאת הודעת הגרסה לקו, בלי רשת: python -m unittest discover -s webhooks"""

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import yemot


class FakeResponse:
    def __init__(self, body, status=200):
        self.status_code = status
        self._body = body
        self.text = str(body)

    def json(self):
        return self._body


class FakeLine:
    """שלוחה בזיכרון: GetIVR2DirStats, GetTextFile, UploadTextFile."""

    def __init__(self, files):
        self.files = dict(files)
        self.uploads = []

    def _max(self):
        nums = [n for n in self.files if yemot.NUMBERED_FILE_RE.fullmatch(n) and "-Title" not in n]
        return max(nums) if nums else None

    def get(self, url, params, timeout):
        if url.endswith("GetIVR2DirStats"):
            name = self._max()
            return FakeResponse({"responseStatus": "OK", "maxFile": {"name": name} if name else {}})
        if url.endswith("GetTextFile"):
            name = params["what"].rsplit("/", 1)[1]
            if name not in self.files:
                return FakeResponse({"responseStatus": "ERROR", "message": "file not found"})
            return FakeResponse({"responseStatus": "OK", "contents": self.files[name]})
        raise AssertionError(url)

    def post(self, url, data, timeout):
        assert url.endswith("UploadTextFile"), url
        name = data["what"].rsplit("/", 1)[1]
        self.files[name] = data["contents"]
        self.uploads.append(name)
        return FakeResponse({"responseStatus": "OK"})


class SpeechTest(unittest.TestCase):
    def test_markdown_is_stripped(self):
        md = "- **תיקון תקיעות:** הממשק\n  - [לדף](https://x.y) ו-`קוד` https://a.b/c\n\n- תיקוני באגים רבים!"
        self.assertEqual(yemot.to_speech(md), "תיקון תקיעות: הממשק\nלדף ו-קוד\nתיקוני באגים רבים!")


class PlanTest(unittest.TestCase):
    def test_first_part_gets_highest_number_and_title(self):
        text = "\n".join(f"שורה {i} " + "א" * 300 for i in range(20))
        plan = yemot.upload_plan(text, "כותרת", 7)
        names = [name for name, _ in plan]
        parts = yemot.split_content(text)
        self.assertGreater(len(parts), 1)
        self.assertEqual(names[-1], f"{str(7 + len(parts)).zfill(3)}-Title")
        # השמעה יורדת = סדר הטקסט
        played = [chunk for name, chunk in sorted(plan[:-1], reverse=True)]
        self.assertEqual(played, parts)

    def test_empty_is_refused(self):
        with self.assertRaises(yemot.YemotError):
            yemot.upload_plan("  \n ", "כותרת", 1)


class UploadTest(unittest.TestCase):
    def test_continues_numbering_and_skips_rerun(self):
        line = FakeLine({"004.tts": "ישן", "004-Title.tts": "עדכון, אוצריא גרסה 0 נקודה 9 נקודה 9"})
        key = "אוצריא גרסה 0 נקודה 9 נקודה 98"
        self.assertTrue(yemot.upload_announcement("חדש", f"עדכון, {key}", key, "t", "ivr2:/2", line))
        self.assertEqual(line.uploads, ["005.tts", "005-Title.tts"])
        self.assertEqual(line.files["004.tts"], "ישן")
        # הרצה חוזרת של אותה גרסה: בלי העלאה נוספת
        self.assertFalse(yemot.upload_announcement("חדש", f"עדכון אחר, {key}", key, "t", "ivr2:/2", line))
        self.assertEqual(len(line.uploads), 2)

    def test_empty_folder_is_not_guessed(self):
        with self.assertRaises(yemot.YemotError):
            yemot.upload_announcement("חדש", "כ", "כ", "t", "ivr2:/2", FakeLine({}))

    def test_failed_upload_raises(self):
        line = FakeLine({"001.tts": "x"})
        line.post = lambda url, data, timeout: FakeResponse({"responseStatus": "ERROR"})
        with self.assertRaises(yemot.YemotError):
            yemot.upload_announcement("חדש", "כ", "כ", "t", "ivr2:/2", line)


if __name__ == "__main__":
    unittest.main()
