'use strict';

// The policy of "CI required" waits for check runs by name, so every workflow that runs on a PR must
// be read completely: which of its jobs run there, and the name of every matrix leg.

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { UNKNOWN, evaluateExpression, parseWorkflow } = require('./ci-required-workflows.cjs');

const WORKFLOWS_DIR = path.join(__dirname, '../workflows');
const text = file => fs.readFileSync(path.join(WORKFLOWS_DIR, file), 'utf8');
const ON_PR = fs.readdirSync(WORKFLOWS_DIR).filter(file => file.endsWith('.yml'))
  .map(file => ({ short: file, ...parseWorkflow(text(file), file) })).filter(workflow => workflow.pullRequest);
const legs = (file, id) => ON_PR.find(workflow => workflow.short === file).jobs.find(job => job.id === id).legs;
const job = (...lines) => parseWorkflow(['name: X', 'on:', '  pull_request:', 'jobs:', '  gate:', '    uses: ./.github/workflows/ci_gate.yml',
  '  a:', ...lines.map(line => `    ${line}`)].join('\n'), 'x.yml').jobs.find(entry => entry.id === 'a');

test('every job of every PR workflow is read down to the names of its check runs', () => {
  assert.ok(ON_PR.length > 40);
  for (const workflow of ON_PR) {
    const jobs = workflow.jobs.filter(entry => !entry.isGate && entry.runs !== 'never');
    for (const { id, legs: names } of jobs) {
      assert.ok(names?.length, `${workflow.short} / ${id}: its check runs are not known from the file`);
      for (const name of names) assert.doesNotMatch(name, /\$\{\{/, `${workflow.short} / ${id}`);
    }
    const names = jobs.flatMap(entry => entry.legs);
    assert.equal(new Set(names).size, names.length, `${workflow.short}: two jobs share a check name`);
  }
});

// The policy reads the names from the default branch. Without "name:" a matrix job is named after every value of its leg, so a PR
// that updates a pinned asset would wait forever for a check with the old id or digest in its name.
test('no check run is named after a pinned asset', () => {
  for (const workflow of ON_PR) {
    for (const { id, legs: names } of workflow.jobs) {
      for (const name of names ?? []) assert.doesNotMatch(name, /\d{6,}|[0-9a-f]{40}/, `${workflow.short} / ${id}: give the job a name without it`);
    }
  }
});

// A job whose condition depends on another job may be skipped and still count. Each one is a decision, so a new one must be added here.
test('the jobs that may be skipped, or never run on a PR, are the known ones', () => {
  const list = runs => ON_PR.flatMap(workflow => workflow.jobs.filter(entry => entry.runs === runs).map(entry => `${workflow.short} / ${entry.id}`));
  assert.deepEqual(list('sometimes'), ['flutter_tests.yml / native_linux', 'flutter_tests.yml / native_macos',
    'signing_guard.yml / policy', 'signing_guard.yml / tests', 'signing_guard.yml / tests_other_os']);
  assert.deepEqual(list('never'), ['perf_probe_paired.yml / pair', 'perf_probe_paired.yml / posix_pair']);
  assert.deepEqual(ON_PR.flatMap(workflow => workflow.jobs.filter(entry => entry.informational).map(entry => entry.id)), ['design_report']);
});

// CI result stands for the whole of Flutter Tests, so it must see every other job, and a cancelled one must fail it.
test('CI result needs every job of Flutter Tests and rejects a cancelled one', () => {
  const { jobs } = ON_PR.find(workflow => workflow.short === 'flutter_tests.yml');
  const result = jobs.find(entry => entry.name === 'CI result');
  assert.deepEqual([...result.needs].sort(), jobs.filter(entry => entry !== result && !entry.informational).map(entry => entry.id).sort());
  assert.match(text('flutter_tests.yml'), /select\(\.value\.result == "failure" or \.value\.result == "cancelled"\)/);
});

test('the legs of real matrices: lists, include as maps and in one line, and expressions', () => {
  assert.deepEqual(legs('signing_install_windows.yml', 'install'), ['install and uninstall (windows-latest, x64)', 'install and uninstall (windows-11-arm, arm64)']);
  assert.deepEqual(legs('installed_plugin_probe.yml', 'installed'), ['Actual app / windows x64 / profile', 'Actual app / windows arm64 / profile']);
  assert.deepEqual(legs('webview-hosting-probe-tests.yml', 'test'), ['test (windows-latest)', 'test (ubuntu-latest)']);
  assert.deepEqual(legs('perf_probe.yml', 'desktop'), ['pdf-reader, framework, profile', 'pdf-book-view, framework, profile',
    'pdf-multi-window, framework, profile', 'pdf-multi-window, framework, release'].map(name => `Windows app measurements (${name})`));
  assert.equal(legs('signing_install_linux.yml', 'deb').length, 4);
  assert.equal(legs('signing_verifier_build.yml', 'verifier').length, 6);
});

test('a matrix is combined as GitHub combines it', () => {
  const matrix = (...lines) => job('name: ${{ matrix.os }}-${{ matrix.v }}-${{ matrix.x }}', 'strategy:', '  matrix:', ...lines.map(line => `    ${line}`)).legs;
  assert.deepEqual(matrix('os: [a, b]', "v: ['1', 2]"), ['a-1-', 'a-2-', 'b-1-', 'b-2-']);
  // include extends the combinations it matches, and adds a leg when it matches none.
  assert.deepEqual(matrix('os: [a, b]', 'include:', '  - os: a', '    x: extra', '  - { os: c, v: 9 } # new'), ['a--extra', 'b--', 'c-9-']);
  assert.deepEqual(matrix('os: [a, b]', 'v: [1, 2]', 'exclude:', '  - { os: a, v: 2 }'), ['a-1-', 'b-1-', 'b-2-']);
  assert.equal(matrix('os: ${{ fromJSON(needs.plan.outputs.list) }}'), null, 'a matrix that another job builds is not known');
  assert.equal(job('name: ${{ needs.plan.outputs.name }}').legs, null);
});

test('conditions: always, never, or decided by another job', () => {
  const runs = condition => job('needs: gate', `if: ${condition}`).runs;
  assert.equal(job('needs: gate').runs, 'always');
  assert.equal(runs("needs.gate.outputs.run == 'true'"), 'always');
  assert.equal(runs("${{ !cancelled() && needs.gate.outputs.run == 'true' }}"), 'always');
  assert.equal(runs("needs.gate.outputs.run == 'true' && (github.event_name == 'pull_request' || inputs.android)"), 'always');
  assert.equal(runs("github.event_name == 'workflow_dispatch' && needs.gate.outputs.run == 'true'"), 'never');
  assert.equal(runs("needs.scan.outputs.found == 'true'"), 'sometimes');
  assert.equal(runs("needs.gate.outputs.run != 'true'"), 'never');
  assert.equal(runs('contains(github.event.pull_request.title, needs.x.outputs.y)'), 'sometimes');
  assert.equal(evaluateExpression("inputs.mode || 'profile'"), 'profile');
  assert.equal(evaluateExpression('needs.x.result == github.sha'), UNKNOWN);
  assert.equal(evaluateExpression("a + 'b'"), UNKNOWN, 'syntax it does not know is unknown, not true');
});

test('a job that needs a job which may be skipped may be skipped itself', () => {
  const { jobs } = parseWorkflow(['name: X', 'on: pull_request', 'jobs:', '  a:', "    if: needs.z.outputs.go == 'yes'", '  b:', '    needs: a',
    '  c:', '    needs: [a]', '    if: ${{ !cancelled() }}', '  d:', "    if: github.event_name == 'push'", '  e:', '    needs: [a, d]'].join('\n'), 'x.yml');
  assert.deepEqual(jobs.map(entry => entry.runs), ['sometimes', 'sometimes', 'always', 'never', 'never']);
});
