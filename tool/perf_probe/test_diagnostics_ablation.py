import json
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import run_diagnostics_ablation as ablation


class AblationContracts(unittest.TestCase):
    def report(self):
        return {'pdfPageCount': 600, 'rows': [{'diagnosticsMeasure': 'off', 'yieldAblation': {
            'frameWaits': 1, 'frameTimeouts': 1, 'eventLoopYields': 8, 'frameWaitUs': 50000}}]}

    @patch.object(ablation.pair, 'validate')
    def test_modes_and_yield_counters_are_checked(self, validate):
        ablation.validate_ablation(self.report(), 'off')
        validate.assert_called_once()
        with self.assertRaises(ValueError):
            ablation.validate_ablation(self.report(), 'on')
        report = self.report()
        report['rows'][0]['yieldAblation']['frameTimeouts'] = 2
        with self.assertRaises(ValueError):
            ablation.validate_ablation(report, 'off')
        report = self.report()
        report['rows'][0]['yieldAblation'] = dict.fromkeys(
            report['rows'][0]['yieldAblation'], 0)
        with self.assertRaises(ValueError):
            ablation.validate_ablation(report, 'off')

    @patch.object(ablation.pair, 'validate')
    def test_pdf_fixture_is_fixed(self, _):
        report = self.report()
        report['pdfPageCount'] = 4
        with self.assertRaises(ValueError):
            ablation.validate_ablation(report, 'off')

    def test_launch_checks_same_artifacts_before_and_after(self):
        from tempfile import TemporaryDirectory
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / '01-baseline.json').write_text(json.dumps(self.report()))
            with patch.object(ablation.pair, 'verify_profile_artifacts') as verify, \
                    patch.object(ablation.pair, 'measurement_command', return_value=['drive']), \
                    patch.object(ablation.pair, 'command', return_value='sha') as command, \
                    patch.object(ablation, 'validate_ablation') as validate:
                sample = ablation.launch(root, root, root / 'app.exe', {'hash': 'a'}, 'flutter', 1, 'baseline')
                self.assertEqual(verify.call_count, 2)
                self.assertEqual(command.call_args_list[0].args[1], root)
                self.assertEqual(command.call_args_list[0].args[3]['OTZARIA_DIAGNOSTICS_MEASURE'], 'off')
                self.assertEqual(sample['sourceSha'], ablation.SUBJECT)
                self.assertFalse(sample['warmup'])
                validate.assert_called_once()


if __name__ == '__main__':
    unittest.main()
