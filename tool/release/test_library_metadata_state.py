import json
import os
import subprocess
import sys
import tempfile
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import library_metadata as lm


def state(sequence, high_water="2026-12-08T12:00:00Z", digest="a"):
    return {"sequence": sequence, "documentDigest": digest * 64, "contentDigest": "b" * 64,
            "notAfter": "2026-12-22T12:00:00Z", "highWaterIssuedAt": high_water}


def snapshot(tag, sequence, **kwargs):
    return {"schemaVersion": 1, "releases": {tag: state(sequence, **kwargs)}}


class StateTransactions(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.path = Path(self.temporary.name) / "nested" / "state.json"

    def test_two_libraries_of_one_application_have_independent_records(self):
        lm.save_state(self.path, snapshot(lm.scope_key("app", "lib-a"), 9))
        lm.save_state(self.path, snapshot(lm.scope_key("app", "lib-b"), 5))
        current = lm.load_state(self.path)
        self.assertEqual(lm.state_for_scope(current, "app", "lib-a")["sequence"], 9)
        self.assertEqual(lm.state_for_scope(current, "app", "lib-b")["sequence"], 5)
        self.assertIsNone(lm.state_for_scope(current, "other-app", "lib-a"))

    def test_app_migration_boundary_and_clock_survive_new_scoped_writes(self):
        lm.save_state(self.path, snapshot("app", 7, high_water="2026-12-20T12:00:00Z"))
        lm.save_state(self.path, snapshot(lm.scope_key("app", "lib-a"), 9))
        current = lm.load_state(self.path)
        a = lm.state_for_scope(current, "app", "lib-a")
        b = lm.state_for_scope(current, "app", "lib-b")
        self.assertEqual((a["sequence"], b["sequence"]), (9, 7))
        self.assertEqual(a["highWaterIssuedAt"], "2026-12-20T12:00:00Z")
        self.assertEqual(current["releases"]["app"]["sequence"], 7)

    def test_migration_and_scope_disagreement_cannot_choose_a_favourable_record(self):
        for field, value in (("documentDigest", "c" * 64), ("contentDigest", "c" * 64),
                             ("notAfter", "2026-12-23T12:00:00Z")):
            with self.subTest(field):
                current = snapshot("app", 7)
                current["releases"][lm.scope_key("app", "lib")] = dict(state(7), **{field: value})
                with self.assertRaises(lm.Rejected) as error:
                    lm.state_for_scope(current, "app", "lib")
                self.assertEqual(error.exception.code, "equivocation")

    def test_concurrent_instances_preserve_other_application_releases(self):
        with ThreadPoolExecutor(max_workers=4) as executor:
            list(executor.map(lambda i: lm.save_state(self.path, snapshot(f"app-{i}", i + 1)), range(12)))
        self.assertEqual(len(lm.load_state(self.path)["releases"]), 12)

    def test_a_higher_sequence_never_lowers_the_clock_high_water(self):
        lm.save_state(self.path, snapshot("app", 5, high_water="2026-12-20T12:00:00Z"))
        lm.save_state(self.path, snapshot("app", 6))
        current = lm.load_state(self.path)["releases"]["app"]
        self.assertEqual(current["sequence"], 6)
        self.assertEqual(current["highWaterIssuedAt"], "2026-12-20T12:00:00Z")

    def test_rejected_updates_leave_the_file_unchanged(self):
        lm.save_state(self.path, snapshot("app", 5))
        before = self.path.read_bytes()
        for incoming in (snapshot("app", 4), snapshot("app", 5, digest="c")):
            with self.assertRaises(lm.Rejected):
                lm.save_state(self.path, incoming)
            self.assertEqual(self.path.read_bytes(), before)

    def test_a_failed_atomic_replace_keeps_the_previous_state_and_removes_the_temporary(self):
        from unittest.mock import patch
        lm.save_state(self.path, snapshot("app", 5))
        before = self.path.read_bytes()
        with patch.object(lm.os, "replace", side_effect=OSError("disk failure")):
            with self.assertRaises(OSError):
                lm.save_state(self.path, snapshot("app", 6))
        self.assertEqual(self.path.read_bytes(), before)
        self.assertEqual(list(self.path.parent.glob("*.tmp")), [])

    @unittest.skipIf(os.name == "nt", "creating symlinks requires Windows developer mode or elevation")
    def test_a_state_file_symlink_is_rejected_without_changing_the_link_or_target(self):
        lm.save_state(self.path, snapshot("app", 5))
        before = self.path.read_bytes()
        link = self.path.parent / "state-link.json"
        link.symlink_to(self.path)
        with self.assertRaisesRegex(ValueError, "must not be a symbolic link"):
            lm.load_state(link)
        with self.assertRaisesRegex(ValueError, "must not be a symbolic link"):
            lm.save_state(link, snapshot("app", 6))
        self.assertTrue(link.is_symlink())
        self.assertEqual(self.path.read_bytes(), before)

    def test_a_separate_process_holds_the_same_record_lock(self):
        holder = subprocess.Popen(
            [sys.executable, __file__, "_hold", str(self.path)],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        try:
            self.assertEqual(holder.stdout.readline().strip(), "locked")
            writer = subprocess.Popen(
                [sys.executable, __file__, "_write", str(self.path), "B", "9"],
                stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            try:
                with self.assertRaises(subprocess.TimeoutExpired):
                    writer.wait(timeout=0.2)
                holder.stdin.write("release\n")
                holder.stdin.flush()
                self.assertEqual(holder.wait(timeout=10), 0, holder.stderr.read())
                self.assertEqual(writer.wait(timeout=10), 0, writer.stderr.read())
            finally:
                if writer.poll() is None:
                    writer.kill()
                writer.communicate()
            releases = lm.load_state(self.path)["releases"]
            self.assertEqual(releases["A"]["sequence"], 7)
            self.assertEqual(releases["B"]["sequence"], 9)
        finally:
            if holder.poll() is None:
                holder.kill()
            holder.communicate()

    def test_separate_processes_cannot_replace_a_newer_sequence_with_an_older_one(self):
        workers = [subprocess.Popen(
            [sys.executable, __file__, "_write", str(self.path), "A", str(sequence)],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True) for sequence in (9, 5, 8, 7)]
        try:
            for worker in workers:
                _, error = worker.communicate(timeout=15)
                self.assertIn(worker.returncode, (0, 2), error)
            self.assertEqual(lm.load_state(self.path)["releases"]["A"]["sequence"], 9)
        finally:
            for worker in workers:
                if worker.poll() is None:
                    worker.kill()
                worker.communicate()


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "_hold":
        with lm.state_transaction(Path(sys.argv[2])) as current:
            print("locked", flush=True)
            input()
            current["releases"]["A"] = state(7)
    elif len(sys.argv) > 1 and sys.argv[1] == "_write":
        try:
            lm.save_state(Path(sys.argv[2]), snapshot(sys.argv[3], int(sys.argv[4])))
        except lm.Rejected:
            sys.exit(2)
    else:
        unittest.main()
