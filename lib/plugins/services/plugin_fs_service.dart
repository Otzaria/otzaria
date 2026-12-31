import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;
import 'package:otzaria/plugins/services/plugin_path_safety.dart';
import 'package:otzaria/plugins/utils/plugin_executable_files.dart';
import 'package:otzaria/utils/file/atomic_file_publication.dart';
import 'package:otzaria/utils/file/zip_entry_io.dart';
import 'package:otzaria/utils/file/zstd_stream_extractor.dart';
import 'package:seforim_library_updater/seforim_library_updater.dart';

typedef PluginZstdExtractor = Future<FileExtractionResult> Function(
  String source,
  String output, {
  required int maxOutputBytes,
  bool Function()? isCancelled,
});

/// רשומה במרחב הפרטי של תוסף — קובץ או תיקייה, עם נתיב **יחסי** לשורש בלבד.
/// הנתיב המוחלט אינו נחשף לתוסף (הוא מכיל את שם המשתמש במערכת).
class PluginWorkspaceEntry {
  final String path;
  final String name;
  final bool isDirectory;
  final int size;
  final DateTime? modified;

  const PluginWorkspaceEntry({
    required this.path,
    required this.name,
    required this.isDirectory,
    required this.size,
    this.modified,
  });

  Map<String, dynamic> toJson() => {
    'path': path,
    'name': name,
    'type': isDirectory ? 'dir' : 'file',
    'size': size,
    'modified': modified?.toUtc().toIso8601String(),
  };
}

/// שירות פעולות קבצים עבור גשר התוספים: חילוץ ZIP, מחיקת קובץ, והמרחב הפרטי.
///
/// משמש את ה-RPC `fs.extractZip` ו-`fs.deleteFile`. כל הפעולות מתבצעות בצד
/// אוצריא (Flutter), מכיוון שה-WebView של התוסף נטען מ-origin `file://` ואינו
/// יכול לכתוב/למחוק בדיסק.
///
/// **גבול אבטחה:** ב-[extractZip] ו-[deleteFile] השירות מבצע את הפעולה על
/// הנתיב שמועבר אליו כפי שהוא. האחריות לוודא שהנתיב נמצא בתוך תיקייה שהמשתמש
/// אישר במפורש (דרך `ui.pickFolder`) מוטלת על הקורא — `PluginBridgeAdapter`.
/// בנוסף, [extractZip] אוכף תקרות גודל ומספר רשומות ומדלג על רשומות שיוצאות
/// מתיקיית היעד (path-traversal) או על symlinks.
///
/// פעולות **המרחב הפרטי** (`workspace*`) הן ההיפך: הן מקבלות שורש ונתיב יחסי,
/// ואוכפות בעצמן את הגבול דרך [resolveWithinRoot] — כל נתיב שיוצא מהשורש נדחה
/// ב-`error.forbidden`, גם דרך `..` וגם דרך symlink.
class PluginFsService {
  // משותף לכל המופעים ב-isolate הקורא: כותבים מקבילים עלולים לערבב קובץ.
  static Future<void> _extractionQueue = Future.value();

  static const maxZstdOutputBytes = 2 * 1024 * 1024 * 1024;
  static const maxZstdWindowLog = 27;
  static bool get supportsZstdExtraction =>
      Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  static bool isZstdPathValid(String path) =>
      path.trim().isNotEmpty &&
      !path.contains('\x00') &&
      (!Platform.isWindows ||
          !path.substring(p.rootPrefix(path).length).contains(':'));
  final PluginZstdExtractor _zstdExtractor;

  /// תקרת הגודל הכולל (לא דחוס) שמותר לחלץ. חילוץ שחורג ממנה נקטע
  /// ב-`error.too_large` — הגנת zip bomb (ארכיון דחוס קטן שמתרחב לגיגה-בייטים).
  final int maxUncompressedBytes;

  /// תקרת מספר הרשומות בארכיון. חוסמת ארכיון עם המוני רשומות זעירות.
  final int maxEntries;

  /// מכסת הדיסק של המרחב הפרטי של תוסף אחד. תיקיית הנתונים של התוסף נכנסת
  /// בשלמותה לכל ארכיון גיבוי, ולכן המכסה גם חוסמת ניפוח של הגיבויים.
  final int maxWorkspaceBytes;

