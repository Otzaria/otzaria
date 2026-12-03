import os
from pathlib import Path
import subprocess
import tempfile
import unittest
import zipfile


SCRIPT = Path(__file__).with_name("collect_android_dart_symbols.sh")
ABIS = ("armeabi-v7a", "arm64-v8a", "x86_64")


class CollectAndroidDartSymbolsTest(unittest.TestCase):
    def run_collector(self, abis):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        readelf_dir = root / "bin"
        readelf_dir.mkdir()
        readelf = readelf_dir / "readelf"
        readelf.write_text('#!/bin/sh\necho "  Build ID: fixture-build-id"\n')
        readelf.chmod(0o755)

        package = root / "app.apk"
        with zipfile.ZipFile(package, "w") as archive:
            for abi in abis:
                snapshot = root / "intermediates" / abi / "app.so"
                snapshot.parent.mkdir(parents=True)
                snapshot.write_bytes(b"matching snapshot fixture")
                packaged = f"lib/{abi}/libapp.so"
                archive.writestr(packaged, b"matching snapshot fixture")

        env = os.environ.copy()
        env["PATH"] = f"{readelf_dir}{os.pathsep}{env['PATH']}"
        output = root / "symbols"
        result = subprocess.run(
            ["bash", str(SCRIPT), str(root / "intermediates"), str(package), str(output), "symbols"],
            capture_output=True,
            check=False,
            env=env,
            text=True,
        )
        return result, list(output.glob("*.debug"))

    def test_missing_abi_is_reported_as_incomplete(self):
        result, symbols = self.run_collector(ABIS[:-1])

        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertEqual(len(symbols), 2)
        self.assertIn("x86_64: no libapp.so", result.stdout)

    def test_all_packaged_abis_are_collected(self):
        result, symbols = self.run_collector(ABIS)

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(len(symbols), len(ABIS))


if __name__ == "__main__":
    unittest.main()
