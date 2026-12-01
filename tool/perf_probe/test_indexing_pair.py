import copy
import hashlib
import json
import unittest

from tool.perf_probe.run_indexing_pair import CASES, compare, measurement_command, validate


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
        profile = measurement_command('flutter', 'profile')
        debug = measurement_command('flutter', 'debug')
        self.assertEqual(profile[:5], ['flutter', 'drive', '--profile', '-d', 'windows'])
        self.assertIn('--target=integration_test/indexing_native_probe_test.dart', profile)
        self.assertIn('--driver=test_driver/indexing_native_probe.dart', profile)
        self.assertEqual(debug[:2], ['flutter', 'test'])
        with self.assertRaises(ValueError):
            measurement_command('flutter', 'release')

    def samples(self, pdf_pages=4):
        return [{"role": role, "warmup": iteration == 0, "report": fixture(pdf_pages)}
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
