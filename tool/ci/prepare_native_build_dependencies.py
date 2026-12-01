#!/usr/bin/env python3
"""Prepare pinned CMake dependencies through the release-asset retry helper."""

import argparse
from dataclasses import dataclass
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
from urllib.parse import urlparse
from urllib.request import url2pathname

ROOT = Path(__file__).resolve().parents[2]
# Windows hashes match the producer's release-asset digests. All five archives
# were also compared byte-for-byte via the release URL and release-assets API.
# The active CMake versions are checked before these pins can be used.
PRINTING_PINS = {
    ("linux", "x64"): ("5200", "0e68e7f0c7619a5b4a91431fad516d665cc52f0c341d701b21aad71a6c6d41d9"),
    ("linux", "arm64"): ("5200", "2a888b49c5474c436da465b223fca1311cf25e542a8070df3d4096f8d6b2df4d"),
    ("windows", "x64"): ("7811", "2e7af12674ac3716cb0e20369bb9fb269ceadfa2f0b0597097a520e6834175a0"),
    ("windows", "arm64"): ("7811", "fa52ad62562a7bbe258c19fbf12adb794af2c204daba52a088ac1315a9968211"),
}
JSON_VERSION = "3.11.3"
JSON_SHA256 = "d6c65aca6b1ed68e7a182f4757257b107ae403032760ed6ef121c9d55e81757d"


@dataclass(frozen=True)
class Asset:
    url: str
    sha256: str
    subdirectory: str
    required_files: tuple[str, ...]


def package_root(project, name):
    config = project / ".dart_tool/package_config.json"
    packages = json.loads(config.read_text(encoding="utf-8"))["packages"]
    uri = next(package["rootUri"] for package in packages if package["name"] == name)
    parsed = urlparse(uri)
    if parsed.scheme == "file" and parsed.netloc in ("", "localhost"):
        return Path(url2pathname(parsed.path)).resolve()
    if not parsed.scheme:
        return (config.parent / url2pathname(uri)).resolve()
    raise ValueError(f"Unsupported package URI for {name}")


def cmake_version(path, name):
    match = re.search(
        rf'\bset\s*\(\s*{re.escape(name)}\s+"([^"]+)"',
        path.read_text(encoding="utf-8"),
        re.IGNORECASE,
    )
    return match[1] if match else None


def assets_for(project, platform, architecture):
    version, digest = PRINTING_PINS[platform, architecture]
    printing = package_root(project, "printing") / platform / "CMakeLists.txt"
    selected = cmake_version(project / platform / "CMakeLists.txt", "PDFIUM_VERSION")
    selected = selected or cmake_version(printing, "PDFIUM_VERSION")
    if selected != version:
        raise ValueError(f"Printing PDFium is {selected}, but the verified pin is {version}")
    system = "win" if platform == "windows" else "linux"
    files = ("include/fpdfview.h", "PDFiumConfig.cmake")
    files += ("bin/pdfium.dll", "lib/pdfium.dll.lib") if platform == "windows" else ("lib/libpdfium.so",)
    assets = {
        "PRINTING_PDFIUM_DIR": Asset(
            f"https://github.com/bblanchon/pdfium-binaries/releases/download/chromium/{version}/pdfium-{system}-{architecture}.tgz",
            digest, "", files,
        ),
    }
    if platform == "linux":
        plugin = package_root(project, "flutter_inappwebview_linux") / "linux/CMakeLists.txt"
        if cmake_version(plugin, "NLOHMANN_JSON_VERSION") != JSON_VERSION:
            raise ValueError("nlohmann/json version differs from the verified pin")
        assets["FETCHCONTENT_SOURCE_DIR_NLOHMANN_JSON"] = Asset(
            f"https://github.com/nlohmann/json/releases/download/v{JSON_VERSION}/json.tar.xz",
            JSON_SHA256, "json", ("CMakeLists.txt", "include/nlohmann/json.hpp"),
        )
    return assets


