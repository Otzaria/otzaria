part of '../main.dart';

/// ה-ack המוקדם שנשלח מ-[_sendEarlyInstallAcks] — נשמר כדי שמופע משני יוכל
/// להמתין לסיומו לפני exit(0) (אחרת התהליך מת לפני שהבקשה יוצאת).
Future<void>? _earlyInstallAckFuture;

/// סורק את ארגומנטי ההפעלה אחר קישורי `otzaria://plugin/install` עם token,
/// ושולח לכל אחד אישור קבלה (fire-and-forget). האישור נשלח שוב גם מה-bloc
/// בעת הטיפול בבקשה — השרת אידמפוטנטי לכך.
void _sendEarlyInstallAcks(List<String> args) {
  final futures = <Future<void>>[];
  for (final raw in args) {
    final arg = raw.trim();
    if (!arg.toLowerCase().startsWith('otzaria:')) continue;
    final uri = Uri.tryParse(arg);
    if (uri == null) continue;
    final reportContext = PluginStoreLinkParser.parseUri(uri)?.reportContext;
    if (reportContext != null) {
      futures.add(_acknowledgeAfterCerts(reportContext));
    }
  }
  if (futures.isNotEmpty) {
    _earlyInstallAckFuture = Future.wait(futures);
  }
}

/// ברשת מסוננת (נטפרי) ה-TLS ל-callback נכשל עד שתעודת ה-CA נטענת —
/// האישור היה נבלע בשקט והחנות ראתה רק את האישור המאוחר מה-bloc.
Future<void> _acknowledgeAfterCerts(PluginInstallReportContext context) async {
  try {
    await loadCerts();
  } catch (_) {}
  await PluginInstallReportService.acknowledge(context);
}

Future<void> _enqueueExternalActivationArgs(List<String> args) async {
  final activationUris = <String>[];

  for (final raw in args) {
    final arg = raw.trim();
    if (arg.isEmpty) continue;

    if (arg.toLowerCase().startsWith('otzaria:')) {
      activationUris.add(arg);
      continue;
    }

    // לחיצה כפולה על קובץ `.otzplugin` משויך — המערכת מעבירה את הנתיב כארגומנט.
    // ב-Linux/macOS, ה-desktop entry משתמש ב-%u (URL), כך שהמערכת מעבירה
    // file:///abs/path. ממירים ל-נתיב מקומי לפני שמירה בתור.
    final localPath = _resolveLocalPluginPath(arg);
    if (localPath != null) {
      activationUris.add(_buildLocalPluginInstallUri(localPath));
    }
  }

  for (final uriString in activationUris) {
    try {
      await _externalActivationQueue.enqueueUriString(uriString);
    } catch (error, stackTrace) {
      _appendUnhandledErrorToLocalLog(
        title: 'External Activation Queue Error',
        error: error,
        stackTrace: stackTrace,
        details: {
          'Uri': uriString,
        },
      );
    }
  }
}

/// מחזירה נתיב קובץ מקומי `.otzplugin` אם הארגומנט הוא כזה — או null אחרת.
/// תומך גם ב-`file://` URIs (Linux/macOS) וגם בנתיב גולמי (Windows).
@visibleForTesting
String? resolveLocalPluginPathForTesting(String arg) =>
    _resolveLocalPluginPath(arg);

String? _resolveLocalPluginPath(String arg) {
  String candidate = arg;
  if (arg.toLowerCase().startsWith('file:')) {
    try {
      final uri = Uri.parse(arg);
      if (uri.scheme == 'file') {
        candidate = uri.toFilePath();
      }
    } catch (_) {
      // לא URI תקני — נמשיך עם הערך המקורי.
    }
  }

  if (candidate.toLowerCase().endsWith('.otzplugin')) {
    return candidate;
  }
  return null;
}

String _buildLocalPluginInstallUri(String filePath) {
  final encoded = Uri.encodeQueryComponent(filePath);
  return 'otzaria://plugin/install-local?path=$encoded';
}

/// מזהה ארגומנטים של ממשק שורת פקודה (CLI). אם זוהתה פקודה — מריצה
/// אותה ומחזירה `true` (האפליקציה צריכה לעצור מיד ולא להעלות GUI).
///
/// פקודות נתמכות:
///   `otzaria.exe pack-plugin [path] [--force] [--output <file>]`
///       אורז תיקיית תוסף לקובץ `.otzplugin`. אם `path` חסר — נעשה
///       שימוש בתיקייה הנוכחית.
///   `otzaria.exe pack-plugin --help` / `-h` — הצגת מסך עזרה.
///   `otzaria build-release-index --library <dir> --index <dir> --data <dir>`
///       בונה אינדקס חיפוש מבודד עבור חבילת ההפצה המלאה.
///   `otzaria info [<נושא>] [--limit=<n>] [--compact] [--out=<path>]`
///       מדפיס דוח JSON על ההתקנה ל-stdout (ראה [AppInfoCli]).
///
/// הלוגיקה עצמה ב-[PluginPackagerCli.run] כדי לשתף בדיוק את אותו הקוד
/// עם `tool/plugins/package_plugin.dart`.
Future<bool> _maybeRunCliCommand(List<String> args) async {
  if (args.isEmpty) return false;

  final normalized = normalizeCliCommand(args.first);

  if (normalized == 'pack-plugin') {
    final exitCode = await PluginPackagerCli.run(args.skip(1).toList());
    await stdout.flush();
    await stderr.flush();
    exit(exitCode);
  }

  if (normalized == 'build-release-index') {
    final exitCode = await ReleaseIndexBuilderCli.run(args.skip(1).toList());
    await stdout.flush();
    await stderr.flush();
    exit(exitCode);
  }

  if (normalized == 'info') {
    final exitCode = await AppInfoCli.run(args.skip(1).toList());
    await stdout.flush();
    await stderr.flush();
    exit(exitCode);
  }

  return false;
}
