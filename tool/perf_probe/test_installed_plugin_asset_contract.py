"""Synthetic report validation only; the installed-app job supplies WPE evidence."""

import json
from pathlib import Path
import tempfile
import unittest

from installed_plugin_asset_contract import asset_origin_errors
from run_installed_plugin_linux import require_linux_result

FIXTURES = Path(__file__).resolve().parents[2] / 'test/tool/perf_probe/fixtures'


def fixture():
    return json.loads((FIXTURES / 'installed_plugin_assets.json').read_text())


class AssetContractTest(unittest.TestCase):
    def test_complete_observations(self):
        self.assertEqual(asset_origin_errors(fixture()), [])

    def test_missing_and_boot_only_reports(self):
        for value in (None, {}, {'ready': True, 'sdkBooted': True}):
            with self.subTest(value=value):
                self.assertTrue(asset_origin_errors(value))

    def test_each_mutated_observation_is_rejected(self):
        cases = json.loads((FIXTURES / 'installed_plugin_asset_negative_cases.json').read_text())
        for case in cases:
            with self.subTest(case=case['name']):
                value = fixture()
                parent = value
                for component in case['path'][:-1]:
                    parent = parent[component]
                parent[case['path'][-1]] = case['value']
                self.assertTrue(asset_origin_errors(value))

    def test_each_boundary_is_required_once(self):
        missing = fixture()
        missing['observations'].pop()
        self.assertTrue(asset_origin_errors(missing))
        duplicate = fixture()
        duplicate['observations'].append(duplicate['observations'][0])
        self.assertTrue(asset_origin_errors(duplicate))

    def test_linux_runner_rejects_boot_pass_without_asset_observations(self):
        report = {'status': 'passed', 'platform': 'linux', 'buildMode': 'profile',
                  'errors': [], 'contractErrors': [], 'policyRestored': True,
                  'runId': 'synthetic-asset-contract', 'phases': [
                      {'name': name, 'status': 'passed'} for name in ('minimize', 'hide')]}
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            path = root / 'run-synthetic' / 'report.json'
            path.parent.mkdir()
            path.write_text(json.dumps({'installedPluginProbe': report}))
            with self.assertRaisesRegex(RuntimeError, 'Plugin assets: Missing actual-app'):
                require_linux_result(root)


if __name__ == '__main__':
    unittest.main()
