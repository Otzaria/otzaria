import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/plugins/services/plugin_asset_scheme.dart';
import 'package:otzaria/plugins/view/webview_environment_holder.dart';
import 'package:path/path.dart' as p;

/// הגירה חד פעמית של localStorage ו-IndexedDB מ-`file://` ל-origin של כל
/// תוסף (issue #6809).
///
/// עד המעבר ל-`otzaria-plugin://<id>` כל התוספים עם ממשק בווינדוס נטענו
/// מ-`file://` וחלקו מאגר אחד. אי אפשר לדעת לאיזה תוסף שייך כל מפתח או מסד,
/// ולכן כל תוסף מקבל בטעינה הראשונה במקור החדש עותק של המאגר כולו — כל מפתח
/// וכל מסד IndexedDB שעדיין אין לו. המאגר המקורי אינו נמחק.
class PluginFileOriginStorageMigration {
  PluginFileOriginStorageMigration({
    required this.directory,
    required this.capture,
    this.restore,
  });

  static PluginFileOriginStorageMigration instance =
      PluginFileOriginStorageMigration(
        directory: () async =>
            p.join(await AppPaths.getPluginsRootPath(), 'file_origin_storage'),
        capture: captureFileOriginStorage,
      );

  /// רק בווינדוס היו דפי תוספים עם ממשק ב-`file://` ועברו ל-origin נפרד.
  /// לפי מערכת ההפעלה בפועל: המאגר הישן קיים רק במחשב Windows אמיתי.
  static bool get applies => !kIsWeb && Platform.isWindows;

  static const snapshotFileName = 'local_storage.json';
  static const restoredFileName = 'restored.json';

  /// התיקייה של עותק IndexedDB: `manifest.json` (המסדים, הגרסאות, ה-stores
  /// והאינדקסים) ו-`<מסד>/<store>/<מקטע>.json` עם הרשומות.
  static const indexedDbDirName = 'indexeddb';
  static const indexedDbManifestFileName = 'manifest.json';

  /// הנתיב שבו סקריפט השחזור מושך את מקטעי IndexedDB מה-origin של התוסף.
  static const indexedDbChunkPath = '/__otzaria_file_origin_storage__/idb/';

  /// Promise שסקריפט השחזור מציב, ומתממש ל-`true` אחרי שכל המסדים הועתקו
  /// (או דולגו כי כבר היו). דף ההגירה ממתין לו לפני טעינת התוסף.
  static const donePromise = '__otzariaFileOriginStorageRestore';

  /// התיקייה שבה נשמרים העותק וסימוני השחזור.
  final Future<String> Function() directory;

  /// קורא את המאגר המשותף של `file://`; `null` בכשל. את IndexedDB הוא כותב
  /// ל-[indexedDbDirName] שבתיקייה, ומחזיר את localStorage.
  final Future<Map<String, String>?> Function(String directory) capture;
  @visibleForTesting
  final Future<void> Function(WebUri entrypoint, String script)? restore;
  Future<_Snapshot>? _loadingSnapshot;
  final _activeRestores = <String, Future<void>>{};
  Future<Set<String>>? _restored;
  Future<void> _writes = Future<void>.value();
  Future<void> _restoreQueue = Future<void>.value();

  /// Both the visible tab and the background host wait on the same restore.
  /// No plugin code runs in the migration document.
  Future<void> ensureRestored(String pluginId, WebUri entrypoint) =>
      _activeRestores.putIfAbsent(pluginId, () {
        return _ensureRestored(pluginId, entrypoint).whenComplete(() {
          _activeRestores.remove(pluginId);
        });
      });

  Future<void> _ensureRestored(String pluginId, WebUri entrypoint) async {
    final restored = await _getRestored();
    if (restored.contains(pluginId)) return;

    final result = _restoreQueue.then((_) async {
      final snapshot = await _snapshotFor(pluginId);
      if (snapshot != null) {
        final script = buildFileOriginRestoreScript(
          snapshot.localStorage,
          indexedDb: snapshot.indexedDb,
          scheme: entrypoint.scheme,
        );
        await (restore ?? _restoreInWebView)(entrypoint, script);
      }
      await markRestored(pluginId);
    });
    _restoreQueue = result.catchError((Object _) {});
    await result;
  }

