"""Compare native indexing through the same Flutter-test harness on one host."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import statistics
import subprocess
import sys
import tempfile


HARNESS = "test/tool/perf_probe/indexing_native_probe_test.dart"
PROFILE_TARGET = "integration_test/indexing_native_probe_test.dart"
PROFILE_DRIVER = "test_driver/indexing_native_probe.dart"
PROFILE_WINDOW_SUPPORT = "integration_test/support/webview_probe_window.dart"
PROFILE_BUILD_HELPER = "tool/ci/prepare_native_build_dependencies.py"
PROFILE_BUILD_SUPPORT = [PROFILE_BUILD_HELPER, "tool/release/download_release_asset.sh"]
SUPPORT = [HARNESS, "integration_test/support/installed_plugin_pdf_fixture.dart",
           "test/support/search_engine_test_init.dart",
           "test/test_helpers/memory_cache_provider.dart"]
CASES = {(kind, economy) for kind in ("txt", "docx", "pdf", "pdf-recovery")
         for economy in (False, True)}
BOOK_TITLES = {f"book{index}" for index in range(8)}


def profile_build_command(flutter):
    return [flutter, 'build', 'windows', '--profile', '--no-pub',
            '--target=' + PROFILE_TARGET]


def profile_artifact_hashes(executable):
    executable = Path(executable)
    if executable.suffix.lower() != '.exe' or not executable.is_file():
        raise ValueError('A built Windows profile executable is required')
    if not (executable.parent / 'portable.marker').is_file():
        raise ValueError('Profile bundle must have its own portable.marker')
    files = {'otzaria.exe': executable,
             'data/app.so': executable.parent / 'data/app.so',
             'flutter_windows.dll': executable.parent / 'flutter_windows.dll'}
    for relative, path in files.items():
        if not path.is_file():
            raise ValueError(f'Missing profile application artifact: {relative}')
    return {relative: hashlib.sha256(path.read_bytes()).hexdigest()
            for relative, path in files.items()}


def prepare_profile_application(flutter, checkout, log):
    executable = checkout / 'build/windows/x64/runner/Profile/otzaria.exe'
    executable.parent.mkdir(parents=True, exist_ok=True)
    command([sys.executable, '-B', PROFILE_BUILD_HELPER, '--project-root', str(checkout),
             '--platform', 'windows', '--arch', 'x64', '--mode', 'profile', '--with-sentry'],
            checkout, log.with_name(log.stem + '-dependencies' + log.suffix))
    command(profile_build_command(flutter), checkout, log)
    (executable.parent / 'portable.marker').touch()
    return executable, profile_artifact_hashes(executable)


def verify_profile_artifacts(executable, expected):
    if profile_artifact_hashes(executable) != expected:
        raise ValueError('Profile application artifacts changed after their build')


def validate_profile_pair(artifacts):
    if artifacts['baseline']['flutter_windows.dll'] != artifacts['candidate']['flutter_windows.dll']:
        raise ValueError('Profile builds use different Flutter engine binaries')


def measurement_command(flutter, mode, application_binary=None):
    if mode == 'profile':
        if application_binary is None:
            raise ValueError('Profile measurements require a prebuilt application')
        application_binary = Path(application_binary)
        if application_binary.suffix.lower() != '.exe' or not application_binary.is_file():
            raise ValueError('Profile application executable is missing')
        return [flutter, 'drive', '--profile', '-d', 'windows', '--no-pub',
                '--target=' + PROFILE_TARGET, '--driver=' + PROFILE_DRIVER,
                '--use-application-binary=' + str(application_binary)]
    if mode != 'debug':
        raise ValueError('Unsupported measurement mode')
    return [flutter, 'test', '--no-pub', HARNESS, '--concurrency=1']


def command(args, cwd, log=None, env=None):
    process = subprocess.run(args, cwd=cwd, env=env, text=True,
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                             encoding="utf-8", errors="replace")
    if log:
        log.write_text(process.stdout, encoding="utf-8")
    if process.returncode:
        raise RuntimeError(f"Command failed ({process.returncode}): {args}; log={log}")
    return process.stdout.strip()


def validate(report):
    if report.get("schemaVersion") != 2:
        raise ValueError("Unsupported or absent indexing report schema")
    pdf_pages = report.get("pdfPageCount")
    if type(pdf_pages) is not int or pdf_pages <= 0:
        raise ValueError("Missing or invalid PDF page count")
    keys = [(row["case"], row["economy"]) for row in report["rows"]]
    if len(keys) != len(CASES) or set(keys) != CASES:
        raise ValueError("Missing, duplicated or unexpected indexing cases")
    for row in report["rows"]:
        expected = 8 * pdf_pages if row["case"].startswith("pdf") else 8000
        if row["documentsMatched"] != expected or row["books"] != 8:
            raise ValueError("Incomplete indexed corpus")
        if row["elapsedUs"] <= 0:
            raise ValueError("Invalid duration")
        if type(row.get("segmentCount")) is not int or row["segmentCount"] <= 0:
            raise ValueError("Missing or invalid committed segment count")
        stamps = row.get("textFingerprints", {})
        if set(stamps) != BOOK_TITLES or any(
                not re.fullmatch(r"[1-9][0-9]*", value) or int(value) >= 2**64
                for value in stamps.values()):
            raise ValueError("Missing, zero or invalid per-book text fingerprints")
        digest = hashlib.sha256(json.dumps(sorted(stamps.items()), ensure_ascii=False,
                                          separators=(",", ":")).encode("utf-8")).hexdigest()
        if row.get("textFingerprintSha256") != digest:
            raise ValueError("Per-book text fingerprint digest disagrees")
        per_book = row.get("hitsPerBook", {})
        if set(per_book) != BOOK_TITLES or any(value != expected // 8 for value in per_book.values()):
            raise ValueError("Missing or incomplete per-book matches")
        if not re.fullmatch(r"[0-9a-f]{64}", row.get("hitContentSha256", "")):
            raise ValueError("Missing canonical result content digest")
    for key in ("loadedEngineSha256", "pdfiumSha256"):
        if not re.fullmatch(r"[0-9a-f]{64}", report.get(key, "")):
            raise ValueError(f"Loaded native binary identity missing: {key}")
    if not report.get("loadedEnginePath"):
        raise ValueError("Loaded engine path missing")


def compare(samples):
    reference = samples[0]["report"]
    for sample in samples:
        report = sample["report"]
        validate(report)
        for key in ("manifest", "buildMode", "pdfPageCount", "os", "dartVersion", "processors", "cacheState",
                    "loadedEngineSha256", "pdfiumSha256"):
            if report[key] != reference[key]:
                raise ValueError(f"Non-comparable metadata: {key}")
    measured = [sample for sample in samples if not sample["warmup"]]
    results = []
    for kind, economy in sorted(CASES):
        by_role = {}
        iterations_by_role = {}
        fingerprints = set()
        hit_contents = set()
        for role in ("baseline", "candidate"):
            iterations = {}
            for sample in measured:
                if sample['role'] != role:
                    continue
                iteration = sample.get('iteration')
                if type(iteration) is not int or iteration < 0:
                    raise ValueError('Measured samples require a non-negative integer iteration')
                if iteration in iterations:
                    raise ValueError(f'Duplicate measured iteration: {role}, {iteration}')
                iterations[iteration] = next(row for row in sample['report']['rows']
                                             if row['case'] == kind and row['economy'] == economy)
            iterations_by_role[role] = iterations
            rows = list(iterations.values())
            if len(rows) < 5:
                raise ValueError("At least five measured repetitions per source required")
            fingerprints.update(row["textFingerprintSha256"] for row in rows)
            hit_contents.update(row["hitContentSha256"] for row in rows)
            median = statistics.median(row["elapsedUs"] for row in rows)
            by_role[role] = {"medianMs": median / 1000,
                             "documentsPerSecond": rows[0]["documentsMatched"] * 1_000_000 / median,
                             "rssBytesAfterMedian": statistics.median(row["rssBytesAfter"] for row in rows),
                             "peakRssBytesProcessMedian": statistics.median(row["peakRssBytesProcess"] for row in rows),
                             "segmentCountMedian": statistics.median(row["segmentCount"] for row in rows),
                             "samples": len(rows)}
        if len(fingerprints) != 1:
            raise ValueError(f"Indexed contents changed: {kind}, economy={economy}")
        if len(hit_contents) != 1:
            raise ValueError(f"Result contents changed: {kind}, economy={economy}")
        if iterations_by_role['baseline'].keys() != iterations_by_role['candidate'].keys():
            raise ValueError('Baseline and candidate measured iterations do not match')
        pairs = []
        for iteration in sorted(iterations_by_role['baseline']):
            baseline = iterations_by_role['baseline'][iteration]['elapsedUs']
            candidate = iterations_by_role['candidate'][iteration]['elapsedUs']
            pairs.append({'iteration': iteration, 'baselineMs': baseline / 1000,
                          'candidateMs': candidate / 1000,
                          'durationRatio': candidate / baseline,
                          'durationDeltaMs': (candidate - baseline) / 1000})
        results.append({"case": kind, "economy": economy, **by_role,
                        "durationRatio": by_role["candidate"]["medianMs"] / by_role["baseline"]["medianMs"],
                        "durationRatioBasis": "ratio of group medians",
                        "paired": {'medianDurationRatio': statistics.median(pair['durationRatio'] for pair in pairs),
                                   'medianDurationDeltaMs': statistics.median(pair['durationDeltaMs'] for pair in pairs),
                                   'candidateSlowerPairs': sum(pair['durationDeltaMs'] > 0 for pair in pairs),
                                   'pairs': len(pairs), 'rows': pairs}})
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", required=True)
    parser.add_argument("--candidate", required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--repetitions", type=int, default=5)
    parser.add_argument("--warmups", type=int, default=1)
    parser.add_argument("--mode", choices=['debug', 'profile'], default='debug')
    parser.add_argument("--pdf-pages", type=int, default=4)
    args = parser.parse_args()
    for commit in (args.baseline, args.candidate):
        if not re.fullmatch(r"[0-9a-f]{40}", commit):
            parser.error("Sources must be full immutable commit SHAs")
    if args.repetitions < 5 or args.warmups < 1:
        parser.error("Require at least five measured repetitions and one warmup")
    if args.pdf_pages <= 0:
        parser.error("PDF page count must be positive")
    root = Path(command(["git", "rev-parse", "--show-toplevel"], Path.cwd()))
    flutter = shutil.which("flutter.bat" if os.name == "nt" else "flutter")
    if not flutter:
        parser.error("Flutter SDK not found")
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    snapshots = {}
    samples = []
    shared_engine = None
    profile_applications = {}
    profile_artifacts = {}
    with tempfile.TemporaryDirectory(prefix="otz-idx-", dir=os.environ.get('RUNNER_TEMP')) as temporary:
        scratch = Path(temporary)
        try:
            for role, commit in (("baseline", args.baseline), ("candidate", args.candidate)):
                checkout = scratch / role
                command(["git", "worktree", "add", "--detach", str(checkout), commit], root)
                snapshots[role] = checkout
                support = SUPPORT + ([PROFILE_TARGET, PROFILE_DRIVER, PROFILE_WINDOW_SUPPORT,
                                      *PROFILE_BUILD_SUPPORT]
                                     if args.mode == 'profile' else [])
                for relative in support:
                    target = checkout / relative
                    target.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copy2(root / relative, target)
                command([flutter, "pub", "get", "--enforce-lockfile"], checkout, output / f"{role}-pub.log")
            locks = [hashlib.sha256((path / "pubspec.lock").read_bytes()).hexdigest()
                     for path in snapshots.values()]
            if locks[0] != locks[1]:
                raise ValueError("Lockfiles differ; this experiment isolates app-code changes")
            if args.mode == 'profile':
                for role, checkout in snapshots.items():
                    executable, artifacts = prepare_profile_application(
                        flutter, checkout, output / f'{role}-profile-build.log')
                    profile_applications[role] = executable
                    profile_artifacts[role] = artifacts
                validate_profile_pair(profile_artifacts)
            for iteration in range(args.warmups + args.repetitions):
                order = ("baseline", "candidate") if iteration % 2 == 0 else ("candidate", "baseline")
                for role in order:
                    name = f"{iteration:02}-{role}"
                    raw = output / f"{name}.json"
                    env = dict(os.environ, OTZARIA_INDEXING_PROBE_OUT=str(raw),
                               OTZARIA_INDEXING_PROBE_ROOT=str(snapshots[role]),
                               OTZARIA_INDEXING_PROBE_PDF_PAGES=str(args.pdf_pages))
                    if shared_engine:
                        env.update(OTZARIA_SEARCH_ENGINE_LIBRARY_PATH=shared_engine[0],
                                   OTZARIA_EXPECTED_SEARCH_ENGINE_SHA256=shared_engine[1])
                    executable = profile_applications.get(role)
                    if executable is not None:
                        verify_profile_artifacts(executable, profile_artifacts[role])
                    try:
                        command(measurement_command(flutter, args.mode, executable),
                                snapshots[role], output / f"{name}.log", env)
                    finally:
                        if executable is not None:
                            verify_profile_artifacts(executable, profile_artifacts[role])
                    report = json.loads(raw.read_text(encoding="utf-8"))
                    validate(report)
                    if report['pdfPageCount'] != args.pdf_pages:
                        raise ValueError('Measured PDF page count differs from requested experiment')
                    if shared_engine is None:
                        loaded = Path(report["loadedEnginePath"])
                        if not loaded.is_file():
                            raise ValueError("Loaded engine disappeared before paired measurement")
                        shared = scratch / "shared-native" / loaded.name
                        shared.parent.mkdir()
                        shutil.copy2(loaded, shared)
                        shared_engine = (str(shared), report["loadedEngineSha256"])
                    samples.append({"role": role, "iteration": iteration,
                                    "warmup": iteration < args.warmups, "report": report,
                                    "applicationArtifactsSha256": profile_artifacts.get(role)})
                    (output / "raw.json").write_text(json.dumps(samples, ensure_ascii=False, indent=2), encoding="utf-8")
            result = {"baseline": args.baseline, "candidate": args.candidate,
                      "measurementMode": args.mode,
                      "pdfPageCount": args.pdf_pages,
                      "profileApplications": {role: {'executable': str(executable),
                                                      'sha256': profile_artifacts[role]}
                                              for role, executable in profile_applications.items()},
                      "profilePreparationSha256": {relative: hashlib.sha256((root / relative).read_bytes()).hexdigest()
                                                   for relative in PROFILE_BUILD_SUPPORT}
                                                  if args.mode == 'profile' else {},
                      "lockSha256": locks[0],
                      "harnessSha256": hashlib.sha256((root / HARNESS).read_bytes()).hexdigest(),
                      "limitations": ["Flutter test debug harness; not release app performance" if args.mode == 'debug'
                                       else "Flutter profile AOT in a minimal native window; not the full application UI",
                                      "OS caches uncontrolled; fresh app index/cache per case",
                                      "No UI frame or concurrent-search measurement",
                                      "Peak RSS is cumulative per process, not attributable to one case",
                                      "Metadata preparation and indexing; excludes folder discovery and worker import cache"],
                      "comparisons": compare(samples)}
            (output / "comparison.json").write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding="utf-8")
            print(json.dumps(result, ensure_ascii=False, indent=2))
        finally:
            for checkout in snapshots.values():
                command(["git", "worktree", "remove", "--force", str(checkout)], root)


if __name__ == "__main__":
    main()
