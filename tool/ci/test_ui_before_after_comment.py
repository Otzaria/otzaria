import importlib.util
from pathlib import Path
import unittest

_spec = importlib.util.spec_from_file_location("ui_before_after_comment", Path(__file__).with_name("ui_before_after_comment.py"))
comment = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(comment)

URL = "https://github.com/Otzaria/otzaria/actions/runs/1"


class UiBeforeAfterCommentTest(unittest.TestCase):
    def test_lists_changes_with_marker_and_artifact_link(self):
        manifest = {"changes": [{"name": "chips/a.light", "status": "changed", "diff_percent": 1.5}],
                    "unchanged": 9}
        body, notable = comment.build_comment(manifest, True, URL)
        self.assertTrue(notable)
        self.assertTrue(body.startswith(comment.MARKER))
        self.assertIn("| `chips/a.light` | השתנה | 1.5% |", body)
        self.assertIn(URL + "#artifacts", body)

    def test_untrusted_entries_are_dropped_or_neutralised(self):
        manifest = {"changes": [
            {"name": "x`) [evil](http://e", "status": "changed", "diff_percent": 1},
            {"name": "ok/name", "status": "<b>", "diff_percent": 1},
            {"name": "ok/name", "status": "added", "diff_percent": "<img>"},
            "junk",
        ], "unchanged": "many"}
        body, notable = comment.build_comment(manifest, True, URL)
        self.assertTrue(notable)
        self.assertIn("| `ok/name` | נוסף | — |", body)
        self.assertNotIn("evil", body)

    def test_no_changes_and_failed_render(self):
        body, notable = comment.build_comment({"changes": [], "unchanged": 4}, True, URL)
        self.assertFalse(notable)
        self.assertIn("לא זוהה שינוי חזותי ב-4", body)
        body, notable = comment.build_comment({}, False, URL)
        self.assertTrue(notable)
        self.assertIn("נכשל", body)


if __name__ == "__main__":
    unittest.main()
