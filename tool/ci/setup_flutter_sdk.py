"""Install the pinned Flutter fork in an isolated, verified CI cache directory."""

import argparse
import importlib.util
import json
import os
from pathlib import Path
import re
import subprocess


ROOT = Path(__file__).resolve().parents[2]
MANIFEST = ROOT / ".github/otzaria-sdk.json"
REPOSITORY = "https://github.com/palmoni5/flutter.git"
UPSTREAM_REPOSITORY = "https://github.com/flutter/flutter.git"
OS_NAMES = {"Windows": "windows", "Linux": "linux", "macOS": "macos"}
ARCH_NAMES = {"X64": "x64", "ARM64": "arm64"}


def windows_native():
    spec = importlib.util.spec_from_file_location("otzaria_windows_sdk", Path(__file__).with_name("windows_sdk.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def read_json(path):
    return json.loads(Path(path).read_text(encoding="utf-8-sig"))


def load_manifest(path, requested_version):
    manifest = read_json(path)
    if manifest.get("schemaVersion") != 1 or manifest.get("status") != "verified":
        raise ValueError("The custom Flutter SDK pin is not verified; a provisional pin cannot be installed.")
    if manifest.get("repository") != REPOSITORY:
        raise ValueError("The Flutter SDK must come from palmoni5/flutter.")
    version = manifest.get("baseVersion", "")
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version) or requested_version != version:
        raise ValueError("flutter-version must equal the exact baseVersion in the SDK manifest.")
    for key in ("baseRevision", "revision", "engineRevision"):
        if not re.fullmatch(r"[a-f0-9]{40}", manifest.get(key, "")):
            raise ValueError(f"{key} must be a complete, lowercase Git revision.")
    return manifest


def plan_install(manifest, cache, suffix, environment):
    if cache not in ("true", "false"):
        raise ValueError("cache must be 'true' or 'false'.")
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]{0,79}", suffix):
        raise ValueError("cache-suffix must be a short path-free identifier.")
    system = OS_NAMES.get(environment.get("RUNNER_OS"))
    arch = ARCH_NAMES.get(environment.get("RUNNER_ARCH"))
    if not system or not arch:
        raise ValueError("A supported native runner OS and architecture are required.")
    variable = "RUNNER_TOOL_CACHE" if cache == "true" else "RUNNER_TEMP"
    parent = environment.get(variable)
    if not parent:
        raise ValueError(f"{variable} is required for an isolated SDK installation.")
    key = f"otzaria-flutter-v1-{system}-{arch}-{manifest['revision']}-{suffix}"
    directory = Path(parent).resolve() / "otzaria-flutter-sdk" / key
    if system == "windows":
        native = windows_native().load_contract(manifest)["architectures"][arch]
        sha = native["sdkArchive"]["sha256"]
        key = f"otzaria-flutter-v2-windows-{arch}-{manifest['revision']}-{sha}-{suffix}"
        directory = Path(parent).resolve() / "otzaria-flutter-sdk" / f"win-{arch}-{sha[:16]}-{suffix}"
    pub_cache = environment.get("PUB_CACHE")
    if not pub_cache:
        pub_cache = (str(Path(environment["LOCALAPPDATA"]) / "Pub/Cache") if system == "windows"
                     else str(Path.home() / ".pub-cache"))
    return {
        "os": system,
        "arch": arch,
        "cache": cache,
        "cache_suffix": suffix,
        "cache_path": str(directory),
        "sdk_path": str(directory / "flutter"),
        "sdk_cache_key": key,
        "pub_cache_path": str(Path(pub_cache).resolve()),
        "pub_cache_key": f"otzaria-flutter-pub-v1-{system}-{arch}-{manifest['revision']}",
        "manifest": manifest,
    }


