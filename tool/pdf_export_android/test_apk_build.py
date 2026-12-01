"""Exercise the workflow's actual build command with a fake Flutter process."""

import base64
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import textwrap
import unittest


ROOT = Path(__file__).resolve().parents[2]
WORKFLOW = ROOT / ".github/workflows/pdf_mobile_export_android.yml"
HEADER = b"FAILURE: Build failed with an exception.\n"
NETWORK = b"[!] Gradle threw an error while downloading artifacts from the network.\n"
# Last failed Gradle attempt, with GitHub timestamps and ANSI escapes removed:
# https://github.com/Otzaria/otzaria/actions/runs/45922529500/job/140263239422
RATE_LIMIT = Path(__file__).with_name("fixtures").joinpath("gradle_http_429.txt").read_bytes()
COMPILE_ERROR = HEADER + b"e: Unresolved reference: invalidSymbol\nBUILD FAILED\n"
EXPECTED_ARGS = [
    "build", "apk", "--debug", "--no-pub", "--flavor", "direct",
    "--target", "integration_test/pdf_android_file_export_probe.dart",
    "--target-platform", "android-x64",
]


def workflow_build_command():
    step = WORKFLOW.read_text().split(
        "      - name: Build the real Dart service and isolated native fixture\n", 1
    )[1].split("\n      - ", 1)[0]
    script = textwrap.dedent(step.split("        run: |\n", 1)[1])
    # Keep the production shell quoting and line continuations.
    return script.replace("\\\n", "").strip().splitlines()[-1]


