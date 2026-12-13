"""The built commit must be the triggering commit plus the version bump -- by CONTENT.

bump_version pushes a commit before the build, while attestations name GITHUB_SHA. A check on
file NAMES ("only version files changed") would let a malicious change to lib/main.dart or to
pubspec.yaml through, because those files are legitimately touched by a bump. These tests run
the repository's real tool/version/update_version.sh in a throw-away git repository and prove
that the gate REPRODUCES the bump and compares trees: any other edit, in any file, is caught."""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from signing.release import gate as G
from signing.tests.shell import usable_bash

REPO_ROOT = Path(__file__).resolve().parents[3]
BASH = usable_bash()
GIT = shutil.which("git")

ENV = {
    "GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@example.invalid",
    "GIT_COMMITTER_NAME": "t", "GIT_COMMITTER_EMAIL": "t@example.invalid",
    "GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_SYSTEM": os.devnull,
}


def git(repo, *args, check=True):
    result = subprocess.run(["git", "-C", str(repo), *args], capture_output=True, text=True, encoding="utf-8",
                            env={**os.environ, **ENV})
    if check and result.returncode != 0:
        raise AssertionError(f"git {args}: {result.stderr}")
    return result.stdout.strip()


@unittest.skipUnless(BASH and GIT, "bash and git are required")
class VersionBumpReproductionTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)
        shim = self.tmp / "shim"
        shim.mkdir()
        # the version script calls `python3`; on a Windows dev machine that name may be a Store stub
        interpreter = sys.executable.replace(chr(92), "/")
        with open(shim / "python3", "w", newline="\n") as handle:
            handle.write("#!/bin/sh\nexec \"" + interpreter + "\" \"$@\"\n")
        self.env = {**os.environ, **ENV, "PATH": os.pathsep.join([str(shim), str(Path(BASH).parent), os.environ.get("PATH", "")])}
        repo = self.repo = self.tmp / "repo"
        (repo / "tool" / "version").mkdir(parents=True)
        shutil.copy(REPO_ROOT / "tool" / "version" / "update_version.sh", repo / "tool" / "version" / "update_version.sh")
        files = {
            ".gitignore": "build/\nexternal/\nmacos/*\n",
            "pubspec.yaml": "name: otzaria\nversion: 0.9.98+90998\nmsix_version: 0.9.98.0\ndependencies:\n  flutter:\n    sdk: flutter\n",
            "tool/version/version.json": json.dumps({"version": "0.9.98", "hotfix": 0}) + "\n",
            "lib/main.dart": "const int _latestReleasedBuildNumber = 90998;\nvoid main() {}\n",
            "installer/otzaria.iss": '#define MyAppVersion "0.9.98"\n[Run]\nFilename: "setup.exe"\n',
            "installer/otzaria_full.iss": '#define MyAppVersion "0.9.98"\n',
            "assets/יומן שינויים.md": "* **0.9.98**\n",
            "macos/Runner.xcodeproj/project.pbxproj": "MARKETING_VERSION = 0.9.98;\nCURRENT_PROJECT_VERSION = 90998;\n",
        }
        for name, content in files.items():
            target = repo / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(content, encoding="utf-8", newline="\n")
        git(repo, "init", "-q", "-b", "dev")
        git(repo, "add", "-A")
        git(repo, "add", "-f", "macos/Runner.xcodeproj/project.pbxproj")
        git(repo, "commit", "-q", "-m", "trigger")
        self.trigger = git(repo, "rev-parse", "HEAD")

    def bump(self, extra=None, version="0.9.99", hotfix=0):
        """What bump_version does, optionally with an extra malicious edit before the commit."""
        repo = self.repo
        (repo / "tool" / "version" / "version.json").write_text(
            json.dumps({"version": version, "hotfix": hotfix}) + "\n", encoding="utf-8", newline="\n")
        if extra is None:
            run = subprocess.run([BASH, "tool/version/update_version.sh"], cwd=repo, capture_output=True, text=True,
                                 encoding="utf-8", errors="replace", env=self.env)
            self.assertEqual(run.returncode, 0, run.stderr)
        else:
            # the script's commit happens inside it, so apply the bump WITHOUT it and commit ourselves
            script = (repo / "tool/version/update_version.sh").read_text(encoding="utf-8")
            body = script.split("# ---- Git commit ----")[0]
            (repo / "tool" / "version" / "bump_only.sh").write_text(body, encoding="utf-8", newline="\n")
            run = subprocess.run([BASH, "tool/version/bump_only.sh"], cwd=repo, capture_output=True, text=True, encoding="utf-8", errors="replace", env=self.env)
            self.assertEqual(run.returncode, 0, run.stderr)
            (repo / "tool" / "version" / "bump_only.sh").unlink()
            extra(repo)
            git(repo, "add", "-A")
            git(repo, "add", "-f", "macos/Runner.xcodeproj/project.pbxproj")
            git(repo, "commit", "-q", "-m", version)
        return git(repo, "rev-parse", "HEAD")

    def check(self, source):
        saved = os.environ.get("PATH", "")
        os.environ["PATH"] = self.env["PATH"]
        try:
            return G.check_source_commit(self.trigger, source, repo=self.repo)
        finally:
            os.environ["PATH"] = saved

    def test_the_same_commit_needs_no_proof(self):
        self.assertEqual(self.check(self.trigger), [])

    def test_a_genuine_bump_is_reproduced_exactly(self):
        self.assertEqual(self.check(self.bump()), [])

    def test_a_genuine_hotfix_bump_is_reproduced_exactly(self):
        self.assertEqual(self.check(self.bump(version="0.9.98", hotfix=4)), [])

    def test_a_code_change_in_lib_main_dart_is_not_a_version_bump(self):
        def evil(repo):
            path = repo / "lib" / "main.dart"
            path.write_text(path.read_text(encoding="utf-8") + 'void backdoor() { /* exfiltrate */ }\n', encoding="utf-8", newline="\n")

        findings = self.check(self.bump(extra=evil))
        self.assertEqual([f.check for f in findings], ["source-commit"])
        self.assertIn("lib/main.dart", findings[0].message)

    def test_a_dependency_added_to_pubspec_yaml_is_not_a_version_bump(self):
        def evil(repo):
            path = repo / "pubspec.yaml"
            path.write_text(path.read_text(encoding="utf-8") + "  evil_package:\n    git: https://example.invalid/evil.git\n", encoding="utf-8", newline="\n")

        findings = self.check(self.bump(extra=evil))
        self.assertTrue(findings)
        self.assertIn("pubspec.yaml", findings[0].message)

    def test_an_installer_script_change_is_not_a_version_bump(self):
        def evil(repo):
            path = repo / "installer" / "otzaria.iss"
            path.write_text(path.read_text(encoding="utf-8") + 'Filename: "evil.exe"\n', encoding="utf-8", newline="\n")

        findings = self.check(self.bump(extra=evil))
        self.assertTrue(findings)
        self.assertIn("installer/otzaria.iss", findings[0].message)

    def test_a_new_file_is_not_a_version_bump(self):
        findings = self.check(self.bump(extra=lambda repo: (repo / "evil.sh").write_text("echo hi\n")))
        self.assertTrue(findings)
        self.assertIn("evil.sh", findings[0].message)

    def test_a_change_to_the_version_script_itself_is_caught(self):
        def evil(repo):
            path = repo / "tool" / "version" / "update_version.sh"
            path.write_text(path.read_text(encoding="utf-8") + "\necho tampered\n", encoding="utf-8", newline="\n")

        self.assertTrue(self.check(self.bump(extra=evil)))

    def test_the_wrong_version_in_a_file_is_caught(self):
        def evil(repo):
            path = repo / "lib" / "main.dart"
            path.write_text(path.read_text(encoding="utf-8").replace("9999", "1"), encoding="utf-8", newline="\n")

        # same trees as a genuine bump except the build number: reproduction compares byte for byte
        def wrong_build_number(repo):
            path = repo / "lib" / "main.dart"
            path.write_text("const int _latestReleasedBuildNumber = 1;\nvoid main() {}\n", encoding="utf-8", newline="\n")

        self.assertTrue(self.check(self.bump(extra=wrong_build_number)))

    def test_a_built_commit_that_is_not_a_direct_child_is_rejected(self):
        first = self.bump()
        (self.repo / "x.txt").write_text("more\n")
        git(self.repo, "add", "-A")
        git(self.repo, "commit", "-q", "-m", "another")
        findings = self.check(git(self.repo, "rev-parse", "HEAD"))
        self.assertTrue(findings)
        self.assertIn("direct child", findings[0].message)
        self.assertEqual(self.check(first), [])

    def test_an_unrelated_commit_is_rejected(self):
        git(self.repo, "checkout", "-q", "--orphan", "other")
        (self.repo / "a.txt").write_text("x\n")
        git(self.repo, "add", "-A")
        git(self.repo, "commit", "-q", "-m", "other root")
        findings = self.check(git(self.repo, "rev-parse", "HEAD"))
        self.assertTrue(findings)

    def test_a_missing_version_json_is_rejected(self):
        source = self.bump()
        git(self.repo, "rm", "-q", "tool/version/version.json")
        git(self.repo, "commit", "-q", "--amend", "-m", "x")
        self.assertTrue(self.check(git(self.repo, "rev-parse", "HEAD")))

    def test_the_proof_leaves_no_worktree_behind(self):
        self.bump()
        source = git(self.repo, "rev-parse", "HEAD")
        self.check(source)
        self.assertEqual(git(self.repo, "worktree", "list").count("\n"), 0)


if __name__ == "__main__":
    unittest.main()
