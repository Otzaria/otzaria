'use strict';

// Which workflow runs on a commit are evidence for one PR. GitHub finds runs by head SHA, but a
// pull_request run tests the merge of that head into the base its PR had when the run was created,
// and two PRs, or one PR before and after a base change, can share a head. A run counts when:
//   1. it is a pull_request run of this head, from the PR's own branch;
//   2. it belongs to this PR. A run that calls ci_gate.yml names its merge ref (refs/pull/N/merge);
//      for any other run, no other PR of the same branch was open when it was created;
//   3. it was created after the PR last changed its base, or the base branch was rewritten. A rerun
//      keeps the merge ref of its first attempt, so it does not help; a push or reopening does.
// Whatever is missing or in doubt does not count.
// The base may move on after the run. automerge merges a head that contains the current base (the
// merge that was tested has the head's own content), or one that shares no changed file with dev.

const BASE_CHANGES = new Set(['base_ref_changed', 'automatic_base_change_succeeded', 'base_ref_force_pushed']);
const FAILED = new Set(['failure', 'timed_out', 'startup_failure']);

const time = value => (value ? Date.parse(value) : NaN);
const latest = (a, b) => (b > a ? b : a);

// The PRs that the run itself names.
const namedPullRequests = run => (run.referenced_workflows ?? [])
  .map(workflow => workflow.ref?.match(/^refs\/pull\/(\d+)\/merge$/)?.[1]).filter(Boolean).map(Number);

// { counts } or { counts: false, why, unclear }. why: null when the run is plainly another PR's.
function attributeRun(run, { pr, siblings, baseSince }) {
  const other = { counts: false, why: null };
  if (run.head_sha !== pr.head.sha || run.event !== 'pull_request') return other;
  const named = namedPullRequests(run);
  if (named.some(number => number !== pr.number)) return other;
  const created = time(run.created_at);
  if (!named.length) {
    if (!pr.head.repo || run.head_repository?.id !== pr.head.repo.id || run.head_branch !== pr.head.ref) return other;
    if (created < time(pr.created_at)) return other;
    const rival = siblings.find(sibling => sibling.number !== pr.number &&
      !(created < time(sibling.created_at) || created > time(sibling.closed_at)));
    if (rival) return { counts: false, unclear: true, why: `may have run for #${rival.number}, from the same branch; close one of the PRs and push` };
  }
  if (!(created > baseSince)) return { counts: false, why: 'must run again for this base; push or reopen the PR' };
  return { counts: true };
}

// pr: the PR; siblings: every PR, open or closed, from the same branch; events: the issue events of the PR.
function attributeRuns({ pr, siblings = [], events = [], runs }) {
  const baseSince = events.filter(event => BASE_CHANGES.has(event.event)).map(event => time(event.created_at)).reduce(latest, -Infinity);
  const own = [];
  const rejected = new Map();
  const unclear = [];
  for (const run of runs) {
    const { counts, why, unclear: doubtful } = attributeRun(run, { pr, siblings, baseSince });
    if (counts) own.push(run);
    else if (why) rejected.set(run.path, why);
    if (doubtful && FAILED.has(run.conclusion)) unclear.push(`${run.name} failed, but ${why}`);
  }
  return { runs: own, rejected, unclear };
}

module.exports = { attributeRuns };
