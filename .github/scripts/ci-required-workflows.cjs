'use strict';

// Reads the workflow files for the policy of "CI required": when a workflow runs on a PR, and
// exactly which check runs it leaves behind there. Every job becomes a list of legs, one per
// combination of its matrix (include and exclude too), each with the check name GitHub gives it.
// Handles the YAML forms used in .github/workflows; ci-required-workflows.test.cjs fails on a
// workflow with a pull_request trigger that this file cannot read completely.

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

// --- YAML ---------------------------------------------------------------------------------

function unquote(value) {
  const trimmed = value.trim();
  if (/^'.*'$/.test(trimmed)) return trimmed.slice(1, -1).replace(/''/g, "'");
  return /^".*"$/.test(trimmed) ? trimmed.slice(1, -1) : trimmed;
}

const stripComment = value => value.replace(/^((?:'[^']*'|"[^"]*"|[^'"#]|(?<=\S)#)*?)\s+#.*$/, '$1').trim();

// The entries of a flow list or map, split at commas outside quotes and brackets.
function flowEntries(value) {
  const entries = [];
  let depth = 0;
  let quote = null;
  let current = '';
  for (const char of value.trim().slice(1, -1)) {
    if (quote) { if (char === quote) quote = null; } else if (char === "'" || char === '"') quote = char;
    else if ('[{'.includes(char)) depth++;
    else if (']}'.includes(char)) depth--;
    if (char === ',' && !depth && !quote) { entries.push(current); current = ''; } else current += char;
  }
  return [...entries, current].map(entry => entry.trim()).filter(Boolean);
}

function flowMap(value) {
  return Object.fromEntries(flowEntries(value).map(entry => {
    const [, key, item] = entry.match(/^([\w-]+):\s*(.*)$/) ?? [];
    return [key, unquote(item ?? '')];
  }));
}

function inlineList(value) {
  const trimmed = value.trim();
  if (!trimmed.startsWith('[')) return trimmed ? [unquote(trimmed)] : null;
  return flowEntries(trimmed.slice(0, trimmed.lastIndexOf(']') + 1)).map(unquote);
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
  const inline = inlineList(stripComment(value));
  if (inline) return inline;
  const items = [];
  const parent = indentOf(lines[index]);
  for (let i = index + 1; i < lines.length && indentOf(lines[i]) > parent; i++) {
    const match = lines[i].match(/^\s*-\s*(.+?)\s*$/);
    if (match) items.push(unquote(stripComment(match[1])));
  }
  return items;
}

// A block list of maps ("- key: value" with the other keys below it, or "- { key: value }").
function mapsValue(lines, index) {
  const items = [];
  const parent = indentOf(lines[index]);
  for (let i = index + 1; i < lines.length && indentOf(lines[i]) > parent; i++) {
    const start = lines[i].match(/^\s*-\s*(.+)$/);
    if (start && start[1].startsWith('{')) { items.push(flowMap(stripComment(start[1]))); continue; }
    if (start) items.push({});
    const pair = (start ? start[1] : lines[i].trim()).match(/^([\w-]+):\s*(.*)$/);
    if (!pair || !items.length) return null;
    items.at(-1)[pair[1]] = unquote(stripComment(pair[2]));
  }
  return items;
}

// A scalar, joined when it is folded over several lines (if: >-).
function scalarValue(lines, [, value, index]) {
  if (!/^[>|][+-]?\s*$/.test(value)) return stripComment(value);
  const parent = indentOf(lines[index]);
  const body = [];
  for (let i = index + 1; i < lines.length && indentOf(lines[i]) > parent; i++) body.push(lines[i].trim());
  return body.join(' ');
}

// --- expressions --------------------------------------------------------------------------

// The value of a ${{ }} expression in a pull_request run whose run-ci gate is open, or UNKNOWN when
// it depends on what a job finds out while it runs.
const UNKNOWN = Symbol('unknown');

function evaluateExpression(source, { gates = new Set(), matrix = {} } = {}) {
  const text = source.trim().replace(/^\$\{\{([\s\S]*)\}\}$/, '$1');
  const tokens = text.match(/'(?:[^']|'')*'|&&|\|\||==|!=|[!(),]|[\w.*-]+/g) ?? [];
  if (tokens.join('') !== text.replace(/'(?:[^']|'')*'|\s+/g, match => (match.startsWith("'") ? match : ''))) return UNKNOWN;
  let at = 0;
  const take = token => (tokens[at] === token ? (at++, true) : false);
  const known = value => value !== UNKNOWN;
  const equal = (a, b) => (known(a) && known(b) ? String(a ?? '').toLowerCase() === String(b ?? '').toLowerCase() : UNKNOWN);
  const negate = value => (known(value) ? !value : UNKNOWN);
  const call = (name, args) => {
    if (name === 'always' || name === 'success') return true;
    if (name === 'cancelled' || name === 'failure') return false;
    if (name === 'fromJSON' && typeof args[0] === 'string') { try { return JSON.parse(args[0]); } catch { return UNKNOWN; } }
    return UNKNOWN;
  };
  const context = name => {
    if (name === 'true' || name === 'false') return name === 'true';
    if (/^\d+$/.test(name)) return name;
    if (name === 'github.event_name') return 'pull_request';
    if (name.startsWith('inputs.')) return null; // only workflow_dispatch and workflow_call have inputs
    const key = name.match(/^matrix\.([\w-]+)$/)?.[1];
    if (key) return matrix[key] ?? null;
    const gate = name.match(/^needs\.([\w-]+)\.outputs\.run$/);
    return gate && gates.has(gate[1]) ? 'true' : UNKNOWN;
  };
  function primary() {
    if (take('!')) return negate(primary());
    if (take('(')) { const value = either(); at++; return value; }
    const token = tokens[at++];
    if (token === undefined) return UNKNOWN;
    if (token.startsWith("'")) return token.slice(1, -1).replace(/''/g, "'");
    if (!take('(')) return context(token);
    const args = [];
    while (at < tokens.length && !take(')')) { args.push(either()); take(','); }
    return call(token, args);
  }
  function comparison() {
    const left = primary();
    if (take('==')) return equal(left, primary());
    if (take('!=')) return negate(equal(left, primary()));
    return left;
  }
  // As in GitHub, && and || give one of their operands. A known side decides where it can.
  function both() {
    let left = comparison();
    while (take('&&')) {
      const right = comparison();
      if (known(left)) left = left ? right : left;
      else if (known(right) && !right) left = right;
    }
    return left;
  }
  function either() {
    let left = both();
    while (take('||')) {
      const right = both();
      if (known(left)) left = left || right;
      else if (known(right) && right) left = right;
    }
    return left;
  }
  const value = either();
  return at === tokens.length ? value : UNKNOWN;
}

// --- jobs ---------------------------------------------------------------------------------

// The combinations of a matrix, as GitHub builds them, or null when they are not known from the file.
function matrixLegs(lines, index) {
  const dimensions = [];
  let include = [];
  let exclude = [];
  for (const entry of children(lines, index)) {
    const [key, value] = entry;
    let list;
    if (value.startsWith('${{')) list = evaluateExpression(stripComment(value));
    else if (key === 'include' || key === 'exclude') list = value ? inlineList(stripComment(value))?.map(flowMap) : mapsValue(lines, entry[2]);
    else list = listValue(lines, entry);
    if (!Array.isArray(list)) return null;
    if (key === 'include') include = list;
    else if (key === 'exclude') exclude = list;
    else dimensions.push([key, list]);
  }
  let legs = dimensions.length ? [{}] : [];
  for (const [key, values] of dimensions) legs = legs.flatMap(leg => values.map(value => ({ ...leg, [key]: value })));
  const has = (leg, entry) => Object.entries(entry).every(([key, value]) => String(leg[key]) === String(value));
  legs = legs.filter(leg => !exclude.some(entry => has(leg, entry)));
  const originals = legs.map(leg => ({ ...leg }));
  for (const entry of include) {
    // An include entry extends the combinations it does not contradict, and is a leg of its own when there are none.
    const own = Object.fromEntries(Object.entries(entry).filter(([key]) => dimensions.some(([name]) => name === key)));
    const extended = originals.map((leg, i) => (has(leg, own) ? i : -1)).filter(i => i >= 0);
    for (const i of extended) Object.assign(legs[i], entry);
    if (!extended.length) legs.push({ ...entry });
  }
  return legs;
}

// The check run name of a job in one matrix leg. GitHub leaves the ${{ }} of a skipped matrix job as it is.
function legName(job, leg, gates) {
  if (!job.named) return leg ? `${job.id} (${Object.values(leg).join(', ')})` : job.id;
  let resolved = true;
  const name = job.name.replace(/\$\{\{[^}]*\}\}/g, expression => {
    const value = evaluateExpression(expression, { gates, matrix: leg ?? {} });
    if (value === UNKNOWN) resolved = false;
    return String(value ?? '');
  });
  return resolved ? name : null;
}

