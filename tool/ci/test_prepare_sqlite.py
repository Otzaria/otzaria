import contextlib
import hashlib
import io
import os
from pathlib import Path
import re
import subprocess
import tempfile
import textwrap
import unittest
from unittest.mock import patch

from tool.ci import prepare_sqlite as sqlite


class SqliteCacheTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.binary = b"pinned SQLite native binary"
        self.digest = hashlib.sha256(self.binary).hexdigest()

    def download(self, command, **kwargs):
        self.assertEqual(Path(command[0]).name, "bash")
        self.assertIn("sqlite3-3.9.2/", command[-2])
        Path(command[-1]).write_bytes(self.binary)

    def hashes(self, os, arch="x64"):
        ext = {"windows": "dll", "macos": "dylib", "linux": "so"}[os]
        prefix = "" if os == "windows" else "lib"
        return {f"{prefix}sqlite3.{arch}.{os}.{ext}": self.digest}

    def prepare(self, os="linux", arch="x64"):
        return sqlite.prepare(self.root, "sqlite3-3.9.2", self.hashes(os, arch), os, arch)

    def test_hook_reuses_verified_native_binary_on_each_host(self):
        for os, filename in [("linux", "libsqlite3.so"), ("macos", "libsqlite3.dylib"),
                             ("windows", "sqlite3.dll")]:
            with self.subTest(os=os), patch.object(sqlite.subprocess, "run", self.download):
                target = self.prepare(os)
                self.assertEqual(target.name, filename)
                self.assertEqual(target.parent.name, f"download-{self.digest[:8]}")
                self.assertEqual(target.read_bytes(), self.binary)
                if sqlite.platform.system() != "Windows":
                    self.assertEqual(target.stat().st_mode & 0o777, 0o644)
            with patch.object(sqlite.subprocess, "run") as request:
                self.assertEqual(self.prepare(os), target)
                request.assert_not_called()

    def test_corrupt_cache_is_replaced_after_hash_verification(self):
        with patch.object(sqlite.subprocess, "run", self.download):
            target = self.prepare()
            target.write_bytes(b"corrupt")
            self.prepare()
        self.assertEqual(target.read_bytes(), self.binary)

    def test_cached_library_remains_readable_when_copied_to_bundle(self):
        if sqlite.platform.system() == "Windows":
            self.skipTest("POSIX file mode")
        with patch.object(sqlite.subprocess, "run", self.download):
            target = self.prepare()
        target.chmod(0o600)
        with patch.object(sqlite.subprocess, "run") as request:
            self.prepare()
            request.assert_not_called()
        self.assertEqual(target.stat().st_mode & 0o777, 0o644)

    def test_windows_arm_runner_matches_sdk_even_when_python_is_emulated(self):
        with patch.object(sqlite.platform, "system", return_value="Windows"), \
             patch.object(sqlite.platform, "machine", return_value="AMD64"), \
             patch.dict(sqlite.os.environ, {"RUNNER_ARCH": "ARM64"}):
            self.assertEqual(sqlite.host_target(), ("windows", "arm64"))

    def test_ios_simulator_cache_keeps_the_host_binary_separate(self):
        binaries = {
            "libsqlite3.arm64.macos.dylib": b"macOS host",
            "libsqlite3.arm64.ios_sim.dylib": b"iOS Simulator",
        }
        hashes = {name: hashlib.sha256(data).hexdigest()
                  for name, data in binaries.items()}
        downloaded = []
        def download(command, **kwargs):
            name = command[-2].rsplit("/", 1)[-1]
            downloaded.append(name)
            Path(command[-1]).write_bytes(binaries[name])
        with patch.object(sqlite.subprocess, "run", download):
            host = sqlite.prepare(self.root, "sqlite3-3.9.2", hashes, "macos", "arm64")
            simulator = sqlite.prepare(self.root, "sqlite3-3.9.2", hashes, "ios_sim", "arm64")
        self.assertEqual(downloaded, list(binaries))
        self.assertEqual(host.read_bytes(), b"macOS host")
        self.assertEqual(simulator.read_bytes(), b"iOS Simulator")
        self.assertNotEqual(host.parent, simulator.parent)
        self.assertEqual(simulator.name, "libsqlite3.dylib")
        self.assertEqual(simulator.parent.name,
                         f"download-{hashes['libsqlite3.arm64.ios_sim.dylib'][:8]}")
        with patch.object(sqlite.subprocess, "run") as request:
            sqlite.prepare(self.root, "sqlite3-3.9.2", hashes, "ios_sim", "arm64")
            request.assert_not_called()

    def test_cli_warms_host_and_matching_simulator_architecture(self):
        for runner_arch, architecture in [("ARM64", "arm64"), ("X64", "x64")]:
            hashes = {f"libsqlite3.{architecture}.{system}.dylib": self.digest
                      for system in ["macos", "ios_sim"]}
            with self.subTest(architecture=architecture), \
                 patch.object(sqlite.platform, "system", return_value="Darwin"), \
                 patch.object(sqlite.platform, "machine", return_value="x86_64"), \
                 patch.dict(sqlite.os.environ, {"RUNNER_ARCH": runner_arch}), \
                 patch.object(sqlite, "package_metadata", return_value=("sqlite3-3.9.2", hashes)), \
                 patch.object(sqlite, "prepare", return_value=self.root) as prepare, \
                 contextlib.redirect_stdout(io.StringIO()):
                sqlite.main(["--ios-simulator"])
                self.assertEqual([call.args[-2:] for call in prepare.call_args_list],
                                 [("macos", architecture), ("ios_sim", architecture)])

    def test_cli_default_still_warms_only_the_host(self):
        for system in ("linux", "windows", "macos"):
            hashes = self.hashes(system)
            with self.subTest(system=system), \
                 patch.object(sqlite, "host_target", return_value=(system, "x64")), \
                 patch.dict(sqlite.os.environ, {"PUB_CACHE": str(self.root)}), \
                 patch.object(sqlite, "package_metadata", return_value=("sqlite3-3.9.2", hashes)), \
                 patch.object(sqlite, "prepare", return_value=self.root) as prepare, \
                 contextlib.redirect_stdout(io.StringIO()):
                sqlite.main([])
                prepare.assert_called_once_with(sqlite.ROOT, "sqlite3-3.9.2", hashes, system, "x64")

    def test_cli_rejects_simulator_on_non_macos_before_downloading(self):
        with patch.object(sqlite, "host_target", return_value=("linux", "x64")), \
             patch.object(sqlite, "package_metadata") as metadata, \
             contextlib.redirect_stderr(io.StringIO()), \
             self.assertRaises(SystemExit) as error:
            sqlite.main(["--ios-simulator"])
        self.assertEqual(error.exception.code, 2)
        metadata.assert_not_called()

    def test_windows_uses_explicit_git_bash_path_with_spaces(self):
        shell = r"C:\Program Files\Git\bin\bash.exe"
        def download(command, **kwargs):
            self.assertEqual(command[0], shell)
            self.assertEqual(command[1], "tool/release/download_release_asset.sh")
            self.assertEqual(kwargs["cwd"], sqlite.ROOT)
            Path(command[-1]).write_bytes(self.binary)
        with patch.dict(sqlite.os.environ, {"OTZARIA_SQLITE_BASH": shell}), \
             patch.object(sqlite.subprocess, "run", download):
            self.assertEqual(self.prepare().read_bytes(), self.binary)

    def test_wrong_download_hash_never_publishes_binary(self):
        def wrong_binary(command, **kwargs):
            Path(command[-1]).write_bytes(b"untrusted")
        with patch.object(sqlite.subprocess, "run", wrong_binary):
            with self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
                self.prepare()
        self.assertEqual(list(self.root.rglob("libsqlite3.so")), [])
        self.assertEqual(list(self.root.rglob("download-*/*")), [])

    def test_failed_download_preserves_existing_file_and_removes_temporary(self):
        with patch.object(sqlite.subprocess, "run", self.download):
            target = self.prepare()
        target.write_bytes(b"existing")
        def failure(command, **kwargs):
            Path(command[-1]).write_bytes(b"partial")
            raise sqlite.subprocess.CalledProcessError(22, command)
        with patch.object(sqlite.subprocess, "run", failure):
            with self.assertRaises(sqlite.subprocess.CalledProcessError):
                self.prepare()
        self.assertEqual(target.read_bytes(), b"existing")
        self.assertEqual(list(target.parent.iterdir()), [target])

    def metadata_fixture(self, root=None, version="3.9.2", hashes=None, package_hash=None):
        root = root or self.root
        root.mkdir(parents=True, exist_ok=True)
        hashes = hashes or self.hashes("linux")
        package_hash = package_hash or "a" * 64
        pub_cache = self.root / "pub-cache"
        package = pub_cache / "hosted/pub.dev" / f"sqlite3-{version}"
        metadata = package / "lib/src/hook/asset_hashes.dart"
        metadata.parent.mkdir(parents=True, exist_ok=True)
        metadata.write_text(
            f"const String? releaseTag = 'sqlite3-{version}';\n"
            f"const hashes = {hashes!r};\n"
        )
        digest = pub_cache / "hosted-hashes/pub.dev" / f"sqlite3-{version}.sha256"
        digest.parent.mkdir(parents=True, exist_ok=True)
        digest.write_text(package_hash)
        (root / "pubspec.lock").write_text(
            'packages:\n  sqlite3:\n    dependency: "direct main"\n    description:\n'
            f'      name: sqlite3\n      sha256: "{package_hash}"\n'
            f'      url: "https://pub.dev"\n    source: hosted\n    version: "{version}"\n'
            '  other:\n    version: "1.0.0"\n'
        )
        return pub_cache, metadata, digest

    def test_other_project_uses_its_legacy_lock_and_the_current_downloader(self):
        cache, _, _ = self.metadata_fixture()
        legacy = self.root / "legacy"
        binary = b"locked legacy SQLite binary"
        digest = hashlib.sha256(binary).hexdigest()
        self.metadata_fixture(legacy, "3.8.0", {"libsqlite3.x64.linux.so": digest}, "b" * 64)
        old_downloader = legacy / "tool/release/download_release_asset.sh"
        old_downloader.parent.mkdir(parents=True)
        old_downloader.write_text("must not execute the legacy downloader\n")
        before = {p.relative_to(legacy): p.read_bytes() for p in legacy.rglob("*") if p.is_file()}
        def download(command, **kwargs):
            self.assertEqual(Path(kwargs["cwd"]) / command[1],
                             self.root / "tool/release/download_release_asset.sh")
            self.assertEqual(kwargs["cwd"], self.root)
            self.assertEqual(command[-2], "https://github.com/simolus3/sqlite3.dart/releases/download/sqlite3-3.8.0/libsqlite3.x64.linux.so")
            Path(command[-1]).write_bytes(binary)
        with patch.object(sqlite, "ROOT", self.root), \
             patch.object(sqlite, "host_target", return_value=("linux", "x64")), \
             patch.dict(sqlite.os.environ, {"PUB_CACHE": str(cache)}), \
             patch.object(sqlite.subprocess, "run", download), \
             contextlib.redirect_stdout(io.StringIO()):
            sqlite.main(["--project-root", str(legacy)])
        target = legacy / f".dart_tool/hooks_runner/shared/sqlite3/build/download-{digest[:8]}/libsqlite3.so"
        self.assertEqual(target.read_bytes(), binary)
        self.assertFalse((self.root / ".dart_tool").exists())
        after = {p.relative_to(legacy): p.read_bytes() for p in legacy.rglob("*")
                 if p.is_file() and p.relative_to(legacy).parts[0] != ".dart_tool"}
        self.assertEqual(after, before)

    def test_cli_targets_use_their_own_locked_hashes_and_download_once(self):
        binaries = {
            "libsqlite3.x64.linux.so": b"Linux host",
            "libsqlite3.x64.android.so": b"Android x64",
            "libsqlite3.x64.macos.dylib": b"Mac x64",
            "libsqlite3.arm64.macos.dylib": b"Mac arm64",
        }
        hashes = {name: hashlib.sha256(data).hexdigest() for name, data in binaries.items()}
        cache, _, _ = self.metadata_fixture(hashes=hashes)
        downloaded = []
        def download(command, **kwargs):
            name = command[-2].rsplit("/", 1)[-1]
            downloaded.append(name)
            Path(command[-1]).write_bytes(binaries[name])
        with patch.object(sqlite, "ROOT", self.root), \
             patch.object(sqlite, "host_target", return_value=("linux", "x64")), \
             patch.dict(sqlite.os.environ, {"PUB_CACHE": str(cache)}), \
             patch.object(sqlite.subprocess, "run", download), \
             contextlib.redirect_stdout(io.StringIO()):
            sqlite.main(["--target", "android-x64", "--target", "macos-x64",
                         "--target", "macos-arm64", "--target", "android-x64",
                         "--target", "linux-x64"])
        self.assertEqual(downloaded, list(binaries))
        for name, binary in binaries.items():
            filename = "libsqlite3.dylib" if name.endswith(".dylib") else "libsqlite3.so"
            target = self.root / f".dart_tool/hooks_runner/shared/sqlite3/build/download-{hashes[name][:8]}" / filename
            self.assertEqual(target.read_bytes(), binary)

    def test_explicit_targets_deduplicate_the_simulator_and_host(self):
        binaries = {
            "libsqlite3.arm64.macos.dylib": b"Mac host",
            "libsqlite3.arm64.ios_sim.dylib": b"iOS simulator",
        }
        hashes = {name: hashlib.sha256(data).hexdigest() for name, data in binaries.items()}
        cache, _, _ = self.metadata_fixture(hashes=hashes)
        with patch.object(sqlite, "ROOT", self.root), \
             patch.object(sqlite, "host_target", return_value=("macos", "arm64")), \
             patch.dict(sqlite.os.environ, {"PUB_CACHE": str(cache)}), \
             patch.object(sqlite, "prepare", return_value=self.root) as prepare, \
             contextlib.redirect_stdout(io.StringIO()):
            sqlite.main(["--ios-simulator", "--target", "ios_sim-arm64", "--target", "macos-arm64"])
        self.assertEqual([call.args[-2:] for call in prepare.call_args_list],
                         [("macos", "arm64"), ("ios_sim", "arm64")])

    def test_target_missing_from_locked_metadata_is_rejected_before_download(self):
        cache, _, _ = self.metadata_fixture()
        errors = io.StringIO()
        with patch.object(sqlite, "ROOT", self.root), \
             patch.object(sqlite, "host_target", return_value=("linux", "x64")), \
             patch.dict(sqlite.os.environ, {"PUB_CACHE": str(cache)}), \
             patch.object(sqlite, "prepare") as prepare, \
             contextlib.redirect_stderr(errors), \
             self.assertRaises(SystemExit) as error:
            sqlite.main(["--target", "macos-riscv64"])
        self.assertEqual(error.exception.code, 2)
        self.assertIn("libsqlite3.riscv64.macos.dylib", errors.getvalue())
        self.assertIn("sqlite3-3.9.2", errors.getvalue())
        prepare.assert_not_called()
        self.assertFalse((self.root / ".dart_tool").exists())

    def test_target_cannot_accept_the_host_binary_with_a_different_hash(self):
        hashes = {**self.hashes("linux"),
                  "libsqlite3.x64.android.so": hashlib.sha256(b"Android target").hexdigest()}
        cache, _, _ = self.metadata_fixture(hashes=hashes)
        with patch.object(sqlite, "ROOT", self.root), \
             patch.object(sqlite, "host_target", return_value=("linux", "x64")), \
             patch.dict(sqlite.os.environ, {"PUB_CACHE": str(cache)}), \
             patch.object(sqlite.subprocess, "run", self.download), \
             contextlib.redirect_stdout(io.StringIO()), \
             self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
            sqlite.main(["--target", "android-x64"])
        target = self.root / ".dart_tool/hooks_runner/shared/sqlite3/build" / f"download-{hashes['libsqlite3.x64.android.so'][:8]}"
        self.assertEqual(list(target.iterdir()), [])

    def test_reads_binary_hash_from_locked_package_without_resolving_dependencies(self):
        cache, _, _ = self.metadata_fixture()
        with patch.object(sqlite.subprocess, "run") as resolve:
            self.assertEqual(sqlite.package_metadata(self.root, cache),
                             ("sqlite3-3.9.2", self.hashes("linux")))
            resolve.assert_not_called()

    def test_missing_package_is_downloaded_at_exact_locked_version(self):
        cache, _, digest = self.metadata_fixture()
        digest.unlink()
        def resolve(command, **kwargs):
            self.assertEqual(command[1:], ["pub", "cache", "add", "sqlite3", "--version", "3.9.2"])
            self.assertTrue(kwargs["check"])
            digest.write_text("a" * 64)
        with patch.object(sqlite.subprocess, "run", resolve):
            self.assertEqual(sqlite.package_metadata(self.root, cache),
                             ("sqlite3-3.9.2", self.hashes("linux")))

    def test_rejects_package_hash_different_from_lock(self):
        cache, _, digest = self.metadata_fixture()
        digest.write_text("b" * 64)
        with self.assertRaisesRegex(ValueError, "package hash differs"):
            sqlite.package_metadata(self.root, cache)

    def test_rejects_release_tag_different_from_locked_version(self):
        cache, metadata, _ = self.metadata_fixture()
        metadata.write_text(metadata.read_text().replace("sqlite3-3.9.2", "sqlite3-3.9.1"))
        with self.assertRaisesRegex(ValueError, "release tag differs"):
            sqlite.package_metadata(self.root, cache)


