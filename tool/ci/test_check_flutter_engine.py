import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).with_name("check_flutter_engine.cmake")
ROOT = Path(__file__).resolve().parents[2]
MANIFEST = ROOT / ".github/otzaria-engine/releases.json"
CMAKE = shutil.which("cmake")


@unittest.skipUnless(CMAKE, "cmake is not installed")
class CheckFlutterEngineTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.dll = self.root / "flutter_windows.dll"
        self.dll.write_bytes(b"engine")
        self.manifest = self.root / "releases.json"
        self.write_manifest(hashlib.sha256(b"engine").hexdigest())

    def write_manifest(self, digest):
        self.manifest.write_text(json.dumps({"architectures": {
            "x64": {"engineBinarySha256": {"flutter_windows.dll": digest}}}}))

    def run_check(self, config="Release", arch="x64", manifest=None):
        result = subprocess.run(
            [CMAKE, f"-DOTZARIA_ENGINE_DLL={self.dll}",
             f"-DOTZARIA_ENGINE_MANIFEST={manifest or self.manifest}",
             f"-DOTZARIA_ENGINE_ARCH={arch}", f"-DOTZARIA_ENGINE_CONFIG={config}",
             "-P", str(SCRIPT)],
            capture_output=True, text=True, check=True)
        return result.stdout + result.stderr

    def test_pinned_engine_passes_quietly(self):
        output = self.run_check()
        self.assertIn("patched Flutter engine", output)
        self.assertNotIn("warning", output)

    def test_stock_engine_warns_in_a_line_flutter_surfaces(self):
        self.write_manifest("0" * 64)
        output = self.run_check()
        line = next(l for l in output.splitlines() if "OTZENGINE" in l)
        # flutter_tools/lib/src/windows/build_windows.dart shows lines matching this.
        self.assertRegex(line, r":\s*warning.*?:")
        self.assertIn(hashlib.sha256(b"engine").hexdigest(), line)
        self.assertIn("0" * 64, line)

    def test_install_checks_the_bundled_dll(self):
        windows = self.root / "windows source"
        windows.mkdir()
        tool_dir = self.root / "tool/ci"
        tool_dir.mkdir(parents=True)
        shutil.copyfile(SCRIPT, tool_dir / SCRIPT.name)
        manifest = self.root / MANIFEST.relative_to(ROOT)
        manifest.parent.mkdir(parents=True)
        shutil.copyfile(self.manifest, manifest)
        install_code = next(
            rule for rule in re.findall(
                r'^install\(CODE ".*?^  " COMPONENT Runtime\)',
                (ROOT / "windows/CMakeLists.txt").read_text(), re.M | re.S,
            ) if SCRIPT.name in rule
        )
        bundle = self.root / "app bundle"
        (windows / "CMakeLists.txt").write_text(
            'cmake_minimum_required(VERSION 3.19)\nproject(EngineCheck NONE)\n'
            f'set(FLUTTER_LIBRARY "{self.dll.as_posix()}")\n'
            f'set(INSTALL_BUNDLE_LIB_DIR "{bundle.as_posix()}")\n'
            'set(VCREDIST_ARCH x64)\n'
            'install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}" COMPONENT Runtime)\n'
            f'{install_code}\n'
        )
        build = self.root / "build"
        subprocess.run([CMAKE, "-S", str(windows), "-B", str(build)], check=True, capture_output=True)

        for destdir in ([""] if os.name == "nt" else ["", str(self.root / "staging root")]):
            with self.subTest(destdir=destdir):
                bundled = Path(f"{destdir}{bundle}") / self.dll.name
                bundled.parent.mkdir(parents=True)
                stock = b"stock!"
                bundled.write_bytes(stock)
                mtime = self.dll.stat().st_mtime_ns
                os.utime(bundled, ns=(mtime, mtime))
                result = subprocess.run(
                    [CMAKE, "--install", str(build), "--config", "Release", "--component", "Runtime"],
                    env={**os.environ, "DESTDIR": destdir}, capture_output=True, text=True, check=True,
                )
                self.assertEqual(bundled.read_bytes(), stock)
                self.assertIn("OTZENGINE", result.stdout + result.stderr)
                self.assertIn(hashlib.sha256(stock).hexdigest(), result.stdout + result.stderr)

    def test_debug_and_profile_are_not_checked(self):
        self.write_manifest("0" * 64)
        for config in ("Debug", "Profile"):
            self.assertEqual(self.run_check(config).strip(), "")

    def test_unknown_architecture_or_missing_dll_skips(self):
        self.assertIn("skipped", self.run_check(arch="riscv"))
        self.dll.unlink()
        self.assertIn("skipped", self.run_check())

    def test_real_manifest_names_both_architectures(self):
        for arch in ("x64", "arm64"):
            output = self.run_check(arch=arch, manifest=MANIFEST)
            self.assertNotIn("skipped", output)
            self.assertIn("OTZENGINE", output)


if __name__ == "__main__":
    unittest.main()