  Future<void> _restoreInWebView(
    WebUri entrypoint,
    String script,
  ) async {
    final environment = WebViewEnvironmentHolder.environment;
    if (environment == null) throw StateError('WebView2 is unavailable');
    final uri = entrypoint.replace(
      path: '/__otzaria_file_origin_storage__/restore.html',
    );
    final loaded = Completer<InAppWebViewController>();
    final webView = HeadlessInAppWebView(
      webViewEnvironment: environment,
      initialUrlRequest: URLRequest(url: WebUri.uri(uri)),
      initialSettings: InAppWebViewSettings(
        resourceCustomSchemes: [uri.scheme],
        cacheEnabled: false,
        useOnRenderProcessGone: true,
      ),
      onLoadResourceWithCustomScheme: (_, request) async {
        final url = request.url;
        if (url.scheme != uri.scheme || url.host != uri.host) return null;
        if (url.path == uri.path) {
          return CustomSchemeResponse(
            data: utf8.encode('<!doctype html><meta charset="utf-8">'),
            contentType: 'text/html',
          );
        }
        if (!url.path.startsWith(indexedDbChunkPath)) return null;
        final data = await _readChunk(
          url.path.substring(indexedDbChunkPath.length),
        );
        return data == null
            ? null
            : CustomSchemeResponse(data: data, contentType: 'application/json');
      },
      onLoadStop: (controller, url) {
        if (!loaded.isCompleted && url?.uriValue == uri) {
          loaded.complete(controller);
        }
      },
      onReceivedError: (_, request, error) {
        if (request.isForMainFrame != false && !loaded.isCompleted) {
          loaded.completeError(StateError(error.description));
        }
      },
    );
    try {
      await webView.run();
      final controller = await loaded.future.timeout(
        const Duration(seconds: 30),
      );
      final result = await controller
          .callAsyncJavaScript(
            functionBody:
                '$script\nreturn (await window.$donePromise) === true;',
          )
          .timeout(const Duration(minutes: 5));
      if (result?.value != true) {
        throw StateError(result?.error ?? 'Plugin storage migration failed');
      }
    } finally {
      await webView.dispose();
    }
  }

  /// סקריפט השחזור ל-[pluginId], או `null` כשאין מה לשחזר או שכבר שוחזר.
  /// The caller checks the installation's eligibility before requesting data.
  @visibleForTesting
  Future<String?> restoreScriptFor(String pluginId) async {
    try {
      final snapshot = await _snapshotFor(pluginId);
      if (snapshot == null) return null;
      return buildFileOriginRestoreScript(
        snapshot.localStorage,
        indexedDb: snapshot.indexedDb,
      );
    } catch (e) {
      debugPrint('PluginFileOriginStorageMigration [$pluginId]: $e');
      return null;
    }
  }

  /// מקטע רשומות IndexedDB שסקריפט השחזור מבקש ב-[path] (יחסית
  /// ל-[indexedDbChunkPath]), רק לתוסף שעדיין מקבל את העותק.
  @visibleForTesting
  Future<Uint8List?> indexedDbChunkFor(
    String pluginId, {
    required String path,
  }) async {
    try {
      if (await _snapshotFor(pluginId) == null) return null;
      return await _readChunk(path);
    } catch (e) {
      debugPrint('PluginFileOriginStorageMigration [$pluginId]: $e');
      return null;
    }
  }

  Future<Uint8List?> _readChunk(String path) async {
    final match = RegExp(r'^(\d+)/(\d+)/(\d+)\.json$').firstMatch(path);
    if (match == null) return null;
    final file = File(
      p.join(
        await directory(),
        indexedDbDirName,
        match[1],
        match[2],
        '${match[3]}.json',
      ),
    );
    return await file.exists() ? await file.readAsBytes() : null;
  }

  Future<_Snapshot?> _snapshotFor(String pluginId) async {
    if ((await _getRestored()).contains(pluginId)) {
      return null;
    }
    final snapshot = await (_loadingSnapshot ??= _loadOrCapture().whenComplete(
      () => _loadingSnapshot = null,
    ));
    if (snapshot.localStorage.isEmpty && snapshot.indexedDb.isEmpty) {
      return null;
    }
    return snapshot;
  }

