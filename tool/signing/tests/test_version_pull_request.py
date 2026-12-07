"""Exercise the protected version PR driver against real local Git refs."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from release import merge_version_bump as bump


class VersionPullRequestTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        previous = os.getcwd()
        self.addCleanup(os.chdir, previous)
        self.repo = Path(tmp.name)
        os.chdir(self.repo)
        bump.git("init", "-q", "--bare", "origin.git")
        bump.git("init", "-q", "-b", "dev", "work")
        os.chdir("work")
        bump.git("config", "user.name", "Version Bot")
        bump.git("config", "user.email", "fixture@example.invalid")
        bump.git("remote", "add", "origin", str(self.repo / "origin.git"))
        Path("version.json").write_text("1")
        bump.git("add", "version.json")
        bump.git("commit", "-qm", "trigger")
        self.trigger = bump.git("rev-parse", "HEAD")
        bump.git("push", "-q", "origin", "HEAD:dev")
        Path("version.json").write_text("2")
        bump.git("commit", "-qam", "2")
        self.head = bump.git("rev-parse", "HEAD")
        self.branch = "release-version/run-123"
        self.pr = None
        self.posts = 0
        self.race = False
        self.foreign_tree = False
        self.refuse_create = False
        self.api_mock = patch.object(bump, "api", self.api)
        self.api_mock.start()
        self.addCleanup(self.api_mock.stop)

    def commit(self, parent, tree):
        return bump.git("commit-tree", tree, "-p", parent, "-m", "merge fixture")

    def api(self, path, method="GET", **body):
        if path.startswith("pulls?"):
            return [self.pr] if self.pr else []
        if path == "pulls" and method == "POST":
            if self.refuse_create:
                raise subprocess.CalledProcessError(1, ["gh", "api"])
            self.posts += 1
            self.assertEqual(body["base"], "dev")
            self.assertEqual(body["head"], self.branch)
            repo = {"full_name": bump.REPOSITORY}
            self.pr = {"number": 1, "user": {"id": 41898282}, "state": "open", "merged_at": None,
                       "head": {"repo": repo, "ref": self.branch, "sha": bump.remote_head(self.branch)},
                       "base": {"repo": repo, "ref": "dev", "sha": bump.remote_head("dev")}, "mergeable": True}
            return self.pr
        if path == "pulls/1" and method == "GET":
            return self.pr
        if path == "pulls/1/merge" and method == "PUT":
            self.assertEqual(body["sha"], self.head)
            self.assertEqual(body["merge_method"], "squash")
            parent = self.trigger
            if self.race:
                parent = self.commit(parent, bump.git("rev-parse", "HEAD^{tree}"))
            tree = bump.git("rev-parse", f"{self.trigger if self.foreign_tree else self.head}^{{tree}}")
            merged = self.commit(parent, tree)
            bump.git("push", "-q", "origin", f"{merged}:dev")
            self.pr.update(merged_at="today", merge_commit_sha=merged, state="closed")
            return {"merged": True, "sha": merged}
        self.fail((path, method, body))

    def run_bump(self):
        return bump.publish(self.trigger, "123")

    def test_merge_reuse_and_branch_cleanup(self):
        merged = self.run_bump()
        self.assertEqual(bump.remote_head("dev"), merged)
        self.assertEqual(bump.remote_head(self.branch), "")
        self.assertEqual(self.run_bump(), merged)
        self.assertEqual(self.posts, 1)

    def test_dev_advance_before_merge_never_creates_a_pr(self):
        bump.git("push", "-q", "origin", "HEAD:dev")
        with self.assertRaisesRegex(ValueError, "dev moved"):
            self.run_bump()
        self.assertEqual(self.posts, 0)

    def test_fails_closed_if_dev_advances_during_merge(self):
        self.race = True
        with self.assertRaisesRegex(ValueError, "cannot be released"):
            self.run_bump()

    def test_wrong_merged_tree_is_refused(self):
        self.foreign_tree = True
        with self.assertRaisesRegex(ValueError, "cannot be released"):
            self.run_bump()

    def test_failed_creation_rolls_back_only_our_branch(self):
        self.refuse_create = True
        with self.assertRaises(subprocess.CalledProcessError):
            self.run_bump()
        self.assertEqual(bump.remote_head(self.branch), "")

    def test_different_existing_branch_is_never_overwritten(self):
        bump.git("push", "-q", "origin", f"{self.trigger}:refs/heads/{self.branch}")
        with self.assertRaisesRegex(ValueError, "different commit"):
            self.run_bump()
        self.assertEqual(bump.remote_head(self.branch), self.trigger)
