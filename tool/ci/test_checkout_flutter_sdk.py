import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import textwrap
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

    def test_store_workflows_resolve_sdk_from_the_released_checkout(self):
        root = Path(sdk.__file__).resolve().parents[2]
        checkout = self.checkout.resolve()
        control = checkout / "control"

        def git(repo, *arguments):
            return subprocess.check_output(["git", "-C", str(repo), *arguments], text=True).strip()

        git(checkout, "init", "--quiet")
        self.path.write_text("with:\n  flutter-version: 3.47.7\n")
        git(checkout, "add", self.workflow)
        git(checkout, "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
            "commit", "--quiet", "-m", "released app")
        control.mkdir()
        git(control, "init", "--quiet")
        for name in ("checkout_flutter_sdk.py", "flutter_sdk_identity.py"):
            relative = Path("tool/ci") / name
            (control / relative).parent.mkdir(parents=True, exist_ok=True)
            (control / relative).write_bytes((root / relative).read_bytes())
        git(control, "add", "tool/ci")
        git(control, "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
            "commit", "--quiet", "-m", "workflow tools")
        git(checkout, "remote", "add", "origin", str(control))
        control_sha = git(control, "rev-parse", "HEAD")
        self.assertNotEqual(control_sha, git(checkout, "rev-parse", "HEAD"))
        action = checkout / ".github/actions/setup-flutter/action.yml"
        manifest = checkout / ".github/otzaria-sdk.json"
        output = checkout / "github-output"
        environment = {**os.environ, "GITHUB_WORKFLOW_SHA": control_sha,
                       "RUNNER_TEMP": str(checkout), "GITHUB_OUTPUT": str(output)}

        for store in ("app-store", "google-play", "microsoft-store"):
            workflow = (root / f".github/workflows/deploy-{store}.yml").read_text()
            step = re.search(r"(?ms)^      - name: Resolve release Flutter SDK\n(.*?)(?=^      - name:)", workflow)
            self.assertIsNotNone(step, store)
            script = textwrap.dedent(step[1].split("        run: |\n", 1)[1])
            for version, source, has_action in (("3.47.7", "legacy-workflow", False),
                                                ("3.47.9", "legacy-workflow", True),
                                                ("3.50.1", "manifest", True)):
                with self.subTest(store=store, version=version):
                    self.path.write_text(f"with:\n  flutter-version: {version}\n")
                    if has_action:
                        action.parent.mkdir(parents=True, exist_ok=True)
                        action.write_text("name: setup")
                    else:
                        action.unlink(missing_ok=True)
                    if source == "manifest":
                        manifest.write_bytes((root / ".github/otzaria-sdk.json").read_bytes())
                    else:
                        manifest.unlink(missing_ok=True)
                    output.unlink(missing_ok=True)
                    subprocess.run(["bash", "-c", script], cwd=checkout, env=environment,
                                   check=True, capture_output=True, text=True)
                    values = dict(line.split("=", 1) for line in output.read_text().splitlines())
                    self.assertEqual((values["version"], values["source"]), (version, source))

            def uses_action(block, name, tag):
                # The external action may be referenced by its tag or, as the supply-chain policy of the release
                # workflows requires (tool/signing/tests/test_supply_chain.py), by a 40-character commit SHA with
                # the version in a comment; both are the same step.
                for line in block.splitlines():
                    stripped = line.strip()
                    if stripped == f"uses: {name}":
                        return tag is None
                    if tag is not None and stripped.startswith(f"uses: {name}@"):
                        ref = stripped[len(f"uses: {name}@"):].split(" # ")[0]
                        if ref == tag or re.fullmatch("[0-9a-f]{40}", ref):
                            return True
                return False

            for action_source, name, tag in (("manifest", "./.github/actions/setup-flutter", None),
                                             ("legacy-workflow", "subosito/flutter-action", "v2")):
                matching_step = next(block for block in workflow.split("\n      - name:")
                                     if uses_action(block, name, tag))
                self.assertIn(f"steps.release-sdk.outputs.source == '{action_source}'", matching_step)
                self.assertIn("flutter-version: ${{ steps.release-sdk.outputs.version }}", matching_step)


if __name__ == "__main__":
    unittest.main()
