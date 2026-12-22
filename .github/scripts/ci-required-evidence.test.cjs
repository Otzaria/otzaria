'use strict';

// What counts as proof for "CI required". Each group replays one way in which the status could be
// green although nothing showed that the required checks passed: runs of another PR or of an
// earlier base, required jobs that were cancelled, two writers of one status, and a changed-file
// list that could not be read. The real workflows of this checkout and the production report()
// are used; only the GitHub API is a fake.

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const report = require('./ci-required.cjs');
const { attributeRuns } = require('./ci-required-runs.cjs');

const WORKFLOWS_DIR = path.join(__dirname, '../workflows');
const workflowText = file => fs.readFileSync(path.join(WORKFLOWS_DIR, file), 'utf8');
const SHA = 'a'.repeat(40);
const T = minute => new Date(Date.UTC(2026, 11, 22, 10, minute)).toISOString().replace('.000', '');

const GATE = ['gate / run-ci label', 'success'];
const SCAN = 'no private keys in the tree or in the pull request history';
const L10N = [{ filename: 'lib/settings/l10n/settings_en.arb' }];
const INSTALLER = [{ filename: 'installer/otzaria.iss' }];

// One repository: PRs, runs, check runs, issue events, and the statuses that were posted.
class Repo {
  constructor() {
    Object.assign(this, { prs: [], runs: [], checks: [], events: {}, statuses: [], files: L10N, nextId: 1, listFilesError: null, hooks: {} });
  }

  pr(number, base, { labels = [], created = 0, closed = null, sha = SHA, branch = 'feature', repoId = 5, owner = 'contributor' } = {}) {
    const entry = { number, state: closed === null ? 'open' : 'closed', labels: labels.map(name => ({ name })), created_at: T(created),
      closed_at: closed === null ? null : T(closed), base: { ref: base },
      head: { sha, ref: branch, repo: { id: repoId, owner: { login: owner } }, user: { login: owner } } };
    this.prs.push(entry);
    return entry;
  }

  retarget(pr, base, minute, event = 'base_ref_changed') {
    pr.base = { ref: base };
    (this.events[pr.number] ??= []).push({ event, created_at: T(minute) });
  }

  // from: the PR whose merge ref the run tested. Only a run that calls ci_gate.yml names it.
  run(file, jobs, { from, at = 1, number = 1, status = 'completed', conclusion, branch = 'feature', repoId = 5 } = {}) {
    const suite = this.nextId++;
    const gated = jobs.some(([name]) => name.startsWith('gate / '));
    const failed = jobs.some(([, result]) => result === 'failure');
    const entry = { id: suite, path: `.github/workflows/${file}`, name: file, run_number: number, run_attempt: 1, check_suite_id: suite,
      head_sha: SHA, head_branch: branch, head_repository: { id: repoId, owner: { login: 'contributor' } }, event: 'pull_request',
      created_at: T(at), status, conclusion: status === 'completed' ? conclusion ?? (failed ? 'failure' : 'success') : null, pull_requests: [],
      referenced_workflows: gated && from ? [{ path: `Otzaria/otzaria/.github/workflows/ci_gate.yml@${'c'.repeat(40)}`, sha: 'c'.repeat(40), ref: `refs/pull/${from}/merge` }] : [],
      html_url: `https://example.test/${suite}` };
    this.runs.push(entry);
    this.attempt(entry, jobs);
    return entry;
  }

  attempt(run, jobs) {
    for (const [name, conclusion, status = 'completed'] of jobs) {
      this.checks.push({ id: this.nextId++, name, status, conclusion: status === 'completed' ? conclusion : null, check_suite: { id: run.check_suite_id } });
    }
  }

  // The checks a PR without run-ci gets, all passing.
  guards(from, options = {}, { signing = 'skipped' } = {}) {
    const run = (file, jobs) => this.run(file, jobs, { from, ...options });
    return {
      lockfile: run('lockfile_guard.yml', [['hosted package metadata is coherent', 'success'], ['pubspec.lock changes', 'success']]),
      goldens: run('goldens_guard.yml', [['Golden image changes', 'success']]),
      ui: run('ui_baseline_guard.yml', [['ui_lint baseline growth', 'success']]),
      signing: run('signing_guard.yml', [GATE, [SCAN, 'success'], ['policy, keyring and key expiry', signing],
        ['unit tests (ubuntu-latest)', signing], ['unit tests (${{ matrix.os }})', 'skipped']]),
    };
  }

