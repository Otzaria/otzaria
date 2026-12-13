'use strict';

const { createHash } = require('node:crypto');

const CAMPAIGN_HOSTS = new Set(['syslab.sbs', 'sysslab.sbs', 'wincache.sbs']);
const UNTRUSTED = new Set(['NONE', 'FIRST_TIMER', 'FIRST_TIME_CONTRIBUTOR', 'CONTRIBUTOR']);
const DAY = 24 * 60 * 60 * 1000;
const COMMAND = /^(?:(?:iex|invoke-expression)\s*\(\s*(?:irm|iwr|invoke-restmethod|invoke-webrequest)\s+(.+)\s*\)|(?:irm|iwr|invoke-restmethod|invoke-webrequest)\s+(.+)\s*\|\s*(?:iex|invoke-expression))$/i;
const DIRECTIVE = /(?:^|[.!?]\s+)(?:(?:please\s+)?(?:open|launch|start)\s+(?:(?:a|an|the)\s+)?(?:windows\s+)?powershell\b[^.!?]{0,130}\b(?:paste|run|execute)\b[^.!?]{0,80}|(?:please\s+)?(?:paste|run|execute)\s+(?:this|the following|the command below)(?:\s+(?:command|line|in powershell))*)\s*[:.!]?$/i;
const ENCODED = /^(?:powershell|pwsh)(?:\.exe)?\s+(?:[a-z0-9-]+\s+){0,8}-enc(?:odedcommand)?\s+[a-z0-9+/]{20,}={0,2}$/i;
const ENGLISH_REPORT = /\b(?:do not|don['’]t|never)\s+(?:run|paste|execute)\b|\b(?:malicious|malware|phishing|scam|spam|quoted|proof.of.concept|forensics|for reference|for illustration|reproduction steps|posted this command|reporting this)\b/i;
const HEBREW_REPORT = /זהירות|אזהרה|דיווח|ציטוט|ספאם|נוזקה|וירוס|זדוני|חשוד|אל\s+תריצו|לא\s+להריץ|הבוט\s+פרסם/;
const QUOTED_MARKUP = /(?:^|\n)\s*(?:>|~{3}|-{3}|\*{3})|<!--|<\/?(?:blockquote|details|pre)\b/i;

function formatLiteral(value) {
  const formatted = /^\(\s*"([a-z0-9.:/{}_-]{1,160})"\s+-f\s+((?:"[a-z0-9.:/_-]{1,40}"\s*,\s*){0,7}"[a-z0-9.:/_-]{1,40}")\s*\)$/i.exec(value);
  if (!formatted) return value.replace(/^(["'])(.*)\1$/, '$2');
  const args = [...formatted[2].matchAll(/"([^"]+)"/g)].map((arg) => arg[1]);
  return formatted[1].replace(/\{([0-7])\}/g, (placeholder, index) => args[index] ?? placeholder);
}

function commandHost(line) {
  if (line.length > 500) return null;
  const match = COMMAND.exec(line);
  if (!match) return null;
  const value = formatLiteral((match[1] ?? match[2]).trim());
  // Parse literal destinations only. No evaluation, expansion, or network access.
  const destination = /^(?:https?:\/\/)?([a-z0-9](?:[a-z0-9.-]{0,251}[a-z0-9])?\.[a-z]{2,63})(?:\/[a-z0-9._~/%?=&+#-]*)?$/i.exec(value);
  return destination?.[1].toLowerCase() ?? null;
}

function classify(body, hosts = CAMPAIGN_HOSTS) {
  if (typeof body !== 'string' || body.length > 65536) return null;
  if (ENGLISH_REPORT.test(body) || HEBREW_REPORT.test(body) || QUOTED_MARKUP.test(body)) return null;
  const lines = body.replace(/\r\n/g, '\n').split('\n');
  let inFence = false;
  let solicitation = false;
  let fenceSolicitation = false;
  let seen = null;
  let encoded = false;
  for (const raw of lines) {
    const line = raw.trim();
    if (!line) continue;
    if (/^(?: {4}|\t)/.test(raw)) {
      solicitation = false;
      continue;
    }
    if (/^`{3,}/.test(line)) {
      if (inFence && !/^`{3}$/.test(line)) return null;
      if (!inFence && !/^`{3}(?:powershell|pwsh|ps1)?$/i.test(line)) return null;
      fenceSolicitation = !inFence && solicitation;
      inFence = !inFence;
      solicitation = false;
      continue;
    }
    encoded ||= line.length <= 2000 && ENCODED.test(line);
    const host = commandHost(line);
    if (host) {
      if (solicitation || fenceSolicitation) {
        if (seen) return null;
        seen = hosts.has(host) ? 'campaign' : 'directive';
      }
      fenceSolicitation = false;
    } else if (inFence && fenceSolicitation) {
      fenceSolicitation = false;
    }
    solicitation = !inFence && DIRECTIVE.test(line);
  }
  return inFence ? null : seen ?? (encoded ? 'encoded' : null);
}

const usableUser = (user) => user?.type === 'User' && Number.isSafeInteger(user.id) && user.id > 0 &&
  typeof user.login === 'string' && /^[a-z0-9](?:[a-z0-9-]{0,38})$/i.test(user.login) && user.login.toLowerCase() !== 'ghost';
const sameUser = (left, right) => usableUser(left) && usableUser(right) && left.id === right.id &&
  left.login.toLowerCase() === right.login.toLowerCase();
const hasId = (id) => Number.isSafeInteger(id) && id > 0;
const sameTime = (left, right) => typeof left === 'string' && typeof right === 'string' &&
  Number.isFinite(Date.parse(left)) && Date.parse(left) === Date.parse(right);
const fingerprint = (value) => createHash('sha256').update(value).digest('hex');

const COMMENT_FIELDS = `
  fragment ModerationComment on IssueComment {
    id
    fullDatabaseId
    body
    createdAt
    updatedAt
    lastEditedAt
    isMinimized
    viewerCanMinimize
    url
    authorAssociation
    author { __typename login ... on User { databaseId } }
    editor { __typename login ... on User { databaseId } }
    repository { nameWithOwner }
    issue { number }
    pullRequest { number }
  }
`;
const READ_COMMENTS = `
  query ModerationComments($ids: [ID!]!) {
    nodes(ids: $ids) { __typename ...ModerationComment }
  }
  ${COMMENT_FIELDS}
`;

function identify(context, hosts) {
  const { action, comment, issue, sender, changes } = context.payload;
  const isComment = context.eventName === 'issue_comment';
  if (!isComment && context.eventName !== 'issues') return null;
  const item = isComment ? comment : issue;
  const accepted = isComment ? 'created' : 'opened';
  if (action !== accepted && action !== 'edited') return null;
  if (!hasId(issue?.number) || !hasId(item?.id) || !UNTRUSTED.has(item.author_association)) return null;
  if (!sameUser(item.user, sender)) return null;
  const kind = classify(item.body, hosts);
  if (!kind) return null;
  if (action === 'edited') {
    const before = changes?.body?.from;
    if (typeof before !== 'string' || before === item.body) return null;
  }
  return { item, source: issue, isComment, original: action === 'created', kind };
}

function expectedUrl(context, source, id) {
  const type = source.pull_request ? 'pull' : 'issues';
  const { owner, repo } = context.repo;
  return `${context.serverUrl}/${owner}/${repo}/${type}/${source.number}${id ? `#issuecomment-${id}` : ''}`;
}

function graphUser(actor) {
  return { id: actor?.databaseId, login: actor?.login, type: actor?.__typename };
}

function freshComment(context, comment, rest, source, requireUnedited = false) {
  const number = (comment?.pullRequest ?? comment?.issue)?.number;
  const { owner, repo } = context.repo;
  return comment?.__typename === 'IssueComment' && comment.id === rest.node_id &&
    String(comment.fullDatabaseId) === String(rest.id) && sameUser(graphUser(comment.author), rest.user) &&
    UNTRUSTED.has(comment.authorAssociation) && comment.repository?.nameWithOwner === `${owner}/${repo}` &&
    number === source.number && comment.url === expectedUrl(context, source, rest.id) &&
    sameTime(comment.createdAt, rest.created_at) &&
    (requireUnedited ? comment.lastEditedAt === null : sameTime(comment.updatedAt, rest.updated_at)) &&
    typeof comment.body === 'string' && typeof rest.body === 'string' && fingerprint(comment.body) === fingerprint(rest.body);
}

async function readComments(github, ids) {
  return (await github.graphql(READ_COMMENTS, { ids })).nodes;
}

function isMissing(error) {
  return error.status === 404 || error.status === 410 ||
    (Array.isArray(error.errors) && error.errors.length > 0 && error.errors.every((entry) => entry.type === 'NOT_FOUND'));
}

async function quarantine(github, context, core, hosts = CAMPAIGN_HOSTS) {
  const event = identify(context, hosts);
  if (!event) return;
  const { item, source, isComment, kind } = event;
  const url = expectedUrl(context, source, isComment ? item.id : null);
  if (!isComment || kind !== 'campaign') {
    core.notice(`Moderation review requested (${kind}): ${url}`);
    await core.summary.addLink(`Review ${isComment ? 'comment' : 'issue'} (${kind})`, url).write();
    return;
  }
  if (typeof item.node_id !== 'string' || !item.node_id) return;
  let current;
  try {
    [current] = await readComments(github, [item.node_id]);
  } catch (error) {
    if (isMissing(error)) {
      core.notice(`Comment ${item.id} is unavailable; no moderation action.`);
      return;
    }
    throw error;
  }
  if (!freshComment(context, current, item, source) || current.isMinimized) return;
  const expectedEditor = event.original
    ? current.lastEditedAt === null
    : sameUser(graphUser(current.editor), item.user) && sameTime(current.lastEditedAt, item.updated_at);
  if (!expectedEditor) return;
  if (!current.viewerCanMinimize) {
    throw new Error(`GitHub token cannot minimize comment ${item.id}.`);
  }
  let result;
  try {
    result = await github.graphql(`
      mutation HideCommand($id: ID!) {
        minimizeComment(input: { subjectId: $id, classifier: SPAM }) {
          minimizedComment { isMinimized }
        }
      }
    `, { id: current.id });
  } catch (error) {
    if (isMissing(error)) {
      core.notice(`Comment ${item.id} disappeared before moderation.`);
      return;
    }
    throw error;
  }
  if (!result.minimizeComment?.minimizedComment?.isMinimized) {
    throw new Error(`GitHub did not minimize comment ${item.id}.`);
  }
  core.notice(`Minimized comment ${item.id} for moderation review: ${url}`);
}

function priorSource(context, item) {
  if (!hasId(item?.id) || typeof item.node_id !== 'string' || !item.node_id) return null;
  const { owner, repo } = context.repo;
  const issuePrefix = `${context.apiUrl}/repos/${owner}/${repo}/issues/`;
  if (!item.issue_url?.startsWith(issuePrefix)) return null;
  const suffix = item.issue_url.slice(issuePrefix.length);
  if (!/^[1-9][0-9]*$/.test(suffix) || !hasId(Number(suffix))) return null;
  const source = { number: Number(suffix) };
  const pullSource = { ...source, pull_request: true };
  if (item.html_url === expectedUrl(context, source, item.id)) return source;
  if (item.html_url === expectedUrl(context, pullSource, item.id)) return pullSource;
  return null;
}

async function repeatCampaign(github, context, core, hosts = CAMPAIGN_HOSTS, now = Date.now()) {
  const event = identify(context, hosts);
  if (!event?.isComment || !event.original || event.kind !== 'campaign') return null;
  const { item, source } = event;
  if (typeof item.node_id !== 'string' || !item.node_id ||
      item.html_url !== expectedUrl(context, source, item.id)) return null;
  const currentTime = Date.parse(item.created_at);
  if (!Number.isFinite(currentTime) || currentTime > now || currentTime <= now - DAY) return null;

  let checked;
  for (let page = 1; page <= 2; page += 1) {
    const { data } = await github.rest.issues.listCommentsForRepo({
      ...context.repo, sort: 'created', direction: 'desc', since: new Date(now - DAY).toISOString(),
      per_page: 100, page,
    });
    const candidates = data.flatMap((prior) => {
      const previousTime = Date.parse(prior.created_at);
      if (!(previousTime > now - DAY && previousTime <= currentTime) ||
          !sameUser(prior.user, item.user) || !UNTRUSTED.has(prior.author_association) ||
          classify(prior.body, hosts) !== 'campaign') return [];
      const previous = priorSource(context, prior);
      if (!previous || prior.id === item.id || previous.number === source.number ||
          (previousTime === currentTime && prior.id > item.id)) return [];
      return [{ prior, previous }];
    }).slice(0, 99);
    if (candidates.length > 0) {
      let records;
      try {
        records = await readComments(github, [item.node_id, ...candidates.map(({ prior }) => prior.node_id)]);
      } catch (error) {
        if (isMissing(error)) {
          core.notice(`Comments for candidate ${item.user.id} changed or disappeared; no block.`);
          return null;
        }
        throw error;
      }
      const [current, ...previousRecords] = records;
      if (!freshComment(context, current, item, source, true)) {
        core.notice(`Current comment ${item.id} changed or was edited; no block.`);
        return null;
      }
      checked = candidates.find(({ prior, previous }, index) => {
        const record = previousRecords[index];
        return freshComment(context, record, prior, previous, true);
      });
      if (checked) break;
    }
    if (data.length < 100) break;
  }

  if (!checked) return null;
  const user = await verifyUser(github, context, core, item.user);
  if (!user) return null;
  core.notice(`Confirmed two unedited campaign comments by user ID ${user.id}: ${item.html_url} and ${checked.prior.html_url}`);
  return user;
}

async function verifyUser(github, context, core, expected) {
  try {
    const { data: user } = await github.request('GET /user/{account_id}', { account_id: expected.id });
    if (!sameUser(user, expected)) {
      core.notice(`Identity changed for user ID ${expected.id}; no block.`);
      return null;
    }
    const { data } = await github.rest.repos.getCollaboratorPermissionLevel({
      ...context.repo, username: user.login,
    });
    if (!['none', 'read'].includes(data.permission) ||
        !['none', 'read'].includes(data.role_name) || (data.user && !sameUser(data.user, user))) {
      core.notice(`Repository permission protects user ID ${expected.id}; no block.`);
      return null;
    }
    return { id: user.id, login: user.login, type: user.type };
  } catch (error) {
    if (isMissing(error)) {
      core.notice(`Identity or repository permission is unavailable for user ID ${expected.id}; no block.`);
      return null;
    }
    throw error;
  }
}

async function blockCandidate(github, orgClient, context, core, expected, hosts = CAMPAIGN_HOSTS, now = Date.now()) {
  if (!usableUser(expected)) return;
  const user = await verifyUser(github, context, core, expected);
  if (!user) return;
  const params = { org: context.repo.owner, username: user.login };
  try {
    await orgClient.rest.orgs.checkBlockedUser(params);
    core.notice(`User ID ${user.id} is already blocked in ${params.org}.`);
    return;
  } catch (error) {
    if (error.status !== 404) throw error;
  }
  const confirmed = await repeatCampaign(github, context, core, hosts, now);
  if (!sameUser(confirmed, user)) {
    core.notice(`Campaign evidence changed for user ID ${user.id}; no block.`);
    return;
  }
  await orgClient.rest.orgs.blockUser(params);
  core.notice(`Blocked user ID ${user.id} in ${params.org}.`);
}

module.exports = { classify, quarantine, repeatCampaign, blockCandidate };
