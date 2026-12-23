'use strict';

// Replays of what happens to the "CI required" status over the life of a PR, against the
// real workflows of this checkout. A small stateful fake of GitHub holds the PR (head,
// base, labels, actor), every workflow run and every check run; each event runs the
// production report() and the statuses it posts are read back the way GitHub combines
// them (the last status of a context on a SHA wins). The pure policy is tested in
// ci-required-policy.test.cjs; here the question is the sequence of events.

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const report = require('./ci-required.cjs');
const policy = require('./ci-required-policy.cjs');

const WORKFLOWS_DIR = path.join(__dirname, '../workflows');
const workflowText = file => fs.readFileSync(path.join(WORKFLOWS_DIR, file), 'utf8');
const WORKFLOWS = report.loadWorkflows(WORKFLOWS_DIR);
const nameOf = file => WORKFLOWS.find(workflow => workflow.file === `.github/workflows/${file}`)?.name ?? file;

const GATE = ['gate / run-ci label', 'success'];
const SHARDS = [0, 1, 2, 3, 4].map(n => `Test (shard ${n}/5)`);
const HEAVY = [...SHARDS, 'Build (Windows)', 'Test (Windows)', 'Goldens (Windows)', 'Build (Linux)'];
const TEMPLATE_SHARD = 'Test (shard ${{ matrix.shard }}/5)';

// A workflow definition as the check runs of one run show it: [job name, conclusion].
const JOBS = {
  flutterClosed: (analyze = 'success') => [GATE, ['Analyze', analyze], ['Detect native changes', 'skipped'],
    [TEMPLATE_SHARD, 'skipped'], ['Build (Windows)', 'skipped'], ['CI result', 'skipped']],
  flutterOpen: (overrides = {}) => [GATE, ['Analyze', overrides.Analyze ?? 'success'],
    ['Detect native changes', 'success'], ...HEAVY.map(name => [name, overrides[name] ?? 'success']),
    ['CI result', overrides['CI result'] ?? (Object.values(overrides).some(v => v !== 'success') ? 'failure' : 'success')]],
  lockfile: () => [['hosted package metadata is coherent', 'success'], ['pubspec.lock changes', 'success']],
  goldens: () => [['Golden image changes', 'success']],
  uiBaseline: () => [['ui_lint baseline growth', 'success']],
  signingGuard: () => [GATE, ['no private keys in the tree or in the pull request history', 'success'],
    ['policy, keyring and key expiry', 'skipped'], ['unit tests (${{ matrix.os }})', 'skipped']],
};

const commit = name => Buffer.from(name.padEnd(20, '.')).toString('hex');
const [SHA1, SHA2, REBASED, BUMPED, FORK, OLD_FORK] = ['sha-1', 'sha-2', 'rebased', 'bumped', 'fork', 'old-fork'].map(commit);

class FakeRepo {
  constructor({ head = SHA1, base = 'dev', labels = [], actor = 'contributor', files = [{ filename: 'lib/search/search_page.dart' }],
    fork = false, sloppyRunFilter = false } = {}) {
    Object.assign(this, { head, base, labels, actor, files, fork, sloppyRunFilter });
    this.runs = [];
    this.checks = [];
    this.statuses = [];
    this.nextId = 1;
    this.calls = [];
    this.events = [];
    this.clock = 0;
  }

  // Every run and every base change happens a minute after the one before.
  tick() { return new Date(Date.UTC(2026, 11, 22, 10, this.clock++)).toISOString(); }

  retarget(base) {
    this.base = base;
    this.events.push({ event: 'base_ref_changed', created_at: this.tick() });
  }

  // A workflow run (event pull_request) on a commit; its check runs get ids in creation order.
  run(file, jobs, { sha = this.head, runNumber, status = 'completed', conclusion, event = 'pull_request' } = {}) {
    runNumber ??= 1 + this.runs.filter(r => r.path === `.github/workflows/${file}`).length;
    const suite = this.nextId++;
    const checks = jobs.map(([name, result, state = 'completed']) => ({
      id: this.nextId++, name, status: state, conclusion: state === 'completed' ? result : null, check_suite: { id: suite } }));
    const failed = checks.some(c => ['failure', 'timed_out'].includes(c.conclusion));
    const entry = { id: suite, path: `.github/workflows/${file}`, name: nameOf(file), run_number: runNumber, check_suite_id: suite,
      head_sha: sha, head_branch: 'feature', head_repository: { id: 5 }, created_at: this.tick(), event, status, conclusion: status === 'completed' ? (conclusion ?? (failed ? 'failure' : 'success')) : null,
      html_url: `https://example.test/runs/${suite}` };
    this.runs.push(entry);
    this.checks.push(...checks);
    return entry;
  }

