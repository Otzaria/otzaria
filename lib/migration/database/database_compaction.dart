import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;

import 'daos/database.dart';
import 'sqlite3_utils.dart';

/// כיווץ כותב את כל הקובץ מחדש, ולכן רץ רק כשיש מה להרוויח: לפחות 1MB
/// פנוי (256 דפים של 4KB) וגם לפחות רבע מהקובץ.
const int _minFreePages = 256;
const double _minFreeRatio = 0.25;
const int _minCompactableBytes = _minFreePages * 4096;

/// תוצאת הערכת כדאיות לכיווץ קובץ SQLite.
class CompactionAssessment {
  const CompactionAssessment({
    required this.needsCompaction,
    required this.fileBytes,
    required this.estimatedCompactedBytes,
    required this.reclaimableBytes,
  });

  final bool needsCompaction;
  final int fileBytes;
  final int estimatedCompactedBytes;
  final int reclaimableBytes;
}

/// מכווץ את קובץ ה-DB של [database] אם יש מה להרוויח; מחזיר האם כווץ בפועל.
///
/// חיבור read-only חוזר מיד. `seforim.db` נפתח תמיד read-only, ולכן לעולם
/// לא ייכתב מכאן.
Future<bool> compactDatabaseIfFragmented(MyDatabase database) async {
  if (database.isReadOnly) return false;

  final fileBytes = await _fileSizeOrZero(database.path);
  if (fileBytes < _minCompactableBytes) return false;
  // בדיקה זולה על החיבור הפתוח, לפני spawn של isolate.
  if (!needsCompaction(await database.database, fileBytes)) return false;

  return compactSqliteFile(database.path);
}

/// מכווץ את קובץ ה-SQLite שב-[dbPath]; מחזיר האם הקובץ על הדיסק אכן קטן.
///
/// ה-VACUUM רץ ב-isolate נפרד: הוא סינכרוני, ועל קובץ של מאות MB היה מקפיא
/// את ה-UI. אינו יוצר את הקובץ אם אינו קיים.
Future<bool> compactSqliteFile(String dbPath) async {
  if (await _fileSizeOrZero(dbPath) < _minCompactableBytes) return false;
  return Isolate.run(() => _compactFile(dbPath));
}

/// מעריך במהירות האם כדאי לכווץ את [dbPath] וכמה מקום צפוי להתפנות.
///
/// מחזיר `null` מיד (בלי לפתוח את SQLite) כשהקובץ חסר או קטן מהסף.
Future<CompactionAssessment?> assessDatabaseCompaction(
  String dbPath, {
  int minFreePages = _minFreePages,
  double minFreeRatio = _minFreeRatio,
  int? minFreeBytes,
}) async {
  final fileBytes = await _fileSizeOrZero(dbPath);
  if (fileBytes <
      math.min(_minCompactableBytes, minFreeBytes ?? _minCompactableBytes)) {
    return null;
  }

  return Isolate.run(
    () => _assessFile(
      dbPath,
      fileBytes,
      minFreePages: minFreePages,
      minFreeRatio: minFreeRatio,
      minFreeBytes: minFreeBytes,
    ),
  );
}

CompactionAssessment _assessFile(
  String dbPath,
  int fileBytes, {
  required int minFreePages,
  required double minFreeRatio,
  required int? minFreeBytes,
}) {
  final db = sqlite3.sqlite3.open(dbPath, mode: sqlite3.OpenMode.readOnly);
  try {
    db.execute('PRAGMA busy_timeout=5000');
    final metrics = _readDbMetrics(db);
    final shouldCompact = _needsCompactionFromMetrics(
      metrics,
      fileBytes,
      minFreePages: minFreePages,
      minFreeRatio: minFreeRatio,
      minFreeBytes: minFreeBytes,
    );
    final estimatedCompactedBytes =
        (metrics.pageCount - metrics.freePages).clamp(0, metrics.pageCount) *
        metrics.pageSize;
    final reclaimableBytes = math.max(0, fileBytes - estimatedCompactedBytes);

    return CompactionAssessment(
      needsCompaction: shouldCompact,
      fileBytes: fileBytes,
      estimatedCompactedBytes: estimatedCompactedBytes,
      reclaimableBytes: reclaimableBytes,
    );
  } finally {
    db.close();
  }
}

/// יוצר עותק מכווץ של [dbPath] לתוך [tempPath] ב-isolate נפרד באמצעות
/// `VACUUM INTO`, מבלי לחסום קוראים מקבילים (נפתח ב-`OpenMode.readOnly`).
///
/// מחזיר את נתיב קובץ היעד בהצלחה, או `null` בכשל (תוך ניקוי שקט).
Future<String?> vacuumIntoTempFile(
  String dbPath, {
  String? tempPath,
  int cacheSizeKib = 131072,
}) async {
  if (cacheSizeKib <= 0) {
    throw ArgumentError.value(cacheSizeKib, 'cacheSizeKib', 'must be positive');
  }
  if (!await File(dbPath).exists()) return null;
  final targetPath = tempPath ?? '$dbPath.compact.tmp';
  return Isolate.run(
    () => _vacuumIntoTempFile(dbPath, targetPath, cacheSizeKib),
  );
}

