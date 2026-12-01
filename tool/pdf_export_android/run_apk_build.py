#!/usr/bin/env python3
"""Build the PDF probe APK, retrying only a final Gradle HTTP 429 failure."""

import argparse
from contextlib import suppress
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import time


GRADLE_FAILURE = b"FAILURE: Build failed with an exception."
GRADLE_NETWORK_ERROR = b"Gradle threw an error while downloading artifacts from the network"
GRADLE_ATTEMPT_BOUNDARY = re.compile(
    rb"(?m)^(FAILURE: Build [^\r\n]*|Retrying Gradle Build: #\d+, wait time: \d+ms)\r?$"
)


def is_rate_limited_download(output):
    # An internal Flutter retry can fail before Gradle prints a failure header.
    boundary = None
    for boundary in GRADLE_ATTEMPT_BOUNDARY.finditer(output):
        pass
    if boundary is None or boundary[1] != GRADLE_FAILURE:
        return False
    start = boundary.end()
    return (
        output.find(GRADLE_NETWORK_ERROR, start) != -1
        and output.find(b"Received status code 429 from server:", start) != -1
    )


def run_build(command, log):
    log.parent.mkdir(parents=True, exist_ok=True)
    process = None
    starting = False
    interrupted = None

    def cancel(signum, _):
        nonlocal interrupted
        interrupted = signum
        if process is not None:
            if process.returncode is None:
                with suppress(ProcessLookupError):
                    os.killpg(process.pid, signum)
        elif not starting:
            raise SystemExit(128 + signum)

    # Actions signals the step entry process, so relay cancellation to Flutter and Gradle.
    for signum in (signal.SIGINT, signal.SIGTERM):
        signal.signal(signum, cancel)

    for attempt in range(1, 4):
        # Keep diagnostics live in the job and retain the full output in its artifact.
        with log.open("wb") as stream:
            starting = True
            with subprocess.Popen(
                command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                start_new_session=True,
            ) as process:
                starting = False
                if interrupted is not None:
                    cancel(interrupted, None)
                for chunk in iter(lambda: process.stdout.read1(65536), b""):
                    stream.write(chunk)
                    stream.flush()
                    sys.stdout.buffer.write(chunk)
                    sys.stdout.buffer.flush()
                exit_code = process.wait()
            process = None
        shutil.copyfile(log, log.with_name(f"{log.stem}.attempt-{attempt}{log.suffix}"))
        if interrupted is not None:
            return 128 + interrupted
        if exit_code < 0:
            return 128 - exit_code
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