  /// תקרת הגודל של קריאה/כתיבה בודדת דרך ערוץ ה-RPC. הגשר מעביר את התוכן
  /// כמחרוזת JSON; לקבצים גדולים יש את שרת הקבצים ואת `ui.pickFolder`.
  final int maxTransferBytes;

  /// תקרת מספר הרשומות במרחב הפרטי. קובץ ריק ותיקייה אינם צורכים בתים, ולכן
  /// המכסה לבדה מתירה מאות אלפי רשומות — שמייקרות כל סריקה ואת הגיבוי.
  final int maxWorkspaceEntries;

  /// תקרת עומק הנתיב במרחב הפרטי, ביחס לשורש.
  final int maxWorkspaceDepth;

  PluginFsService({
    this.maxUncompressedBytes = 2 * 1024 * 1024 * 1024,
    this.maxEntries = 50000,
    this.maxWorkspaceBytes = 100 * 1024 * 1024,
    this.maxTransferBytes = 10 * 1024 * 1024,
    this.maxWorkspaceEntries = 10000,
    this.maxWorkspaceDepth = 32,
    PluginZstdExtractor? zstdExtractor,
  }) : _zstdExtractor = zstdExtractor ?? _extractPluginZstd;

  static Future<FileExtractionResult> _extractPluginZstd(
    String source,
    String output, {
    required int maxOutputBytes,
    bool Function()? isCancelled,
  }) => ZstdStreamExtractor.extractVerifiedToFile(
    source,
    output,
    maxOutputBytes: maxOutputBytes,
    maxWindowLog: maxZstdWindowLog,
    isCancelled: isCancelled,
  );