class ApkBuildContracts(unittest.TestCase):
    def run_build(self, outcomes):
        with tempfile.TemporaryDirectory(prefix="pdf-apk-build-") as directory:
            root = Path(directory)
            executable = root / "bin"
            executable.mkdir()
            clock = root / "clock"
            clock.mkdir()
            output = root / "build/pdf-mobile-export-android"
            output.mkdir(parents=True)
            helper = ROOT / "tool/pdf_export_android/run_apk_build.py"
            if helper.exists():
                target = root / "tool/pdf_export_android"
                target.mkdir(parents=True)
                shutil.copyfile(helper, target / helper.name)
            plan = root / "plan.json"
            plan.write_text(json.dumps([
                {
                    "exit": exit_code,
                    "stdout": base64.b64encode(stdout).decode(),
                    "stderr": base64.b64encode(stderr).decode(),
                }
                for exit_code, stdout, stderr in outcomes
            ]))
            calls = root / "calls.jsonl"
            sleeps = root / "sleeps.jsonl"
            # Replace the clock only in these child processes, not in production.
            (clock / "sitecustomize.py").write_text(textwrap.dedent("""\
                import json
                import os
                from pathlib import Path
                import time

                def record_sleep(seconds):
                    with Path(os.environ["APK_TEST_SLEEPS"]).open("a") as stream:
                        stream.write(json.dumps(seconds) + "\\n")

                time.sleep = record_sleep
            """))
            flutter = executable / "flutter"
            flutter.write_text(f"#!{sys.executable}\n" + textwrap.dedent("""\
                import base64
                import json
                import os
                from pathlib import Path
                import signal
                import sys

                calls = Path(os.environ["APK_TEST_CALLS"])
                index = len(calls.read_text().splitlines()) if calls.exists() else 0
                with calls.open("a") as stream:
                    stream.write(json.dumps(sys.argv[1:]) + "\\n")
                outcomes = json.loads(Path(os.environ["APK_TEST_PLAN"]).read_text())
                result = outcomes[min(index, len(outcomes) - 1)]
                sys.stdout.buffer.write(base64.b64decode(result["stdout"]))
                sys.stdout.buffer.flush()
                sys.stderr.buffer.write(base64.b64decode(result["stderr"]))
                sys.stderr.buffer.flush()
                if result["exit"] < 0:
                    os.kill(os.getpid(), -result["exit"])
                sys.exit(result["exit"])
            """))
            flutter.chmod(0o755)
            env = dict(
                os.environ,
                PATH=str(executable) + os.pathsep + os.environ["PATH"],
                PYTHONPATH=str(clock),
                APK_TEST_PLAN=str(plan),
                APK_TEST_CALLS=str(calls),
                APK_TEST_SLEEPS=str(sleeps),
            )
            result = subprocess.run(
                ["bash", "-e", "-o", "pipefail", "-c", workflow_build_command()],
                cwd=root, env=env, capture_output=True, timeout=10,
            )
            invocations = [
                json.loads(line) for line in calls.read_text().splitlines()
            ] if calls.exists() else []
            self.assertTrue(invocations, result.stderr.decode(errors="replace"))
            for arguments in invocations:
                self.assertEqual(arguments, EXPECTED_ARGS)
            delays = [
                json.loads(line) for line in sleeps.read_text().splitlines()
            ] if sleeps.exists() else []
            logs = {path.name: path.read_bytes() for path in output.glob("*.log")}
            return result, len(invocations), delays, logs

    def test_success_needs_one_attempt_and_no_wait(self):
        result, count, delays, _ = self.run_build([(0, b"APK built\n", b"")])
        self.assertEqual((result.returncode, count, delays), (0, 1, []))

    def test_recorded_429_then_success_waits_before_retrying(self):
        result, count, delays, _ = self.run_build([
            (1, b"first build\n", RATE_LIMIT),
            (0, b"APK built\n", b""),
        ])
        self.assertEqual((result.returncode, count, delays), (0, 2, [60]))

    def test_persistent_429_stops_after_two_retries(self):
        result, count, delays, _ = self.run_build([(1, b"", RATE_LIMIT)])
        self.assertEqual((result.returncode, count, delays), (1, 3, [60, 120]))

    def test_404_is_not_retried(self):
        failure = RATE_LIMIT.replace(
            b"429 from server: Too Many Requests", b"404 from server: Not Found"
        )
        result, count, delays, _ = self.run_build([(1, b"", failure)])
        self.assertEqual((result.returncode, count, delays), (1, 1, []))

    def test_compilation_failure_keeps_its_exit_code(self):
        result, count, delays, _ = self.run_build([(7, b"", COMPILE_ERROR)])
        self.assertEqual((result.returncode, count, delays), (7, 1, []))

    def test_older_429_does_not_override_last_compilation_failure(self):
        result, count, delays, _ = self.run_build([
            (7, b"", RATE_LIMIT + COMPILE_ERROR),
        ])
        self.assertEqual((result.returncode, count, delays), (7, 1, []))

    def test_older_429_does_not_override_last_404(self):
        last_failure = RATE_LIMIT.replace(b"429 from server:", b"404 from server:")
        result, count, delays, _ = self.run_build([
            (1, b"", RATE_LIMIT + last_failure),
        ])
        self.assertEqual((result.returncode, count, delays), (1, 1, []))

    def test_internal_retry_that_fails_before_gradle_reports_a_failure(self):
        failure, _, _ = RATE_LIMIT.rpartition(b"Gradle task assembleDirectDebug failed")
        result, count, delays, _ = self.run_build([
            (7, b"", failure + b"Retrying Gradle Build: #1, wait time: 100ms\n"
             b"Exception in thread \"main\" java.lang.RuntimeException: Could not load wrapper properties\n"),
        ])
        self.assertEqual((result.returncode, count, delays), (7, 1, []))

    def test_quoted_failure_is_not_a_gradle_header(self):
        result, count, delays, _ = self.run_build([(7, b"Quoted example: " + RATE_LIMIT, b"")])
        self.assertEqual((result.returncode, count, delays), (7, 1, []))

    def test_signal_exit_preserves_shell_status_without_retrying(self):
        result, count, delays, _ = self.run_build([(-signal.SIGTERM, b"", RATE_LIMIT)])
        self.assertEqual((result.returncode, count, delays), (143, 1, []))

    def test_unclassified_429_is_not_retried(self):
        result, count, delays, _ = self.run_build([
            (1, b"", RATE_LIMIT.replace(NETWORK, b"")),
        ])
        self.assertEqual((result.returncode, count, delays), (1, 1, []))

    def test_network_message_without_gradle_failure_is_not_retried(self):
        result, count, delays, _ = self.run_build([
            (1, b"", b"Received status code 429 from server:\n" + NETWORK),
        ])
        self.assertEqual((result.returncode, count, delays), (1, 1, []))

    def test_success_with_older_failed_attempt_does_not_retry(self):
        result, count, delays, _ = self.run_build([
            (0, b"", RATE_LIMIT + b"APK built\n"),
        ])
        self.assertEqual((result.returncode, count, delays), (0, 1, []))

    def test_compilation_failure_after_retry_stops_immediately(self):
        result, count, delays, _ = self.run_build([
            (1, b"", RATE_LIMIT),
            (9, b"", COMPILE_ERROR),
        ])
        self.assertEqual((result.returncode, count, delays), (9, 2, [60]))

    def test_last_log_is_complete_and_prior_attempt_remains_available(self):
        last_stdout = b"final stdout\n" + b"x" * 12000 + b"\xff\n"
        last_stderr = COMPILE_ERROR + b"final stderr\n"
        result, count, delays, logs = self.run_build([
            (1, b"initial stdout\n", RATE_LIMIT),
            (9, last_stdout, last_stderr),
        ])
        self.assertEqual((result.returncode, count, delays), (9, 2, [60]))
        self.assertEqual(logs.get("build.log"), last_stdout + last_stderr)
        self.assertEqual(logs.get("build.attempt-1.log"), b"initial stdout\n" + RATE_LIMIT)
        self.assertEqual(logs.get("build.attempt-2.log"), last_stdout + last_stderr)
        self.assertIn(last_stdout + last_stderr, result.stdout)


if __name__ == "__main__":
    unittest.main()