  // Re-running a run: new check runs in the same suite, the summary follows the latest attempt.
  rerun(entry, jobs, { status = 'completed' } = {}) {
    const checks = jobs.map(([name, result, state = 'completed']) => ({
      id: this.nextId++, name, status: state, conclusion: state === 'completed' ? result : null, check_suite: { id: entry.check_suite_id } }));
    const failed = checks.some(c => ['failure', 'timed_out'].includes(c.conclusion));
    const cancelled = checks.some(c => c.conclusion === 'cancelled');
    Object.assign(entry, { status, conclusion: status !== 'completed' ? null : failed ? 'failure' : cancelled ? 'cancelled' : 'success' });
    this.checks.push(...checks);
    return entry;
  }

  // Every PR check a normal PR has, passing, without run-ci.
  settle(sha = this.head) {
    this.run('flutter_tests.yml', JOBS.flutterClosed(), { sha });
    this.run('lockfile_guard.yml', JOBS.lockfile(), { sha });
    this.run('goldens_guard.yml', JOBS.goldens(), { sha });
    this.run('ui_baseline_guard.yml', JOBS.uiBaseline(), { sha });
    this.run('signing_guard.yml', JOBS.signingGuard(), { sha });
    // With run-ci the gated workflows whose paths match run as well (ui_before_after.yml for a UI file).
    if (this.labels.includes('run-ci')) this.settleDedicated(sha);
  }

  // The whole extended suite on top (what run-ci adds).
  settleExtended(sha = this.head, overrides = {}) {
    this.runs = this.runs.filter(r => !(r.head_sha === sha && r.path.endsWith('flutter_tests.yml')));
    this.run('flutter_tests.yml', JOBS.flutterOpen(overrides), { sha });
    // With run-ci every gated workflow whose paths match the PR runs too (ui_before_after.yml for a UI file).
    this.settleDedicated(sha);
  }

  // The path-filtered workflows this PR's files require, gated or not (derived from the real workflows,
  // so a new workflow that names the same paths is run too), each with its jobs passing.
  settleDedicated(sha = this.head) {
    const { required } = policy.requiredChecks({ workflows: WORKFLOWS, baseRef: this.base,
      files: this.files, filesComplete: true, labels: this.labels });
    const wanted = required.filter(r => r.file !== '.github/workflows/flutter_tests.yml' &&
      (r.kind === 'extended' || (r.kind === 'workflow' && !this.runs.some(run => run.head_sha === sha && run.path === r.file))));
    for (const requirement of wanted) {
      const file = requirement.file.replace('.github/workflows/', '');
      this.runs = this.runs.filter(r => !(r.head_sha === sha && r.path === requirement.file));
      this.run(file, [...(requirement.kind === 'extended' ? [GATE] : []), ...requirement.legs.map(leg => [leg.name, leg.optional ? 'skipped' : 'success'])], { sha });
    }
  }

  push(sha) { this.head = sha; }

  pr() {
    return { number: 7, state: 'open', changed_files: this.files.length, labels: this.labels.map(name => ({ name })),
      user: { login: this.actor }, created_at: '2026-12-22T09:00:00Z',
      head: { sha: this.head, ref: 'feature', repo: { id: 5, fork: this.fork, owner: { login: 'contributor' } } }, base: { ref: this.base } };
  }

  github() {
    const self = this;
    return {
      paginate: async (method, args) => method(args),
      rest: {
        issues: { listEvents: async () => self.events },
        pulls: {
          get: async () => ({ data: self.pr() }),
          list: async () => [self.pr()],
          listFiles: async () => self.files,
        },
        actions: {
          listWorkflowRunsForRepo: async args => {
            self.calls.push(['runs', args]);
            return self.sloppyRunFilter ? self.runs : self.runs.filter(r => r.head_sha === args.head_sha && r.event === args.event);
          },
        },
        checks: { listForRef: async args => { self.calls.push(['checks', args]); return self.checks; } },
        repos: { createCommitStatus: async args => { self.statuses.push(args); } },
      },
    };
  }

