import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import textwrap
import unittest

from tool.ci import measure_db_read_admission as measure


class DbReadAdmissionSdkTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name).resolve()
        self.base = self.checkout("baseline", "baseline lock\n", "old fixture\n")
        self.head = self.checkout("revised", "revised lock\n", "shared fixture\n")
        self.out = self.root / "results"
        self.trace = self.root / "trace.jsonl"
        self.base_sdk = self.fake_sdk("base-sdk", "3.47.9", "3.13.5", "a", "c")
        self.head_sdk = self.fake_sdk("head-sdk", "3.50.2-0.0.pre-9", "3.14.0", "b", "d")
        self.pin = {"schemaVersion": 1, "status": "verified", "repository": "https://github.com/palmoni5/flutter.git",
                    "baseVersion": "3.50.1", "dartSdkVersion": "3.14.0", "baseRevision": "e" * 40,
                    "revision": "b" * 40, "engineRevision": "d" * 40}
        (self.head / ".github/otzaria-sdk.json").write_text(json.dumps(self.pin))

    def checkout(self, name, lock, fixture):
        path = self.root / name
        (path / ".github/workflows").mkdir(parents=True)
        (path / measure.SDK_WORKFLOW).write_text("with:\n  flutter-version: 3.47.9\n")
        (path / "pubspec.lock").write_text(lock)
        (path / measure.FIXTURE).parent.mkdir(parents=True)
        (path / measure.FIXTURE).write_text(fixture)
        for args in (("init", "--quiet"), ("add", "."),
                     ("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                      "commit", "--quiet", "-m", "Fixture")):
            subprocess.run(["git", "-C", str(path), *args], check=True, capture_output=True)
        return path

    def fake_sdk(self, name, version, dart, framework, engine):
        sdk = self.root / name
        binary = sdk / "bin"
        binary.mkdir(parents=True, exist_ok=True)
        metadata = {"frameworkVersion": version, "frameworkRevision": framework * 40,
                    "engineRevision": engine * 40, "dartSdkVersion": dart, "flutterRoot": str(sdk)}
        script = "#!" + sys.executable + "\n" + textwrap.dedent("""\
            import json, os, sys
            from pathlib import Path
            sdk = Path(__file__).resolve().parents[1]
            assert os.environ['FLUTTER_ROOT'] == str(sdk), 'wrong FLUTTER_ROOT'
            assert os.environ['PATH'].split(os.pathsep)[0] == str(sdk / 'bin'), 'wrong PATH'
            args = sys.argv[1:]
            row = {'sdk': sdk.name, 'tool': Path(__file__).name, 'args': args,
                   'cwd': Path.cwd().name, 'flutterRoot': os.environ['FLUTTER_ROOT']}
            with open(os.environ['SDK_TEST_TRACE'], 'a') as out:
                out.write(json.dumps(row) + '\\n')
            metadata = json.loads((sdk / 'metadata.json').read_text())
            if args == ['--version', '--machine']:
                print(json.dumps(metadata))
            elif args == ['--version']:
                print('Dart SDK version: ' + metadata['dartSdkVersion'] + ' (stable) on linux_x64')
            elif args[:2] == ['pub', 'get']:
                assert args == ['pub', 'get', '--enforce-lockfile']
            elif args and args[0] == 'run':
                pass
            elif args and args[0] == 'test':
                assert '--no-pub' in args
                events = Path(args[args.index('--file-reporter') + 1].removeprefix('json:'))
                if '--plain-name' in args:
                    value = {'scenario': 'db_read_queue_descriptor_snapshot', 'queuedReads': 1,
                             'estimatedQueuedBytes': 2, 'limitBytes': 3, 'activeFallbackReads': 4}
                else:
                    label = next(a.split('=', 1)[1] for a in args if a.startswith('--dart-define=DB_READ_BENCHMARK_LABEL=')).split('=', 1)[1]
                    value = {'scenario': 'held_fallback_admission', 'measurement': 'isolate_handshake',
                             'label': label, 'samples': [{'queuedFutures': 1, 'live': 1}],
                             'rejected': 2, 'recovered': True}
                events.write_text(json.dumps({'type': 'print', 'message': json.dumps(value)}) + '\\n')
            else:
                raise AssertionError(args)
            """)
        (sdk / "metadata.json").write_text(json.dumps(metadata))
        for name in ("flutter", "dart"):
            path = binary / name
            path.write_text(script)
            path.chmod(0o755)
        return sdk

    def run_tool(self):
        env = {**os.environ, "SDK_TEST_TRACE": str(self.trace), "FLUTTER_ROOT": str(self.head_sdk),
               "PATH": str(self.head_sdk / "bin") + os.pathsep + os.environ.get("PATH", ""),
               "GITHUB_STEP_SUMMARY": str(self.root / "summary.md")}
        return subprocess.run(
            [sys.executable, str(Path(measure.__file__).resolve()), "--base", str(self.base),
             "--head", str(self.head), "--base-flutter-root", str(self.base_sdk),
             "--head-flutter-root", str(self.head_sdk), "--out", str(self.out)],
            capture_output=True, text=True, env=env,
        )

    @unittest.skipIf(os.name == "nt", "Uses executable POSIX fixture launchers")
    def test_every_phase_uses_its_own_sdk_and_keeps_lockfiles(self):
        before = {p: (p / "pubspec.lock").read_bytes() for p in (self.base, self.head)}
        result = self.run_tool()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        calls = [json.loads(line) for line in self.trace.read_text().splitlines()]
        for call in calls:
            self.assertEqual(call["sdk"], "base-sdk" if call["cwd"] == "baseline" else "head-sdk")
        pub = [call for call in calls if call["args"][:2] == ["pub", "get"]]
        self.assertEqual([call["cwd"] for call in pub], ["baseline", "revised"])
        self.assertTrue(all(call["args"] == ["pub", "get", "--enforce-lockfile"] for call in pub))
        measured = [call["cwd"] for call in calls if call["args"][0] == "test" and "--plain-name" not in call["args"]]
        self.assertEqual(measured, ["baseline", "revised", "revised", "baseline"])
        self.assertEqual(sum(call["tool"] == "dart" and call["args"][0] == "run" for call in calls), 4)
        report = json.loads((self.out / "environment.json").read_text())
        self.assertTrue(report["sdksDiffer"])
        self.assertTrue(report["lockfilesUnchanged"])
        self.assertEqual(report["lockfileSha256Before"], report["lockfileSha256After"])
        self.assertIn("cannot be attributed solely", (self.out / "summary.md").read_text())
        for checkout, contents in before.items():
            self.assertEqual((checkout / "pubspec.lock").read_bytes(), contents)
        self.assertEqual((self.base / measure.FIXTURE).read_bytes(), (self.head / measure.FIXTURE).read_bytes())

    @unittest.skipIf(os.name == "nt", "Uses executable POSIX fixture launchers")
    def test_wrong_baseline_sdk_stops_before_dependency_resolution(self):
        self.fake_sdk("base-sdk", "3.50.1", "3.14.0", "b", "d")
        result = self.run_tool()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("exact legacy Flutter pin", result.stderr)
        calls = [json.loads(line) for line in self.trace.read_text().splitlines()]
        self.assertEqual(len(calls), 1)
        self.assertEqual(calls[0]["args"], ["--version", "--machine"])
        self.assertTrue(json.loads((self.out / "environment.json").read_text())["lockfilesUnchanged"])

    @unittest.skipIf(os.name == "nt", "Uses executable POSIX fixture launchers")
    def test_identical_sdk_revisions_at_different_roots_are_not_reported_as_different(self):
        (self.base / ".github/otzaria-sdk.json").write_text(json.dumps(self.pin))
        self.fake_sdk("base-sdk", "3.50.2-0.0.pre-9", "3.14.0", "b", "d")
        result = self.run_tool()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        report = json.loads((self.out / "environment.json").read_text())
        self.assertFalse(report["sdksDiffer"])
        self.assertIn("same measured Flutter", (self.out / "summary.md").read_text())

    def test_lockfile_drift_is_recorded_and_rejected_even_after_failure(self):
        self.out.mkdir()
        environment = {}
        with self.assertRaisesRegex(RuntimeError, "modified.*locked dependencies"):
            with measure.preserve_lockfiles({"baseline": self.base, "revised": self.head}, self.out, environment):
                (self.base / "pubspec.lock").write_text("unexpected mutation\n")
                raise ValueError("a command also failed")
        report = json.loads((self.out / "environment.json").read_text())
        self.assertFalse(report["lockfilesUnchanged"])
        self.assertNotEqual(report["lockfileSha256Before"]["baseline"], report["lockfileSha256After"]["baseline"])
        self.assertEqual((self.base / "pubspec.lock").read_text(), "unexpected mutation\n")

    def test_relative_sdk_root_is_rejected(self):
        with self.assertRaisesRegex(ValueError, "absolute"):
            measure.sdk_tools(Path("relative-sdk"), self.base, self.root, "baseline")


if __name__ == "__main__":
    unittest.main()
