"""Apply and reverse a candidate release-engine overlay in an extracted SDK.

Only four release artifacts are replaced. Production callers use the immutable
default pins; the keyword overrides exist for small, real-Git fixture tests.
"""

import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
import struct
import subprocess
import tempfile
import zipfile


FRAMEWORK = "2289e3eb80a5dfcbaa0ee47b55e5d7cb22053626"
ENGINE = "4d35714800b9266b6693a58e1225ecd7e9e45ed7"
CUSTOM_SOURCE = "eebeb072a742554c4ebce4ae09158455578afa7b"
ARCHIVE_SHA256 = {
    "x64": "185450e137292db5e65ebdd934b07213e2bc413f218b2475d0c6157974b6050f",
    "arm64": "557289ae18b0d791d33b3a7cf51888a7df10604e44683732602a34c88240a601",
}
MACHINES = {"x64": 0x8664, "arm64": 0xAA64}
FILES = ("flutter_windows.dll", "flutter_windows.dll.lib", "flutter_windows.dll.exp", "flutter_windows.dll.pdb")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def git(sdk, *args):
    return subprocess.check_output(["git", "-C", str(sdk), *args], text=True, encoding="utf-8").strip()


def regular(sdk, relative):
    path = sdk / relative
    require(path.is_file() and not path.is_symlink() and path.resolve().is_relative_to(sdk),
            f"Missing regular SDK file: {relative}")
    require(not any(parent.is_symlink() for parent in path.parents if parent != sdk and parent.is_relative_to(sdk)),
            f"SDK file traverses a symbolic directory: {relative}")
    return path


def identity(sdk, expected_framework):
    require(re.fullmatch(r"[0-9a-f]{40}", expected_framework), "Expected a full framework pin")
    require((sdk / ".git").is_dir(), "The SDK must contain its own Git checkout")
    require(git(sdk, "rev-parse", "HEAD") == expected_framework, "SDK framework HEAD differs from the pin")
    tracked_status = git(sdk, "status", "--porcelain", "--untracked-files=no")
    require(not tracked_status, f"SDK tracked source is dirty:\n{tracked_status}")
    require(regular(sdk, "bin/internal/engine.version").read_text().strip() == ENGINE,
            "The canonical engine.version must retain the official compatibility pin")
    require(regular(sdk, "bin/cache/dart-sdk/version").read_text().strip() == "3.14.0", "Unexpected SDK Dart version")
    return git(sdk, "rev-parse", "HEAD^{tree}")


def locations(sdk, arch):
    sdk = Path(sdk).resolve()
    require(arch in ARCHIVE_SHA256, "Unsupported native SDK architecture")
    release = sdk / f"bin/cache/artifacts/engine/windows-{arch}-release"
    record = sdk / f"bin/cache/otzaria-native-candidate/{arch}"
    require(not record.is_symlink() and record.resolve().is_relative_to(sdk), "Candidate storage escapes the SDK")
    return sdk, release, record


def file_record(path):
    return {"sha256": digest(path), "bytes": path.stat().st_size}


def protected_files(sdk, arch):
    paths = {"bin/internal/engine.version", "bin/cache/engine.stamp", "bin/cache/windows-sdk.stamp", ".git/config"}
    paths.update(path.relative_to(sdk).as_posix() for path in (sdk / "bin/cache").glob("*.stamp"))
    if (sdk / "bin/cache/engine_stamp.json").exists():
        paths.add("bin/cache/engine_stamp.json")
    roots = [sdk / "bin/cache/dart-sdk", sdk / "bin/cache/artifacts/engine/common"] + [
        sdk / f"bin/cache/artifacts/engine/windows-{arch}{suffix}" for suffix in ("", "-profile", "-release")]
    excluded = {f"bin/cache/artifacts/engine/windows-{arch}-release/{name}" for name in FILES}
    for root in roots:
        require(root.is_dir() and not root.is_symlink(), "Required official SDK cache directory is absent")
        for path in root.rglob("*"):
            require(not path.is_symlink(), "Official cache contains a symbolic entry")
            if path.is_file():
                paths.add(path.relative_to(sdk).as_posix())
    paths -= excluded
    required = {
        f"bin/cache/artifacts/engine/windows-{arch}/flutter_windows.dll",
        f"bin/cache/artifacts/engine/windows-{arch}-profile/flutter_windows.dll",
        f"bin/cache/artifacts/engine/windows-{arch}/flutter_tester.exe",
        f"bin/cache/artifacts/engine/windows-{arch}-release/gen_snapshot.exe",
        "bin/cache/dart-sdk/bin/dart.exe", "bin/cache/dart-sdk/version",
        "bin/cache/artifacts/engine/common/flutter_patched_sdk_product/platform_strong.dill",
    }
    require(required <= paths, "Official debug/profile/tester/Dart/gen_snapshot inputs are incomplete")
    require(any(path.endswith("/flutter_windows.h") for path in paths)
            and any(path.endswith("/icudtl.dat") for path in paths)
            and any("/cpp_client_wrapper/" in path for path in paths),
            "Official headers, ICU or C++ wrapper are missing")
    return {name: file_record(regular(sdk, name)) for name in sorted(paths)}


