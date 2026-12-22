'use strict';

// Which checks a PR must pass before it merges, and whether its runs prove that they passed.
// Pure functions only: ci-required.cjs reads GitHub and posts the status, ci-required-workflows.cjs
// reads the workflow files, ci-required-runs.cjs decides which runs belong to the PR.
//
// What is required follows from the workflows themselves (their pull_request branches and paths
// filters, and whether they call ci_gate.yml):
//   - checks that run on every PR without a label (Analyze, the guards, ungated path-filtered
//     workflows such as CI Automation Tests, the private-key scan of Signing Guard) whenever they
//     apply to the PR; Analyze is not required for documentation-only PRs;
//   - the unit tests (the test shards of Flutter Tests), unless every changed file is inert for them
//     (documentation, localization strings, icons, CI definitions, signing and release tooling);
//   - a gated workflow whose own paths filter matches a changed file outside lib/ and test/: its
//     authors listed that file as one the workflow verifies;
//   - the extended suite (CI result and the gated path-filtered workflows) when the PR changes what
//     only it checks (EXTENDED_PATHS), or while the PR carries run-ci.
//
// What proves it:
//   - each requirement is a list of check runs by name (legs), one per job and matrix combination.
//     All of them must have succeeded in the latest run of the workflow. A leg that is missing,
//     cancelled, neutral or skipped is pending, also after an earlier success. Only a job that the
//     workflow itself decides about while it runs may be skipped;
//   - a job that failed blocks, required or not, until the same job passes. Removing a label, or a
//     rerun that is skipped or cancelled, does not hide it;
//   - without the complete list of changed files nothing is known to be unnecessary: never success.

const { globToRegExp, matchesFilters, parseWorkflow } = require('./ci-required-workflows.cjs');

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

// With an incomplete file list a path filter is taken to match: the workflow may be needed.
function appliesTo(workflow, { baseRef, files, incomplete }) {
  const trigger = workflow.pullRequest;
  if (!trigger) return false;
  if (trigger.branches && !matchesFilters(trigger.branches, baseRef)) return false;
  if (incomplete) return true;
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

const displayName = name => name.replace(/\$\{\{[^}]*\}\}/g, '*');

// The check runs that jobs must leave behind. template: the name a matrix job has while it is skipped.
// optional: a job before this one decides whether it runs, so skipped is an answer too.
const legsOf = (jobs, { decided = false } = {}) => jobs.filter(job => job.runs !== 'never' && !job.informational)
  .flatMap(job => (job.legs ?? [null]).map(name => ({ name, template: job.name, optional: job.runs === 'sometimes' && !decided })));

