import unittest
from datetime import date
from unittest.mock import Mock

from signing.common.expiry_issue import MARKER, OWNERS, maintain, renewal_body


class RenewalIssueTest(unittest.TestCase):
    def test_warning_starts_at_90_days_and_keeps_expired_keys(self):
        def key(name, expires, status="active", env="production"):
            return dict(id=name, purpose=name, notAfter=expires, status=status, environment=env)
        keys = [key("release", "2027-12-07"), key("expired", "2026-12-07"),
                key("android", "2053-05-20"), key("test", "2027-11-01", env="test"),
                key("retired", "2027-11-01", status="retired")]
        before = renewal_body(keys, date(2027, 9, 7), 90)
        at = renewal_body(keys, date(2027, 9, 8), 90)
        self.assertNotIn("`release`", before)
        self.assertIn("`release`", at)
        self.assertIn("`expired`", at)
        for other in ("android", "test", "retired"):
            self.assertNotIn(f"`{other}`", at)

    def test_tracker_is_created_updated_reopened_and_closed_without_duplicate_issues(self):
        save = Mock()
        unrelated = dict(body="another issue", number=1, state="open")
        maintain([unrelated], "", save)
        save.assert_not_called()
        new = MARKER + "\nlist"
        maintain([unrelated], new, save)
        self.assertEqual(save.call_args.args[1]["assignees"], OWNERS)
        self.assertIsNone(save.call_args.args[0])
        issue = dict(number=31, state="open", body=new)
        save.reset_mock()
        maintain([issue], new, save)
        save.assert_not_called()
        maintain([issue], new + "!", save)
        save.assert_called_once_with(31, {"body": new + "!"})
        save.reset_mock()
        maintain([issue], "", save)
        save.assert_called_once_with(31, {"state": "closed", "state_reason": "completed"})
        issue["state"] = "closed"
        save.reset_mock()
        maintain([issue], "", save)
        save.assert_not_called()
        maintain([issue], new, save)
        save.assert_called_once_with(31, {"state": "open"})


if __name__ == "__main__":
    unittest.main()