  /// מסמן ש-[pluginId] קיבל את העותק, כדי ש-`clear()` שלו לא יבוטל בטעינה
  /// הבאה.
  Future<void> markRestored(String pluginId) {
    final write = _writes.then((_) async {
      final restored = await _getRestored();
      if (restored.contains(pluginId)) return;
      final dir = await directory();
      await _writeAtomic(
        p.join(dir, restoredFileName),
        jsonEncode([...restored, pluginId]..sort()),
      );
      restored.add(pluginId);
    });
    _writes = write.catchError((Object _) {});
    return write;
  }

  Future<Set<String>> _getRestored() =>
      _restored ??= _loadRestored().onError((error, stackTrace) {
        _restored = null;
        Error.throwWithStackTrace(error!, stackTrace);
      });

  Future<Set<String>> _loadRestored() async {
    final file = File(p.join(await directory(), restoredFileName));
    if (!await file.exists()) return <String>{};
    final decoded = jsonDecode(await file.readAsString());
    return {for (final id in decoded as List) id as String};
  }

  /// התמונה נלקחת פעם אחת ונשמרת: אחרי המעבר אף דף אינו כותב עוד ל-`file://`,
  /// וכל תוסף מקבל את אותו עותק גם אם נטען לראשונה רק בעוד חודש.
  /// local_storage.json נכתב אחרון — הוא הסימן שהלכידה הושלמה.
  Future<_Snapshot> _loadOrCapture() async {
    final dir = await directory();
    final file = File(p.join(dir, snapshotFileName));
    if (!await file.exists()) {
      final captured = await capture(dir);
      if (captured == null) throw StateError('Plugin storage capture failed');
      await _writeAtomic(file.path, jsonEncode(captured));
    }
    final manifest = File(
      p.join(dir, indexedDbDirName, indexedDbManifestFileName),
    );
    return (
      localStorage: _decodeSnapshot(await file.readAsString()),
      indexedDb: await manifest.exists()
          ? jsonDecode(await manifest.readAsString()) as List<Object?>
          : const <Object?>[],
    );
  }

  static Map<String, String> _decodeSnapshot(String json) => {
    for (final e in (jsonDecode(json) as Map).entries)
      e.key as String: e.value as String,
  };

  static Future<void> _writeAtomic(String path, String content) async {
    await Directory(p.dirname(path)).create(recursive: true);
    final tmp = File('$path.tmp');
    await tmp.writeAsString(content, flush: true);
    await tmp.rename(path);
  }
}

typedef _Snapshot = ({
  Map<String, String> localStorage,
  List<Object?> indexedDb,
});