def file_digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def bash_executable():
    configured = os.environ.get("OTZARIA_ASSET_BASH")
    if configured:
        return configured
    if sys.platform == "win32":
        git_bash = Path(os.environ.get("ProgramFiles", "C:/Program Files")) / "Git/bin/bash.exe"
        if git_bash.is_file():
            return str(git_bash)
    executable = shutil.which("bash")
    if executable:
        return executable
    raise RuntimeError("Bash is required to run the release-asset downloader")


def prepare_asset(project, asset):
    cache = project / ".dart_tool/native_build_dependencies"
    cache.mkdir(parents=True, exist_ok=True)
    name = asset.url.rsplit("/", 1)[1]
    archive = cache / f"{asset.sha256[:12]}-{name}"
    if not archive.is_file() or file_digest(archive) != asset.sha256:
        descriptor, temporary_name = tempfile.mkstemp(prefix="download-", dir=cache)
        os.close(descriptor)
        temporary = Path(temporary_name)
        try:
            subprocess.run(
                [bash_executable(),
                 (ROOT / "tool/release/download_release_asset.sh").as_posix(),
                 asset.url, temporary.as_posix()],
                cwd=project, check=True,
            )
            if file_digest(temporary) != asset.sha256:
                raise ValueError(f"SHA-256 mismatch for {name}")
            temporary.replace(archive)
        finally:
            temporary.unlink(missing_ok=True)

    # A fresh source directory prevents an altered extracted cache from bypassing
    # the archive hash check. CMake keeps this directory for the rest of the job.
    source = Path(tempfile.mkdtemp(prefix=f"{asset.sha256[:12]}-source-", dir=cache))
    try:
        with tarfile.open(archive) as package:
            members = package.getmembers()
            for member in members:
                path = PurePosixPath(member.name)
                if (path.is_absolute() or ".." in path.parts
                        or "\\" in member.name or ":" in member.name
                        or not (member.isdir() or member.isfile())):
                    raise ValueError(f"Unsafe archive entry: {member.name}")
            for member in members:
                target = source.joinpath(*PurePosixPath(member.name).parts)
                if member.isdir():
                    target.mkdir(parents=True, exist_ok=True)
                else:
                    target.parent.mkdir(parents=True, exist_ok=True)
                    with package.extractfile(member) as incoming, target.open("wb") as outgoing:
                        shutil.copyfileobj(incoming, outgoing)
        selected = source / asset.subdirectory
        if not all((selected / path).is_file() for path in asset.required_files):
            raise ValueError(f"Incomplete archive for {name}")
    except BaseException:
        shutil.rmtree(source)
        raise
    print(f"Verified {name}: {asset.sha256}")
    return selected


def write_cmake_cache(build_directory, values):
    build_directory.mkdir(parents=True, exist_ok=True)
    cache = build_directory / "CMakeCache.txt"
    lines = cache.read_text(encoding="utf-8").splitlines() if cache.exists() else []
    for key, directory in values.items():
        value = directory.as_posix()
        if any(character in value for character in ("\r", "\n", ";")):
            raise ValueError("Dependency path cannot contain a CMake list or line separator")
        lines = [line for line in lines if not re.match(rf"^{key}:[^=]*=", line)]
        lines.append(f"{key}:PATH={value}")
    descriptor, temporary_name = tempfile.mkstemp(prefix="cache-", dir=build_directory)
    os.close(descriptor)
    temporary = Path(temporary_name)
    try:
        temporary.write_text("\n".join(lines) + "\n", encoding="utf-8")
        temporary.replace(cache)
    finally:
        temporary.unlink(missing_ok=True)
    return cache


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", type=Path, default=ROOT)
    parser.add_argument("--platform", choices=("linux", "windows"), required=True)
    parser.add_argument("--arch", choices=("x64", "arm64"), required=True)
    parser.add_argument("--mode", choices=("debug", "profile", "release"), default="debug")
    args = parser.parse_args(argv)
    project = args.project_root.resolve()
    # Resolve every pin before making any cache change.
    assets = assets_for(project, args.platform, args.arch)
    values = {key: prepare_asset(project, asset) for key, asset in assets.items()}
    build_directory = project / "build" / args.platform / args.arch
    if args.platform == "linux":
        build_directory /= args.mode
    print(f"Prepared native dependency cache: {write_cmake_cache(build_directory, values)}")


if __name__ == "__main__":
    main()
