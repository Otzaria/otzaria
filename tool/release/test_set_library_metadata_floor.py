import tempfile
import unittest
from pathlib import Path

import set_library_metadata_floor as floor


class FloorTests(unittest.TestCase):
    def test_committed_generated_file_matches_the_source_file(self):
        self.assertTrue(floor.check())

    def test_write_renders_the_constant_and_the_source(self):
        with tempfile.TemporaryDirectory() as d:
            src, gen = Path(d) / "f.txt", Path(d) / "f.g.dart"
            floor.write(42, src, gen)
            self.assertEqual(floor.read_source(src), 42)
            self.assertIn("const int kMinimumLibraryMetadataSequence = 42;", gen.read_text())
            self.assertTrue(floor.check(src, gen))

    def test_floor_never_goes_down(self):
        with tempfile.TemporaryDirectory() as d:
            src, gen = Path(d) / "f.txt", Path(d) / "f.g.dart"
            floor.write(5, src, gen)
            with self.assertRaises(SystemExit):
                floor.write(4, src, gen)

    def test_check_detects_a_hand_edited_constant(self):
        with tempfile.TemporaryDirectory() as d:
            src, gen = Path(d) / "f.txt", Path(d) / "f.g.dart"
            floor.write(5, src, gen)
            gen.write_text(gen.read_text().replace("= 5;", "= 0;"))
            self.assertFalse(floor.check(src, gen))

    def test_garbage_source_is_rejected(self):
        with tempfile.TemporaryDirectory() as d:
            src = Path(d) / "f.txt"
            src.write_text("abc\n")
            with self.assertRaises(SystemExit):
                floor.read_source(src)


if __name__ == "__main__":
    unittest.main()
