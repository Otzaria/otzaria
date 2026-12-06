#!/usr/bin/env python3
"""Pin every external GitHub Action of the release-critical workflows to a full commit SHA.

A tag (`@v4`) or a branch (`@stable`) can be moved by whoever controls the action's repository; a commit
SHA cannot. The release workflow builds and signs what users install, so an action that is changed
under it would run with the signing keys. This tool rewrites `uses: owner/repo@ref` to
`uses: owner/repo@<40-hex sha> # ref` (the comment keeps the human-readable version), and `--check`
(used by the lint, offline) only verifies that no unpinned reference is left.

  python tool/signing/scripts/pin_actions.py            # resolve through `gh api` and rewrite
  python tool/signing/scripts/pin_actions.py --check    # offline: exit 1 when something is unpinned

`dtolnay/rust-toolchain` selects the toolchain by the NAME of its ref: when it is pinned to a commit the
toolchain must be given explicitly, so `with: toolchain: <ref>` is added.
"""
from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
# release-critical: they sign, publish or deploy, or are used by something that does
PATTERNS = (
    ".github/workflows/build-and-announce.yml",
    ".github/workflows/deploy-*.yml",
    ".github/workflows/signing_*.yml",
    ".github/actions/*/action.yml",
)
USES = re.compile(r"^(?P<indent>\s*(?:-\s+)?)uses:\s+(?P<action>[A-Za-z0-9_.-]+/[A-Za-z0-9_./-]+)@(?P<ref>[A-Za-z0-9_.\-/]+)(?P<comment>\s*#.*)?$")
SHA = re.compile(r"^[0-9a-f]{40}$")
TOOLCHAIN_BY_REF = {"dtolnay/rust-toolchain"}


def files() -> list[Path]:
    out: list[Path] = []
    for pattern in PATTERNS:
        out += sorted(ROOT.glob(pattern))
    return out


def unpinned(path: Path) -> list[tuple[int, str]]:
    result = []
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        m = USES.match(line)
        if m and not SHA.match(m.group("ref")) and not line.lstrip().startswith("#"):
            result.append((number, f"{m.group('action')}@{m.group('ref')}"))
    return result


def gh(path: str):
    result = subprocess.run(["gh", "api", path], capture_output=True)
    if result.returncode != 0:
        raise RuntimeError(f"gh api {path}: {result.stderr.decode('utf-8', 'replace').strip()}")
    return json.loads(result.stdout.decode("utf-8"))


def resolve(action: str, ref: str) -> str:
    repo = "/".join(action.split("/")[:2])
    for kind in ("tags", "heads"):
        try:
            data = gh(f"repos/{repo}/git/ref/{kind}/{ref}")
        except RuntimeError:
            continue
        obj = data["object"]
        while obj["type"] == "tag":  # an annotated tag points at a tag object: dereference it
            obj = gh(f"repos/{repo}/git/tags/{obj['sha']}")["object"]
        return obj["sha"]
    raise RuntimeError(f"cannot resolve {action}@{ref}")


def rewrite(path: Path, cache: dict[tuple[str, str], str]) -> int:
    lines = path.read_text(encoding="utf-8").split("\n")
    changed = 0
    out: list[str] = []
    index = 0
    while index < len(lines):
        line = lines[index]
        m = USES.match(line)
        if m and not SHA.match(m.group("ref")) and not line.lstrip().startswith("#"):
            action, ref = m.group("action"), m.group("ref")
            sha = cache.setdefault((action, ref), resolve(action, ref))
            out.append(f"{m.group('indent')}uses: {action}@{sha} # {ref}")
            changed += 1
            if "/".join(action.split("/")[:2]) in TOOLCHAIN_BY_REF:
                following = lines[index + 1] if index + 1 < len(lines) else ""
                base = re.match(r"\s*", m.group("indent")).group(0)
                step_indent = " " * (len(m.group("indent").replace("-", " ")))
                if not following.strip().startswith("with:"):
                    out.append(f"{step_indent}with:")
                    out.append(f"{step_indent}  toolchain: {ref}")
        else:
            out.append(line)
        index += 1
    if changed:
        path.write_text("\n".join(out), encoding="utf-8", newline="\n")
    return changed


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args(argv)
    if args.check:
        bad = [(p, n, what) for p in files() for n, what in unpinned(p)]
        for path, number, what in bad:
            print(f"::error file={path.relative_to(ROOT).as_posix()},line={number}::{what} is not pinned to a commit SHA")
        print(f"{len(files())} file(s) checked, {len(bad)} unpinned action reference(s)")
        return 1 if bad else 0
    cache: dict[tuple[str, str], str] = {}
    total = 0
    for path in files():
        count = rewrite(path, cache)
        if count:
            print(f"{path.relative_to(ROOT).as_posix()}: pinned {count}")
        total += count
    print(f"{total} reference(s) pinned ({len(cache)} distinct)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
