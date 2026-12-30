import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "tool/ci/check_linux_search_library.sh"
RESOLVED = ("\tlinux-vdso.so.1 (0x1)\n\tlibgomp.so.1 => /lib/x86_64-linux-gnu/libgomp.so.1 (0x2)\n"
            "\tlibstdc++.so.6 => /lib/x86_64-linux-gnu/libstdc++.so.6 (0x3)\n")


@unittest.skipUnless(shutil.which("bash") and shutil.which("strings") and os.name != "nt", "needs bash and strings")
class LinuxSearchLibrary(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.library = self.root / "libseforim_search_native.so"

    def run_script(self, ldd=RESOLVED, versions=("GLIBC_2.17", "GLIBC_2.34"), status=0):
        if versions:
            self.library.write_bytes(b"\0" + b"\0".join(v.encode() for v in versions) + b"\0")
        (self.root / "ldd.txt").write_text(ldd, encoding="utf-8")
        stub = self.root / "ldd"
        stub.write_text(f'#!/bin/sh\n[ "$1" = -r ] || exit 9\ncat "{self.root}/ldd.txt"\nexit {status}\n', encoding="utf-8")
        stub.chmod(0o755)
        return subprocess.run(["bash", str(SCRIPT), str(self.library)], capture_output=True, text=True, timeout=30,
                              env={**os.environ, "PATH": f"{self.root}{os.pathsep}{os.environ['PATH']}"})

    def test_a_library_that_resolves_on_bookworm_passes(self):
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("needs at most GLIBC_2.34", result.stdout)

    def test_what_bookworm_does_not_have_fails(self):
        for line in ("\tlibgomp.so.1 => not found\n",
                     "/x/lib.so: /lib/libstdc++.so.6: version `GLIBCXX_3.4.32' not found (required by /x/lib.so)\n",
                     "undefined symbol: GOMP_parallel\t(/x/lib.so)\n", "\tnot a dynamic executable\n"):
            with self.subTest(line=line):
                result = self.run_script(ldd=RESOLVED + line)
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn("::error::libseforim_search_native.so does not load on Bookworm", result.stdout)

    def test_a_newer_glibc_fails_also_where_that_glibc_is_installed(self):
        for version in ("GLIBC_2.37", "GLIBC_2.41"):
            with self.subTest(version=version):
                result = self.run_script(versions=("GLIBC_2.34", version))
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn(version, result.stdout)

    def test_a_missing_library_and_a_failing_ldd_fail(self):
        self.assertEqual(self.run_script(status=1).returncode, 1)
        self.library.unlink()
        self.assertEqual(self.run_script(versions=()).returncode, 1)

    def test_the_deb_package_declares_the_openmp_runtime(self):
        config = (ROOT / "linux/packaging/deb/make_config.yaml").read_text(encoding="utf-8")
        self.assertIn("\n  - libgomp1\n", config.split("dependencies:")[1].split("essential:")[0])


if __name__ == "__main__":
    unittest.main()
