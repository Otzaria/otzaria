"""Read a checkout's exact Flutter version without changing its sources."""

import argparse
import json
from pathlib import Path, PurePosixPath
import re

try:
    from .flutter_sdk_identity import load_pin
except ImportError:
    from flutter_sdk_identity import load_pin


def regular_file(checkout, relative):
    parts = PurePosixPath(relative).parts
    if (not parts or PurePosixPath(relative).is_absolute()
            or any(part in (".", "..") for part in relative.split("/"))
            or "\\" in relative):
        raise ValueError("The SDK version source must be a repository-relative path")
    path = checkout.joinpath(*parts)
    if (not path.is_file() or path.is_symlink()
            or any(parent.is_symlink() for parent in path.parents if parent != checkout
                   and parent.is_relative_to(checkout))):
        raise ValueError(f"Missing regular SDK version source: {relative}")
    return path


def select_version(checkout, legacy_workflow):
    original = Path(checkout)
    if original.is_symlink() or not original.is_dir():
        raise ValueError("The measured checkout must be a regular directory")
    checkout = original.resolve()
    manifest = checkout / ".github/otzaria-sdk.json"
    if manifest.exists() or manifest.is_symlink():
        regular_file(checkout, ".github/otzaria-sdk.json")
        pin = load_pin(checkout)
        return {"version": pin["baseVersion"], "source": "manifest",
                "path": ".github/otzaria-sdk.json"}

    workflow = regular_file(checkout, legacy_workflow)
    versions = set()
    for line in workflow.read_text(encoding="utf-8-sig").splitlines():
        key = re.match(r"^\s*flutter-version\s*:\s*(.*?)\s*$", line)
        if not key:
            continue
        value = re.fullmatch(r"(['\"]?)([0-9]+\.[0-9]+\.[0-9]+)\1(?:\s+#.*)?", key[1])
        if not value:
            raise ValueError(f"{legacy_workflow} contains a non-constant Flutter version")
        versions.add(value[2])
    if len(versions) != 1:
        raise ValueError(f"{legacy_workflow} must contain one distinct exact Flutter version")
    return {"version": versions.pop(), "source": "legacy-workflow", "path": legacy_workflow}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--checkout", type=Path, required=True)
    parser.add_argument("--legacy-workflow", required=True)
    parser.add_argument("--github-output", type=Path)
    args = parser.parse_args()
    try:
        result = select_version(args.checkout, args.legacy_workflow)
        if args.github_output:
            with args.github_output.open("a", encoding="utf-8", newline="\n") as output:
                for key, value in result.items():
                    if "\n" in value or "\r" in value:
                        raise ValueError("SDK version outputs must be single-line values")
                    output.write(f"{key}={value}\n")
        print(json.dumps(result, sort_keys=True))
    except (OSError, ValueError, KeyError) as error:
        parser.exit(1, f"{parser.prog}: {error}\n")


if __name__ == "__main__":
    main()
