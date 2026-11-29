#!/usr/bin/env python3
"""Build the PDF probe APK, retrying only a final Gradle HTTP 429 failure."""

import argparse
from pathlib import Path
import shutil
import subprocess
import sys
import time


def is_rate_limited_download(output):
    # Flutter includes its own earlier Gradle attempts in the same output.
    failure = output.rpartition(b"FAILURE: Build ")[2]
    return (
        failure.startswith(b"failed with an exception.")
        and b"Gradle threw an error while downloading artifacts from the network" in failure
        and b"Received status code 429 from server:" in failure
    )


def run_build(command, log):
    log.parent.mkdir(parents=True, exist_ok=True)
    for attempt in range(1, 4):
        # Keep diagnostics live in the job and retain the full output in its artifact.
        with log.open("wb") as stream:
            with subprocess.Popen(
                command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            ) as process:
                for chunk in iter(lambda: process.stdout.read1(65536), b""):
                    stream.write(chunk)
                    stream.flush()
                    sys.stdout.buffer.write(chunk)
                    sys.stdout.buffer.flush()
                exit_code = process.wait()
        shutil.copyfile(log, log.with_name(f"{log.stem}.attempt-{attempt}{log.suffix}"))
        if exit_code == 0 or attempt == 3 or not is_rate_limited_download(log.read_bytes()):
            return exit_code
        delay = 60 * attempt
        print(
            f"Gradle artifact download was rate-limited; retrying in {delay}s "
            f"({attempt}/2 retries).",
            file=sys.stderr, flush=True,
        )
        time.sleep(delay)
    raise AssertionError("Unreachable build attempt")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--log", required=True, type=Path)
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    command = args.command[1:] if args.command[:1] == ["--"] else args.command
    if not command:
        parser.error("a build command is required after --")
    return run_build(command, args.log)


if __name__ == "__main__":
    sys.exit(main())