  /// מחלץ מסגרת zstd רגילה לקובץ זמני ומפרסם רק אחרי אימות הגודל וה-hash.
  /// אין תמיכה במילון מותאם. הפרסום האטומי הקיים נתמך בדסקטופ בלבד.
  ///
  /// הקורא מאשר את שני הנתיבים דרך [checkPath]; [checkAccess] מלווה גם את
  /// ההמתנה בתור, פענוח הזרם וגבול הפרסום, כדי ש-reload או ביטול הרשאה לא
  /// ישאירו כתיבה פעילה. פלט זמני נמחק בכשל; יעד קיים אינו נפגע.
  /// [deleteSource] מופעל רק לאחר פרסום מוצלח. כשל מחיקה או מקור שהשתנה
  /// בינתיים משאירים את הפלט התקין ומוחזרים בתור sourceDeleted: false.
  Future<Map<String, dynamic>> extractZstd(
    String srcPath,
    String destPath, {
    String? expectedSha256,
    bool deleteSource = false,
    bool overwrite = false,
    int? maxOutputBytes,
    void Function()? checkAccess,
    Future<void> Function(String path)? checkPath,
    Future<bool> Function(String path)? canDeleteSourceFrom,
  }) async {
    if (!supportsZstdExtraction) {
      throw Exception(
        'error.unsupported: atomic zstd extraction requires desktop',
      );
    }
    final limit = maxOutputBytes ?? maxZstdOutputBytes;
    if (!isZstdPathValid(srcPath) ||
        !isZstdPathValid(destPath) ||
        limit <= 0 ||
        limit > maxZstdOutputBytes ||
        (expectedSha256 != null &&
            !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(expectedSha256))) {
      throw Exception(
        'error.invalid_params: invalid zstd extraction arguments',
      );
    }
    final parts = p.split(p.normalize(destPath));
    for (var i = 0; i < parts.length; i++) {
      rejectPluginExecutable(parts[i], isDirectory: i < parts.length - 1);
    }
    final result = _extractionQueue.then((_) async {
      checkAccess?.call();
      await checkPath?.call(srcPath);
      await checkPath?.call(destPath);
      checkAccess?.call();
      final requestedSource = File(srcPath).absolute;
      final source = File(await requestedSource.resolveSymbolicLinks());
      final sourceParent = deleteSource
          ? await requestedSource.parent.resolveSymbolicLinks()
          : null;
      final requested = File(destPath).absolute;
      final parent = await requested.parent.resolveSymbolicLinks();
      final destination = File(p.join(parent, p.basename(requested.path)));
      final sourceStat = await source.stat();
      final destinationType = await FileSystemEntity.type(
        destination.path,
        followLinks: false,
      );
      if (sourceStat.type != FileSystemEntityType.file) {
        throw Exception('error.invalid_params: source must be a regular file');
      }
      if (p.equals(source.path, destination.path) ||
          (destinationType == FileSystemEntityType.file &&
              await FileSystemEntity.identical(
                source.path,
                destination.path,
              ))) {
        throw Exception(
          'error.invalid_params: source and destination must differ',
        );
      }
      if (destinationType != FileSystemEntityType.notFound &&
          (!overwrite || destinationType != FileSystemEntityType.file)) {
        throw Exception(
          'error.invalid_params: target exists or is not a regular file',
        );
      }
      for (final part in p.split(parent)) {
        rejectPluginExecutable(part, isDirectory: true);
      }
      rejectPluginExecutable(destination.path);

      Future<void> verifyPaths() async {
        checkAccess?.call();
        await checkPath?.call(source.path);
        await checkPath?.call(destination.path);
        checkAccess?.call();
      }

      bool cancelled() {
        checkAccess?.call();
        return false;
      }

      await verifyPaths();
      late FileExtractionResult extracted;
      await publishFileAtomically(
        target: DesktopSaveTarget(
          path: destination.path,
          overwriteApproved: overwrite,
        ),
        isCancelled: cancelled,
        checkTarget: checkPath,
        producer: (stagingPath) async {
          await verifyPaths();
          try {
            extracted = await _zstdExtractor(
              source.path,
              stagingPath,
              maxOutputBytes: limit,
              isCancelled: cancelled,
            );
          } on ZstdOutputLimitExceeded {
            throw Exception('error.too_large: zstd output exceeds limit');
          } on FormatException {
            throw Exception('error.invalid_archive: invalid zstd stream');
          }
          await verifyPaths();
          if (expectedSha256 != null &&
              extracted.sha256 != expectedSha256.toLowerCase()) {
            throw Exception('error.hash_mismatch: extracted SHA-256 differs');
          }
        },
      );

      final sourceDeleted =
          sourceParent != null &&
          await _deleteSourceIfUnchanged(
            requestedSource,
            sourceParent,
            source: source,
            sourceStat: sourceStat,
            checkAccess: checkAccess,
            canDeleteSourceFrom: canDeleteSourceFrom,
          );
      checkAccess?.call();
      return <String, dynamic>{
        'path': destination.path,
        'size': extracted.bytesWritten,
        'sha256': extracted.sha256,
        'sourceDeleted': sourceDeleted,
      };
    });
    _extractionQueue = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  /// מוחק את מקור החילוץ רק אם [canDeleteSourceFrom] מרשה, והרשומה שבתיקייה
  /// היא עדיין אותו קובץ שקראנו ממנו (נתיב, גודל וזמנים). מחזיר אם נמחק.
  Future<bool> _deleteSourceIfUnchanged(
    File requestedSource,
    String sourceParent, {
    required File source,
    required FileStat sourceStat,
    required void Function()? checkAccess,
    required Future<bool> Function(String path)? canDeleteSourceFrom,
  }) async {
    try {
      final allowed = await canDeleteSourceFrom?.call(sourceParent) ?? true;
      if (allowed &&
          p.equals(
            await requestedSource.parent.resolveSymbolicLinks(),
            sourceParent,
          )) {
        // מאשרים את רשומת המקור בנפרד מיעד הקישור שממנו קראנו.
        final selectedSource = File(
          p.join(sourceParent, p.basename(requestedSource.path)),
        );
        final resolved = await selectedSource.resolveSymbolicLinks();
        final current = await selectedSource.stat();
        checkAccess?.call();
        if (p.equals(resolved, source.path) &&
            current.type == FileSystemEntityType.file &&
            current.size == sourceStat.size &&
            current.modified == sourceStat.modified &&
            current.changed == sourceStat.changed) {
          await selectedSource.delete();
          return true;
        }
      }
    } on FileSystemException {
      // כשל בניקוי אינו מבטל פרסום שהושלם.
    }
    return false;
  }

  /// מחלצת את ארכיון ה-ZIP שב-[zipPath] אל [destFolder].
  ///
  /// יוצרת את [destFolder] אם אינה קיימת. החילוץ מתבצע ב-streaming רשומה-רשומה
  /// (ללא טעינת הארכיון כולו לזיכרון), כשבכל רשומה נאכפות התקרות
  /// [maxUncompressedBytes] ו-[maxEntries] — כך תוסף לא-מהימן אינו יכול למלא
  /// את הדיסק או לתקוע את ה-RPC עם zip bomb.
  ///
  /// זורקת [Exception] אם הקובץ ב-[zipPath] אינו קיים, אם החילוץ נכשל, או
  /// `error.too_large` אם הארכיון חורג מאחת התקרות.
  Future<void> extractZip(String zipPath, String destFolder) {
    final maxEntries = this.maxEntries;
    final maxUncompressedBytes = this.maxUncompressedBytes;
    // הפענוח צורך CPU ולכן נשאר מחוץ ל-isolate של הממשק.
    final result = _extractionQueue.then(
      (_) => Isolate.run(
        () => _extractZip(
          zipPath,
          destFolder,
          maxEntries: maxEntries,
          maxUncompressedBytes: maxUncompressedBytes,
        ),
      ),
    );
    _extractionQueue = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  static Future<void> _extractZip(
    String zipPath,
    String destFolder, {
    required int maxEntries,
    required int maxUncompressedBytes,
  }) async {
    final zipFile = File(zipPath);
    if (!zipFile.existsSync()) {
      throw Exception('error.not_found: zip file does not exist');
    }
    Directory(destFolder).createSync(recursive: true);

    final realDest = Directory(destFolder).resolveSymbolicLinksSync();
    final input = openZipInput(zipPath);
    try {
      final archive = ZipDecoder().decodeStream(input);
      // נבדק לפני כל כתיבה, כדי שארכיון אסור לא ישאיר חילוץ חלקי.
      for (final file in archive) {
        final parts = p.split(p.normalize(file.name));
        for (var i = 0; i < parts.length; i++) {
          rejectPluginExecutable(
            parts[i],
            isDirectory: i < parts.length - 1 || file.isDirectory,
          );
        }
      }
      var entryCount = 0;
      var totalBytes = 0;
      for (final file in archive) {
        if (++entryCount > maxEntries) {
          throw Exception('error.too_large: archive has too many entries');
        }
        if (file.isSymbolicLink) {
          continue;
        }

        final outPath = p.join(destFolder, p.normalize(file.name));
        // בודקים לפני יצירת תיקיות כדי לחסום גם בריחה דרך symlink קיים.
        final canonical = canonicalizeNearestExisting(outPath);
        if (canonical == null ||
            (!p.equals(canonical, realDest) &&
                !p.isWithin(realDest, canonical))) {
          continue;
        }

        if (file.isDirectory) {
          Directory(outPath).createSync(recursive: true);
          continue;
        }

        // בדיקה מקדימה לפי הגודל המוצהר — חוסמת קובץ ענק עוד לפני כתיבתו.
        if (totalBytes + file.size > maxUncompressedBytes) {
          throw Exception('error.too_large: extracted size exceeds limit');
        }
        File(outPath).parent.createSync(recursive: true);
        // קובץ-symlink קיים ייכתב דרכו אל היעד שלו; מוחקים כדי לכתוב קובץ רגיל.
        if (FileSystemEntity.isLinkSync(outPath)) {
          Link(outPath).deleteSync();
        }
        // הגודל המוצהר עלול לשקר; סופרים את מה שנכתב בפועל ובודקים שוב.
        totalBytes += await writeZipEntry(file, outPath);
        if (totalBytes > maxUncompressedBytes) {
          throw Exception('error.too_large: extracted size exceeds limit');
        }
      }
    } finally {
      input.closeSync();
    }
  }

  /// מוחקת את הקובץ ב-[path].
  ///
  /// אם הקובץ אינו קיים — מסתיימת בשקט (idempotent), כך שניקוי חוזר אינו
  /// נכשל. אם [path] מצביע על תיקייה — זורקת, מכיוון ש-`fs.deleteFile`
  /// מיועדת לקבצים בלבד.
  Future<void> deleteFile(String path) async {
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
      return;
    }
    if (await Directory(path).exists()) {
      throw Exception('error.invalid_params: path is a directory');
    }
    // הקובץ אינו קיים — אין מה למחוק, פעולה idempotent ללא שגיאה.
  }

  /// מוחקת תיקייה (על כל תוכנה) ב-[path]. בשונה מ-[deleteFile], שמוגבל
  /// לקבצים בלבד — זו הדרך היחידה בתוך תיקייה מאושרת (`ui.pickFolder`)
  /// לנקות תיקייה ישנה, למשל אחרי שינוי מבנה במקור נתונים מרוחק (rename).
  ///
  /// idempotent — תיקייה שאינה קיימת מסתיימת בשקט. זורקת אם [path] הוא קובץ.
  Future<void> deleteFolder(String path) async {
    final dir = Directory(path);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
      return;
    }
    if (await File(path).exists()) {
      throw Exception('error.invalid_params: path is a file');
    }
    // התיקייה אינה קיימת — אין מה למחוק, פעולה idempotent ללא שגיאה.
  }

