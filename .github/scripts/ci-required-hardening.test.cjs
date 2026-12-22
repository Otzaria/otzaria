'use strict';

// What the "CI required" status must never accept or lose, tested against the real workflows of this
// checkout: neutral and other non-passing conclusions, the hourly sweep that repairs a lost event,
// direct pushes that a required status would reject, and the reviewed pull_request_target allowlist.

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const policy = require('./ci-required-policy.cjs');
const report = require('./ci-required.cjs');

const WORKFLOWS_DIR = path.join(__dirname, '../workflows');
const REPO_ROOT = path.join(__dirname, '../..');
const WORKFLOWS = report.loadWorkflows(WORKFLOWS_DIR);
const text = file => fs.readFileSync(path.join(WORKFLOWS_DIR, file), 'utf8');

// --- fixtures: a run and its check runs, as the policy reads them -----------------------
let nextId = 1;
function run(file, jobs, { runNumber = 1, status = 'completed', conclusion } = {}) {
  const suite = nextId++;
  const checks = jobs.map(([name, result, state = 'completed']) => ({
    id: nextId++, name, suite, status: state, conclusion: state === 'completed' ? result : null }));
  const failed = checks.some(check => ['failure', 'timed_out', 'startup_failure'].includes(check.conclusion));
  const workflow = WORKFLOWS.find(entry => entry.file === `.github/workflows/${file}`);
  return {
    run: { path: workflow.file, name: workflow.name, run_number: runNumber, check_suite_id: suite, status,
      conclusion: status === 'completed' ? (conclusion ?? (failed ? 'failure' : 'success')) : null },
    checks,
  };
}
const GATE = ['gate / run-ci label', 'success'];
const SCAN = 'no private keys in the tree or in the pull request history';
const guards = () => [
  run('lockfile_guard.yml', [['hosted package metadata is coherent', 'success'], ['pubspec.lock changes', 'success']]),
  run('goldens_guard.yml', [['Golden image changes', 'success']]),
  run('ui_baseline_guard.yml', [['ui_lint baseline growth', 'success']]),
  run('signing_guard.yml', [GATE, [SCAN, 'success'], ['policy, keyring and key expiry', 'skipped'], ['unit tests (${{ matrix.os }})', 'skipped']]),
];
const flutter = (analyze = 'success') => run('flutter_tests.yml', [GATE, ['Analyze', analyze], ['Detect native changes', 'skipped'],
  ['Test (shard ${{ matrix.shard }}/5)', 'skipped'], ['CI result', 'skipped']]);
const files = (...names) => names.map(filename => ({ filename }));

function decide({ changed, labels = [], runs }) {
  const { change, required } = policy.requiredChecks({ workflows: WORKFLOWS, baseRef: 'dev', files: changed, filesComplete: true, labels });
  const summaries = runs.map(entry => entry.run);
  const checks = runs.flatMap(entry => entry.checks);
  return policy.evaluate({ change, required, runs: summaries, checks });
}

// --- neutral, stale and other conclusions are not a pass ---------------------------------
// GitHub counts a neutral or skipped required check as passing; the status must not.

test('a neutral Analyze is not a pass for a code change', () => {
  const result = decide({ changed: files('lib/main.dart'), runs: [flutter('neutral'), ...guards()] });
  assert.equal(result.state, 'pending');
  assert.match(result.description, /Analyze did not run \(neutral\)/);
});

test('a neutral guard is not a pass', () => {
  const runs = [flutter(), ...guards().slice(0, 1), run('goldens_guard.yml', [['Golden image changes', 'neutral']]),
    ...guards().slice(2)];
  const result = decide({ changed: files('docs/user_guide.md'), runs });
  assert.equal(result.state, 'pending');
  assert.match(result.description, /Goldens Guard/);
});

test('a neutral conclusion after a failure does not clear the failure', () => {
  const failed = run('flutter_tests.yml', [GATE, ['Analyze', 'failure'], ['CI result', 'skipped']]);
  const later = run('flutter_tests.yml', [GATE, ['Analyze', 'neutral'], ['CI result', 'skipped']], { runNumber: 2 });
  const result = decide({ changed: files('lib/main.dart'), runs: [failed, later, ...guards()] });
  assert.equal(result.state, 'failure');
  assert.match(result.description, /Analyze/);
});