// The checks this PR must pass, each with its legs. kind:
//   job      - one job of the workflow (Analyze, CI result, the unit tests);
//   workflow - every job of an ungated workflow (the guards, CI Automation Tests);
//   extended - every job of a gated workflow that waits for the gate.
// needsLabel: the check runs only with run-ci. explain: say in the status why it is required.
function requiredChecks({ workflows, baseRef, files = [], filesComplete = false, labels = [] }) {
  const change = classifyChange({ files, filesComplete, labels });
  const paths = pathsOf(files);
  const required = [];
  for (const workflow of workflows) {
    if (!appliesTo(workflow, { baseRef, files, incomplete: change.incomplete })) continue;
    const base = { file: workflow.file, workflow: workflow.name };
    const requireJob = (job, details) => required.push({ ...base, kind: 'job', job: displayName(job.name), legs: legsOf([job], details), ...details });
    const requireGated = details => required.push({ ...base, kind: 'extended', extended: true, needsLabel: true, explain: !change.runCi,
      legs: legsOf(workflow.jobs.filter(job => job.gated), details), ...details });
    if (workflow.file === FLUTTER_TESTS) {
      const job = name => workflow.jobs.find(entry => entry.name === name) ?? { name, runs: 'always', legs: null };
      const tests = workflow.jobs.find(entry => entry.id === TEST_JOB_ID && entry.gated);
      if (!change.docsOnly) requireJob(job(ANALYZE), { reason: 'runs on every PR' });
      if (change.extended) {
        requireJob(job(RESULT_JOB), { extended: true, needsLabel: true, explain: !change.runCi, reason: extendedReason(change) });
      } else if (change.functional && tests) {
        requireJob(tests, { needsLabel: true, explain: true, reason: 'the change can affect the unit tests' });
      } else if (change.functional) {
        // The workflow no longer has the job this policy knows: fall back to the whole suite.
        requireJob(job(RESULT_JOB), { extended: true, needsLabel: true, explain: true, reason: 'the unit tests job was not found' });
      }
      continue;
    }
    if (!workflow.gated) {
      required.push({ ...base, kind: 'workflow', legs: legsOf(workflow.jobs), reason: workflow.pullRequest.paths ? 'its paths changed' : 'runs on every PR' });
      continue;
    }
    // Jobs of a gated workflow that do not wait for the gate run on every PR, whatever the label says.
    const signing = workflow.file === SIGNING_GUARD;
    const open = workflow.jobs.filter(job => !job.gated && !job.isGate);
    for (const job of open.filter(entry => !signing || !entry.needs.length)) requireJob(job, { reason: 'runs on every PR' });
    if (signing) {
      // Its policy and unit-test jobs run only for signing changes, and then all of them must pass: policy and the
      // Ubuntu tests without run-ci, the Windows and macOS legs behind the gate.
      if (!change.signing) continue;
      const details = { decided: true, reason: 'changes signing files' };
      for (const job of open.filter(entry => entry.needs.length)) requireJob(job, details);
      requireGated(details);
    } else if (change.extended) {
      requireGated({ reason: extendedReason(change) });
    } else {
      // A workflow whose paths filter names a changed file outside lib/ and test/ exists to verify that file.
      const filters = workflow.pullRequest.paths;
      const hit = filters && paths.find(path => !AREAS_WITHOUT_DEDICATED_WORKFLOW.test(path) && matchesFilters(filters, path));
      if (hit) requireGated({ explain: true, reason: `its paths changed: ${hit}` });
    }
  }
  // Flutter Tests first: its jobs are the ones a status description should name first.
  required.sort((a, b) => (b.file === FLUTTER_TESTS) - (a.file === FLUTTER_TESTS));
  return { change, required };
}

// Per job of one workflow, over its runs and their attempts (oldest first): the last result counts. A failure
// stays until the same job passes; skipped, cancelled and neutral do not clear it. run: the run of that result.
function jobOutcomes(checks) {
  const outcomes = new Map();
  for (const check of [...checks].sort((a, b) => a.run - b.run || a.id - b.id)) {
    const failed = FAILED.has(check.conclusion) || (Boolean(outcomes.get(check.name)?.failed) && !PASSED.has(check.conclusion));
    const state = check.status !== 'completed' ? 'running' : failed ? 'failure' : check.conclusion ?? 'missing';
    outcomes.set(check.name, { name: check.name, state, failed, run: check.run });
  }
  return outcomes;
}

// runs: the workflow runs that belong to this PR; checks: every check run on the head, all attempts,
// with suite = the check_suite_id of its run.
function workflowHistory(runs, checks) {
  const byFile = new Map();
  for (const run of runs) {
    const entry = byFile.get(run.path) ?? { name: run.name, runs: [] };
    entry.runs.push(run);
    byFile.set(run.path, entry);
  }
  for (const entry of byFile.values()) {
    const numberOf = new Map(entry.runs.map(run => [run.check_suite_id, run.run_number]));
    entry.latest = entry.runs.reduce((a, b) => (b.run_number > a.run_number ? b : a));
    entry.outcomes = jobOutcomes(checks.filter(check => numberOf.has(check.suite)).map(check => ({ ...check, run: numberOf.get(check.suite) })));
    entry.running = entry.runs.some(run => run.status !== 'completed') || [...entry.outcomes.values()].some(outcome => outcome.state === 'running');
  }
  return byFile;
}

