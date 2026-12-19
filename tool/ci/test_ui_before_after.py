import json
import importlib.util
from pathlib import Path
import tempfile
import unittest

from PIL import Image

_spec = importlib.util.spec_from_file_location("ui_before_after", Path(__file__).with_name("ui_before_after.py"))
report = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(report)


def save(root, relative, color, size=(40, 20)):
    path = Path(root) / relative
    path.parent.mkdir(parents=True, exist_ok=True)
    Image.new("RGBA", size, color).save(path)


class UiBeforeAfterTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        root = Path(temporary.name)
        self.before, self.after, self.out = root / "before", root / "after", root / "out"

    def run_report(self):
        return report.build_report(self.before, self.after, self.out)

    def test_classifies_changed_added_removed_and_unchanged(self):
        base = "test/goldens/chips/goldens"
        save(self.before, f"{base}/same.light.png", "white")
        save(self.after, f"{base}/same.light.png", "white")
        save(self.before, f"{base}/edited.light.png", "white")
        save(self.after, f"{base}/edited.light.png", "black")
        save(self.before, f"{base}/gone.light.png", "white")
        save(self.after, f"{base}/new.light.png", "white")
        manifest = self.run_report()
        status = {c["name"]: c["status"] for c in manifest["changes"]}
        self.assertEqual(status, {
            "chips/edited.light": "changed",
            "chips/gone.light": "removed",
            "chips/new.light": "added",
        })
        self.assertEqual(manifest["unchanged"], 1)
        self.assertTrue((self.out / "images" / "chips__edited.light.png").is_file())
        self.assertEqual(json.loads((self.out / "manifest.json").read_text("utf-8")), manifest)

    def test_different_size_is_a_full_change(self):
        save(self.before, "a/goldens/x.png", "white", (40, 20))
        save(self.after, "a/goldens/x.png", "white", (50, 20))
        self.assertEqual(self.run_report()["changes"][0]["diff_percent"], 100.0)

    def test_difference_within_tolerance_is_unchanged(self):
        save(self.before, "a/goldens/x.png", "white", (100, 100))
        save(self.after, "a/goldens/x.png", "white", (100, 100))
        image = Image.open(self.after / "a/goldens/x.png")
        image.putpixel((0, 0), (0, 0, 0, 255))  # 1 of 10000 pixels = 0.01%
        image.save(self.after / "a/goldens/x.png")
        manifest = self.run_report()
        self.assertEqual((manifest["changes"], manifest["unchanged"]), ([], 1))

    def test_counts_pixels_changed_in_any_visible_channel(self):
        base = Image.new("RGBA", (100, 100), (10, 20, 30, 255))
        after = base.copy()
        for x in range(5):
            after.putpixel((x, 0), (10, 20, 31, 255))
        self.assertEqual(report.diff_fraction(base, after), report.TOLERANCE)
        after.putpixel((5, 0), (10, 20, 30, 254))
        self.assertEqual(report.diff_fraction(base, after), 0.0006)
        self.assertEqual(report.difference_mask(base, after).getpixel((5, 0)), 255)

    def test_fully_transparent_colors_do_not_count(self):
        base = Image.new("RGBA", (1, 1), (10, 20, 30, 0))
        after = Image.new("RGBA", (1, 1), (255, 255, 255, 0))
        self.assertEqual(report.diff_fraction(base, after), 0.0)

    def test_images_beyond_the_cap_are_listed_without_a_sheet(self):
        for i in range(report.MAX_IMAGES + 2):
            save(self.after, f"a/goldens/n{i:03}.png", "white", (4, 4))
        manifest = self.run_report()
        self.assertEqual(len(manifest["changes"]), report.MAX_IMAGES + 2)
        self.assertTrue(manifest["truncated"])
        self.assertIsNone(manifest["changes"][-1]["image"])


if __name__ == "__main__":
    unittest.main()
