"""Experimental same-binary diagnostics timing ablation; never a PR runtime change."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil

import run_indexing_pair as pair

SUBJECT = 'c5b82bee4cdc1e53295a8603eb85a8b8bc73ec2a'
ROLES = {'baseline': 'off', 'candidate': 'on'}


def validate_ablation(report, mode):
    pair.validate(report)
    if report['pdfPageCount'] != 600:
        raise ValueError('Ablation requires the fixed 600-page PDF fixture')
    for row in report['rows']:
        if row.get('diagnosticsMeasure') != mode:
            raise ValueError('Runtime mode does not match requested ablation role')
        yields = row.get('yieldAblation', {})
        for key in ('frameWaits', 'frameTimeouts', 'eventLoopYields', 'frameWaitUs'):
            if type(yields.get(key)) is not int or yields[key] < 0:
                raise ValueError('Missing or invalid yield counter: ' + key)
        if yields['frameTimeouts'] > yields['frameWaits']:
            raise ValueError('More frame timeouts than frame waits')
        if yields['frameWaits'] + yields['eventLoopYields'] <= 0:
            raise ValueError('Yield instrumentation did not observe indexing work')


def launch(root, output, executable, artifacts, flutter, iteration, role):
    name = f'{iteration:02}-{role}'
    raw = output / (name + '.json')
    env = dict(os.environ, OTZARIA_INDEXING_PROBE_OUT=str(raw),
               OTZARIA_INDEXING_PROBE_ROOT=str(root),
               OTZARIA_INDEXING_PROBE_PDF_PAGES='600',
               OTZARIA_DIAGNOSTICS_MEASURE=ROLES[role],
               OTZARIA_YIELD_ABLATION='1')
    pair.verify_profile_artifacts(executable, artifacts)
    try:
        pair.command(pair.measurement_command(flutter, 'profile', executable),
                     root, output / (name + '.log'), env)
    finally:
        pair.verify_profile_artifacts(executable, artifacts)
    report = json.loads(raw.read_text(encoding='utf-8'))
    validate_ablation(report, ROLES[role])
    return {'role': role, 'roleMeaning': 'pass-through' if role == 'baseline' else 'timed measure',
            'iteration': iteration, 'warmup': iteration == 0,
            'sourceSha': SUBJECT, 'experimentalSha': pair.command(['git', 'rev-parse', 'HEAD'], root),
            'applicationArtifactsSha256': artifacts, 'report': report}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    root = Path(pair.command(['git', 'rev-parse', '--show-toplevel'], Path.cwd()))
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    flutter = shutil.which('flutter.bat' if os.name == 'nt' else 'flutter')
    if not flutter:
        parser.error('Flutter SDK is unavailable')
    experimental = pair.command(['git', 'rev-parse', 'HEAD'], root)
    pair.command(['git', 'merge-base', '--is-ancestor', SUBJECT, experimental], root)
    source_patch = pair.command(['git', 'diff', SUBJECT, experimental], root)
    (output / 'experimental.patch').write_text(source_patch, encoding='utf-8')
    sources = [pair.HARNESS, pair.PROFILE_TARGET, pair.PROFILE_DRIVER,
               pair.PROFILE_WINDOW_SUPPORT, *pair.PROFILE_BUILD_SUPPORT,
               'tool/perf_probe/run_diagnostics_ablation.py',
               'tool/perf_probe/run_indexing_pair.py',
               'lib/indexing/models/indexing_run_diagnostics.dart',
               'lib/indexing/utils/indexing_yield.dart']
    identity = {'subject': SUBJECT, 'experimentalCommit': experimental,
                'observedDevAtPreparation': '98768a61c5e502a7f44216c54b29183b66dd87ad',
                'roleMeaning': {'baseline': 'measure returns action() directly',
                                'candidate': 'original async timed measure wrapper'},
                'sameBinary': True, 'yieldInstrumentationEnabledForBoth': True,
                'workingDirectory': str(root),
                'sourcesSha256': {p: hashlib.sha256((root / p).read_bytes()).hexdigest() for p in sources}}
    for relative in sources:
        target = output / 'sources' / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(root / relative, target)
    (output / 'identity.json').write_text(json.dumps(identity, indent=2), encoding='utf-8')
    executable, artifacts = pair.prepare_profile_application(flutter, root, output / 'build-once.log')
    identity['applicationArtifactsSha256'] = artifacts
    (output / 'identity.json').write_text(json.dumps(identity, indent=2), encoding='utf-8')
    samples = []
    for iteration in range(6):
        order = ('baseline', 'candidate') if iteration % 2 == 0 else ('candidate', 'baseline')
        for role in order:
            samples.append(launch(root, output, executable, artifacts, flutter, iteration, role))
            (output / 'raw.json').write_text(json.dumps(samples, ensure_ascii=False, indent=2), encoding='utf-8')
    comparisons = pair.compare(samples)
    result = {**identity, 'measurementMode': 'profile', 'pdfPageCount': 600,
              'warmupsPerRole': 1, 'measuredPairs': 5,
              'comparisons': comparisons,
              'limitations': ['One AOT binary; runtime flag selects timed versus pass-through measure only',
                              'All other diagnostics counters and resource decisions are unchanged',
                              'Yield counters add equal experimental instrumentation to both modes',
                              'Profile minimal window, not full application UI; OS caches uncontrolled',
                              'Five pairs on one host; causal evidence only for this fixture and binary']}
    (output / 'comparison.json').write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding='utf-8')
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