/// קידוד ערכי IndexedDB ל-JSON. טיפוסי דפדפן שאינם נתמכים עוצרים את ההגירה:
/// Blob/File/FileList, ImageData, ArrayBuffer, TypedArray/DataView, Date, RegExp, Map, Set,
/// BigInt, NaN/±Infinity/-0, undefined, ושיתוף והפניות מעגליות בין אובייקטים.
/// כל אובייקט מקבל מספר לפי סדר הביקור, וביקור חוזר נשמר כ-`['ref', n]`.
@visibleForTesting
const String fileOriginIndexedDbCodecJs = r'''
function () {
  function toB64(bytes) {
    var s = '';
    for (var i = 0; i < bytes.length; i += 0x8000) {
      s += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
    }
    return btoa(s);
  }
  function fromB64(b64) {
    var s = atob(b64);
    var out = new Uint8Array(s.length);
    for (var i = 0; i < s.length; i++) out[i] = s.charCodeAt(i);
    return out;
  }
  function define(o, k, v) {
    Object.defineProperty(o, k, {
      value: v, writable: true, enumerable: true, configurable: true
    });
  }
  async function encode(root) {
    var seen = new Map();
    var blobs = [];
    function enc(v) {
      switch (typeof v) {
        case 'string': case 'boolean': return v;
        case 'number':
          if (Object.is(v, -0)) return ['n', '-0'];
          return isFinite(v) ? v : ['n', String(v)];
        case 'undefined': return ['u'];
        case 'bigint': return ['bi', v.toString()];
      }
      if (v === null) return null;
      if (seen.has(v)) return ['ref', seen.get(v)];
      seen.set(v, seen.size);
      var tag = Object.prototype.toString.call(v).slice(8, -1);
      var out, i;
      if (Array.isArray(v)) {
        return ['array', v.length, Object.keys(v).map(function (key) {
          return [key, enc(v[key])];
        })];
      }
      switch (tag) {
        case 'Date':
          var t = v.getTime();
          return ['d', isNaN(t) ? null : t];
        case 'RegExp': return ['r', v.source, v.flags];
        case 'Map':
          out = [];
          v.forEach(function (val, key) { out.push([enc(key), enc(val)]); });
          return ['m', out];
        case 'Set':
          out = [];
          v.forEach(function (val) { out.push(enc(val)); });
          return ['s', out];
        case 'ArrayBuffer':
          if (v.resizable) throw new TypeError('Unsupported resizable ArrayBuffer');
          return ['ab', toB64(new Uint8Array(v))];
        case 'Blob': case 'File':
          out = tag === 'File'
              ? ['f', '', v.type, v.name, v.lastModified]
              : ['b', '', v.type];
          blobs.push([out, v]);
          return out;
        case 'FileList':
          return ['files', Array.from(v, enc)];
        case 'ImageData':
          return ['pixels', v.width, v.height, v.colorSpace || 'srgb',
              v.pixelFormat || 'rgba-unorm8', enc(v.data)];
        case 'Boolean': case 'Number': case 'String': case 'BigInt':
          return ['w', enc(v.valueOf())];
        case 'DOMException':
          return ['dom', v.name, v.message];
        case 'Error':
          return ['error', String(v.name), String(v.message), v.stack,
              Object.hasOwn(v, 'cause') ? [enc(v.cause)] : [],
              v instanceof AggregateError ? [enc(v.errors)] : []];
      }
      if (ArrayBuffer.isView(v)) {
        return ['view', tag, enc(v.buffer), v.byteOffset,
            tag === 'DataView' ? v.byteLength : v.length];
      }
      if (tag !== 'Object') {
        throw new TypeError('Unsupported IndexedDB value: ' + tag);
      }
      out = {};
      var keys = Object.keys(v);
      for (i = 0; i < keys.length; i++) define(out, keys[i], enc(v[keys[i]]));
      return ['o', out];
    }
    var result = enc(root);
    for (var i = 0; i < blobs.length; i++) {
      blobs[i][0][1] = toB64(new Uint8Array(await blobs[i][1].arrayBuffer()));
    }
    return result;
  }
  function decode(root) {
    var refs = [];
    var errors = {
      EvalError: EvalError, RangeError: RangeError,
      ReferenceError: ReferenceError, SyntaxError: SyntaxError,
      TypeError: TypeError, URIError: URIError
    };
    function dec(e) {
      if (e === null || typeof e !== 'object') return e;
      switch (e[0]) {
        case 'n': return Number(e[1]);
        case 'u': return undefined;
        case 'bi': return BigInt(e[1]);
        case 'ref': return refs[e[1]];
      }
      var id = refs.length;
      refs.push(undefined);
      var out, i, bytes;
      switch (e[0]) {
        case 'array':
          refs[id] = out = new Array(e[1]);
          e[2].forEach(function (entry) {
            define(out, entry[0], dec(entry[1]));
          });
          return out;
        case 'a':
          refs[id] = out = new Array(e[1].length);
          for (i = 0; i < e[1].length; i++) out[i] = dec(e[1][i]);
          return out;
        case 'o':
          refs[id] = out = {};
          var keys = Object.keys(e[1]);
          for (i = 0; i < keys.length; i++) {
            define(out, keys[i], dec(e[1][keys[i]]));
          }
          return out;
        case 'm':
          refs[id] = out = new Map();
          for (i = 0; i < e[1].length; i++) {
            out.set(dec(e[1][i][0]), dec(e[1][i][1]));
          }
          return out;
        case 's':
          refs[id] = out = new Set();
          for (i = 0; i < e[1].length; i++) out.add(dec(e[1][i]));
          return out;
        case 'd': out = new Date(e[1] === null ? NaN : e[1]); break;
        case 'r': out = new RegExp(e[1], e[2]); break;
        case 'ab': out = fromB64(e[1]).buffer; break;
        case 'view':
          var buffer = dec(e[2]);
          var View = globalThis[e[1]];
          out = new View(buffer, e[3], e[4]);
          break;
        case 'v':
          bytes = fromB64(e[2]);
          var View = e[1] === 'DataView' ? DataView : globalThis[e[1]];
          out = typeof View === 'function' ? new View(bytes.buffer) : bytes;
          break;
        case 'b': out = new Blob([fromB64(e[1])], { type: e[2] }); break;
        case 'f':
          out = new File([fromB64(e[1])], e[3],
              { type: e[2], lastModified: e[4] });
          break;
        case 'files':
          var transfer = new DataTransfer();
          e[1].forEach(function (file) { transfer.items.add(dec(file)); });
          out = transfer.files;
          if (out.length !== e[1].length) {
            throw new TypeError('Could not restore IndexedDB FileList');
          }
          break;
        case 'pixels':
          out = new ImageData(dec(e[5]), e[1], e[2], {
            colorSpace: e[3], pixelFormat: e[4]
          });
          break;
        case 'w': out = Object(dec(e[1])); break;
        case 'dom': out = new DOMException(e[2], e[1]); break;
        case 'error':
          refs[id] = out = e[5].length
              ? new AggregateError([], e[2])
              : new (errors[e[1]] || Error)(e[2]);
          if (out.name !== e[1]) out.name = e[1];
          out.stack = e[3];
          if (e[4].length) {
            Object.defineProperty(out, 'cause', {
              value: dec(e[4][0]), writable: true, configurable: true
            });
          }
          if (e[5].length) out.errors = dec(e[5][0]);
          return out;
        case 'e': out = new (errors[e[1]] || Error)(e[2]); break;
        default: throw new TypeError('Unknown IndexedDB snapshot value: ' + e[0]);
      }
      refs[id] = out;
      return out;
    }
    return dec(root);
  }
  return { encode: encode, decode: decode };
}''';

