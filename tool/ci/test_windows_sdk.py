import copy
import hashlib
import importlib.util
import os
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile
import unittest
from unittest import mock
import zipfile


SPEC = importlib.util.spec_from_file_location("windows_sdk", Path(__file__).with_name("windows_sdk.py"))
sdk = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(sdk)


class PermanentWindowsSdkTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.contract = sdk.load_contract()
        self.pin = sdk.read_json(sdk.ROOT / ".github/otzaria-sdk.json")

    def archive(self, entries):
        archive = self.root / "fixture.zip"
        with zipfile.ZipFile(archive, "w") as package:
            for name, content in entries:
                package.writestr(name, content)
        return archive

    def test_reviewed_contract_selects_the_exact_archive_and_native_modes(self):
        self.assertEqual(self.contract["architectures"]["x64"]["sdkArchive"]["sha256"],
                         "b5b502406ff598b09f82738f6bf6170e393412f6799cedf8d05c868132b674fb")
        self.assertEqual(self.contract["architectures"]["arm64"]["sdkArchive"]["sha256"],
                         "67c4bd04fbd7cbd8212c5369154218d515f0946297bc00120842671f53ed0c91")
        self.assertEqual(self.contract["nativeModeScope"], sdk.MODES)
        self.assertFalse(self.contract["historicalReleaseApproval"])

    def test_contract_rejects_identity_modes_and_incomplete_artifacts(self):
        mutations = [
            lambda c: c.update(sourceCommit="0" * 40),
            lambda c: c.update(engineRevision="0" * 40),
            lambda c: c.update(sdkReleaseUrl="https://github.com/palmoni5/flutter/releases/latest/download"),
            lambda c: c["nativeModeScope"].update(windowsDebug="custom"),
            lambda c: c["architectures"]["arm64"]["engineArchive"].update(sha256="0" * 64),
            lambda c: c["architectures"]["x64"]["sdkArchive"].update(name="other.zip"),
            lambda c: c["architectures"]["x64"]["engineBinarySha256"].pop("flutter_windows.dll.lib"),
            lambda c: c["architectures"]["arm64"].pop("candidateGateSha256"),
        ]
        for mutate in mutations:
            bad = copy.deepcopy(self.contract)
            mutate(bad)
            with self.subTest(contract=bad), mock.patch.object(sdk, "read_json", return_value=bad):
                with self.assertRaises(ValueError):
                    sdk.load_contract(self.pin)

    def test_archive_bytes_are_verified_before_use(self):
        archive = self.root / "download.zip"
        content = b"verified fixture bytes"
        correct = {"bytes": len(content), "sha256": hashlib.sha256(content).hexdigest()}
        def download(*args, **kwargs):
            archive.write_bytes(content)
        with mock.patch.object(sdk.subprocess, "run", side_effect=download):
            sdk.download_archive("https://example.invalid/sdk.zip", archive, correct)
            for spec in ({**correct, "bytes": len(content) + 1}, {**correct, "sha256": "0" * 64}):
                with self.subTest(spec=spec), self.assertRaisesRegex(ValueError, "size or SHA256"):
                    sdk.download_archive("https://example.invalid/sdk.zip", archive, spec)

    def test_extraction_preserves_tracked_dot_directories_and_git_config(self):
        archive = self.archive([
            ("flutter/.git/config", b"[core]\n\tsymlinks = false\n"),
            ("flutter/packages/fixture/.dart_tool/package_config.json", b'{"configVersion":2}\n'),
            ("flutter/bin/cache/otzaria-native-candidate/x64/stock/flutter_windows.dll", b"stock"),
        ])
        target = self.root / "extracted"
        sdk.extract_sdk(archive, target)
        self.assertEqual((target / "flutter/.git/config").read_bytes(), b"[core]\n\tsymlinks = false\n")
        self.assertEqual((target / "flutter/packages/fixture/.dart_tool/package_config.json").read_bytes(), b'{"configVersion":2}\n')
        self.assertEqual((target / "flutter/bin/cache/otzaria-native-candidate/x64/stock/flutter_windows.dll").read_bytes(), b"stock")

    def test_git_context_enables_long_paths_and_restores_environment_without_changing_config(self):
        checkout = self.root / "flutter"
        subprocess.run(["git", "init", "--quiet", str(checkout)], check=True)
        config = checkout / ".git/config"
        original = config.read_bytes()
        inherited = {"GIT_CONFIG_COUNT": "2", "GIT_CONFIG_KEY_0": "core.longpaths", "GIT_CONFIG_VALUE_0": "false",
                     "GIT_CONFIG_KEY_1": "otzaria.fixture", "GIT_CONFIG_VALUE_1": "preserved"}
        with mock.patch.dict(os.environ, inherited):
            before = dict(os.environ)
            with self.assertRaisesRegex(RuntimeError, "verification failed"):
                with sdk.sdk_git_environment(checkout):
                    def value(key):
                        return subprocess.check_output(["git", "-C", str(checkout), "config", "--get", key], text=True).strip()
                    self.assertEqual(value("core.longpaths"), "true")
                    self.assertEqual(value("otzaria.fixture"), "preserved")
                    self.assertEqual(value("safe.directory"), str(checkout))
                    raise RuntimeError("verification failed")
            self.assertEqual(dict(os.environ), before)
        self.assertEqual(config.read_bytes(), original)

    def test_unsafe_zip_paths_and_link_entries_fail_before_any_extraction(self):
        link = zipfile.ZipInfo("flutter/link")
        link.create_system = 3
        link.external_attr = (stat.S_IFLNK | 0o777) << 16
        invalid = ["flutter/../escape", "/flutter/absolute", "flutter/CON.txt", "flutter/a:b", "flutter/file.",
                   "flutter/back\\slash", "outside/file", link]
        for bad in invalid:
            with self.subTest(path=str(bad)):
                archive = self.archive([("flutter/valid", b"first"), (bad, b"bad")])
                target = self.root / "unsafe-extraction"
                with self.assertRaises(ValueError):
                    sdk.extract_sdk(archive, target)
                self.assertFalse(target.exists())
        archive = self.archive([("flutter/Case", b"one"), ("flutter/case", b"two")])
        with self.assertRaisesRegex(ValueError, "Duplicate"):
            sdk.extract_sdk(archive, self.root / "duplicate")
        self.assertFalse((self.root / "duplicate").exists())

    def test_missing_or_wrong_ownership_never_overwrites_a_cache(self):
        directory = self.root / "cache"
        checkout = directory / "flutter"
        checkout.mkdir(parents=True)
        user_file = checkout / "user-file"
        user_file.write_bytes(b"keep")
        plan = {"manifest": self.pin, "arch": "x64", "cache_suffix": "test",
                "cache_path": str(directory), "sdk_path": str(checkout)}
        for marker in (None, {"identity": {}, "state": "ready"}):
            if marker is not None:
                sdk.write_json(directory / "installation.json", marker)
            with self.subTest(marker=marker), mock.patch.object(sdk, "download_archive") as download:
                with self.assertRaisesRegex(ValueError, "ownership marker"):
                    sdk.prepare(plan)
                download.assert_not_called()
                self.assertEqual(user_file.read_bytes(), b"keep")

    def test_first_install_and_replay_keep_stock_bytes_and_reject_damage_without_repair(self):
        archive = self.archive([
            ("flutter/.git/config", b"original config"), ("flutter/stock.dll", b"official"),
            ("flutter/custom.dll", b"reviewed custom"),
        ])
        contract = copy.deepcopy(self.contract)
        contract["architectures"]["x64"]["sdkArchive"].update(bytes=archive.stat().st_size, sha256=sdk.digest(archive))
        directory = self.root / "cache"
        checkout = directory / "flutter"
        plan = {"manifest": self.pin, "arch": "x64", "cache_suffix": "test",
                "cache_path": str(directory), "sdk_path": str(checkout)}
        def download(url, destination, spec):
            shutil.copyfile(archive, destination)
        def verify(path, arch, **kwargs):
            if (path / "custom.dll").read_bytes() != b"reviewed custom":
                raise ValueError("changed custom DLL")
            self.assertEqual((path / "stock.dll").read_bytes(), b"official")
            self.assertEqual((path / ".git/config").read_bytes(), b"original config")
        with mock.patch.object(sdk, "load_contract", return_value=contract), \
             mock.patch.object(sdk, "download_archive", side_effect=download) as downloads, \
             mock.patch.object(sdk, "verify", side_effect=verify):
            marker, record = sdk.prepare(plan)
            record["state"] = "ready"
            sdk.write_json(marker, record)
            self.assertEqual(sdk.prepare(plan)[1], record)
            self.assertEqual(downloads.call_count, 1)
            (checkout / "custom.dll").write_bytes(b"changed")
            with self.assertRaisesRegex(ValueError, "changed custom DLL"):
                sdk.prepare(plan)
            self.assertEqual(downloads.call_count, 1)
            self.assertEqual((checkout / "custom.dll").read_bytes(), b"changed")
            self.assertEqual((checkout / "stock.dll").read_bytes(), b"official")

    def test_changed_raw_manifest_stops_before_overlay_or_runtime_execution(self):
        checkout = self.root / "flutter"
        manifest = checkout / "bin/cache/otzaria-native-candidate/x64/manifest.json"
        manifest.parent.mkdir(parents=True)
        manifest.write_text("{}\n", encoding="utf-8")
        with mock.patch.object(sdk.overlay, "verify_overlay") as verify, mock.patch.object(sdk, "run_sdk") as run:
            with self.assertRaisesRegex(ValueError, "embedded evidence changed"):
                sdk.verify(checkout, "x64")
            verify.assert_not_called()
            run.assert_not_called()


if __name__ == "__main__":
    unittest.main()
