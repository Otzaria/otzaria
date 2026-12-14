"""Allocation races and discovery cost are independent of renewal history."""
import sys
import unittest
from pathlib import Path
from unittest.mock import Mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
import ledger_publish as lp
import ledger_sync
import sequence_counter as counter
from test_ledger_publish import FakeGh, APP, LIBRARY, LEDGER


class SequenceCounterTests(unittest.TestCase):
    def setUp(self):
        self.gh = FakeGh({})
        self.scans = 0

    def legacy(self):
        self.scans += 1
        return lp.tag_numbers(self.gh, LEDGER)

    def allocate(self):
        return counter.allocate(self.gh, LEDGER, legacy_numbers=self.legacy,
                                guard=lambda: None, tag_exists=lp.TagExists)

    def test_existing_legacy_and_scoped_maximum_is_scanned_once_then_cursor_is_constant_cost(self):
        self.gh.tags.update({"meta-3", "meta-9", lp.lm.issuance_tag(APP, LIBRARY, 12)})
        self.assertEqual(self.allocate()[0], 13)
        self.assertEqual(self.allocate()[0], 14)
        self.assertEqual(self.scans, 1)

    def test_loss_of_an_initialized_cursor_is_a_loud_failure(self):
        self.allocate()
        del self.gh.refs["heads/" + counter.COUNTER_BRANCH]
        before = set(self.gh.tags)
        with self.assertRaisesRegex(counter.CounterError, "cursor was lost"):
            self.allocate()
        self.assertEqual(self.gh.tags, before)
        self.assertEqual(self.scans, 1)

    def test_a_regressed_cursor_collides_and_does_not_allocate_below_the_existing_high_water(self):
        self.allocate()
        old = self.gh.refs["heads/" + counter.COUNTER_BRANCH]
        for _ in range(9):
            self.allocate()
        self.gh.refs["heads/" + counter.COUNTER_BRANCH] = old
        before = set(self.gh.tags)
        with self.assertRaisesRegex(counter.CounterError, "regressed"):
            self.allocate()
        self.assertEqual(self.gh.tags, before)
        self.assertEqual(self.allocate()[0], 11)

    def test_a_burnt_reservation_is_reconciled_after_a_failed_cursor_update(self):
        original = self.gh.advance_counter
        first = True
        def interrupted(repo, name, sha):
            nonlocal first
            if first:
                first = False
                return False
            return original(repo, name, sha)
        self.gh.advance_counter = interrupted
        self.assertEqual(self.allocate()[0], 2)
        self.assertIn("meta-1", self.gh.tags)

    def test_two_writers_cannot_publish_the_same_reserved_sequence(self):
        original = self.gh.create_tag
        competing = []
        def racing(repo, tag, sha):
            original(repo, tag, sha)
            if tag == "meta-1":
                competing.append(self.allocate()[0])
        self.gh.create_tag = racing
        own = self.allocate()[0]
        self.assertEqual((competing, own), ([2], 3))
        self.assertTrue({"meta-1", "meta-2", "meta-3"} <= self.gh.tags)

    def test_an_inconsistent_reservation_refuses_counter_recovery(self):
        counter.load(self.gh, LEDGER, legacy_numbers=self.legacy, guard=lambda: None)
        self.gh.tags.add("meta-1")
        with self.assertRaisesRegex(counter.CounterError, "invalid sequence counter"):
            self.allocate()

    def test_counter_updates_never_use_force(self):
        gh = lp.Gh()
        gh._write = Mock(return_value=type("Result", (), {"returncode": 0})())
        self.assertTrue(gh.advance_counter(LEDGER, counter.COUNTER_BRANCH, "a" * 40))
        self.assertEqual(gh._write.call_args.args[1], {"sha": "a" * 40, "force": False})

    def test_scopes_are_enumerated_once_without_reading_any_renewal_tags_or_releases(self):
        policy = {"schemaVersion": 1, "ledgerRepository": LEDGER, "applications": {APP: {}}}
        prefix = lp.scope_registry_prefix(APP)
        self.gh.tags = {prefix + LIBRARY, prefix + "v43-20261207000000"}
        self.gh.tags.update(lp.lm.issuance_tag(APP, LIBRARY, n) for n in range(1, 800))
        read = self.gh.get
        self.gh.get = Mock(side_effect=read)
        libraries = ledger_sync.scoped_libraries(self.gh, LEDGER, lp.lm.REPOSITORY, APP,
                                                now=None, pinned=[], revoked=set(), policy=policy)
        self.assertEqual(libraries, {LIBRARY, "v43-20261207000000"})
        self.gh.get.assert_called_once_with(f"repos/{LEDGER}/git/matching-refs/tags/{prefix}",
                                           max_bytes=lp.MAX_API_BYTES)


if __name__ == "__main__":
    unittest.main()