/// סקריפט שרץ בתחילת המסמך ומעתיק לתוסף מ-[data] כל מפתח localStorage
/// שעדיין אין לו, ומ-[indexedDb] (המניפסט של העותק) כל מסד שעדיין אין לו.
///
/// כל מסד נפתח מיד, לפני הסקריפטים של התוסף, באותה גרסה שהייתה לו: מסד
/// חדש נבנה (stores, אינדקסים ורשומות) בתוך טרנזקציית השדרוג, ופתיחה של
/// התוסף עצמו ממתינה בתור עד שהיא מסתיימת. מסד שכבר קיים במקור החדש אינו
/// נוגע — השדרוג מבוטל או נכשל ב-VersionError. הרשומות נמשכות במקטעים מ-
/// [PluginFileOriginStorageMigration.indexedDbChunkPath], ובזמן ההמתנה בקשות
/// getKey שומרות על הטרנזקציה פעילה בלי לסרוק את ה-store.
@visibleForTesting
String buildFileOriginRestoreScript(
  Map<String, String> data, {
  List<Object?> indexedDb = const [],
  String scheme = pluginAssetScheme,
}) =>
    '''
(function () {
  if (location.protocol !== '$scheme:') return;
  var data = JSON.parse(${jsonEncode(jsonEncode(data))});
  var localRestored = true;
  try {
    for (var key in data) {
      if (Object.prototype.hasOwnProperty.call(data, key) &&
          localStorage.getItem(key) === null) {
        localStorage.setItem(key, data[key]);
      }
    }
  } catch (e) {
    console.error('otzaria localStorage migration', e);
    localRestored = false;
  }
  var databases = ${jsonEncode(indexedDb)};
  var codec = ($fileOriginIndexedDbCodecJs)();
  var base = '${PluginFileOriginStorageMigration.indexedDbChunkPath}';
$_restoreIndexedDbJs
  window.${PluginFileOriginStorageMigration.donePromise} = $_restoreSerialJs;
})();
''';

