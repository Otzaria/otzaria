"""Build or verify Otzaria with the production Windows SDK/engine actions.

The architecture and ARM64 linker checks below are copied unchanged from
palmoni5/flutter@0bc686b2acb51d9355d7ab409c15de47039aa8e4:
.github/otzaria-app-native/build.py (SHA-256
1f038b2cf05554198eca9abf48a50d5d643c65438e4c21d6166929e963ceef00).
The runtime DLLs are staged by tool/windows/stage_vc_runtime.ps1, and
windows_pe_imports.py checks that every import of the tree is shipped or part of Windows.
SDK acquisition belongs to .github/actions/setup-flutter, not this validator.
"""

import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
import windows_pe_imports  # noqa: E402

RUST_HOST = {"x64": "x86_64-pc-windows-msvc", "arm64": "aarch64-pc-windows-msvc"}
PE_NAMES = {0x8664: "AMD64", 0xAA64: "ARM64", 0xA641: "ARM64EC", 0xA64E: "ARM64X"}
LOCKED_INPUTS = ("pubspec.yaml", "pubspec.lock", ".github/otzaria-sdk.json", ".github/otzaria-engine/releases.json")
GENERATED_CALENDAR_CONFIG = "lib/tools/calendar/services/google_calendar_credentials.dart"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def verify_expected_app_commit(actual, explicit=None):
    expected = explicit if explicit is not None else os.environ.get("GITHUB_SHA")
    require(isinstance(expected, str) and re.fullmatch(r"[0-9a-f]{40}", expected),
            "The expected app commit must be a complete lowercase Git SHA.")
    require(actual == expected, "Build the exact expected app commit.")
    return expected


def read_json(path):
    return json.loads(Path(path).read_text(encoding="utf-8-sig"))


