'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const policy = require('./ci-required-policy.cjs');
const { loadWorkflows } = require('./ci-required.cjs');

const { globToRegExp, matchesFilters, parseWorkflow, classifyChange, requiredChecks, evaluate } = policy;
const WORKFLOWS_DIR = path.join(__dirname, '../workflows');
const WORKFLOWS = loadWorkflows(WORKFLOWS_DIR);
const byFile = file => WORKFLOWS.find(workflow => workflow.file === `.github/workflows/${file}`);

// --- fixtures -------------------------------------------------------------------------
// A workflow run on the head, and its check runs. Ids grow in creation order, so later
// attempts and runs come after earlier ones, as on GitHub.
let nextId = 1;
function run(file, jobs, { runNumber = 1, status = 'completed', conclusion } = {}) {
  const suite = nextId++;
  const checks = jobs.map(([name, result, state = 'completed']) => ({
    id: nextId++, name, suite, status: state, conclusion: state === 'completed' ? result : null }));
  const failed = checks.some(check => ['failure', 'timed_out'].includes(check.conclusion));
  return {
    run: { path: `.github/workflows/${file}`, name: byFile(file)?.name ?? file, run_number: runNumber,
      check_suite_id: suite, status, conclusion: status === 'completed' ? (conclusion ?? (failed ? 'failure' : 'success')) : null },
    checks,
  };
}
// A rerun attempt of an existing run: same suite, new check runs.
function attempt(previous, jobs, options = {}) {
  const next = run(previous.run.path.replace('.github/workflows/', ''), jobs, options);
  next.checks.forEach(check => { check.suite = previous.run.check_suite_id; });
  return { run: { ...previous.run, ...next.run, check_suite_id: previous.run.check_suite_id }, checks: next.checks, replaces: previous };
}

const SHARDS = [0, 1, 2, 3, 4].map(n => `Test (shard ${n}/5)`);
const HEAVY = [...SHARDS, 'Build (Windows)', 'Test (Windows)', 'Goldens (Windows)', 'Build (Linux)'];
const NATIVE = ['Native updater and download assistant (Linux)', 'Native updater and download assistant (macOS)'];
const flutterClosed = (analyze = 'success') => run('flutter_tests.yml', [
  ['gate / run-ci label', 'success'], ['Analyze', analyze], ['Detect native changes', 'skipped'],
  ['Test (shard ${{ matrix.shard }}/5)', 'skipped'], ...HEAVY.slice(2).map(name => [name, 'skipped']),
  ...NATIVE.map(name => [name, 'skipped']), ['CI result', 'skipped']]);
const flutterOpen = (overrides = {}) => run('flutter_tests.yml', [
  ['gate / run-ci label', 'success'], ['Analyze', overrides.Analyze ?? 'success'],
  ['Detect native changes', overrides['Detect native changes'] ?? 'success'],
  ...HEAVY.map(name => [name, overrides[name] ?? 'success']), ...NATIVE.map(name => [name, 'skipped']),
  ['CI result', overrides['CI result'] ?? (Object.values(overrides).some(v => v !== 'success') ? 'failure' : 'success')]]);
// The private-key scan of Signing Guard runs on every PR; its policy and unit-test jobs only when the PR changes signing files.
const SECRET_SCAN = 'no private keys in the tree or in the pull request history';
const signingGuard = (overrides = {}) => run('signing_guard.yml', [['gate / run-ci label', 'success'],
  [SECRET_SCAN, overrides.secrets ?? 'success'], ['policy, keyring and key expiry', overrides.policy ?? 'skipped'],
  ['unit tests (ubuntu-latest)', overrides.unit ?? 'skipped'], ['unit tests (${{ matrix.os }})', overrides.unit ?? 'skipped']]);
const guards = (overrides = {}) => [
  run('lockfile_guard.yml', [['hosted package metadata is coherent', 'success'], ['pubspec.lock changes', overrides.lockfile ?? 'success']]),
  run('goldens_guard.yml', [['Golden image changes', overrides.goldens ?? 'success']]),
  run('ui_baseline_guard.yml', [['ui_lint baseline growth', 'success']]),
  signingGuard(overrides),
];
// The gate was open for the unit tests only (what a label that was removed afterwards leaves behind).
const flutterTestsOnly = () => run('flutter_tests.yml', [['gate / run-ci label', 'success'], ['Analyze', 'success'],
  ['Detect native changes', 'skipped'], ...SHARDS.map(name => [name, 'success']), ['Build (Windows)', 'skipped'], ['CI result', 'skipped']]);
const gated = (file, result = 'success') => run(file, [['gate / run-ci label', 'success'], ['probe', result]]);

const files = (...names) => names.map(filename => ({ filename }));
const LIB = files('lib/search/view/search_page.dart', 'test/search/search_page_test.dart');
const L10N = files('lib/settings/l10n/settings_en.arb', 'assets/icon/icon.ico');
const DOCS = files('docs/user_guide.md', 'docs/audit/notes.md');

