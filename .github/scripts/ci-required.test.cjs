'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const report = require('./ci-required.cjs');

const HEAD = 'current-head';
const WORKFLOWS_DIR = path.join(__dirname, '../workflows');
const workflowText = file => fs.readFileSync(path.join(WORKFLOWS_DIR, file), 'utf8');

const run = (file, suite, overrides = {}) => ({ id: suite, path: `.github/workflows/${file}`, name: file,
  run_number: 1, check_suite_id: suite, head_sha: HEAD, status: 'completed', conclusion: 'success',
  html_url: `https://github.com/Otzaria/otzaria/actions/runs/${suite}`, ...overrides });
const check = (id, name, suite, conclusion = 'success') => ({ id, name, status: 'completed', conclusion, check_suite: { id: suite } });
// Without run-ci: Analyze and the guards pass, the rest is skipped. The test file changes are inert (strings only).
const passingRuns = () => [run('flutter_tests.yml', 1), run('lockfile_guard.yml', 2), run('goldens_guard.yml', 3), run('ui_baseline_guard.yml', 4),
  run('signing_guard.yml', 5)];
const passingChecks = () => [check(10, 'gate / run-ci label', 1), check(11, 'Analyze', 1), check(12, 'CI result', 1, 'skipped'),
  check(20, 'hosted package metadata is coherent', 2), check(21, 'pubspec.lock changes', 2),
  check(30, 'Golden image changes', 3), check(40, 'ui_lint baseline growth', 4),
  check(50, 'no private keys in the tree or in the pull request history', 5), check(51, 'policy, keyring and key expiry', 5, 'skipped')];

function github(state) {
  const calls = [];
  return {
    calls,
    paginate: async (method, args) => method(args),
    rest: {
      pulls: {
        list: async args => { calls.push(['list', args]); return state.open ?? []; },
        get: async args => ({ data: state.prs[args.pull_number] }),
        listFiles: async () => { if (state.files instanceof Error) throw state.files; return state.files; },
      },
      actions: {
        listWorkflowRunsForRepo: async args => { calls.push(['runs', args]); return state.runs; },
      },
      checks: {
        listForRef: async args => { calls.push(['checks', args]); return state.checks; },
      },
      repos: { createCommitStatus: async args => { calls.push(['status', args]); } },
    },
  };
}
const core = { info() {} };
const pr = (overrides = {}) => ({ number: 9, state: 'open', changed_files: 1, labels: [],
  head: { sha: HEAD }, base: { ref: 'dev' }, ...overrides });
const statusOf = gh => gh.calls.find(c => c[0] === 'status')?.[1];
const prEvent = { repo: { owner: 'Otzaria', repo: 'otzaria' }, payload: { pull_request: { number: 9 } } };

test('a pull_request_target event reports on the head of its PR', async () => {
  const gh = github({ prs: { 9: pr() }, runs: passingRuns(), checks: passingChecks(), files: [{ filename: 'lib/settings/l10n/settings_en.arb' }] });
  await report({ github: gh, context: prEvent, core, workflowsDir: WORKFLOWS_DIR });
  assert.equal(gh.calls.find(c => c[0] === 'runs')[1].head_sha, HEAD);
  assert.equal(gh.calls.find(c => c[0] === 'checks')[1].filter, 'all');
  const status = statusOf(gh);
  assert.deepEqual({ sha: status.sha, context: status.context, state: status.state },
    { sha: HEAD, context: 'CI required', state: 'success' });
  assert.equal(status.target_url, 'https://github.com/Otzaria/otzaria/actions/runs/1');
});

test('runs of another commit do not count for the head', async () => {
  const runs = passingRuns().map(r => (r.path.endsWith('flutter_tests.yml') ? { ...r, head_sha: 'older-head' } : r));
  const gh = github({ prs: { 9: pr() }, runs, checks: passingChecks(), files: [{ filename: 'lib/settings/l10n/settings_en.arb' }] });
  await report({ github: gh, context: prEvent, core, workflowsDir: WORKFLOWS_DIR });
  assert.equal(statusOf(gh).state, 'pending');
  assert.match(statusOf(gh).description, /Analyze has not run/);
});

