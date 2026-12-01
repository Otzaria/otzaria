import contextlib
import hashlib
import io
from pathlib import Path
import tempfile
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
            with self.subTest(architecture=architecture), \
                 patch.object(sqlite.platform, "system", return_value="Darwin"), \
                 patch.object(sqlite.platform, "machine", return_value="x86_64"), \
                 patch.dict(sqlite.os.environ, {"RUNNER_ARCH": runner_arch}), \
                 patch.object(sqlite, "package_metadata", return_value=("sqlite3-3.9.2", {})), \
                 patch.object(sqlite, "prepare", return_value=self.root) as prepare, \
                 contextlib.redirect_stdout(io.StringIO()):
                sqlite.main(["--ios-simulator"])
                self.assertEqual([call.args[-2:] for call in prepare.call_args_list],
                                 [("macos", architecture), ("ios_sim", architecture)])

    def test_cli_default_still_warms_only_the_host(self):
        for system in ("linux", "windows", "macos"):
            with self.subTest(system=system), \
                 patch.object(sqlite, "host_target", return_value=(system, "x64")), \
                 patch.dict(sqlite.os.environ, {"PUB_CACHE": str(self.root)}), \
                 patch.object(sqlite, "package_metadata", return_value=("sqlite3-3.9.2", {})), \
                 patch.object(sqlite, "prepare", return_value=self.root) as prepare, \
                 contextlib.redirect_stdout(io.StringIO()):
                sqlite.main([])
                prepare.assert_called_once_with(sqlite.ROOT, "sqlite3-3.9.2", {}, system, "x64")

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
            self.assertEqual(kwargs["cwd"], self.root)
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

    def metadata_fixture(self):
        pub_cache = self.root / "pub-cache"
        package = pub_cache / "hosted/pub.dev/sqlite3-3.9.2"
        metadata = package / "lib/src/hook/asset_hashes.dart"
        metadata.parent.mkdir(parents=True)
        metadata.write_text(
            "const String? releaseTag = 'sqlite3-3.9.2';\n"
            f"const hashes = {{'libsqlite3.x64.linux.so': '{self.digest}'}};\n"
        )
        digest = pub_cache / "hosted-hashes/pub.dev/sqlite3-3.9.2.sha256"
        digest.parent.mkdir(parents=True)
        digest.write_text("a" * 64)
        (self.root / "pubspec.lock").write_text(
            'packages:\n  sqlite3:\n    dependency: "direct main"\n    description:\n'
            '      name: sqlite3\n      sha256: "' + "a" * 64 + '"\n'
            '      url: "https://pub.dev"\n    source: hosted\n    version: "3.9.2"\n'
            '  other:\n    version: "1.0.0"\n'
        )
        return pub_cache, metadata, digest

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


if __name__ == "__main__":
    unittest.main()
