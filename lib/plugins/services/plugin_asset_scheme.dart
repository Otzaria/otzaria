import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/services/plugin_content_security_policy.dart';
import 'package:otzaria/plugins/services/plugin_headless_shell.dart';
import 'package:path/path.dart' as p;

/// הסכימה שדרכה מוגשים קובצי התוסף במקום `file://`.
const String pluginAssetScheme = 'otzaria-plugin';
const String isolatedPluginAssetScheme = 'otzaria-plugin-isolated';

bool isPluginAssetScheme(String scheme) =>
    scheme == pluginAssetScheme || scheme == isolatedPluginAssetScheme;

List<String> get pluginAssetResourceSchemes => !pluginAssetSchemeEnabled
    ? const []
    : defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux
    ? const [pluginAssetScheme, isolatedPluginAssetScheme]
    : const [pluginAssetScheme];

/// האם הפלטפורמה תומכת בטעינה מסכימת תוספים ייעודית.
///
/// במק: WKWebView חוסם `new Worker()` מ-origin של `file://`, וההיתר הגורף
/// `allowFileAccessFromFileURLs` היה נותן ל-JS של התוסף לקרוא כל קובץ בדיסק.
/// בווינדוס: לכל דפי `file://` יש origin אחד, ולכן כל התוספים חלקו
/// localStorage ו-IndexedDB — `clear()` בתוסף אחד מחק את כל השאר (issue #6809).
/// בלינוקס: WebKit נותן לדף `file://` בלי גישה לקבצים origin אטום, וחוסם
/// סקריפט מודול ו-`fetch()` יחסי (issue #6499).
/// מ-origin אמיתי אפשר גם לטעון מודולים (Chromium חוסם אותם מ-`file://`).
bool get pluginAssetSchemeEnabled =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux);

/// ה-host שבו מוגש [pluginId] — origin נפרד לכל תוסף, כך שאחסון הדפדפן
/// (localStorage/IndexedDB) מבודד ביניהם.
String pluginAssetHost(String pluginId) =>
    pluginId.toLowerCase().replaceAll(RegExp(r'[^a-z0-9.-]'), '-');

/// The isolated host encodes the full plugin ID, preserving
/// punctuation differences and keeping browser storage stable across installs.
String pluginAssetOrigin(String pluginId, {bool isolated = false}) {
  if (!isolated) return '$pluginAssetScheme://${pluginAssetHost(pluginId)}';
  final host = utf8
      .encode(pluginId)
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '$isolatedPluginAssetScheme://id-$host';
}

/// Both the visible and background hosts use the installed origin. An old
/// file-backed plugin that becomes headless needs the virtual module shell;
/// its original file origin remains available if its UI returns.
String? pluginAssetOriginFor(InstalledPlugin plugin) {
  if (plugin.isLocalhostDev || !pluginAssetSchemeEnabled) return null;
  if (defaultTargetPlatform == TargetPlatform.macOS) {
    return pluginAssetOrigin(plugin.pluginId);
  }
  if (defaultTargetPlatform == TargetPlatform.linux) {
    return plugin.linuxIsolatedStorage
        ? pluginAssetOrigin(plugin.pluginId, isolated: true)
        : null;
  }
  return switch (plugin.resolvedWindowsStorageOrigin) {
    PluginWindowsStorageOrigin.isolated => pluginAssetOrigin(
      plugin.pluginId,
      isolated: true,
    ),
    PluginWindowsStorageOrigin.legacyHeadless => pluginAssetOrigin(
      plugin.pluginId,
    ),
    PluginWindowsStorageOrigin.legacyFile =>
      plugin.manifest.headless ? pluginAssetOrigin(plugin.pluginId) : null,
  };
}

WebUri pluginEntrypointUriFor(InstalledPlugin plugin, String filePath) {
  if (plugin.isLocalhostDev) return WebUri(filePath);
  final origin = pluginAssetOriginFor(plugin);
  return origin == null
      ? WebUri.uri(Uri.file(filePath))
      : pluginAssetUri(
          pluginId: plugin.pluginId,
          rootPath: plugin.resolvedRootPath,
          filePath: filePath,
          origin: origin,
        );
}

/// ה-URI שבו מוגש [filePath] שבתוך [rootPath] של התוסף.
WebUri pluginAssetUri({
  required String pluginId,
  required String rootPath,
  required String filePath,
  String? origin,
}) {
  final relative = p
      .split(p.relative(p.normalize(filePath), from: p.normalize(rootPath)))
      .map(Uri.encodeComponent)
      .join('/');
  return WebUri('${origin ?? pluginAssetOrigin(pluginId)}/$relative');
}

