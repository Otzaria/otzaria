'use strict';

const assert = require('node:assert/strict');
const { readdirSync, readFileSync } = require('node:fs');
const path = require('node:path');
const test = require('node:test');

const workflows = path.join(__dirname, '../workflows');
const expected = {
  'auto-draft-failed-ci.yml': ['actions: write', 'contents: write', 'pull-requests: write'],
  'automerge.yml': [
    'actions: read', 'checks: read', 'contents: write',
    'pull-requests: write', 'statuses: read', 'workflows: write',
  ],
  'ci_failure.yml': ['actions: write'],
  'dev_health.yml': [
    'actions: read', 'contents: write', 'issues: write', 'pull-requests: write', 'workflows: write',
  ],
  'malicious-commands.yml': ['organization-user-blocking: write'],
  'pr_labels.yml': ['actions: write', 'pull-requests: read'],
};

test('Bot tokens request only the permissions each workflow needs', () => {
  const issuers = readdirSync(workflows).filter((file) => /\.ya?ml$/.test(file)).filter((file) =>
    readFileSync(path.join(workflows, file), 'utf8').includes('secrets.BOT_APP_PRIVATE_KEY'));
  assert.deepEqual(issuers.sort(), Object.keys(expected).sort());

  for (const file of issuers) {
    const workflow = readFileSync(path.join(workflows, file), 'utf8');
    const tokenSteps = [...workflow.matchAll(/\n        uses: actions\/create-github-app-token@\S+[^\n]*\n        with:\n((?: {10}\S[^\n]*\n)+)/g)]
      .map((match) => match[1])
      .filter((inputs) => inputs.includes('secrets.BOT_APP_PRIVATE_KEY'));
    assert.equal(tokenSteps.length, 1, file);

    const permissions = tokenSteps[0].trim().split('\n').map((line) => line.trim())
      .filter((input) => !input.startsWith('app-id:') && !input.startsWith('private-key:'));
    const allowed = expected[file].map((permission) => `permission-${permission}`);
    assert.deepEqual(permissions.sort(), allowed.sort(), file);
  }
});
