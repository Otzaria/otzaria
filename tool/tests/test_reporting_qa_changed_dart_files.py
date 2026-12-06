"""Exercise Reporting QA's file selection against real local Git histories."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import textwrap
import unittest


ROOT = Path(__file__).resolve().parents[2]
HELPER = ROOT / "tool/reporting_qa_changed_dart_files.sh"
WORKFLOW = ROOT / ".github/workflows/reporting_qa.yml"


class ChangedDartFilesTest(unittest.TestCase):
    def setUp(self):
        build = ROOT / "build"
        build.mkdir(exist_ok=True)
        temporary = tempfile.TemporaryDirectory(prefix="reporting-qa-git-", dir=build)
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.source = self.root / "source"
        self.remote = self.root / "origin.git"
        self.env = {
            key: value for key, value in os.environ.items()
            if not key.startswith("GIT_")
        }
        self.env.update({
            "GIT_CONFIG_GLOBAL": os.devnull,
            "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_TERMINAL_PROMPT": "0",
        })
        self.git(self.root, "init", "-q", "-b", "dev", str(self.source))
        self.git(self.source, "config", "user.name", "Reporting QA test")
        self.git(self.source, "config", "user.email", "reporting-qa@example.invalid")
        self.git(self.source, "config", "commit.gpgSign", "false")
        for name in ["base_only.dart", "pr.dart", "deleted.dart", "rename_me.dart"]:
            self.write(name, f"// {name}\n")
        self.root_commit = self.commit("initial commit")
        self.write("common.dart", "// already present in both branches\n")
        self.ancestor = self.commit("common ancestor")
        self.git(self.source, "branch", "feature")
        self.write("base_only.dart", "// changed only on dev\n")
        self.base = self.commit("advance dev")
        self.git(self.source, "checkout", "-q", "feature")
        self.write("pr.dart", "// changed by the pull request\n")
        self.head = self.commit("feature change")

    def git(self, directory, *args):
        return subprocess.check_output(
            ["git", "-C", str(directory), *args],
            env=self.env, stderr=subprocess.PIPE,
        ).decode().strip()

    def write(self, name, content):
        path = self.source / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")

    def commit(self, message):
        self.git(self.source, "add", "-A")
        self.git(self.source, "commit", "-q", "-m", message)
        return self.git(self.source, "rev-parse", "HEAD")

    def clone(self, *, depth=None, branch="feature", remote_depth=None):
        remote_args = ["clone", "-q", "--bare"]
        if remote_depth is not None:
            remote_args.extend([f"--depth={remote_depth}", "--no-single-branch"])
        self.git(self.root, *remote_args, self.source.as_uri(), str(self.remote))
        repo = self.root / "checkout"
        args = ["clone", "-q", "--branch", branch]
        if depth is not None:
            args.append(f"--depth={depth}")
        self.git(self.root, *args, self.remote.as_uri(), str(repo))
        return repo

    def environment(self, repo, base):
        return {
            **self.env,
            "REPORT_QA_BASE_SHA": base,
            "GITHUB_SHA": self.git(repo, "rev-parse", "HEAD"),
        }

    def select(self, repo, base=None):
        return subprocess.run(
            ["bash", str(HELPER)], cwd=repo,
            env=self.environment(repo, self.base if base is None else base),
            capture_output=True,
        )

    def assert_paths(self, result, expected):
        self.assertEqual(result.returncode, 0, result.stderr.decode())
        if result.stdout:
            self.assertTrue(result.stdout.endswith(b"\0"), result.stdout)
        paths = result.stdout.decode().split("\0")
        self.assertEqual(set(paths[:-1]), set(expected))
        self.assertEqual(paths[-1], "")

    def unrelated_base(self):
        self.git(self.source, "checkout", "-q", "--orphan", "unrelated")
        self.git(self.source, "rm", "-q", "-rf", ".")
        self.write("other.dart", "// unrelated history\n")
        return self.commit("unrelated root")

    def merge_branches(self):
        for branch in ("dev", "feature"):
            self.git(self.source, "checkout", "-q", branch)
            self.write(f"{branch}-long.dart", "// extends the main parent\n")
            self.commit(f"extend {branch}")
            self.git(self.source, "checkout", "-qb", f"{branch}-side", self.root_commit)
            self.write(f"{branch}-short.dart", "// independent side branch\n")
            self.commit(f"side branch for {branch}")
            self.git(self.source, "checkout", "-q", branch)
            self.git(self.source, "merge", "-q", "--no-edit", f"{branch}-side")
        self.base = self.git(self.source, "rev-parse", "dev")

    def run_format_step(self, repo, base):
        helper = repo / "tool/reporting_qa_changed_dart_files.sh"
        helper.parent.mkdir(exist_ok=True)
        shutil.copyfile(HELPER, helper)
        binaries = self.root / "bin"
        binaries.mkdir()
        dart = binaries / "dart"
        dart.write_text(
            "#!/usr/bin/env bash\nprintf '%s\\0' \"$@\" > formatter-args.nul\n",
            encoding="utf-8",
        )
        dart.chmod(0o755)
        workflow = WORKFLOW.read_text(encoding="utf-8")
        step = workflow.split(
            "      - name: Check changed Dart formatting and save the patch\n", 1
        )[1].split("\n      - name:", 1)[0]
        script = textwrap.dedent(step.split("        run: |\n", 1)[1])
        env = self.environment(repo, base)
        env["PATH"] = str(binaries) + os.pathsep + env["PATH"]
        return subprocess.run(
            ["bash", "-c", script], cwd=repo, env=env, capture_output=True,
        )

    def test_diverged_full_history_excludes_base_only_changes(self):
        repo = self.clone()
        self.assert_paths(self.select(repo), ["pr.dart"])

    def test_existing_common_ancestor_does_not_require_remote(self):
        repo = self.clone()
        self.git(repo, "remote", "set-url", "origin", str(self.root / "missing"))
        self.assert_paths(self.select(repo), ["pr.dart"])

    def test_shallow_checkout_fetches_missing_common_ancestor(self):
        repo = self.clone(depth=1)
        self.assertEqual(self.git(repo, "rev-parse", "--is-shallow-repository"), "true")
        self.assert_paths(self.select(repo), ["pr.dart"])
        self.assertEqual(self.git(repo, "merge-base", self.base, "HEAD"), self.ancestor)

    def test_shallow_history_with_common_ancestor_does_not_require_remote(self):
        repo = self.clone(depth=2)
        self.git(repo, "fetch", "--no-tags", "--depth=2", "origin", self.base)
        self.assertEqual(self.git(repo, "rev-parse", "--is-shallow-repository"), "true")
        self.git(repo, "remote", "set-url", "origin", str(self.root / "missing"))
        self.assert_paths(self.select(repo), ["pr.dart"])

    def test_shallow_merges_do_not_use_an_older_visible_ancestor(self):
        self.merge_branches()
        repo = self.clone(depth=3)
        self.git(repo, "fetch", "--no-tags", "--depth=3", "origin", self.base)
        self.assertEqual(self.git(repo, "merge-base", self.base, "HEAD"), self.root_commit)
        self.assert_paths(
            self.select(repo), ["pr.dart", "feature-long.dart", "feature-short.dart"]
        )

    def test_incomplete_remote_history_fails_without_emitting_paths(self):
        self.merge_branches()
        repo = self.clone(depth=2, remote_depth=3)
        self.git(repo, "fetch", "--no-tags", "--depth=2", "origin", self.base)
        result = self.select(repo)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, b"")
        self.assertIn(b"Cannot complete shallow history", result.stderr)

    def test_ancestor_base_includes_every_pr_commit(self):
        self.write("second.dart", "// second feature commit\n")
        self.commit("second change")
        repo = self.clone()
        self.assert_paths(self.select(repo, self.ancestor), ["pr.dart", "second.dart"])

    def test_base_only_changes_leave_an_empty_file_list(self):
        self.git(self.source, "branch", "empty-pr", self.ancestor)
        repo = self.clone(branch="empty-pr")
        self.assert_paths(self.select(repo), [])

    def test_renames_deletions_exclusion_and_nul_paths(self):
        self.git(self.source, "mv", "rename_me.dart", "renamed file.dart")
        (self.source / "deleted.dart").unlink()
        special_path = "lib/with space\nשורה.dart"
        self.write(special_path, "// new Dart file\n")
        self.write("notes.txt", "not Dart\n")
        self.write("packages/super_native_extensions/lib/vendor.dart", "// vendor\n")
        self.commit("rename, delete and add files")
        repo = self.clone()
        self.assert_paths(
            self.select(repo), ["pr.dart", "renamed file.dart", special_path]
        )

    def test_manual_run_keeps_only_last_commit_scope(self):
        self.write("last.dart", "// latest feature commit\n")
        self.commit("last change")
        repo = self.clone(depth=1)
        self.assert_paths(self.select(repo, ""), ["last.dart"])

    def test_unrelated_histories_fail_without_emitting_paths(self):
        unrelated = self.unrelated_base()
        repo = self.clone()
        result = self.select(repo, unrelated)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, b"")

    def test_failed_fetch_is_not_an_empty_success(self):
        repo = self.clone(depth=1)
        self.git(repo, "remote", "set-url", "origin", str(self.root / "missing"))
        result = self.select(repo)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, b"")

    def test_diff_error_is_not_an_empty_success(self):
        repo = self.clone()
        self.git(repo, "config", "diff.orderFile", str(self.root / "missing-order"))
        result = self.select(repo)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, b"")

    def test_workflow_passes_only_pr_files_to_formatter(self):
        self.write("-edge.dart", "// a path that starts like an option\n")
        special_path = "lib/with space\nשורה.dart"
        self.write(special_path, "// a path with whitespace\n")
        self.commit("add paths requiring special handling")
        repo = self.clone(depth=1)
        result = self.run_format_step(repo, self.base)
        self.assertEqual(result.returncode, 0, result.stderr.decode())
        self.assertEqual(
            (repo / "formatter-args.nul").read_bytes(),
            f"format\0--\0-edge.dart\0{special_path}\0pr.dart\0".encode(),
        )

    def test_workflow_stops_before_formatter_without_common_ancestor(self):
        unrelated = self.unrelated_base()
        repo = self.clone()
        result = self.run_format_step(repo, unrelated)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((repo / "formatter-args.nul").exists())
        self.assertFalse((repo / "build/reporting_qa/format.patch").exists())

    def test_workflow_stops_before_patch_when_diff_fails(self):
        repo = self.clone()
        self.git(repo, "config", "diff.orderFile", str(self.root / "missing-order"))
        result = self.run_format_step(repo, self.base)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((repo / "formatter-args.nul").exists())
        self.assertFalse((repo / "build/reporting_qa/format.patch").exists())


if __name__ == "__main__":
    unittest.main()
