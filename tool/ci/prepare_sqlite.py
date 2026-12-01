#!/usr/bin/env python3
"""Warm the documented SQLite hook cache using the locked package's hashes."""

import argparse
import hashlib
import os
import platform
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[2]


def package_metadata(root, pub_cache):
    lock = (root / "pubspec.lock").read_text(encoding="utf-8")
    block = re.search(r"^  sqlite3:\n((?:[ ]{4,}[^\n]*\n)+)", lock, re.M)
    if block is None:
        raise ValueError("sqlite3 is missing from pubspec.lock")
    version = re.search(r'^    version: "([0-9.]+)"$', block[1], re.M)[1]
    expected = re.search(r'^      sha256: "?([0-9a-f]{64})"?$', block[1], re.M)[1]
    package = pub_cache / "hosted" / "pub.dev" / f"sqlite3-{version}"
    digest = pub_cache / "hosted-hashes" / "pub.dev" / f"sqlite3-{version}.sha256"
    if not package.is_dir() or not digest.is_file():
        subprocess.run(
            [shutil.which("dart.exe" if platform.system() == "Windows" else "dart") or "dart",
             "pub", "cache", "add", "sqlite3", "--version", version],
            check=True,
        )
    if digest.read_text(encoding="utf-8").strip() != expected:
        raise ValueError("sqlite3 package hash differs from pubspec.lock")
    metadata = (package / "lib/src/hook/asset_hashes.dart").read_text(encoding="utf-8")
    tag = re.search(r"const String\? releaseTag = '([^']+)';", metadata)[1]
    if tag != f"sqlite3-{version}":
        raise ValueError("sqlite3 release tag differs from pubspec.lock")
    hashes = dict(re.findall(r"'([^']+)': '([0-9a-f]{64})'", metadata))
    if not hashes:
        raise ValueError("sqlite3 package has no binary hashes")
    return tag, hashes


def host_target():
    operating_system = {"Darwin": "macos", "Linux": "linux", "Windows": "windows"}[
        platform.system()
    ]
    architecture = {
        "x64": "x64", "x86_64": "x64", "amd64": "x64",
        "arm64": "arm64", "aarch64": "arm64"
    }[(os.environ.get("RUNNER_ARCH") or platform.machine()).lower()]
    return operating_system, architecture


def asset_names(operating_system, architecture):
    extension = {
        "windows": "dll", "macos": "dylib", "linux": "so",
        "ios": "dylib", "ios_sim": "dylib", "android": "so",
    }[operating_system]
    prefix = "" if operating_system == "windows" else "lib"
    return (f"{prefix}sqlite3.{architecture}.{operating_system}.{extension}",
            f"{prefix}sqlite3.{extension}")


def prepare(root, tag, hashes, operating_system, architecture):
    filename, library_name = asset_names(operating_system, architecture)
    expected = hashes[filename]
    directory = (
        root / ".dart_tool/hooks_runner/shared/sqlite3/build" / f"download-{expected[:8]}"
    )
    target = directory / library_name
    if target.is_file() and hashlib.sha256(target.read_bytes()).hexdigest() == expected:
        if platform.system() != "Windows":
            target.chmod(0o644)
        return target
    directory.mkdir(parents=True, exist_ok=True)
    descriptor, temporary = tempfile.mkstemp(prefix="download-", dir=directory)
    os.close(descriptor)
    temporary = Path(temporary)
    try:
        subprocess.run(
            [os.environ.get("OTZARIA_SQLITE_BASH") or shutil.which("bash") or "bash",
             "tool/release/download_release_asset.sh",
             f"https://github.com/simolus3/sqlite3.dart/releases/download/{tag}/{filename}",
             str(temporary)],
            check=True,
            cwd=ROOT,
        )
        if hashlib.sha256(temporary.read_bytes()).hexdigest() != expected:
            raise ValueError(f"SHA-256 mismatch for {filename}")
        # Flutter preserves this mode when copying the library into the bundle.
        if platform.system() != "Windows":
            temporary.chmod(0o644)
        temporary.replace(target)
    finally:
        temporary.unlink(missing_ok=True)
    return target


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--project-root", type=Path, default=ROOT,
        help="read the lockfile and warm the hook cache in this project",
    )
    parser.add_argument(
        "--target", action="append", default=[], metavar="OS-ARCH",
        help="also warm a locked target, e.g. android-x64 (repeatable)",
    )
    parser.add_argument(
        "--ios-simulator", action="store_true",
        help="also warm the iOS Simulator binary matching this macOS host",
    )
    args = parser.parse_args(argv)
    operating_system, architecture = host_target()
    if args.ios_simulator and operating_system != "macos":
        parser.error("--ios-simulator requires a macOS host")
    targets = [(operating_system, architecture)]
    if args.ios_simulator:
        targets.append(("ios_sim", architecture))
    for target in args.target:
        parts = target.split("-")
        if len(parts) != 2 or not all(parts):
            parser.error(f"invalid target {target!r}; expected OS-ARCH")
        targets.append(tuple(parts))
    targets = list(dict.fromkeys(targets))

    if "PUB_CACHE" in os.environ:
        pub_cache = Path(os.environ["PUB_CACHE"])
    elif platform.system() == "Windows":
        pub_cache = Path(os.environ["LOCALAPPDATA"]) / "Pub/Cache"
    else:
        pub_cache = Path.home() / ".pub-cache"
    project_root = args.project_root.resolve()
    tag, hashes = package_metadata(project_root, pub_cache)
    for target_platform in targets:
        try:
            filename, _ = asset_names(*target_platform)
        except KeyError:
            parser.error(f"unsupported target platform: {target_platform[0]}")
        if filename not in hashes:
            parser.error(f"{filename} is not published by the locked {tag} package")
    for target_platform in targets:
        target = prepare(project_root, tag, hashes, *target_platform)
        print(f"SQLite hook cache verified: {target}")


if __name__ == "__main__":
    main()
