import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).with_name("check_flutter_engine.cmake")
MANIFEST = Path(__file__).resolve().parents[2] / ".github/otzaria-engine/releases.json"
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
