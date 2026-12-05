"""בדיקות של שלב השחזור מול gh מדומה, בלי רשת או פרסום."""

import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


WORKFLOW = Path(__file__).resolve().parents[1] / ".github/workflows/build-and-announce.yml"
SEND_STEP = "Run announcement script (Forum + Yemot)"
FAKE_GH = """#!/usr/bin/env python3
import os
from pathlib import Path
import sys

root = Path(os.environ["RUNNER_TEMP"])
command = sys.argv[1:]
with (root / "gh.log").open("a") as log:
    print(" ".join(command), file=log)
if command[:3] == ["api", "--paginate", "--slurp"]:
    parts = command[3].partition("?")[0].split("/")
    assert parts[:6] == ["repos", "Otzaria", "otzaria", "actions", "runs", "42"]
    if parts[6:] == ["artifacts"]:
        fixture = "artifacts.json"
    else:
        assert parts[6] == "attempts" and parts[-1] == "jobs"
        fixture = f"jobs-{parts[7]}.json"
    path = root / fixture
    if not path.exists():
        sys.exit(22)
    print(path.read_text())
elif command[:5] == ["run", "download", "42", "-R", "Otzaria/otzaria"]:
    if not (root / "download-empty").exists():
        (root / "announcement-progress.json").write_text("{}")
else:
    sys.exit(23)
"""


def announcement_job(attempt, *, conclusion="failure", step_conclusion=None):
    steps = []
    if step_conclusion:
        steps.append({"name": SEND_STEP, "status": "completed", "conclusion": step_conclusion})
    return {
        "id": attempt, "run_id": 42, "run_attempt": attempt, "name": "announce_release",
        "status": "completed", "conclusion": conclusion, "steps": steps,
    }


class RestoreTest(unittest.TestCase):
    def setUp(self):
        text = WORKFLOW.read_text(encoding="utf-8")
        step = text.split("- name: Restore announcement progress", 1)[1]
        actions = step.split("        run: |\n", 1)[1].split("      - name:", 1)[0]
        self.script = "\n".join(line.removeprefix("          ") for line in actions.splitlines())
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        executable = self.root / "gh"
        executable.write_text(FAKE_GH)
        executable.chmod(0o755)
        self.artifacts()

    def artifacts(self, *entries):
        (self.root / "artifacts.json").write_text(json.dumps([{"artifacts": entries}]))

    def history(self, attempt, *jobs, total_count=None):
        pages = [{"total_count": total_count or len(jobs), "jobs": [job]} for job in jobs]
        (self.root / f"jobs-{attempt}.json").write_text(json.dumps(pages))

    def restore(self, attempt):
        env = dict(
            os.environ, PATH=f"{self.root}:{os.environ['PATH']}", RUNNER_TEMP=str(self.root),
            GITHUB_REPOSITORY="Otzaria/otzaria", GITHUB_RUN_ID="42", GITHUB_RUN_ATTEMPT=str(attempt),
        )
        return subprocess.run(["bash", "-c", self.script], env=env, capture_output=True, text=True)

    def assert_stopped(self, result):
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Check the forum and Yemot campaign log", result.stdout)
        self.assertFalse((self.root / "announcement-progress.json").exists())

    def test_all_previous_attempts_prove_no_announcement(self):
        self.history(1, announcement_job(1, conclusion="skipped"))
        self.history(2, announcement_job(2, step_conclusion="skipped"))
        self.assertEqual(self.restore(3).returncode, 0)
        self.assertFalse((self.root / "announcement-progress.json").exists())
        log = (self.root / "gh.log").read_text()
        self.assertIn("attempts/1/jobs", log)
        self.assertIn("attempts/2/jobs", log)

    def test_an_earlier_send_is_not_hidden_by_a_later_skipped_step(self):
        self.history(
            1, dict(announcement_job(1), id=10, name="build_windows"),
            announcement_job(1, step_conclusion="failure"),
        )
        self.history(2, announcement_job(2, step_conclusion="skipped"))
        self.assert_stopped(self.restore(3))

    def test_missing_unfinished_incomplete_or_wrong_attempt_history_stops(self):
        self.assert_stopped(self.restore(2))
        self.history(1, dict(announcement_job(1), status="in_progress"))
        self.assert_stopped(self.restore(2))
        self.history(1, announcement_job(1))
        self.assert_stopped(self.restore(2))
        self.history(1, announcement_job(1, conclusion="skipped"), total_count=2)
        self.assert_stopped(self.restore(2))
        self.history(1, announcement_job(2, conclusion="skipped"))
        self.assert_stopped(self.restore(2))

    def test_full_attempt_listing_can_prove_announcement_was_not_scheduled(self):
        self.history(1, dict(announcement_job(1), name="build_windows"))
        self.assertEqual(self.restore(2).returncode, 0)

    def test_older_checkpoint_cannot_hide_an_unrecorded_send(self):
        self.artifacts({"name": "software-announcement-progress-1", "expired": False})
        self.history(2, announcement_job(2, step_conclusion="success"))
        self.assert_stopped(self.restore(3))

    def test_latest_checkpoint_restores_after_an_unstarted_attempt(self):
        self.artifacts(
            {"name": "software-announcement-progress-1", "expired": False},
            {"name": "software-announcement-progress-2", "expired": False},
            {"name": "software-announcement-progress-3", "expired": True},
        )
        self.history(3, announcement_job(3, step_conclusion="skipped"))
        self.assertEqual(self.restore(4).returncode, 0)
        log = (self.root / "gh.log").read_text()
        self.assertIn("-n software-announcement-progress-2", log)
        self.assertNotIn("attempts/1/jobs", log)
        self.assertTrue((self.root / "announcement-progress.json").exists())

    def test_incomplete_checkpoint_download_stops(self):
        self.artifacts({"name": "software-announcement-progress-1", "expired": False})
        (self.root / "download-empty").touch()
        self.assert_stopped(self.restore(2))


if __name__ == "__main__":
    unittest.main()
