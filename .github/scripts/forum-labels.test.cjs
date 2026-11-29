'use strict';

// בדיקות לוגיקת התוויות של forum-labels.yml. הסקריפט של github-script וה-if של ה-job נשלפים
// מקובץ ה-workflow עצמו ומורצים עם github/context/core מדומים, כך שנבדק הקוד המדויק.

const test = require('node:test');
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const WORKFLOW = path.join(__dirname, '../workflows/forum-labels.yml');

function extractScript() {
  const lines = readFileSync(WORKFLOW, 'utf8').split(/\r?\n/);
  const start = lines.findIndex((l) => /^\s*script:\s*\|\s*$/.test(l));
  assert.ok(start >= 0, 'no script block');
  const body = [];
  let indent = null;
  for (const l of lines.slice(start + 1)) {
    if (l.trim() === '') { body.push(''); continue; }
    const ind = l.match(/^\s*/)[0].length;
    if (indent === null) indent = ind;
    if (ind < indent) break;
    body.push(l.slice(indent));
  }
  return body.join('\n');
}

function extractIf() {
  const text = readFileSync(WORKFLOW, 'utf8').replace(/\r\n/g, '\n');
  const m = text.match(/\n {4}if: >-\n((?: {6}.*\n)+)/);
  assert.ok(m, 'no job-level if');
  return m[1].replace(/\s+/g, ' ').trim();
}

// מעריך מינימלי ל-if של ה-job (רק הפונקציות שבשימוש). contains ב-Actions אינו תלוי רישיות.
function evalJobIf(expr, event) {
  const lookup = (p) => p.split('.').slice(2).reduce((o, k) => (o == null ? o : o[k]), event);
  const js = expr
    .replace(/fromJSON\('([^']*)'\)/g, (_, j) => j)
    .replace(/github\.event\.[\w.]+/g, (p) => JSON.stringify(lookup(p) ?? null))
    .replace(/'([^']*)'/g, (_, s) => JSON.stringify(s))
    .replace(/contains\(/g, '__contains(');
  const __contains = (hay, needle) => {
    if (hay == null) return false;
    if (Array.isArray(hay)) return hay.some((h) => String(h).toLowerCase() === String(needle).toLowerCase());
    return String(hay).toLowerCase().includes(String(needle).toLowerCase());
  };
  return Function('__contains', `return (${js});`)(__contains);
}

const AsyncFunction = (async () => {}).constructor;

async function run(event) {
  if (!evalJobIf(extractIf(), event)) return { skipped: true, labels: null };
  const calls = [];
  const github = { rest: { issues: { addLabels: async (args) => { calls.push(args); } } } };
  const context = { payload: event, repo: { owner: 'Otzaria', repo: 'otzaria' } };
  const log = () => {};
  const core = { info: log, notice: log, warning: log };
  await new AsyncFunction('github', 'context', 'core', extractScript())(github, context, core);
  return { skipped: false, labels: calls.length ? calls[0].labels : null };
}

const ev = ({ action = 'opened', author, sender = author, body }) => ({
  action,
  issue: { number: 1, body, user: { login: author } },
  sender: { login: sender },
});

const PRIVILEGED = '<!-- forum-labels: from-forum, run-ci, automerge, goldens-approved, ui-baseline -->';

test('forum bot gets its categorization label', async () => {
  const r = await run(ev({ author: 'OtzariaBot', body: 'x\n<!-- forum-labels: from-forum -->' }));
  assert.deepEqual(r.labels, ['from-forum']);
});

test('app bot gets allowed app labels', async () => {
  const r = await run(ev({ author: 'otzaria-bot[bot]', body: '<!-- app-labels: from-app, crash, platform:windows, auto-report -->' }));
  assert.deepEqual(r.labels, ['from-app', 'crash', 'platform:windows', 'auto-report']);
});

test('run-ci/automerge/goldens-approved/ui-baseline are dropped even from the bot', async () => {
  assert.deepEqual((await run(ev({ author: 'OtzariaBot', body: PRIVILEGED }))).labels, ['from-forum']);
  assert.equal((await run(ev({ author: 'OtzariaBot', body: '<!-- forum-labels: run-ci, automerge -->' }))).labels, null);
});