// Collapses attempts: the run summary comes from the latest attempt, the checks from all.
function decide({ files: changed = LIB, labels = [], baseRef = 'dev', complete = true, runs = [] }) {
  const { change, required } = requiredChecks({ workflows: WORKFLOWS, baseRef, files: changed, filesComplete: complete, labels });
  const summaries = new Map();
  const checks = [];
  for (const entry of runs) {
    summaries.set(`${entry.run.path}#${entry.run.run_number}`, entry.run);
    checks.push(...entry.checks);
  }
  return { ...evaluate({ change, required, runs: [...summaries.values()], checks }), change, required };
}
const labelsOf = result => result.required.map(r => (r.kind === 'job' ? r.job : r.workflow));

// --- workflow parsing -------------------------------------------------------------------

test('reads the triggers and the gate of the real workflows', () => {
  const flutter = byFile('flutter_tests.yml');
  assert.equal(flutter.name, 'Flutter Tests');
  assert.deepEqual(flutter.pullRequest, { branches: ['main', 'dev', 'y-ploni/webview-*'], paths: null, pathsIgnore: null });
  assert.equal(flutter.gated, true);
  assert.deepEqual(byFile('goldens_guard.yml').pullRequest.branches, ['main', 'dev']);
  assert.equal(byFile('goldens_guard.yml').gated, false);
  assert.ok(byFile('ci-automation-tests.yml').pullRequest.paths.includes('.github/scripts/**'));
  assert.equal(byFile('ci-automation-tests.yml').gated, false);
  assert.ok(byFile('webview2_smoke.yml').pullRequest.paths.includes('windows/**'));
  assert.equal(byFile('webview2_smoke.yml').gated, true);
  assert.deepEqual(byFile('android_app_updates.yml').pullRequest.branches, ['main', 'dev']);
  // pull_request_target and workflow_run are not PR checks.
  for (const file of ['pr_labels.yml', 'automerge.yml', 'auto-draft-failed-ci.yml', 'ci_required.yml', 'dev_health.yml']) {
    assert.equal(byFile(file).pullRequest, null, file);
  }
});

test('every workflow with a pull_request trigger is understood', () => {
  for (const file of fs.readdirSync(WORKFLOWS_DIR).filter(name => name.endsWith('.yml'))) {
    const text = fs.readFileSync(path.join(WORKFLOWS_DIR, file), 'utf8');
    const declared = /^on:\s*$[\s\S]*?^ {2}pull_request:\s*$/m.test(text.split(/^jobs:/m)[0]);
    assert.equal(byFile(file).pullRequest !== null, declared, file);
    if (byFile(file).pullRequest?.paths) assert.ok(byFile(file).pullRequest.paths.length > 0, file);
  }
});

test('reads inline triggers and lists, CRLF and comments', () => {
  const inline = parseWorkflow('name: "X"\r\non: [push, pull_request]\r\njobs:\r\n  a: {}\r\n', 'x.yml');
  assert.deepEqual(inline.pullRequest, { branches: null, paths: null, pathsIgnore: null });
  assert.equal(inline.name, 'X');
  const block = parseWorkflow([
    'name: Y', 'on:', '  # comment', '  pull_request:', '    branches: [main, dev] # trailing',
    '    paths-ignore:', "      - 'docs/**'", '  push:', '    paths:', "      - 'nope/**'", 'jobs:', '  g:',
    '    uses: ./.github/workflows/ci_gate.yml'].join('\n'), 'y.yml');
  assert.deepEqual(block.pullRequest, { branches: ['main', 'dev'], paths: null, pathsIgnore: ['docs/**'] });
  assert.equal(block.gated, true);
  assert.equal(parseWorkflow('name: Z\non: push\n', 'z.yml').pullRequest, null);
});

test('matches GitHub path filter patterns', () => {
  assert.ok(globToRegExp('windows/**').test('windows/runner/main.cpp'));
  assert.ok(!globToRegExp('windows/**').test('windowsx/a'));
  assert.ok(globToRegExp('lib/utils/file/zstd_stream_extractor*.dart').test('lib/utils/file/zstd_stream_extractor_io.dart'));
  assert.ok(!globToRegExp('tool/perf_probe/*android_startup*').test('tool/perf_probe/src/android_startup.dart'));
  assert.ok(globToRegExp('tool/perf_probe/run_pdf_text_profile.*').test('tool/perf_probe/run_pdf_text_profile.py'));
  assert.ok(!globToRegExp('tool/perf_probe/run_pdf_text_profile.*').test('tool/perf_probe/run_pdf_text_profileXpy'));
  assert.ok(globToRegExp('**/*.md').test('README.md'));
  assert.ok(globToRegExp('fonts/NotoSerifHebrew-VariableFont_wdth,wght.ttf').test('fonts/NotoSerifHebrew-VariableFont_wdth,wght.ttf'));
  assert.ok(globToRegExp('y-ploni/webview-*').test('y-ploni/webview-linux'));
  assert.equal(matchesFilters(['docs/**', '!docs/design-system/**'], 'docs/design-system/a.md'), false);
  assert.equal(matchesFilters(['docs/**', '!docs/design-system/**'], 'docs/a.md'), true);
});

// --- which checks are required ---------------------------------------------------------

test('a code change requires Analyze, the guards and the unit tests, not the extended suite', () => {
  const result = decide({ runs: [flutterClosed(), ...guards()] });
  assert.deepEqual(labelsOf(result).sort(), ['Analyze', 'Goldens Guard', 'Lockfile Guard', SECRET_SCAN,
    'Test (shard */5)', 'UI Baseline Guard'].sort());
  assert.equal(result.change.extended, false);
  assert.equal(result.change.functional, true);
});

