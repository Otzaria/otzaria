import importlib.util
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from zipfile import ZIP_DEFLATED, ZipFile

_spec = importlib.util.spec_from_file_location("ui_before_after_comment", Path(__file__).with_name("ui_before_after_comment.py"))
comment = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(comment)

URL = "https://github.com/Otzaria/otzaria/actions/runs/1"


class UiBeforeAfterCommentTest(unittest.TestCase):
    def test_lists_changes_with_marker_and_artifact_link(self):
        manifest = {"changes": [{"name": "chips/a.light", "status": "changed", "diff_percent": 1.5}],
                    "unchanged": 9}
        body, notable = comment.build_comment(manifest, True, URL, 2)
        self.assertTrue(notable)
        self.assertTrue(body.startswith(comment.MARKER))
        self.assertIn("| `chips/a.light` | השתנה | 1.5% |", body)
        self.assertIn(URL + "#artifacts", body)
        self.assertIn("ui-before-after-images-2", body)

    def test_untrusted_entries_are_dropped_or_neutralised(self):
        manifest = {"changes": [
            {"name": "x`) [evil](http://e", "status": "changed", "diff_percent": 1},
            {"name": "ok/name", "status": "<b>", "diff_percent": 1},
            {"name": "ok/name", "status": "added", "diff_percent": "<img>"},
            {"name": "bad/status", "status": [], "diff_percent": 1},
            "junk",
        ], "unchanged": "many"}
        body, notable = comment.build_comment(manifest, True, URL, 2)
        self.assertTrue(notable)
        self.assertIn("| `ok/name` | נוסף | — |", body)
        self.assertNotIn("evil", body)
        self.assertNotIn("bad/status", body)

    def test_no_changes_and_failed_render(self):
        body, notable = comment.build_comment({"changes": [], "unchanged": 4}, True, URL, 2)
        self.assertFalse(notable)
        self.assertIn("לא זוהה שינוי חזותי ב-4", body)
        body, notable = comment.build_comment({}, False, URL, 2)
        self.assertTrue(notable)
        self.assertIn("נכשל", body)

    def test_row_limit_does_not_underreport_changes(self):
        manifest = {"changes": [
            {"name": f"chips/{i}", "status": "added"}
            for i in range(comment.MAX_ROWS + 1)
        ]}
        body, notable = comment.build_comment(manifest, True, URL, 2)
        self.assertTrue(notable)
        self.assertIn(f"זוהו {comment.MAX_ROWS + 1} שינויים", body)
        self.assertIn(f"מוצגים {comment.MAX_ROWS} מתוך {comment.MAX_ROWS + 1}", body)
        self.assertNotIn(f"`chips/{comment.MAX_ROWS}`", body)

    def read_archive(self, contents):
        with TemporaryDirectory() as directory:
            path = Path(directory) / "meta.zip"
            with ZipFile(path, "w", ZIP_DEFLATED) as archive:
                for name, content in contents.items():
                    archive.writestr(name, content)
            return comment.read_report(path)

    def test_reads_only_expected_report_members(self):
        report = {"changes": [], "unchanged": 5}
        contents = {"manifest.json": json.dumps(report), "render-outcome.txt": "success\n"}
        self.assertEqual(self.read_archive(contents), (report, True))
        self.assertEqual(self.read_archive({"render-outcome.txt": "failure\n"}), ({}, False))
        with self.assertRaisesRegex(ValueError, "Unexpected report archive members"):
            self.read_archive({**contents, "extra.txt": "unexpected"})
        with self.assertRaisesRegex(ValueError, "Missing report"):
            self.read_archive({"render-outcome.txt": "success\n"})
        with self.assertRaisesRegex(ValueError, "Invalid report manifest"):
            self.read_archive({**contents, "manifest.json": '{"changes": null}'})
        with self.assertRaisesRegex(ValueError, "Report manifest is too large"):
            self.read_archive({**contents, "manifest.json": " " * (comment.MAX_ARCHIVE_BYTES + 1)})


if __name__ == "__main__":
    unittest.main()