test('a cancelled or neutral run after a passing one takes the pass back, and one before it does not matter', () => {
  const neutral = run('flutter_tests.yml', [GATE, ['Analyze', 'neutral'], ['CI result', 'skipped']]);
  const passed = run('flutter_tests.yml', [GATE, ['Analyze', 'success'], ['CI result', 'skipped']], { runNumber: 2 });
  const cancelled = run('flutter_tests.yml', [GATE, ['Analyze', 'cancelled'], ['CI result', 'skipped']], { runNumber: 3 });
  const l10n = files('lib/settings/l10n/settings_en.arb');
  assert.equal(decide({ changed: l10n, runs: [neutral, passed, ...guards()] }).state, 'success');
  assert.equal(decide({ changed: l10n, runs: [passed, cancelled, ...guards()] }).state, 'pending');
  assert.equal(decide({ changed: l10n, runs: [passed, { ...neutral, run: { ...neutral.run, run_number: 3 } }, ...guards()] }).state, 'pending');
});

test('startup_failure and timed_out are failures, cancelled and neutral never are', () => {
  for (const [conclusion, state] of [['startup_failure', 'failure'], ['timed_out', 'failure'], ['cancelled', 'pending'], ['neutral', 'pending']]) {
    const result = decide({ changed: files('lib/settings/l10n/settings_en.arb'), runs: [flutter(conclusion), ...guards()] });
    assert.equal(result.state, state, conclusion);
  }
});

test('a neutral job of Signing Guard does not release a signing change', () => {
  const signing = run('signing_guard.yml', [GATE, [SCAN, 'success'], ['policy, keyring and key expiry', 'neutral'],
    ['unit tests (${{ matrix.os }})', 'success']]);
  const others = guards().filter(entry => !entry.run.path.endsWith('signing_guard.yml'));
  const result = decide({ changed: files('tool/signing/cli.py'), labels: ['run-ci'], runs: [flutter(), ...others, signing] });
  assert.notEqual(result.state, 'success');
});

// --- the sweep ---------------------------------------------------------------------------

function sweepGithub({ open, statuses, prs = {}, check = () => ({}) }) {
  const calls = [];
  return {
    calls,
    paginate: async (method, args) => method(args),
    rest: {
      pulls: {
        list: async args => { calls.push(['list', args]); return { data: open }; },
        get: async args => ({ data: prs[args.pull_number] }),
        listFiles: async () => [{ filename: 'docs/user_guide.md' }],
      },
      repos: {
        getCombinedStatusForRef: async args => { calls.push(['combined', args.ref]); return { data: { statuses: statuses[args.ref] ?? [] } }; },
        createCommitStatus: async args => { calls.push(['status', args]); },
      },
      actions: { listWorkflowRunsForRepo: async () => [] },
      checks: { listForRef: async () => [] },
    },
  };
}
const core = { info() {} };
const pull = (number, sha) => ({ number, state: 'open', changed_files: 1, labels: [], head: { sha }, base: { ref: 'dev' } });
const own = state => [{ context: 'CI required', state }, { context: 'other', state: 'success' }];
const SWEEP = { repo: { owner: 'Otzaria', repo: 'otzaria' }, payload: {}, eventName: 'schedule' };

test('the sweep evaluates only open PRs whose own status is not success, on their current heads', async () => {
  const github = sweepGithub({
    open: [pull(1, 'a1'), pull(2, 'b2'), pull(3, 'c3'), pull(4, 'd4')],
    statuses: { a1: own('success'), b2: own('pending'), c3: [{ context: 'other', state: 'success' }], d4: own('failure') },
    prs: { 2: pull(2, 'b2'), 3: pull(3, 'c3'), 4: pull(4, 'd4') },
  });
  await report({ github, context: SWEEP, core, workflowsDir: WORKFLOWS_DIR });
  const posted = github.calls.filter(call => call[0] === 'status').map(call => call[1].sha);
  assert.deepEqual(posted.sort(), ['b2', 'c3', 'd4']);
  assert.ok(github.calls.filter(call => call[0] === 'status').every(call => call[1].context === 'CI required'));
});

test('a stale success is never carried over: a PR whose head has no CI run is pending after the sweep', async () => {
  // The sweep reads the status of the current head only; a success on an older commit is a different SHA.
  const github = sweepGithub({ open: [pull(5, 'new-head')], statuses: { 'old-head': own('success') }, prs: { 5: pull(5, 'new-head') } });
  await report({ github, context: SWEEP, core, workflowsDir: WORKFLOWS_DIR });
  const status = github.calls.find(call => call[0] === 'status')[1];
  assert.equal(status.sha, 'new-head');
  assert.equal(status.state, 'pending');
});