// Each job, with:
//   gated - it waits for the run-ci gate (needs a job that calls ci_gate.yml, directly or through other jobs);
//   runs  - with the gate open: 'always', 'never' on a PR, or 'sometimes' (a job before it decides);
//   legs  - the names of its check runs, null when they are not known from the file.
function parseJobs(lines) {
  const jobsIndex = lines.findIndex(line => /^jobs:\s*$/.test(line));
  if (jobsIndex < 0) return [];
  const jobs = children(lines, jobsIndex).map(([id, , index]) => {
    const props = children(lines, index);
    const prop = key => props.find(([name]) => name === key);
    const strategy = prop('strategy');
    const calls = prop('uses') ? unquote(stripComment(prop('uses')[1])) : null;
    return {
      id,
      named: Boolean(prop('name')),
      name: prop('name') ? unquote(stripComment(prop('name')[1])) : id,
      needs: prop('needs') ? listValue(lines, prop('needs')) : [],
      condition: prop('if') ? scalarValue(lines, prop('if')) : null,
      informational: Boolean(prop('continue-on-error')) && stripComment(prop('continue-on-error')[1]) === 'true',
      calls,
      isGate: /(^|\/)ci_gate\.yml$/.test(calls ?? ''),
      matrix: strategy && children(lines, strategy[2]).find(([name]) => name === 'matrix'),
    };
  });
  const gates = new Set(jobs.filter(job => job.isGate).map(job => job.id));
  const waiting = new Set(gates);
  const runs = new Map(jobs.map(job => {
    const value = job.condition === null ? true : evaluateExpression(job.condition, { gates });
    return [job.id, value === UNKNOWN ? 'sometimes' : value ? 'always' : 'never'];
  }));
  const ignoresNeeds = job => /(always|cancelled|failure)\(\)/.test(job.condition ?? '');
  for (let changed = true; changed;) {
    changed = false;
    for (const job of jobs) {
      if (!waiting.has(job.id) && job.needs.some(need => waiting.has(need))) { waiting.add(job.id); changed = true; }
      // A job is skipped when a job it needs was skipped, unless its condition asks for !cancelled() or always().
      const before = job.needs.map(need => runs.get(need));
      const inherited = ignoresNeeds(job) ? null : before.includes('never') ? 'never' : before.includes('sometimes') ? 'sometimes' : null;
      if (inherited && runs.get(job.id) !== 'never' && runs.get(job.id) !== inherited) { runs.set(job.id, inherited); changed = true; }
    }
  }
  return jobs.map(({ matrix, ...job }) => {
    const combinations = matrix ? matrixLegs(lines, matrix[2]) : [null];
    const legs = job.calls ? null : combinations?.map(leg => legName(job, leg, gates));
    return { ...job, gated: waiting.has(job.id) && !job.isGate, runs: runs.get(job.id), legs: legs && !legs.includes(null) ? legs : null };
  });
}

// Anything but the block and inline forms of the trigger counts as "no pull_request trigger".
function parseWorkflow(text, file) {
  const lines = text.replace(/\r\n/g, '\n').split('\n').filter(line => line.trim() && !line.trim().startsWith('#'));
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
  const jobs = parseJobs(lines);
  return {
    file: `.github/workflows/${file.replace(/^.*[\\/]/, '')}`,
    name: name ? unquote(name[1]) : file,
    pullRequest,
    gated: jobs.some(job => job.isGate),
    jobs,
  };
}

module.exports = { UNKNOWN, evaluateExpression, globToRegExp, matchesFilters, parseWorkflow };
