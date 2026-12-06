"""Run one first-result widget/FFI workload on the compatible app × engine pairs."""

import argparse
import contextlib
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[2]
PROBE = Path("test/tool/perf_probe/search_first_paint_test.dart")


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True).strip()


def engine_block(text):
    # At either indentation level, consume just the search-engine entry.
    match = re.search(r"^  otzaria_search_engine:[^\n]*\n(?:    [^\n]*\n)*", text, re.M)
    if not match:
        raise ValueError("Missing search engine in manifest or lockfile")
    return match


def run():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", required=True, help="Baseline app commit")
    parser.add_argument("--candidate", default="HEAD")
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--repeats", type=int, default=2)
    args = parser.parse_args()
    if args.repeats < 1:
        parser.error("--repeats must be positive")
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    base, candidate = (git("rev-parse", "--verify", ref + "^{commit}")
                       for ref in (args.base, args.candidate))
    fixture = subprocess.check_output(["git", "show", f"{candidate}:{PROBE.as_posix()}"], cwd=ROOT)
    flutter = shutil.which("flutter")
    if not flutter:
        parser.error("flutter must be on PATH")
    env = dict(os.environ, CI="true", OTZARIA_REQUIRE_SEARCH_ENGINE="1")
    # Each cell must load its own native-assets build, even on a machine
    # normally configured for a single pinned test binary.
    env.pop("OTZARIA_SEARCH_ENGINE_LIBRARY_PATH", None)
    env.pop("OTZARIA_EXPECTED_SEARCH_ENGINE_SHA256", None)
    sdk = json.loads(subprocess.check_output([flutter, "--version", "--machine"], env=env))
    report = {"base": base, "candidate": candidate, "sdk": sdk["frameworkRevision"],
              "probeSha256": hashlib.sha256(fixture).hexdigest(), "runs": [],
              "newAppOldEngine": "unsupported: app requires the new Dart bindings"}
    cells = [("old-old", base), ("old-new", base), ("new-new", candidate)]
    with tempfile.TemporaryDirectory(dir=output.parent) as tmp, contextlib.ExitStack() as cleanup:
        for name, commit in cells:
            checkout = Path(tmp) / name
            git("worktree", "add", "--quiet", "--detach", str(checkout), commit)
            cleanup.callback(git, "worktree", "remove", "--force", str(checkout))
            if name == "old-new":
                for file in ["pubspec.yaml", "pubspec.lock"]:
                    path = checkout / file
                    text = path.read_text(encoding="utf-8")
                    old = engine_block(text)
                    released = engine_block(git("show", f"{candidate}:{file}") + "\n")
                    path.write_text(text[:old.start()] + released.group() + text[old.end():],
                                    encoding="utf-8")
            (checkout / PROBE).parent.mkdir(exist_ok=True, parents=True)
            (checkout / PROBE).write_bytes(fixture)
            subprocess.run([flutter, "pub", "get", "--enforce-lockfile"], cwd=checkout, env=env, check=True)
        reference = None
        binaries = {}
        for iteration in range(args.repeats):
            for name, commit in (cells if iteration % 2 == 0 else reversed(cells)):
                artifact = output / f"{name}-{iteration}.json"
                subprocess.run([flutter, "test", "--no-pub", "--concurrency=1", str(PROBE)],
                               cwd=Path(tmp) / name,
                               env=dict(env, OTZARIA_SEARCH_PROBE_OUTPUT=str(artifact)), check=True)
                row = json.loads(artifact.read_text(encoding="utf-8"))
                fingerprints = [(s["catalogDelayMs"], s["count"], s["digest"]) for s in row["samples"]]
                if len(fingerprints) != 2 or (reference is not None and fingerprints != reference):
                    raise ValueError(f"Search results changed in {name}, pass {iteration}")
                reference = fingerprints
                key = name.split("-")[1]
                if binaries.setdefault(key, row["binarySha256"]) != row["binarySha256"]:
                    raise ValueError(f"Loaded binaries disagree for the {key} engine")
                report["runs"].append(dict(cell=name, app=commit, iteration=iteration, **row))
        if binaries["old"] == binaries["new"]:
            raise ValueError("The baseline and candidate loaded the same engine")
        (output / "matrix.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    run()
