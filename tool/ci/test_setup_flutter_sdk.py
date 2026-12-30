import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import textwrap
import unittest
from unittest import mock


SPEC = importlib.util.spec_from_file_location("setup_flutter_sdk", Path(__file__).with_name("setup_flutter_sdk.py"))
sdk = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(sdk)


class FlutterSdkTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name).resolve()
        self.origin = self.root / "origin"
        self.origin.mkdir()
        self.git("init", "--quiet")
        (self.origin / "bin/internal").mkdir(parents=True)
        (self.origin / "bin/internal/engine.version").write_text("4" * 40 + "\n", encoding="utf-8")
        (self.origin / "framework.txt").write_text("official\n", encoding="utf-8")
        self.commit()
        self.base = self.git("rev-parse", "HEAD")
        self.git("tag", "3.50.1")
        (self.origin / "framework.txt").write_text("selection fixes\n", encoding="utf-8")
        self.commit()
        self.revision = self.git("rev-parse", "HEAD")
        self.manifest = {
            "schemaVersion": 1, "status": "verified", "repository": sdk.REPOSITORY,
            "baseVersion": "3.50.1", "baseRevision": self.base,
            "revision": self.revision, "engineRevision": "4" * 40,
            "dartSdkVersion": "3.14.0",
        }
        self.environment = {
            **os.environ, "RUNNER_OS": "Linux", "RUNNER_ARCH": "X64",
            "RUNNER_TOOL_CACHE": str(self.root / "cache"), "RUNNER_TEMP": str(self.root / "temp"),
            "PUB_CACHE": str(self.root / "pub"),
        }
        patch = mock.patch.dict(os.environ, {
            "GIT_CONFIG_COUNT": "2",
            "GIT_CONFIG_KEY_0": f"url.{self.origin.as_uri()}.insteadOf",
            "GIT_CONFIG_VALUE_0": sdk.REPOSITORY,
            "GIT_CONFIG_KEY_1": f"url.{self.origin.as_uri()}.insteadOf",
            "GIT_CONFIG_VALUE_1": sdk.UPSTREAM_REPOSITORY,
        })
        patch.start()
        self.addCleanup(patch.stop)
        self.plan = sdk.plan_install(self.manifest, "true", "framework", self.environment)
        self.bootstrap_calls = []

    def git(self, *arguments):
        return subprocess.check_output(["git", "-C", str(self.origin), *arguments], text=True, encoding="utf-8", stderr=subprocess.PIPE).strip()

    def commit(self):
        self.git("add", ".")
        self.git("-c", "user.name=SDK test", "-c", "user.email=sdk-test@example.invalid", "commit", "--quiet", "-m", "fixture")

    def bootstrap(self, plan, environment):
        self.bootstrap_calls.append((plan, environment))
        return {
            "frameworkRevision": self.revision, "engineRevision": "4" * 40,
            "frameworkVersion": "3.50.2-0.0.pre.1",
            "dartSdkVersion": "3.14.0", "flutterRoot": plan["sdk_path"],
        }, f"Dart SDK version: 3.14.0 (stable) on {plan['os']}_{plan['arch']}"

    def install(self):
        return sdk.install(self.plan, self.environment, bootstrap=self.bootstrap)

    def validate(self, manifest=None, version="3.50.1"):
        file = self.root / "manifest.json"
        file.write_text(json.dumps(manifest or self.manifest), encoding="utf-8")
        return sdk.load_manifest(file, version)

    def test_seed_and_cache_replay_keep_the_exact_fork_revision(self):
        first = self.install()
        checkout = Path(self.plan["sdk_path"])
        self.assertEqual((checkout / "framework.txt").read_text(), "selection fixes\n")
        self.assertEqual(first["OTZARIA_FLUTTER_REVISION"], self.revision)
        self.assertEqual(first["OTZARIA_FLUTTER_VERSION"], "3.50.2-0.0.pre.1")
        second = self.install()
        self.assertEqual(first, second)
        self.assertEqual(len(self.bootstrap_calls), 2)
        self.assertTrue(all(env["CI"] == "true" for _, env in self.bootstrap_calls))
        self.assertEqual(first["PUB_CACHE"], self.environment["PUB_CACHE"])
        self.assertEqual(sdk.read_json(Path(self.plan["cache_path"]) / "installation.json")["state"], "ready")

    def test_tag_drift_blocks_cache_replay(self):
        self.install()
        self.git("tag", "-f", "3.50.1", self.revision)
        with self.assertRaisesRegex(ValueError, "tag moved"):
            self.install()
        self.assertEqual(len(self.bootstrap_calls), 1)

    def test_dirty_cached_sdk_is_preserved_and_rejected(self):
        self.install()
        changed = Path(self.plan["sdk_path"]) / "framework.txt"
        changed.write_text("user edits\n", encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "tracked modifications"):
            self.install()
        self.assertEqual(changed.read_text(), "user edits\n")

    def test_unowned_existing_directory_is_never_overwritten(self):
        checkout = Path(self.plan["sdk_path"])
        checkout.mkdir(parents=True)
        file = checkout / "user-file"
        file.write_text("keep")
        with self.assertRaisesRegex(ValueError, "ownership marker"):
            self.install()
        self.assertEqual(file.read_text(), "keep")

    def test_wrong_cached_head_is_not_reset(self):
        self.install()
        checkout = Path(self.plan["sdk_path"])
        sdk.git(checkout, "checkout", "--detach", self.base)
        with self.assertRaisesRegex(ValueError, "different HEAD"):
            self.install()
        self.assertEqual(sdk.git(checkout, "rev-parse", "HEAD").stdout.strip(), self.base)

    def test_wrong_engine_pin_stops_before_bootstrap(self):
        self.manifest["engineRevision"] = "5" * 40
        self.plan = sdk.plan_install(self.manifest, "true", "framework", self.environment)
        with self.assertRaisesRegex(ValueError, "engine.version"):
            self.install()
        self.assertFalse(self.bootstrap_calls)

    def test_wrong_native_dart_architecture_is_rejected(self):
        def wrong_arch(plan, environment):
            metadata, _ = self.bootstrap(plan, environment)
            return metadata, "Dart SDK version: 3.14.0 on linux_arm64"
        with self.assertRaisesRegex(ValueError, "Expected native Dart linux_x64"):
            sdk.install(self.plan, self.environment, bootstrap=wrong_arch)

    def test_direct_sdk_git_enables_long_paths_without_changing_config(self):
        self.git("config", "core.longpaths", "false")
        config = self.origin / ".git/config"
        original = config.read_bytes()
        self.assertEqual(sdk.git(self.origin, "config", "--get", "core.longpaths").stdout.strip(), "true")
        self.assertEqual(config.read_bytes(), original)

    def test_windows_arm64_bootstrap_forces_native_dart_even_with_emulated_python(self):
        environment = {**self.environment, "RUNNER_OS": "Windows", "RUNNER_ARCH": "ARM64", "PROCESSOR_ARCHITECTURE": "AMD64",
                       "GIT_CONFIG_COUNT": "2", "GIT_CONFIG_KEY_0": "core.longpaths", "GIT_CONFIG_VALUE_0": "false",
                       "GIT_CONFIG_KEY_1": "otzaria.fixture", "GIT_CONFIG_VALUE_1": "preserved"}
        native = mock.Mock(wraps=sdk.windows_native())
        native.load_contract.return_value = {"architectures": {"arm64": {"sdkArchive": {"sha256": "7" * 64}}}}
        native.prepare.side_effect = sdk.prepare_sources
        native.verify.return_value = {"customEngineSourceCommit": "8" * 40, "engineDllSha256": "9" * 64}
        with mock.patch.object(sdk, "windows_native", return_value=native):
            plan = sdk.plan_install(self.manifest, "true", "framework", environment)
            result = sdk.install(plan, environment, bootstrap=self.bootstrap)
        self.assertEqual(self.bootstrap_calls[-1][1]["FLUTTER_HOST_ARCH"], "arm64")
        native.prepare.assert_called_once_with(plan)
        native.verify.assert_called_once_with(Path(plan["sdk_path"]), "arm64", runtime=False)
        self.assertEqual(result["FLUTTER_HOST_ARCH"], "arm64")
        self.assertEqual(result["FLUTTER_WINDOWING"], "false")
        self.assertIn("7" * 64, plan["sdk_cache_key"])
        self.assertLess(len(Path(plan["sdk_path"]).parent.name), 60)
        output = self.root / "github-env"
        sdk.append_values(output, result)
        exported = dict(line.split("=", 1) for line in output.read_text().splitlines())
        for child_env in (self.bootstrap_calls[-1][1], {**environment, **exported}):
            for key, expected in (("core.longpaths", "true"), ("otzaria.fixture", "preserved"),
                                  ("safe.directory", plan["sdk_path"])):
                with self.subTest(stage="bootstrap" if child_env is self.bootstrap_calls[-1][1] else "export", key=key):
                    actual = subprocess.check_output(["git", "-C", plan["sdk_path"], "config", "--get", key],
                                                     env=child_env, text=True).strip()
                    self.assertEqual(actual, expected)
        self.assertEqual(environment["GIT_CONFIG_COUNT"], "2")

    def test_bootstrap_revision_mismatch_is_rejected(self):
        def wrong_revision(plan, environment):
            metadata, dart = self.bootstrap(plan, environment)
            metadata["frameworkRevision"] = self.base
            return metadata, dart
        with self.assertRaisesRegex(ValueError, "running Flutter SDK"):
            sdk.install(self.plan, self.environment, bootstrap=wrong_revision)

    def test_incomplete_and_unverified_pins_are_rejected(self):
        for field, value in (("status", "provisional"), ("revision", "main"), ("baseRevision", "ae9b586"),
                             ("engineRevision", ""), ("repository", "https://github.com/flutter/flutter.git")):
            with self.subTest(field=field):
                bad = {**self.manifest, field: value}
                with self.assertRaises(ValueError):
                    self.validate(bad)

    def test_requested_base_version_must_match(self):
        with self.assertRaisesRegex(ValueError, "flutter-version"):
            self.validate(version="3.47.9")

    def test_cache_keys_separate_source_architecture_os_and_purpose(self):
        variants = [self.plan]
        variants.append(sdk.plan_install(self.manifest, "true", "patched-engine", self.environment))
        variants.append(sdk.plan_install({**self.manifest, "revision": self.base}, "true", "framework", self.environment))
        variants.append(sdk.plan_install(self.manifest, "true", "framework", {**self.environment, "RUNNER_ARCH": "ARM64"}))
        variants.append(sdk.plan_install(self.manifest, "true", "framework", {**self.environment, "RUNNER_OS": "macOS"}))
        self.assertEqual(len({p["sdk_cache_key"] for p in variants}), len(variants))
        self.assertEqual(len({p["sdk_path"] for p in variants}), len(variants))

    def test_cache_disabled_uses_only_runner_temp(self):
        plan = sdk.plan_install(self.manifest, "false", "framework", self.environment)
        self.assertTrue(Path(plan["sdk_path"]).is_relative_to(Path(self.environment["RUNNER_TEMP"])))
        self.assertFalse(Path(plan["sdk_path"]).is_relative_to(Path(self.environment["RUNNER_TOOL_CACHE"])))

    def test_path_in_cache_suffix_is_rejected(self):
        for suffix in ("../framework", "framework/other", "framework\nmalformed"):
            with self.assertRaises(ValueError):
                sdk.plan_install(self.manifest, "true", suffix, self.environment)

    def test_helper_finds_manifest_from_revised_checkout_not_working_directory(self):
        checkout = self.root / "revised"
        helper = checkout / "tool/ci/setup_flutter_sdk.py"
        helper.parent.mkdir(parents=True)
        shutil.copy2(Path(sdk.__file__), helper)
        manifest = checkout / ".github/otzaria-sdk.json"
        manifest.parent.mkdir(parents=True)
        manifest.write_text(json.dumps(self.manifest), encoding="utf-8")
        outputs = self.root / "outputs.txt"
        environment = {**self.environment, "OTZARIA_REQUESTED_FLUTTER_VERSION": "3.50.1", "GITHUB_OUTPUT": str(outputs)}
        result = subprocess.run([sys.executable, str(helper), "plan"], cwd=self.root, env=environment,
                                text=True, encoding="utf-8", capture_output=True, check=True)
        self.assertEqual(json.loads(result.stdout)["sdk_cache_key"], self.plan["sdk_cache_key"])
        self.assertIn(self.revision, outputs.read_text())


