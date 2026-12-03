import contextlib
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import tarfile
import tempfile
import unittest
from unittest.mock import patch
import zipfile

from tool.ci import prepare_native_build_dependencies as native


class NativeDependencyCacheTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="native cache test ")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name).resolve()
        self.printing = self.root / "printing package"
        self.webview = self.root / "webview package"
        for platform in ("linux", "windows"):
            directory = self.printing / platform
            directory.mkdir(parents=True)
            (directory / "CMakeLists.txt").write_text(
                'set(PDFIUM_VERSION "5200" CACHE STRING "Version")\n'
            )
            (self.root / platform).mkdir()
            (self.root / platform / "CMakeLists.txt").write_text(
                'set(PDFIUM_VERSION "7811" CACHE STRING "Version" FORCE)\n'
                if platform == "windows" else "# Project configuration\n"
            )
        (self.webview / "linux").mkdir(parents=True)
        (self.webview / "linux/CMakeLists.txt").write_text(
            'set(NLOHMANN_JSON_VERSION "3.11.3")\n'
        )
        config = self.root / ".dart_tool/package_config.json"
        config.parent.mkdir()
        config.write_text(json.dumps({"packages": [
            {"name": "printing", "rootUri": self.printing.as_uri()},
            {"name": "flutter_inappwebview_linux", "rootUri": self.webview.as_uri()},
        ]}))

    def archive(self, files=None, entries=None, subdirectory=""):
        stream = io.BytesIO()
        with tarfile.open(fileobj=stream, mode="w:gz") as archive:
            for name, content in (files or {"include/fpdfview.h": b"header"}).items():
                member = tarfile.TarInfo(name)
                member.size = len(content)
                archive.addfile(member, io.BytesIO(content))
            for member in entries or []:
                archive.addfile(member)
        data = stream.getvalue()
        asset = native.Asset(
            "https://example.invalid/dependency.tgz",
            hashlib.sha256(data).hexdigest(), subdirectory,
            ("include/fpdfview.h",),
        )
        return data, asset

    def download(self, data):
        def run(command, **kwargs):
            self.assertEqual(command[1], (native.ROOT / "tool/release/download_release_asset.sh").as_posix())
            self.assertEqual(kwargs["cwd"], self.root)
            self.assertTrue(kwargs["check"])
            Path(command[-1]).write_bytes(data)
        return run

    def prepare(self, asset, data):
        with patch.object(native.subprocess, "run", self.download(data)), \
             contextlib.redirect_stdout(io.StringIO()):
            return native.prepare_asset(self.root, asset)

    def test_platform_versions_and_architectures_stay_separate(self):
        for platform in ("linux", "windows"):
            for architecture in ("x64", "arm64"):
                with self.subTest(platform=platform, architecture=architecture):
                    assets = native.assets_for(self.root, platform, architecture)
                    version = "5200" if platform == "linux" else "7811"
                    system = "linux" if platform == "linux" else "win"
                    self.assertIn(f"/chromium/{version}/pdfium-{system}-{architecture}.tgz",
                                  assets["PRINTING_PDFIUM_DIR"].url)
                    self.assertEqual("FETCHCONTENT_SOURCE_DIR_NLOHMANN_JSON" in assets, platform == "linux")

    def test_changed_printing_version_fails_before_download(self):
        (self.root / "windows/CMakeLists.txt").write_text('set(PDFIUM_VERSION "9999")')
        with patch.object(native.subprocess, "run") as download:
            with self.assertRaisesRegex(ValueError, "verified pin"):
                native.main(["--project-root", str(self.root), "--platform", "windows", "--arch", "x64"])
            download.assert_not_called()
        self.assertFalse((self.root / "build").exists())

    def test_changed_json_version_fails_before_download(self):
        (self.webview / "linux/CMakeLists.txt").write_text('set(NLOHMANN_JSON_VERSION "4.0.0")')
        with patch.object(native.subprocess, "run") as download:
            with self.assertRaisesRegex(ValueError, "nlohmann/json version"):
                native.main(["--project-root", str(self.root), "--platform", "linux", "--arch", "x64"])
            download.assert_not_called()

    def test_windows_build_can_use_the_locked_sentry_release_archive(self):
        sentry = self.root / "sentry package"
        metadata = sentry / "sentry-native/CMakeCache.txt"
        metadata.parent.mkdir(parents=True)
        config = self.root / ".dart_tool/package_config.json"
        packages = json.loads(config.read_text())["packages"]
        packages.append({"name": "sentry_flutter", "rootUri": sentry.as_uri()})
        config.write_text(json.dumps({"packages": packages}))
        release = self.root / "sentry-native.zip"
        with zipfile.ZipFile(release, "w") as archive:
            archive.writestr("CMakeLists.txt", "add_library(sentry INTERFACE)")
            archive.writestr("include/sentry.h", "verified header")
        data = release.read_bytes()
        digest = hashlib.sha256(data).hexdigest()
        metadata.write_text(
            "repo=https://github.com/getsentry/sentry-native\n"
            f"version=0.17.6\nsha256={digest}\n"
        )
        self.assertNotIn("FETCHCONTENT_SOURCE_DIR_SN", native.assets_for(self.root, "windows", "x64"))
        asset = native.sentry_asset(self.root)
        self.assertEqual(asset.url, "https://github.com/getsentry/sentry-native/releases/download/0.17.6/sentry-native.zip")
        self.assertEqual(asset.sha256, digest)
        with self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
            self.prepare(asset, data + b"altered")
        with patch.object(native, "assets_for", return_value={}), \
             patch.object(native.subprocess, "run", self.download(data)), \
             contextlib.redirect_stdout(io.StringIO()):
            native.main(["--project-root", str(self.root), "--platform", "windows", "--arch", "x64", "--with-sentry"])
        cache = self.root / "build/windows/x64/CMakeCache.txt"
        source = Path(cache.read_text().strip().removeprefix("FETCHCONTENT_SOURCE_DIR_SN:PATH="))
        self.assertEqual((source / "include/sentry.h").read_text(), "verified header")

    def test_zip_with_unsafe_entry_is_rejected(self):
        stream = io.BytesIO()
        with zipfile.ZipFile(stream, "w") as archive:
            archive.writestr("../outside", "unexpected")
        data = stream.getvalue()
        asset = native.Asset("https://example.invalid/dependency.zip", hashlib.sha256(data).hexdigest(), "", ())
        with self.assertRaisesRegex(ValueError, "Unsafe archive entry"):
            self.prepare(asset, data)

    def test_relative_package_uri_is_resolved_against_config(self):
        config = self.root / ".dart_tool/package_config.json"
        config.write_text(json.dumps({"packages": [
            {"name": "printing", "rootUri": "../printing%20package"},
        ]}))
        self.assertEqual(native.package_root(self.root, "printing"), self.printing)

    def test_network_package_uri_is_rejected(self):
        config = self.root / ".dart_tool/package_config.json"
        config.write_text(json.dumps({"packages": [
            {"name": "printing", "rootUri": "https://example.invalid/package"},
        ]}))
        with self.assertRaisesRegex(ValueError, "Unsupported package URI"):
            native.package_root(self.root, "printing")

    def test_verified_archive_is_reused_but_altered_source_is_not(self):
        data, asset = self.archive()
        first = self.prepare(asset, data)
        (first / "include/fpdfview.h").write_bytes(b"altered")
        with patch.object(native.subprocess, "run") as download, \
             contextlib.redirect_stdout(io.StringIO()):
            second = native.prepare_asset(self.root, asset)
            download.assert_not_called()
        self.assertNotEqual(first, second)
        self.assertEqual((second / "include/fpdfview.h").read_bytes(), b"header")

    @unittest.skipUnless(os.name == "posix", "POSIX directory permissions")
    def test_verified_source_is_traversable_by_the_host_runner(self):
        data, asset = self.archive()
        source = self.prepare(asset, data)
        self.assertEqual(stat.S_IMODE(source.stat().st_mode), 0o755)

    def test_corrupt_archive_is_replaced_only_after_verification(self):
        data, asset = self.archive()
        cache = self.root / ".dart_tool/native_build_dependencies"
        cache.mkdir()
        archive = cache / f"{asset.sha256[:12]}-dependency.tgz"
        archive.write_bytes(b"corrupt")
        self.prepare(asset, data)
        self.assertEqual(archive.read_bytes(), data)

    def test_hash_mismatch_never_writes_cmake_cache(self):
        data, asset = self.archive()
        with patch.object(native, "assets_for", return_value={"PRINTING_PDFIUM_DIR": asset}), \
             patch.object(native.subprocess, "run", self.download(b"wrong bytes")):
            with self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
                native.main(["--project-root", str(self.root), "--platform", "windows", "--arch", "x64"])
        cache = self.root / ".dart_tool/native_build_dependencies"
        self.assertEqual(list(cache.iterdir()), [])
        self.assertFalse((self.root / "build").exists())

    def test_download_failure_preserves_its_error_and_cleans_partial(self):
        _, asset = self.archive()
        error = subprocess.CalledProcessError(22, ["curl"])
        with patch.object(native.subprocess, "run", side_effect=error):
            with self.assertRaises(subprocess.CalledProcessError) as caught:
                native.prepare_asset(self.root, asset)
        self.assertIs(caught.exception, error)
        self.assertEqual(list((self.root / ".dart_tool/native_build_dependencies").iterdir()), [])

    def test_explicit_bash_path_with_spaces_is_one_argument(self):
        data, asset = self.archive()
        shell = r"C:\Program Files\Git\bin\bash.exe"
        def run(command, **kwargs):
            self.assertEqual(command[0], shell)
            self.download(data)(command, **kwargs)
        with patch.dict(native.os.environ, {"OTZARIA_ASSET_BASH": shell}), \
             patch.object(native.subprocess, "run", run), \
             contextlib.redirect_stdout(io.StringIO()):
            native.prepare_asset(self.root, asset)

    def test_archive_traversal_links_and_special_files_are_rejected(self):
        for name, kind in [
            ("../outside", tarfile.REGTYPE),
            ("/absolute", tarfile.REGTYPE),
            ("C:/absolute", tarfile.REGTYPE),
            (r"..\outside", tarfile.REGTYPE),
            ("link", tarfile.SYMTYPE),
            ("hardlink", tarfile.LNKTYPE),
            ("device", tarfile.CHRTYPE),
        ]:
            with self.subTest(name=name, kind=kind):
                entry = tarfile.TarInfo(name)
                entry.type = kind
                entry.linkname = "../outside"
                data, asset = self.archive(entries=[entry])
                with self.assertRaisesRegex(ValueError, "Unsafe archive entry"):
                    self.prepare(asset, data)
        self.assertFalse((self.root / ".dart_tool/outside").exists())
        self.assertFalse(any((self.root / ".dart_tool/native_build_dependencies").glob("*-source-*")))

    def test_missing_required_file_is_rejected(self):
        data, asset = self.archive({"unrelated.txt": b"data"})
        with self.assertRaisesRegex(ValueError, "Incomplete archive"):
            self.prepare(asset, data)

    def test_cmake_cache_preserves_other_options_and_replaces_only_owned_keys(self):
        build = self.root / "build/windows/x64"
        build.mkdir(parents=True)
        cache = build / "CMakeCache.txt"
        cache.write_text("// user setting\nKEEP:STRING=hello\nPRINTING_PDFIUM_DIR:PATH=old\n")
        native.write_cmake_cache(build, {"PRINTING_PDFIUM_DIR": self.printing})
        result = cache.read_text()
        self.assertIn("// user setting\nKEEP:STRING=hello\n", result)
        self.assertEqual(result.count("PRINTING_PDFIUM_DIR:"), 1)
        self.assertIn(self.printing.as_posix(), result)

    def test_line_and_cmake_list_injection_preserves_cache(self):
        build = self.root / "build"
        build.mkdir()
        cache = build / "CMakeCache.txt"
        cache.write_text("KEEP:BOOL=ON\n")
        for suffix in ("bad\nOTHER:BOOL=ON", "bad;second"):
            with self.assertRaisesRegex(ValueError, "separator"):
                native.write_cmake_cache(build, {"PRINTING_PDFIUM_DIR": self.root / suffix})
            self.assertEqual(cache.read_text(), "KEEP:BOOL=ON\n")

    def test_cache_replacement_preserves_help_and_entry_position(self):
        build = self.root / "build"
        build.mkdir()
        cache = build / "CMakeCache.txt"
        original = ("// Existing dependency path\n// and its second help line\n"
                    "PRINTING_PDFIUM_DIR:PATH=old\n\n"
                    "// Unrelated setting\nKEEP:STRING=hello\n")
        cache.write_text(original)
        native.write_cmake_cache(build, {"PRINTING_PDFIUM_DIR": self.printing})
        self.assertEqual(cache.read_text(), original.replace(
            "PRINTING_PDFIUM_DIR:PATH=old", f"PRINTING_PDFIUM_DIR:PATH={self.printing.as_posix()}"))

    def test_cache_duplicate_entries_remove_their_help_without_orphaning_it(self):
        build = self.root / "build"
        build.mkdir()
        cache = build / "CMakeCache.txt"
        cache.write_text("// First help\nPRINTING_PDFIUM_DIR:PATH=first\n\n"
                         "// Duplicate help\n// second line\nPRINTING_PDFIUM_DIR:PATH=second\n\n"
                         "// Unrelated help\nKEEP:BOOL=ON\n")
        native.write_cmake_cache(build, {"PRINTING_PDFIUM_DIR": self.printing})
        result = cache.read_text()
        self.assertTrue(result.startswith(f"// First help\nPRINTING_PDFIUM_DIR:PATH={self.printing.as_posix()}\n"))
        self.assertEqual(result.count("PRINTING_PDFIUM_DIR:"), 1)
        self.assertNotIn("// Duplicate help", result)
        self.assertNotIn("// second line", result)
        self.assertIn("// Unrelated help\nKEEP:BOOL=ON\n", result)

    @unittest.skipUnless(shutil.which("cmake"), "CMake is required for the real configuration control")
    def test_real_cmake_consumes_prepared_sources_twice_without_network(self):
        source = self.root / "cmake project"
        source.mkdir()
        json_source = self.root / "json source"
        json_source.mkdir()
        (json_source / "CMakeLists.txt").write_text("add_library(nlohmann_json INTERFACE)\n")
        (self.printing / "include").mkdir()
        (self.printing / "include/fpdfview.h").write_text("verified fixture")
        (source / "CMakeLists.txt").write_text("""
cmake_minimum_required(VERSION 3.14)
project(native_cache_control NONE)
set(PRINTING_PDFIUM_DIR "" CACHE PATH "Existing printing source")
if(NOT EXISTS "${PRINTING_PDFIUM_DIR}/include/fpdfview.h")
  message(FATAL_ERROR "Printing source was not provided")
endif()
include(FetchContent)
FetchContent_Declare(nlohmann_json URL http://127.0.0.1:9/must-not-download.tar.gz)
FetchContent_Declare(sn GIT_REPOSITORY http://127.0.0.1:9/must-not-clone.git GIT_TAG 0.17.6)
FetchContent_MakeAvailable(nlohmann_json sn)
if(NOT TARGET nlohmann_json OR NOT TARGET sentry)
  message(FATAL_ERROR "The supplied sources were not configured")
endif()
""")
        build = self.root / "cmake build"
        sentry_source = self.root / "sentry source"
        sentry_source.mkdir()
        (sentry_source / "CMakeLists.txt").write_text("add_library(sentry INTERFACE)\n")
        for _ in range(2):
            native.write_cmake_cache(build, {
                "PRINTING_PDFIUM_DIR": self.printing,
                "FETCHCONTENT_SOURCE_DIR_NLOHMANN_JSON": json_source,
                "FETCHCONTENT_SOURCE_DIR_SN": sentry_source,
            })
            result = subprocess.run(["cmake", "-S", str(source), "-B", str(build)],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