  /// מזיזה/משנה שם של קובץ או תיקייה מ-[from] אל [to], שניהם בתוך תיקייה
  /// מאושרת. משמש תוסף שצריך לשקף שינוי מבנה (rename/relocate) במקור נתונים
  /// מרוחק גם בעותק המקומי של המשתמש, בלי להוריד הכל מחדש.
  ///
  /// זורקת `error.not_found` אם [from] אינו קיים, ו-`error.invalid_params`
  /// אם [to] כבר קיים — כדי לא לדרוס בשקט תוכן קיים ביעד (למשל תיקייה
  /// שהמשתמש כבר הוריד בנפרד תחת אותו שם). הקורא אחראי למחוק את [to] קודם
  /// (למשל דרך [deleteFolder]) אם דריסה היא הכוונה.
  ///
  /// `File.rename`/`Directory.rename` יכולים להיכשל בין כרכי דיסק שונים
  /// (למשל תיקייה שנבחרה בדיסק אחר) — נופלת אז להעתקה+מחיקה.
  Future<void> moveEntry(String from, String to) async {
    final sourcePath = p.normalize(p.absolute(from));
    final destinationPath = p.normalize(p.absolute(to));
    final sourceIsDir = await Directory(sourcePath).exists();
    rejectPluginExecutable(to, isDirectory: sourceIsDir);
    final sourceIsFile = !sourceIsDir && await File(sourcePath).exists();
    if (!sourceIsDir && !sourceIsFile) {
      throw Exception('error.not_found: source does not exist');
    }
    if (sourceIsDir && p.isWithin(sourcePath, destinationPath)) {
      throw Exception('error.invalid_params: destination is inside source');
    }
    if (await Directory(destinationPath).exists() ||
        await File(destinationPath).exists()) {
      throw Exception('error.invalid_params: destination already exists');
    }

    final parent = Directory(p.dirname(destinationPath));
    await parent.create(recursive: true);

    try {
      if (sourceIsDir) {
        await Directory(sourcePath).rename(destinationPath);
      } else {
        await File(sourcePath).rename(destinationPath);
      }
      return;
    } on FileSystemException catch (error) {
      if (!_isCrossDeviceError(error)) rethrow;
    }

    try {
      if (sourceIsDir) {
        await _copyDirectoryRecursive(
          Directory(sourcePath),
          Directory(destinationPath),
        );
      } else {
        await File(sourcePath).copy(destinationPath);
      }
    } on FileSystemException {
      await _deletePartialDestination(destinationPath);
      rethrow;
    }
    if (sourceIsDir) {
      await Directory(sourcePath).delete(recursive: true);
    } else {
      await File(sourcePath).delete();
    }
  }