class WorkflowContractTests(unittest.TestCase):
    def test_pull_requests_only_restore_and_cache_false_disables_all_cache_steps(self):
        action = (sdk.ROOT / ".github/actions/setup-flutter/action.yml").read_text(encoding="utf-8")
        for section in action.split("    - name: ")[1:]:
            if "uses: actions/cache@" in section:
                self.assertIn("inputs.cache == 'true' && github.event_name != 'pull_request'", section)
            if "uses: actions/cache/restore@" in section:
                self.assertIn("inputs.cache == 'true' && github.event_name == 'pull_request'", section)
        self.assertNotIn("subosito/flutter-action", action)
        self.assertIn("${{ github.action_path }}/../../../tool/ci/setup_flutter_sdk.py", action)
        self.assertLess(action.index("Install Linux setup"), action.index("Resolve the pinned SDK"))

    def test_only_pull_requests_read_maven_central_through_its_mirror(self):
        action = (sdk.ROOT / ".github/actions/setup-flutter/action.yml").read_text(encoding="utf-8")
        step = next(part for part in action.split("    - name: ") if "MAVEN_MIRROR:" in part)
        self.assertIn("if: runner.os == 'Linux' && github.event_name == 'pull_request'\n", step)
        mirror = sdk.ROOT / re.search(r"action_path }}/../../../(\S+)", step)[1]
        self.assertIn("https://maven-central.storage-download.googleapis.com/maven2/", mirror.read_text(encoding="utf-8"))
        script = textwrap.dedent(step.split("      run: |\n", 1)[1].split("\n\n", 1)[0])
        with tempfile.TemporaryDirectory() as home:
            environment = {**os.environ, "HOME": home, "MAVEN_MIRROR": str(mirror)}
            environment.pop("GRADLE_USER_HOME", None)
            subprocess.run(["bash", "-e", "-c", script], env=environment, check=True)
            installed = Path(home, ".gradle/init.d", mirror.name)
            self.assertEqual(installed.read_bytes(), mirror.read_bytes())


if __name__ == "__main__":
    unittest.main()
