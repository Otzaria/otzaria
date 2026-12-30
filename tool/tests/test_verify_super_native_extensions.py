"""The provenance gate replaces formatting/analysis only for unchanged upstream."""

import importlib.util
from pathlib import Path
import unittest


spec = importlib.util.spec_from_file_location(
    "verify_vendor", Path(__file__).resolve().parents[1] / "verify_super_native_extensions.py"
)
verifier = importlib.util.module_from_spec(spec)
spec.loader.exec_module(verifier)


class ProvenanceTest(unittest.TestCase):
    def setUp(self):
        self.upstream = {
            "lib/src/native/drag.dart": ("100644", b"upstream native drag"),
            "lib/reader.dart": ("100644", b"upstream Dart"),
            "rust/src/linux/reader.rs": ("100644", b"upstream Linux"),
            "hook/build.dart": ("100644", b"upstream build"),
            "rust/src/win32/reader.rs": ("100644", b"upstream Windows"),
            "rust/src/win32/drag.rs": ("100644", b"upstream Windows drag"),
            "rust/src/win32/data_object.rs": ("100644", b"upstream Windows data object"),
            "rust/rust-toolchain.toml": ("100644", verifier.UPSTREAM_TOOLCHAIN + b'targets = ["x86_64-unknown-linux-gnu"]\n'),
            "LICENSE": ("100644", b"license"),
        }
        self.local = dict(self.upstream)
        self.local[verifier.TOOLCHAIN] = (
            "100644",
            self.upstream[verifier.TOOLCHAIN][1].replace(
                verifier.UPSTREAM_TOOLCHAIN, verifier.PATCHED_TOOLCHAIN
            ),
        )
        for name in verifier.ADDED:
            self.local[name] = ("100644", b"local addition")

    def test_windows_reader_change_is_allowed(self):
        self.local["rust/src/win32/reader.rs"] = ("100644", b"patched Windows")
        verifier.verify_sources(self.upstream, self.local)

    def test_native_drag_cancellation_change_is_allowed(self):
        self.local["lib/src/native/drag.dart"] = ("100644", b"patched native drag")
        verifier.verify_sources(self.upstream, self.local)

    def test_windows_drag_change_is_allowed(self):
        self.local["rust/src/win32/drag.rs"] = ("100644", b"patched Windows drag")
        verifier.verify_sources(self.upstream, self.local)

    def test_windows_data_object_change_is_allowed(self):
        self.local["rust/src/win32/data_object.rs"] = ("100644", b"patched data object")
        verifier.verify_sources(self.upstream, self.local)

    def test_native_build_hook_change_fails(self):
        self.local["hook/build.dart"] = ("100644", b"patched hook")
        with self.assertRaises(ValueError):
            verifier.verify_sources(self.upstream, self.local)

    def test_only_the_reviewed_rust_toolchain_version_is_allowed(self):
        for content in (
            self.upstream[verifier.TOOLCHAIN][1],
            self.local[verifier.TOOLCHAIN][1].replace(b"1.99.0", b"stable"),
            verifier.PATCHED_TOOLCHAIN + b'targets = []\n',
        ):
            with self.subTest(content=content):
                changed = dict(self.local)
                changed[verifier.TOOLCHAIN] = ("100644", content)
                with self.assertRaises(ValueError):
                    verifier.verify_sources(self.upstream, changed)

    def test_dart_other_platform_build_and_license_changes_fail(self):
        for name in ("lib/reader.dart", "rust/src/linux/reader.rs", "rust/rust-toolchain.toml", "LICENSE"):
            with self.subTest(name=name):
                changed = dict(self.local)
                changed[name] = (changed[name][0], b"changed")
                with self.assertRaises(ValueError):
                    verifier.verify_sources(self.upstream, changed)

    def test_removing_source_or_license_fails(self):
        for name in self.upstream:
            with self.subTest(name=name):
                changed = dict(self.local)
                del changed[name]
                with self.assertRaises(ValueError):
                    verifier.verify_sources(self.upstream, changed)

    def test_file_mode_change_fails(self):
        self.local["hook/build.dart"] = ("100755", b"upstream build")
        with self.assertRaises(ValueError):
            verifier.verify_sources(self.upstream, self.local)

    def test_added_unreviewed_file_fails(self):
        self.local["lib/override.dart"] = ("100644", b"new")
        with self.assertRaises(ValueError):
            verifier.verify_sources(self.upstream, self.local)

    def test_missing_regression_tests_fail(self):
        del self.local["rust/src/win32/bitmap_reader_tests.rs"]
        with self.assertRaises(ValueError):
            verifier.verify_sources(self.upstream, self.local)

    def test_archive_hash_mismatch_fails_before_tar_parsing(self):
        with self.assertRaisesRegex(ValueError, "SHA-256"):
            verifier.archive_sources(b"wrong archive")


if __name__ == "__main__":
    unittest.main()