  bool _isCrossDeviceError(FileSystemException error) =>
      error.osError?.errorCode == (Platform.isWindows ? 17 : 18);

  Future<void> _deletePartialDestination(String path) async {
    final directory = Directory(path);
    if (await directory.exists()) {
      await directory.delete(recursive: true);
      return;
    }
    final file = File(path);
    if (await file.exists()) await file.delete();
  }

  /// מעתיקה תיקייה רקורסיבית — גיבוי ל-[moveEntry] כש-`rename` נכשל (בד"כ
  /// חצייה בין כרכי דיסק, `EXDEV`). קישורים סימבוליים משוכפלים כקישור, כדי
  /// שפעולה מוצלחת לא תאבד רשומות מהמקור.
  Future<void> _copyDirectoryRecursive(Directory src, Directory dst) async {
    await dst.create(recursive: true);
    await for (final entity in src.list(followLinks: false)) {
      final name = p.basename(entity.path);
      final target = p.join(dst.path, name);
      if (entity is Link) {
        await Link(target).create(await entity.target());
      } else if (entity is Directory) {
        await _copyDirectoryRecursive(entity, Directory(target));
      } else if (entity is File) {
        await entity.copy(target);
      }
    }
  }

  // ================================================================
  // המרחב הפרטי של התוסף
  // ================================================================

