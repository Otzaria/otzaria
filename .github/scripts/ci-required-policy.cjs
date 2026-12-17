'use strict';

// Which checks a PR must pass before it merges, and whether they passed on its head.
// Pure functions only: the workflow (ci-required.cjs) reads GitHub and posts the status.
//
// The policy is derived from the workflows themselves (their pull_request branches and
// paths filters, and whether they call ci_gate.yml):
//   - checks that run on every PR without a label (Analyze, the guards, ungated
//     path-filtered workflows such as CI Automation Tests) are required whenever they
//     apply to the PR; Analyze is not required for documentation-only PRs;
//   - the extended suite (CI result and the gated path-filtered workflows) is required
//     only when the PR changes what Analyze cannot check (EXTENDED_PATHS), when the file
//     list is incomplete, or while the PR carries run-ci;
//   - a check that ran on the head and failed blocks, required or not, until the same
//     job passes again on the same head. Removing a label or rerunning without run-ci
//     cannot hide it;
//   - a job of a gated workflow that does not wait for the gate (Analyze, the private-key
//     scan of Signing Guard) runs on every PR and is required like a guard;
//   - code changes are also required to pass the unit tests (the test shards of Flutter
//     Tests), unless every changed file is inert for them (documentation, localization
//     strings, icons, CI definitions, signing and release tooling that has its own checks);
//   - a gated workflow whose own paths filter matches a changed file outside lib/ and
//     test/ is required: its authors listed that file as one the workflow verifies.

const CONTEXT = 'CI required';
const RUN_CI = 'run-ci';
const FLUTTER_TESTS = '.github/workflows/flutter_tests.yml';
const ANALYZE = 'Analyze';
const RESULT_JOB = 'CI result';
// A failure here only makes the native jobs run (flutter_tests.yml), like in CI result.
const IGNORED_FAILURES = new Set(['Detect native changes']);
const FAILED = new Set(['failure', 'timed_out', 'startup_failure']);
const PASSED = new Set(['success']);
const TEST_JOB_ID = 'test';
const SIGNING_GUARD = '.github/workflows/signing_guard.yml';
// Signing Guard runs its policy and unit-test jobs only for these changes (the "Detect
// signing changes" step of signing_guard.yml, which a test compares with this list); then
// they are required, all of them.
const SIGNING_PATHS = ['tool/signing/**', 'tool/release/**', 'tool/version/**', 'docs/security/**', 'CODE_SIGNING_POLICY.md',
  'lib/update/signature/**', '.github/workflows/build-and-announce.yml', '.github/workflows/deploy-*.yml',
  '.github/workflows/library-release-sync.yml', '.github/workflows/signing_*.yml', '.github/workflows/ci_gate.yml',
  '.github/actions/**'];
// Changes the unit tests cannot affect, either because they are not code or because a
// workflow with its own paths filter (or CI Automation Tests) checks them.
const INERT_PATHS = ['**/*.arb', 'assets/icon/**', 'assets/logos/**', 'assets/logo_books/**', '.github/**', 'installer/**',
  'tool/signing/**', 'tool/release/**', 'tool/onnxruntime/**', 'CODE_SIGNING_POLICY.md', 'LICENSE', '.gitignore', '.gitattributes'];
// Matches of a gated workflow's paths filter in these areas are covered by the unit tests
// and the labelled suite, not by the dedicated workflow.
const AREAS_WITHOUT_DEDICATED_WORKFLOW = /^(lib|test)\//;

// Changes that only the extended suite verifies. Each entry names the jobs that check it.
const EXTENDED_PATHS = [
  ['pubspec.yaml', 'dependencies (every build and test job)'],
  ['pubspec.lock', 'dependencies (every build and test job)'],
  ['windows/**', 'Windows native code (Build (Windows))'],
  ['linux/**', 'Linux native code (Build (Linux))'],
  ['macos/**', 'macOS native code (macOS runner)'],
  ['android/**', 'Android native code (Android probes)'],
  ['ios/**', 'iOS native code (iOS export)'],
  ['native/**', 'native splash (Build jobs)'],
  ['packages/**', 'vendored packages (Build and native jobs)'],
  ['tool/download_assistant/**', 'native download assistant (native jobs)'],
  ['tool/updater/**', 'native updater (native jobs)'],
  ['test/goldens/**', 'golden tests (Goldens (Windows))'],
  ['integration_test/**', 'integration tests (Build jobs)'],
  ['test_driver/**', 'driver tests (Build (Windows))'],
  ['tool/ci/**', 'test sharding (Test shards)'],
  ['.github/workflows/flutter_tests.yml', 'the extended suite itself'],
  ['.github/workflows/ci_gate.yml', 'the run-ci gate itself'],
  ['.github/actions/**', 'CI actions (every build job)'],
].map(([pattern, reason]) => ({ pattern, reason, regex: globToRegExp(pattern) }));

