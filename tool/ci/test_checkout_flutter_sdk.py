import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from tool.ci import checkout_flutter_sdk as sdk


class CheckoutFlutterSdkTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.checkout = Path(self.temporary.name)
        self.workflow = ".github/workflows/flutter_tests.yml"
        self.path = self.checkout / self.workflow
        self.path.parent.mkdir(parents=True)

    def test_legacy_version_requires_one_distinct_exact_constant(self):
        self.path.write_text("with:\n  flutter-version: '3.47.7' # pinned\nother:\n  flutter-version: 3.47.7\n")
        self.assertEqual(sdk.select_version(self.checkout, self.workflow),
                         {"version": "3.47.7", "source": "legacy-workflow", "path": self.workflow})
        for contents in ("with:\n  flutter-version: 3.47.7\n  flutter-version: 3.47.9\n",
                         "with:\n  flutter-version: ${{ inputs.version }}\n",
                         "with:\n  flutter-version: 3.47.x\n", "with: {}\n"):
            with self.subTest(contents=contents):
                self.path.write_text(contents)
                with self.assertRaises(ValueError):
                    sdk.select_version(self.checkout, self.workflow)

    def test_manifest_wins_and_malformed_manifest_never_falls_back(self):
        self.path.write_text("with:\n  flutter-version: 3.47.7\n")
        manifest = self.checkout / ".github/otzaria-sdk.json"
        pin = {"schemaVersion": 1, "status": "verified", "repository": "https://github.com/palmoni5/flutter.git",
               "baseVersion": "3.50.1", "dartSdkVersion": "3.14.0", "baseRevision": "a" * 40,
               "revision": "b" * 40, "engineRevision": "c" * 40}
        manifest.write_text(json.dumps(pin))
        self.assertEqual(sdk.select_version(self.checkout, self.workflow),
                         {"version": "3.50.1", "source": "manifest", "path": ".github/otzaria-sdk.json"})
        for contents in ("{", json.dumps({**pin, "status": "pending"}),
                         json.dumps({**pin, "revision": "main"})):
            with self.subTest(contents=contents):
                manifest.write_text(contents)
                with self.assertRaises(ValueError):
                    sdk.select_version(self.checkout, self.workflow)

    def test_missing_external_and_symbolic_sources_are_rejected(self):
        for name in (self.workflow, "../outside.yml", "/tmp/outside.yml", "..\\outside.yml"):
            with self.subTest(name=name), self.assertRaises(ValueError):
                sdk.select_version(self.checkout, name)
        outside = self.checkout / "other.yml"
        outside.write_text("flutter-version: 3.47.7\n")
        self.path.symlink_to(outside)
        with self.assertRaises(ValueError):
            sdk.select_version(self.checkout, self.workflow)

    def test_cli_appends_exact_outputs_without_changing_inputs(self):
        self.path.write_text('with:\n  flutter-version: "3.47.9"\n')
        before = self.path.read_bytes()
        output = self.checkout / "output"
        output.write_text("existing=value\n")
        result = subprocess.run(
            [sys.executable, str(Path(sdk.__file__).resolve()), "--checkout", str(self.checkout),
             "--legacy-workflow", self.workflow, "--github-output", str(output)],
            check=True, capture_output=True, text=True,
        )
        self.assertEqual(json.loads(result.stdout)["version"], "3.47.9")
        self.assertEqual(output.read_text(), "existing=value\nversion=3.47.9\nsource=legacy-workflow\npath=" + self.workflow + "\n")
        self.assertEqual(self.path.read_bytes(), before)


if __name__ == "__main__":
    unittest.main()