/// מגישה קובץ מתוך [rootPath] עבור בקשת [pluginAssetScheme].
///
/// מחזירה `null` כשהנתיב חורג מתיקיית התוסף או שהקובץ אינו קיים — ואז
/// ה-WebView מקבל כשל טעינה, בדיוק כמו בקובץ חסר תחת `file://`.
/// [headlessEntrypoint] מגיש גם את המעטפת הווירטואלית של תוסף ללא ממשק.
/// [contentSecurityPolicy] מצורף לכל תשובה — גם סקריפט של Worker מקבל ממנה את
/// המדיניות שלו.
Future<CustomSchemeResponse?> servePluginAsset({
  required WebUri url,
  required String pluginId,
  required String rootPath,
  String? headlessEntrypoint,
  String? contentSecurityPolicy,
  String? origin,
}) async {
  final headers = contentSecurityPolicy == null
      ? null
      : {pluginContentSecurityPolicyHeader: contentSecurityPolicy};
  // host אחר הוא origin אחר — התוסף אינו רשאי לייצר לעצמו כאלה.
  final authority = Uri.parse(origin ?? pluginAssetOrigin(pluginId));
  if (url.scheme != authority.scheme || url.host != authority.host) {
    return null;
  }
  if (headlessEntrypoint != null &&
      url.path == '/$pluginHeadlessShellFileName') {
    return CustomSchemeResponse(
      data: utf8.encode(
        pluginHeadlessShellHtml(headlessEntrypoint, module: true),
      ),
      contentType: 'text/html',
      headers: headers,
    );
  }
  File? file;
  try {
    file = resolvePluginAssetFile(urlPath: url.path, rootPath: rootPath);
  } on FormatException {
    return null;
  }
  if (file == null) return null;
  try {
    return CustomSchemeResponse(
      data: await file.readAsBytes(),
      contentType: pluginAssetContentType(file.path),
      headers: headers,
    );
  } on FileSystemException {
    return null;
  }
}

/// ממפה את נתיב ה-URL לקובץ בתוך [rootPath], או `null` אם הוא חורג ממנה.
///
/// זו נקודת האכיפה היחידה של בידוד התוסף — בלעדיה `../` בנתיב היה מגיש כל
/// קובץ בדיסק.
@visibleForTesting
File? resolvePluginAssetFile({
  required String urlPath,
  required String rootPath,
}) {
  final root = p.normalize(rootPath);
  final decoded = Uri.decodeComponent(urlPath).replaceFirst(RegExp('^/+'), '');
  if (decoded.isEmpty) return null;
  final resolved = p.normalize(p.join(root, decoded));
  if (!p.isWithin(root, resolved)) return null;
  final file = File(resolved);
  return file.existsSync() ? file : null;
}

const Map<String, String> _contentTypes = {
  '.html': 'text/html',
  '.htm': 'text/html',
  '.js': 'text/javascript',
  '.mjs': 'text/javascript',
  '.css': 'text/css',
  '.json': 'application/json',
  '.map': 'application/json',
  '.wasm': 'application/wasm',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.gif': 'image/gif',
  '.webp': 'image/webp',
  '.avif': 'image/avif',
  '.ico': 'image/x-icon',
  '.bmp': 'image/bmp',
  '.woff': 'font/woff',
  '.woff2': 'font/woff2',
  '.ttf': 'font/ttf',
  '.otf': 'font/otf',
  '.eot': 'application/vnd.ms-fontobject',
  '.txt': 'text/plain',
  '.md': 'text/markdown',
  '.xml': 'text/xml',
  '.csv': 'text/csv',
  '.pdf': 'application/pdf',
  '.mp3': 'audio/mpeg',
  '.wav': 'audio/wav',
  '.ogg': 'audio/ogg',
  '.mp4': 'video/mp4',
  '.webm': 'video/webm',
};

/// ה-Content-Type שיוגש עבור [filePath].
///
/// חובה שיהיה מדויק ל-JS: WebKit מסרב להריץ מודול או Worker שהוגש עם טיפוס
/// שאינו JavaScript.
String pluginAssetContentType(String filePath) =>
    _contentTypes[p.extension(filePath).toLowerCase()] ??
    'application/octet-stream';
