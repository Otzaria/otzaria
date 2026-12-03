"""Install and verify the permanent Windows SDK without rewriting its stock backups."""

import argparse
from contextlib import contextmanager
import hashlib
import importlib.util
import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import stat
import subprocess
import tempfile
import zipfile


ROOT = Path(__file__).resolve().parents[2]
MANIFEST = ROOT / ".github/otzaria-engine/releases.json"
SPEC = importlib.util.spec_from_file_location("otzaria_windows_engine_overlay", Path(__file__).with_name("windows_engine_overlay.py"))
overlay = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(overlay)
CONTENT = "ecb4256ac52e7073bbf8d0ee0819c9973c73d72c"
MODES = {"windowsRelease": "custom", "windowsDebug": "official", "windowsProfile": "official", "flutterTester": "official"}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(path):
    with Path(path).open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def read_json(path):
    return json.loads(Path(path).read_text(encoding="utf-8-sig"))


def write_json(path, value):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def load_contract(sdk_pin=None):
    pin = sdk_pin or read_json(ROOT / ".github/otzaria-sdk.json")
    contract = read_json(MANIFEST)
    require(contract.get("schema") == 2 and contract.get("repository") == "palmoni5/flutter"
            and contract.get("frameworkRevision") == pin.get("revision") == overlay.FRAMEWORK
            and contract.get("engineRevision") == pin.get("engineRevision") == overlay.ENGINE
            and contract.get("sourceCommit") == overlay.CUSTOM_SOURCE
            and contract.get("compiledContentHash") == CONTENT
            and contract.get("nativeModeScope") == MODES
            and contract.get("historicalReleaseApproval") is False,
            "The permanent Windows artifacts differ from the reviewed SDK/native composition.")
    base = "https://github.com/palmoni5/flutter/releases/download/otzaria-3.50.1-"
    require(contract.get("releaseUrl") == base + "native.1"
            and contract.get("sdkReleaseUrl") == base + "sdk.1"
            and set(contract.get("architectures", {})) == {"x64", "arm64"}, "Unexpected permanent release URLs or targets.")
    for arch, item in contract["architectures"].items():
        for key, name in (("sdkArchive", f"flutter-otzaria-3.50.1-windows-{arch}-native-test-candidate.zip"),
                          ("engineArchive", f"flutter_windows-windows-{arch}-release.zip")):
            archive = item.get(key, {})
            require(archive.get("name") == name and type(archive.get("bytes")) is int and archive["bytes"] > 0
                    and re.fullmatch(r"[0-9a-f]{64}", archive.get("sha256", "")), f"Incomplete {arch} {key} pin.")
        require(item["engineArchive"]["sha256"] == overlay.ARCHIVE_SHA256[arch], "Native archive differs from the frozen verifier.")
        hashes = item.get("engineBinarySha256", {})
        require(set(hashes) == set(overlay.FILES)
                and all(re.fullmatch(r"[0-9a-f]{64}", value) for value in hashes.values()), "All four native release files need pinned hashes.")
        for field in ("overlayManifestSha256", "candidateGateSha256", "combinedSmokeSha256"):
            require(re.fullmatch(r"[0-9a-f]{64}", item.get(field, "")), f"Missing {arch} embedded evidence pin: {field}")
    return contract


def sdk_git_config(sdk, environment):
    count = int(environment.get("GIT_CONFIG_COUNT", "0"))
    return {"GIT_CONFIG_COUNT": str(count + 2), f"GIT_CONFIG_KEY_{count}": "safe.directory",
            f"GIT_CONFIG_VALUE_{count}": str(sdk), f"GIT_CONFIG_KEY_{count + 1}": "core.longpaths",
            f"GIT_CONFIG_VALUE_{count + 1}": "true"}


@contextmanager
def sdk_git_environment(sdk):
    updates = sdk_git_config(sdk, os.environ)
    previous = {key: os.environ.get(key) for key in updates}
    os.environ.update(updates)
    try:
        yield
    finally:
        for key, value in previous.items():
            if value is None:
                os.environ.pop(key, None)
            else:
                os.environ[key] = value


def run_sdk(sdk, arch, arguments):
    environment = {**os.environ, "CI": "true", "FLUTTER_ROOT": str(sdk), "FLUTTER_HOST_ARCH": arch,
                   "FLUTTER_WINDOWS": "true", "FLUTTER_WINDOWING": "false"}
    result = subprocess.run([str(sdk / "bin/flutter.bat"), *arguments], cwd=sdk, env=environment,
                            capture_output=True, text=True, encoding="utf-8-sig", check=True)
    return result.stdout


