import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/plugins/view/webview_environment_holder.dart';
import 'package:path/path.dart' as p;

/// הגירה חד פעמית של localStorage מ-`file://` ל-origin של כל תוסף (issue #6809).
///
/// עד המעבר ל-`otzaria-plugin://<id>` כל התוספים עם ממשק בווינדוס נטענו
/// מ-`file://` וחלקו מאגר אחד. אי אפשר לדעת לאיזה תוסף שייך כל מפתח, ולכן
/// כל תוסף מקבל בטעינה הראשונה במקור החדש עותק של המאגר כולו — כל מפתח
/// שעדיין אין לו. המאגר המקורי אינו נמחק.
class PluginFileOriginStorageMigration {
  PluginFileOriginStorageMigration({
    required this.directory,
    required this.capture,
  });

  static PluginFileOriginStorageMigration instance =
      PluginFileOriginStorageMigration(
        directory: () async =>
            p.join(await AppPaths.getPluginsRootPath(), 'file_origin_storage'),
        capture: captureFileOriginLocalStorage,
      );

  /// רק בווינדוס היו דפי תוספים עם ממשק ב-`file://` ועברו ל-origin נפרד.
  /// לפי מערכת ההפעלה בפועל: המאגר הישן קיים רק במחשב Windows אמיתי.
  static bool get applies => !kIsWeb && Platform.isWindows;

  static const snapshotFileName = 'local_storage.json';
  static const restoredFileName = 'restored.json';

  /// הדגל שסקריפט השחזור מציב אחרי שרץ; המארח בודק אותו ב-onLoadStop.
  static const doneFlag = '__otzariaFileOriginStorageRestored';

  /// התיקייה שבה נשמרים העותק וסימוני השחזור.
  final Future<String> Function() directory;

  /// קורא את המאגר המשותף של `file://`; `null` בכשל.
  final Future<Map<String, String>?> Function(String directory) capture;
  Future<Map<String, String>?>? _snapshot;
  Future<Set<String>>? _restored;
  Future<void> _writes = Future<void>.value();

  /// סקריפט השחזור ל-[pluginId], או `null` כשאין מה לשחזר או שכבר שוחזר.
  /// תוסף שהותקן ([installedAt]) אחרי הלכידה מעולם לא רץ ב-`file://`:
  /// מפתחות של תוספים אחרים רק היו מתנגשים עם שלו.
  Future<String?> restoreScriptFor(
    String pluginId, {
    required DateTime installedAt,
  }) async {
    try {
      if ((await (_restored ??= _loadRestored())).contains(pluginId)) {
        return null;
      }
      final snapshot = await (_snapshot ??= _loadOrCapture());
      if (snapshot == null || snapshot.isEmpty) return null;
      final capturedAt = await File(
        p.join(await directory(), snapshotFileName),
      ).lastModified();
      if (!installedAt.isBefore(capturedAt)) return null;
      return buildFileOriginRestoreScript(snapshot);
    } catch (e) {
      debugPrint('PluginFileOriginStorageMigration [$pluginId]: $e');
      return null;
    }
  }

  /// מסמן ש-[pluginId] קיבל את העותק, כדי ש-`clear()` שלו לא יבוטל בטעינה
  /// הבאה.
  Future<void> markRestored(String pluginId) {
    final write = _writes.then((_) async {
      final restored = await (_restored ??= _loadRestored());
      if (!restored.add(pluginId)) return;
      final dir = await directory();
      await _writeAtomic(
        p.join(dir, restoredFileName),
        jsonEncode(restored.toList()..sort()),
      );
    });
    _writes = write.catchError((Object e) {
      debugPrint('PluginFileOriginStorageMigration: mark failed: $e');
    });
    return _writes;
  }

  Future<Set<String>> _loadRestored() async {
    final file = File(p.join(await directory(), restoredFileName));
    if (!await file.exists()) return <String>{};
    final decoded = jsonDecode(await file.readAsString());
    return {for (final id in decoded as List) id as String};
  }

  /// התמונה נלקחת פעם אחת ונשמרת: אחרי המעבר אף דף אינו כותב עוד ל-`file://`,
  /// וכל תוסף מקבל את אותו עותק גם אם נטען לראשונה רק בעוד חודש.
  Future<Map<String, String>?> _loadOrCapture() async {
    final dir = await directory();
    final file = File(p.join(dir, snapshotFileName));
    if (await file.exists()) {
      return _decodeSnapshot(await file.readAsString());
    }
    final captured = await capture(dir);
    // כשל בלכידה אינו נשמר: בהפעלה הבאה ננסה שוב.
    if (captured == null) return null;
    await _writeAtomic(file.path, jsonEncode(captured));
    return captured;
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

/// סקריפט שרץ בתחילת המסמך ומעתיק ל-localStorage של התוסף כל מפתח מ-[data]
/// שעדיין אין לו. ערך שהתוסף כבר כתב במקור החדש אינו נדרס.
@visibleForTesting
String buildFileOriginRestoreScript(Map<String, String> data) =>
    '''
(function () {
  if (location.protocol !== 'otzaria-plugin:') return;
  var data = ${jsonEncode(data)};
  try {
    for (var key in data) {
      if (Object.prototype.hasOwnProperty.call(data, key) &&
          localStorage.getItem(key) === null) {
        localStorage.setItem(key, data[key]);
      }
    }
  } catch (e) {}
  window.${PluginFileOriginStorageMigration.doneFlag} = true;
})();
''';

/// קורא את localStorage המשותף של `file://` מדף ריק ב-[directory], באותה
/// סביבת WebView2 שבה רצו התוספים.
Future<Map<String, String>?> captureFileOriginLocalStorage(
  String directory,
) async {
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
  var out = {};
  for (var i = 0; i < localStorage.length; i++) {
    var key = localStorage.key(i);
    out[key] = localStorage.getItem(key);
  }
  return JSON.stringify(out);
})()''',
    );
    if (json is! String) return null;
    return PluginFileOriginStorageMigration._decodeSnapshot(json);
  } catch (e) {
    debugPrint('PluginFileOriginStorageMigration: capture failed: $e');
    return null;
  } finally {
    await webView?.dispose();
  }
}