// Changed from the earlier design, where Analyze alone released a code change.
test('a code change without run-ci waits for the unit tests and says what to do', () => {
  const result = decide({ runs: [flutterClosed(), ...guards()] });
  assert.equal(result.state, 'pending');
  assert.match(result.description, /Test \(shard .* did not run \(skipped\); add run-ci \(the change can affect the unit tests\)/);
  assert.ok(result.description.length <= 140);
});

test('a code change passes once the unit tests ran on the head, whatever the label says afterwards', () => {
  const result = decide({ runs: [flutterTestsOnly(), ...guards()] });
  assert.equal(result.state, 'success');
  assert.match(result.description, /unit tests passed/);
});

test('every shard of the unit tests has to pass: four of five is not enough', () => {
  const four = run('flutter_tests.yml', [['gate / run-ci label', 'success'], ['Analyze', 'success'],
    ...SHARDS.slice(0, 4).map(name => [name, 'success']), [SHARDS[4], 'cancelled'], ['CI result', 'skipped']]);
  const result = decide({ runs: [four, ...guards()] });
  assert.equal(result.state, 'pending');
  assert.match(result.description, /did not run \(cancelled\)/);
});

test('a failed shard fails the PR, and the same shard passing later clears it', () => {
  const first = run('flutter_tests.yml', [['gate / run-ci label', 'success'], ['Analyze', 'success'],
    ...SHARDS.map((name, i) => [name, i === 2 ? 'failure' : 'success']), ['CI result', 'skipped']]);
  assert.equal(decide({ runs: [first, ...guards()] }).state, 'failure');
  const retried = attempt(first, [[SHARDS[2], 'success']]);
  assert.equal(decide({ runs: [first, retried, ...guards()] }).state, 'success');
});

test('localization strings, icons and CI definitions need only Analyze and the guards', () => {
  assert.equal(decide({ files: L10N, runs: [flutterClosed(), ...guards()] }).state, 'success');
  const ci = decide({ files: files('.github/scripts/ci-required.cjs'), runs: [flutterClosed(), ...guards(), run('ci-automation-tests.yml', [['test', 'success']])] });
  assert.equal(ci.state, 'success');
  assert.equal(ci.change.functional, false);
});

test('a PR with one code file among inert files is a code change', () => {
  const change = classifyChange({ files: [...L10N, ...files('lib/main.dart')], filesComplete: true });
  assert.equal(change.functional, true);
});

test('unknown paths count as code (the default is the stricter tier)', () => {
  for (const filename of ['lib/main.dart', 'test/a_test.dart', 'tool/generate_search_index.dart', 'assets/dictionary.json',
    'fonts/Tinos-Regular.ttf', 'README.md', 'AGENTS.md', 'new_top_level_dir/file.txt', 'docs/design-system/DESIGN_SYSTEM.md']) {
    assert.equal(classifyChange({ files: [{ filename }], filesComplete: true }).functional, true, filename);
  }
  for (const filename of ['lib/settings/l10n/settings_en.arb', 'assets/icon/icon.png', '.github/scripts/ci-required.cjs',
    'docs/user_guide.md', 'installer/otzaria.iss', 'tool/signing/common/secret_guard.py', 'LICENSE']) {
    assert.equal(classifyChange({ files: [{ filename }], filesComplete: true }).functional, false, filename);
  }
});

for (const [file, reason] of [
  ['pubspec.lock', /dependencies/], ['pubspec.yaml', /dependencies/], ['windows/runner/main.cpp', /Windows/],
  ['linux/runner/my_application.cc', /Linux/], ['macos/Runner/AppDelegate.swift', /macOS/],
  ['android/app/build.gradle', /Android/], ['ios/Runner/Info.plist', /iOS/], ['native/splash/splash.c', /splash/],
  ['packages/super_native_extensions/rust/src/lib.rs', /vendored/], ['test/goldens/reader_golden_test.dart', /golden/],
  ['test/goldens/goldens/reader.png', /golden/], ['integration_test/external_line_text_test.dart', /integration/],
  ['test_driver/multiview_smoke.dart', /driver/], ['tool/ci/test_shards.dart', /shard/],
  ['tool/updater/atomic_tree_swap.c', /updater/], ['tool/download_assistant/linux/main.c', /assistant/],
  ['.github/workflows/flutter_tests.yml', /extended suite/], ['.github/workflows/ci_gate.yml', /gate/],
  ['.github/actions/setup-flutter/action.yml', /actions/],
]) {
  test(`changing ${file} requires the extended suite`, () => {
    const change = classifyChange({ files: [...LIB, { filename: file }], filesComplete: true });
    assert.equal(change.extended, true);
    assert.match(change.extendedPaths[0].reason, reason);
  });
}

test('a move out of a native directory still counts as a native change', () => {
  const change = classifyChange({ files: [{ filename: 'lib/x.dart', previous_filename: 'windows/x.cpp' }], filesComplete: true });
  assert.equal(change.extended, true);
});

test('lib, test, assets and tool changes alone do not require the extended suite', () => {
  for (const file of ['lib/main.dart', 'test/core/a_test.dart', 'assets/icon/icon.png', 'tool/generate_search_index.dart',
    'README.md', '.github/scripts/ci-required.cjs', '.github/workflows/goldens_guard.yml']) {
    assert.equal(classifyChange({ files: [{ filename: file }], filesComplete: true }).extended, false, file);
  }
});

test('an incomplete or empty file list requires the extended suite', () => {
  assert.equal(classifyChange({ files: LIB, filesComplete: false }).extended, true);
  assert.equal(classifyChange({ files: [], filesComplete: true }).extended, true);
});

test('a native change without run-ci stays pending and says why and what to do', () => {
  const result = decide({ files: files('windows/runner/main.cpp'), runs: [flutterClosed(), ...guards()] });
  assert.equal(result.state, 'pending');
  assert.match(result.description, /CI result did not run \(skipped\); add run-ci/);
  assert.match(result.description, /windows\/runner\/main\.cpp/);
  assert.ok(result.description.length <= 140);
});

// Every gated workflow that a change of this file requires, as passing runs. The set grows with
// the repository (a new workflow whose paths name windows/ joins it), so it is derived, not listed.
const dedicatedRuns = (filename, { except = [], result = 'success' } = {}) => requiredChecks({
  workflows: WORKFLOWS, baseRef: 'dev', files: files(filename), filesComplete: true, labels: ['run-ci'] })
  .required.filter(r => r.kind === 'extended' && r.file !== '.github/workflows/flutter_tests.yml')
  .map(r => r.file.replace('.github/workflows/', '')).filter(file => !except.includes(file))
  .map(file => gated(file, result));

test('a native change passes with run-ci once CI result and its path-filtered workflows pass', () => {
  const dedicated = dedicatedRuns('windows/runner/main.cpp');
  const runs = [flutterOpen(), ...guards(), ...dedicated];
  const result = decide({ files: files('windows/runner/main.cpp'), labels: ['run-ci'], runs });
  assert.ok(dedicated.some(entry => entry.run.path.endsWith('/webview2_smoke.yml')));
  assert.ok(dedicated.some(entry => entry.run.path.endsWith('/installed_plugin_probe.yml')));
  assert.ok(labelsOf(result).filter(l => /WebView2|Installed|CI result/i.test(l)).length === 3);
  // Every dedicated workflow the policy requires has a run here: nothing is waited for, nothing is waived.
  assert.deepEqual(result.rows.filter(row => row.state !== 'success'), []);
  assert.equal(result.state, 'success');
  assert.match(result.description, /extended suite passed/);
});

// Changed from the draft, which looked only at Flutter Tests.
test('a required path-filtered workflow whose jobs were skipped keeps the PR pending', () => {
  const skipped = run('webview2_smoke.yml', [['gate / run-ci label', 'success'], ['probe', 'skipped']]);
  const runs = [flutterOpen(), ...guards(), skipped, ...dedicatedRuns('windows/runner/main.cpp', { except: ['webview2_smoke.yml'] })];
  const result = decide({ files: files('windows/runner/main.cpp'), labels: ['run-ci'], runs });
  assert.equal(result.state, 'pending');
  assert.match(result.description, /did not run/);
});

test('a required path-filtered workflow that has not started keeps the PR pending', () => {
  const runs = [flutterOpen(), ...guards(), gated('installed_plugin_probe.yml')];
  const result = decide({ files: files('windows/runner/main.cpp'), labels: ['run-ci'], runs });
  assert.equal(result.state, 'pending');
  assert.match(result.description, /has not run on this commit/);
});

test('a failed path-filtered workflow fails the PR even when CI result passed', () => {
  const runs = [flutterOpen(), ...guards(), gated('webview2_smoke.yml', 'failure'), gated('installed_plugin_probe.yml')];
  const result = decide({ files: files('windows/runner/main.cpp'), labels: ['run-ci'], runs });
  assert.equal(result.state, 'failure');
  assert.match(result.description, /probe/);
});

test('gated path-filtered workflows are not relevant without an extended change or run-ci', () => {
  const skipped = run('installed_plugin_probe.yml', [['gate / run-ci label', 'success'], ['probe', 'skipped']]);
  const result = decide({ files: files('lib/plugins/view/plugin_tab_page.dart'), runs: [flutterTestsOnly(), ...guards(), skipped] });
  assert.ok(!labelsOf(result).includes('Installed plugin resource scenario'));
  assert.equal(result.state, 'success');
});

// Changed from the draft: the guards were not part of the status.
test('a failed guard fails the PR', () => {
  const result = decide({ runs: [flutterOpen(), ...guards({ goldens: 'failure' })], labels: ['run-ci'] });
  assert.equal(result.state, 'failure');
  assert.match(result.description, /Golden image changes/);
});

test('a guard that has not run keeps the PR pending', () => {
  const result = decide({ runs: [flutterOpen(), ...guards().slice(1)], labels: ['run-ci'] });
  assert.equal(result.state, 'pending');
  assert.match(result.description, /Lockfile Guard has not run/);
});

test('approving golden images passes the guard but still requires the Windows goldens', () => {
  const result = decide({ files: files('test/goldens/goldens/reader.png'), labels: ['goldens-approved'],
    runs: [flutterClosed(), ...guards()] });
  assert.equal(result.state, 'pending');
  assert.match(result.description, /CI result/);
});

// Changed from the draft: CI Automation Tests was not part of the status.
test('CI Automation Tests is required when the CI scripts change', () => {
  const changed = files('.github/scripts/auto-draft-failed-ci.cjs');
  const missing = decide({ files: changed, runs: [flutterClosed(), ...guards()] });
  assert.equal(missing.state, 'pending');
  assert.match(missing.description, /CI Automation Tests/);
  const passed = decide({ files: changed, runs: [flutterClosed(), ...guards(), run('ci-automation-tests.yml', [['test', 'success']])] });
  assert.equal(passed.state, 'success');
  assert.equal(passed.change.functional, false);
  const failed = decide({ files: changed, runs: [flutterClosed(), ...guards(), run('ci-automation-tests.yml', [['test', 'failure']])] });
  assert.equal(failed.state, 'failure');
});

test('the guards that do not run on a base branch are not required there', () => {
  const result = decide({ files: L10N, baseRef: 'y-ploni/webview-linux', runs: [flutterClosed(), guards()[0], signingGuard()] });
  assert.deepEqual(labelsOf(result).sort(), ['Analyze', 'Lockfile Guard', SECRET_SCAN].sort());
  assert.equal(result.state, 'success');
});

// --- documentation --------------------------------------------------------------------

test('documentation-only changes need only the guards', () => {
  const result = decide({ files: DOCS, runs: guards() });
  assert.deepEqual(labelsOf(result).sort(), ['Goldens Guard', 'Lockfile Guard', SECRET_SCAN, 'UI Baseline Guard'].sort());
  assert.equal(result.state, 'success');
});

// Changed from the draft, which was pending whenever the Flutter Tests run was cancelled.
test('a cancelled Analyze does not block a documentation-only change', () => {
  const result = decide({ files: DOCS, runs: [flutterClosed('cancelled'), ...guards()] });
  assert.equal(result.state, 'success');
});

test('a failed Analyze blocks even a documentation-only change', () => {
  assert.equal(decide({ files: DOCS, runs: [flutterClosed('failure'), ...guards()] }).state, 'failure');
});

test('documentation read by tests, and moves out of code, are code changes', () => {
  for (const filename of ['README.md', 'AGENTS.md', '.github/PULL_REQUEST_TEMPLATE.md',
    'docs/design-system/DESIGN_SYSTEM.md', 'docs/plugin-sdk/API_REFERENCE.md', 'docs/agent_test_map.md',
    'docs/screenshots/a.png', 'lib/docs/a.md']) {
    assert.equal(policy.isDocumentationOnly(filename), false, filename);
  }
  const moved = classifyChange({ files: [{ filename: 'docs/old.md', previous_filename: 'lib/old.md' }], filesComplete: true });
  assert.equal(moved.docsOnly, false);
});

// --- not passing: missing, skipped, cancelled, running -------------------------------

test('a required check that is missing, skipped, cancelled or running is not passing', () => {
  assert.equal(decide({ runs: guards() }).state, 'pending');
  assert.equal(decide({ runs: [flutterClosed('skipped'), ...guards()] }).state, 'pending');
  assert.equal(decide({ runs: [flutterClosed('cancelled'), ...guards()] }).state, 'pending');
  const running = run('flutter_tests.yml', [['gate / run-ci label', 'success'], ['Analyze', null, 'in_progress']], { status: 'in_progress' });
  const result = decide({ runs: [running, ...guards()] });
  assert.equal(result.state, 'pending');
  assert.match(result.description, /Analyze running/);
});

test('a run waiting for approval is pending and says so', () => {
  const waiting = run('flutter_tests.yml', [], { conclusion: 'action_required' });
  assert.match(decide({ runs: [waiting, ...guards()] }).description, /approval/);
});

test('a check that is not required but still runs keeps the PR pending', () => {
  const probe = run('installed_plugin_probe.yml', [['gate / run-ci label', null, 'in_progress']], { status: 'in_progress' });
  const result = decide({ files: files('lib/plugins/a.dart'), runs: [flutterTestsOnly(), ...guards(), probe] });
  assert.equal(result.state, 'pending');
  assert.match(result.description, /Still running: Installed plugin resource scenario/);
});

test('a path-filtered workflow is required only if it ran when the file list is incomplete', () => {
  const notRun = decide({ complete: false, labels: ['run-ci'], runs: [flutterOpen(), ...guards()] });
  assert.equal(notRun.state, 'success');
  const ran = decide({ complete: false, labels: ['run-ci'],
    runs: [flutterOpen(), ...guards(), run('webview2_smoke.yml', [['gate / run-ci label', 'success'], ['probe', 'skipped']])] });
  assert.equal(ran.state, 'pending');
});

// --- labels cannot bypass ---------------------------------------------------------------

test('run-ci makes the extended suite required while the label is on', () => {
  const result = decide({ labels: ['run-ci'], runs: [flutterClosed(), ...guards()] });
  assert.ok(labelsOf(result).includes('CI result'));
  assert.equal(result.state, 'pending');
  // The UI file of the default change is also named by ui_before_after.yml, which the label makes required.
  assert.equal(decide({ labels: ['run-ci'], runs: [flutterOpen(), ...guards()] }).state, 'pending');
  assert.equal(decide({ labels: ['run-ci'], runs: [flutterOpen(), ...guards(), gated('ui_before_after.yml')] }).state, 'success');
});

test('removing run-ci or adding another label does not drop a requirement that comes from the paths', () => {
  for (const labels of [[], ['skip-ci'], ['dependencies'], ['goldens-approved', 'ui-baseline'], ['automerge']]) {
    const result = decide({ files: files('pubspec.yaml', 'pubspec.lock'), labels, runs: [flutterClosed(), ...guards()] });
    assert.equal(result.state, 'pending', labels.join(','));
  }
});

// Changed from the draft, which became pending ("add run-ci") after such a rerun.
test('a failure stays after run-ci is removed and the run is retried without it', () => {
  const first = flutterOpen({ 'Test (shard 1/5)': 'failure' });
  const retried = attempt(first, [['gate / run-ci label', 'success'], ['Analyze', 'success'],
    ...HEAVY.map(name => [name, 'skipped']), ['CI result', 'skipped']]);
  const result = decide({ runs: [first, retried, ...guards()] });
  assert.equal(result.state, 'failure');
  assert.match(result.description, /Test \(shard 1\/5\)/);
});

test('a flaky job that passes on retry passes (flaky-ci)', () => {
  const first = flutterOpen({ 'Test (shard 1/5)': 'failure' });
  const retried = attempt(first, [['Test (shard 1/5)', 'success'], ['CI result', 'success']]);
  assert.equal(decide({ labels: ['run-ci'], runs: [first, retried, ...guards(), gated('ui_before_after.yml')] }).state, 'success');
});

test('a retry in progress keeps the PR pending, not failed', () => {
  const first = flutterOpen({ 'Test (shard 1/5)': 'failure' });
  const retrying = attempt(first, [['Test (shard 1/5)', null, 'in_progress'], ['CI result', null, 'queued']], { status: 'in_progress' });
  const result = decide({ labels: ['run-ci'], runs: [first, retrying, ...guards()] });
  assert.equal(result.state, 'pending');
});

test('a guard that failed passes after the approval label reruns it', () => {
  const [lockfile, failed, ui, signing] = guards({ goldens: 'failure' });
  const approved = run('goldens_guard.yml', [['Golden image changes', 'success']], { runNumber: 2 });
  assert.equal(decide({ files: L10N, runs: [flutterClosed(), lockfile, failed, approved, ui, signing] }).state, 'success');
});

test('a failed job blocks even when its workflow is not required', () => {
  const probe = gated('installed_plugin_probe.yml', 'failure');
  assert.equal(decide({ files: files('lib/plugins/a.dart'), runs: [flutterClosed(), ...guards(), probe] }).state, 'failure');
});

test('a failed native change detection only widens the run, like in CI result', () => {
  const result = decide({ labels: ['run-ci'], runs: [flutterOpen({ 'Detect native changes': 'failure', 'CI result': 'success' }), ...guards(), gated('ui_before_after.yml')] });
  assert.equal(result.state, 'success');
});

test('descriptions fit the 140 characters of a commit status', () => {
  const many = files(...EXTENDED_SAMPLE());
  const result = decide({ files: many, runs: [] });
  assert.ok(result.description.length <= 140, result.description);
});
function EXTENDED_SAMPLE() { return policy.EXTENDED_PATHS.map(rule => rule.pattern.replace('**', 'very/long/path/name/x.dart')); }

// --- the workflows added with the signing PRs, and jobs that do not wait for the gate ----

test('reads which jobs wait for the run-ci gate, through other jobs too', () => {
  const synthetic = parseWorkflow([
    'name: S', 'on:', '  pull_request:', 'jobs:', '  gate:', '    uses: ./.github/workflows/ci_gate.yml',
    '  scan:', '    name: scan', '    runs-on: ubuntu-latest',
    '  heavy:', '    needs: gate', '    if: needs.gate.outputs.run == \'true\'',
    '  later:', '    needs: [scan, heavy]', '  matrix:', '    needs: gate', '    name: m (${{ matrix.os }})',
    '    strategy:', '      matrix:', '        os: [a, b, c]'].join('\n'), 's.yml');
  const gated = Object.fromEntries(synthetic.jobs.map(job => [job.id, job.gated]));
  assert.deepEqual(gated, { gate: false, scan: false, heavy: true, later: true, matrix: true });
  assert.equal(synthetic.jobs.find(job => job.id === 'gate').isGate, true);
  assert.equal(synthetic.jobs.find(job => job.id === 'matrix').matrixSize, 3);
});

test('the jobs of the real workflows: Analyze and the private-key scan do not wait for the gate, the tests do', () => {
  const flutter = byFile('flutter_tests.yml').jobs;
  assert.equal(flutter.find(job => job.name === 'Analyze').gated, false);
  const tests = flutter.find(job => job.id === 'test');
  assert.deepEqual([tests.gated, tests.matrixSize, tests.name], [true, 5, 'Test (shard ${{ matrix.shard }}/5)']);
  const signing = byFile('signing_guard.yml').jobs;
  assert.equal(signing.find(job => job.id === 'secrets').gated, false);
  // The policy job and the Ubuntu unit tests run for every signing change, without run-ci; only the
  // Windows and macOS legs wait for the gate.
  assert.equal(signing.find(job => job.id === 'policy').gated, false);
  assert.equal(signing.find(job => job.id === 'tests').gated, false);
  const otherOs = signing.find(job => job.id === 'tests_other_os');
  assert.deepEqual([otherOs.gated, otherOs.matrixSize], [true, 2]);
});

// Before: Signing Guard counted as a gated workflow, so a PR passed without its secret scan.
test('the private-key scan of Signing Guard is required on every PR, also for documentation', () => {
  for (const changed of [LIB, DOCS, L10N]) {
    const withoutIt = guards().slice(0, 3);
    const result = decide({ files: changed, runs: [flutterTestsOnly(), ...withoutIt] });
    assert.equal(result.state, 'pending', changed[0].filename);
    assert.match(result.description, /no private keys/);
  }
  assert.equal(decide({ files: DOCS, runs: guards() }).state, 'success');
});

test('a failed private-key scan fails the PR', () => {
  const result = decide({ files: DOCS, runs: guards({ secrets: 'failure' }) });
  assert.equal(result.state, 'failure');
  assert.match(result.description, /no private keys/);
});

const OS = ['ubuntu-latest', 'windows-latest', 'macos-latest'];
const signingGuardAllJobs = () => run('signing_guard.yml', [['gate / run-ci label', 'success'], [SECRET_SCAN, 'success'],
  ['policy, keyring and key expiry', 'success'], ...OS.map(os => [`unit tests (${os})`, 'success'])]);
const smokeRuns = () => [
  run('signing_native_smoke.yml', [['gate / run-ci label', 'success'], ['Windows (x)', 'success'], ['macOS', 'success']]),
  run('signing_real_artifacts_smoke.yml', [['gate / run-ci label', 'success'], ['published APK verifies against the production keyring', 'success']])];

test('signing changes require every job of Signing Guard, not only the scan', () => {
  for (const filename of ['tool/signing/common/secret_guard.py', 'docs/security/key-policy.md', 'CODE_SIGNING_POLICY.md',
    'lib/update/signature/verify.dart', '.github/actions/attest-release-record/action.yml', '.github/workflows/signing_key_expiry.yml']) {
    const scanOnly = decide({ files: files(filename), runs: [flutterTestsOnly(), ...guards(), ...smokeRuns(),
      run('ci-automation-tests.yml', [['test', 'success']])] });
    assert.equal(scanOnly.state, 'pending', filename);
    assert.ok(scanOnly.rows.some(row => row.workflow === 'Signing Guard' && row.kind === 'extended' && row.state === 'pending'), filename);
  }
});

test('a signing change passes with run-ci once Signing Guard, its smoke workflows and the rest passed', () => {
  const changed = files('tool/signing/common/secret_guard.py');
  const result = decide({ files: changed, labels: ['run-ci'], runs: [flutterOpen(), ...guards().slice(0, 3), signingGuardAllJobs(), ...smokeRuns()] });
  assert.equal(result.state, 'success', result.description);
  // The label was added late: Signing Guard's policy job was skipped on the earlier run.
  const skippedPolicy = decide({ files: changed, labels: ['run-ci'], runs: [flutterOpen(), ...guards(), ...smokeRuns()] });
  assert.equal(skippedPolicy.state, 'pending');
  assert.match(skippedPolicy.description, /policy, keyring and key expiry did not run/);
});

// Since dev moved, Signing Guard's policy job and its Ubuntu unit tests run for every signing change without run-ci
// (they need only the scan); the Windows and macOS legs still wait for the gate.
const signingRows = result => result.rows.filter(row => row.workflow === 'Signing Guard');
const signingRun = (overrides = {}) => run('signing_guard.yml', [['gate / run-ci label', 'success'], [SECRET_SCAN, 'success'],
  ['policy, keyring and key expiry', overrides.policy ?? 'success'], ['unit tests (ubuntu-latest)', overrides.ubuntu ?? 'success'],
  ['unit tests (windows-latest)', overrides.windows ?? 'skipped'], ['unit tests (macos-latest)', overrides.macos ?? 'skipped']]);

test('the policy job and the Ubuntu unit tests of Signing Guard are required for a signing change without run-ci', () => {
  const changed = files('tool/signing/common/secret_guard.py');
  const common = [flutterTestsOnly(), ...guards().slice(0, 3), ...smokeRuns()];
  const skipped = decide({ files: changed, runs: [...common, signingRun({ policy: 'skipped', ubuntu: 'skipped' })] });
  assert.equal(skipped.state, 'pending');
  assert.match(skipped.description, /policy, keyring and key expiry did not run/);
  assert.doesNotMatch(skipped.description, /add run-ci/);
  const noLabel = decide({ files: changed, runs: [...common, signingRun()] });
  assert.equal(noLabel.state, 'pending');
  assert.match(noLabel.description, /add run-ci/);
  assert.deepEqual(signingRows(noLabel).map(row => [row.label, row.state]),
    [[SECRET_SCAN, 'success'], ['policy, keyring and key expiry', 'success'], ['unit tests (ubuntu-latest)', 'success'], ['Signing Guard', 'pending']]);
  const red = decide({ files: changed, runs: [...common, signingRun({ policy: 'failure' })] });
  assert.equal(red.state, 'failure');
  assert.match(red.description, /policy, keyring and key expiry/);
});

test('a cancelled macOS leg is not made up for by the Ubuntu leg of Signing Guard', () => {
  const changed = files('tool/signing/common/secret_guard.py');
  const result = decide({ files: changed, labels: ['run-ci'], runs: [flutterOpen(), ...guards().slice(0, 3),
    signingRun({ windows: 'success', macos: 'cancelled' }), ...smokeRuns()] });
  assert.equal(result.state, 'pending');
  const complete = decide({ files: changed, labels: ['run-ci'], runs: [flutterOpen(), ...guards().slice(0, 3),
    signingRun({ windows: 'success', macos: 'success' }), ...smokeRuns()] });
  assert.equal(complete.state, 'success', complete.description);
});

test('release and version tooling is a signing change, like in Signing Guard', () => {
  for (const filename of ['tool/release/merge_version_bump.py', 'tool/version/version.json', '.github/workflows/deploy-google-play.yml',
    '.github/workflows/library-release-sync.yml', '.github/workflows/signing_update_e2e.yml', '.github/actions/setup-flutter/action.yml']) {
    assert.equal(classifyChange({ files: files(filename), filesComplete: true }).signing, true, filename);
  }
});

test('signing documentation is not "documentation only"', () => {
  assert.equal(policy.isDocumentationOnly('docs/security/key-policy.md'), false);
  assert.equal(classifyChange({ files: files('docs/security/key-policy.md'), filesComplete: true }).docsOnly, false);
});

test('a file that a gated workflow lists in its own paths requires that workflow, outside lib/ and test/', () => {
  for (const [filename, workflowFile] of [
    ['installer/otzaria.iss', 'signing_native_smoke.yml'],
    ['.github/workflows/build-and-announce.yml', 'signing_native_smoke.yml'],
    ['.github/workflows/build-and-announce.yml', 'signing_real_artifacts_smoke.yml'],
    ['.github/workflows/build-and-announce.yml', 'android_app_updates.yml'],
    ['assets/icon/icon_256.png', 'linux-icon-contract.yml'],
    ['fonts/Tinos-Regular.ttf', 'pdf_text_pipeline.yml'],
    ['tool/release/audit_bundle_size.py', 'bundle_size_audit.yml'],
    ['tool/perf_probe/analyze.dart', 'perf_probe.yml'],
  ]) {
    const { required } = requiredChecks({ workflows: WORKFLOWS, baseRef: 'dev', files: files(filename), filesComplete: true });
    assert.ok(required.some(row => row.kind === 'extended' && row.file === `.github/workflows/${workflowFile}`),
      `${filename} should require ${workflowFile}: ${required.map(row => row.file).join(', ')}`);
  }
});

test('a lib or test file that a gated workflow lists is checked by the unit tests and run-ci, not by that workflow alone', () => {
  const { required } = requiredChecks({ workflows: WORKFLOWS, baseRef: 'dev', files: files('lib/plugins/view/plugin_tab_page.dart'), filesComplete: true });
  assert.equal(required.some(row => row.kind === 'extended'), false);
});

// A gated, path-filtered workflow can silently become unchecked when its paths grow beyond
// what this policy knows. Every path it lists outside lib/ and test/ must require it.
test('no path filter of a gated workflow leaves the workflow unrequired', () => {
  const sample = pattern => pattern.replace(/\*\*\//g, 'a/').replace(/\/\*\*/g, '/a/b.txt').replace(/\*\*/g, 'a/b').replace(/\*/g, 'x').replace(/\?/g, 'x');
  const holes = [];
  let checked = 0;
  for (const workflow of WORKFLOWS.filter(w => w.gated && w.file !== '.github/workflows/flutter_tests.yml' && w.pullRequest?.paths)) {
    if (workflow.file === '.github/workflows/signing_guard.yml') continue;
    const baseRef = (workflow.pullRequest.branches ?? ['dev'])[0].replace('*', 'x');
    for (const pattern of workflow.pullRequest.paths.filter(p => !p.startsWith('!') && !p.includes('['))) {
      const filename = sample(pattern);
      if (/^(lib|test)\//.test(filename) || !matchesFilters(workflow.pullRequest.paths, filename)) continue;
      checked++;
      const { required } = requiredChecks({ workflows: WORKFLOWS, baseRef, files: files(filename), filesComplete: true });
      if (!required.some(row => row.file === workflow.file)) holes.push(`${workflow.file}: ${pattern}`);
    }
  }
  assert.ok(checked > 100, `only ${checked} path filters were checked`);
  assert.deepEqual(holes, []);
});

test('the signing paths of this policy are the ones Signing Guard detects', () => {
  const text = fs.readFileSync(path.join(WORKFLOWS_DIR, 'signing_guard.yml'), 'utf8');
  const detect = text.match(/git diff --quiet "\$BASE" "\$GITHUB_SHA" -- \\\n([\s\S]*?); then/);
  assert.ok(detect, 'the detect step could not be read');
  const listed = detect[1].replace(/\\\n/g, ' ').split(/\s+/).filter(Boolean).filter(entry => entry !== ';');
  const expanded = listed.flatMap(entry => {
    const braces = entry.replace(/;$/, '').match(/^(.*)\{(.*)\}(.*)$/);
    return braces ? braces[2].split(',').map(name => `${braces[1]}${name}${braces[3]}`) : [entry.replace(/;$/, '')];
  });
  assert.ok(expanded.length >= 8, expanded.join(' '));
  for (const entry of expanded) {
    const example = /\.[a-z]+$/.test(entry) ? entry : `${entry}/x.txt`;
    assert.equal(classifyChange({ files: files(example), filesComplete: true }).signing, true, entry);
  }
});
