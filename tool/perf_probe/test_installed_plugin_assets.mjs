import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import test from 'node:test';

// This executes the document's module with a synthetic transport, not WebKit.
const dart = readFileSync(new URL('../../integration_test/support/installed_plugin_asset_fixture.dart', import.meta.url), 'utf8');
const moduleSource = dart.match(/const installedPluginAssetModule = r'''([\s\S]*?)''';/)[1];
const helperSource = dart.match(/const installedPluginAssetHelper = r'''([\s\S]*?)''';/)[1];
const primary = 'org.otzaria.installed-resource-probe';
const binary = [103, 108, 84, 70, 2, 0, 0, 0, 24, 0, 0, 0, 4, 0, 0, 0, 74, 83, 79, 78, 123, 125, 32, 32];

async function runModule(owner, { csp = true, allowForeign = false, empty = [], invalidJson = false, missingImport = false } = {}) {
  const root = `otzaria-plugin://${owner}`;
  const calls = [], listeners = new Set(), window = {};
  const policy = `default-src 'self' ${root}; base-uri 'self'`;
  const location = new URL(`${root}/index.html`);
  const document = {
    baseURI: location.href,
    addEventListener(name, callback) { assert.equal(name, 'securitypolicyviolation'); listeners.add(callback); },
    removeEventListener(name, callback) { assert.equal(name, 'securitypolicyviolation'); listeners.delete(callback); },
    createElement(name) {
      assert.equal(name, 'base');
      return { href: '', remove() { document.baseURI = location.href; } };
    },
    head: { appendChild(base) {
      if (!csp) document.baseURI = base.href;
      else queueMicrotask(() => { for (const listener of listeners) listener({
        blockedURI: base.href, effectiveDirective: 'base-uri', disposition: 'enforce', documentURI: location.href,
      }); });
    } },
  };
  const fetch = async input => {
    const url = new URL(String(input));
    calls.push(url.href);
    if (url.hostname !== owner && !allowForeign) throw new TypeError('foreign owner rejected');
    const mime = url.pathname.endsWith('.json') ? 'application/json'
      : url.pathname.endsWith('.mjs') ? 'text/javascript'
        : url.pathname.endsWith('.html') ? 'text/html' : 'application/octet-stream';
    const bytes = url.pathname.endsWith('empty.bin') ? empty : binary;
    return {
      url: url.href, status: 200,
      headers: new Headers({ 'content-type': mime, 'content-security-policy': policy }),
      async json() { if (invalidJson) throw new SyntaxError('bad payload'); return { owner: url.hostname, value: 'owned-resource-v1' }; },
      async arrayBuffer() { return Uint8Array.from(bytes).buffer; },
    };
  };
  const context = vm.createContext({ window, document, location, URL, fetch, Uint8Array,
    setTimeout: callback => setTimeout(callback, 20), clearTimeout });
  const module = new vm.SourceTextModule(moduleSource, {
    context, identifier: `${root}/assets/probe.mjs`,
    initializeImportMeta(meta, module) { meta.url = module.identifier; },
  });
  await module.link(async (specifier, referring) => {
    assert.equal(specifier, './helper.mjs');
    if (missingImport) throw new Error('missing relative import');
    return new vm.SourceTextModule(helperSource, {
      context, identifier: new URL(specifier, referring.identifier).href,
      initializeImportMeta(meta, module) { meta.url = module.identifier; },
    });
  });
  await module.evaluate({ timeout: 1000 });
  assert.equal(listeners.size, 0);
  return { observation: JSON.parse(JSON.stringify(window.installedPluginAssets)), calls };
}

test('document module imports and reads exact JSON, binary, empty data and headers', async () => {
  const { observation, calls } = await runModule(primary);
  assert.equal(observation.status, 'complete');
  assert.equal(observation.importedMarker, 'relative-module-v1');
  assert.equal(observation.importedModuleUrl, `otzaria-plugin://${primary}/assets/helper.mjs`);
  assert.deepEqual(observation.payload, { owner: primary, value: 'owned-resource-v1' });
  assert.deepEqual(observation.binaryBytes, binary);
  assert.equal(observation.emptyLength, 0);
  assert.equal(observation.responses.module.mime, 'text/javascript');
  assert.match(observation.responses.document.csp, /base-uri 'self'/);
  assert.equal(observation.cspViolation.directive, 'base-uri');
  assert.equal(observation.baseUriAfterAttempt, observation.documentUrl);
  assert.equal(observation.foreign.rejected, true);
  assert.equal(calls.length, 6);
});

test('same paths for two owners preserve independent module URLs and payloads', async () => {
  const first = await runModule(primary);
  const second = await runModule(`${primary}.service`);
  assert.notEqual(first.observation.moduleUrl, second.observation.moduleUrl);
  assert.notEqual(first.observation.payload.owner, second.observation.payload.owner);
  assert.equal(first.observation.foreignUrl, second.observation.responses.payload.url);
  assert.equal(second.observation.foreignUrl, first.observation.responses.payload.url);
  assert.ok([...first.calls, ...second.calls].every(url => url.startsWith('otzaria-plugin://')));
});

test('failed JSON parsing is observed as failure, not module readiness', async () => {
  const { observation } = await runModule(primary, { invalidJson: true });
  assert.equal(observation.status, 'failed');
  assert.match(observation.error, /bad payload/);
});

test('missing CSP event and changed base remain visible to the report validator', async () => {
  const { observation } = await runModule(primary, { csp: false });
  assert.equal(observation.cspViolation, null);
  assert.equal(observation.baseUriAfterAttempt, observation.foreignUrl);
});

test('accepted foreign response and nonempty bytes are never rewritten into success witnesses', async () => {
  const { observation } = await runModule(primary, { allowForeign: true, empty: [1, 2, 3] });
  assert.equal(observation.foreign.rejected, false);
  assert.equal(observation.emptyLength, 3);
});

test('missing imported module prevents document evaluation', async () => {
  await assert.rejects(runModule(primary, { missingImport: true }), /missing relative import/);
});
