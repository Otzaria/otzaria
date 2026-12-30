'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const report = require('./ci-required.cjs');

const HEAD = 'c'.repeat(40);
const WORKFLOWS_DIR = path.join(__dirname, '../workflows');
const workflowText = file => fs.readFileSync(path.join(WORKFLOWS_DIR, file), 'utf8');

const run = (file, suite, overrides = {}) => ({ id: suite, path: `.github/workflows/${file}`, name: file,
  run_number: 1, check_suite_id: suite, head_sha: HEAD, event: 'pull_request',
  head_branch: 'feature', head_repository: { id: 5 }, created_at: '2026-12-22T10:05:00Z', status: 'completed', conclusion: 'success',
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
  const read = (name, value) => async args => { calls.push([name, args]); const data = value(args); if (data instanceof Error) throw data; return { data }; };
  return {
    calls,
    paginate: async (method, args) => (await method(args)).data,
    rest: {
      pulls: {
        list: read('list', args => (args.state === 'open' ? state.prs.filter(entry => entry.state === 'open') : state.prs)),
        get: read('get', args => state.prs.find(entry => entry.number === args.pull_number)),
        listFiles: read('files', () => state.files),
      },
      issues: { listEvents: read('events', () => state.events ?? []) },
      actions: { listWorkflowRunsForRepo: read('runs', () => state.runs) },
      checks: { listForRef: read('checks', () => state.checks) },
      repos: { createCommitStatus: read('status', () => ({})) },
    },
  };
}
const core = { info() {} };
const pr = (overrides = {}) => ({ number: 9, state: 'open', changed_files: 1, labels: [], created_at: '2026-12-22T10:00:00Z', closed_at: null,
  head: { sha: HEAD, ref: 'feature', repo: { id: 5, owner: { login: 'contributor' } } }, base: { ref: 'dev' }, ...overrides });
const L10N = [{ filename: 'lib/settings/l10n/settings_en.arb' }];
const passing = (overrides = {}) => github({ prs: [pr()], runs: passingRuns(), checks: passingChecks(), files: L10N, ...overrides });
const run9 = gh => report({ github: gh, context: { repo: { owner: 'Otzaria', repo: 'otzaria' } }, core, sha: HEAD, workflowsDir: WORKFLOWS_DIR });
const posted = gh => gh.calls.filter(call => call[0] === 'status').map(call => call[1]);

test('the status is posted on the commit, and names the PR and the base it was decided for', async () => {
  const gh = passing();
  await run9(gh);
  assert.equal(gh.calls.find(c => c[0] === 'runs')[1].head_sha, HEAD);
  assert.equal(gh.calls.find(c => c[0] === 'checks')[1].filter, 'all');
  assert.deepEqual(posted(gh), [{ owner: 'Otzaria', repo: 'otzaria', sha: HEAD, context: 'CI required', state: 'success',
    description: '5 required checks passed; extended suite not required [#9 dev]', target_url: 'https://github.com/Otzaria/otzaria/actions/runs/1' }]);
});

test('runs of another commit do not count for the head', async () => {
  const gh = passing({ runs: passingRuns().map(r => (r.path.endsWith('flutter_tests.yml') ? { ...r, head_sha: 'd'.repeat(40) } : r)) });
  await run9(gh);
  assert.equal(posted(gh)[0].state, 'pending');
  assert.match(posted(gh)[0].description, /Analyze has not run/);
});

test('the labels are read from the PR, not from the event', async () => {
  const gh = passing({ prs: [pr({ labels: [{ name: 'run-ci' }] })] });
  await run9(gh);
  assert.equal(posted(gh)[0].state, 'pending');
  assert.match(posted(gh)[0].description, /CI result/);
});

test('an unreadable or incomplete file list is pending and says so', async () => {
  for (const [files, changed] of [[new Error('502'), 1], [L10N, 2], [L10N, 3001]]) {
    const gh = passing({ files, prs: [pr({ changed_files: changed })] });
    await run9(gh);
    assert.equal(posted(gh)[0].state, 'pending');
    assert.match(posted(gh)[0].description, /changed files could not be read in full/);
  }
});

test('nothing is posted on a commit that no open PR has as its head', async () => {
  for (const prs of [[], [pr({ state: 'closed' })], [pr({ head: { ...pr().head, sha: 'd'.repeat(40) } })]]) {
    const gh = passing({ prs });
    await run9(gh);
    assert.deepEqual(posted(gh), []);
  }
});

test('only a full commit id is accepted', async () => {
  for (const sha of [undefined, '', 'dev', 'abc123', `${HEAD}\n`]) {
    await assert.rejects(report({ github: passing(), context: { repo: {} }, core, sha, workflowsDir: WORKFLOWS_DIR }), /Not a commit/);
  }
});

// --- wiring ----------------------------------------------------------------------------

test('the status is re-evaluated on PR changes, at the start of a retry and after every PR check', () => {
  const text = workflowText('ci_required.yml');
  const request = workflowText('ci_required_request.yml');
  assert.match(request, /pull_request_target:\n\s+types: \[opened, reopened, synchronize, labeled, unlabeled, edited, ready_for_review\]/);
  assert.match(request, /^name: CI required request$/m);
  assert.match(text, /github\.event\.workflow\.name == 'CI required request'/);
  assert.match(text, /workflow_run:\n(?:\s+#.*\n)?\s+workflows: \['\*\*', '!CI required', '!Automerge', '!Auto-Draft Failed CI', '!CI retry on dev and flaky log', '!Dev health'\]/);
  assert.match(text, /github\.event\.workflow_run\.event == 'pull_request'/);
  // Only trusted code from the base runs, never the PR's.
  assert.doesNotMatch(text, /^\s+(ref|repository): .*pull_request\.head/m);
  assert.match(text, /ref: \$\{\{ github\.event\.repository\.default_branch \}\}/);
});

test('a listener recognizes a workflow with a run-name by the name of the workflow', () => {
  // workflow_run.name is the run-name when there is one: "CI required (completed)".
  const workflows = fs.readdirSync(WORKFLOWS_DIR).filter(file => /\.ya?ml$/.test(file)).map(workflowText);
  const titled = workflows.filter(text => /^run-name:/m.test(text)).map(text => text.match(/^name: (.*)$/m)[1]);
  assert.ok(titled.includes('CI required'));
  for (const text of workflows) {
    for (const [, name] of text.matchAll(/workflow_run\.name == '([^']+)'/g)) assert.ok(!titled.includes(name), name);
  }
  assert.match(workflowText('automerge.yml'), /github\.event\.workflow\.name == 'CI required'/);
});

test('no cancelled job of the status is left on a PR', () => {
  // A newer run cancels the job that writes the status. On a pull_request_target event that job is a check
  // of the PR's head, and a cancelled check keeps the PR red after every required check passed.
  const text = workflowText('ci_required.yml');
  assert.match(text, /cancel-in-progress: true/);
  assert.doesNotMatch(text, /^  pull_request(_target)?:/m);
  assert.doesNotMatch(workflowText('ci_required_request.yml'), /^\s*concurrency:/m);
  // The same for automerge: a waiting run is replaced, and CI required runs after every label too.
  assert.doesNotMatch(workflowText('automerge.yml'), /^  pull_request(_target)?:/m);
});

test('the other workflow_run listeners ignore CI required, and automerge waits for it', () => {
  for (const file of ['auto-draft-failed-ci.yml', 'ci_failure.yml']) {
    assert.match(workflowText(file), /workflows: \['\*\*', '!CI required', /, file);
  }
  assert.match(workflowText('automerge.yml'), /workflows: \['CI required', 'Flutter Tests'\]/);
  assert.match(workflowText('ci_required.yml'), /run-name: CI required \(\$\{\{ github\.event\.action \|\| github\.event_name \}\}\)/);
  assert.match(workflowText('automerge.yml'), /github\.event\.workflow_run\.display_title != 'CI required \(in_progress\)'/);
  assert.match(workflowText('automerge.yml'), /\.context == "CI required" and \.state == "success"/);
  // Its own runs on the PR are replaced (cancelled) all the time; only the status tells the result.
  assert.match(workflowText('automerge.yml'), /select\(\.path \| IN\("\.github\/workflows\/automerge\.yml", "\.github\/workflows\/ci_required\.yml", "\.github\/workflows\/ci_required_request\.yml"\) \| not\)/);
});