def verify(sdk, arch, *, contract=None, runtime=True, precache=False):
    contract = contract or load_contract()
    require(arch in contract["architectures"], "Unsupported Windows SDK architecture.")
    original = Path(sdk)
    require(not original.is_symlink(), "The selected SDK must not be a symbolic link.")
    sdk = original.resolve()
    item = contract["architectures"][arch]
    record = sdk / "bin/cache/otzaria-native-candidate"
    for relative, field in ((f"{arch}/manifest.json", "overlayManifestSha256"),
                            ("candidate-gate.json", "candidateGateSha256"), ("combined-smoke.json", "combinedSmokeSha256")):
        require(digest(overlay.regular(sdk, (record / relative).relative_to(sdk))) == item[field],
                f"The SDK embedded evidence changed: {relative}")
    with sdk_git_environment(sdk):
        manifest = overlay.verify_overlay(sdk, arch)
        provenance = manifest["provenance"]
        gate = read_json(record / "candidate-gate.json")
        smoke = read_json(record / "combined-smoke.json")
        identities = {"frameworkRevision": contract["frameworkRevision"], "compatibilityEngineVersion": contract["engineRevision"],
                      "customEngineSourceCommit": contract["sourceCommit"]}
        require(manifest.get("schemaVersion") == 1 and manifest["frameworkTree"] == contract["frameworkTree"]
                and all(provenance.get(key) == gate.get(key) == smoke.get(key) == value for key, value in identities.items())
                and provenance.get("customCompiledEngineContentHash") == gate.get("customCompiledEngineContentHash") == CONTENT
                and provenance.get("engineBinarySha256") == item["engineBinarySha256"]
                and provenance.get("candidateGateSha256") == item["candidateGateSha256"]
                and provenance.get("inputArtifacts") == gate.get("inputArtifacts"), "SDK provenance identities differ.")
        native = gate.get("nativeTestStatus", {})
        require(gate.get("candidateTestGatePassed") is True and gate.get("releaseApproval") is False
                and native == provenance.get("nativeTestStatus") and native.get("measurementComplete") is True
                and native.get("requiredCustomTestsPassed") is True and native.get("releaseApproval") is False,
                "The original reviewed native-test status is missing or changed.")
        expected_dll = item["engineBinarySha256"]["flutter_windows.dll"]
        require(smoke.get("architecture") == arch and smoke.get("mode") == "release" and smoke.get("releaseApproval") is False
                and smoke.get("emittedDllSha256") == smoke.get("ephemeralDllSha256") == expected_dll
                and smoke.get("runtime") == {"firstFrameworkFrameCompleted": True, "purpose": "combined-sdk-test-candidate-smoke"},
                "The original combined SDK smoke evidence differs.")
        if runtime:
            text = run_sdk(sdk, arch, ["--version", "--machine"])
            metadata = json.loads(text[text.index("{"):])
            require(metadata.get("frameworkRevision") == overlay.FRAMEWORK and metadata.get("engineRevision") == overlay.ENGINE
                    and metadata.get("dartSdkVersion") == "3.14.0" and Path(metadata.get("flutterRoot", "")).resolve() == sdk,
                    "The invoked Flutter SDK is not the selected permanent SDK.")
            dart = subprocess.run([str(sdk / "bin/cache/dart-sdk/bin/dart.exe"), "--version"], cwd=sdk,
                                  capture_output=True, text=True, encoding="utf-8-sig", check=True)
            require(re.search(rf"Dart SDK version: 3\.14\.0\b.*\bwindows_{arch}\b", dart.stdout + dart.stderr),
                    "The SDK Dart executable differs from the native Windows target.")
        if precache:
            run_sdk(sdk, arch, ["precache", "--windows"])
        if runtime or precache:
            overlay.verify_overlay(sdk, arch)
    return {"schemaVersion": 1, "architecture": arch, **identities, "engineDllSha256": expected_dll,
            "engineBinarySha256": item["engineBinarySha256"], "sdkArchiveSha256": item["sdkArchive"]["sha256"],
            "nativeModeScope": MODES, "nativeTestStatus": native, "originalNativeArtifactStatus": gate["originalNativeArtifactStatus"],
            "overlayState": manifest["state"], "stockBackupsVerified": True, "protectedFiles": len(manifest["protectedFiles"]),
            "runtimeIdentityVerified": runtime, "precacheExercised": precache, "releaseApproval": False}


