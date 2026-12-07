#!/usr/bin/env python3
"""CI helper: print the `run:` script of one step of a workflow job, so a CI job can execute the release
workflow's OWN step (not a copy of it) against test inputs.

usage: extract_workflow_step.py <workflow.yml> <job> "<step name>"
Standard library only (the macOS runners have no PyYAML). `${{ ... }}` expressions are not evaluated:
the caller provides the values through the environment, the way the step's `env:` mapping would.
"""
import re
import sys
import textwrap
from pathlib import Path


def main(argv):
    path, job, step = argv[1:4]
    text = Path(path).read_text(encoding="utf-8")
    jobs = list(re.finditer(r"^  ([a-z_0-9]+):\s*$", text, re.M))
    block = None
    for index, match in enumerate(jobs):
        if match.group(1) == job:
            end = jobs[index + 1].start() if index + 1 < len(jobs) else len(text)
            block = text[match.start():end]
    if block is None:
        sys.exit(f"job {job!r} not found")
    for part in re.split(r"^      - name: ", block, flags=re.M)[1:]:
        if part.split("\n", 1)[0].strip() == step:
            run = re.search(r"^        run: \|\n((?:          .*\n|\n)+)", part + "\n", re.M)
            if not run:
                sys.exit(f"step {step!r} has no run script")
            sys.stdout.write(textwrap.dedent(run.group(1)))
            return 0
    sys.exit(f"step {step!r} not found in job {job!r}")


if __name__ == "__main__":
    sys.exit(main(sys.argv))
