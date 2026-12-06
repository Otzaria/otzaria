'use strict';

// Posts the commit status "CI required" on the head of a PR: the one check a merge into
// dev depends on. "CI result" is skipped without run-ci, and GitHub counts a skipped check
// as passing, so it cannot be required by itself. Which checks this PR must pass, and
// how their results combine, is decided in ci-required-policy.cjs:
//   success - every check required for this change passed on this exact commit;
//   pending - a required check has not run (or was skipped or cancelled), or still runs;
//   failure - a job failed on this commit and did not pass since.
// A status belongs to one SHA, so a new push starts without it ("expected").

const fs = require('node:fs');
const path = require('node:path');
const policy = require('./ci-required-policy.cjs');

const { CONTEXT } = policy;

function loadWorkflows(dir) {
  return fs.readdirSync(dir).filter(file => /\.ya?ml$/.test(file)).sort()
    .map(file => policy.parseWorkflow(fs.readFileSync(path.join(dir, file), 'utf8'), file));
}

async function pullRequestsFor(github, owner, repo, run, repoId) {
  const numbers = (run.pull_requests ?? [])
    .filter(pr => pr.base?.repo?.id === repoId)
    .map(pr => pr.number);
  if (numbers.length) return numbers;
  // A fork's run has no pull_requests; look the PR up by its head branch.
  const head = `${run.head_repository?.owner?.login}:${run.head_branch}`;
  const prs = await github.paginate(github.rest.pulls.list, { owner, repo, state: 'open', head, per_page: 100 });
  return prs.map(pr => pr.number);
}

// The hourly sweep (and a manual run without a number): open PRs whose head has no successful
// "CI required" status. A lost or late workflow_run event leaves such a PR pending for good otherwise.
// One page of the most recently updated PRs, so the sweep costs a bounded number of API calls.
const SWEEP_LIMIT = 40;
async function unsettledPullRequests(github, owner, repo) {
  const { data: open } = await github.rest.pulls.list({ owner, repo, state: 'open', sort: 'updated', direction: 'desc', per_page: 100 });
  const numbers = [];
  for (const pr of open) {
    if (numbers.length >= SWEEP_LIMIT) break;
    const { data } = await github.rest.repos.getCombinedStatusForRef({ owner, repo, ref: pr.head.sha, per_page: 100 });
    const own = (data.statuses ?? []).find(status => status.context === CONTEXT);
    if (own?.state !== 'success') numbers.push(pr.number);
  }
  return numbers;
}

// Everything the policy needs about the PR's current head, in four paginated reads.
async function evaluatePr(github, owner, repo, pr, workflows) {
  const headSha = pr.head.sha;
  const runs = (await github.paginate(github.rest.actions.listWorkflowRunsForRepo,
    { owner, repo, head_sha: headSha, event: 'pull_request', per_page: 100 }))
    // The API filters by SHA and event; a run of another commit or event (a release or version-bump
    // run on the same branch, a push) never counts, whatever the API returned.
    .filter(run => run.head_sha === headSha && (run.event ?? 'pull_request') === 'pull_request');
  // filter=all keeps earlier attempts: a failure is cleared only by the same job passing later.
  const checks = (await github.paginate(github.rest.checks.listForRef,
    { owner, repo, ref: headSha, filter: 'all', per_page: 100 }))
    .map(check => ({ id: check.id, name: check.name, status: check.status, conclusion: check.conclusion,
      suite: check.check_suite?.id }));
  let files = [];
  let filesComplete = false;
  try {
    files = await github.paginate(github.rest.pulls.listFiles, { owner, repo, pull_number: pr.number, per_page: 100 });
    filesComplete = files.length === pr.changed_files;
  } catch (error) {
    files = [];
  }
  const labels = (pr.labels ?? []).map(label => label.name);
  const { change, required } = policy.requiredChecks({ workflows, baseRef: pr.base.ref, files, filesComplete, labels });
  const result = policy.evaluate({ change, required, runs, checks });
  const flutter = runs.filter(run => run.path === '.github/workflows/flutter_tests.yml')
    .reduce((a, b) => (!a || b.run_number > a.run_number ? b : a), null);
  return { headSha, change, result, targetUrl: flutter?.html_url };
}

// pull_request_target (opened, synchronize, labeled, ...): the PR of the event.
// workflow_run of a PR check: the open PR(s) of that run. schedule and workflow_dispatch: the PR
// number that was typed, or the open PRs without a successful status. Each run reads the current
// head, so a late event cannot overwrite a newer result, and statuses never move between SHAs.
async function report({ github, context, core, workflowsDir = '.github/workflows' }) {
  const { owner, repo } = context.repo;
  let numbers;
  if (context.payload.pull_request) {
    numbers = [context.payload.pull_request.number];
  } else if (!context.payload.workflow_run) {
    const typed = String(context.payload.inputs?.pr ?? '').trim();
    if (typed && !/^[1-9][0-9]{0,8}$/.test(typed)) throw new Error(`Not a pull request number: ${typed}`);
    numbers = typed ? [Number(typed)] : await unsettledPullRequests(github, owner, repo);
    core.info(`Evaluating: ${numbers.length ? numbers.map(number => `#${number}`).join(' ') : 'nothing to do'}`);
  } else {
    const run = context.payload.workflow_run;
    numbers = await pullRequestsFor(github, owner, repo, run, context.payload.repository.id);
    if (!numbers.length) {
      core.info(`No open pull request for ${run.head_branch}`);
      return;
    }
  }
  const workflows = loadWorkflows(workflowsDir);
  for (const number of numbers) {
    const { data: pr } = await github.rest.pulls.get({ owner, repo, pull_number: number });
    if (pr.state !== 'open') continue;
    const { headSha, change, result, targetUrl } = await evaluatePr(github, owner, repo, pr, workflows);
    core.info(`#${number} ${headSha}: ${result.state} (${result.description})`);
    core.info(`docs only: ${change.docsOnly}; extended required: ${change.extended}` +
      (change.extendedPaths.length ? ` (${change.extendedPaths.map(hit => hit.path).join(', ')})` : '') +
      `; run-ci: ${change.runCi}`);
    for (const row of result.rows) {
      core.info(`  ${row.state.padEnd(12)} ${row.workflow}${row.job ? ` / ${row.job}` : ''}: ${row.reason}${row.note ? ` - ${row.note}` : ''}`);
    }
    await github.rest.repos.createCommitStatus({
      owner, repo, sha: headSha, context: CONTEXT, state: result.state,
      description: result.description, target_url: targetUrl,
    });
  }
}

module.exports = Object.assign(report, { CONTEXT, evaluatePr, loadWorkflows, pullRequestsFor, unsettledPullRequests });
