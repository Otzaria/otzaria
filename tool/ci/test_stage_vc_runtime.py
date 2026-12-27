"""tool/windows/stage_vc_runtime.ps1 on fake System32 and Visual Studio folders."""
import json
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "tool/windows/stage_vc_runtime.ps1"
PWSH = shutil.which("pwsh")
X64, ARM64, ARM64X = 0x8664, 0xAA64, 0xA64E
COMMON = ["concrt140.dll", "msvcp140.dll", "msvcp140_1.dll", "msvcp140_2.dll", "msvcp140_atomic_wait.dll",
          "msvcp140_codecvt_ids.dll", "vccorlib140.dll", "vcruntime140.dll", "vcruntime140_threads.dll"]


def pe(machine, tag=b""):
    data = bytearray(128)
    data[:2] = b"MZ"
    struct.pack_into("<I", data, 60, 64)
    data[64:68] = b"PE\0\0"
    struct.pack_into("<H", data, 68, machine)
    return bytes(data) + tag


class OneListTests(unittest.TestCase):
    def test_every_windows_build_stages_the_runtime_with_this_script_and_keeps_no_list_of_its_own(self):
        users = [".github/workflows/build-and-announce.yml", ".github/workflows/windows_identity_qa.yml",
                 "tool/ci/validate_otzaria_windows_release.py"]
        for name in users:
            text = (ROOT / name).read_text(encoding="utf-8")
            self.assertTrue("stage_vc_runtime.ps1" in text, f"{name} does not run the staging script")
            self.assertFalse("concrt140.dll" in text, f"{name} lists the runtime DLLs again")


@unittest.skipUnless(PWSH, "needs PowerShell 7")
class StageVcRuntimeTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.system = self.root / "System32"
        self.redist = self.root / "VC/Redist/MSVC"
        self.out = self.root / "out"
        self.system.mkdir()

    def fill(self, machine, names):
        for name in names:
            (self.system / name).write_bytes(pe(machine, b"system"))

    def visual_studio(self, version, arch, folder, name, content):
        target = self.redist / version / arch / folder
        target.mkdir(parents=True, exist_ok=True)
        (target / name).write_bytes(content)

    def stage(self, arch):
        return subprocess.run(
            [PWSH, "-NoProfile", "-NonInteractive", "-File", str(SCRIPT), "-Arch", arch, "-Destination", str(self.out),
             "-SystemDirectory", str(self.system), "-RedistRoot", str(self.redist),
             "-Evidence", str(self.root / "evidence.json")],
            capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=120)

    def staged(self):
        return sorted(path.name for path in self.out.glob("*"))

    def test_x64_takes_everything_from_system32_when_it_is_there(self):
        self.fill(X64, [*COMMON, "vcruntime140_1.dll", "vcomp140.dll"])
        self.visual_studio("14.51.36247", "x64", "Microsoft.VC145.OpenMP", "vcomp140.dll", pe(X64, b"studio"))
        done = self.stage("x64")
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertEqual(self.staged(), sorted([*COMMON, "vcruntime140_1.dll", "vcomp140.dll"]))
        self.assertEqual((self.out / "vcomp140.dll").read_bytes(), pe(X64, b"system"))
        records = json.loads((self.root / "evidence.json").read_text(encoding="utf-8-sig"))
        self.assertEqual(sorted(record["file"] for record in records), self.staged())

    def test_arm64_leaves_the_x64_only_runtime_out(self):
        self.fill(ARM64, [*COMMON, "vcomp140.dll"])
        self.fill(X64, ["vcruntime140_1.dll"])
        done = self.stage("arm64")
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertEqual(self.staged(), sorted([*COMMON, "vcomp140.dll"]))

    def test_a_dll_system32_lacks_comes_from_the_newest_visual_studio_redistributable(self):
        self.fill(ARM64, COMMON)
        self.visual_studio("14.9.1", "arm64", "Microsoft.VC143.OpenMP", "vcomp140.dll", pe(ARM64, b"old"))
        self.visual_studio("14.51.36247", "arm64", "Microsoft.VC145.OpenMP", "vcomp140.dll", pe(ARM64, b"new"))
        done = self.stage("arm64")
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertEqual((self.out / "vcomp140.dll").read_bytes(), pe(ARM64, b"new"))

    def test_a_system32_copy_for_another_machine_is_not_taken(self):
        self.fill(ARM64X, COMMON)
        self.fill(X64, ["vcomp140.dll"])
        self.visual_studio("14.51.36247", "arm64", "Microsoft.VC145.OpenMP", "vcomp140.dll", pe(ARM64, b"studio"))
        done = self.stage("arm64")
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertEqual((self.out / "vcomp140.dll").read_bytes(), pe(ARM64, b"studio"))

    def test_a_missing_dll_stops_the_build_and_is_named(self):
        self.fill(X64, [*COMMON, "vcruntime140_1.dll"])
        self.visual_studio("14.51.36247", "x64", "Microsoft.VC145.OpenMP", "vcomp140.dll", pe(ARM64))
        done = self.stage("x64")
        self.assertNotEqual(done.returncode, 0, done.stdout)
        self.assertIn("vcomp140.dll", done.stdout + done.stderr)
        self.assertFalse((self.root / "evidence.json").exists())


if __name__ == "__main__":
    unittest.main()