test('the sweep is bounded', async () => {
  const open = Array.from({ length: 100 }, (_, i) => pull(i + 1, `sha${i + 1}`));
  const github = sweepGithub({ open, statuses: {}, prs: Object.fromEntries(open.map(entry => [entry.number, entry])) });
  await report({ github, context: SWEEP, core, workflowsDir: WORKFLOWS_DIR });
  assert.equal(github.calls.filter(call => call[0] === 'status').length, 40);
  assert.equal(github.calls.filter(call => call[0] === 'list').length, 1, 'one page of PRs');
});

test('a manual run evaluates the PR that was typed, and rejects anything that is not a number', async () => {
  const github = sweepGithub({ open: [], statuses: {}, prs: { 7: pull(7, 'x7') } });
  await report({ github, context: { ...SWEEP, eventName: 'workflow_dispatch', payload: { inputs: { pr: ' 7 ' } } }, core, workflowsDir: WORKFLOWS_DIR });
  assert.deepEqual(github.calls.filter(call => call[0] === 'status').map(call => call[1].sha), ['x7']);
  for (const typed of ['7; rm -rf', '../7', '0', '-1', '1e3']) {
    await assert.rejects(report({ github, context: { ...SWEEP, payload: { inputs: { pr: typed } } }, core, workflowsDir: WORKFLOWS_DIR }),
      /Not a pull request number/, typed);
  }
});

test('the sweep workflow reads the state again and writes only the status', () => {
  const source = text('ci_required.yml');
  assert.match(source, /schedule:\n\s+- cron: '/);
  assert.match(source, /workflow_dispatch:\n\s+inputs:\n\s+pr:/);
  assert.ok(!/^\s+run:/m.test(source), 'no shell step: the typed number reaches only the script, as data');
  assert.ok(!/inputs\.pr/.test(source), 'the typed number is read from the event payload by the script');
});

// --- direct pushes: a required status rejects a push of an unchecked commit --------------

test('the only workflow step that can push straight to a protected branch is the version bump of build-and-announce', () => {
  const pushing = fs.readdirSync(WORKFLOWS_DIR).filter(file => /^[^#\n]*\bgit push\b/m.test(text(file))).sort();
  // automerge pushes the PR's own branch, dev_health pushes a revert/* branch and opens a PR,
  // build-and-announce pushes to the branch the run was started from (an owner decision for the Ruleset).
  assert.deepEqual(pushing, ['automerge.yml', 'build-and-announce.yml', 'dev_health.yml']);
  assert.match(text('automerge.yml'), /git push -q --force-with-lease="\$head_ref:\$head" origin "HEAD:\$head_ref"/);
  assert.match(text('dev_health.yml'), /git push -q origin "HEAD:refs\/heads\/\$branch"/);
  const bump = text('build-and-announce.yml');
  assert.match(bump, /git push origin "HEAD:\$BRANCH"/);
  assert.match(bump, /id: push\n\s+if: github\.event_name == 'workflow_dispatch' && inputs\.new_version != ''/);
  assert.equal(bump.split('git push').length, 2, 'one push in the whole workflow');
});

test('no workflow gets a blanket bypass: the reporting workflow and automerge hold no extra token scope for the gate', () => {
  const source = text('ci_required.yml');
  assert.doesNotMatch(source, /BOT_APP|create-github-app-token|secrets\./);
  // The gate is judged for the bot's PRs exactly like for anyone's: it has no actor exemption.
  assert.doesNotMatch(fs.readFileSync(path.join(__dirname, 'ci-required.cjs'), 'utf8'), /otzaria-bot|\[bot\]|sender|actor/);
  assert.doesNotMatch(fs.readFileSync(path.join(__dirname, 'ci-required-policy.cjs'), 'utf8'), /otzaria-bot|\[bot\]|sender|actor/);
});

// --- the signing lint knows every pull_request_target workflow --------------------------

test('every pull_request_target workflow is in the reviewed allowlist of the signing workflow lint', () => {
  const lint = fs.readFileSync(path.join(REPO_ROOT, 'tool/signing/lint_workflows.py'), 'utf8');
  const allowlist = [...lint.match(/PR_TARGET_ALLOWLIST = \{([^}]*)\}/)[1].matchAll(/"([^"]+)"/g)].map(match => match[1]).sort();
  const found = fs.readdirSync(WORKFLOWS_DIR).filter(file => /^  pull_request_target:/m.test(text(file))).sort();
  assert.deepEqual(found, allowlist);
  assert.ok(found.includes('ci_required.yml'));
});