// The result of one leg in the latest run. GitHub cuts long generated names ("job (a, b, ...").
function legState(entry, { name, template }) {
  if (name === null) return 'unknown';
  const current = [...entry.outcomes.values()].filter(outcome => outcome.run === entry.latest.run_number);
  const own = current.find(outcome => outcome.name === name) ??
    current.find(outcome => outcome.name.endsWith('...') && outcome.name.length > template.length + 5 && name.startsWith(outcome.name.slice(0, -3)));
  if (own) return own.state;
  const skipped = current.find(outcome => outcome.name === template)?.state;
  return skipped && skipped !== 'success' ? skipped : 'missing';
}

function judge(requirement, history, { change, rejected }) {
  const label = requirement.kind === 'job' ? requirement.job : requirement.workflow;
  const pending = (note, subject = label) => ({ label, state: 'pending', note: `${subject} ${note}` });
  const entry = history.get(requirement.file);
  if (!entry) return pending(rejected.get(requirement.file) ?? 'has not run on this commit');
  if (entry.latest.conclusion === 'action_required') return pending('waits for approval to run');
  const states = requirement.legs.map(leg => legState(entry, leg));
  if (states.includes('failure')) return { label, state: 'failure', note: `${label} failed` };
  if (entry.running) return pending('running');
  const hint = requirement.needsLabel && !change.runCi ? 'add run-ci' : 'run it again';
  // Attempts of one run share their checks, so after a cancelled attempt an older success may still show.
  if (entry.latest.conclusion === 'cancelled') return pending(`did not run (cancelled); ${hint}`);
  const open = requirement.legs.findIndex((leg, i) => states[i] !== 'success' && !(leg.optional && states[i] === 'skipped'));
  if (open < 0 && requirement.legs.length) return { label, state: 'success', note: '' };
  const leg = requirement.legs[open]?.name;
  return pending(`did not run (${states[open] ?? 'no jobs'}); ${hint}`, requirement.kind === 'job' || !leg ? label : `${label}: ${leg}`);
}

const LIMIT = 140; // of a commit status description
const cut = (text, limit = LIMIT) => (text.length > limit ? `${text.slice(0, Math.max(0, limit - 3))}...` : text);
const unique = values => [...new Set(values)];

// runs: the runs attributed to this PR (ci-required-runs.cjs). rejected: workflow file -> why its runs do not
// count. unclear: failed runs that may belong to this PR.
function evaluate({ change, required, runs, checks, rejected = new Map(), unclear = [] }) {
  const history = workflowHistory(runs, checks);
  const rows = required.map(requirement => ({ ...requirement, ...judge(requirement, history, { change, rejected }) }));
  const result = (state, description) => ({ state, description: cut(description), rows });
  const failed = [...history.values()].flatMap(entry => [...entry.outcomes.values()])
    .filter(outcome => outcome.state === 'failure' && !IGNORED_FAILURES.has(outcome.name)).map(outcome => outcome.name);
  if (failed.length) return result('failure', `Failed: ${unique(failed).join(', ')}`);
  if (change.incomplete) return result('pending', 'The changed files could not be read in full, so what is required is not known; read again within the hour');
  if (unclear.length) return result('pending', unclear[0]);
  const waiting = rows.filter(row => row.state !== 'success');
  if (waiting.length) {
    const [first] = waiting;
    return result('pending', `${first.note}${first.explain ? ` (${first.reason})` : ''}${waiting.length > 1 ? ` (+${waiting.length - 1} more)` : ''}`);
  }
  const running = [...history.values()].filter(entry => entry.running).map(entry => entry.name);
  if (running.length) return result('pending', `Still running: ${unique(running).join(', ')}`);
  if (!rows.length) return result('success', change.docsOnly ? 'Not required: only documentation changed' : 'No checks apply to this base branch');
  const testsRequired = rows.some(row => row.needsLabel && !row.extended);
  const scope = change.extended ? 'extended suite passed' : testsRequired ? 'unit tests passed' : 'extended suite not required';
  return result('success', `${rows.length} required checks passed; ${scope}`);
}

module.exports = {
  CONTEXT, RUN_CI, EXTENDED_PATHS, LIMIT,
  cut, globToRegExp, matchesFilters, parseWorkflow, isDocumentationOnly,
  classifyChange, requiredChecks, jobOutcomes, evaluate,
};