  /// פותרת [relativePath] בתוך [root], או זורקת `error.forbidden` אם הוא יוצא
  /// מהשורש. כל פעולה במרחב הפרטי עוברת דרך כאן — זהו הגבול היחיד.
  String _resolve(String root, String relativePath) {
    final resolved = resolveWithinRoot(root, relativePath);
    if (resolved == null) {
      throw Exception('error.forbidden: path escapes the plugin workspace');
    }
    return resolved;
  }

  /// יוצרת את שורש המרחב הפרטי אם אינו קיים, ומחזירה אותו.
  Future<String> ensureWorkspace(String root) async {
    await Directory(root).create(recursive: true);
    return root;
  }

  /// סך הבתים התפוסים במרחב. symlinks אינם נספרים — הם אינם צורכים מכסה,
  /// והתוכן שהם מצביעים אליו אינו של התוסף.
  ///
  /// התוצאה נשמרת במונה מתוחזק ומתעדכנת בכל מוטציה, כדי שכתיבה לא תסרוק את
  /// המרחב כולו — סריקה בכל כתיבה הפכה את הפעולה לריבועית.
  Future<int> workspaceUsedBytes(String root) async =>
      (await _usageOf(root)).bytes;

  /// מספר הרשומות (קבצים ותיקיות) במרחב.
  Future<int> workspaceEntryCount(String root) async =>
      (await _usageOf(root)).entries;

  static final Map<String, _WorkspaceUsage> _usageCache = {};
  static final Map<String, Future<void>> _locks = {};

  String _usageKey(String root) => canonicalizeNearestExisting(root) ?? root;

  Future<_WorkspaceUsage> _usageOf(String root) async {
    final key = _usageKey(root);
    final cached = _usageCache[key];
    if (cached != null) return cached;
    return _usageCache[key] = await _scanUsage(root);
  }

