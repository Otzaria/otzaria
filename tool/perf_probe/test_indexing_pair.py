import copy
import hashlib
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

from tool.perf_probe.run_indexing_pair import (
    CASES, PROFILE_BUILD_HELPER, compare, measurement_command, prepare_profile_application,
    profile_artifact_hashes, profile_build_command, validate, validate_profile_pair,
    verify_profile_artifacts,
)


def fixture(pdf_pages=4):
    stamps = {f"book{index}": str(index + 1) for index in range(8)}
    fingerprint = hashlib.sha256(json.dumps(sorted(stamps.items()), separators=(",", ":")).encode()).hexdigest()
    return {"schemaVersion": 2, "manifest": {"txt": "abc"}, "buildMode": "test",
            "pdfPageCount": pdf_pages,
            "os": "windows", "dartVersion": "test", "processors": 8,
            "cacheState": "fresh", "loadedEnginePath": "engine",
            "loadedEngineSha256": "c" * 64, "pdfiumSha256": "d" * 64,
            "rows": [{"case": kind, "economy": economy, "elapsedUs": 1000,
                      "documentsMatched": 8 * pdf_pages if kind.startswith("pdf") else 8000,
                      "books": 8, "segmentCount": 2, "textFingerprints": dict(stamps),
                      "textFingerprintSha256": fingerprint,
                      "hitsPerBook": {title: pdf_pages if kind.startswith("pdf") else 1000 for title in stamps},
                      "hitContentSha256": "a" * 64,
                      "rssBytesAfter": 10, "peakRssBytesProcess": 20}
                     for kind, economy in sorted(CASES)]}