  flutter(from, options = {}, result = 'skipped') {
    return this.run('flutter_tests.yml', [GATE, ['Analyze', 'success'], ['Detect native changes', result],
      ...(result === 'success' ? [0, 1, 2, 3, 4].map(n => [`Test (shard ${n}/5)`, 'success']) : [['Test (shard ${{ matrix.shard }}/5)', 'skipped']]),
      ['CI result', result]], { from, ...options });
  }

  // Everything installer/otzaria.iss requires, with run-ci, except what `skip` names.
  installer(from, { skip = [], windows = 'success', arm = 'success' } = {}) {
    this.guards(from);
    this.flutter(from, {}, 'success');
    const runs = {
      'signing_assistant_windows.yml': [GATE, ['signed throw-away fixtures', 'success'], ['x64 verifier (as bundled in the shipped assistant)', 'success'],
        ['assistant on windows-latest', 'success'], ['assistant on windows-11-arm', 'success']],
      'windows_identity_qa.yml': [GATE, ['identity tests (clean checkout)', 'success'], ['file properties (x64)', 'success'], ['file properties (arm64)', 'success'],
        ['Windows identity QA result', 'success']],
      'signing_native_smoke.yml': [GATE, ['Windows (windows-latest)', 'success'], ['Windows (windows-11-arm)', 'success'], ['macOS', 'success'],
        ['Linux RPM (bookworm x64 (as the release build))', 'success'], ['Linux RPM (bookworm arm64 (as the release build))', 'success'],
        ['Linux RPM (ubuntu host)', 'success'], ['Android APK', 'success']],
      'signing_install_windows.yml': [GATE, ['download_assistant.iss compiles (windows-latest)', windows], ['download_assistant.iss compiles (windows-11-arm)', windows],
        ['install and uninstall (windows-latest, x64)', windows], ['install and uninstall (windows-11-arm, arm64)', arm]],
    };
    for (const [file, jobs] of Object.entries(runs)) if (!skip.includes(file)) this.run(file, jobs, { from });
  }

  github() {
    const self = this;
    const copy = value => structuredClone(value);
    const call = async (name, value) => { await self.hooks[name]?.(); return typeof value === 'function' ? value() : value; };
    const list = (name, select) => async args => ({ data: await call(name, () => copy(select(args))) });
    return {
      paginate: async (method, args) => (await method(args)).data,
      rest: {
        pulls: {
          list: list('pulls', ({ state, head }) => self.prs.filter(pr => (state === 'all' || pr.state === 'open') &&
            (!head || head === `${pr.head.repo.owner.login}:${pr.head.ref}`)).map(pr => ({ ...pr, changed_files: undefined }))),
          get: async ({ pull_number }) => ({ data: await call('pull', () => copy({ ...self.prs.find(pr => pr.number === pull_number), changed_files: self.changedFiles ?? self.files.length })) }),
          listFiles: async () => { if (self.listFilesError) throw self.listFilesError; return { data: copy(self.files) }; },
        },
        issues: { listEvents: list('events', ({ issue_number }) => self.events[issue_number] ?? []) },
        actions: { listWorkflowRunsForRepo: list('runs', ({ head_sha }) => self.runs.filter(run => run.head_sha === head_sha)) },
        checks: { listForRef: list('checks', () => self.checks) },
        repos: {
          getCombinedStatusForRef: async ({ ref }) => ({ data: { statuses: self.status(ref) ? [self.status(ref)] : [] } }),
          createCommitStatus: async args => { await self.hooks.post?.(args); self.statuses.push(args); },
        },
      },
    };
  }

  status(sha = SHA) { return this.statuses.filter(entry => entry.sha === sha).at(-1); }