const String _restoreSerialJs = r'''
(async function () {
    if (!localRestored) return false;
    for (var i = 0; i < databases.length; i++) {
      if (!await restore(databases[i], i)) return false;
    }
    return true;
  })()''';

const String _restoreIndexedDbJs = r'''
  function restore(d, di) {
    return new Promise(function (resolve) {
      var request, exists = false;
      try {
        request = indexedDB.open(d.name, d.version);
      } catch (e) {
        console.error('otzaria storage migration', d.name, e);
        resolve(false);
        return;
      }
      request.onupgradeneeded = function (event) {
        var tx = request.transaction;
        // המסד כבר קיים ב-origin של התוסף: לא נוגעים בו.
        if (event.oldVersion !== 0) {
          exists = true;
          tx.abort();
          return;
        }
        var db = request.result;
        var stores = d.stores.map(function (s) {
          var store = db.createObjectStore(s.name, {
            keyPath: s.keyPath, autoIncrement: s.autoIncrement
          });
          s.indexes.forEach(function (i) {
            store.createIndex(i.name, i.keyPath, {
              unique: i.unique, multiEntry: i.multiEntry
            });
          });
          // Explicit numeric keys advance the generator. Remove the probe
          // before restoring real records, which can also include this key.
          if (s.autoIncrement && s.generatorFloor > 0) {
            var key = s.generatorFloor;
            var value = Object.create(null);
            if (s.keyPath === null) {
              store.add(value, key);
            } else {
              var parts = s.keyPath.split('.');
              var node = value;
              for (var i = 0; i < parts.length - 1; i++) {
                node = node[parts[i]] = Object.create(null);
              }
              node[parts[parts.length - 1]] = key;
              store.add(value);
            }
            store.delete(key);
          }
          return store;
        });
        var si = 0, ci = 0, pending = null, fetching = false, failed = false;
        function fetchNext() {
          while (si < d.stores.length && ci >= d.stores[si].chunks) {
            si++;
            ci = 0;
          }
          if (si >= d.stores.length) return false;
          var target = si;
          var url = base + di + '/' + si + '/' + ci + '.json';
          ci++;
          fetching = true;
          fetch(url).then(function (response) {
            if (!response.ok) throw new Error(url + ': ' + response.status);
            return response.json();
          }).then(function (records) {
            pending = { store: target, records: records };
            fetching = false;
          }, function (e) {
            console.error('otzaria storage migration', d.name, e);
            failed = true;
            fetching = false;
          });
          return true;
        }
        // רץ תמיד מתוך callback של הטרנזקציה, כשהיא עדיין פעילה.
        function pump() {
          if (failed) {
            tx.abort();
            return;
          }
          if (pending) {
            var store = stores[pending.store];
            var inline = d.stores[pending.store].keyPath !== null;
            try {
              pending.records.forEach(function (r) {
                var value = codec.decode(r[1]);
                if (inline) store.put(value);
                else store.put(value, codec.decode(r[0]));
              });
            } catch (e) {
              console.error('otzaria storage migration', d.name, e);
              tx.abort();
              return;
            }
            pending = null;
          }
          if (!fetching && !fetchNext()) return;
          stores[0].getKey(Infinity).onsuccess = pump;
        }
        pump();
      };
      request.onsuccess = function () {
        request.result.close();
        resolve(true);
      };
      // מסד קיים (בגרסה נמוכה או גבוהה יותר) הוא הצלחה; כשל אחר יחזור על
      // עצמו בטעינה הבאה, כי התוסף אינו מסומן.
      request.onerror = function (event) {
        event.preventDefault();
        var error = request.error;
        resolve(exists || (error && error.name === 'VersionError'));
      };
    });
  }''';

