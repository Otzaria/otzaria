"""Verify that the search engine library pub's build hook will bundle belongs to the pinned engine commit.

    python3 tool/ci/check_search_engine_pin.py [app directory]

The hook of otzaria_search takes the library from the engine release `v<package version>` (its default source)
or, with `source: cargo` in pubspec.yaml, builds it from the pinned commit. The default is right only when the
pinned commit carries the SHA-256 of that release for every platform, and its Rust sources are the ones the
release was built from: a later commit of the same version would silently ship the older library.
"""
import re
import subprocess
import sys
import tempfile
from pathlib import Path

PACKAGE = "otzaria_search"
# Every target the app is built for; the names are the engine's release assets.
ASSETS = tuple(f"seforim_search_native-{name}" for name in (
    "windows-x64.dll", "windows-arm64.dll", "linux-x64.so", "linux-arm64.so", "macos-x64.dylib",
    "macos-arm64.dylib", "android-arm.so", "android-arm64.so", "android-x64.so", "ios-arm64.dylib",
    "ios_sim-arm64.dylib", "ios_sim-x64.dylib"))
# What the library is compiled from; engine/ holds the submodule commits as well.
SOURCES = ("engine", "Cargo.toml", "Cargo.lock", ".cargo", "dev/faiss-prebuilt")


class PinError(Exception):
    pass


def locked_engine(lock_text):
    """(url, commit, path of the package) of the engine in pubspec.lock."""
    entry = re.search(rf"^  {PACKAGE}:\n((?:    .*\n?)+)", lock_text.replace("\r\n", "\n"), re.M)
    if not entry:
        raise PinError(f"pubspec.lock locks no {PACKAGE}")

    def field(name):
        found = re.search(rf'^\s+{name}:\s*"?([^"\n]+)"?\s*$', entry.group(1), re.M)
        return found.group(1) if found else ""

    if field("source") != "git" or not re.fullmatch(r"[0-9a-f]{40}", field("resolved-ref")):
        raise PinError(f"{PACKAGE} must be locked to a commit of its git repository, not to '{field('source')}'")
    return field("url"), field("resolved-ref"), field("path") or "."


def hook_source(pubspec_text):
    """The hook's `source` user-define; pub's default is prebuilt."""
    hooks = re.search(r"^hooks:\n((?:[ #].*\n?|\n)*)", pubspec_text.replace("\r\n", "\n"), re.M)
    entry = hooks and re.search(rf"^    {PACKAGE}:\n((?:      .*\n?)+)", hooks.group(1), re.M)
    source = entry and re.search(r"^      source:\s*([A-Za-z]+)", entry.group(1), re.M)
    return source.group(1) if source else "prebuilt"


def git(repository, *args, check=True):
    result = subprocess.run(["git", "-C", str(repository), *args], capture_output=True, text=True, timeout=600)
    if check and result.returncode:
        raise PinError(f"git {' '.join(args)} failed: {result.stderr.strip()}")
    return result


def check(app, work):
    """What the build will do with the pin, or PinError."""
    app, work = Path(app), Path(work)
    url, commit, package = locked_engine((app / "pubspec.lock").read_text(encoding="utf-8"))
    source = hook_source((app / "pubspec.yaml").read_text(encoding="utf-8"))
    if source == "cargo":
        return f"{PACKAGE} {commit}: every build compiles the library from the pinned commit (source: cargo)"
    if source != "prebuilt":
        raise PinError(f"pubspec.yaml sets the {PACKAGE} hook to source: {source}, which exists on one machine only")

    git(work, "init", "-q")
    git(work, "fetch", "-q", "--depth", "1", url, commit)
    version = re.search(r"^version:\s*(\S+)", git(work, "show", f"{commit}:{package}/pubspec.yaml").stdout, re.M).group(1)
    hashes = git(work, "show", f"{commit}:{package}/lib/native_asset_hashes.g.dart").stdout
    tag = f"v{version}"
    pinned = re.search(r"releaseTag = '([^']*)'", hashes)
    if not pinned or pinned.group(1) != tag:
        raise PinError(f"{PACKAGE} {commit} has version {version} but pins the libraries of "
                       f"{pinned.group(1) if pinned else 'no release'}: pin the engine's {tag} release, "
                       "or set source: cargo in pubspec.yaml")
    listed = dict(re.findall(r"'([^']+)':\s*'([0-9a-f]{64})'", hashes))
    missing = [name for name in ASSETS if name not in listed]
    if missing:
        raise PinError(f"{tag} publishes no library for: {', '.join(missing)}")
    git(work, "fetch", "-q", "--depth", "1", url, f"refs/tags/{tag}:refs/tags/{tag}")
    changed = git(work, "diff", "--name-only", tag, commit, "--", *SOURCES).stdout.split()
    if changed:
        raise PinError(f"{PACKAGE} {commit} differs from {tag} in the sources of the library ({', '.join(changed[:5])}), "
                       f"but the build would bundle the library of {tag}")
    return f"{PACKAGE} {commit}: the build bundles the published libraries of {tag}"


def main():
    app = sys.argv[1] if len(sys.argv) > 1 else "."
    with tempfile.TemporaryDirectory() as work:
        try:
            print(check(app, work))
        except PinError as error:
            print(f"::error file=pubspec.lock::{error}")
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