  async event(number) {
    const pr = this.prs.find(entry => entry.number === number);
    const context = { repo: { owner: 'Otzaria', repo: 'otzaria' }, eventName: 'pull_request_target', payload: { repository: { id: 1 }, pull_request: structuredClone(pr) } };
    await report({ github: this.github(), context, core: { info() {} }, sha: pr.head.sha, workflowsDir: WORKFLOWS_DIR });
    return this.status();
  }
}

// --- 1. runs of another PR, or of an earlier base ---------------------------------------------

test('control: the PR\'s own passing runs release it', async () => {
  const repo = new Repo();
  repo.pr(7, 'dev');
  repo.guards(7);
  repo.flutter(7);
  assert.equal((await repo.event(7)).state, 'success');
});

test('the runs of a PR from the same branch to main do not release the PR to dev', async () => {
  const repo = new Repo();
  repo.pr(8, 'main', { created: 0 });
  repo.guards(8, { at: 1 });
  repo.flutter(8, { at: 1 });
  repo.pr(7, 'dev', { created: 5 });
  assert.equal((await repo.event(7)).state, 'pending');
});

test('runs from before the PR was retargeted to dev do not release it', async () => {
  const repo = new Repo();
  const pr = repo.pr(7, 'main');
  repo.guards(7, { at: 1 });
  repo.flutter(7, { at: 1 });
  repo.retarget(pr, 'dev', 5);
  assert.equal((await repo.event(7)).state, 'pending');
});