/// לוכד את המאגר המשותף של `file://` מדף ריק ב-[directory], באותה סביבת
/// WebView2 שבה רצו התוספים: את IndexedDB לתיקייה
/// [PluginFileOriginStorageMigration.indexedDbDirName], ואת localStorage
/// כערך החזרה.
Future<Map<String, String>?> captureFileOriginStorage(String directory) async {
  final environment = WebViewEnvironmentHolder.environment;
  if (environment == null) return null;
  final page = File(p.join(directory, 'read_local_storage.html'));
  HeadlessInAppWebView? webView;
  try {
    await page.parent.create(recursive: true);
    await page.writeAsString('<!doctype html><meta charset="utf-8">');
    final loaded = Completer<InAppWebViewController>();
    webView = HeadlessInAppWebView(
      webViewEnvironment: environment,
      initialUrlRequest: URLRequest(url: WebUri.uri(Uri.file(page.path))),
      initialSettings: InAppWebViewSettings(
        allowFileAccessFromFileURLs: false,
        allowUniversalAccessFromFileURLs: false,
      ),
      onLoadStop: (controller, url) {
        if (!loaded.isCompleted) loaded.complete(controller);
      },
      onReceivedError: (controller, request, error) {
        if (request.isForMainFrame != false && !loaded.isCompleted) {
          loaded.completeError(StateError(error.description));
        }
      },
    );
    await webView.run();
    final controller = await loaded.future.timeout(const Duration(seconds: 20));
    final json = await controller.evaluateJavascript(
      source: '''
(function () {
  var out = Object.create(null);
  for (var i = 0; i < localStorage.length; i++) {
    var key = localStorage.key(i);
    out[key] = localStorage.getItem(key);
  }
  return JSON.stringify(out);
})()''',
    );
    if (json is! String) return null;
    await captureFileOriginIndexedDb(directory, (
      functionBody,
      arguments,
    ) async {
      final result = await controller.callAsyncJavaScript(
        functionBody: functionBody,
        arguments: arguments,
      );
      if (result?.error != null) throw StateError(result!.error!);
      return result?.value;
    });
    return PluginFileOriginStorageMigration._decodeSnapshot(json);
  } finally {
    await webView?.dispose();
  }
}

/// מריץ `functionBody` אסינכרוני בדף ומחזיר את ערכו.
typedef FileOriginJsRunner = Future<Object?> Function(
  String functionBody,
  Map<String, dynamic> args,
);

/// כותב את כל מסדי IndexedDB של הדף ל-[directory]/indexeddb: קודם לתיקייה
/// זמנית, ורק בסוף מחליף. הרשומות עוברות במקטעים של כ-[chunkChars] תווים,
/// רשומה בודדת יכולה לעבור את הגודל הזה, אבל לא נטענות רשומות נוספות במקביל.
@visibleForTesting
Future<void> captureFileOriginIndexedDb(
  String directory,
  FileOriginJsRunner run, {
  int chunkChars = 4 << 20,
}) async {
  const prelude = 'var codec = ($fileOriginIndexedDbCodecJs)();\n$_openJs';
  final target = Directory(
    p.join(directory, PluginFileOriginStorageMigration.indexedDbDirName),
  );
  final tmp = Directory('${target.path}.tmp');
  if (await tmp.exists()) await tmp.delete(recursive: true);
  await tmp.create(recursive: true);

  try {
    final listed = await run('$prelude\n$_listDatabasesJs', const {});
    final databases = jsonDecode(listed! as String) as List<Object?>;
    for (var di = 0; di < databases.length; di++) {
      final db = databases[di]! as Map<String, Object?>;
      final stores = db['stores']! as List<Object?>;
      for (var si = 0; si < stores.length; si++) {
        final store = stores[si]! as Map<String, Object?>;
        final storeDir = Directory(p.join(tmp.path, '$di', '$si'));
        await storeDir.create(recursive: true);
        String? after;
        var chunks = 0;
        while (true) {
          final Object? raw;
          try {
            raw = await run('$prelude\n$_readChunkJs', {
              'name': db['name'],
              'store': store['name'],
              'after': after,
              'maxChars': chunkChars,
            });
          } catch (error) {
            throw StateError(
              'IndexedDB ${db['name']}/${store['name']}: $error',
            );
          }
          final chunk = jsonDecode(raw! as String) as Map<String, Object?>;
          final records = chunk['records']! as List<Object?>;
          if (records.isNotEmpty) {
            await File(p.join(storeDir.path, '$chunks.json'))
                .writeAsString(jsonEncode(records), flush: true);
            chunks++;
          }
          if (chunk['done'] == true) break;
          after = jsonEncode(chunk['last']);
        }
        store['chunks'] = chunks;
      }
    }
    await File(
      p.join(
        tmp.path,
        PluginFileOriginStorageMigration.indexedDbManifestFileName,
      ),
    ).writeAsString(jsonEncode(databases), flush: true);
    if (await target.exists()) await target.delete(recursive: true);
    await tmp.rename(target.path);
  } finally {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  }
}

