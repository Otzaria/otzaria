"""Finds the DLLs a Windows Release tree needs and neither ships nor gets from Windows.

Reads the import and delay-load tables of the PE files itself, for x64 and ARM64.
"""

import re
import struct

API_SET = re.compile(r"(?:api|ext)-ms-[a-z0-9-]+(?:\.dll)?", re.IGNORECASE)
# The Visual C++ runtime. A build machine has it in System32, a user's machine may not.
VC_RUNTIME = re.compile(r"(?:atl|concrt|mfcm?|msvc[pr]|vcamp|vccorlib|vcomp|vcruntime)\d+\w*\.dll", re.IGNORECASE)
# The jni plugin ships its library everywhere and opens it only for a JVM, which the app uses on Android alone.
NEVER_OPENED = {"dartjni.dll": {"jvm.dll"}}


def imported_modules(data):
    """The module names in the import table and in the delay-load table of a PE image."""
    pe = struct.unpack_from("<I", data, 60)[0]
    if data[:2] != b"MZ" or data[pe:pe + 4] != b"PE\0\0":
        raise ValueError("not a PE file")
    section_count, optional_size = struct.unpack_from("<H12xH", data, pe + 6)
    optional = pe + 24
    directories = optional + {0x10B: 96, 0x20B: 112}[struct.unpack_from("<H", data, optional)[0]]
    sections = [struct.unpack_from("<4I", data, optional + optional_size + 40 * index + 8)
                for index in range(section_count)]

    def offset(rva):
        for virtual_size, address, raw_size, raw in sections:
            if address <= rva < address + max(virtual_size, raw_size):
                return rva - address + raw
        raise ValueError(f"RVA {rva:#x} is in no section")

    names = set()
    # Data directory, descriptor size, and where the descriptor holds the module name's RVA.
    for directory, size, name_field in ((1, 20, 12), (13, 32, 4)):
        if struct.unpack_from("<I", data, directories - 4)[0] <= directory:
            continue
        rva = struct.unpack_from("<I", data, directories + 8 * directory)[0]
        if not rva:
            continue
        descriptor = offset(rva)
        while any(data[descriptor:descriptor + size]):
            start = offset(struct.unpack_from("<I", data, descriptor + name_field)[0])
            names.add(data[start:data.index(b"\0", start)].decode("ascii"))
            descriptor += size
    return sorted(names, key=str.lower)


def unsatisfied_imports(modules_by_file, shipped, in_windows):
    """The imports of `modules_by_file` ({path in the tree: module names}) that a user's machine may lack.

    `shipped` holds every path in the tree. Windows looks beside the importing DLL and beside the
    executable, in the tree's root. `in_windows(name)` says whether System32 has the DLL.
    """
    present = {path.lower() for path in shipped}
    missing = {}
    for path, modules in modules_by_file.items():
        folder = path.rpartition("/")[0].lower()
        for module in modules:
            name = module.lower()
            if name in present or (folder and f"{folder}/{name}" in present) or API_SET.fullmatch(name):
                continue
            if name in NEVER_OPENED.get(path.lower(), ()):
                continue
            if VC_RUNTIME.fullmatch(name) or not in_windows(name):
                missing.setdefault(path, []).append(module)
    return missing
