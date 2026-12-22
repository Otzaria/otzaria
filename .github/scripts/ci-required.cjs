'use strict';

// Posts the commit status "CI required" on the head of a PR: the one check a merge into
// dev depends on. "CI result" is skipped without run-ci, and GitHub counts a skipped check
// as passing, so it cannot be required by itself. ci-required-policy.cjs decides which checks
// a PR must pass and what proves it, ci-required-runs.cjs which runs belong to the PR:
//   success - every check required for this change passed on this exact commit;
//   pending - a required check has not run (or was skipped or cancelled), or still runs, or
//             the state could not be read;
//   failure - a job failed on this commit and did not pass since.
//
// A status belongs to a SHA, not to a PR, so the SHA is the unit of work: one job at a time writes
// the status of a SHA (the concurrency group of ci_required.yml), it speaks for every open PR with
// that head, and the description names each PR and base it was decided for ("[#17 dev]"), which
// automerge compares with the PR it merges.

const fs = require('node:fs');
const path = require('node:path');
const policy = require('./ci-required-policy.cjs');
const { attributeRuns } = require('./ci-required-runs.cjs');

const { CONTEXT } = policy;

function loadWorkflows(dir) {
  return fs.readdirSync(dir).filter(file => /\.ya?ml$/.test(file)).sort()
    .map(file => policy.parseWorkflow(fs.readFileSync(path.join(dir, file), 'utf8'), file));
}

const labelsOf = pr => (pr.labels ?? []).map(label => label.name).sort();
const tagOf = prs => prs.map(pr => `[#${pr.number} ${pr.base.ref}]`).join('');
// What a decision about a PR rests on, apart from its runs. The end of a run is an event of its own.
const fingerprint = pr => JSON.stringify([pr.state, pr.head.sha, pr.base.ref, pr.changed_files, labelsOf(pr)]);

async function evaluatePr(github, repo, pr, { runs, checks, workflows }) {
  const owner = pr.head.repo?.owner?.login ?? pr.head.user?.login;
  const [events, siblings] = await Promise.all([
    github.paginate(github.rest.issues.listEvents, { ...repo, issue_number: pr.number, per_page: 100 }),
    github.paginate(github.rest.pulls.list, { ...repo, state: 'all', head: `${owner}:${pr.head.ref}`, per_page: 100 }),
  ]);
  let files = [];
  try {
    files = await github.paginate(github.rest.pulls.listFiles, { ...repo, pull_number: pr.number, per_page: 100 });
  } catch {
    // An unread list is an incomplete list, and the policy never releases a PR on one.
  }
  const { change, required } = policy.requiredChecks({ workflows, baseRef: pr.base.ref, files,
    filesComplete: files.length === pr.changed_files, labels: labelsOf(pr) });
  return { pr, change, ...policy.evaluate({ change, required, checks, ...attributeRuns({ pr, siblings, events, runs }) }) };
}

const SEVERITY = ['success', 'pending', 'failure'];

// The status of a commit: the strictest result of the open PRs whose head it is, or null when there are none.
async function evaluateSha(github, repo, sha, workflows, open) {
  open ??= await github.paginate(github.rest.pulls.list, { ...repo, state: 'open', per_page: 100 });
  const prs = [];
  for (const { number } of open.filter(entry => entry.head.sha === sha)) {
    const { data: pr } = await github.rest.pulls.get({ ...repo, pull_number: number });
    if (pr.state === 'open' && pr.head.sha === sha) prs.push(pr);
  }
  if (!prs.length) return null;
  const [runs, checks] = await Promise.all([
    github.paginate(github.rest.actions.listWorkflowRunsForRepo, { ...repo, head_sha: sha, event: 'pull_request', per_page: 100 }),
    // filter=all keeps earlier attempts: a failure is cleared only by the same job passing later.
    github.paginate(github.rest.checks.listForRef, { ...repo, ref: sha, filter: 'all', per_page: 100 }),
  ]);
  const state = { runs, workflows, checks: checks.map(({ id, name, status, conclusion, check_suite: suite }) => ({ id, name, status, conclusion, suite: suite?.id })) };
  const results = [];
  for (const pr of prs) results.push(await evaluatePr(github, repo, pr, state));
  const worst = results.reduce((a, b) => (SEVERITY.indexOf(b.state) > SEVERITY.indexOf(a.state) ? b : a));
  const tag = tagOf(prs);
  const text = `${prs.length > 1 ? `#${worst.pr.number}: ` : ''}${worst.description}`;
  const flutter = runs.filter(run => run.path === '.github/workflows/flutter_tests.yml')
    .reduce((a, b) => (!a || b.run_number > a.run_number ? b : a), null);
  return { prs, results, state: worst.state, targetUrl: flutter?.html_url,
    description: policy.cut(`${policy.cut(text, policy.LIMIT - tag.length - 1)} ${tag}`) };
}