const String _openJs = r'''
function open(name) {
  return new Promise(function (resolve, reject) {
    var request = indexedDB.open(name);
    request.onsuccess = function () { resolve(request.result); };
    request.onerror = function () { reject(request.error); };
    // המסד לא היה קיים: לא יוצרים מסד ריק במקור הישן.
    request.onupgradeneeded = function () { request.transaction.abort(); };
  });
}''';

const String _listDatabasesJs = r'''
function readGeneratorFloor(db, name) {
  return new Promise(function (resolve, reject) {
    var tx = db.transaction(name, 'readwrite');
    var floor;
    var request = tx.objectStore(name).add({});
    tx.onabort = function () {
      if (floor === undefined) reject(tx.error);
      else resolve(floor);
    };
    request.onsuccess = function () {
      floor = request.result - 1;
      tx.abort();
    };
    request.onerror = function (event) {
      // An empty object has no indexed values. ConstraintError here means
      // the generator has passed its last representable key, 2^53.
      if (request.error.name === 'ConstraintError') {
        event.preventDefault();
        floor = Number.MAX_SAFE_INTEGER + 1;
        tx.abort();
      }
    };
  });
}

var out = [];
var infos = await indexedDB.databases();
for (var info of infos) {
  var db = await open(info.name);
  try {
    var names = Array.from(db.objectStoreNames);
    var stores = [];
    if (names.length) {
      var tx = db.transaction(names, 'readonly');
      names.forEach(function (n) {
        var s = tx.objectStore(n);
        stores.push({
          name: n,
          keyPath: s.keyPath,
          autoIncrement: s.autoIncrement,
          indexes: Array.from(s.indexNames).map(function (i) {
            var x = s.index(i);
            return {
              name: i, keyPath: x.keyPath,
              unique: x.unique, multiEntry: x.multiEntry
            };
          })
        });
      });
    }
    for (var store of stores) {
      if (store.autoIncrement) {
        store.generatorFloor = await readGeneratorFloor(db, store.name);
      }
    }
    out.push({ name: db.name, version: db.version, stores: stores });
  } finally {
    db.close();
  }
}
return JSON.stringify(out);''';

/// קורא מקטע אחד של רשומות אחרי המפתח `after` (מקודד), עד כ-`maxChars`
/// תווים — תמיד לפחות רשומה אחת.
const String _readChunkJs = r'''
var db = await open(name);
try {
  var range = after === null
      ? null
      : IDBKeyRange.lowerBound(codec.decode(JSON.parse(after)), true);
  var records = [];
  var size = 0;
  var last = null;
  var done = await new Promise(function (resolve, reject) {
    var tx = db.transaction(store, 'readonly');
    var s = tx.objectStore(store);
    var request = s.openCursor(range);
    tx.onerror = tx.onabort = function () { reject(tx.error); };

    request.onsuccess = function () {
      var cursor = request.result;
      if (!cursor) {
        resolve(true);
        return;
      }
      var encoded, finished = false;
      Promise.all([codec.encode(cursor.primaryKey), codec.encode(cursor.value)])
        .then(function (record) {
          encoded = record;
          finished = true;
        }, function (error) {
          reject(error);
          finished = true;
        });

      // Blob conversion can yield to the event loop. Keep one point lookup
      // pending so the cursor can advance in an active transaction callback.
      function advance() {
        if (!finished) {
          s.getKey(Infinity).onsuccess = advance;
          return;
        }
        if (!encoded) return;
        records.push(encoded);
        last = encoded[0];
        size += JSON.stringify(encoded).length;
        if (size >= maxChars) resolve(false);
        else cursor.continue();
      }
      advance();
    };
  });
  return JSON.stringify({ records: records, last: last, done: done });
} finally {
  db.close();
}''';
