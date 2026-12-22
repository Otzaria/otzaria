'use strict';

// What counts as proof for "CI required". Each group replays one way in which the status could be
// green although nothing showed that the required checks passed: required jobs that were cancelled,
// and a changed-file list that could not be read. The real workflows of this checkout and the production report()
// are used; only the GitHub API is a fake.

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const report = require('./ci-required.cjs');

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

// --- 1. required jobs that were cancelled -------------------------------------------------------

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

// --- 2. a changed-file list that could not be read ----------------------------------------------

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