class SqliteWorkflowTest(unittest.TestCase):
    def test_apple_bootstrap_prepares_sqlite_before_locked_dependency_resolution(self):
        workflow = (sqlite.ROOT / ".github/workflows/webview_apple_smoke.yml").read_text()
        scenarios = [
            ("portable-webview", ["Resolve locked dependencies"], "macos",
             "--target macos-arm64 --target macos-x64", 2),
            ("portable-webview", ["Resolve locked dependencies"], "ios",
             "--ios-simulator", 2),
            ("ios-pdf", ["Prepare SQLite and resolve locked dependencies", "Verify PDF contracts"],
             "ios", "--ios-simulator", 3),
        ]
        for job_name, step_names, platform, targets, call_count in scenarios:
            with self.subTest(job=job_name, platform=platform), tempfile.TemporaryDirectory() as directory:
                job = workflow.split(f"  {job_name}:", 1)[1]
                job = re.split(r"(?m)^  [a-zA-Z0-9_-]+:", job, maxsplit=1)[0]
                self.assertEqual(sorted(step_names, key=lambda name: job.index(f"- name: {name}\n")), step_names)
                steps = [job.split(f"- name: {name}\n", 1)[1].split("\n      - ", 1)[0] for name in step_names]
                script = "\n".join(textwrap.dedent(step.split("run: |\n", 1)[1]) for step in steps)
                root = Path(directory)
                (root / f"apple-webview-{platform}").mkdir()
                helper = root / "tool/ci/prepare_sqlite.py"
                helper.parent.mkdir(parents=True)
                helper.write_text(
                    "from pathlib import Path\nimport os, sys\n"
                    "Path(os.environ['PREPARED']).touch()\n"
                    "with Path(os.environ['CALLS']).open('a') as log:\n"
                    "    log.write('prepare ' + ' '.join(sys.argv[1:]) + '\\n')\n"
                )
                binary = root / "bin/flutter"
                binary.parent.mkdir()
                binary.write_text(
                    "#!/bin/sh\n"
                    "if [ ! -f \"$PREPARED\" ]; then\n"
                    "  echo \"SQLite was not prepared before flutter $*\" >&2\n"
                    "  exit 29\n"
                    "fi\n"
                    "printf 'flutter %s\\n' \"$*\" >> \"$CALLS\"\n"
                )
                binary.chmod(0o755)
                calls = root / "calls.log"
                environment = {
                    **os.environ,
                    "PATH": str(binary.parent) + os.pathsep + os.environ.get("PATH", ""),
                    "RUNNER_TEMP": str(root), "PROBE_PLATFORM": platform,
                    "PREPARED": str(root / "prepared"), "CALLS": str(calls),
                }
                subprocess.run(["bash", "-e", "-c", script], cwd=root, env=environment,
                               check=True, capture_output=True, text=True)
                actual = calls.read_text().splitlines()
                self.assertEqual(len(actual), call_count)
                self.assertEqual(actual[:2], [f"prepare {targets}", "flutter pub get --enforce-lockfile"])
                if job_name == "ios-pdf":
                    self.assertTrue(actual[2].startswith("flutter test --no-pub "))

    def test_shared_setup_finds_its_helper_from_an_unrelated_working_directory(self):
        action = (sqlite.ROOT / ".github/actions/setup-flutter/action.yml").read_text()
        variable = re.search(r"(?m)^\s+SQLITE_HELPER: (.+)$", action)
        self.assertIsNotNone(variable)
        self.assertIn("${{ github.action_path }}", variable[1])
        script = textwrap.dedent(action.rsplit("      run: |\n", 1)[1])
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            action_path = root / "revised/.github/actions/setup-flutter"
            action_path.mkdir(parents=True)
            helper = root / "revised/tool/ci/prepare_sqlite.py"
            helper.parent.mkdir(parents=True)
            helper.write_text("from pathlib import Path\nimport os\nPath(os.environ['CAPTURE']).write_text(str(Path(__file__).resolve()))\n")
            capture = root / "called-helper"
            environment = {**os.environ, "RUNNER_OS": "Linux", "CAPTURE": str(capture),
                           "SQLITE_HELPER": variable[1].replace("${{ github.action_path }}", str(action_path))}
            subprocess.run(["bash", "-e", "-c", script], cwd=root, env=environment, check=True)
            self.assertEqual(capture.read_text(), str(helper.resolve()))

    def test_reporting_warms_the_legacy_project_before_its_first_native_hook(self):
        workflow = (sqlite.ROOT / ".github/workflows/reporting_qa.yml").read_text()
        step = workflow.split("- name: Verify backup protection with the actual legacy client\n", 1)[1].split("\n      - ", 1)[0]
        script = textwrap.dedent(step.split("run: |\n", 1)[1])
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory) / "revised"
            (root / "build/reporting_qa").mkdir(parents=True)
            legacy = Path(directory) / "legacy client"
            legacy.mkdir()
            locked = {"pubspec.yaml": b"name: legacy_client\n", "pubspec.lock": b"frozen legacy dependencies\n"}
            for name, content in locked.items():
                (legacy / name).write_bytes(content)
            subprocess.run(["git", "init", "--quiet", str(legacy)], check=True)
            subprocess.run(["git", "-C", str(legacy), "add", "pubspec.yaml", "pubspec.lock"], check=True)
            helper = root / "tool/ci/prepare_sqlite.py"
            helper.parent.mkdir(parents=True)
            helper.write_text(
                "import argparse, os\nfrom pathlib import Path\n"
                "parser = argparse.ArgumentParser()\n"
                "parser.add_argument('--project-root', type=Path, required=True)\n"
                "project = parser.parse_args().project_root.resolve()\n"
                "assert project == Path(os.environ['REPORT_QA_LEGACY_ROOT']).resolve()\n"
                "assert (project / 'dependencies-resolved').is_file()\n"
                "(project / 'sqlite-prepared').touch()\n"
                "with Path(os.environ['CALLS']).open('a') as log:\n"
                "    log.write('prepare ' + str(project) + '\\n')\n"
            )
            binary = Path(directory) / "legacy sdk/bin/flutter"
            binary.parent.mkdir(parents=True)
            binary.write_text(
                "#!/bin/sh\nset -eu\n"
                "if [ \"$1\" = --version ]; then\n"
                "  printf '{\"frameworkVersion\": \"3.47.7\"}\\n'\n"
                "  exit 0\n"
                "fi\n"
                "[ \"$PWD\" = \"$REPORT_QA_LEGACY_ROOT\" ]\n"
                "printf 'flutter %s\\n' \"$*\" >> \"$CALLS\"\n"
                "case \"$1\" in\n"
                "  pub) touch dependencies-resolved ;;\n"
                "  test) test -f sqlite-prepared ;;\n"
                "  *) exit 29 ;;\n"
                "esac\n"
            )
            binary.chmod(0o755)
            calls = root / "calls.log"
            environment = {
                **os.environ,
                "PATH": str(binary.parent) + os.pathsep + os.environ.get("PATH", ""),
                "FLUTTER_ROOT": str(binary.parent.parent), "GITHUB_WORKSPACE": str(root),
                "REPORT_QA_LEGACY_ROOT": str(legacy), "REPORT_QA_LEGACY_FLUTTER_VERSION": "3.47.7",
                "CALLS": str(calls),
            }
            subprocess.run(["bash", "-e", "-c", script], cwd=root, env=environment,
                           check=True, capture_output=True, text=True)
            actual = calls.read_text().splitlines()
            self.assertEqual(len(actual), 3)
            self.assertEqual(actual[:2], ["flutter pub get --enforce-lockfile", f"prepare {legacy.resolve()}"])
            self.assertTrue(actual[2].startswith("flutter test --no-pub "))
            self.assertIn("test/reports/qa_legacy_backup_gate_test.dart", actual[2].split())
            for name, content in locked.items():
                self.assertEqual((legacy / name).read_bytes(), content)

    def test_db_admission_warms_both_independent_project_caches_before_measurement(self):
        workflow = (sqlite.ROOT / ".github/workflows/db_read_admission.yml").read_text()
        for project in ["baseline", "revised"]:
            call = f"python3 revised/tool/ci/prepare_sqlite.py --project-root {project}"
            self.assertIn(call, workflow)
            self.assertLess(workflow.index(call), workflow.index("python3 revised/tool/ci/measure_db_read_admission.py"))


if __name__ == "__main__":
    unittest.main()
