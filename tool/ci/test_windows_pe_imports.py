"""The import check of the Windows release validator, on PE files made here."""
import importlib.util
import json
from pathlib import Path
import struct
import sys
import tempfile
import unittest

HERE = Path(__file__).parent
sys.path.insert(0, str(HERE))
import windows_pe_imports as pe_imports  # noqa: E402

SPEC = importlib.util.spec_from_file_location("validate_release", HERE / "validate_otzaria_windows_release.py")
validator = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(validator)


def pe(imports=(), delayed=(), machine=0x8664):
    """A PE32+ image with one section that holds the import and delay-load tables."""
    address, raw = 0x1000, 0x200
    names, table = b"", {}
    for name in (*imports, *delayed):
        table[name] = len(names)
        names += name.encode("ascii") + b"\0"
    imports_at, delayed_at = 0, 20 * (len(imports) + 1)
    names_at = delayed_at + 32 * (len(delayed) + 1)
    section = bytearray(names_at) + names
    for index, name in enumerate(imports):
        struct.pack_into("<I", section, imports_at + 20 * index + 12, address + names_at + table[name])
    for index, name in enumerate(delayed):
        struct.pack_into("<2I", section, delayed_at + 32 * index, 1, address + names_at + table[name])
    image = bytearray(raw)
    image[:2] = b"MZ"
    struct.pack_into("<I", image, 60, 64)
    image[64:68] = b"PE\0\0"
    struct.pack_into("<2H", image, 68, machine, 1)
    struct.pack_into("<H", image, 84, 240)
    optional = 88
    struct.pack_into("<H", image, optional, 0x20B)
    struct.pack_into("<I", image, optional + 108, 16)
    if imports:
        struct.pack_into("<2I", image, optional + 112 + 8, address + imports_at, 20)
    if delayed:
        struct.pack_into("<2I", image, optional + 112 + 8 * 13, address + delayed_at, 32)
    struct.pack_into("<4I", image, optional + 240 + 8, len(section), address, len(section), raw)
    return bytes(image + section)


class ImportTableTests(unittest.TestCase):
    def test_reads_ordinary_and_delay_loaded_modules(self):
        data = pe(["KERNEL32.dll", "VCOMP140.DLL"], ["dwmapi.dll"])
        self.assertEqual(pe_imports.imported_modules(data), ["dwmapi.dll", "KERNEL32.dll", "VCOMP140.DLL"])

    def test_a_file_without_imports_has_none(self):
        self.assertEqual(pe_imports.imported_modules(pe()), [])

    def test_something_that_is_not_a_pe_is_refused(self):
        with self.assertRaises(ValueError):
            pe_imports.imported_modules(b"MZ" + bytes(200))


class UnsatisfiedImportTests(unittest.TestCase):
    WINDOWS = {"kernel32.dll", "vcomp140.dll", "msvcp140.dll", "msvcrt.dll", "winspool.drv"}

    def missing(self, modules, shipped=()):
        return pe_imports.unsatisfied_imports(modules, [*modules, *shipped], self.WINDOWS.__contains__)

    def test_the_vc_runtime_counts_only_when_it_is_shipped_even_if_the_build_machine_has_it(self):
        modules = {"seforim_search_native.dll": ["KERNEL32.dll", "MSVCP140.dll", "VCOMP140.DLL"]}
        self.assertEqual(self.missing(modules, ["msvcp140.dll"]), {"seforim_search_native.dll": ["VCOMP140.DLL"]})
        self.assertEqual(self.missing(modules, ["msvcp140.dll", "vcomp140.dll"]), {})

    def test_a_dll_that_neither_windows_nor_the_tree_has_is_reported(self):
        self.assertEqual(self.missing({"a.dll": ["libcrypto-3.dll", "kernel32.dll"]}), {"a.dll": ["libcrypto-3.dll"]})

    def test_windows_own_modules_and_api_sets_are_satisfied(self):
        self.assertEqual(self.missing({"a.dll": ["msvcrt.dll", "WINSPOOL.DRV", "api-ms-win-crt-heap-l1-1-0.dll"]}), {})

    def test_a_dll_in_a_folder_finds_its_neighbours_and_the_tree_root(self):
        modules = {"onnxruntime/onnxruntime.dll": ["onnxruntime_providers_shared.dll", "MSVCP140.dll"]}
        shipped = ["onnxruntime/onnxruntime_providers_shared.dll", "msvcp140.dll"]
        self.assertEqual(self.missing(modules, shipped), {})
        self.assertEqual(self.missing({"app.dll": ["onnxruntime.dll"]}, ["onnxruntime/onnxruntime.dll"]),
                         {"app.dll": ["onnxruntime.dll"]})

    def test_only_the_jni_plugin_may_need_a_jvm(self):
        self.assertEqual(self.missing({"dartjni.dll": ["jvm.dll", "KERNEL32.dll"]}), {})
        self.assertEqual(self.missing({"dartjni.dll": ["jvm.dll", "other.dll"], "a.dll": ["jvm.dll"]}),
                         {"dartjni.dll": ["other.dll"], "a.dll": ["jvm.dll"]})


class ReleaseTreeTests(unittest.TestCase):
    def check(self, files):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            release, evidence, system = root / "Release", root / "evidence", root / "System32"
            evidence.mkdir()
            system.mkdir()
            for name in ("kernel32.dll", "vcomp140.dll"):
                (system / name).write_bytes(b"")
            for name, data in files.items():
                (release / name).parent.mkdir(parents=True, exist_ok=True)
                (release / name).write_bytes(data)
            inventory = {name: {"sha256": validator.digest(release / name), "pe": {}} for name in files}
            try:
                return validator.verify_imports_are_shipped(release, inventory, evidence, system)
            finally:
                self.report = json.loads((evidence / "release-imports.json").read_text(encoding="utf-8"))

    def test_a_release_without_the_openmp_runtime_is_refused(self):
        engine = pe(["KERNEL32.dll", "VCOMP140.DLL"])
        with self.assertRaisesRegex(ValueError, r"seforim_search_native\.dll needs VCOMP140\.DLL"):
            self.check({"otzaria.exe": pe(["KERNEL32.dll"]), "seforim_search_native.dll": engine})
        self.assertFalse(self.report["passed"])
        self.assertEqual(self.report["missing"], {"seforim_search_native.dll": ["VCOMP140.DLL"]})

    def test_a_release_that_ships_it_passes(self):
        result = self.check({"seforim_search_native.dll": pe(["KERNEL32.dll", "VCOMP140.DLL"]),
                             "vcomp140.dll": pe(["KERNEL32.dll"])})
        self.assertEqual(result["checkedFiles"], 2)
        self.assertTrue(self.report["passed"])


if __name__ == "__main__":
    unittest.main()
