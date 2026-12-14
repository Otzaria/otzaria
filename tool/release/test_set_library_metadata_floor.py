import tempfile
import unittest
from unittest.mock import patch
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

    def test_floor_comes_from_a_verified_document_not_an_unsigned_tag(self):
        with patch("ledger.ledger_publish.pins", return_value=(["test-pin"], set())), \
             patch("ledger.ledger_publish.latest_verified", return_value=({"sequence": 42}, False)) as verify:
            self.assertEqual(floor.latest_ledger_sequence("app", "library"), 42)
            self.assertEqual(verify.call_args.kwargs["pinned"], ["test-pin"])

    def test_an_empty_or_unverified_ledger_cannot_enable_a_consumer(self):
        with patch("ledger.ledger_publish.pins", return_value=([], set())), \
             patch("ledger.ledger_publish.latest_verified", return_value=(None, True)):
            with self.assertRaisesRegex(SystemExit, "leave consumers disabled"):
                floor.latest_ledger_sequence("app", "library")
        with patch("ledger.ledger_publish.pins", return_value=([], set())), \
             patch("ledger.ledger_publish.latest_verified", side_effect=ValueError("not verified")):
            with self.assertRaisesRegex(ValueError, "not verified"):
                floor.latest_ledger_sequence("app", "library")


if __name__ == "__main__":
    unittest.main()