/// האם שווה לכווץ את [db]. [fileBytes] הוא גודל הקובץ על הדיסק.
///
/// שני מצבים מזכים בכיווץ:
/// - הצטברו מספיק דפים פנויים (מחיקות שלא הוקטנו).
/// - הקובץ גדול מהתוכן הלוגי — סימן ל-VACUUM קודם שה-checkpoint שלו נחסם
///   על ידי קורא. במצב הזה ה-freelist כבר ריק, ולכן בלי הבדיקה הזו הקובץ
///   היה נשאר גדול לנצח.
bool needsCompaction(
  sqlite3.Database db,
  int fileBytes, {
  int minFreePages = _minFreePages,
  double minFreeRatio = _minFreeRatio,
  int? minFreeBytes,
}) {
  return _needsCompactionFromMetrics(
    _readDbMetrics(db),
    fileBytes,
    minFreePages: minFreePages,
    minFreeRatio: minFreeRatio,
    minFreeBytes: minFreeBytes,
  );
}

({int pageSize, int pageCount, int freePages}) _readDbMetrics(
  sqlite3.Database db,
) {
  final pageSize = firstIntValue(db.select('PRAGMA page_size')) ?? 4096;
  final pageCount = firstIntValue(db.select('PRAGMA page_count')) ?? 0;
  final freePages = firstIntValue(db.select('PRAGMA freelist_count')) ?? 0;
  return (pageSize: pageSize, pageCount: pageCount, freePages: freePages);
}

bool _needsCompactionFromMetrics(
  ({int pageSize, int pageCount, int freePages}) metrics,
  int fileBytes, {
  required int minFreePages,
  required double minFreeRatio,
  required int? minFreeBytes,
}) {
  final effectiveMinBytes = minFreeBytes ?? _minCompactableBytes;
  final walExcessBytes = fileBytes - metrics.pageCount * metrics.pageSize;
  if (walExcessBytes >= effectiveMinBytes &&
      (minFreeRatio <= 0 || walExcessBytes >= fileBytes * minFreeRatio)) {
    return true;
  }

  final freeBytes = metrics.freePages * metrics.pageSize;
  return (freeBytes >= effectiveMinBytes ||
          (minFreeBytes == null && metrics.freePages >= minFreePages)) &&
      metrics.freePages >= metrics.pageCount * minFreeRatio;
}

/// גוף הכיווץ — רץ ב-isolate של [compactSqliteFile].
///
/// פותח חיבור משלו ב-sqlite3 גולמי, בלי סכמה ובלי DAOs, כדי שלא יידרש
/// QueryLoader (שנשען על assets ואינו זמין ב-isolate נקי).
bool _compactFile(String dbPath) {
  final db = sqlite3.sqlite3.open(dbPath);
  try {
    // חיבורים אחרים מחזיקים את הקובץ פתוח; בלי המתנה על הנעילה הכיווץ היה
    // נכשל בכל פעם שמישהו קורא במקביל.
    db.execute('PRAGMA busy_timeout=5000');

    if (!needsCompaction(db, File(dbPath).lengthSync())) return false;

    // VACUUM בונה עותק זמני של כל ה-DB; temp_store=MEMORY (ברירת מחדל
    // בחלק מהבילדים) היה ממקם אותו ב-RAM — כגודל הקובץ כולו.
    db.execute('PRAGMA temp_store=FILE');
    db.execute('PRAGMA cache_size=-65536');
    db.execute('VACUUM');
    return _truncateWal(db);
  } catch (_) {
    // כיווץ הוא אופטימיזציה בלבד — כשל (נעילה, אין מקום בדיסק) לא אמור
    // להפיל את הפעולה שקראה לו.
    return false;
  } finally {
    db.close();
  }
}

String? _vacuumIntoTempFile(
  String dbPath,
  String targetPath,
  int cacheSizeKib,
) {
  // VACUUM INTO נכשל אם קובץ היעד כבר קיים (למשל משארית קריסה קודמת).
  _deleteTempFilesQuietly(targetPath);

  sqlite3.Database? db;
  try {
    db = sqlite3.sqlite3.open(dbPath, mode: sqlite3.OpenMode.readOnly);
    db.execute('PRAGMA busy_timeout=5000');
    db.execute('PRAGMA temp_store=FILE');
    db.execute('PRAGMA cache_size=-$cacheSizeKib');
    db.execute('PRAGMA threads=4');
    try {
      db.execute('PRAGMA mmap_size=268435456');
    } catch (_) {
      // פלטפורמה שאינה תומכת ב-mmap ממשיכה עם I/O רגיל.
    }
    db.execute('VACUUM INTO ?', [targetPath]);
  } catch (_) {
    db?.close();
    db = null;
    _deleteTempFilesQuietly(targetPath);
    return null;
  } finally {
    db?.close();
  }

  final outFile = File(targetPath);
  if (!outFile.existsSync() || outFile.lengthSync() <= 0) {
    _deleteTempFilesQuietly(targetPath);
    return null;
  }
  return targetPath;
}

void _deleteTempFilesQuietly(String basePath) {
  for (final suffix in const ['', '-wal', '-shm']) {
    try {
      final file = File('$basePath$suffix');
      if (file.existsSync()) {
        file.deleteSync();
      }
    } catch (_) {}
  }
}

/// מרוקן את יומן ה-WAL לתוך הקובץ הראשי; מחזיר האם הושלם.
///
/// בלי זה תוצאת ה-VACUUM נשארת ביומן והקובץ הראשי לא מתכווץ כלל. ה-PRAGMA
/// אינו זורק כשקורא מקביל חוסם אותו — הוא מחזיר busy=1 בעמודה הראשונה,
/// ולכן חובה לבדוק את התוצאה ולא להניח הצלחה.
bool _truncateWal(sqlite3.Database db) {
  final result = db.select('PRAGMA wal_checkpoint(TRUNCATE)');
  if (result.isEmpty) return true;
  return (result.first.values.first as int? ?? 0) == 0;
}

Future<int> _fileSizeOrZero(String path) async {
  final file = File(path);
  return await file.exists() ? file.length() : 0;
}
