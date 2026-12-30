'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { mkdtempSync, readdirSync, readFileSync, writeFileSync, mkdirSync, rmSync, existsSync } = require('node:fs');
const { tmpdir } = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const workflows = path.join(__dirname, '../workflows');
function scripts(file) {
  const lines = readFileSync(path.join(workflows, file), 'utf8').split('\n');
  return lines.flatMap((line, index) => {
    const match = line.match(/^( +)run: \|$/);
    if (!match) return [];
    const indent = match[1].length + 2;
    const body = [];
    for (const next of lines.slice(index + 1)) {
      if (next.trim() && next.search(/\S/) < indent) break;
      body.push(next.slice(indent));
    }
    return [body.join('\n')];
  });
}
const mergeScript = scripts('automerge.yml')[0];
const revertScript = scripts('dev_health.yml')[0];
const gateScript = scripts('ci_gate.yml')[0];
const flutterRetryScript = scripts('flutter_tests.yml')
  .find(script => script.includes('first_exit=$?')).replace(/\$\{\{[^}]+\}\}/g, '1');

function check(name, suite, conclusion = 'success', id = suite * 10) {
  return { id, name, check_suite: { id: suite }, app: { slug: 'github-actions' },
    status: conclusion === null ? 'queued' : 'completed', conclusion,
    started_at: new Date(Date.parse('2026-11-16T10:00:00Z') + id * 1000).toISOString() };
}
function workflow(id, suite, conclusion = 'success', number = 1) {
  return { id: suite, workflow_id: id, check_suite_id: suite, event: 'pull_request',
    run_number: number, status: conclusion === null ? 'queued' : 'completed', conclusion };
}
function fixture(t, overrides = {}) {
  const dir = mkdtempSync(path.join(tmpdir(), 'otzaria-ci-safety-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const bin = path.join(dir, 'bin'); mkdirSync(bin);
  const data = {
    pr: { state: 'open', draft: false, labels: [{ name: 'automerge' }, { name: 'run-ci' }],
      head: { sha: 'pr-head' }, base: { ref: 'dev' } },
    devHead: 'dev-head', devHeads: [], behind: 0, devAncestry: 'ahead',
    devRuns: [{ head_sha: 'dev-head', status: 'completed', conclusion: 'success' }],
    workflowRuns: [workflow(1, 10)], checks: [check('CI result', 10)],
    status: { total_count: 1, state: 'success', statuses: [{ context: 'CI required', state: 'success', description: 'passed [#17 dev][#18 dev][#19 dev]' }] },
    originalPr: { merge_commit_sha: 'squash', commits: 3 }, ...overrides,
  };
  const fixturePath = path.join(dir, 'fixture.json');
  writeFileSync(fixturePath, JSON.stringify(data));
  writeFileSync(path.join(bin, 'gh'), `#!/usr/bin/env node
const fs = require('node:fs');
const { spawnSync } = require('node:child_process');
const args = process.argv.slice(2);
const file = process.env.CI_SAFETY_FIXTURE;
const data = JSON.parse(fs.readFileSync(file, 'utf8'));
fs.appendFileSync(process.env.CI_SAFETY_CALLS, JSON.stringify(args) + '\\n');
let value;
if (args[0] === 'api') {
  const route = args.find(arg => arg.startsWith('repos/') || arg.startsWith('users/'));
  if (route.startsWith('users/')) value = { id: 1 };
  else if (route.endsWith('/pulls/42')) value = data.originalPr;
  else if (/\\/pulls\\/\\d+$/.test(route)) value = data.prs?.[route.split('/').pop()] ?? data.pr;
  else if (route.endsWith('/events')) value = [{ event: 'labeled', label: { name: 'automerge' }, actor: { login: 'maintainer' } }];
  else if (route.includes('/permission')) value = { permission: 'write' };
  else if (route.includes('/git/ref/heads/')) {
    value = { object: { sha: data.devHeads.shift() ?? data.devHead } };
    fs.writeFileSync(file, JSON.stringify(data));
  } else if (route.includes('/actions/workflows/flutter_tests.yml/runs?')) {
    const query = new URLSearchParams(route.split('?')[1]);
    let runs = data.devRuns;
    if (query.has('head_sha')) runs = runs.filter(run => run.head_sha === query.get('head_sha'));
    if (query.has('status')) runs = runs.filter(run => run.status === query.get('status'));
    value = { workflow_runs: runs };
  } else if (route.includes('/attempts/') && route.endsWith('/jobs')) {
    value = { jobs: data.attemptJobs[route.split('/').at(-2)] };
  } else if (route.includes('/actions/runs?')) {
    const sha = new URLSearchParams(route.split('?')[1]).get('head_sha');
    value = { workflow_runs: data.workflowRunsByHead?.[sha] ?? data.workflowRuns };
  }
  else if (route.includes('/check-runs?')) {
    value = { check_runs: data.checks };
    if (data.statusAfterChecks) {
      data.status = data.statusAfterChecks;
      fs.writeFileSync(file, JSON.stringify(data));
    }
  }
  else if (route.endsWith('/status')) value = data.statusByHead?.[route.split('/').at(-2)] ?? data.status;
  else if (route.endsWith('/comments')) value = data.comments ?? [];
  else if (route.includes('/compare/')) {
    const [from, to] = route.split('/compare/')[1].split('...');
    const files = names => names?.map(name => typeof name === 'string' ? { filename: name } : name);
    value = to === data.devHead ? { status: data.devAncestry, files: files(data.devFiles) }
      : { behind_by: data.behindByHead?.[to] ?? data.behind, files: files(data.filesByHead?.[to]) };
  }
  else throw new Error('Unexpected API route: ' + route);
} else if (args[0] === 'pr' && args[1] === 'merge') {
  if (data.rejectMerge) process.exit(1);
  value = 'merged';
}
else if (args[0] === 'pr' && args[1] === 'comment') value = 'commented';
else if (args[0] === 'pr' && args[1] === 'list') value = data.queue ?? [{ number: 17, isDraft: false }];
else throw new Error('Unexpected gh command: ' + args.join(' '));
const queryIndex = args.indexOf('--jq');
if (queryIndex >= 0) {
  const result = spawnSync('jq', ['-r', args[queryIndex + 1]], { input: JSON.stringify(value), encoding: 'utf8' });
  process.stdout.write(result.stdout); process.stderr.write(result.stderr); process.exit(result.status);
}
console.log(JSON.stringify(value));
`, { mode: 0o755 });
  const callsFile = path.join(dir, 'calls.jsonl');
  const env = { ...process.env, PATH: bin + path.delimiter + process.env.PATH,
    CI_SAFETY_FIXTURE: fixturePath, CI_SAFETY_CALLS: callsFile,
    GITHUB_REPOSITORY: 'Otzaria/otzaria', RUNNER_TEMP: dir, GH_TOKEN: 'test-only' };
  return { dir, data, env,
    execute(script = mergeScript, extraEnv = {}) {
      const result = spawnSync('bash', ['-c', script], { env: { ...env, ...extraEnv }, encoding: 'utf8' });
      assert.equal(result.status, 0, result.stdout + result.stderr);
      return result.stdout;
    },
    calls: () => existsSync(callsFile) ? readFileSync(callsFile, 'utf8').trim().split('\n').map(JSON.parse) : [],
    merged() { return this.calls().some(args => args[0] === 'pr' && args[1] === 'merge'); },
    mergedPrs() { return this.calls().filter(args => args[0] === 'pr' && args[1] === 'merge').map(args => args[2]); },
  };
}

test('merges when the latest completed dev CI and all PR checks pass', t => {
  const s = fixture(t); s.execute(); assert.equal(s.merged(), true);
});

// GitHub requires CI required on the merged head, and the rebased head has not run CI yet.
test('a branch behind the base is rebased and merged only after CI passes on the rebased head', t => {
  const s = fixture(t, { behind: 2, pr: { state: 'open', draft: false, labels: [{ name: 'automerge' }, { name: 'run-ci' }],
    head: { sha: 'pr-head', ref: 'feature', repo: { full_name: 'Otzaria/otzaria' } }, base: { ref: 'dev' } } });
  const output = s.execute(`git() {
  echo "$*" >> "$RUNNER_TEMP/git.log"
  case "$1" in
    clone) mkdir -p "\${@: -1}" ;;
    rebase) touch "$RUNNER_TEMP/rebased" ;;
    rev-parse) [ -f "$RUNNER_TEMP/rebased" ] && echo rebased-head || echo pr-head ;;
  esac
}
${mergeScript}`, { BOT_SLUG: 'otzaria-bot' });
  const log = readFileSync(path.join(s.dir, 'git.log'), 'utf8');
  assert.match(log, /clone -q --no-tags --single-branch --branch feature/);
  assert.doesNotMatch(log, /--filter/);
  assert.match(log, /rebase -q FETCH_HEAD/);
  assert.match(log, /push -q --force-with-lease=feature:pr-head origin HEAD:feature/);
  assert.match(output, /Rebased and pushed rebased-head; merging after CI passes on it/);
  assert.equal(s.merged(), false);
});

for (const [name, status] of [
  ['missing', { total_count: 0, state: 'pending', statuses: [] }],
  ['pending', { total_count: 1, state: 'pending', statuses: [{ context: 'CI required', state: 'pending' }] }],
  ['failed', { total_count: 1, state: 'failure', statuses: [{ context: 'CI required', state: 'failure', description: 'Failed: Analyze [#17 dev]' }] }],
  // The status belongs to the commit, so a success may be left from another base or another PR.
  ['other-base', { total_count: 1, state: 'success', statuses: [{ context: 'CI required', state: 'success', description: 'passed [#17 main]' }] }],
  ['other-PR', { total_count: 1, state: 'success', statuses: [{ context: 'CI required', state: 'success', description: 'passed [#170 dev]' }] }],
]) {
  test(`a ${name} CI required status blocks the merge even when CI result passed`, t => {
    const s = fixture(t, { status });
    assert.match(s.execute(), /Waiting for a successful CI required status on pr-head/);
    assert.equal(s.merged(), false);
  });
}

for (const [name, state, requiredState, description] of [
  ['pending', 'pending', 'pending', 'retry started [#17 dev]'],
  ['failed', 'failure', 'failure', 'failed [#17 dev]'],
  ['other-base', 'success', 'success', 'passed [#17 main]'],
  ['other-PR', 'success', 'success', 'passed [#18 dev]'],
  ['another failed status', 'failure', 'success', 'passed [#17 dev]'],
]) {
  test(`CI required is checked again after PR checks: ${name} blocks the merge`, t => {
    const statuses = [{ context: 'CI required', state: requiredState, description }];
    if (state !== requiredState) statuses.push({ context: 'another check', state });
    const statusAfterChecks = { total_count: statuses.length, state, statuses };
    const s = fixture(t, { statusAfterChecks });
    s.execute();
    assert.equal(s.merged(), false);
  });
}

test('a cancelled run of CI required itself does not hold the merge; its status decides', t => {
  const s = fixture(t, { workflowRuns: [workflow(1, 10), { ...workflow(2, 20, 'cancelled'), event: 'pull_request_target',
    name: 'CI required', path: '.github/workflows/ci_required.yml' }], checks: [check('CI result', 10), check('Report CI required status', 20, 'cancelled')] });
  s.execute();
  assert.equal(s.merged(), true);
});

test('the request that every label sends to CI required does not hold the merge', t => {
  const s = fixture(t, { workflowRuns: [workflow(1, 10), { ...workflow(2, 20, null), event: 'pull_request_target',
    name: 'CI required request', path: '.github/workflows/ci_required_request.yml' }], checks: [check('CI result', 10), check('Request CI required status', 20, null)] });
  s.execute();
  assert.equal(s.merged(), true);
});

test('a PR that still waits for CI required costs two requests', t => {
  const s = fixture(t, { status: { total_count: 1, state: 'pending', statuses: [{ context: 'CI required', state: 'pending' }] } });
  s.execute();
  assert.deepEqual(s.calls().filter(args => args[0] === 'api').map(args => args[1]),
    ['repos/Otzaria/otzaria/pulls/17', 'repos/Otzaria/otzaria/commits/pr-head/status']);
});

for (const [name, overrides] of [
  ['CI required waits', { status: { total_count: 0, state: 'pending', statuses: [] } }],
  ['CI result was skipped', { checks: [check('CI result', 10, 'skipped')] }],
]) {
  test(`a PR without run-ci is asked for it once per head when ${name}`, t => {
    const pr = { state: 'open', draft: false, labels: [{ name: 'automerge' }], head: { sha: 'pr-head' }, base: { ref: 'dev' } };
    const comments = extra => {
      const s = fixture(t, { pr, ...overrides, ...extra });
      s.execute();
      assert.equal(s.merged(), false);
      return s.calls().filter(args => args[0] === 'pr' && args[1] === 'comment').length;
    };
    assert.equal(comments({}), 1);
    assert.equal(comments({ comments: [{ body: 'x <!-- automerge-run-ci:pr-head --> y' }] }), 0);
    assert.equal(comments({ comments: [{ body: 'x <!-- automerge-run-ci:old-head --> y' }] }), 1);
  });
}

for (const conflict of [true, false]) {
  test(`a rebase failure ${conflict ? 'with' : 'without'} conflicts is reported accurately`, t => {
    const s = fixture(t, { behind: 2, pr: { state: 'open', draft: false, labels: [{ name: 'automerge' }],
      head: { sha: 'pr-head', ref: 'feature', repo: { full_name: 'Otzaria/otzaria' } }, base: { ref: 'dev' } } });
    s.execute(`git() {
  case "$1" in
    clone) mkdir -p "\${@: -1}" ;;
    rev-parse) echo pr-head ;;
    fetch|config) return 0 ;;
    rebase) [ "$2" = --abort ] && return ${conflict ? '0' : '1'}; return 1 ;;
    ls-files) [ "$2" = -u ] || return 99; ${conflict ? 'echo unmerged.txt' : ':'} ;;
    *) return 99 ;;
  esac
}
gh() {
  if [ "$1" = api ] && [ "$2" = -X ] && [ "$3" = DELETE ]; then
    touch "$RUNNER_TEMP/label-removed"
    return 0
  fi
  command gh "$@"
}
${mergeScript}`, { BOT_SLUG: 'otzaria-bot', GITHUB_RUN_ID: '123456' });
    const comment = readFileSync(path.join(s.dir, 'comment.md'), 'utf8');
    assert.equal(comment.includes('יש קונפליקט'), conflict);
    assert.equal(comment.includes('actions/runs/123456'), !conflict);
    assert.equal(existsSync(path.join(s.dir, 'label-removed')), true);
    assert.equal(s.merged(), false);
  });
}

// Merging one PR leaves all the others behind again, so CI on more than one rebased head at a time is wasted.
const testing = { total_count: 1, state: 'pending', statuses: [{ context: 'CI required', state: 'pending' }] };
const started = hours => new Date(Date.now() - hours * 3600e3).toISOString().replace(/\.\d+Z$/, 'Z');
function rebaseQueue(t, prs, overrides = {}) {
  const pr = ({ base = 'dev', labels = ['automerge', 'run-ci'] }, number) => ({ state: 'open', draft: false,
    labels: labels.map(name => ({ name })), base: { ref: base },
    head: { sha: `head-${number}`, ref: `feature-${number}`, repo: { full_name: 'Otzaria/otzaria' } } });
  const s = fixture(t, {
    queue: Object.keys(prs).map(number => ({ number: Number(number), isDraft: false })),
    prs: Object.fromEntries(Object.entries(prs).map(([number, value]) => [number, pr(value, number)])),
    behindByHead: Object.fromEntries(Object.entries(prs).map(([number, { behind = 2 }]) => [`head-${number}`, behind])),
    statusByHead: Object.fromEntries(Object.entries(prs).filter(([, { runs }]) => runs).map(([number]) => [`head-${number}`, testing])),
    workflowRunsByHead: Object.fromEntries(Object.entries(prs).filter(([, { runs }]) => runs).map(([number, { runs }]) => [`head-${number}`, runs])),
    status: { total_count: 1, state: 'success', statuses: [{ context: 'CI required', state: 'success',
      description: 'passed ' + Object.entries(prs).map(([number, { base = 'dev' }]) => `[#${number} ${base}]`).join('') }] },
    ...overrides });
  s.rebased = conflicts => {
    s.output = s.execute(`git() {
  case "$1" in
    clone) mkdir -p "\${@: -1}" ;;
    rebase) case " ${conflicts ?? ''} " in *" $PR "*) return 1 ;; esac ;;
    ls-files) echo unmerged.txt ;;
    rev-parse) echo "head-$PR" ;;
    push) echo "$PR" >> "$RUNNER_TEMP/pushed" ;;
  esac
}
gh() {
  if [ "$1" = api ] && [ "$2" = -X ] && [ "$3" = DELETE ]; then return 0; fi
  command gh "$@"
}
${mergeScript}`, { BOT_SLUG: 'otzaria-bot', GITHUB_RUN_ID: '123456' });
    const pushed = path.join(s.dir, 'pushed');
    return existsSync(pushed) ? readFileSync(pushed, 'utf8').trim().split('\n').map(Number) : [];
  };
  return s;
}
const running = { ...workflow(1, 10, null), run_started_at: started(1) };
const passed = { ...workflow(2, 20), run_started_at: started(1) };

test('of several PRs that are ready and behind, only the first is rebased', t => {
  const s = rebaseQueue(t, { 17: {}, 18: {}, 19: {} });
  assert.deepEqual(s.rebased(), [17]);
  assert.equal(s.calls().some(args => args[0] === 'pr' && args[1] === 'comment'), false);
});

test('nothing is rebased while CI runs on a PR that contains the current base', t => {
  const s = rebaseQueue(t, { 17: {}, 18: {}, 19: { behind: 0, runs: [running, passed] } });
  assert.deepEqual(s.rebased(), []);
  assert.match(s.output, /#19 contains the current dev and is being tested/);
});

test('a PR whose runs passed and only waits for the CI required status still counts as being tested', t => {
  assert.deepEqual(rebaseQueue(t, { 17: {}, 18: { behind: 0, runs: [passed] } }).rebased(), []);
});

for (const [name, other] of [
  ['is itself behind', { behind: 1, runs: [running] }],
  ['failed', { behind: 0, runs: [running, workflow(2, 20, 'failure')] }],
  ['has no runs', { behind: 0, runs: [] }],
  ['has been stuck for hours', { behind: 0, runs: [{ ...running, run_started_at: started(7) }] }],
  ['has no run-ci', { behind: 0, runs: [passed], labels: ['automerge'] }],
  ['targets another base', { behind: 0, runs: [running], base: 'main' }],
]) {
  test(`a tested PR that ${name} does not hold the others`, t => {
    assert.deepEqual(rebaseQueue(t, { 17: {}, 18: other }).rebased(), [17]);
  });
}

test('when the first PR conflicts with the base, the next one is rebased', t => {
  assert.deepEqual(rebaseQueue(t, { 17: {}, 18: {}, 19: {} }).rebased('17'), [18]);
});

test('each base has its own turn', t => {
  assert.deepEqual(rebaseQueue(t, { 17: {}, 18: { base: 'main' }, 19: {} }).rebased(), [17, 18]);
});

test('after a merge the next PR is rebased in the same run', t => {
  const s = rebaseQueue(t, { 17: {}, 18: { behind: 0 }, 19: {} });
  assert.deepEqual(s.rebased(), [17]);
  assert.deepEqual(s.mergedPrs(), ['18']);
});

// dev moves on with every merge, so a PR that shares nothing with it does not wait for a rebase and another CI run.
test('PRs behind dev that share no changed file with it merge as they are; only the others are rebased', t => {
  const s = rebaseQueue(t, { 17: {}, 18: {}, 19: {} }, { devFiles: ['lib/a.dart', 'lib/shared.dart'],
    filesByHead: { 'head-17': ['lib/b.dart'], 'head-18': ['lib/c.dart', 'lib/shared.dart'], 'head-19': ['lib/d.dart'] } });
  assert.deepEqual(s.rebased(), [18]);
  assert.deepEqual(s.mergedPrs(), ['17', '19']);
  assert.match(s.output, /Needs a rebase because of: lib\/shared\.dart/);
});

const many = Array.from({ length: 300 }, (_, i) => `lib/file_${i}.dart`);
for (const [name, devFiles, prFiles, base] of [
  ['dev renamed a file the PR changes', [{ filename: 'lib/new.dart', previous_filename: 'lib/old.dart' }], ['lib/old.dart']],
  ['the PR renamed a file dev changed', ['lib/old.dart'], [{ filename: 'lib/new.dart', previous_filename: 'lib/old.dart' }]],
  ['dev changed the dependencies', ['pubspec.lock'], ['lib/b.dart']],
  ['the PR changes a package manifest', ['lib/a.dart'], ['packages/x/pubspec.yaml']],
  ['dev changed the CI', ['.github/workflows/flutter_tests.yml'], ['lib/b.dart']],
  ['dev changed the lint rules', ['tool/ui_lint/config.yaml'], ['lib/b.dart']],
  ['the list of dev files may be cut', many, ['lib/b.dart']],
  ['the list of PR files may be cut', ['lib/a.dart'], many],
  ['the list of files is missing', undefined, ['lib/b.dart']],
  ['the base is not dev', ['lib/a.dart'], ['lib/b.dart'], 'main'],
]) {
  test(`a PR that is behind is rebased, not merged, when ${name}`, t => {
    const s = rebaseQueue(t, { 17: { base } }, { devFiles, filesByHead: { 'head-17': prFiles } });
    assert.deepEqual(s.rebased(), [17]);
    assert.deepEqual(s.mergedPrs(), []);
  });
}

test('a file whose name only contains the name of a changed file is not shared', t => {
  const s = rebaseQueue(t, { 17: {} }, { devFiles: ['lib/a.dart'], filesByHead: { 'head-17': ['lib/a.dart.md', 'lib/aXdart'] } });
  assert.deepEqual(s.rebased(), []);
  assert.deepEqual(s.mergedPrs(), ['17']);
});

test('when GitHub rejects a merge without a rebase, the PR keeps its label and is rebased', t => {
  const s = rebaseQueue(t, { 17: {} }, { devFiles: ['lib/a.dart'], filesByHead: { 'head-17': ['lib/b.dart'] }, rejectMerge: true });
  assert.deepEqual(s.rebased(), [17]);
  assert.equal(s.calls().some(args => args[0] === 'pr' && args[1] === 'comment'), false);
});

test('a broken dev still takes only a PR that contains it, even with no changed file in common', t => {
  const s = rebaseQueue(t, { 17: {} }, { devFiles: ['lib/a.dart'], filesByHead: { 'head-17': ['lib/b.dart'] },
    devRuns: [{ head_sha: 'dev-head', status: 'completed', conclusion: 'failure' }] });
  assert.deepEqual(s.rebased(), []);
  assert.deepEqual(s.mergedPrs(), []);
});

test('a rejected rebase push logs scoped diagnostics and never merges', t => {
  const s = fixture(t, { behind: 791, pr: { state: 'open', draft: false, labels: [{ name: 'automerge' }, { name: 'run-ci' }],
    head: { sha: 'pr-head', ref: 'feature', repo: { full_name: 'contributor/otzaria' } },
    base: { ref: 'dev' }, maintainer_can_modify: true } });
  const output = s.execute(`git() {
  case "$1" in
    clone) mkdir -p "\${@: -1}" ;;
    rebase) touch "$RUNNER_TEMP/rebased" ;;
    rev-parse)
      if [ "$2" = FETCH_HEAD ]; then echo dev-head
      elif [ -f "$RUNNER_TEMP/rebased" ]; then echo rebased-head
      else echo pr-head; fi ;;
    push)
      echo "$*" > "$RUNNER_TEMP/push-args"
      [ "$GIT_TRACE_CURL_NO_DATA" = 1 ] && [ "$GIT_TRACE_REDACT" = 1 ] || return 99
      printf '%s\\n' '<= Recv header: HTTP/2 200' '<= Recv header: x-github-request-id: ABCD:1234' '=> Send header: Authorization: secret-sentinel' '<= Recv header: Set-Cookie: secret-cookie' > "$GIT_TRACE_CURL"
      return 1 ;;
    rev-list) echo 792 ;;
    diff) printf 'M\\t.github/workflows/automerge.yml\\n' ;;
  esac
}
gh() {
  if [ "$1" = api ] && [ "$2" = -X ] && [ "$3" = DELETE ]; then
    touch "$RUNNER_TEMP/label-removed"
    return 0
  fi
  command gh "$@"
}
timeout() {
  if [ "$2" = gh ] && [ "$3" = api ]; then echo Otzaria/otzaria; else return 1; fi
}
${mergeScript}`, { BOT_SLUG: 'otzaria-bot', GITHUB_RUN_ID: '123456' });
  assert.match(output, /Push failed: exit=1 elapsed=\d+s target=contributor\/otzaria ref=feature/);
  assert.match(output, /GitHub request ID: ABCD:1234/);
  assert.match(output, /HTTP status: HTTP\/2 200/);
  assert.match(output, /Workflow file changes from old head to rebased head:/);
  assert.match(output, /Target repo is not listed in the installation token's accessible repositories/);
  assert.doesNotMatch(output, /secret-sentinel|secret-cookie|Authorization:|Set-Cookie:/);
  assert.equal(existsSync(path.join(s.dir, 'automerge-push.trace')), false);
  assert.equal(readFileSync(path.join(s.dir, 'push-args'), 'utf8').trim(), 'push -q --force-with-lease=feature:pr-head origin HEAD:feature');
  assert.equal(existsSync(path.join(s.dir, 'label-removed')), true);
  assert.match(readFileSync(path.join(s.dir, 'comment.md'), 'utf8'), /actions\/runs\/123456/);
  assert.equal(s.merged(), false);
});

test('the CI gate discards output from a failed labels request', t => {
  const s = fixture(t);
  const output = path.join(s.dir, 'output');
  s.execute(`set -eo pipefail
sleep() { :; }
gh() {
  if [ ! -f "$RUNNER_TEMP/attempted" ]; then
    touch "$RUNNER_TEMP/attempted"
    echo run-ci
    return 1
  fi
  echo unrelated
}
${gateScript}`, { PR: '17', ACTION: 'opened', GITHUB_OUTPUT: output });
  assert.equal(readFileSync(output, 'utf8'), 'run=false\n');
});

const lateFlutterError = [
  { type: 'suite', suite: { id: 1, path: 'test/watcher_test.dart' } },
  { type: 'testStart', test: { id: 2, suiteID: 1, name: 'watcher closes' } },
  { type: 'testDone', testID: 2, result: 'success', hidden: false },
  { type: 'error', testID: 2, error: 'asynchronous watcher failure' },
];
const failedFlutterRun = { type: 'done', success: false };
const unmappedFlutterError = { type: 'error', testID: 3, error: 'unmapped engine failure' };

for (const [description, first, retry, expected, timeoutBudget = ''] of [
  ['retries a late failure in a completed Flutter shard', [...lateFlutterError, failedFlutterRun], null, 0],
  ['keeps a truncated Flutter shard failed', lateFlutterError, null, 1],
  ['keeps a Flutter shard with an unmapped error failed', [...lateFlutterError, unmappedFlutterError, failedFlutterRun], null, 1],
  ['reports both late and unmapped errors on a failed Flutter retry', [...lateFlutterError, failedFlutterRun],
    [...lateFlutterError, unmappedFlutterError, failedFlutterRun], 2],
  ['fails the shard when its first Flutter invocation times out', [], null, 124, '32m'],
  ['fails the shard when the Flutter retry times out', [...lateFlutterError, failedFlutterRun], null, 124, '7m'],
]) {
  test(description, t => {
    const dir = mkdtempSync(path.join(tmpdir(), 'otzaria-flutter-retry-'));
    t.after(() => rmSync(dir, { recursive: true, force: true }));
    mkdirSync(path.join(dir, 'test'));
    writeFileSync(path.join(dir, 'first.json'), first.map(event => JSON.stringify(event)).join('\n'));
    if (retry) writeFileSync(path.join(dir, 'second.json'), retry.map(event => JSON.stringify(event)).join('\n'));
    const result = spawnSync('bash', ['-c', `
dart() { printf '%s\\n' test/watcher_test.dart test/passing_test.dart; }
timeout() {
  if [[ "$2" == "$FLUTTER_TIMEOUT_BUDGET" ]]; then return 124; fi
  shift 2
  "$@"
}
flutter() {
  if [[ " $* " == *" json:test-results.json "* ]]; then
    cp first.json test-results.json
    return 1
  fi
  printf '%s\\n' "$@" > retry-args
  if [[ -f second.json ]]; then
    cp second.json retry-results.json
    return 2
  fi
}
${flutterRetryScript}`], { cwd: dir, encoding: 'utf8', env: { ...process.env,
      GITHUB_STEP_SUMMARY: 'summary', FLUTTER_TIMEOUT_BUDGET: timeoutBudget } });
    assert.equal(result.status, expected, result.stdout + result.stderr);
    const retryArgs = path.join(dir, 'retry-args');
    if (expected === 1 || expected === 124) assert.equal(existsSync(retryArgs), false);
    else assert.equal(readFileSync(retryArgs, 'utf8'), 'test\n--file-reporter\njson:retry-results.json\ntest/watcher_test.dart\n');
    if (retry) {
      const summary = readFileSync(path.join(dir, 'summary'), 'utf8');
      assert.match(summary, /test\/watcher_test\.dart :: watcher closes/);
      assert.match(summary, /unmapped engine failure/);
    }
  });
}

for (const conclusion of ['failure', null]) {
  test(`a same-name check from another workflow cannot hide ${conclusion ?? 'pending'} work`, t => {
    const s = fixture(t, {
      workflowRuns: [workflow(1, 10), workflow(2, 20, conclusion), workflow(3, 30)],
      checks: [check('CI result', 10), check('test', 20, conclusion), check('test', 30)],
    });
    s.execute(); assert.equal(s.merged(), false);
  });
}

test('a newer label-triggered workflow replaces its cancelled predecessor', t => {
  const s = fixture(t, {
    workflowRuns: [workflow(1, 20, 'success', 2), workflow(1, 10, 'cancelled', 1)],
    checks: [check('CI result', 20), check('CI result', 10, 'cancelled')],
  });
  s.execute(); assert.equal(s.merged(), true);
});

test('same-name checks remain distinct even while workflow summaries still report success', t => {
  const s = fixture(t, {
    workflowRuns: [workflow(1, 10), workflow(2, 20), workflow(3, 30)],
    checks: [check('CI result', 10), check('test', 20, 'failure'), check('test', 30)],
  });
  s.execute(); assert.equal(s.merged(), false);
});

test('a successful retry replaces the earlier failed job in the same suite', t => {
  const s = fixture(t, {
    checks: [check('CI result', 10), check('test', 10, 'failure', 101), check('test', 10, 'success', 102)],
  });
  s.execute(); assert.equal(s.merged(), true);
});

test('a new pending run prevents an old successful CI result from allowing a merge', t => {
  const s = fixture(t, {
    workflowRuns: [workflow(1, 20, null, 2), workflow(1, 10, 'success', 1)],
    checks: [check('CI result', 10), check('CI result', 20, null)],
  });
  s.execute(); assert.equal(s.merged(), false);
});

test('checks from an external app still block a merge', t => {
  const external = { ...check('test', 30, 'failure'), app: { slug: 'external-ci' } };
  const s = fixture(t, { checks: [check('CI result', 10), external, check('test', 10, 'success', 400)] });
  s.execute(); assert.equal(s.merged(), false);
});

test('a successful CI result is required even when other checks pass', t => {
  const s = fixture(t, { checks: [check('test', 10)] });
  s.execute(); assert.equal(s.merged(), false);
});

const olderGreen = { head_sha: 'older-dev', status: 'completed', conclusion: 'success' };

for (const status of ['queued', 'in_progress']) {
  test(`first dev CI attempt (${status}) does not block a green PR after a green baseline`, t => {
    const s = fixture(t, { devRuns: [
      { head_sha: 'dev-head', status, conclusion: null, run_attempt: 1 },
      olderGreen,
    ] });
    s.execute(); assert.equal(s.merged(), true);
  });
}

for (const conclusion of ['failure', 'timed_out', 'cancelled']) {
  test(`dev ${conclusion} blocks a stale PR even with an older green run`, t => {
    const s = fixture(t, { behind: 1, devRuns: [
      { head_sha: 'dev-head', status: 'completed', conclusion },
      olderGreen,
    ] });
    s.execute(); assert.equal(s.merged(), false);
  });
}

test('dev recovery asks a stale PR to update its branch once per head', t => {
  const devRuns = [{ head_sha: 'dev-head', status: 'completed', conclusion: 'failure' }, olderGreen];
  const comments = s => s.calls().filter(args => args[0] === 'pr' && args[1] === 'comment');
  const first = fixture(t, { behind: 1, devRuns });
  first.execute();
  assert.equal(comments(first).length, 1);
  const repeat = fixture(t, { behind: 1, devRuns,
    comments: [{ body: 'x <!-- automerge-recovery-behind:pr-head --> y' }] });
  repeat.execute();
  assert.equal(comments(repeat).length, 0);
});

for (const conclusion of ['failure', 'timed_out', 'cancelled']) {
  test(`dev ${conclusion} permits recovery from an up-to-date, fully green PR`, t => {
    const s = fixture(t, { devRuns: [
      { head_sha: 'dev-head', status: 'completed', conclusion },
      olderGreen,
    ] });
    s.execute(); assert.equal(s.merged(), true);
  });
}

const failedDev = [{ head_sha: 'dev-head', status: 'completed', conclusion: 'failure' }, olderGreen];

for (const conclusion of ['skipped', 'failure', null]) {
  test(`dev recovery rejects a PR with CI result ${conclusion ?? 'pending'}`, t => {
    const s = fixture(t, { devRuns: failedDev, checks: [check('CI result', 10, conclusion)] });
    s.execute(); assert.equal(s.merged(), false);
  });
}

test('dev recovery still requires every other check to pass', t => {
  const s = fixture(t, { devRuns: failedDev, checks: [check('CI result', 10), check('Analyze', 10, 'failure')] });
  s.execute(); assert.equal(s.merged(), false);
});

test('dev recovery cannot merge a PR targeting a different base', t => {
  const s = fixture(t, { devRuns: failedDev, pr: {
    state: 'open', draft: false, labels: [{ name: 'automerge' }, { name: 'run-ci' }],
    head: { sha: 'pr-head' }, base: { ref: 'main' },
  } });
  s.execute(); assert.equal(s.merged(), false);
});

test('dev recovery rejects failed CI from unrelated history', t => {
  const s = fixture(t, { devRuns: [
    { head_sha: 'unrelated-dev', status: 'completed', conclusion: 'failure' },
  ], devAncestry: 'diverged' });
  s.execute(); assert.equal(s.merged(), false);
});

test('a dev update during recovery checks prevents a stale-base merge', t => {
  const s = fixture(t, { devRuns: failedDev, devHeads: ['dev-head', 'new-dev'] });
  s.execute(); assert.equal(s.merged(), false);
});

test('a newer retry of dev CI blocks merges until it finishes successfully', t => {
  const s = fixture(t, { devRuns: [
    { head_sha: 'dev-head', status: 'in_progress', conclusion: null, run_attempt: 2 },
    olderGreen,
  ] });
  s.execute(); assert.equal(s.merged(), false);
});

test('a pending first attempt does not hide a newer known dev failure for a stale PR', t => {
  const s = fixture(t, { behind: 1, devRuns: [
    { head_sha: 'dev-head', status: 'queued', conclusion: null, run_attempt: 1 },
    { head_sha: 'failed-dev', status: 'completed', conclusion: 'failure' },
    olderGreen,
  ] });
  s.execute(); assert.equal(s.merged(), false);
});

test('a dev push whose CI has not appeared yet can use an ancestor green baseline', t => {
  const s = fixture(t, { devRuns: [olderGreen] });
  s.execute(); assert.equal(s.merged(), true);
});

test('a green baseline from unrelated history cannot allow a merge', t => {
  const s = fixture(t, { devRuns: [olderGreen], devAncestry: 'diverged' });
  s.execute(); assert.equal(s.merged(), false);
});

test('dev with no completed CI waits', t => {
  const s = fixture(t, { devRuns: [
    { head_sha: 'dev-head', status: 'in_progress', conclusion: null, run_attempt: 1 },
  ] });
  s.execute(); assert.equal(s.merged(), false);
});

test('dev with no CI runs waits', t => {
  const s = fixture(t, { devRuns: [] });
  s.execute(); assert.equal(s.merged(), false);
});

test('an older retry does not block a newer successful dev CI', t => {
  const s = fixture(t, { devRuns: [
    { head_sha: 'dev-head', status: 'completed', conclusion: 'success' },
    { head_sha: 'older-dev', status: 'in_progress', conclusion: null, run_attempt: 2 },
  ] });
  s.execute(); assert.equal(s.merged(), true);
});

test('a dev update during the PR checks prevents a stale-base merge', t => {
  const s = fixture(t, { devHeads: ['dev-head', 'new-dev'] });
  s.execute(); assert.equal(s.merged(), false);
});

const queued = (...numbers) => numbers.map(number => ({ number, isDraft: false }));

test('every run merges all the ready labelled PRs, without the drafts', t => {
  const s = fixture(t, { queue: [...queued(18, 17, 19), { number: 16, isDraft: true }] });
  s.execute();
  assert.deepEqual(s.mergedPrs(), ['17', '18', '19']);
});

test('each PR is checked with its own label and labeler', t => {
  const unlabelled = { state: 'open', draft: false, labels: [{ name: 'run-ci' }], head: { sha: 'pr-head' }, base: { ref: 'dev' } };
  const s = fixture(t, { queue: queued(17, 18, 19), prs: { 18: unlabelled } });
  s.execute();
  assert.deepEqual(s.mergedPrs(), ['17', '19']);
  assert.ok(s.calls().some(args => args[0] === 'api' && args.includes('repos/Otzaria/otzaria/issues/19/events')));
});

test('a PR that is not ready does not hold the PRs after it', t => {
  const s = fixture(t, { queue: queued(17, 18),
    status: { total_count: 1, state: 'success', statuses: [{ context: 'CI required', state: 'success', description: 'passed [#18 dev]' }] } });
  s.execute();
  assert.deepEqual(s.mergedPrs(), ['18']);
});

test('a failing queued PR fails the run without stopping the PRs after it', t => {
  const s = fixture(t, { queue: queued(17, 18, 19) });
  const result = spawnSync('bash', ['-c', `gh() {
  if [ "$1" = api ] && [ "$2" = repos/Otzaria/otzaria/pulls/18 ]; then return 7; fi
  command gh "$@"
}
${mergeScript}`], { env: s.env, encoding: 'utf8' });
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout, /Automerge #18 failed \(exit 7\)/);
  assert.deepEqual(s.mergedPrs(), ['17', '19']);
});

function jobConcurrency(file, job) {
  const yaml = readFileSync(path.join(workflows, file), 'utf8');
  const body = yaml.split(/^  (?=[\w-]+:$)/m).find(part => part.startsWith(`${job}:\n`));
  assert.ok(body, `${file} has job ${job}`);
  return body.match(/^    concurrency:\n((?:^      .*\n)+)/m)?.[1];
}

// A group with queue: max holds 100 jobs, and with a job per PR per event it filled up: every new job failed at once.
test('one job merges at a time, and one more waits: a newer run replaces it, because each checks every PR', () => {
  const concurrency = jobConcurrency('automerge.yml', 'merge');
  assert.ok(concurrency);
  assert.match(concurrency, /group: automerge-\$\{\{ github\.repository \}\}/);
  assert.doesNotMatch(concurrency, /queue:/);
  assert.match(concurrency, /cancel-in-progress: false/);
  const yaml = readFileSync(path.join(workflows, 'automerge.yml'), 'utf8');
  assert.doesNotMatch(yaml, /^    strategy:/m);
  // Nothing in the script depends on the event that started it.
  assert.doesNotMatch(mergeScript, /GITHUB_EVENT/);
  assert.doesNotMatch(yaml.slice(yaml.indexOf('    steps:')), /github\.event/);
});

test('label-sensitive guards keep runs queued for the same PR', () => {
  for (const guard of ['lockfile_guard.yml', 'goldens_guard.yml', 'ui_baseline_guard.yml']) {
    const yaml = readFileSync(path.join(workflows, guard), 'utf8');
    const concurrency = yaml.match(/^concurrency:\n((?:^  .+\n)+)/m)?.[1];
    assert.ok(concurrency, guard);
    assert.match(concurrency, /github\.event\.pull_request\.number/);
    assert.match(concurrency, /cancel-in-progress: false/);
    assert.match(concurrency, /queue: max/);
  }
});

test('flaky records are separate comments and are not serialized behind busy runners', () => {
  assert.equal(jobConcurrency('ci_failure.yml', 'flaky'), undefined);
});

function failedJob(name, step = 'failure', conclusion = 'failure') {
  return { name, conclusion, steps: [{ name: 'Run tests', conclusion: step }] };
}

for (const [name, first, second, shouldRevert] of [
  ['same test fails twice', [failedJob('Test shard 3/5')], [failedJob('Test shard 3/5')], true],
  ['different tests fail', [failedJob('Test shard 3/5')], [failedJob('Responsive (UI)')], false],
  ['runner shutdown after a flaky test', [failedJob('Test shard 3/5'), failedJob('Responsive (UI)', null, 'cancelled')],
    [failedJob('Responsive (UI)', 'cancelled')], false],
  ['runner shutdown twice', [failedJob('Responsive (UI)', 'cancelled')],
    [failedJob('Responsive (UI)', 'cancelled')], false],
  ['only CI summary fails', [failedJob('CI result')], [failedJob('CI result')], false],
  ['timeout without a failed step', [failedJob('Responsive (UI)', null, 'timed_out')],
    [failedJob('Responsive (UI)', null, 'timed_out')], false],
  ['test fails alongside runner shutdown', [failedJob('Responsive (UI)', 'cancelled'), failedJob('Test shard 3/5')],
    [failedJob('Responsive (UI)', 'cancelled'), failedJob('Test shard 3/5')], true],
]) {
  test(`dev health: ${name}`, t => {
    const s = fixture(t, { attemptJobs: { 1: first, 2: second } });
    const guard = revertScript.slice(0, revertScript.indexOf("q='[.workflow_runs[]"));
    s.execute(`${guard}\ntouch "$RUNNER_TEMP/repeated-failure"`, { RUN_ID: '123', ATTEMPT: '2', SHA: 'abc1234' });
    assert.equal(existsSync(path.join(s.dir, 'repeated-failure')), shouldRevert);
  });
}

test('dev health compares the current attempt with every earlier attempt', t => {
  const s = fixture(t, { attemptJobs: {
    1: [failedJob('Test shard 3/5')],
    2: [failedJob('Responsive (UI)')],
    3: [failedJob('Test shard 3/5')],
  } });
  const guard = revertScript.slice(0, revertScript.indexOf("q='[.workflow_runs[]"));
  s.execute(`${guard}\ntouch "$RUNNER_TEMP/repeated-failure"`, { RUN_ID: '123', ATTEMPT: '3', SHA: 'abc1234' });
  assert.equal(existsSync(path.join(s.dir, 'repeated-failure')), true);
});

function git(cwd, ...args) {
  const result = spawnSync('git', args, { cwd, encoding: 'utf8' });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  return result.stdout.trim();
}
function commit(repo, file) {
  writeFileSync(path.join(repo, file), file);
  git(repo, 'add', file); git(repo, 'commit', '-qm', file);
  return git(repo, 'rev-parse', 'HEAD');
}

for (const kind of ['squash', 'rebase', 'merge', 'direct']) {
  test(`revert of a ${kind} commit preserves unrelated dev changes`, t => {
    const s = fixture(t);
    const repo = path.join(s.dir, 'repo'); mkdirSync(repo);
    git(repo, 'init', '-q'); git(repo, 'config', 'user.name', 'CI test');
    git(repo, 'config', 'user.email', 'ci@example.invalid');
    commit(repo, 'base'); commit(repo, 'unrelated-A'); commit(repo, 'unrelated-B');
    if (kind === 'merge') git(repo, 'checkout', '-qb', 'feature');
    if (kind === 'rebase' || kind === 'merge') {
      commit(repo, 'feature-A'); commit(repo, 'feature-B');
    }
    let sha = commit(repo, 'feature-tip');
    if (kind === 'merge') {
      git(repo, 'checkout', '-q', '-'); git(repo, 'merge', '--no-ff', '-qm', 'Merge PR', 'feature');
      sha = git(repo, 'rev-parse', 'HEAD');
    }
    s.data.originalPr.merge_commit_sha = sha;
    writeFileSync(s.env.CI_SAFETY_FIXTURE, JSON.stringify(s.data));
    commit(repo, 'later-change');
    const targets = revertScript.slice(revertScript.indexOf('target=('), revertScript.indexOf('body="$RUNNER_TEMP/body.md"'));
    const revert = revertScript.match(/if ! (git revert [^\n]+); then/)[1];
    s.execute(`cd "$TEST_REPO"\n${targets}\n${revert}`, {
      TEST_REPO: repo, SHA: sha, R: 'Otzaria/otzaria', orig: kind === 'direct' ? '' : '42',
      parents: kind === 'merge' ? '2' : '1',
    });
    for (const file of ['unrelated-A', 'unrelated-B', 'later-change']) {
      assert.equal(existsSync(path.join(repo, file)), true, file);
    }
    assert.equal(existsSync(path.join(repo, 'feature-tip')), false);
    if (kind === 'merge') assert.equal(existsSync(path.join(repo, 'feature-A')), false);
    if (kind === 'rebase') assert.equal(existsSync(path.join(repo, 'feature-A')), true);
  });
}

test('freeing disk space keeps the preinstalled Java that setup-java looks up', () => {
  for (const file of readdirSync(workflows).filter(file => file.endsWith('.yml'))) {
    const text = readFileSync(path.join(workflows, file), 'utf8');
    if (!text.includes('actions/setup-java@')) continue;
    assert.doesNotMatch(text, /rm -rf [^\n]*(AGENT_TOOLSDIRECTORY|hostedtoolcache)/, file);
  }
});