def download_archive(url, destination, spec):
    subprocess.run(["curl.exe" if os.name == "nt" else "curl", "-fsSL", "--retry", "5", "--retry-all-errors",
                    "--retry-delay", "5", "--connect-timeout", "30", "-o", str(destination), url], check=True)
    require(destination.stat().st_size == spec["bytes"] and digest(destination) == spec["sha256"],
            "The permanent SDK archive size or SHA256 differs from its pin.")


def extract_sdk(archive, destination):
    with zipfile.ZipFile(archive) as package:
        entries, seen = package.infolist(), set()
        require(sum(entry.file_size for entry in entries) <= 8 * 1024 ** 3, "Unexpected expanded SDK size.")
        for entry in entries:
            name = entry.orig_filename
            path = PurePosixPath(name)
            require(path.parts and path.parts[0] == "flutter" and not path.is_absolute()
                    and not any(part in (".", "..") or part.rstrip(" .") != part for part in path.parts)
                    and not any(c in name for c in ("\\", ":", "\0")), "Unsafe SDK archive path.")
            require(not any(re.fullmatch(r"(?i)(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\..*)?", part)
                            for part in path.parts), "Reserved Windows SDK archive name.")
            key = path.as_posix().casefold()
            require(key not in seen, "Duplicate Windows SDK archive path.")
            seen.add(key)
            mode = stat.S_IFMT(entry.external_attr >> 16)
            require(mode in ((0, stat.S_IFDIR) if entry.is_dir() else (0, stat.S_IFREG)), "Symbolic or special SDK archive entry.")
        for entry in entries:
            target = destination.joinpath(*PurePosixPath(entry.filename).parts)
            if entry.is_dir():
                target.mkdir(parents=True, exist_ok=True)
            else:
                target.parent.mkdir(parents=True, exist_ok=True)
                with package.open(entry) as incoming, target.open("xb") as outgoing:
                    shutil.copyfileobj(incoming, outgoing, length=1024 * 1024)


def prepare(plan):
    contract = load_contract(plan["manifest"])
    item = contract["architectures"][plan["arch"]]
    directory, sdk = Path(plan["cache_path"]), Path(plan["sdk_path"])
    marker = directory / "installation.json"
    identity = {"schemaVersion": 2, "os": "windows", "arch": plan["arch"], "cacheSuffix": plan["cache_suffix"],
                "frameworkRevision": overlay.FRAMEWORK, "sdkArchiveSha256": item["sdkArchive"]["sha256"],
                "overlayManifestSha256": item["overlayManifestSha256"], "nativeSourceCommit": overlay.CUSTOM_SOURCE}
    require(not any(path.is_symlink() for path in (directory, sdk, sdk / ".git", marker)), "The managed SDK cache may not be redirected.")
    if marker.exists():
        record = read_json(marker)
        require(record.get("identity") == identity and record.get("state") in ("initializing", "ready"),
                "The Windows SDK ownership marker differs from this installation.")
    else:
        require(not directory.exists() or not any(directory.iterdir()), "Refusing to overwrite an SDK cache without its ownership marker.")
        directory.mkdir(parents=True, exist_ok=True)
        record = {"identity": identity, "state": "initializing"}
        write_json(marker, record)
    if sdk.exists():
        verify(sdk, plan["arch"], contract=contract, runtime=False)
    else:
        require(record["state"] == "initializing", "A ready Windows SDK cache has lost its SDK directory.")
        with tempfile.TemporaryDirectory(prefix="sdk-input-", dir=directory) as temporary:
            stage = Path(temporary)
            archive = stage / item["sdkArchive"]["name"]
            download_archive(contract["sdkReleaseUrl"] + "/" + archive.name, archive, item["sdkArchive"])
            extract_sdk(archive, stage)
            verify(stage / "flutter", plan["arch"], contract=contract, runtime=False)
            os.replace(stage / "flutter", sdk)
    return marker, record


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("verify",))
    parser.add_argument("--sdk", type=Path, required=True)
    parser.add_argument("--arch", choices=("x64", "arm64"), required=True)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--precache", action="store_true")
    args = parser.parse_args()
    try:
        result = verify(args.sdk, args.arch, precache=args.precache)
        if args.output:
            write_json(args.output, result)
        print(json.dumps(result, indent=2, ensure_ascii=False))
    except (OSError, ValueError, KeyError, subprocess.SubprocessError, zipfile.BadZipFile) as error:
        parser.exit(1, f"{parser.prog}: {error}\n")


if __name__ == "__main__":
    main()