function log(core, sha, { state, description, results }) {
  core.info(`${sha}: ${state} (${description})`);
  for (const { pr, change, rows, ...result } of results) {
    core.info(`#${pr.number}: ${result.state}; docs only: ${change.docsOnly}; extended required: ${change.extended}` +
      (change.extendedPaths.length ? ` (${change.extendedPaths.map(hit => hit.path).join(', ')})` : '') + `; run-ci: ${change.runCi}`);
    for (const row of rows) core.info(`  ${row.state.padEnd(8)} ${row.workflow}${row.job ? ` / ${row.job}` : ''}: ${row.reason}${row.note ? ` - ${row.note}` : ''}`);
  }
}

const ATTEMPTS = 3;

// Decides and posts the status of one commit. What was read is read again right before the status is posted;
// when a label, the base or the head changed meanwhile, the decision is made again.
async function report({ github, context, core, sha, workflowsDir = '.github/workflows' }) {
  if (!/^[0-9a-f]{40}$/.test(sha)) throw new Error(`Not a commit: ${sha}`);
  const { owner, repo: name } = context.repo;
  const repo = { owner, repo: name };
  const post = (state, description, targetUrl) => github.rest.repos.createCommitStatus({
    ...repo, sha, context: CONTEXT, state, description, target_url: targetUrl });
  try {
    const workflows = loadWorkflows(workflowsDir);
    for (let attempt = 1; attempt <= ATTEMPTS; attempt++) {
      const decision = await evaluateSha(github, repo, sha, workflows);
      if (!decision) { core.info(`No open pull request has ${sha} as its head`); return; }
      log(core, sha, decision);
      const now = await Promise.all(decision.prs.map(pr => github.rest.pulls.get({ ...repo, pull_number: pr.number })));
      if (now.every(({ data }, i) => fingerprint(data) === fingerprint(decision.prs[i]))) {
        await post(decision.state, decision.description, decision.targetUrl);
        return;
      }
      core.info('The pull request changed while it was read; deciding again');
    }
    await post('pending', 'The pull request keeps changing; read again within the hour');
  } catch (error) {
    // An earlier success must not outlive a state that cannot be read.
    await post('pending', 'The state of the checks could not be read; read again within the hour');
    throw error;
  }
}

// The commits that the hourly sweep, or a manual run, has to report on. It only reads: the status is
// written by the same job, in the same concurrency group, as for any event. A status is wrong when a
// workflow_run event was lost or late, so successes are compared as well.
const SWEEP_LIMIT = 40;
async function find({ github, context, core, workflowsDir = '.github/workflows', now = Date.now() }) {
  const { owner, repo: name } = context.repo;
  const repo = { owner, repo: name };
  const typed = String(context.payload.inputs?.pr ?? '').trim();
  if (typed) {
    if (!/^[1-9][0-9]{0,8}$/.test(typed)) throw new Error(`Not a pull request number: ${typed}`);
    const { data: pr } = await github.rest.pulls.get({ ...repo, pull_number: Number(typed) });
    return pr.state === 'open' ? [pr.head.sha] : [];
  }
  const open = await github.paginate(github.rest.pulls.list, { ...repo, state: 'open', per_page: 100 });
  const heads = [...new Set(open.map(pr => pr.head.sha))].sort();
  // Above the limit the hours take turns, so every PR is reached and the number of API calls stays bounded.
  const start = heads.length > SWEEP_LIMIT ? (Math.floor(now / 3600000) * SWEEP_LIMIT) % heads.length : 0;
  const turn = [...heads.slice(start), ...heads.slice(0, start)].slice(0, SWEEP_LIMIT);
  const workflows = loadWorkflows(workflowsDir);
  const wrong = [];
  for (const sha of turn) {
    try {
      const decision = await evaluateSha(github, repo, sha, workflows, open);
      if (!decision) continue;
      const { data } = await github.rest.repos.getCombinedStatusForRef({ ...repo, ref: sha, per_page: 100 });
      const posted = (data.statuses ?? []).find(status => status.context === CONTEXT);
      if (posted?.state !== decision.state || posted.description !== decision.description) wrong.push(sha);
    } catch (error) {
      core.info(`${sha} could not be read: ${error.message}`);
      wrong.push(sha);
    }
  }
  core.info(`${turn.length} of ${heads.length} heads read; to report: ${wrong.join(' ') || 'none'}`);
  return wrong;
}

module.exports = Object.assign(report, { CONTEXT, find, loadWorkflows });