  Future<_WorkspaceUsage> _scanUsage(String root) async {
    final dir = Directory(root);
    if (!await dir.exists()) return _WorkspaceUsage();
    final usage = _WorkspaceUsage();
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (await FileSystemEntity.isLink(entity.path)) continue;
      usage.entries++;
      if (entity is File) usage.bytes += await entity.length();
    }
    return usage;
  }

  /// מסרלת פעולות על אותו מרחב. בלי זה חישוב התפוסה והכתיבה שאחריו אינם
  /// אטומיים, ומטח כתיבות מקבילות עובר את המכסה כאילו כל אחת היחידה.
  Future<T> _locked<T>(String root, Future<T> Function() action) async {
    final key = _usageKey(root);
    final previous = _locks[key];
    final gate = Completer<void>();
    _locks[key] = gate.future;
    try {
      if (previous != null) await previous;
      return await action();
    } finally {
      if (_locks[key] == gate.future) _locks.remove(key);
      gate.complete();
    }
  }

  /// עומק [relativePath] ביחס לשורש, לאכיפת [maxWorkspaceDepth].
  void _checkDepth(String relativePath) {
    final segments = p
        .split(p.normalize(relativePath))
        .where((s) => s.isNotEmpty && s != '.');
    if (segments.length > maxWorkspaceDepth) {
      throw Exception('error.too_large: path is nested too deeply');
    }
  }

  /// כותבת [bytes] אל [relativePath] במרחב הפרטי ומחזירה את גודל הקובץ שנוצר.
  ///
  /// [append] מוסיף לסוף קובץ קיים. התקרות נאכפות כאן ולא בקורא: גם
  /// [maxTransferBytes] על הקטע הבודד, גם [maxWorkspaceBytes] על סך המרחב וגם
  /// [maxWorkspaceEntries] — כולן תחת מנעול, כך שמטח כתיבות מקבילות אינו עוקף
  /// אותן.
  Future<int> writeWorkspaceFile({
    required String root,
    required String relativePath,
    required List<int> bytes,
    bool append = false,
  }) async {
    if (bytes.length > maxTransferBytes) {
      throw Exception('error.too_large: content exceeds the RPC size limit');
    }
    _checkDepth(relativePath);
    await ensureWorkspace(root);
    return _locked(root, () async {
      final target = _resolve(root, relativePath);
      if (p.equals(target, canonicalizeNearestExisting(root) ?? root)) {
        throw Exception('error.invalid_params: path required');
      }
      if (await Directory(target).exists()) {
        throw Exception('error.invalid_params: path is a directory');
      }
      final file = File(target);
      final isNew = !await file.exists();
      final existing = isNew ? 0 : await file.length();
      final usage = await _usageOf(root);
      final projected = append
          ? usage.bytes + bytes.length
          : usage.bytes - existing + bytes.length;
      if (projected > maxWorkspaceBytes) {
        throw Exception('error.too_large: plugin storage quota exceeded');
      }
      final newDirs = await _missingParentCount(root, file.parent.path);
      if (isNew && usage.entries + newDirs + 1 > maxWorkspaceEntries) {
        throw Exception('error.too_large: plugin storage entry limit exceeded');
      }
      await file.parent.create(recursive: true);
      await file.writeAsBytes(
        bytes,
        mode: append ? FileMode.append : FileMode.write,
        flush: true,
      );
      final size = await file.length();
      usage.bytes += size - existing;
      usage.entries += newDirs + (isNew ? 1 : 0);
      return size;
    });
  }

  /// כמה תיקיות אב יש עוד ליצור עד [dirPath] — נספרות במכסת הרשומות.
  Future<int> _missingParentCount(String root, String dirPath) async {
    final canonicalRoot = canonicalizeNearestExisting(root) ?? root;
    var count = 0;
    var current = dirPath;
    while (!p.equals(current, canonicalRoot) &&
        p.isWithin(canonicalRoot, current)) {
      if (await Directory(current).exists()) break;
      count++;
      current = p.dirname(current);
    }
    return count;
  }

  /// קוראת את הקובץ ב-[relativePath] במרחב הפרטי.
  Future<Uint8List> readWorkspaceFile({
    required String root,
    required String relativePath,
  }) async {
    final target = _resolve(root, relativePath);
    final file = File(target);
    if (!await file.exists()) {
      throw Exception('error.not_found: file does not exist');
    }
    if (await file.length() > maxTransferBytes) {
      throw Exception('error.too_large: file exceeds the RPC size limit');
    }
    return file.readAsBytes();
  }

  /// מפרטת את תוכן התיקייה ב-[relativePath] (ריק = שורש המרחב).
  /// symlinks מדולגים — התוכן שמעבר להם אינו חלק מהמרחב הפרטי.
  Future<List<PluginWorkspaceEntry>> listWorkspaceDir({
    required String root,
    required String relativePath,
  }) async {
    await ensureWorkspace(root);
    final target = _resolve(root, relativePath);
    final dir = Directory(target);
    if (!await dir.exists()) {
      throw Exception('error.not_found: directory does not exist');
    }
    final entries = <PluginWorkspaceEntry>[];
    String? displayRoot;
    await for (final entity in dir.list(followLinks: false)) {
      if (await FileSystemEntity.isLink(entity.path)) continue;
      entries.add(
        await _entryOf(
          root,
          entity,
          displayRoot: displayRoot ??=
              canonicalizeNearestExisting(root) ?? root,
        ),
      );
    }
    entries.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      return a.name.compareTo(b.name);
    });
    return entries;
  }

  /// יוצרת תיקייה (וכל האבות שלה) במרחב הפרטי. idempotent.
  Future<void> makeWorkspaceDir({
    required String root,
    required String relativePath,
  }) async {
    _checkDepth(relativePath);
    await ensureWorkspace(root);
    return _locked(root, () async {
      final target = _resolve(root, relativePath);
      if (await File(target).exists()) {
        throw Exception('error.invalid_params: path is a file');
      }
      final usage = await _usageOf(root);
      final missing = await _missingParentCount(root, target);
      if (usage.entries + missing > maxWorkspaceEntries) {
        throw Exception('error.too_large: plugin storage entry limit exceeded');
      }
      await Directory(target).create(recursive: true);
      usage.entries += missing;
    });
  }

  /// מוחקת קובץ או תיקייה במרחב הפרטי. idempotent — נתיב שאינו קיים מחזיר
  /// `false`. מחיקת תיקייה לא-ריקה דורשת [recursive].
  Future<bool> deleteWorkspaceEntry({
    required String root,
    required String relativePath,
    bool recursive = false,
  }) async {
    return _locked(root, () async {
      final target = _resolve(root, relativePath);
      final canonicalRoot = canonicalizeNearestExisting(root);
      if (canonicalRoot != null && p.equals(target, canonicalRoot)) {
        throw Exception(
          'error.invalid_params: cannot delete the workspace root',
        );
      }
      final usage = await _usageOf(root);
      if (await FileSystemEntity.isLink(target)) {
        await Link(target).delete();
        return true;
      }
      final file = File(target);
      if (await file.exists()) {
        final size = await file.length();
        await file.delete();
        usage.bytes -= size;
        usage.entries--;
        return true;
      }
      final dir = Directory(target);
      if (await dir.exists()) {
        if (!recursive && await dir.list().isEmpty) {
          await dir.delete();
          usage.entries--;
          return true;
        }
        if (!recursive) {
          throw Exception('error.invalid_params: directory is not empty');
        }
        final removed = await _scanUsage(target);
        await dir.delete(recursive: true);
        usage.bytes -= removed.bytes;
        usage.entries -= removed.entries + 1;
        return true;
      }
      return false;
    });
  }

  /// מחזירה את פרטי הרשומה ב-[relativePath], או `null` אם אינה קיימת.
  Future<PluginWorkspaceEntry?> statWorkspaceEntry({
    required String root,
    required String relativePath,
  }) async {
    final target = _resolve(root, relativePath);
    final type = await FileSystemEntity.type(target, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    if (type == FileSystemEntityType.directory) {
      return _entryOf(root, Directory(target));
    }
    if (type == FileSystemEntityType.file) return _entryOf(root, File(target));
    return null; // symlink או socket — אינם חלק מהמרחב הפרטי
  }

  Future<PluginWorkspaceEntry> _entryOf(
    String root,
    FileSystemEntity entity, {
    String? displayRoot,
  }) async {
    final canonicalRoot =
        displayRoot ?? canonicalizeNearestExisting(root) ?? root;
    final relative = p
        .relative(entity.path, from: canonicalRoot)
        .replaceAll(r'\', '/');
    final isDir = entity is Directory;
    FileStat? stat;
    DateTime? modified;
    try {
      stat = await entity.stat();
      modified = stat.modified;
    } catch (_) {
      modified = null; // נמחק בין הסריקה לקריאת ה-stat
    }
    return PluginWorkspaceEntry(
      path: relative == '.' ? '' : relative,
      name: p.basename(entity.path),
      isDirectory: isDir,
      // stat עלול להחזיר notFound בלי לזרוק; length משמר את כשל הקריאה.
      size: isDir || entity is! File
          ? 0
          : stat?.type == FileSystemEntityType.file
          ? stat!.size
          : await entity.length(),
      modified: modified,
    );
  }
}

/// התפוסה של מרחב אחד — מונה מתוחזק, לא סריקה בכל קריאה.
class _WorkspaceUsage {
  int bytes = 0;
  int entries = 0;
}