// GitHub filter pattern syntax: ** crosses directories, * does not, [..] is a class,
// ? and + repeat the preceding character, a leading ! negates.
function globToRegExp(pattern) {
  let source = '';
  for (let i = 0; i < pattern.length; i++) {
    const char = pattern[i];
    if (char === '*') {
      if (pattern[i + 1] === '*') {
        i++;
        if (pattern[i + 1] === '/') { i++; source += '(?:.*/)?'; } else source += '.*';
      } else source += '[^/]*';
    } else if (char === '[') {
      const end = pattern.indexOf(']', i);
      if (end < 0) { source += '\\['; continue; }
      source += pattern.slice(i, end + 1);
      i = end;
    } else if (char === '?' || char === '+') source += char;
    else source += char.replace(/[.^$|(){}\\/]/g, '\\$&');
  }
  return new RegExp(`^${source}$`);
}

function matchesFilters(patterns, value) {
  let matched = false;
  for (const pattern of patterns) {
    const negated = pattern.startsWith('!');
    if (globToRegExp(negated ? pattern.slice(1) : pattern).test(value)) matched = !negated;
  }
  return matched;
}

function unquote(value) {
  const trimmed = value.trim();
  return /^(['"]).*\1$/.test(trimmed) ? trimmed.slice(1, -1) : trimmed;
}

function inlineList(value) {
  const trimmed = value.trim();
  if (!trimmed.startsWith('[')) return trimmed ? [unquote(trimmed)] : null;
  return trimmed.slice(1, trimmed.lastIndexOf(']')).split(',').map(unquote).filter(Boolean);
}

const indentOf = line => line.search(/\S/);

// Children of the key at lines[index]: [key, value, line index] at the first deeper indent.
function children(lines, index) {
  const parent = indentOf(lines[index]);
  const result = [];
  let childIndent = null;
  for (let i = index + 1; i < lines.length; i++) {
    const indent = indentOf(lines[i]);
    if (indent <= parent) break;
    childIndent ??= indent;
    const match = indent === childIndent && lines[i].match(/^\s*([\w-]+):\s*(.*)$/);
    if (match) result.push([match[1], match[2], i]);
  }
  return result;
}

function listValue(lines, [, value, index]) {
  const inline = inlineList(value.replace(/\s+#.*$/, ''));
  if (inline) return inline;
  const items = [];
  const parent = indentOf(lines[index]);
  for (let i = index + 1; i < lines.length && indentOf(lines[i]) > parent; i++) {
    const match = lines[i].match(/^\s*-\s*(.+?)\s*$/);
    if (match) items.push(unquote(match[1]));
  }
  return items;
}

// The parts of a workflow file the policy needs. Handles the block and inline forms used
// in .github/workflows; anything else counts as "no pull_request trigger".
function parseWorkflow(text, file) {
  const lines = text.replace(/\r\n/g, '\n').split('\n')
    .filter(line => line.trim() && !line.trim().startsWith('#'));
  const name = lines.map(line => line.match(/^name:\s*(.+)$/)).find(Boolean);
  const onIndex = lines.findIndex(line => /^(on|'on'|"on"):/.test(line));
  let pullRequest = null;
  if (onIndex >= 0) {
    const inline = lines[onIndex].replace(/^[^:]+:\s*/, '');
    if (inline) {
      if ((inlineList(inline) ?? []).includes('pull_request')) pullRequest = { branches: null, paths: null, pathsIgnore: null };
    } else {
      const trigger = children(lines, onIndex).find(([key]) => key === 'pull_request');
      if (trigger) {
        const options = children(lines, trigger[2]);
        const option = key => { const found = options.find(([k]) => k === key); return found ? listValue(lines, found) : null; };
        pullRequest = { branches: option('branches'), paths: option('paths'), pathsIgnore: option('paths-ignore') };
      }
    }
  }
  return {
    file: `.github/workflows/${file.replace(/^.*[\\/]/, '')}`,
    name: name ? unquote(name[1]) : file,
    pullRequest,
    gated: /uses:\s*\.\/\.github\/workflows\/ci_gate\.yml/.test(text),
    jobs: parseJobs(lines),
  };
}

// The jobs of a workflow and whether they wait for the run-ci gate (a job that calls
// ci_gate.yml, or needs a job that does, directly or through other jobs). A gated
// workflow can still have jobs that run on every PR: Analyze, the private-key scan of
// Signing Guard. Those cannot be hidden by leaving run-ci off.
function parseJobs(lines) {
  const jobsIndex = lines.findIndex(line => /^jobs:\s*$/.test(line));
  if (jobsIndex < 0) return [];
  const jobs = children(lines, jobsIndex).map(([id, , index]) => {
    const props = children(lines, index);
    const prop = key => props.find(([name]) => name === key);
    const strategy = prop('strategy');
    const matrixIndex = strategy && children(lines, strategy[2]).find(([name]) => name === 'matrix');
    let size = 1;
    if (matrixIndex) {
      for (const dimension of children(lines, matrixIndex[2])) {
        if (['include', 'exclude'].includes(dimension[0])) continue;
        size *= Math.max(1, listValue(lines, dimension).length);
      }
    }
    return {
      id,
      name: prop('name') ? unquote(prop('name')[1].replace(/\s+#.*$/, '')) : id,
      needs: prop('needs') ? listValue(lines, prop('needs')) : [],
      calls: prop('uses') ? unquote(prop('uses')[1]) : null,
      matrixSize: size,
    };
  }).map((job, _, all) => ({
    ...job,
    // The name of a matrix job ("unit tests (${{ matrix.os }})") also matches the fixed name of a sibling
    // ("unit tests (ubuntu-latest)"); that job's result must not count as one of the matrix legs.
    exclude: job.name.includes('${{') ? all.map(other => other.name).filter(name => name !== job.name && !name.includes('${{')) : [],
  }));
  const gate = new Set(jobs.filter(job => /(^|\/)ci_gate\.yml$/.test(job.calls ?? '')).map(job => job.id));
  let grew = true;
  while (grew) {
    grew = false;
    for (const job of jobs) {
      if (!gate.has(job.id) && job.needs.some(need => gate.has(need))) { gate.add(job.id); grew = true; }
    }
  }
  return jobs.map(job => {
    const isGate = /(^|\/)ci_gate\.yml$/.test(job.calls ?? '');
    return { ...job, isGate, gated: gate.has(job.id) && !isGate };
  });
}

// The check run name of a job: a job name may hold ${{ matrix.x }}, which GitHub leaves
// unresolved when the job is skipped, so the name is matched as a pattern.
const displayName = name => name.replace(/\$\{\{[^}]*\}\}/g, '*');
const jobNamePattern = name => new RegExp(`^${name.split(/\$\{\{[^}]*\}\}/).map(part =>
  part.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')).join('.+')}$`);

// Markdown under docs/ that no build, test or tool reads. The design-system, plugin
// SDK and agent documents are read by tests (agent_docs_paths_test.dart, the plugin
// spec generator), and so are README.md, AGENTS.md and everything under .github/.
// docs/security is read by Signing Guard (policy checks).
function isDocumentationOnly(file) {
  return /^docs\/.+\.md$/.test(file) &&
    !/^docs\/(design-system|plugin-sdk|security)\//.test(file) &&
    !/^docs\/agent_/.test(file);
}

const isInert = file => isDocumentationOnly(file) || matchesFilters(INERT_PATHS, file);

const pathsOf = files => files.flatMap(file => [file.filename, file.previous_filename].filter(Boolean));

// What the PR changes, as far as the policy cares.
function classifyChange({ files = [], filesComplete = false, labels = [] }) {
  const paths = pathsOf(files);
  const complete = filesComplete && files.length > 0;
  const extendedPaths = [];
  for (const rule of EXTENDED_PATHS) {
    const hit = paths.find(path => rule.regex.test(path));
    if (hit) extendedPaths.push({ path: hit, reason: rule.reason });
  }
  const runCi = labels.includes(RUN_CI);
  return {
    docsOnly: complete && paths.every(isDocumentationOnly),
    // Something the unit tests can be affected by.
    functional: complete && paths.some(path => !isInert(path)),
    signing: paths.some(path => matchesFilters(SIGNING_PATHS, path)),
    incomplete: !complete,
    extendedPaths,
    runCi,
    extended: !complete || extendedPaths.length > 0 || runCi,
  };
}

function appliesTo(workflow, { baseRef, files, incomplete }) {
  const trigger = workflow.pullRequest;
  if (!trigger) return false;
  if (trigger.branches && !matchesFilters(trigger.branches, baseRef)) return false;
  if (incomplete) return trigger.paths || trigger.pathsIgnore ? 'unknown' : true;
  const paths = pathsOf(files);
  if (trigger.paths && !paths.some(path => matchesFilters(trigger.paths, path))) return false;
  if (trigger.pathsIgnore && paths.every(path => matchesFilters(trigger.pathsIgnore, path))) return false;
  return true;
}

function extendedReason(change) {
  if (change.incomplete) return 'the changed files could not be read in full';
  if (change.extendedPaths.length) return `changes ${change.extendedPaths[0].path}: ${change.extendedPaths[0].reason}`;
  return 'the PR carries run-ci';
}

// The jobs of a gated workflow that wait for the gate, as groups of check runs.
const gatedJobs = workflow => workflow.jobs.filter(job => job.gated).map(job =>
  ({ name: displayName(job.name), pattern: jobNamePattern(job.name), exclude: job.exclude, expected: job.matrixSize }));

// The checks this PR must pass. kind:
//   job      - this job of the workflow must pass (Analyze, CI result, the unit tests);
//   workflow - the workflow must run and every job in it pass (guards, ungated workflows);
//   extended - a gated workflow: it must run with the gate open and pass (strict: every
//              job that waits for the gate, not just one of them).
// ifRun: the file list is incomplete, so a path-filtered workflow is required only if it ran.
// needsLabel: the check runs only with run-ci. explain: say in the status why it is required.
function requiredChecks({ workflows, baseRef, files = [], filesComplete = false, labels = [] }) {
  const change = classifyChange({ files, filesComplete, labels });
  const paths = pathsOf(files);
  const required = [];
  for (const workflow of workflows) {
    const applies = appliesTo(workflow, { baseRef, files, incomplete: change.incomplete });
    if (!applies) continue;
    const base = { file: workflow.file, workflow: workflow.name, ifRun: applies === 'unknown' };
    // Jobs of a gated workflow that run on every PR, whatever the label says.
    const everyPr = workflow.gated && workflow.file !== FLUTTER_TESTS
      ? workflow.jobs.filter(job => !job.gated && !job.isGate && !job.needs.length) : [];
    for (const job of everyPr) {
      required.push({ ...base, kind: 'job', job: displayName(job.name), pattern: jobNamePattern(job.name), exclude: job.exclude, expected: job.matrixSize, reason: 'runs on every PR' });
    }
    if (workflow.file === FLUTTER_TESTS) {
      if (!change.docsOnly) required.push({ ...base, kind: 'job', job: ANALYZE, reason: 'runs on every PR' });
      const tests = workflow.jobs.find(job => job.id === TEST_JOB_ID && job.gated);
      if (change.extended) {
        required.push({ ...base, kind: 'job', job: RESULT_JOB, extended: true, needsLabel: true, explain: !change.runCi, reason: extendedReason(change) });
      } else if (change.functional && tests) {
        required.push({ ...base, kind: 'job', job: displayName(tests.name), pattern: jobNamePattern(tests.name), exclude: tests.exclude, expected: tests.matrixSize,
          needsLabel: true, explain: true, reason: 'the change can affect the unit tests' });
      } else if (change.functional) {
        // The workflow no longer has the job this policy knows: fall back to the whole suite.
        required.push({ ...base, kind: 'job', job: RESULT_JOB, extended: true, needsLabel: true, explain: true, reason: 'the unit tests job was not found' });
      }
    } else if (!workflow.gated) {
      required.push({ ...base, kind: 'workflow', reason: workflow.pullRequest.paths ? 'its paths changed' : 'runs on every PR' });
    } else if (workflow.file === SIGNING_GUARD) {
      // Its policy and unit-test jobs run only for signing changes; then all of them must pass. The jobs that wait
      // only for the private-key scan (policy, Ubuntu unit tests) run without run-ci; the Windows and macOS legs
      // wait for the gate.
      if (change.signing) {
        for (const job of workflow.jobs.filter(job => !job.gated && !job.isGate && job.needs.length)) {
          required.push({ ...base, kind: 'job', job: displayName(job.name), pattern: jobNamePattern(job.name), exclude: job.exclude,
            expected: job.matrixSize, reason: 'changes signing files' });
        }
        required.push({ ...base, kind: 'extended', strict: true, jobs: gatedJobs(workflow), extended: true, needsLabel: true,
          explain: !change.runCi, reason: 'changes signing files' });
      }
    } else if (change.extended) {
      required.push({ ...base, kind: 'extended', extended: true, needsLabel: true, explain: !change.runCi, reason: extendedReason(change) });
    } else {
      // A workflow whose paths filter names a changed file outside lib/ and test/ exists to verify that file.
      const filters = workflow.pullRequest.paths;
      const hit = filters && paths.find(path => !AREAS_WITHOUT_DEDICATED_WORKFLOW.test(path) && matchesFilters(filters, path));
      if (hit) required.push({ ...base, kind: 'extended', extended: true, needsLabel: true, explain: true, reason: `its paths changed: ${hit}` });
    }
  }
  // Flutter Tests first: its jobs are the ones a status description should name first.
  required.sort((a, b) => (b.file === FLUTTER_TESTS) - (a.file === FLUTTER_TESTS));
  return { change, required };
}

const isGateJob = name => /^gate \/ /.test(name) || name === 'run-ci label';

// Per job of one workflow, across every run and attempt on the head (oldest first):
// the last decisive result (success or failure) wins; skipped and cancelled leave it;
// a job that is not finished is running.
function jobOutcomes(checks) {
  const outcomes = new Map();
  for (const check of [...checks].sort((a, b) => a.id - b.id)) {
    const previous = outcomes.get(check.name) ?? { state: 'missing' };
    let state = previous.decisive ?? check.conclusion ?? 'missing';
    if (check.status !== 'completed') state = 'running';
    else if (PASSED.has(check.conclusion)) state = 'success';
    else if (FAILED.has(check.conclusion)) state = 'failure';
    const decisive = state === 'success' || state === 'failure' ? state : previous.decisive;
    outcomes.set(check.name, { state, decisive, name: check.name });
  }
  return outcomes;
}

// runs: the pull_request workflow runs on the head (any run number); checks: every check
// run of those runs, all attempts, with suite = the run's check_suite_id.
function workflowHistory(runs, checks) {
  const byFile = new Map();
  for (const run of runs) {
    const entry = byFile.get(run.path) ?? { file: run.path, name: run.name, runs: [], checks: [] };
    entry.runs.push(run);
    byFile.set(run.path, entry);
  }
  const fileOfSuite = new Map(runs.map(run => [run.check_suite_id, run.path]));
  for (const check of checks) {
    const file = fileOfSuite.get(check.suite);
    if (file) byFile.get(file).checks.push(check);
  }
  for (const entry of byFile.values()) {
    entry.latest = entry.runs.reduce((a, b) => (b.run_number > a.run_number ? b : a));
    entry.outcomes = jobOutcomes(entry.checks);
    entry.running = entry.latest.status !== 'completed' ||
      [...entry.outcomes.values()].some(outcome => outcome.state === 'running');
  }
  return byFile;
}

// A group of check runs (one job, or the legs of a matrix) against what it takes to pass:
// no leg failed or still runs, and `expected` legs succeeded. A leg that was skipped
// (a closed gate leaves the unresolved matrix name behind) neither passes nor fails.
function groupState(entry, { pattern, exclude = [], expected = 1 }) {
  const legs = [...entry.outcomes.values()].filter(outcome => pattern.test(outcome.name) && !exclude.includes(outcome.name));
  if (legs.some(leg => leg.state === 'failure')) return { state: 'failure' };
  if (legs.some(leg => leg.state === 'running')) return { state: 'running' };
  if (legs.filter(leg => leg.state === 'success').length >= expected) return { state: 'success' };
  const seen = [...new Set(legs.map(leg => leg.state))].filter(state => state !== 'missing' && state !== 'success');
  return { state: seen.join('/') || 'missing' };
}

function judge(requirement, history) {
  const entry = history.get(requirement.file);
  const label = requirement.kind === 'job' ? requirement.job : requirement.workflow;
  const hint = requirement.needsLabel ? 'add run-ci' : 'run it again';
  if (!entry) {
    if (requirement.ifRun) return { label, state: 'not relevant', note: 'did not run' };
    return { label, state: 'pending', note: 'has not run on this commit' };
  }
  if (entry.latest.conclusion === 'action_required') return { label, state: 'pending', note: 'waits for approval to run' };
  const verdict = (outcome, running = entry.running) => {
    if (outcome === 'success') return { label, state: 'success' };
    if (outcome === 'failure') return { label, state: 'failure' };
    if (outcome === 'running' || (outcome === 'missing' && running)) return { label, state: 'pending', note: 'running' };
    return { label, state: 'pending', note: `did not run (${outcome}); ${hint}` };
  };
  if (requirement.kind === 'job') {
    if (requirement.pattern) return verdict(groupState(entry, requirement).state);
    return verdict(entry.outcomes.get(requirement.job)?.state ?? 'missing');
  }
  if (entry.running) return { label, state: 'pending', note: 'running' };
  const outcomes = [...entry.outcomes.values()];
  if (outcomes.some(outcome => outcome.state === 'failure')) return { label, state: 'failure' };
  if (requirement.strict) {
    const states = requirement.jobs.map(job => groupState(entry, job).state);
    const missing = requirement.jobs.find((job, i) => states[i] !== 'success');
    if (!missing) return { label, state: 'success' };
    return { label, state: 'pending', note: `${missing.name} did not run (${states[requirement.jobs.indexOf(missing)]}); ${hint}` };
  }
  const work = requirement.kind === 'extended' ? outcomes.filter(outcome => !isGateJob(outcome.name)) : outcomes;
  if (work.some(outcome => outcome.state === 'success')) return { label, state: 'success' };
  return { label, state: 'pending', note: `did not run (${entry.latest.conclusion ?? 'no jobs'}); ${hint}` };
}

function status(state, description) {
  return { state, description: description.length > 140 ? `${description.slice(0, 139)}…` : description };
}

const unique = values => [...new Set(values)];

// The status for the head: failure if a job failed, pending while a required check has
// not passed or anything still runs, success otherwise.
function evaluate({ change, required, runs = [], checks = [] }) {
  const history = workflowHistory(runs, checks);
  const rows = required.map(requirement => ({ ...requirement, ...judge(requirement, history) }));
  const failed = [];
  for (const entry of history.values()) {
    for (const outcome of entry.outcomes.values()) {
      if (outcome.state === 'failure' && !IGNORED_FAILURES.has(outcome.name)) failed.push(outcome.name);
    }
  }
  for (const row of rows) if (row.state === 'failure' && !failed.length) failed.push(row.label);
  if (failed.length) return { ...status('failure', `Failed: ${unique(failed).join(', ')}`), rows };
  const waiting = rows.filter(row => row.state === 'pending');
  if (waiting.length) {
    const first = waiting[0];
    const why = first.explain ? ` (${first.reason})` : '';
    const more = waiting.length > 1 ? ` (+${waiting.length - 1} more)` : '';
    return { ...status('pending', `${first.label} ${first.note}${why}${more}`), rows };
  }
  const running = [...history.values()].filter(entry => entry.running).map(entry => entry.name);
  if (running.length) return { ...status('pending', `Still running: ${unique(running).join(', ')}`), rows };
  const passed = rows.filter(row => row.state === 'success').map(row => row.label);
  if (!passed.length) {
    return { ...status('success', change.docsOnly ? 'Not required: only documentation changed' : 'No checks apply to this base branch'), rows };
  }
  const testsRequired = rows.some(row => row.needsLabel && !row.extended);
  const scope = change.extended ? 'extended suite passed' : testsRequired ? 'unit tests passed' : 'extended suite not required';
  return { ...status('success', `${passed.length} required checks passed; ${scope}`), rows };
}

module.exports = {
  CONTEXT, RUN_CI, EXTENDED_PATHS,
  globToRegExp, matchesFilters, parseWorkflow, isDocumentationOnly,
  classifyChange, requiredChecks, jobOutcomes, evaluate,
};
