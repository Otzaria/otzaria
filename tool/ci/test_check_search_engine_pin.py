import re
import subprocess
import tempfile
import unittest
from pathlib import Path

from tool.ci import check_search_engine_pin as pin

ROOT = Path(__file__).resolve().parents[2]
WORKFLOWS = sorted((ROOT / ".github/workflows").glob("*.yml"))
ACTION = "/.github/actions/seforim-engine-from-source"
# Commands that run the build hooks of the app's packages, directly or in a script.
RUNS_HOOKS = re.compile(r"(?<![\w-])(?:flutter\s+(?:build|test|run|drive)|dart\s+(?:run|test|build)|\./gradlew)\s"
                        r"|validate_otzaria_windows_release\.py --build|/ios_export_runner\.py|/run_installed_pdf_ios\.py"
                        r"|/measure_db_read_admission\.py")
# A job that builds an app of its own, without the engine.
OWN_APP = "flutter create "


class EnginePin(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.engine, self.app = self.root / "engine-repo", self.root / "app"
        self.engine.mkdir()
        self.app.mkdir()
        self.git("init", "-q")
        self.write("engine/src/lib.rs", "// 1\n")
        self.write("otzaria/pubspec.yaml", "name: otzaria_search\nversion: 0.3.1\n")
        self.release = self.commit(self.hashes("v0.3.1"))
        self.git("tag", "v0.3.1")
        self.pubspec("")

    def git(self, *args):
        return subprocess.run(["git", "-C", str(self.engine), "-c", "user.name=t", "-c", "user.email=t@t",
                               "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null", *args],
                              capture_output=True, text=True, check=True).stdout.strip()

    def write(self, name, text):
        path = self.engine / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8", newline="\n")

    def hashes(self, tag, assets=pin.ASSETS):
        rows = "".join(f"  '{name}': '{'ab' * 32}',\n" for name in assets)
        return f"const String? releaseTag = '{tag}';\nconst Map<String, String> assetSha256 = {{\n{rows}}};\n"

    def commit(self, hashes=None):
        if hashes is not None:
            self.write("otzaria/lib/native_asset_hashes.g.dart", hashes)
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "c")
        return self.git("rev-parse", "HEAD")

    def pubspec(self, hooks, source="git"):
        (self.app / "pubspec.yaml").write_text(f"name: app\n{hooks}", encoding="utf-8", newline="\n")
        self.lock(self.release, source)

    def lock(self, commit, source="git"):
        (self.app / "pubspec.lock").write_text(f'''packages:
  otzaria_search:
    dependency: "direct main"
    description:
      path: otzaria
      ref: "{commit}"
      resolved-ref: "{commit}"
      url: "{self.engine.as_posix()}"
    source: {source}
    version: "0.3.1"
  path:
    dependency: transitive
    source: hosted
''', encoding="utf-8", newline="\n")

    def check(self):
        with tempfile.TemporaryDirectory() as work:
            return pin.check(self.app, work)

    def test_a_release_commit_ships_the_published_libraries(self):
        self.assertIn("published libraries of v0.3.1", self.check())

    def test_a_later_commit_with_the_same_library_sources_is_accepted(self):
        self.write("otzaria/lib/models.dart", "// dart only\n")
        self.lock(self.commit())
        self.assertIn("published libraries of v0.3.1", self.check())

    def test_a_later_commit_with_other_library_sources_is_refused(self):
        self.write("engine/src/lib.rs", "// 2\n")
        self.lock(self.commit())
        with self.assertRaisesRegex(pin.PinError, "engine/src/lib.rs"):
            self.check()

    def test_hashes_of_an_older_release_are_refused(self):
        self.lock(self.commit(self.hashes("v0.3.0")))
        with self.assertRaisesRegex(pin.PinError, "pins the libraries of v0.3.0"):
            self.check()

    def test_a_release_without_one_platform_is_refused(self):
        self.lock(self.commit(self.hashes("v0.3.1", pin.ASSETS[1:])))
        with self.assertRaisesRegex(pin.PinError, re.escape(pin.ASSETS[0])):
            self.check()

    def test_building_from_source_needs_no_release(self):
        self.pubspec("hooks:\n  user_defines:\n    # why\n    otzaria_search:\n      # why\n      source: cargo\n")
        self.lock(self.commit(self.hashes("v0.3.0")))
        self.assertIn("compiles the library", self.check())

    def test_a_local_library_or_a_local_package_is_refused(self):
        self.pubspec("hooks:\n  user_defines:\n    otzaria_search:\n      source: file\n      path: x.dll\n")
        with self.assertRaisesRegex(pin.PinError, "source: file"):
            self.check()
        self.pubspec("", source="path")
        with self.assertRaisesRegex(pin.PinError, "locked to a commit"):
            self.check()


class EngineFromSource(unittest.TestCase):
    """While pubspec.yaml sets source: cargo, a job that runs the hooks needs the sources and the toolchain."""

    def test_the_action_and_this_check_read_the_same_hook_source(self):
        action = (ROOT / ".github/actions/seforim-engine-from-source/action.yml").read_text(encoding="utf-8")
        line = re.search(r"\$n\+\+ if /(.+?)/;", action).group(1)
        pubspec = (ROOT / "pubspec.yaml").read_text(encoding="utf-8")
        self.assertEqual(bool(re.search(line, pubspec, re.M)), pin.hook_source(pubspec) == "cargo")

    def test_every_job_that_runs_the_build_hooks_prepares_the_engine_first(self):
        if pin.hook_source((ROOT / "pubspec.yaml").read_text(encoding="utf-8")) != "cargo":
            self.skipTest("the library is downloaded: no job compiles it")
        unprepared = []
        for workflow in WORKFLOWS:
            jobs = workflow.read_text(encoding="utf-8").partition("\njobs:\n")[2]
            for job in re.split(r"^(?=  [\w-]+:\s*$)", jobs, flags=re.M):
                if OWN_APP in job:
                    continue
                for line in job.splitlines():
                    if ACTION in line:
                        break
                    if RUNS_HOOKS.search(line + " ") and not line.lstrip().startswith("#"):
                        unprepared.append(f"{workflow.name} / {job.split(':')[0].strip()}: {line.strip()[:80]}")
                        break
        self.assertEqual(unprepared, [])


if __name__ == "__main__":
    unittest.main()
