"""Require the recovery regression to fail on the base and pass on the candidate."""

import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if not re.fullmatch(r"[a-f0-9]{40}", args.baseline):
        parser.error("An immutable baseline SHA is required")
    flutter = shutil.which("flutter.bat" if os.name == "nt" else "flutter")
    if not flutter:
        parser.error("Flutter SDK not found")
    source = Path("lib/indexing/utils/indexing_crash_canary.dart")
    test = Path("test/indexing/utils/indexing_crash_canary_test.dart")
    name = re.search(r"test\('([^']+)'", test.read_text(encoding="utf-8")).group(1)
    cases = [
        ('recovery', test, name, ('Expected: false', 'Actual: <true>')),
        ('healthy-batching', Path('test/indexing/repository/library_batch_indexing_test.dart'),
         'ספר בריא בטיסה אינו מצמצם אצוות של ספרי הספרייה',
         ('Expected: a value greater than <1>', 'Actual: <1>')),
    ]
    baseline = subprocess.check_output(["git", "show", f"{args.baseline}:{source.as_posix()}"])
    candidate = source.read_bytes()
    args.output.mkdir(parents=True, exist_ok=True)
    try:
        for label, content in (("baseline", baseline), ("candidate", candidate)):
            source.write_bytes(content)
            for case, target, title, failure in cases:
                result = subprocess.run(
                    [flutter, "test", "--no-pub", str(target), "--plain-name", title],
                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                    text=True, encoding="utf-8", errors="replace", check=False,
                )
                (args.output / f"{case}-{label}.log").write_text(result.stdout, encoding="utf-8")
                if label == "baseline":
                    if result.returncode != 1 or not all(text in result.stdout for text in failure):
                        raise RuntimeError(f"Baseline did not fail at the intended {case} assertion")
                elif result.returncode:
                    raise RuntimeError(f"Candidate failed the {case} regression")
    finally:
        source.write_bytes(candidate)


if __name__ == "__main__":
    main()
