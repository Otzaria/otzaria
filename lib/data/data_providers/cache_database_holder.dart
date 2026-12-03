import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/migration/database/sqlite3_utils.dart';
import 'package:path/path.dart' as p;
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/database/database_compaction.dart';

/// סינגלטון שמחזיק את ה-DB וה-repository הכתיבים למטמונים תפעוליים.
///
/// ה-DB עצמו (`cache.db`) משתמש באותה סכמה ובאותם DAOs כמו `seforim.db`,
/// אך הוא קובץ נפרד וכתיב בתיקיית מסדי הנתונים הפעילה. ההפרדה מאפשרת
/// ל-`seforim.db` הרשמי להיפתח read-only — כתיבות מטמון בזמן ריצה
/// (כגון מטמון ה-outline של קובצי PDF חיצוניים) זורמות לכאן במקום.
///
/// המופע מאותחל בעצלתיים — בקריאה הראשונה ל-[repository].
class CacheDatabaseHolder {
  CacheDatabaseHolder._();

  static final CacheDatabaseHolder instance = CacheDatabaseHolder._();

  MyDatabase? _database;
  SeforimRepository? _repository;
  Future<SeforimRepository>? _initFuture;
  Future<void>? _closeFuture;
  Future<void>? _reopenAfter;

  /// מחזיר את ה-repository הכתיב של המטמון, מאתחל אם צריך.
  ///
  /// אם האתחול נכשל (DB נעול, נתיב חסר הרשאות וכו'), ה-Future שנשמר
  /// מאופס כדי שקריאה חוזרת תנסה לפתוח את ה-DB מחדש במקום להחזיר את
  /// אותה שגיאה לנצח.
  Future<SeforimRepository> get repository => _openRepository();

  Future<SeforimRepository> _openRepository() {
    final moving = _reopenAfter;
    if (moving != null) return moving.then((_) => _openRepository());
    final closing = _closeFuture;
    if (closing != null) {
      // מאפשר להמשכי close להחליף את הקובץ לפני פתיחה חוזרת.
      return closing.then((_) => Future(_openRepository));
    }
    if (_repository != null) return Future.value(_repository!);
    return _initFuture ??= _initialize().onError<Object>((error, stackTrace) {
      _initFuture = null;
      throw error;
    });
  }

  /// ה-repository רק אם כבר אותחל — בלי לפתוח את `cache.db`.
  SeforimRepository? get repositoryIfInitialized => _repository;

  /// נתיב ה-DB. שימושי בזרימות isolate שצריכות לפתוח את הקובץ ישירות.
  static Future<String> resolveDbPath() => AppPaths.resolveCacheDbPath();

  /// מכווץ את `cache.db` אם הצטברו בו דפים פנויים; מחזיר האם כווץ בפועל.
  ///
  /// מטמון ה-docx/epub שומר את הטקסט המלא של כל ספר חיצוני שנפתח (כולל
  /// base64 של תמונות), וה-prune לפי TTL משחרר את הדפים אך משאיר את הקובץ
  /// בגודל השיא שלו.
  ///
  /// רץ ב-isolate נפרד: VACUUM הוא סינכרוני, ועל מטמון של מאות MB הוא היה
  /// מקפיא את ה-UI לשניות. אינו יוצר את הקובץ אם עדיין אין כזה — משתמש
  /// שלא פתח ספר חיצוני מעולם לא יקבל cache.db ריק בגללו.
  Future<bool> compactIfFragmented() => resolveDbPath().then(compactSqliteFile);

  Future<SeforimRepository> _initialize() async {
    final dbPath = await AppPaths.resolveCacheDbPath();
    debugPrint('🗂️ [CacheDB] Opening cache.db at $dbPath');
    final db = await MyDatabase.openWritableInBackground(dbPath);
    final repo = SeforimRepository(db);
    try {
      await repo.ensureInitialized();
    } catch (e) {
      // כשל באתחול — סוגרים את החיבור כדי לא להדליף קובץ פתוח/נעול.
      db.close();
      rethrow;
    }
    _database = db;
    _repository = repo;
    return repo;
  }

  /// סוגר את ה-DB, גם כשפתיחה עוד בדרך. [reopenAfter] מושלם בסיום העברה.
  Future<void> close({Future<void>? reopenAfter}) {
    if (reopenAfter != null) {
      _reopenAfter = reopenAfter;
      unawaited(
        reopenAfter.then((_) {
          if (identical(_reopenAfter, reopenAfter)) _reopenAfter = null;
        }),
      );
    }
    return _closeFuture ??= _close().whenComplete(() => _closeFuture = null);
  }

  Future<void> _close() async {
    await _initFuture?.then<void>((_) {}, onError: (Object _) {});
    final database = _database;
    _database = null;
    _repository = null;
    _initFuture = null;
    await database?.retireCacheInBackground();
    if (_reopenAfter == null) return;

    final path =
        database?.path ?? p.join(await AppPaths.getDatabasesPath(), 'cache.db');
    final wal = File('$path-wal');
    if ((await wal.stat()).size <= 0) return;

    // WAL יכול להישאר אחרי כשל קודם או סגירה כפויה, גם בלי חיבור במאגר.
    if (database == null) {
      await compute(
        _checkpointExistingCache,
        path,
        debugLabel: 'CacheCheckpoint',
      );
      if ((await wal.stat()).size <= 0) return;
    }
    throw StateError('Cache WAL is still active');
  }
}

void _checkpointExistingCache(String path) {
  final db = openSecondaryWritableConnection(
    path,
    'CacheCheckpoint',
    mode: OpenMode.readWrite,
  );
  try {
    checkpointWal(db);
  } finally {
    db.close();
  }
}
