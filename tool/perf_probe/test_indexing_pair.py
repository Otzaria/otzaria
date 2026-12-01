import copy
import hashlib
import json
import unittest

from tool.perf_probe.run_indexing_pair import CASES, compare, validate


def fixture():
    stamps = {f"book{index}": str(index + 1) for index in range(8)}
    fingerprint = hashlib.sha256(json.dumps(sorted(stamps.items()), separators=(",", ":")).encode()).hexdigest()
    return {"schemaVersion": 2, "manifest": {"txt": "abc"}, "buildMode": "test",
            "os": "windows", "dartVersion": "test", "processors": 8,
            "cacheState": "fresh", "loadedEnginePath": "engine",
            "loadedEngineSha256": "c" * 64, "pdfiumSha256": "d" * 64,
            "rows": [{"case": kind, "economy": economy, "elapsedUs": 1000,
                      "documentsMatched": 32 if kind.startswith("pdf") else 8000,
                      "books": 8, "textFingerprints": dict(stamps),
                      "textFingerprintSha256": fingerprint,
                      "hitsPerBook": {title: 4 if kind.startswith("pdf") else 1000 for title in stamps},
                      "hitContentSha256": "a" * 64,
                      "rssBytesAfter": 10, "peakRssBytesProcess": 20}
                     for kind, economy in sorted(CASES)]}


class IndexingPairTests(unittest.TestCase):
    def samples(self):
        return [{"role": role, "warmup": iteration == 0, "report": fixture()}
                for iteration in range(6) for role in ("baseline", "candidate")]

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