  // An event of the PR, or the end of a workflow run of some commit: the status of that commit is decided.
  async event({ runHead = this.head } = {}) {
    await report({ github: this.github(), context: { repo: { owner: 'Otzaria', repo: 'otzaria' } }, core: { info() {} }, sha: runHead, workflowsDir: WORKFLOWS_DIR });
    return this.status();
  }

  // The combined state GitHub shows for the context on a SHA (the last one posted).
  status(sha = this.head) {
    const posted = this.statuses.filter(s => s.sha === sha && s.context === 'CI required');
    return posted.length ? posted[posted.length - 1] : { state: 'expected', description: 'no status on this commit' };
  }
}

// ----------------------------------------------------------------------------------------
// late-finishing run

test('a late-finishing workflow run keeps the status pending until it finishes, then settles it', async () => {
  const repo = new FakeRepo({ labels: ['run-ci'] });
  repo.settle();
  const flutter = repo.run('flutter_tests.yml', JOBS.flutterOpen({ 'Build (Windows)': 'success' }).map(([n]) => [n, 'queued', 'in_progress']),
    { status: 'in_progress' });
  repo.runs = repo.runs.filter(r => !(r.path.endsWith('flutter_tests.yml') && r !== flutter));
  assert.equal((await repo.event()).state, 'pending');
  repo.checks = repo.checks.filter(c => c.check_suite.id !== flutter.check_suite_id);
  repo.runs = repo.runs.filter(r => r !== flutter);
  repo.settleExtended();
  assert.equal((await repo.event()).state, 'success');
});

test('a run of an older commit finishing late changes nothing on the new head', async () => {
  const repo = new FakeRepo({ labels: ['run-ci'] });
  repo.settle(SHA1);
  repo.settleExtended(SHA1);
  repo.push(SHA2);
  // The event of the old commit's slow job arrives after the push: the head has nothing yet.
  assert.equal((await repo.event({ runHead: SHA1 })).state, 'expected');
  assert.equal(repo.statuses.length, 0, 'the old commit is not the head of an open PR, so nothing is posted');
  const own = await repo.event();
  assert.deepEqual([own.sha, own.state], [SHA2, 'pending']);
});

test('a late failure turns a green status red', async () => {
  const repo = new FakeRepo({ labels: ['run-ci'] });
  repo.settle();
  const flutter = repo.run('flutter_tests.yml', JOBS.flutterOpen());
  assert.equal((await repo.event()).state, 'success');
  // A slow job of a rerun attempt finishes red after the status was already green.
  repo.rerun(flutter, [['Test (Windows)', 'failure']]);
  const status = await repo.event();
  assert.equal(status.state, 'failure');
  assert.match(status.description, /Test \(Windows\)/);
});

// ----------------------------------------------------------------------------------------
// force push, rebase

test('a force push or rebase is evaluated again: results of the old SHA do not count', async () => {
  const repo = new FakeRepo({ labels: ['run-ci'] });
  repo.settle(SHA1);
  repo.settleExtended(SHA1);
  assert.equal((await repo.event()).state, 'success');
  repo.push(REBASED);
  assert.equal(repo.status().state, 'expected', 'a new SHA starts without a status');
  const fresh = await repo.event();
  assert.equal(fresh.state, 'pending');
  assert.match(fresh.description, /has not run on this commit/);
  assert.equal(repo.status(SHA1).state, 'success', 'the old SHA keeps its own result');
});

test('the SHA filter of the policy holds even if the API returned runs of other commits', async () => {
  const repo = new FakeRepo({ labels: ['run-ci'], sloppyRunFilter: true });
  repo.settle(SHA1);
  repo.settleExtended(SHA1);
  repo.push(SHA2);
  const status = await repo.event();
  assert.equal(status.state, 'pending');
});

test('a failure on the old SHA does not fail the rebased head', async () => {
  const repo = new FakeRepo({ labels: ['run-ci'] });
  repo.settle(SHA1);
  repo.settleExtended(SHA1, { 'Test (Windows)': 'failure' });
  assert.equal((await repo.event()).state, 'failure');
  repo.push(SHA2);
  repo.settle(SHA2);
  repo.settleExtended(SHA2);
  assert.equal((await repo.event()).state, 'success');
});