test('runs created after the base change release it', async () => {
  const repo = new Repo();
  const pr = repo.pr(7, 'main');
  repo.guards(7, { at: 1 });
  repo.flutter(7, { at: 1 });
  repo.retarget(pr, 'dev', 5);
  repo.guards(7, { at: 6, number: 2 });
  assert.match((await repo.event(7)).description, /^Analyze must run again for this base; push or reopen the PR \[#7 dev\]$/);
  // A rerun of the old run tests the old merge ref again.
  const old = repo.runs.find(run => run.path.endsWith('flutter_tests.yml'));
  repo.attempt(Object.assign(old, { run_attempt: 2, run_started_at: T(8) }), [['Analyze', 'success']]);
  assert.equal((await repo.event(7)).state, 'pending');
  repo.flutter(7, { at: 7, number: 2 });
  assert.equal((await repo.event(7)).state, 'success');
});

for (const event of ['automatic_base_change_succeeded', 'base_ref_force_pushed']) {
  test(`${event} is a base change too`, async () => {
    const repo = new Repo();
    const pr = repo.pr(7, 'dev');
    repo.guards(7);
    repo.flutter(7);
    assert.equal((await repo.event(7)).state, 'success');
    repo.retarget(pr, 'dev', 5, event);
    assert.equal((await repo.event(7)).state, 'pending');
  });
}

test('while two PRs of one branch are open, only a run that names its PR counts', async () => {
  const repo = new Repo();
  repo.pr(8, 'main', { created: 0 });
  repo.pr(7, 'dev', { created: 0 });
  repo.flutter(8);
  repo.guards(8);
  repo.flutter(7, { number: 2 });
  repo.guards(7, { number: 2 });
  const status = await repo.event(7);
  assert.equal(status.state, 'pending');
  assert.match(status.description, /^#\d: .*may have run for #\d, from the same branch; close one of the PRs/);
});

test('which runs of a shared head belong to a PR', () => {
  const repo = new Repo();
  const pr = repo.pr(7, 'dev', { created: 3 });
  const count = run => attributeRuns({ pr, runs: [run] }).runs.length;
  const analyze = [GATE, ['Analyze', 'success']];
  const guard = [['Golden image changes', 'success']];
  assert.equal(count(repo.run('flutter_tests.yml', analyze, { from: 7, at: 4 })), 1);
  assert.equal(count(repo.run('flutter_tests.yml', analyze, { from: 8, at: 4 })), 0, 'it tested the merge ref of #8');
  assert.equal(count(repo.run('goldens_guard.yml', guard, { at: 4 })), 1);
  assert.equal(count(repo.run('goldens_guard.yml', guard, { at: 2 })), 0, 'it is older than the PR');
  assert.equal(count({ ...repo.run('goldens_guard.yml', guard, { at: 4 }), created_at: undefined }), 0, 'its time is not known');
  assert.equal(count({ ...repo.run('goldens_guard.yml', guard, { at: 4 }), event: 'push' }), 0);
  pr.head.repo = null;
  assert.equal(count(repo.run('goldens_guard.yml', guard, { at: 4 })), 0, 'the fork was deleted');
  assert.equal(count(repo.run('flutter_tests.yml', analyze, { from: 7, at: 4 })), 1);
});

test('a PR of the same branch that was closed before the runs were created is no rival', async () => {
  const repo = new Repo();
  repo.pr(6, 'main', { created: 0, closed: 2 });
  repo.pr(7, 'dev', { created: 3 });
  repo.guards(7, { at: 3 });
  repo.flutter(7, { at: 3 });
  assert.equal((await repo.event(7)).state, 'success');
});

test('runs of another branch or fork with the same commit do not count', async () => {
  for (const other of [{ branch: 'copy' }, { repoId: 6 }]) {
    const repo = new Repo();
    repo.pr(7, 'dev');
    repo.flutter(7);
    repo.guards(undefined, other);
    assert.match((await repo.event(7)).description, /Goldens Guard has not run on this commit/);
  }
});

test('a failed run that may belong to the PR is not ignored', async () => {
  const repo = new Repo();
  repo.pr(8, 'main', { created: 0, closed: 4 });
  repo.pr(7, 'dev', { created: 0 });
  repo.run('signing_dart_tests.yml', [['update verification tests (ubuntu-latest)', 'failure']], { at: 2 });
  repo.guards(7, { at: 5, number: 2 });
  repo.flutter(7, { at: 5, number: 2 });
  const status = await repo.event(7);
  assert.equal(status.state, 'pending');
  assert.match(status.description, /signing_dart_tests\.yml failed, but may have run for #8/);
});

test('two PRs with one head share its status: the strictest result, naming both', async () => {
  const repo = new Repo();
  repo.files = [{ filename: 'docs/user_guide.md' }];
  repo.pr(7, 'dev', { branch: 'a' });
  repo.pr(8, 'dev', { branch: 'b' });
  repo.guards(7, { branch: 'a' });
  assert.match((await repo.event(7)).description, /^#8: Goldens Guard has not run on this commit.*\[#7 dev\]\[#8 dev\]$/);
  repo.guards(8, { branch: 'b' });
  const status = await repo.event(8);
  assert.equal(status.state, 'success');
  assert.match(status.description, /\[#7 dev\]\[#8 dev\]$/);
});

// --- 2. required jobs that were cancelled -------------------------------------------------------

test('control: installer/otzaria.iss passes when every leg of its workflows passed', async () => {
  const repo = new Repo();
  repo.files = INSTALLER;
  repo.pr(7, 'dev', { labels: ['run-ci'] });
  repo.installer(7);
  const status = await repo.event(7);
  assert.equal(status.state, 'success', status.description);
});

test('three passing legs of Signing Install Windows do not make up for a cancelled arm64 leg', async () => {
  const repo = new Repo();
  repo.files = INSTALLER;
  repo.pr(7, 'dev', { labels: ['run-ci'] });
  repo.installer(7, { arm: 'cancelled' });
  assert.equal((await repo.event(7)).state, 'pending');
});

for (const arm of ['skipped', 'missing']) {
  test(`a ${arm} arm64 leg is not a pass either`, async () => {
    const repo = new Repo();
    repo.files = INSTALLER;
    repo.pr(7, 'dev', { labels: ['run-ci'] });
    repo.installer(7, { arm });
    if (arm === 'missing') repo.checks = repo.checks.filter(check => check.name !== 'install and uninstall (windows-11-arm, arm64)');
    assert.match((await repo.event(7)).description, /install and uninstall \(windows-11-arm, arm64\) did not run/);
  });
}

test('a cancelled lockfile job is not made up for by the metadata job next to it', async () => {
  const repo = new Repo();
  repo.pr(7, 'dev');
  repo.guards(7);
  repo.flutter(7);
  repo.checks.find(check => check.name === 'pubspec.lock changes').conclusion = 'cancelled';
  assert.equal((await repo.event(7)).state, 'pending');
});

for (const conclusion of ['cancelled', 'skipped', 'neutral']) {
  test(`a ${conclusion} rerun of a required job takes back its earlier success`, async () => {
    const repo = new Repo();
    repo.pr(7, 'dev');
    repo.guards(7);
    const flutter = repo.flutter(7);
    assert.equal((await repo.event(7)).state, 'success');
    repo.attempt(flutter, [['Analyze', conclusion]]);
    assert.equal((await repo.event(7)).state, 'pending');
  });
}

test('a running retry revokes the previously posted success until it finishes', async () => {
  const repo = new Repo();
  repo.pr(7, 'dev');
  repo.guards(7);
  const flutter = repo.flutter(7);
  assert.equal((await repo.event(7)).state, 'success');

  flutter.status = 'in_progress';
  flutter.conclusion = null;
  flutter.run_attempt += 1;
  const workflowRun = workflowText('ci_required.yml').split(/^  workflow_run:\s*$/m)[1];
  const types = workflowRun.match(/^    types: \[([^\]]+)\]/m)[1].split(', ');
  if (types.includes('in_progress')) await repo.event(7);
  assert.equal(repo.status().state, 'pending');

  flutter.status = 'completed';
  flutter.conclusion = 'success';
  repo.attempt(flutter, [['Analyze', 'success']]);
  if (types.includes('completed')) await repo.event(7);
  assert.equal(repo.status().state, 'success');
});

// --- 3. two writers of one status ---------------------------------------------------------------

test('a label that is added while the state is being read is not lost', async () => {
  const repo = new Repo();
  const pr = repo.pr(7, 'dev');
  repo.guards(7);
  repo.flutter(7);
  let added = false;
  // The label arrives after the PR was read and before the status is posted.
  repo.hooks.checks = () => { if (!added) { added = true; pr.labels = [{ name: 'run-ci' }]; } };
  assert.equal((await repo.event(7)).state, 'pending');
  assert.equal(repo.statuses.some(status => status.state === 'success'), false, 'the stale success was never posted');
});

test('a PR that changes on every read ends pending', async () => {
  const repo = new Repo();
  const pr = repo.pr(7, 'dev');
  repo.guards(7);
  repo.flutter(7);
  let n = 0;
  repo.hooks.checks = () => { pr.labels = [{ name: `label-${n++}` }]; };
  assert.deepEqual([(await repo.event(7)).state, n, repo.statuses.length], ['pending', 3, 1]);
});

test('the old success does not outlive a state that cannot be read', async () => {
  const repo = new Repo();
  repo.pr(7, 'dev');
  repo.guards(7);
  repo.flutter(7);
  assert.equal((await repo.event(7)).state, 'success');
  for (const read of ['pulls', 'events', 'runs', 'checks']) {
    repo.statuses = repo.statuses.slice(0, 1);
    repo.hooks = { [read]: () => { throw Object.assign(new Error('Server Error'), { status: 502 }); } };
    await assert.rejects(repo.event(7), /Server Error/, read);
    assert.equal(repo.status().state, 'pending', read);
  }
});

test('every writer of the status of one commit is in one concurrency group', () => {
  const group = workflowText('ci_required.yml').match(/^\s+group: (.*)$/m)[1];
  assert.equal(group, 'ci-required-${{ matrix.sha }}');
});

// --- 4. a changed-file list that could not be read ----------------------------------------------

test('an HTTP 502 on the changed files never releases a PR', async () => {
  const repo = new Repo();
  repo.files = INSTALLER;
  repo.pr(7, 'dev', { labels: ['run-ci'] });
  repo.installer(7, { skip: ['signing_install_windows.yml'] });
  assert.equal((await repo.event(7)).state, 'pending', 'Signing Install Windows is missing');
  repo.listFilesError = Object.assign(new Error('Server Error'), { status: 502 });
  assert.equal((await repo.event(7)).state, 'pending');
});

test('a file list that GitHub cut short never releases a PR', async () => {
  const repo = new Repo();
  repo.pr(7, 'dev');
  repo.guards(7);
  repo.flutter(7, {}, 'success');
  repo.changedFiles = 3001;
  const status = await repo.event(7);
  assert.equal(status.state, 'pending');
  assert.match(status.description, /changed files could not be read in full/);
});