def validate_provenance(provenance, arch, expected_framework, expected_archive):
    require(isinstance(provenance, dict), "Missing candidate provenance")
    require(type(provenance.get("schemaVersion")) is int and provenance["schemaVersion"] == 1
            and provenance.get("architecture") == arch and provenance.get("frameworkRevision") == expected_framework
            and provenance.get("compatibilityEngineVersion") == ENGINE
            and provenance.get("customEngineSourceCommit") == CUSTOM_SOURCE
            and provenance.get("engineArchiveSha256") == expected_archive
            and provenance.get("releaseApproval") is False, "Candidate provenance differs from the pinned composition")
    hashes = provenance.get("engineBinarySha256")
    require(isinstance(hashes, dict) and set(hashes) == set(FILES)
            and all(isinstance(value, str) and re.fullmatch(r"[0-9a-f]{64}", value) for value in hashes.values()),
            "The candidate needs exact hashes for all four release artifacts")
    require(isinstance(provenance.get("candidateGateSha256"), str)
            and re.fullmatch(r"[0-9a-f]{64}", provenance["candidateGateSha256"]), "Missing candidate gate hash")
    inputs = provenance.get("inputArtifacts")
    require(isinstance(inputs, dict) and set(inputs) == {"sdk", "engine", "runtime", "control"}
            and all(isinstance(value, dict) and value for value in inputs.values()), "Missing input artifact receipts")
    require(isinstance(provenance.get("nativeTestStatus"), dict), "Native test status must remain explicit")


def pe_machine(path, arch):
    with path.open("rb") as stream:
        data = stream.read(64)
        require(len(data) == 64 and data[:2] == b"MZ", "Engine DLL lacks a DOS header")
        offset = struct.unpack_from("<I", data, 60)[0]
        require(64 <= offset <= 1024 * 1024, "Engine DLL has an invalid PE offset")
        stream.seek(offset)
        header = stream.read(6)
    require(len(header) == 6 and header[:4] == b"PE\0\0"
            and struct.unpack_from("<H", header, 4)[0] == MACHINES[arch], "Engine DLL PE architecture differs from the target")


def save_manifest(record, manifest):
    temp = record / "manifest.json.tmp"
    temp.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    os.replace(temp, record / "manifest.json")


def read_manifest(record):
    path = record / "manifest.json"
    require(path.is_file() and not path.is_symlink() and path.stat().st_size <= 4 * 1024 * 1024,
            "Candidate manifest is missing or invalid")
    return json.loads(path.read_text(encoding="utf-8"))


def verify_state(sdk, arch, manifest, expected_framework, expected_archive, state):
    sdk, release, record = locations(sdk, arch)
    require(isinstance(manifest, dict) and manifest.get("state") == state
            and manifest.get("candidateOnly") is True and manifest.get("releaseApproval") is False,
            "Candidate state or approval classification is invalid")
    validate_provenance(manifest.get("provenance"), arch, expected_framework, expected_archive)
    require(identity(sdk, expected_framework) == manifest.get("frameworkTree"), "SDK framework source tree changed")
    require(protected_files(sdk, arch) == manifest.get("protectedFiles"), "Protected official SDK inputs changed")
    files = manifest.get("files", {})
    require(set(files) == set(FILES), "Candidate file inventory changed")
    for name in FILES:
        baseline = regular(sdk, (record / "baseline" / name).relative_to(sdk))
        require(file_record(baseline) == files[name].get("baseline"), "Stock backup is missing or changed")
        require(files[name].get("custom", {}).get("sha256") == manifest["provenance"]["engineBinarySha256"][name],
                "Custom file hashes differ from the candidate provenance")
        target = regular(sdk, (release / name).relative_to(sdk))
        expected = files[name]["custom" if state == "active" else "baseline"]
        require(file_record(target) == expected, "Active release artifact is missing or changed")
    pe_machine(release / FILES[0], arch)
    return manifest