// ----------------------------------------------------------------------------------------
// base branch change

test('a base change decides the required checks again, and needs runs against the new base', async () => {
  const repo = new FakeRepo({ files: [{ filename: 'docs/user_guide.md' }] });
  repo.settle();
  assert.equal((await repo.event()).state, 'success');
  repo.retarget('some-topic-branch');
  const other = await repo.event();
  assert.equal(other.state, 'pending');
  assert.match(other.description, /must run again for this base; push or reopen the PR/);
  repo.retarget('dev');
  assert.match((await repo.event()).description, /must run again for this base; push or reopen the PR.*\[#7 dev\]$/);
  // Reopening the PR starts every workflow again, against dev.
  repo.settle();
  assert.equal((await repo.event()).state, 'success');
});

test('a PR retargeted to dev without CI having run on its head is not released', async () => {
  const repo = new FakeRepo({ base: 'some-topic-branch', files: [{ filename: 'docs/user_guide.md' }] });
  // Only the workflows without a branches filter (Signing Guard) ran for a base the others do not listen to.
  repo.run('signing_guard.yml', JOBS.signingGuard());
  assert.equal((await repo.event()).state, 'success');
  repo.retarget('dev');
  const status = await repo.event();
  assert.equal(status.state, 'pending');
  assert.match(status.description, /has not run on this commit/);
});

// ----------------------------------------------------------------------------------------
// labels

test('removing run-ci does not release a PR whose paths need the extended suite', async () => {
  const repo = new FakeRepo({ labels: ['run-ci'], files: [{ filename: 'tool/ci/test_shards.dart' }] });
  repo.settle();
  repo.settleExtended();
  repo.settleDedicated();
  assert.equal((await repo.event()).state, 'success');
  repo.labels = [];
  repo.runs = repo.runs.filter(r => !r.path.endsWith('flutter_tests.yml'));
  repo.checks = [];
  repo.settle();
  const status = await repo.event();
  assert.equal(status.state, 'pending');
  assert.match(status.description, /CI result.*add run-ci/);
});

test('adding run-ci or any other label can only add requirements', async () => {
  const repo = new FakeRepo({ labels: ['automerge', 'run-ci', 'goldens-approved', 'bug'], files: [{ filename: 'lib/main.dart' }] });
  repo.settle();
  const status = await repo.event();
  assert.equal(status.state, 'pending');
  assert.match(status.description, /CI result/);
});

// ----------------------------------------------------------------------------------------
// cancel and rerun

test('a cancelled required run is pending, not failed and not passing', async () => {
  const repo = new FakeRepo({ labels: ['run-ci'] });
  repo.settle();
  repo.run('flutter_tests.yml', [GATE, ['Analyze', 'success'], ['CI result', 'cancelled'], ...HEAVY.map(n => [n, 'cancelled'])],
    { conclusion: 'cancelled' });
  repo.runs = repo.runs.filter(r => !(r.path.endsWith('flutter_tests.yml') && r.run_number === 1 && r.conclusion !== 'cancelled'));
  const status = await repo.event();
  assert.equal(status.state, 'pending');
});

test('cancel and rerun: green once the rerun passes, pending while it runs', async () => {
  const repo = new FakeRepo({ labels: ['run-ci'] });
  repo.settle();
  const flutter = repo.run('flutter_tests.yml', JOBS.flutterOpen({ 'Build (Linux)': 'cancelled', 'CI result': 'cancelled' }),
    { conclusion: 'cancelled' });
  assert.equal((await repo.event()).state, 'pending');
  repo.rerun(flutter, [['Build (Linux)', 'queued', 'in_progress'], ['CI result', 'queued', 'in_progress']], { status: 'in_progress' });
  assert.equal((await repo.event()).state, 'pending');
  repo.rerun(flutter, [['Build (Linux)', 'success'], ['CI result', 'success']]);
  assert.equal((await repo.event()).state, 'success');
});

test('a rerun that is cancelled after a green attempt is pending, not green and not red', async () => {
  const repo = new FakeRepo({ labels: ['run-ci'] });
  repo.settle();
  const flutter = repo.run('flutter_tests.yml', JOBS.flutterOpen());
  assert.equal((await repo.event()).state, 'success');
  repo.rerun(flutter, [['Build (Linux)', 'cancelled']], { status: 'completed' });
  const status = await repo.event();
  assert.equal(status.state, 'pending');
  assert.match(status.description, /Analyze did not run \(cancelled\); run it again/);
});

// ----------------------------------------------------------------------------------------
// the latest attempt wins

test('a failed attempt followed by a green rerun of the same job is green', async () => {
  const repo = new FakeRepo({ labels: ['run-ci'] });
  repo.settle();
  const flutter = repo.run('flutter_tests.yml', JOBS.flutterOpen({ 'Build (Windows)': 'failure' }));
  assert.equal((await repo.event()).state, 'failure');
  repo.rerun(flutter, [['Build (Windows)', 'success'], ['CI result', 'success']]);
  assert.equal((await repo.event()).state, 'success');
});

test('a green attempt followed by a red rerun of the same job is red', async () => {
  const repo = new FakeRepo({ labels: ['run-ci'] });
  repo.settle();
  const flutter = repo.run('flutter_tests.yml', JOBS.flutterOpen());
  assert.equal((await repo.event()).state, 'success');
  repo.rerun(flutter, [['Build (Windows)', 'failure'], ['CI result', 'failure']]);
  assert.equal((await repo.event()).state, 'failure');
});

test('a failure that disappears: red, green, red again ends red', async () => {
  const repo = new FakeRepo({ labels: ['run-ci'] });
  repo.settle();
  const flutter = repo.run('flutter_tests.yml', JOBS.flutterOpen({ 'Test (Windows)': 'failure' }));
  repo.rerun(flutter, [['Test (Windows)', 'success'], ['CI result', 'success']]);
  assert.equal((await repo.event()).state, 'success');
  repo.rerun(flutter, [['Test (Windows)', 'failure'], ['CI result', 'failure']]);
  assert.equal((await repo.event()).state, 'failure');
});

test('a failed guard rerun green by a new run number is green; a later red run is red', async () => {
  const repo = new FakeRepo({ labels: ['run-ci'] });
  repo.settle();
  repo.settleExtended();
  repo.run('lockfile_guard.yml', [['hosted package metadata is coherent', 'failure']], { runNumber: 2 });
  assert.equal((await repo.event()).state, 'failure');
  repo.run('lockfile_guard.yml', JOBS.lockfile(), { runNumber: 3 });
  assert.equal((await repo.event()).state, 'success');
});

// ----------------------------------------------------------------------------------------
// permissions, bots and fork PRs

for (const actor of ['github-actions[bot]', 'otzaria-bot[bot]', 'dependabot[bot]', 'renovate[bot]', 'a-first-time-contributor']) {
  test(`the verdict does not depend on who opened the PR (${actor})`, async () => {
    const repo = new FakeRepo({ labels: ['run-ci'], actor, fork: actor === 'a-first-time-contributor' });
    repo.settle();
    assert.equal((await repo.event()).state, 'pending');
    repo.settleExtended();
    assert.equal((await repo.event()).state, 'success');
  });
}

test('a fork PR whose runs wait for approval stays pending and never passes', async () => {
  const repo = new FakeRepo({ fork: true });
  for (const file of ['flutter_tests.yml', 'lockfile_guard.yml', 'goldens_guard.yml', 'ui_baseline_guard.yml', 'signing_guard.yml']) {
    repo.run(file, [], { conclusion: 'action_required' });
  }
  const status = await repo.event();
  assert.equal(status.state, 'pending');
  assert.match(status.description, /waits for approval/);
});

test('the status of a fork PR is posted on its head, and never on a commit it has left', async () => {
  const repo = new FakeRepo({ fork: true, labels: ['run-ci'], head: FORK });
  repo.settle();
  await repo.event({ runHead: OLD_FORK });
  assert.equal(repo.statuses.length, 0);
  assert.equal((await repo.event()).sha, FORK);
});

test('the reporting workflow runs no code of the PR and holds only the permissions it uses', () => {
  const text = workflowText('ci_required.yml');
  // workflow_run gives a write token: the workflow may check out only the base.
  // The head SHA is a commit id, and the only thing of the PR that the workflow uses.
  assert.doesNotMatch(text, /github\.event\.pull_request\.|github\.head_ref|github\.event\.workflow_run\.(head_branch|display_title|head_commit)/);
  assert.match(text, /ref: \$\{\{ github\.event\.repository\.default_branch \}\}/);
  assert.match(text, /persist-credentials: false/);
  assert.match(text, /sparse-checkout: \|\n\s+\.github\/scripts\n\s+\.github\/workflows\n/);
  assert.match(text, /^permissions: \{\}$/m);
  assert.match(text, /statuses: write/);
  for (const permission of ['contents: write', 'pull-requests: write', 'issues: write', 'actions: write', 'checks: write', 'id-token: write']) {
    assert.ok(!text.includes(permission), permission);
  }
  assert.ok(!/secrets\./.test(text), 'no secret is read');
  assert.ok(!/^\s+run:/m.test(text), 'no shell step that could interpolate PR text');
  // The workflow that does run on pull_request_target gets no permission, no code and no text of the PR.
  const request = workflowText('ci_required_request.yml');
  assert.match(request, /^permissions: \{\}$/m);
  assert.doesNotMatch(request, /^ {4}permissions:|uses:|secrets\.|github\.event\.pull_request/m);
});

test('the status script reads only the GitHub API and the trusted workflows directory', () => {
  const scripts = ['ci-required.cjs', 'ci-required-policy.cjs', 'ci-required-runs.cjs', 'ci-required-workflows.cjs'];
  for (const file of scripts) {
    const source = fs.readFileSync(path.join(__dirname, file), 'utf8');
    assert.doesNotMatch(source, /child_process|\bexec\(|\beval\(|new Function|process\.env/, file);
    for (const [, required] of source.matchAll(/require\(([^)]*)\)/g)) {
      assert.ok(["'node:fs'", "'node:path'", ...scripts.map(name => `'./${name}'`)].includes(required), `${file}: ${required}`);
    }
  }
});

// ----------------------------------------------------------------------------------------
// build-and-announce and bump_version

test('build-and-announce is not a PR check: no pull_request trigger, so it is never required', () => {
  const workflow = WORKFLOWS.find(w => w.file === '.github/workflows/build-and-announce.yml');
  assert.equal(workflow.pullRequest, null);
  const required = require('./ci-required-policy.cjs').requiredChecks({ workflows: WORKFLOWS, baseRef: 'dev',
    files: [{ filename: '.github/workflows/build-and-announce.yml' }], filesComplete: true, labels: ['run-ci'] }).required;
  assert.equal(required.some(r => r.file === workflow.file), false);
});

for (const sloppyRunFilter of [false, true]) {
test(`a bump_version or release run on the same commit neither counts nor fails the PR (API filter ${sloppyRunFilter ? 'ignored' : 'applied'})`, async () => {
  const repo = new FakeRepo({ labels: ['run-ci'], sloppyRunFilter });
  repo.settle();
  repo.settleExtended();
  // workflow_dispatch of Build, Release and Announce on the PR branch: its jobs fail, on another event.
  repo.run('build-and-announce.yml', [['bump_version', 'failure'], ['Build Windows', 'cancelled']], { event: 'workflow_dispatch' });
  repo.run('build-and-announce.yml', [['bump_version', 'failure']], { event: 'release' });
  repo.run('signing_native_smoke.yml', [['Android APK', 'failure']], { event: 'push' });
  assert.equal((await repo.event()).state, 'success');
});
}

test('a version bump pushed to the PR branch is a new head and is evaluated from scratch', async () => {
  const repo = new FakeRepo({ labels: ['run-ci'] });
  repo.settle(SHA1);
  repo.settleExtended(SHA1);
  assert.equal((await repo.event()).state, 'success');
  repo.push(BUMPED);
  const status = await repo.event();
  assert.equal(status.state, 'pending');
  assert.equal(status.sha, BUMPED);
});

test('the listeners that follow every workflow skip the release workflow, and the status job runs only for PR events', () => {
  const text = workflowText('ci_required.yml');
  // The job runs at the end of ci_required_request.yml (PR events), for the sweep and the manual run, and for any other workflow_run only when that run was a PR's.
  const condition = text.match(/^    if: >-\n((?: {6}.*\n)+)/m)[1].replace(/\s+/g, ' ').trim();
  assert.equal(condition, "!cancelled() && ((github.event.workflow.name == 'CI required request' && github.event.action == 'completed') || (github.event.workflow_run.event == 'pull_request' && " +
    "(github.event.action == 'completed' || github.event.workflow_run.run_attempt > 1)) || " +
    "(needs.find.result == 'success' && needs.find.outputs.shas != '[]'))");
  assert.match(text, /^    if: github\.event_name == 'schedule' \|\| github\.event_name == 'workflow_dispatch'$/m);
  assert.match(workflowText('build-and-announce.yml'), /^on:\n  workflow_dispatch:/m);
  assert.doesNotMatch(workflowText('build-and-announce.yml').split(/^jobs:/m)[0], /pull_request/);
});

// ----------------------------------------------------------------------------------------
// what the status must not break: Goldens Guard, flaky-ci retries, automerge

test('Goldens Guard: red without the approval label, green after the label reruns it, Windows goldens still required', async () => {
  const repo = new FakeRepo({ files: [{ filename: 'test/goldens/goldens/reader.png' }] });
  repo.run('flutter_tests.yml', JOBS.flutterClosed());
  repo.run('lockfile_guard.yml', JOBS.lockfile());
  repo.run('ui_baseline_guard.yml', JOBS.uiBaseline());
  repo.run('signing_guard.yml', JOBS.signingGuard());
  const guard = repo.run('goldens_guard.yml', [['Golden image changes', 'failure']]);
  assert.equal((await repo.event()).state, 'failure');
  repo.labels = ['goldens-approved'];
  repo.rerun(guard, [['Golden image changes', 'success']]);
  const approved = await repo.event();
  assert.equal(approved.state, 'pending');
  assert.match(approved.description, /CI result/, 'the approval does not replace the Windows goldens');
  repo.labels = ['goldens-approved', 'run-ci'];
  repo.settleExtended(repo.head, { 'Goldens (Windows)': 'failure' });
  const windows = await repo.event();
  assert.equal(windows.state, 'failure');
  assert.match(windows.description, /Goldens \(Windows\)/);
  repo.settleExtended(repo.head, {});
  assert.equal((await repo.event()).state, 'success');
});

test('flaky-ci: a shard that fails once and passes on the automatic retry ends green', async () => {
  const repo = new FakeRepo({ labels: ['run-ci'] });
  repo.settle();
  const flutter = repo.run('flutter_tests.yml', JOBS.flutterOpen({ 'Test (shard 2/5)': 'failure' }));
  const failed = await repo.event();
  assert.equal(failed.state, 'failure');
  assert.match(failed.description, /Test \(shard 2\/5\)/);
  repo.rerun(flutter, [['Test (shard 2/5)', 'queued', 'in_progress'], ['CI result', 'queued', 'in_progress']], { status: 'in_progress' });
  assert.equal((await repo.event()).state, 'pending', 'not failed while the retry runs');
  repo.rerun(flutter, [['Test (shard 2/5)', 'success'], ['CI result', 'success']]);
  assert.equal((await repo.event()).state, 'success');
});

test('automerge needs CI result and the CI required status, merges only a head that has both, and never right after its own rebase', () => {
  const text = workflowText('automerge.yml');
  assert.match(text, /any\(\.\[\]; \.name == "CI result" and \.conclusion == "success"\)/);
  assert.match(text, /any\(\.statuses\[\]\?; \.context == "CI required" and \.state == "success"/);
  assert.ok(text.indexOf('"CI required" and .state == "success"') < text.indexOf('gh pr merge'));
  assert.match(text, /--match-head-commit "\$head"/);
  const afterRebase = text.slice(text.indexOf('Rebased and pushed'), text.indexOf('Rebased and pushed') + 400);
  assert.match(afterRebase, /merging after CI passes on it"\n\s+exit 0/);
  // The bot's own push keeps run-ci, so the rebased head gets the same CI as before.
  assert.match(workflowText('pr_labels.yml'), /github\.event\.sender\.login != 'otzaria-bot\[bot\]'/);
  // A finished CI required run wakes automerge up, and it checks every labelled PR (its SHA is dev's).
  assert.match(text, /github\.event\.workflow_run\.name == 'CI required' && github\.event\.workflow_run\.conclusion == 'success'/);
});
