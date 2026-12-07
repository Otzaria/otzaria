import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/services/plugin_file_origin_storage_migration.dart';

/// issue #6809: מסדי IndexedDB שתוסף שמר תחת `file://` מועתקים ל-origin
/// החדש שלו. הסקריפטים רצים כאן ב-node: הקידוד מול Blob/File/TypedArray
/// אמיתיים, והשחזור מול IndexedDB מזויף שאוכף את חוקי הטרנזקציה (פעילה רק
/// בתוך callback, ונסגרת כשאין בקשות פתוחות).
void main() {
  late bool hasNode;

  setUpAll(() async {
    try {
      hasNode = (await Process.run('node', ['--version'])).exitCode == 0;
    } on ProcessException {
      hasNode = false;
    }
  });

  Future<void> runNode(String script) async {
    if (!hasNode) {
      markTestSkipped('node אינו זמין');
      return;
    }
    final result = await Process.run('node', ['-e', script]);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  }

  test(
    'codec preserves supported values and rejects unsupported types',
    () async {
      await runNode(
        'const codec = ($fileOriginIndexedDbCodecJs)();\n'
        r'''
const assert = require('node:assert/strict');
(async () => {
  const shared = { s: 1 };
  const cyclic = { name: 'c' };
  cyclic.self = cyclic;
  const value = {
    text: 'עלון', n: 1.5, yes: true, nil: null, und: undefined,
    neg0: -0, nan: NaN, inf: -Infinity, big: 12345678901234567890n,
    date: new Date(1700000000000), bad: new Date(NaN), re: /a+b/gi,
    map: new Map([[1, new Set(['x'])]]), set: new Set([shared]),
    buf: new Uint8Array([1, 2, 3]).buffer,
    f32: new Float32Array([1.5, -2.25]),
    sub: new Uint16Array(new Uint16Array([1, 2, 3, 4]).buffer, 2, 2),
    dv: new DataView(new Uint8Array([9, 8]).buffer),
    blob: new Blob(['hello'], { type: 'text/plain' }),
    file: new File(['<b>x</b>'], 'a.html',
        { type: 'text/html', lastModified: 1600000000000 }),
    err: new TypeError('bad'), wrapped: new String('w'),
    list: [shared, shared, [1, [2]]], cyclic: cyclic,
  };
  value.sparse = [, undefined];
  value.sparse.note = shared;
  value.err.cause = value.err;
  value.aggregate = new AggregateError([value.err], 'summary');
  value.domError = new DOMException('out of room', 'QuotaExceededError');
  await assert.rejects(codec.encode(new URL('https://example.com/notes')),
      /Unsupported IndexedDB value: URL/);
  value.sharedView = new Uint8Array(value.buf, 1, 2);
  value.sharedDataView = new DataView(value.buf, 2);
  Object.defineProperty(value, '__proto__',
      { value: 7, enumerable: true, writable: true, configurable: true });

  // דרך JSON, כמו בקובץ שנכתב בדיסק.
  const out = codec.decode(JSON.parse(JSON.stringify(await codec.encode(value))));

  assert.equal(out.text, 'עלון');
  assert.equal(out.n, 1.5);
  assert.equal(out.yes, true);
  assert.equal(out.nil, null);
  assert.ok('und' in out && out.und === undefined);
  assert.ok(Object.is(out.neg0, -0));
  assert.ok(Number.isNaN(out.nan));
  assert.equal(out.inf, -Infinity);
  assert.equal(out.big, 12345678901234567890n);
  assert.equal(out.date.getTime(), 1700000000000);
  assert.ok(Number.isNaN(out.bad.getTime()));
  assert.equal(String(out.re), '/a+b/gi');
  assert.deepEqual([...out.map.get(1)], ['x']);
  assert.deepEqual([...new Uint8Array(out.buf)], [1, 2, 3]);
  assert.equal(out.sharedView.buffer, out.buf);
  assert.equal(out.sharedView.byteOffset, 1);
  assert.deepEqual([...out.sharedView], [2, 3]);
  assert.equal(out.sharedDataView.buffer, out.buf);
  assert.equal(out.sharedDataView.byteOffset, 2);
  assert.ok(out.f32 instanceof Float32Array);
  assert.deepEqual([...out.f32], [1.5, -2.25]);
  assert.ok(out.sub instanceof Uint16Array);
  assert.deepEqual([...out.sub], [2, 3]);
  assert.ok(out.dv instanceof DataView);
  assert.equal(out.dv.getUint8(0), 9);
  assert.ok(out.blob instanceof Blob && !(out.blob instanceof File));
  assert.equal(out.blob.type, 'text/plain');
  assert.equal(await out.blob.text(), 'hello');
  assert.ok(out.file instanceof File);
  assert.equal(out.file.name, 'a.html');
  assert.equal(out.file.type, 'text/html');
  assert.equal(out.file.lastModified, 1600000000000);
  assert.equal(await out.file.text(), '<b>x</b>');
  assert.ok(out.err instanceof TypeError);
  assert.equal(out.err.message, 'bad');
  assert.equal(out.err.cause, out.err);
  assert.equal(out.err.stack, value.err.stack);
  assert.ok(out.aggregate instanceof AggregateError);
  assert.equal(out.aggregate.errors[0], out.err);
  assert.equal(out.domError.name, 'QuotaExceededError');
  assert.equal(out.domError.message, 'out of room');
  assert.equal(0 in out.sparse, false);
  assert.equal(1 in out.sparse, true);
  assert.equal(out.sparse.note, out.list[0]);
  assert.ok(out.wrapped instanceof String);
  assert.equal(String(out.wrapped), 'w');
  // שיתוף והפניה מעגלית נשמרים.
  assert.equal(out.list[0], out.list[1]);
  assert.equal([...out.set][0], out.list[0]);
  assert.equal(out.cyclic.self, out.cyclic);
  // מפתח בשם __proto__ הוא שדה רגיל, לא שינוי של ה-prototype.
  assert.equal(Object.getPrototypeOf(out), Object.prototype);
  assert.equal(Object.getOwnPropertyDescriptor(out, '__proto__').value, 7);
})().catch(e => { console.error(e); process.exit(1); });
''',
      );
    },
  );

  test('שחזור: רק מסד שחסר במקור החדש, אטומי, ולפני פתיחת התוסף', () async {
    final manifest = [
      {
        'name': 'leaflets',
        'version': 3,
        'stores': [
          {
            'name': 'projects',
            'keyPath': 'id',
            'autoIncrement': true,
            'generatorFloor': 9,
            'indexes': [
              {
                'name': 'byName',
                'keyPath': 'name',
                'unique': true,
                'multiEntry': false,
              },
            ],
            'chunks': 2,
          },
          {
            'name': 'files',
            'keyPath': null,
            'autoIncrement': false,
            'indexes': <Object?>[],
            'chunks': 1,
          },
        ],
      },
      {
        'name': 'other',
        'version': 1,
        'stores': [
          {
            'name': 'kv',
            'keyPath': null,
            'autoIncrement': false,
            'indexes': <Object?>[],
            'chunks': 1,
          },
        ],
      },
    ];
    final script = buildFileOriginRestoreScript(const {
      'ls': 'v',
      '__proto__': 'stored value',
    }, indexedDb: manifest);
    await runNode(
      'const restoreScript = ${jsonEncode(script)};\n'
      'const codec = ($fileOriginIndexedDbCodecJs)();\n'
      'const base = ${jsonEncode(PluginFileOriginStorageMigration.indexedDbChunkPath)};\n'
      'const promiseName = ${jsonEncode(PluginFileOriginStorageMigration.donePromise)};\n'
      r'''
const assert = require('node:assert/strict');
const tick = () => new Promise(r => setImmediate(r));

// IndexedDB מזויף: פתיחות של אותו שם בתור, טרנזקציית שדרוג פעילה רק בתוך
// callback ונסגרת (commit) כשאין בקשה פתוחה, abort מבטל הכול.
function fakeIndexedDb(dbs) {
  let queue = Promise.resolve();
  return {
    open(name, version) {
      const req = {};
      queue = queue.then(() => new Promise(done => {
        const fire = (h, e) => { if (h) h(e); done(); };
        const ex = dbs.get(name);
        if (ex && version !== undefined && ex.version > version) {
          req.error = { name: 'VersionError' };
          return fire(req.onerror, { preventDefault() {} });
        }
        const target = version === undefined ? (ex ? ex.version : 1) : version;
        if (ex && ex.version === target) {
          req.result = { version: ex.version, close() {}, state: ex };
          return fire(req.onsuccess);
        }
        const draft = { version: target, stores: {} };
        let active = false, aborted = false, pending = 0, finished = false;
        const guard = () => { if (!active || finished) throw new Error('TransactionInactiveError'); };
        const call = (fn) => { active = true; try { fn(); } finally { active = false; } setImmediate(finish); };
        const request = (fn) => {
          guard();
          const r = {};
          pending++;
          setImmediate(() => { pending--; r.result = fn(); call(() => r.onsuccess && r.onsuccess()); });
          return r;
        };
        const storeApi = (s) => ({
          createIndex(n, kp, o) { guard(); s.indexes.push({ name: n, keyPath: kp, unique: o.unique, multiEntry: o.multiEntry }); },
          add(v, k) {
            const key = s.keyPath === null ? k : v[s.keyPath];
            return request(() => {
              s.generatorFloor = Math.max(s.generatorFloor || 0, key);
              s.records.push([key, v]);
              return key;
            });
          },
          delete(key) {
            return request(() => {
              s.records = s.records.filter(record => record[0] !== key);
            });
          },
          put(v, k) {
            if (s.keyPath !== null && k !== undefined) throw new Error('DataError');
            const key = s.keyPath !== null ? v[s.keyPath] : k;
            return request(() => { s.records.push([key, v]); return key; });
          },
          getKey() { return request(() => undefined); },
        });
        function finish() {
          if (finished || pending > 0 || active) return;
          finished = true;
          if (aborted) { req.error = { name: 'AbortError' }; return fire(req.onerror, { preventDefault() {} }); }
          dbs.set(name, draft);
          req.result = { version: draft.version, close() {}, state: draft };
          fire(req.onsuccess);
        }
        req.result = {
          createObjectStore(n, o) {
            guard();
            const s = draft.stores[n] = { keyPath: o.keyPath, autoIncrement: o.autoIncrement, indexes: [], records: [] };
            return storeApi(s);
          },
        };
        req.transaction = { abort() { aborted = true; } };
        call(() => req.onupgradeneeded && req.onupgradeneeded({ oldVersion: ex ? ex.version : 0 }));
      }));
      return req;
    },
  };
}

const chunks = {
  '0/0/0.json': [[1, ['o', { id: 1, name: 'עלון א' }]]],
  '0/0/1.json': [[2, ['o', { id: 2, name: 'עלון ב' }]]],
  '0/1/0.json': [['logo', ['b', 'aGk=', 'image/png']]],
  '1/0/0.json': [['answer', 42]],
};

async function load({ dbs = new Map(), protocol = 'otzaria-plugin:', missing = null, quota = false } = {}) {
  const store = new Map();
  global.window = globalThis;
  global.location = { protocol };
  global.localStorage = { getItem: k => store.has(k) ? store.get(k) : null, setItem: (k, v) => { if (quota) throw new DOMException('Full', 'QuotaExceededError'); store.set(k, String(v)); } };
  global.indexedDB = fakeIndexedDb(dbs);
  delete globalThis[promiseName];
  let fetched = 0;
  global.fetch = async (url) => {
    assert.ok(url.startsWith(base), url);
    for (let i = 0; i < 5; i++) await tick(); // הרשת איטית מטרנזקציה בלי בקשות
    const path = url.slice(base.length);
    fetched++;
    if (path === missing || !(path in chunks)) return { ok: false, status: 404 };
    return { ok: true, json: async () => JSON.parse(JSON.stringify(chunks[path])) };
  };
  (0, eval)(restoreScript);
  // קוד התוסף עצמו פותח את המסד מיד אחרי הסקריפט.
  let sawByPlugin = null;
  if (protocol === 'otzaria-plugin:') {
    const r = indexedDB.open('leaflets');
    r.onsuccess = () => { sawByPlugin = r.result.state; };
    r.onerror = () => { sawByPlugin = 'error'; };
  }
  const ok = await globalThis[promiseName];
  for (let i = 0; i < 20; i++) await tick();
  return { ok, dbs, store, fetched, sawByPlugin };
}

(async () => {
  // מקור חדש: הכול מועתק, והתוסף רואה את המסד המלא בפתיחה הראשונה שלו.
  let r = await load();
  assert.equal(r.ok, true);
  assert.equal(r.store.get('ls'), 'v');
  assert.equal(r.store.get('__proto__'), 'stored value');
  const leaflets = r.dbs.get('leaflets');
  assert.equal(leaflets.version, 3);
  assert.deepEqual(leaflets.stores.projects.indexes,
      [{ name: 'byName', keyPath: 'name', unique: true, multiEntry: false }]);
  assert.equal(leaflets.stores.projects.autoIncrement, true);
  assert.equal(leaflets.stores.projects.generatorFloor, 9);
  assert.deepEqual(leaflets.stores.projects.records.map(x => x[0]), [1, 2]);
  assert.equal(leaflets.stores.projects.records[1][1].name, 'עלון ב');
  const logo = leaflets.stores.files.records[0];
  assert.equal(logo[0], 'logo');
  assert.equal(await logo[1].text(), 'hi');
  assert.equal(r.dbs.get('other').stores.kv.records[0][1], 42);
  assert.equal(r.sawByPlugin, leaflets);
  assert.equal(r.fetched, 4);

  // מסד שכבר קיים במקור החדש — בגרסה נמוכה או גבוהה — אינו נוגע.
  for (const version of [1, 9]) {
    const own = { version, stores: { mine: { records: [['k', 'own']] } } };
    r = await load({ dbs: new Map([['leaflets', own]]) });
    assert.equal(r.ok, true, 'version ' + version);
    assert.equal(r.dbs.get('leaflets'), own);
    assert.equal(r.dbs.get('other').stores.kv.records.length, 1);
  }

  // מקטע שנכשל: שום דבר מהעותק אינו נכתב (גם לא המקטע שכבר הגיע),
  // וההבטחה false — התוסף אינו מסומן. (את המסד הריק יצרה פתיחת התוסף.)
  r = await load({ missing: '0/0/1.json' });
  assert.equal(r.ok, false);
  assert.deepEqual(r.dbs.get('leaflets').stores, {});
  assert.equal(r.dbs.has('other'), false);

  r = await load({ quota: true });
  assert.equal(r.ok, false);
  assert.equal(r.fetched, 0);

  // מחוץ ל-origin של התוסף אין שחזור כלל.
  r = await load({ protocol: 'file:' });
  assert.equal(r.ok, undefined);
  assert.equal(r.dbs.size, 0);
  assert.equal(r.fetched, 0);
})().catch(e => { console.error(e); process.exit(1); });
''',
    );
  });
}