def replace_four(incoming, release, record):
    # Each replacement is atomic. If one fails, restore every completed write
    # from its captured prior bytes instead of leaving a mixed engine set.
    with tempfile.TemporaryDirectory(prefix="swap-", dir=record) as temporary:
        stage = Path(temporary)
        old, new = stage / "old", stage / "new"
        old.mkdir(); new.mkdir()
        for name in FILES:
            shutil.copyfile(release / name, old / name)
            shutil.copyfile(incoming / name, new / name)
        changed = []
        try:
            for name in FILES:
                os.replace(new / name, release / name)
                changed.append(name)
        except OSError:
            for name in reversed(changed):
                os.replace(old / name, release / name)
            raise


def apply_overlay(sdk, engine_zip, arch, provenance, *, expected_framework=FRAMEWORK, expected_engine_sha256=None):
    sdk, release, record = locations(sdk, arch)
    expected_archive = expected_engine_sha256 or ARCHIVE_SHA256[arch]
    validate_provenance(provenance, arch, expected_framework, expected_archive)
    source_tree = identity(sdk, expected_framework)
    protected = protected_files(sdk, arch)
    for name in FILES:
        regular(sdk, (release / name).relative_to(sdk))
    pe_machine(release / FILES[0], arch)
    previous = None
    if record.exists():
        previous = read_manifest(record)
        verify_state(sdk, arch, previous, expected_framework, expected_archive, "restored")
    engine_zip = Path(engine_zip)
    require(engine_zip.is_file() and not engine_zip.is_symlink() and digest(engine_zip) == expected_archive,
            "Custom engine archive differs from the immutable SHA256 pin")
    with tempfile.TemporaryDirectory(prefix="native-overlay-input-") as temporary:
        incoming = Path(temporary)
        with zipfile.ZipFile(engine_zip) as archive:
            entries = archive.infolist()
            require(len(entries) == 4 and {entry.filename for entry in entries} == set(FILES)
                    and all(not entry.is_dir() and stat.S_IFMT(entry.external_attr >> 16) in (0, stat.S_IFREG)
                            and entry.file_size > 0 for entry in entries), "Engine ZIP must contain exactly the four regular release artifacts")
            for name in FILES:
                with archive.open(name) as source, (incoming / name).open("wb") as output:
                    shutil.copyfileobj(source, output, length=1024 * 1024)
                require(digest(incoming / name) == provenance["engineBinarySha256"][name], "Custom release bytes differ from their provenance")
        pe_machine(incoming / FILES[0], arch)
        record.mkdir(parents=True, exist_ok=True)
        if previous is None:
            baseline = record / "baseline"
            baseline.mkdir()
            for name in FILES:
                shutil.copyfile(release / name, baseline / name)
                require(digest(baseline / name) == digest(release / name), "Stock backup copy differs from its source")
        manifest = {
            "schemaVersion": 1, "state": "restored", "candidateOnly": True, "releaseApproval": False,
            "frameworkTree": source_tree, "provenance": json.loads(json.dumps(provenance)), "protectedFiles": protected,
            "files": {name: {"baseline": file_record(record / "baseline" / name), "custom": file_record(incoming / name)} for name in FILES},
        }
        save_manifest(record, manifest)
        replace_four(incoming, release, record)
        manifest["state"] = "active"
        try:
            verify_state(sdk, arch, manifest, expected_framework, expected_archive, "active")
        except (ValueError, OSError, subprocess.SubprocessError):
            replace_four(record / "baseline", release, record)
            raise
        save_manifest(record, manifest)
    return manifest


def verify_overlay(sdk, arch, *, expected_framework=FRAMEWORK, expected_engine_sha256=None):
    """Require an active custom overlay; a restored stock SDK is not accepted."""
    sdk, _, record = locations(sdk, arch)
    return verify_state(sdk, arch, read_manifest(record), expected_framework,
                        expected_engine_sha256 or ARCHIVE_SHA256[arch], "active")


def restore_overlay(sdk, arch, *, expected_framework=FRAMEWORK, expected_engine_sha256=None):
    sdk, release, record = locations(sdk, arch)
    expected_archive = expected_engine_sha256 or ARCHIVE_SHA256[arch]
    manifest = read_manifest(record)
    state = manifest.get("state")
    require(state in ("active", "restored"), "Cannot restore an unknown candidate state")
    verify_state(sdk, arch, manifest, expected_framework, expected_archive, state)
    if state == "active":
        replace_four(record / "baseline", release, record)
        manifest["state"] = "restored"
        verify_state(sdk, arch, manifest, expected_framework, expected_archive, "restored")
        save_manifest(record, manifest)
    return manifest