def write_json(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def git(root, *args):
    return subprocess.check_output(["git", "-C", str(root), *args], encoding="utf-8").strip()


def run_logged(command, cwd, log, *, timeout=1200):
    log.parent.mkdir(parents=True, exist_ok=True)
    print(f"Running {Path(command[0]).name} {' '.join(map(str, command[1:]))}", flush=True)
    child_env = {key: value for key, value in os.environ.items() if key not in ("GH_TOKEN", "GITHUB_TOKEN")}
    try:
        result = subprocess.run([str(part) for part in command], cwd=cwd, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, timeout=timeout, check=False,
                                env={**child_env, "CI": "true", "FLUTTER_SUPPRESS_ANALYTICS": "true"})
    except subprocess.TimeoutExpired as error:
        log.write_bytes(error.stdout or b"")
        raise ValueError(f"Command timed out; see {log.name}") from None
    log.write_bytes(result.stdout)
    sys.stdout.buffer.write(result.stdout)
    sys.stdout.buffer.flush()
    require(result.returncode == 0, f"Command failed with exit {result.returncode}; see {log.name}")
    return result.stdout


def record_source(app, evidence, phase, *, pristine=False, allow_calendar_config=False):
    commit = git(app, "rev-parse", "HEAD")
    require(re.fullmatch(r"[0-9a-f]{40}", commit), "The app checkout has no exact commit identity.")
    status = subprocess.check_output(["git", "-C", str(app), "status", "--porcelain=v1",
                                      "--untracked-files=normal"], encoding="utf-8")
    (evidence / f"source-status-{phase}.txt").write_text(status, encoding="utf-8")
    if pristine:
        require(not status, "Integration build must start from a clean app checkout.")
    inputs = {}
    blobs = {}
    for relative in LOCKED_INPUTS:
        path = app / relative
        # Respect the checkout's declared line-ending filters. Windows production
        # checkouts may use CRLF while the integration checkout explicitly uses LF.
        # Comparing the canonical Git blob still rejects any content change.
        committed = git(app, "rev-parse", f"HEAD:{relative}")
        current = git(app, "hash-object", f"--path={relative}", relative)
        require(current == committed, f"The build modified committed input: {relative}")
        inputs[relative] = digest(path)
        blobs[relative] = current
    changed = subprocess.check_output(["git", "-C", str(app), "diff", "HEAD", "--name-only", "-z"])
    changed_paths = [name.decode("utf-8") for name in changed.split(b"\0") if name]
    # This tracked placeholder is deliberately replaced by the existing production
    # workflow. Never write its private contents into a diagnostic diff, including
    # when an unapproved change causes verification to fail.
    patch = subprocess.check_output(["git", "-C", str(app), "diff", "HEAD", "--binary", "--", ".",
                                     f":(exclude){GENERATED_CALENDAR_CONFIG}"])
    (evidence / f"source-diff-{phase}.patch").write_bytes(patch)
    allowed = {GENERATED_CALENDAR_CONFIG} if allow_calendar_config else set()
    require(not (set(changed_paths) - allowed),
            "The build changed tracked app source; inspect the saved source diff (private configuration omitted).")
    require(not patch, "The build changed tracked app source; inspect the saved source diff.")
    result = {"commit": commit, "inputSha256": inputs, "lockedInputsUnchanged": True,
              "inputGitBlobs": blobs, "trackedConfigurationChanges": changed_paths,
              "privateConfigurationContentsOmitted": GENERATED_CALENDAR_CONFIG,
              "trackedDiffSha256": hashlib.sha256(patch).hexdigest(), "gitStatus": status}
    write_json(evidence / f"source-{phase}.json", result)
    return result


def sdk_identity(app, sdk, arch, evidence, phase):
    report = evidence / f"sdk-{phase}.json"
    run_logged([sys.executable, app / "tool/ci/windows_sdk.py", "verify", "--sdk", sdk,
                "--arch", arch, "--output", report], app, evidence / f"sdk-{phase}.log")
    value = read_json(report)
    expected = value.get("engineDllSha256")
    require(isinstance(expected, str) and re.fullmatch(r"[0-9a-f]{64}", expected),
            "Production SDK verifier did not return a pinned engine DLL SHA-256.")
    pin = read_json(app / ".github/otzaria-sdk.json")
    require(value.get("frameworkRevision") == pin["revision"]
            and value.get("compatibilityEngineVersion") == pin["engineRevision"],
            "Production SDK evidence differs from the committed framework pin.")
    if os.environ.get("PATCHED_FLUTTER_DLL_SHA256"):
        require(os.environ["PATCHED_FLUTTER_DLL_SHA256"] == expected,
                "Production engine action and SDK verifier selected different DLL hashes.")
    return value


def prepare_and_build(app, sdk, arch, evidence):
    flutter, dart = sdk / "bin/flutter.bat", sdk / "bin/dart.bat"
    os.environ.update({"OTZARIA_APP_ROOT": str(app), "OTZARIA_EVIDENCE": str(evidence),
                       "FLUTTER_HOST_ARCH": arch, "FLUTTER_WINDOWING": "false", "FLUTTER_WINDOWS": "true"})
    run = lambda name, command, timeout=1200: run_logged(command, app, evidence / name, timeout=timeout)
    rust = run("rust-version.log", ["rustc", "--version", "--verbose"]).decode("utf-8-sig")
    require(re.search(r"(?m)^release: 1\.99\.0\s*$", rust)
            and re.search(rf"(?m)^host: {RUST_HOST[arch]}\s*$", rust), "Use the validated native Rust 1.99.0 toolchain.")
    run("cargo-version.log", ["cargo", "--version"])
    run("pub-get.log", [flutter, "pub", "get", "--enforce-lockfile"])
    record_source(app, evidence, "after-pub")
    git_exe = Path(shutil.which("git") or "")
    bash = next((parent / "bin/bash.exe" for parent in git_exe.parents
                 if (parent / "bin/bash.exe").is_file()), None)
    require(bash is not None, "Git for Windows Bash is needed by the existing dependency helpers.")
    os.environ["OTZARIA_SQLITE_BASH"] = str(bash)
    os.environ["OTZARIA_ASSET_BASH"] = str(bash)
    run("prepare-sqlite.log", [sys.executable, app / "tool/ci/prepare_sqlite.py"])
    run("prepare-native.log", [sys.executable, app / "tool/ci/prepare_native_build_dependencies.py",
                              "--platform", "windows", "--arch", arch, "--mode", "release", "--with-sentry"])
    run("settings-index.log", [dart, "run", "tool/generate_search_index.dart"])
    run("settings-l10n.log", [dart, "run", "tool/generate_settings_l10n.dart"])
    run("prepare-vcredist.log", ["pwsh", "-NoProfile", "-Command", VC_RUNTIME_SCRIPT])
    run("app-build.log", [flutter, "build", "windows", "--release", "--no-pub",
                          f"--dart-define=OTZARIA_BUILD_COMMIT={git(app, 'rev-parse', 'HEAD')}"], timeout=3000)


VC_RUNTIME_SCRIPT = r"""
$ErrorActionPreference = 'Stop'
$arch = $env:FLUTTER_HOST_ARCH
if ($arch -eq 'x64') {
    $url = 'https://download.visualstudio.microsoft.com/download/pr/ebdab8e5-1d7b-4d9f-a11b-cbb1720c3b12/843068991DAAA1F73AD9F6239BCE4D0F6A07A51F18C37EA2A867E9BECA71295C/VC_redist.x64.exe'
    $installer = Join-Path $env:RUNNER_TEMP 'otzaria-vc-redist-x64.exe'
    Invoke-WebRequest -Uri $url -OutFile $installer
    $expected = '843068991daaa1f73ad9f6239bce4d0f6a07a51f18c37ea2a867e9beca71295c'
    if ((Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash.ToLowerInvariant() -cne $expected) {
        throw 'The pinned VC++ Redistributable checksum differs.'
    }
    $process = Start-Process -FilePath $installer -ArgumentList '/install','/quiet','/norestart' -Wait -PassThru
    if ($process.ExitCode -notin @(0, 1638, 3010)) { throw "VC runtime install failed: $($process.ExitCode)" }
    $version = (Get-Item (Join-Path $env:SystemRoot 'System32\msvcp140.dll')).VersionInfo.FileVersionRaw
    if ($version -lt [version]'14.51.36247.0') { throw "VC++ runtime is older than the app CI minimum: $version" }
}
& (Join-Path $env:OTZARIA_APP_ROOT 'tool/windows/stage_vc_runtime.ps1') -Arch $arch `
    -Destination (Join-Path $env:OTZARIA_APP_ROOT "installer\vcredist\$arch") `
    -Evidence (Join-Path $env:OTZARIA_EVIDENCE 'vcredist.json')
"""


def inspect_pe(path, arch):
    with path.open("rb") as stream:
        header = stream.read(64)
        require(len(header) == 64 and header[:2] == b"MZ", f"Missing DOS header: {path.name}")
        offset = struct.unpack_from("<I", header, 60)[0]
        require(64 <= offset <= 1024 * 1024, f"Invalid PE header offset: {path.name}")
        stream.seek(offset)
        pe = stream.read(6)
    require(len(pe) == 6 and pe[:4] == b"PE\0\0", f"Missing PE header: {path.name}")
    machine = struct.unpack_from("<H", pe, 4)[0]
    # ARM64X supports classic ARM64; standalone ARM64EC uses a different ABI.
    allowed = {0x8664} if arch == "x64" else {0xAA64, 0xA64E}
    return {"machine": f"0x{machine:04x}", "architecture": PE_NAMES.get(machine, "unknown"),
            "compatibleWithTarget": machine in allowed}


def inventory_release(app, release, arch, evidence):
    inventory = {}
    errors = []
    for path in sorted(release.rglob("*")):
        require(not path.is_symlink() and path.resolve().is_relative_to(release), "Release bundle contains a symbolic entry.")
        if path.is_file():
            item = {"sha256": digest(path), "bytes": path.stat().st_size}
            if path.suffix.lower() in (".exe", ".dll"):
                try:
                    item["pe"] = inspect_pe(path, arch)
                    if not item["pe"]["compatibleWithTarget"]:
                        errors.append(f"{path.relative_to(release)}: PE machine {item['pe']['machine']} differs from {arch}")
                except ValueError as error:
                    item["peError"] = str(error)
                    errors.append(str(error))
            inventory[path.relative_to(release).as_posix()] = item
    write_json(evidence / "release-files.json", inventory)
    native_root = app / "build/native_assets/windows"
    native_assets = {}
    for source in sorted(native_root.rglob("*")):
        if source.is_file() and source.suffix.lower() in (".dll", ".exe"):
            relative = source.relative_to(native_root).as_posix()
            bundled = inventory.get(relative)
            source_sha = digest(source)
            if not bundled or bundled["sha256"] != source_sha:
                errors.append(f"Active native asset was not bundled intact: {relative}")
            native_assets[relative] = {"sourceSha256": source_sha, "bundled": bundled}
    if not native_assets:
        errors.append("The expected Windows Rust/native asset outputs were not found.")
    write_json(evidence / "native-assets.json", native_assets)
    write_json(evidence / "bundle-architecture-check.json", {"architecture": arch, "passed": not errors, "errors": errors})
    require(not errors, "Release bundle validation failed; inspect bundle-architecture-check.json and release-files.json.")
    return inventory, native_assets


def find_import_linker(app, evidence, run):
    build_dir = app / "build/windows/arm64"
    cache = build_dir / "CMakeCache.txt"

    def selected(value, source):
        tool = Path(value.strip().strip('"'))
        require(tool.is_absolute() and tool.name.lower() == "link.exe" and tool.is_file(),
                f"The explicit MSVC linker is unavailable: {source}: {value}")
        return {"path": str(tool.resolve()), "sha256": digest(tool), "source": source,
                "cmakeCacheSha256": digest(cache)}

    entries = [line for line in cache.read_text(encoding="utf-8-sig").splitlines()
               if re.match(r"\s*CMAKE_LINKER(?=[:=\s]|$)", line)]
    require(len(entries) <= 1, "CMakeCache contains multiple CMAKE_LINKER entries.")
    if entries:
        entry = re.fullmatch(r"CMAKE_LINKER:[A-Z_]+=(.*)", entries[0])
        require(entry is not None, "CMakeCache contains a malformed CMAKE_LINKER entry.")
        return selected(entry[1], "CMakeCache.txt:CMAKE_LINKER")
    # Visual Studio generators may keep the exact compiler tools in this file instead.
    for config in sorted(build_dir.glob("CMakeFiles/*/CMakeCXXCompiler.cmake")):
        contents = config.read_text(encoding="utf-8-sig")
        for key in ("CMAKE_LINKER", "CMAKE_CXX_COMPILER"):
            values = re.findall(rf'(?m)^set\({key} "([^"\r\n]*)"\)', contents)
            require(len(values) <= 1, f"Multiple {key} entries in {config.name}.")
            if values:
                value = values[0] if key == "CMAKE_LINKER" else str(Path(values[0]).with_name("link.exe"))
                if key == "CMAKE_LINKER" or Path(value).is_file():
                    return selected(value, f"{config.relative_to(build_dir).as_posix()}:{key}")
    # Use the installed Microsoft tool if CMake recorded neither absolute tool path.
    locators = [Path(found)] if (found := shutil.which("vswhere.exe")) else []
    for name in ("ProgramFiles(x86)", "ProgramFiles", "ProgramW6432"):
        if os.environ.get(name):
            locators.append(Path(os.environ[name]) / "Microsoft Visual Studio/Installer/vswhere.exe")
    vswhere = next((path for path in locators if path.is_file()), None)
    require(vswhere is not None, "CMake did not record its linker and Microsoft's vswhere.exe was not found.")
    raw = run("runtime-imports-vswhere.log", [vswhere, "-all", "-products", "*", "-prerelease",
                                           "-format", "json", "-utf8"], timeout=60)
    installations = json.loads(raw.decode("utf-8-sig"))
    require(isinstance(installations, list), "vswhere did not return an installation list.")
    for installation in installations:
        root = Path(installation["installationPath"]) / "VC/Tools/MSVC"
        versions = sorted((path for path in root.glob("*") if path.is_dir()
                           and re.fullmatch(r"\d+(?:\.\d+)+", path.name)),
                          key=lambda path: tuple(map(int, path.name.split("."))), reverse=True)
        for version in versions:
            for host, target in (("Hostarm64", "arm64"), ("Hostx64", "arm64"), ("Hostx64", "x64")):
                tool = version / "bin" / host / target / "link.exe"
                if tool.is_file():
                    return selected(str(tool), f"vswhere:{installation['installationPath']}")
    raise ValueError("No installed MSVC link.exe was found for the ARM64 import check.")


def parse_msvc_imports(raw, binary):
    text = raw.decode("utf-8-sig")
    dumps = re.findall(r"(?m)^Dump of file ([^\r\n]+)\r?$", text)
    require(re.search(r"(?m)^Microsoft \(R\) COFF/PE Dumper Version \S+", text)
            and len(dumps) == 1 and Path(dumps[0].strip().strip('"')).resolve() == binary.resolve()
            and re.search(r"(?m)^File Type: (?:DLL|EXECUTABLE IMAGE)\r?$", text)
            and re.search(r"(?m)^\s*Summary\s*$", text),
            f"Unrecognized or incomplete Microsoft /IMPORTS output for {binary.name}.")
    modules = sorted(set(name.lower() for name in re.findall(r"(?im)^[ \t]+(\S+\.dll)[ \t]*\r?$", text)))
    # /IMPORTS reports ordinary and delay imports; inspect the raw text as well
    # so an unexpected module-line format cannot hide the specifically omitted DLL.
    return modules, "vcruntime140_1.dll" in text.lower()


def verify_arm64_runtime_imports(app, release, inventory, evidence, run):
    result = {"schemaVersion": 1, "architecture": "arm64", "omittedRuntime": "vcruntime140_1.dll",
              "method": "Microsoft link /dump /imports (ordinary and delay-loaded imports)",
              "passed": False, "files": {}}
    report = evidence / "arm64-runtime-imports.json"
    (evidence / "runtime-imports").mkdir(parents=True, exist_ok=True)
    try:
        result["tool"] = find_import_linker(app, evidence, run)
        for index, (relative, item) in enumerate(inventory.items()):
            if "pe" not in item:
                continue
            binary = release / relative
            require(digest(binary) == item["sha256"], f"PE changed before import inspection: {relative}")
            log = f"runtime-imports/{index:03d}-{binary.name}.log"
            raw = run(log, [result["tool"]["path"], "/dump", "/imports", binary], timeout=60)
            modules, omitted_module_seen = parse_msvc_imports(raw, binary)
            result["files"][relative] = {"sha256": item["sha256"], "modules": modules,
                                         "rawLog": log, "rawLogSha256": hashlib.sha256(raw).hexdigest()}
            require(not omitted_module_seen, f"ARM64 PE still imports the omitted x64 runtime: {relative}")
        require("flutter_windows.dll" in result["files"].get("otzaria.exe", {}).get("modules", []),
                "The import parser did not find otzaria.exe's required flutter_windows.dll dependency.")
        result["passed"] = True
    except Exception as error:
        result["error"] = str(error)
        raise
    finally:
        write_json(report, result)
    return {"passed": True, "checkedFiles": len(result["files"]), "omittedRuntime": result["omittedRuntime"],
            "evidenceFile": report.name, "evidenceSha256": digest(report)}


def verify_imports_are_shipped(release, inventory, evidence, system_directory):
    modules = {}
    for relative, item in inventory.items():
        if "pe" not in item:
            continue
        data = (release / relative).read_bytes()
        require(hashlib.sha256(data).hexdigest() == item["sha256"], f"PE changed before import inspection: {relative}")
        try:
            modules[relative] = windows_pe_imports.imported_modules(data)
        except (ValueError, KeyError, struct.error) as error:
            raise ValueError(f"The import table of {relative} cannot be read: {error}") from None
    missing = windows_pe_imports.unsatisfied_imports(modules, inventory, lambda name: (system_directory / name).is_file())
    report = evidence / "release-imports.json"
    write_json(report, {"schemaVersion": 1, "passed": not missing, "missing": missing, "files": modules})
    require(not missing, "The Release tree lacks DLLs that a user's machine may not have: " + "; ".join(
        f"{path} needs {', '.join(names)}" for path, names in missing.items()))
    return {"passed": True, "checkedFiles": len(modules), "evidenceFile": report.name, "evidenceSha256": digest(report)}


def validate_bundle(app, sdk, arch, evidence, sdk_report):
    release = (app / f"build/windows/{arch}/runner/Release").resolve()
    require(release.is_dir(), f"The {arch} Release directory is missing.")
    copies = {
        "sdk": sdk / f"bin/cache/artifacts/engine/windows-{arch}-release/flutter_windows.dll",
        "ephemeral": app / "windows/flutter/ephemeral/flutter_windows.dll",
        "release": release / "flutter_windows.dll",
    }
    hashes = {key: digest(path) for key, path in copies.items()}
    require(set(hashes.values()) == {sdk_report["engineDllSha256"]},
            "SDK, ephemeral and bundled engine DLLs must match the permanent release pin.")
    aot = release / "data/app.so"
    with aot.open("rb") as stream:
        header = stream.read(20)
    expected_machine = 62 if arch == "x64" else 183
    require(len(header) == 20 and header[:6] == b"\x7fELF\x02\x01"
            and struct.unpack_from("<H", header, 18)[0] == expected_machine,
            "The AOT snapshot is not the expected native ELF64 architecture.")
    icu = release / "data/icudtl.dat"
    require(icu.is_file() and icu.stat().st_size > 0, "The Release bundle lacks ICU data.")
    inventory, native_assets = inventory_release(app, release, arch, evidence)
    require("otzaria.exe" in inventory and "flutter_windows.dll" in inventory,
            "The application executable or engine is absent from the Release bundle.")
    staged_root = app / f"installer/vcredist/{arch}"
    staged = {p.name: digest(p) for p in sorted(staged_root.glob("*.dll"))}
    require("msvcp140.dll" in staged and "vcruntime140.dll" in staged,
            "Required staged Microsoft VC runtimes were not found.")
    require(("vcruntime140_1.dll" in staged) == (arch == "x64"),
            "The FH4 vcruntime140_1.dll must be included for x64 only.")
    for name, expected in staged.items():
        require(inventory.get(name, {}).get("sha256") == expected,
                f"A staged VC runtime was not bundled intact: {name}")
    write_json(evidence / "staged-vc-runtime.json", staged)
    shipped_imports = verify_imports_are_shipped(release, inventory, evidence, Path(os.environ["SystemRoot"]) / "System32")
    run = lambda name, command, timeout=1200: run_logged(command, app, evidence / name, timeout=timeout)
    imports = (verify_arm64_runtime_imports(app, release, inventory, evidence, run)
               if arch == "arm64" else {"applicable": False, "reason": "x64 includes vcruntime140_1.dll"})
    result = {"engineDllSha256": hashes, "files": len(inventory), "nativeAssets": len(native_assets),
              "aot": {"sha256": digest(aot), "elfMachine": expected_machine},
              "icuSha256": digest(icu), "stagedRuntimeCount": len(staged), "imports": shipped_imports,
              "arm64RuntimeImports": imports}
    return release, inventory, result


def package_bundle(release, inventory, destination, arch, commit):
    destination.mkdir(parents=True, exist_ok=True)
    archive = destination / f"otzaria-{commit[:12]}-windows-{arch}-permanent-sdk.zip"
    require(not archive.exists(), "Refusing to replace an existing integration package.")
    with zipfile.ZipFile(archive, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=1, allowZip64=True) as zipped:
        for relative in inventory:
            path = release / relative
            require(digest(path) == inventory[relative]["sha256"], f"Bundle changed during packaging: {relative}")
            zipped.write(path, relative)
    with zipfile.ZipFile(archive) as zipped:
        require(zipped.testzip() is None, "The generated integration ZIP failed its CRC check.")
        require(set(zipped.namelist()) == set(inventory), "The ZIP does not contain exactly the verified bundle.")
        for relative, item in inventory.items():
            with zipped.open(relative) as stream:
                require(hashlib.file_digest(stream, "sha256").hexdigest() == item["sha256"],
                        f"The ZIP changed a verified file: {relative}")
    sha = digest(archive)
    (destination / f"{archive.name}.sha256").write_text(f"{sha}  {archive.name}\n", encoding="utf-8")
    (destination / "READ-ME.txt").write_text(
        "Otzaria Windows Release integration build\n\n"
        f"App source: {commit}\nArchitecture: {arch}\n"
        "Built with the regular setup-flutter and patched-flutter-engine actions,\n"
        "using the pinned permanent SDK release. The complete generated Release\n"
        "directory is included. Keep all extracted files together.\n\n"
        "Fully exit any running Otzaria instance before opening this build.\n"
        "Without portable.marker, this app uses the existing %APPDATA%\\otzaria\n"
        "profile and single-instance lock. It is not an isolated test profile.\n"
        "This is an application build, not a full library/content installer.\n"
        "The CI job verifies compilation, native architecture and engine identity;\n"
        "it does not claim to have exercised the Otzaria UI.\n", encoding="utf-8")
    return {"file": archive.name, "bytes": archive.stat().st_size, "sha256": sha}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--arch", required=True, choices=tuple(RUST_HOST))
    parser.add_argument("--project-root", type=Path, default=Path.cwd())
    parser.add_argument("--evidence", required=True, type=Path)
    parser.add_argument("--build", action="store_true", help="Prepare and compile the real app before verification.")
    parser.add_argument("--expected-app-commit", help="Exact app commit for --build; defaults to GITHUB_SHA.")
    parser.add_argument("--package-dir", type=Path, help="Optionally package the entire verified Release directory.")
    parser.add_argument("--allow-generated-calendar-credentials", action="store_true",
                        help="Allow only the existing production calendar configuration step's tracked placeholder replacement.")
    args = parser.parse_args()
    app, evidence = args.project_root.resolve(), args.evidence.resolve()
    evidence.mkdir(parents=True, exist_ok=True)
    try:
        require(os.name == "nt" and sys.version_info >= (3, 11), "Run on Windows with Python 3.11 or newer.")
        require(args.expected_app_commit is None or args.build, "--expected-app-commit requires --build.")
        require(not (args.build and args.allow_generated_calendar_credentials),
                "The clean integration build must not use the production credential exception.")
        require(os.environ.get("FLUTTER_ROOT"), "The production setup action must export FLUTTER_ROOT.")
        sdk = Path(os.environ["FLUTTER_ROOT"]).resolve()
        before = record_source(app, evidence, "before", pristine=args.build,
                               allow_calendar_config=args.allow_generated_calendar_credentials)
        sdk_before = sdk_identity(app, sdk, args.arch, evidence, "before")
        expected_commit = None
        if args.build:
            expected_commit = verify_expected_app_commit(before["commit"], args.expected_app_commit)
            try:
                prepare_and_build(app, sdk, args.arch, evidence)
            finally:
                record_source(app, evidence, "after-build")
        after = record_source(app, evidence, "after", allow_calendar_config=args.allow_generated_calendar_credentials)
        require(after["commit"] == before["commit"] and after["inputSha256"] == before["inputSha256"],
                "App source or locked inputs changed during the integration build.")
        sdk_after = sdk_identity(app, sdk, args.arch, evidence, "after")
        for key in ("frameworkRevision", "compatibilityEngineVersion", "customEngineSourceCommit", "engineDllSha256"):
            require(sdk_after.get(key) == sdk_before.get(key), f"SDK identity changed during build: {key}")
        release, inventory, bundle = validate_bundle(app, sdk, args.arch, evidence, sdk_after)
        package = (package_bundle(release, inventory, args.package_dir.resolve(), args.arch, after["commit"])
                   if args.package_dir else None)
        result = {"schemaVersion": 1, "passed": True, "architecture": args.arch,
                  "recordedAtUtc": datetime.now(timezone.utc).isoformat(),
                  "workflowRunId": os.environ.get("GITHUB_RUN_ID"), "workflowCommit": os.environ.get("GITHUB_SHA"),
                  "workflowRepository": os.environ.get("GITHUB_REPOSITORY"), "expectedAppCommit": expected_commit,
                  "appCommit": after["commit"], "sdk": sdk_after, "bundle": bundle, "archive": package,
                  "sourceBefore": before, "sourceAfter": after, "appUiTested": False,
                  "sourceIdentityScope": ("Commit with separately generated production calendar configuration"
                                          if after["trackedConfigurationChanges"] else "Unmodified tracked source at the app commit"),
                  "scope": "Real Otzaria Release compilation and bundle integrity with the production SDK/engine actions. Manual UI evidence remains separate.",
                  "contentScope": "Every generated Release file is included; optional library/plugin downloads and production credentials are not staged by this integration workflow."}
        write_json(evidence / "integration-result.json", result)
        print(json.dumps({"passed": True, "architecture": args.arch, "appCommit": after["commit"],
                          "engineDllSha256": bundle["engineDllSha256"], "archive": package}))
        return 0
    except (ValueError, OSError, KeyError, TypeError, subprocess.SubprocessError, zipfile.BadZipFile) as error:
        write_json(evidence / "integration-failure.json", {"passed": False, "error": str(error), "architecture": args.arch})
        print(f"Otzaria Windows integration verification failed: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
