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

test('only the latest run of a workflow proves a job, whatever order GitHub created the checks in', () => {
  const l10n = files('lib/settings/l10n/settings_en.arb');
  const passed = flutter();
  const without = run('flutter_tests.yml', [GATE, ['CI result', 'skipped']], { runNumber: 2 });
  assert.match(decide({ changed: l10n, runs: [passed, without, ...guards()] }).description, /Analyze did not run \(missing\)/);
  // A run that is replaced can leave its cancelled jobs behind after the new run has started.
  const replaced = run('goldens_guard.yml', [], { conclusion: 'cancelled' });
  const current = run('goldens_guard.yml', [['Golden image changes', 'success']], { runNumber: 2 });
  replaced.checks.push({ id: nextId++, name: 'Golden image changes', suite: replaced.run.check_suite_id, status: 'completed', conclusion: 'cancelled' });
  const others = guards().filter(entry => !entry.run.path.endsWith('goldens_guard.yml'));
  assert.equal(decide({ changed: l10n, runs: [flutter(), ...others, replaced, current] }).state, 'success');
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

const sha = n => String(n).padStart(40, '0');
// A small repository: every PR changes one documentation file, and `green` heads have passing guards.
function sweepGithub({ prs, statuses = {}, green = [], broken = [] }) {
  const passing = guards();
  const calls = [];
  const reply = (name, value) => async args => { calls.push([name, args]); return { data: value(args) }; };
  return {
    calls,
    paginate: async (method, args) => (await method(args)).data,
    rest: {
      pulls: {
        list: reply('list', args => (args.state === 'open' ? prs : [])),
        get: reply('get', args => prs.find(pr => pr.number === args.pull_number)),
        listFiles: reply('files', () => [{ filename: 'docs/user_guide.md' }]),
      },
      issues: { listEvents: reply('events', () => []) },
      repos: {
        getCombinedStatusForRef: reply('combined', args => ({ statuses: statuses[args.ref] ?? [] })),
        createCommitStatus: reply('status', () => ({})),
      },
      actions: { listWorkflowRunsForRepo: reply('runs', args => {
        if (broken.includes(args.head_sha)) throw new Error('Server Error');
        return green.includes(args.head_sha) ? passing.map(entry => ({ ...entry.run, head_sha: args.head_sha, event: 'pull_request',
          head_branch: 'topic', head_repository: { id: 5 }, created_at: '2026-12-22T10:01:00Z' })) : [];
      }) },
      checks: { listForRef: reply('checks', args => (green.includes(args.ref)
        ? passing.flatMap(entry => entry.checks).map(({ suite, ...check }) => ({ ...check, check_suite: { id: suite } })) : [])) },
    },
  };
}
const core = { info() {} };
const pull = (number, head = sha(number)) => ({ number, state: 'open', changed_files: 1, labels: [], created_at: '2026-12-22T10:00:00Z',
  head: { sha: head, ref: 'topic', repo: { id: 5, owner: { login: 'contributor' } } }, base: { ref: 'dev' } });
const own = (state, description) => [{ context: 'CI required', state, description }, { context: 'other', state: 'success' }];
const SWEEP = { repo: { owner: 'Otzaria', repo: 'otzaria' }, payload: {}, eventName: 'schedule' };
const find = (github, options = {}) => report.find({ github, context: SWEEP, core, workflowsDir: WORKFLOWS_DIR, ...options });
const PASSED = '4 required checks passed; extended suite not required';

test('the sweep finds every status that does not match the checks, a wrong success too, and writes nothing', async () => {
  const github = sweepGithub({
    prs: [1, 2, 3, 4, 5].map(number => pull(number)),
    green: [sha(1), sha(3), sha(5)],
    statuses: {
      [sha(1)]: own('success', `${PASSED} [#1 dev]`), // right
      [sha(2)]: own('success', `${PASSED} [#2 dev]`), // wrong: nothing ran on this head
      [sha(3)]: own('pending', 'Lockfile Guard running [#3 dev]'), // a lost event
      [sha(4)]: [{ context: 'other', state: 'success' }], // no status at all
      [sha(5)]: own('success', `${PASSED} [#5 main]`), // decided for another base
    },
  });
  assert.deepEqual(await find(github), [sha(2), sha(3), sha(4), sha(5)]);
  assert.equal(github.calls.some(([name]) => name === 'status'), false);
});

test('a head that the sweep cannot read is reported on, and does not stop the others', async () => {
  const github = sweepGithub({ prs: [pull(1), pull(2)], broken: [sha(1)] });
  assert.deepEqual(await find(github), [sha(1), sha(2)]);
});

test('the sweep is bounded, and reaches every PR in turn', async () => {
  const prs = Array.from({ length: 100 }, (_, i) => pull(i + 1));
  const seen = new Set();
  for (let hour = 0; hour < 5; hour++) {
    const github = sweepGithub({ prs });
    const found = await find(github, { now: hour * 3600000 });
    assert.equal(found.length, 40);
    assert.equal(github.calls.filter(([name, args]) => name === 'list' && args.state === 'open').length, 1);
    found.forEach(head => seen.add(head));
  }
  assert.equal(seen.size, 100);
});

test('a manual run finds the head of the PR that was typed, and rejects anything that is not a number', async () => {
  const github = sweepGithub({ prs: [pull(7), { ...pull(8), state: 'closed' }] });
  const typed = pr => find(github, { context: { ...SWEEP, eventName: 'workflow_dispatch', payload: { inputs: { pr } } } });
  assert.deepEqual(await typed(' 7 '), [sha(7)]);
  assert.deepEqual(await typed('8'), []);
  for (const text of ['7; rm -rf', '../7', '0', '-1', '1e3']) await assert.rejects(typed(text), /Not a pull request number/, text);
});

test('the sweep workflow only reads, and hands the commits to the job that writes', () => {
  const source = text('ci_required.yml');
  assert.match(source, /schedule:\n\s+- cron: '/);
  assert.match(source, /workflow_dispatch:\n\s+inputs:\n\s+pr:/);
  assert.ok(!/^\s+run:/m.test(source), 'no shell step: the typed number reaches only the script, as data');
  assert.ok(!/inputs\.pr/.test(source), 'the typed number is read from the event payload by the script');
  const [findJob, reportJob] = source.split(/^  report:$/m);
  assert.doesNotMatch(findJob, /statuses: write/);
  assert.match(reportJob, /needs: find\n/);
  assert.equal(source.match(/statuses: write/g).length, 1, 'one job writes the status');
  assert.match(reportJob, /concurrency:\n\s+group: ci-required-\$\{\{ matrix\.sha \}\}\n\s+cancel-in-progress: true/);
  assert.match(reportJob, /sha: \$\{\{ fromJSON\(needs\.find\.outputs\.shas \|\| format\('\["\{0\}"\]', github\.event\.pull_request\.head\.sha \|\| github\.event\.workflow_run\.head_sha\)\) \}\}/);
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