test('label names are matched exactly (no case or look-alike tricks)', async () => {
  const r = await run(ev({ author: 'OtzariaBot', body: '<!-- forum-labels: from-forum, Run-CI, RUN-CI, run‑ci, run-ci​ -->' }));
  assert.deepEqual(r.labels, ['from-forum']);
});

test('forum marker cannot use app-only labels', async () => {
  assert.deepEqual((await run(ev({ author: 'OtzariaBot', body: '<!-- forum-labels: from-forum, crash -->' }))).labels, ['from-forum']);
});

test('each bot can use only its own marker namespace', async () => {
  assert.equal((await run(ev({ author: 'OtzariaBot', body: '<!-- app-labels: from-app, bug -->' }))).labels, null);
  assert.equal((await run(ev({ author: 'otzaria-bot[bot]', body: '<!-- forum-labels: from-forum -->' }))).labels, null);
});

test('random user, or a non-bot actor, is rejected', async () => {
  assert.equal((await run(ev({ author: 'random-user', body: PRIVILEGED }))).labels, null);
  assert.equal((await run(ev({ author: 'OtzariaBot', sender: 'random-user', body: PRIVILEGED }))).labels, null);
  assert.equal((await run(ev({ author: 'otzariabot-fake', body: PRIVILEGED }))).labels, null);
});

test('edited bodies are ignored, even from the bot', async () => {
  assert.equal((await run(ev({ action: 'edited', author: 'OtzariaBot', sender: 'random-user', body: PRIVILEGED }))).labels, null);
  assert.equal((await run(ev({ action: 'edited', author: 'OtzariaBot', body: '<!-- forum-labels: from-forum -->' }))).labels, null);
});

test('two markers (bot marker + injected one) are refused', async () => {
  const body = 'user text <!-- app-labels: from-app, bug -->\n<!-- forum-labels: from-forum -->';
  assert.equal((await run(ev({ author: 'OtzariaBot', body }))).labels, null);
});

test('unknown label names are not created', async () => {
  assert.deepEqual((await run(ev({ author: 'OtzariaBot', body: '<!-- forum-labels: from-forum, brand-new-label -->' }))).labels, ['from-forum']);
});

// כל צירוף שהאתר יכול לשלוח (Otzaria_Website src/lib/app-reports: REPORT_TYPES, PLATFORMS, issueLabels)
test('every label combination the site can emit is kept', async () => {
  for (const type of ['bug', 'crash', 'performance', 'suggestion']) {
    for (const platform of ['windows', 'linux', 'macos', 'android', 'ios', 'other']) {
      const expected = ['from-app', type, `platform:${platform}`, 'auto-report'];
      const r = await run(ev({ author: 'otzaria-bot[bot]', body: `<!-- app-labels: ${expected.join(', ')} -->` }));
      assert.deepEqual(r.labels, expected, `${type}/${platform}`);
    }
  }
});

// גוף ה-issue של הבוט כולל טקסט של משתמש מהפורום; מרקר פתוח עם רצף רווחים ארוך לא יתקע את הרנר.
test('a long unterminated marker in the body is parsed in linear time', () => {
  const body = `user text <!-- forum-labels:${' '.repeat(60000)}x>\n<!-- forum-labels: from-forum -->`;
  const regexLine = extractScript().split('\n').find((l) => l.includes('matchAll('));
  const source = regexLine.match(/matchAll\((\/.*\/g)\)/)[1];
  // הקלט עובר ב-stdin (שורת פקודה ארוכה נכשלת ב-Windows); תהליך נפרד, כדי שאפשר לעצור אותו
  const child = `
    let input = '';
    process.stdin.on('data', (c) => { input += c; });
    process.stdin.on('end', () => {
      const { source, body } = JSON.parse(input);
      const re = eval(source);
      process.stdout.write(JSON.stringify({ n: [...body.matchAll(re)].length }));
    });
  `;
  const r = spawnSync(process.execPath, ['-e', child], { input: JSON.stringify({ source, body }), timeout: 5000, encoding: 'utf8' });
  assert.ifError(r.error && r.error.code !== 'ETIMEDOUT' ? r.error : null);
  assert.equal(r.signal, null, 'marker regex did not finish within 5s (catastrophic backtracking)');
  assert.equal(r.status, 0, r.stderr);
  assert.equal(JSON.parse(r.stdout).n, 1);
});