test('the labels are read from the PR, not from the event', async () => {
  const gh = github({ prs: { 9: pr({ labels: [{ name: 'run-ci' }] }) }, runs: passingRuns(), checks: passingChecks(),
    files: [{ filename: 'lib/settings/l10n/settings_en.arb' }] });
  await report({ github: gh, context: prEvent, core, workflowsDir: WORKFLOWS_DIR });
  assert.equal(statusOf(gh).state, 'pending');
  assert.match(statusOf(gh).description, /CI result/);
});

test('an unreadable or incomplete file list is pending and says so', async () => {
  for (const [files, changed] of [[new Error('502'), 1], [[{ filename: 'lib/settings/l10n/settings_en.arb' }], 2]]) {
    const gh = github({ prs: { 9: pr({ changed_files: changed }) }, runs: passingRuns(), checks: passingChecks(), files });
    await report({ github: gh, context: prEvent, core, workflowsDir: WORKFLOWS_DIR });
    assert.equal(statusOf(gh).state, 'pending');
    assert.match(statusOf(gh).description, /changed files could not be read in full/);
  }
});

test('reports on the current head of a fork PR found by its branch', async () => {
  const gh = github({ open: [{ number: 9 }], prs: { 9: pr() }, runs: passingRuns(), checks: passingChecks(),
    files: [{ filename: 'lib/settings/l10n/settings_en.arb' }] });
  const context = { repo: { owner: 'Otzaria', repo: 'otzaria' }, payload: { repository: { id: 1 },
    workflow_run: { head_sha: 'older-head', head_branch: 'feature', pull_requests: [],
      head_repository: { owner: { login: 'contributor' } } } } };
  await report({ github: gh, context, core, workflowsDir: WORKFLOWS_DIR });
  assert.deepEqual(gh.calls.find(c => c[0] === 'list')[1].head, 'contributor:feature');
  assert.equal(statusOf(gh).sha, HEAD);
  assert.equal(statusOf(gh).state, 'success');
});

test('uses the PRs of a same-repository run and skips closed ones', async () => {
  const gh = github({ prs: { 4: pr({ number: 4, state: 'closed' }) }, runs: [], checks: [], files: [] });
  const context = { repo: { owner: 'Otzaria', repo: 'otzaria' }, payload: { repository: { id: 1 },
    workflow_run: { head_branch: 'feature', pull_requests: [{ number: 4, base: { repo: { id: 1 } } },
      { number: 5, base: { repo: { id: 2 } } }] } } };
  await report({ github: gh, context, core, workflowsDir: WORKFLOWS_DIR });
  assert.equal(gh.calls.some(c => c[0] === 'list' || c[0] === 'status'), false);
});

// --- wiring ----------------------------------------------------------------------------

test('the status is re-evaluated on every push, label and base change, and after every PR check', () => {
  const text = workflowText('ci_required.yml');
  assert.match(text, /pull_request_target:\n\s+types: \[opened, reopened, synchronize, labeled, unlabeled, edited, ready_for_review\]/);
  assert.match(text, /workflow_run:\n(?:\s+#.*\n)?\s+workflows: \['\*\*', '!CI required', '!Automerge', '!Auto-Draft Failed CI', '!CI retry on dev and flaky log', '!Dev health'\]/);
  assert.match(text, /github\.event\.workflow_run\.event == 'pull_request'/);
  // Only trusted code from the base runs, never the PR's.
  assert.doesNotMatch(text, /^\s+(ref|repository): .*pull_request\.head/m);
  assert.match(text, /ref: \$\{\{ github\.event\.repository\.default_branch \}\}/);
});

test('the other workflow_run listeners ignore CI required, and automerge waits for it', () => {
  for (const file of ['auto-draft-failed-ci.yml', 'ci_failure.yml']) {
    assert.match(workflowText(file), /workflows: \['\*\*', '!CI required', /, file);
  }
  assert.doesNotMatch(workflowText('automerge.yml'), /'!CI required'/);
  assert.match(workflowText('automerge.yml'), /\.context == "CI required" and \.state == "success"/);
});