class IndexingPairTests(unittest.TestCase):
    def test_profile_uses_native_drive_and_debug_uses_test(self):
        with tempfile.TemporaryDirectory() as temporary:
            executable = Path(temporary) / 'otzaria.exe'
            executable.write_bytes(b'launcher')
            profile = measurement_command('flutter', 'profile', executable)
            self.assertIn('--use-application-binary=' + str(executable), profile)
            with self.assertRaises(ValueError):
                measurement_command('flutter', 'profile', executable.with_name('missing.exe'))
            with self.assertRaises(ValueError):
                measurement_command('flutter', 'profile', executable.parent)
        debug = measurement_command('flutter', 'debug')
        self.assertEqual(profile[:5], ['flutter', 'drive', '--profile', '-d', 'windows'])
        self.assertIn('--target=integration_test/indexing_native_probe_test.dart', profile)
        self.assertIn('--driver=test_driver/indexing_native_probe.dart', profile)
        self.assertEqual(debug[:2], ['flutter', 'test'])
        with self.assertRaises(ValueError):
            measurement_command('flutter', 'release')
        with self.assertRaises(ValueError):
            measurement_command('flutter', 'profile')
        self.assertEqual(profile_build_command('flutter'), [
            'flutter', 'build', 'windows', '--profile', '--no-pub',
            '--target=integration_test/indexing_native_probe_test.dart'])

    def test_profile_build_creates_portable_bundle_after_build_before_launch(self):
        with tempfile.TemporaryDirectory() as temporary:
            checkout = Path(temporary)
            executable = checkout / 'build/windows/x64/runner/Profile/otzaria.exe'
            operations = []

            def build(args, cwd, log):
                self.assertEqual(cwd, checkout)
                self.assertFalse((executable.parent / 'portable.marker').exists())
                if not operations:
                    self.assertEqual(args, [sys.executable, '-B', PROFILE_BUILD_HELPER,
                                     '--project-root', str(checkout), '--platform', 'windows',
                                     '--arch', 'x64', '--mode', 'profile', '--with-sentry'])
                    operations.append('prepare')
                    return
                self.assertEqual(operations, ['prepare'])
                self.assertEqual(args, profile_build_command('flutter'))
                operations.append('build')
                executable.write_bytes(b'launcher')
                (executable.parent / 'data').mkdir()
                (executable.parent / 'data/app.so').write_bytes(b'aot')
                (executable.parent / 'flutter_windows.dll').write_bytes(b'engine')

            with patch('tool.perf_probe.run_indexing_pair.command', side_effect=build) as mocked:
                actual, hashes = prepare_profile_application('flutter', checkout, checkout / 'build.log')
            self.assertEqual(mocked.call_count, 2)
            self.assertEqual(operations, ['prepare', 'build'])
            self.assertEqual(actual, executable)
            self.assertTrue((executable.parent / 'portable.marker').is_file())
            self.assertEqual(set(hashes), {'otzaria.exe', 'data/app.so', 'flutter_windows.dll'})
            verify_profile_artifacts(executable, hashes)
            for name in hashes:
                path = executable.parent / name
                original = path.read_bytes()
                path.write_bytes(original + b'changed')
                with self.assertRaisesRegex(ValueError, 'artifacts changed'):
                    verify_profile_artifacts(executable, hashes)
                path.unlink()
                with self.assertRaises(ValueError):
                    profile_artifact_hashes(executable)
                path.write_bytes(original)
            (executable.parent / 'portable.marker').unlink()
            with self.assertRaisesRegex(ValueError, 'portable.marker'):
                profile_artifact_hashes(executable)

    def test_profile_dependency_failure_does_not_start_build(self):
        with tempfile.TemporaryDirectory() as temporary:
            checkout = Path(temporary)
            with patch('tool.perf_probe.run_indexing_pair.command',
                       side_effect=RuntimeError('Dependency download failed')) as mocked:
                with self.assertRaisesRegex(RuntimeError, 'Dependency download failed'):
                    prepare_profile_application('flutter', checkout, checkout / 'build.log')
            mocked.assert_called_once()
            self.assertEqual(mocked.call_args.args[0][2], PROFILE_BUILD_HELPER)

    def test_profile_pair_requires_identical_flutter_engine(self):
        baseline = {'otzaria.exe': 'a', 'data/app.so': 'b', 'flutter_windows.dll': 'c'}
        candidate = {'otzaria.exe': 'd', 'data/app.so': 'e', 'flutter_windows.dll': 'c'}
        validate_profile_pair({'baseline': baseline, 'candidate': candidate})
        candidate['flutter_windows.dll'] = 'changed'
        with self.assertRaisesRegex(ValueError, 'different Flutter engine'):
            validate_profile_pair({'baseline': baseline, 'candidate': candidate})

    def samples(self, pdf_pages=4):
        return [{"role": role, "iteration": iteration,
                 "warmup": iteration == 0, "report": fixture(pdf_pages)}
                for iteration in range(6) for role in ("baseline", "candidate")]

    def test_pdf_page_count_requires_exact_per_book_results(self):
        samples = self.samples(pdf_pages=600)
        self.assertEqual(len(compare(samples)), 8)
        for count in [None, 0, -1, True, 4.5, "600"]:
            report = fixture()
            report['pdfPageCount'] = count
            with self.assertRaises(ValueError):
                validate(report)
        for field, value in [('documentsMatched', 32),
                             ('hitsPerBook', {f'book{i}': 4 for i in range(8)})]:
            report = fixture(pdf_pages=600)
            row = next(row for row in report['rows'] if row['case'] == 'pdf')
            row[field] = value
            with self.assertRaises(ValueError):
                validate(report)
        samples[-1]['report'] = fixture(pdf_pages=4)
        with self.assertRaisesRegex(ValueError, 'pdfPageCount'):
            compare(samples)

    def test_complete_comparison_excludes_warmup(self):
        samples = self.samples()
        samples[0]["report"]["rows"][0]["elapsedUs"] = 1000000
        result = compare(samples)
        self.assertEqual(len(result), 8)
        self.assertTrue(all(row["durationRatio"] == 1 for row in result))
        self.assertTrue(all(row["baseline"]["samples"] == 5 for row in result))
        self.assertTrue(all(row['paired']['pairs'] == 5 for row in result))
        self.assertTrue(all(row['paired']['candidateSlowerPairs'] == 0 for row in result))

    def test_pairing_by_iteration_preserves_majority_when_group_medians_reverse(self):
        samples = self.samples()
        durations = {'baseline': [10000, 20000, 30000, 100000, 200000],
                     'candidate': [40000, 15000, 25000, 90000, 150000]}
        for sample in samples:
            if sample['warmup']:
                continue
            for row in sample['report']['rows']:
                row['elapsedUs'] = durations[sample['role']][sample['iteration'] - 1]
        for result in compare(list(reversed(samples))):
            self.assertGreater(result['durationRatio'], 1)
            paired = result['paired']
            self.assertAlmostEqual(paired['medianDurationRatio'], 5 / 6)
            self.assertEqual(paired['medianDurationDeltaMs'], -5)
            self.assertEqual(paired['candidateSlowerPairs'], 1)
            self.assertEqual(paired['pairs'], 5)
            self.assertEqual([row['iteration'] for row in paired['rows']], [1, 2, 3, 4, 5])
            self.assertEqual(paired['rows'][0], {'iteration': 1, 'baselineMs': 10,
                             'candidateMs': 40, 'durationRatio': 4, 'durationDeltaMs': 30})

    def test_duplicate_missing_or_invalid_pair_iterations_are_rejected(self):
        for mutate in [lambda samples: samples.append(copy.deepcopy(samples[-1])),
                       lambda samples: samples[-1].update(iteration=99),
                       lambda samples: samples[-1].update(iteration=True),
                       lambda samples: samples[-1].pop('iteration')]:
            samples = self.samples()
            mutate(samples)
            with self.assertRaises(ValueError):
                compare(samples)

    def test_partial_duplicate_or_zero_time_is_rejected(self):
        for mutate in [lambda r: r["rows"].pop(),
                       lambda r: r["rows"].append(copy.deepcopy(r["rows"][0])),
                       lambda r: r["rows"][0].update(elapsedUs=0),
                       lambda r: r["rows"][0].update(segmentCount=0),
                       lambda r: r["rows"][0].update(segmentCount=True),
                       lambda r: r["rows"][0].update(documentsMatched=0)]:
            report = fixture()
            mutate(report)
            with self.assertRaises(ValueError):
                validate(report)

    def test_input_mode_or_fingerprint_changes_are_rejected(self):
        for mutate in [lambda r: r.update(buildMode="release"),
                       lambda r: r.update(manifest={"txt": "changed"}),
                       lambda r: r.update(loadedEngineSha256="e" * 64),
                       lambda r: r.update(pdfiumSha256="e" * 64),
                       lambda r: r["rows"][0].update(hitContentSha256="b" * 64),
                       lambda r: r["rows"][0].update(textFingerprintSha256="b" * 64)]:
            samples = self.samples()
            mutate(samples[-1]["report"])
            with self.assertRaises(ValueError):
                compare(samples)

    def test_too_few_repetitions_are_rejected(self):
        with self.assertRaises(ValueError):
            compare(self.samples()[:-2])

    def test_unverifiable_or_misassigned_book_contents_are_rejected(self):
        for mutate in [lambda row: row["textFingerprints"].update(book0="0"),
                       lambda row: row["textFingerprints"].pop("book0"),
                       lambda row: row["hitsPerBook"].pop("book0"),
                       lambda row: row["hitsPerBook"].update(book0=0),
                       lambda row: row["textFingerprints"].update(book0="999")]:
            report = fixture()
            mutate(report["rows"][0])
            with self.assertRaises(ValueError):
                validate(report)

    def test_changed_text_is_rejected_even_with_self_consistent_digest(self):
        samples = self.samples()
        row = samples[-1]["report"]["rows"][0]
        row["textFingerprints"]["book0"] = "999"
        row["textFingerprintSha256"] = hashlib.sha256(json.dumps(
            sorted(row["textFingerprints"].items()), separators=(",", ":")).encode()).hexdigest()
        with self.assertRaises(ValueError):
            compare(samples)


if __name__ == "__main__":
    unittest.main()