def run(arguments, cwd=None, environment=None, check=True):
    return subprocess.run(arguments, cwd=cwd, env=environment, check=check,
                          text=True, encoding="utf-8", stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def git(directory, *arguments, check=True):
    return run(["git", "-c", f"safe.directory={directory}", "-c", "core.longpaths=true",
                "-C", str(directory), *arguments], check=check)


def require_clean_source(sdk, manifest, require_head):
    head = git(sdk, "rev-parse", "--verify", "HEAD", check=False)
    if head.returncode:
        if require_head:
            raise ValueError("The cached SDK has no checked-out revision.")
        return False
    if head.stdout.strip() != manifest["revision"]:
        raise ValueError("The managed SDK checkout has a different HEAD; it will not be reset.")
    if git(sdk, "status", "--porcelain", "--untracked-files=no").stdout.strip():
        raise ValueError("The managed SDK has tracked modifications; it will not be reset or cleaned.")
    engine = (sdk / "bin/internal/engine.version").read_text(encoding="utf-8").strip()
    if engine != manifest["engineRevision"]:
        raise ValueError("The SDK engine.version does not match the manifest.")
    return True


def prepare_sources(plan):
    manifest = plan["manifest"]
    directory = Path(plan["cache_path"])
    sdk = Path(plan["sdk_path"])
    marker = directory / "installation.json"
    identity = {key: manifest[key] for key in ("repository", "revision", "baseVersion", "baseRevision", "engineRevision")}
    identity.update(schemaVersion=1, os=plan["os"], arch=plan["arch"], cacheSuffix=plan["cache_suffix"])
    if directory.is_symlink() or sdk.is_symlink() or (sdk / ".git").is_symlink() or marker.is_symlink():
        raise ValueError("The managed SDK path may not redirect to another installation.")
    existing = marker.exists()
    if existing:
        record = read_json(marker)
        if record.get("identity") != identity or record.get("state") not in ("initializing", "ready"):
            raise ValueError("The SDK cache ownership marker does not match this installation.")
    else:
        if directory.exists() and any(directory.iterdir()):
            raise ValueError("Refusing to modify an existing SDK directory without a matching ownership marker.")
        directory.mkdir(parents=True, exist_ok=True)
        record = {"identity": identity, "state": "initializing"}
        marker.write_text(json.dumps(record) + "\n", encoding="utf-8")

    if not (sdk / ".git").exists():
        if sdk.exists() and any(sdk.iterdir()):
            raise ValueError("Refusing to initialize Git over an existing SDK directory.")
        sdk.mkdir(exist_ok=True)
        git(sdk, "init", "--quiet")
        git(sdk, "config", "core.autocrlf", "false")
        git(sdk, "config", "core.eol", "lf")
        git(sdk, "config", "core.longpaths", "true")
        if plan["os"] == "windows":
            git(sdk, "config", "core.symlinks", "false")
        git(sdk, "remote", "add", "origin", manifest["repository"])
    if git(sdk, "config", "--get", "remote.origin.url").stdout.strip() != manifest["repository"]:
        raise ValueError("The managed SDK origin differs from the pinned repository.")
    has_head = require_clean_source(sdk, manifest, require_head=record["state"] == "ready")
    git(sdk, "fetch", "--no-tags", "--depth=64", "origin", manifest["revision"])
    tag = f"refs/tags/{manifest['baseVersion']}"
    git(sdk, "fetch", "--no-tags", "--depth=1", UPSTREAM_REPOSITORY, f"+{tag}:{tag}")
    if git(sdk, "rev-parse", f"{tag}^{{commit}}").stdout.strip() != manifest["baseRevision"]:
        raise ValueError("The remote Flutter base tag moved away from the verified base revision.")
    if git(sdk, "merge-base", "--is-ancestor", manifest["baseRevision"], manifest["revision"], check=False).returncode:
        raise ValueError("The pinned SDK revision is not based on the verified Flutter release.")
    if not has_head:
        git(sdk, "checkout", "--detach", manifest["revision"])
    require_clean_source(sdk, manifest, require_head=True)
    return marker, record


def bootstrap_sdk(plan, environment):
    sdk = Path(plan["sdk_path"])
    flutter = sdk / ("bin/flutter.bat" if plan["os"] == "windows" else "bin/flutter")
    dart = sdk / ("bin/cache/dart-sdk/bin/dart.exe" if plan["os"] == "windows" else "bin/cache/dart-sdk/bin/dart")
    version = run([str(flutter), "--version", "--machine"], cwd=sdk, environment=environment)
    start = version.stdout.find("{")
    if start < 0:
        raise ValueError("Flutter did not emit its machine-readable version after bootstrap.")
    metadata = json.loads(version.stdout[start:])
    dart_result = run([str(dart), "--version"], cwd=sdk, environment=environment)
    dart_version = dart_result.stdout + dart_result.stderr
    return metadata, dart_version


def install(plan, environment, bootstrap=bootstrap_sdk):
    native = windows_native() if plan["os"] == "windows" else None
    marker, record = native.prepare(plan) if native else prepare_sources(plan)
    git_config = native.sdk_git_config(plan["sdk_path"], environment) if native else {}
    child_env = {**environment, **git_config, "CI": "true", "FLUTTER_ROOT": plan["sdk_path"], "PUB_CACHE": plan["pub_cache_path"]}
    if plan["os"] == "windows":
        child_env["FLUTTER_HOST_ARCH"] = plan["arch"]
        child_env.update(FLUTTER_WINDOWS="true", FLUTTER_WINDOWING="false")
    version, dart_version = bootstrap(plan, child_env)
    manifest = plan["manifest"]
    if version.get("frameworkRevision") != manifest["revision"] or version.get("engineRevision") != manifest["engineRevision"]:
        raise ValueError("The running Flutter SDK does not match its pinned framework and engine revisions.")
    actual_version = version.get("frameworkVersion", "")
    if not re.fullmatch(r"[A-Za-z0-9_.+\-]+", actual_version):
        raise ValueError("Flutter emitted an invalid version label.")
    if not re.search(rf"\b{plan['os']}_{plan['arch']}\b", dart_version):
        raise ValueError(f"Expected native Dart {plan['os']}_{plan['arch']}; got {dart_version.strip()}")
    require_clean_source(Path(plan["sdk_path"]), manifest, require_head=True)
    if native:
        if version.get("dartSdkVersion") != manifest["dartSdkVersion"] or Path(version.get("flutterRoot", "")).resolve() != Path(plan["sdk_path"]):
            raise ValueError("The running Windows SDK root or Dart version differs from the selected archive.")
        record["native"] = native.verify(Path(plan["sdk_path"]), plan["arch"], runtime=False)
    record["state"] = "ready"
    marker.write_text(json.dumps(record) + "\n", encoding="utf-8")
    values = {
        **git_config,
        "FLUTTER_ROOT": plan["sdk_path"],
        "PUB_CACHE": plan["pub_cache_path"],
        "OTZARIA_FLUTTER_VERSION": actual_version,
        "OTZARIA_FLUTTER_REVISION": manifest["revision"],
        "OTZARIA_FLUTTER_ENGINE_REVISION": manifest["engineRevision"],
    }
    if native:
        values.update(FLUTTER_HOST_ARCH=plan["arch"], FLUTTER_WINDOWS="true", FLUTTER_WINDOWING="false",
                      OTZARIA_CUSTOM_ENGINE_SOURCE=record["native"]["customEngineSourceCommit"],
                      OTZARIA_CUSTOM_ENGINE_DLL_SHA256=record["native"]["engineDllSha256"])
    return values


def append_values(path, values):
    if not path:
        raise ValueError("The GitHub Actions output destination is missing.")
    with Path(path).open("a", encoding="utf-8", newline="\n") as output:
        for key, value in values.items():
            if "\n" in str(value) or "\r" in str(value):
                raise ValueError("Multiline values are not valid setup outputs.")
            output.write(f"{key}={value}\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("plan", "install"))
    args = parser.parse_args()
    try:
        manifest = load_manifest(MANIFEST, os.environ.get("OTZARIA_REQUESTED_FLUTTER_VERSION"))
        plan = plan_install(manifest, os.environ.get("OTZARIA_FLUTTER_CACHE", "true"),
                            os.environ.get("OTZARIA_FLUTTER_CACHE_SUFFIX", "framework"), os.environ)
        if args.command == "plan":
            outputs = {key: plan[key] for key in ("cache_path", "sdk_path", "sdk_cache_key", "pub_cache_path", "pub_cache_key")}
            append_values(os.environ.get("GITHUB_OUTPUT"), outputs)
            print(json.dumps(outputs, indent=2))
        else:
            values = install(plan, os.environ)
            append_values(os.environ.get("GITHUB_ENV"), values)
            with Path(os.environ["GITHUB_PATH"]).open("a", encoding="utf-8", newline="\n") as output:
                for path in (Path(plan["sdk_path"]) / "bin", Path(plan["sdk_path"]) / "bin/cache/dart-sdk/bin", Path(plan["pub_cache_path"]) / "bin"):
                    output.write(f"{path}\n")
            print(json.dumps(values, indent=2))
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        details = error.stderr if isinstance(error, subprocess.CalledProcessError) else str(error)
        parser.exit(1, f"{parser.prog}: {details}\n")


if __name__ == "__main__":
    main()
