import 'dart:io';
import 'dart:isolate';

import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;
import 'package:seforim_library_updater/seforim_library_updater.dart'
    show PatchApplyException;

/// SQLITE_BUSY: מסד נעול על ידי חיבור אחר. קוד התוצאה הראשי, בלי ביטי ההרחבה.
const int sqliteBusyCode = 5;

/// האם [error] (או הסיבה שהוא עוטף) הוא SQLITE_BUSY.
bool isSqliteBusy(Object? error) => sqliteBusyCause(error) != null;

/// שגיאת הנעילה של SQLite גם כשהיא עטופה בשגיאת החלת דלתא.
sqlite3.SqliteException? sqliteBusyCause(Object? error) => switch (error) {
  sqlite3.SqliteException(resultCode: sqliteBusyCode) => error,
  PatchApplyException(:final cause?) => sqliteBusyCause(cause),
  _ => null,
};

/// תיאור שגיאת SQLite ללוג: הקודים וההודעה ושם הפעולה, והשאילתה מקוצרת.
/// בלי פרמטרי השאילתה, שעלולים לשאת תוכן ספרים.
String describeSqliteError(Object? error) {
  if (error is! sqlite3.SqliteException) return '$error';
  final statement = error.causingStatement;
  return 'SqliteException(${error.extendedResultCode}): ${error.message}'
      '${error.explanation == null ? '' : ', ${error.explanation}'}'
      '${error.operation == null ? '' : ' [operation: ${error.operation}]'}'
      '${statement == null ? '' : ' [statement: ${statement.length > 160 ? '${statement.substring(0, 160)}…' : statement}]'}';
}

/// תקציב ההמתנה לנעילות SQLite בהחלת צעד דלתא.
class LibraryUpdateLockPolicy {
  /// busy_timeout בחיבור שממיר את מצב היומן.
  final Duration journalModeBusyTimeout;

  /// busy_timeout בכל ניסיון לתפוס נעילת כתיבה בלעדית במסלול ללא WAL.
  final Duration writeLockBusyTimeout;

  /// מספר הניסיונות לתפוס את נעילת הכתיבה לפני שמוותרים.
  final int writeLockAttempts;

  /// השהיה בין שני ניסיונות רצופים.
  final Duration writeLockRetryDelay;

  const LibraryUpdateLockPolicy({
    this.journalModeBusyTimeout = const Duration(seconds: 5),
    this.writeLockBusyTimeout = const Duration(seconds: 2),
    this.writeLockAttempts = 3,
    this.writeLockRetryDelay = const Duration(seconds: 1),
  }) : assert(writeLockAttempts > 0);
}

/// תוצאת ניסיון בודד להמיר את מצב היומן. record כדי לחצות גבול isolate.
typedef JournalModeAttempt = ({
  String? before,
  String? after,
  String? failure,
  int? code,
  int? extendedCode,
  int busyTimeoutMs,
  int elapsedMs,
});

/// תפיסת נעילות במסד הספרייה לצורך עדכון, ואבחון כשהנעילה נכשלת.
abstract final class LibraryDbLocks {
  /// ממיר את מצב היומן של [dbPath]; [JournalModeAttempt.failure] null בהצלחה.
  /// רץ ב-isolate: פתיחת הכתיבה וההמתנה לנעילה לא יחסמו את ה-UI.
  static Future<JournalModeAttempt> setJournalMode(
    String dbPath,
    String mode,
    Duration busyTimeout,
  ) => Isolate.run(() => _setJournalMode(dbPath, mode, busyTimeout));

  static JournalModeAttempt _setJournalMode(
    String dbPath,
    String mode,
    Duration busyTimeout,
  ) {
    final timer = Stopwatch()..start();
    String? before;
    int? effectiveTimeout;
    try {
      final db = sqlite3.sqlite3.open(dbPath);
      try {
        db.execute('PRAGMA busy_timeout = ${busyTimeout.inMilliseconds}');
        effectiveTimeout = _readInt(db, 'busy_timeout');
        before = _readText(db, 'journal_mode');
        if (mode == 'DELETE') {
          db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
        }
        final result = db.select('PRAGMA journal_mode=$mode');
        final actual = result.isEmpty
            ? null
            : result.first.values.first?.toString().toLowerCase();
        return (
          before: before,
          after: actual,
          failure: actual == mode.toLowerCase()
              ? null
              : 'journal_mode stayed ${actual ?? 'unknown'}',
          code: null,
          extendedCode: null,
          busyTimeoutMs: effectiveTimeout ?? busyTimeout.inMilliseconds,
          elapsedMs: timer.elapsedMilliseconds,
        );
      } finally {
        db.close();
      }
    } catch (e) {
      return (
        before: before,
        after: null,
        failure: e.toString(),
        code: e is sqlite3.SqliteException ? e.resultCode : null,
        extendedCode: e is sqlite3.SqliteException
            ? e.extendedResultCode
            : null,
        busyTimeoutMs: effectiveTimeout ?? busyTimeout.inMilliseconds,
        elapsedMs: timer.elapsedMilliseconds,
      );
    }
  }

  /// תופס נעילת כתיבה בלעדית ומשחרר אותה מיד, כדי לוודא שאף חיבור אחר לא
  /// מחזיק את המסד. זורק את [sqlite3.SqliteException] המקורית כשהתפיסה נכשלת.
  static Future<void> acquireExclusiveWriteLock(
    String dbPath,
    Duration busyTimeout,
  ) => Isolate.run(() {
    final db = sqlite3.sqlite3.open(dbPath);
    try {
      db.execute('PRAGMA busy_timeout = ${busyTimeout.inMilliseconds}');
      db.execute('BEGIN EXCLUSIVE');
      db.execute('ROLLBACK');
    } finally {
      db.close();
    }
  });

  /// מצב המסד והקובץ המצורף אחרי כשל: האם כל אחד נעול כרגע, ומצב היומן.
  /// הבדיקה קצרה (200ms) ולא משנה דבר.
  static Future<String> probeAfterFailure({
    required String dbPath,
    required String? patchPath,
  }) => Isolate.run(() {
    final main = _probeReadable(dbPath, exclusive: true);
    final patch = patchPath == null ? 'n/a' : _probeReadable(patchPath);
    return 'main=$main; patch=$patch';
  });

  static String _probeReadable(String path, {bool exclusive = false}) {
    try {
      final db = sqlite3.sqlite3.open(
        path,
        mode: exclusive
            ? sqlite3.OpenMode.readWrite
            : sqlite3.OpenMode.readOnly,
      );
      try {
        db.execute('PRAGMA busy_timeout = 200');
        if (exclusive) {
          db.execute('BEGIN EXCLUSIVE');
          db.execute('ROLLBACK');
        } else {
          db.select('SELECT count(*) FROM sqlite_master');
        }
        return 'free';
      } finally {
        db.close();
      }
    } on sqlite3.SqliteException catch (e) {
      return e.resultCode == sqliteBusyCode
          ? 'busy'
          : 'error(${e.extendedResultCode})';
    } catch (e) {
      return 'error(${e.runtimeType})';
    }
  }

  static int? _readInt(sqlite3.Database db, String pragma) {
    final rows = db.select('PRAGMA $pragma');
    final value = rows.isEmpty ? null : rows.first.values.first;
    return value is int ? value : int.tryParse('$value');
  }

  static String? _readText(sqlite3.Database db, String pragma) {
    final rows = db.select('PRAGMA $pragma');
    return rows.isEmpty ? null : rows.first.values.first?.toString();
  }
}

/// נתוני אבחון של צעד דלתא אחד, לכתיבה ל-errors.txt כשהנעילה נכשלת. אינו
/// כולל תוכן ספרים, פרמטרים של שאילתות או נתיבים אישיים.
class LibraryUpdateLockReport {
  final String runId;
  final int fromVersion;
  final int toVersion;
  final int stepIndex;
  final int totalSteps;
  final String dbPath;

  final List<JournalModeAttempt> walAttempts = [];
  final List<({bool acquired, int? code, int? extendedCode, int elapsedMs})>
  writeLockAttempts = [];

  /// שלב ה-apply האחרון שדווח (`attach`, `upserts`, `commit`...).
  String? lastStage;
  String? failureStage;
  int? dbVersionAfter;
  String? afterFailureProbe;
  String? reopenResult;
  String? rollbackResult;
  int applyElapsedMs = 0;

  LibraryUpdateLockReport({
    required this.runId,
    required this.fromVersion,
    required this.toVersion,
    required this.stepIndex,
    required this.totalSteps,
    required this.dbPath,
  });

  /// PatchApplier פותח transaction לפני שלב `migrations`; כל כשל אחריו מגולגל
  /// לאחור על ידו (לפי הקוד של החבילה), ולכן אין צורך בחיבור נוסף כדי לדעת.
  bool get transactionStarted => const {
    'migrations',
    'upserts',
    'deletes',
    'foreignKeyCheck',
    'verifyToHash',
    'commit',
  }.contains(lastStage);

  /// [applyStarted] false: רשומת הנסיגה מ-WAL, לפני שההחלה התחילה — שדות
  /// ההחלה והכשל עוד לא קיימים ולא יוצגו.
  Map<String, String?> toDetails({bool applyStarted = true}) {
    String sizeOf(String path) {
      try {
        final file = File(path);
        return file.existsSync() ? '${file.lengthSync()}B' : 'absent';
      } catch (_) {
        return 'unknown';
      }
    }

    String attemptText(JournalModeAttempt a) =>
        '${a.failure == null ? 'ok' : 'failed'} '
        '(before=${a.before}, after=${a.after}, '
        'code=${a.code}/${a.extendedCode}, '
        'busy_timeout=${a.busyTimeoutMs}ms, elapsed=${a.elapsedMs}ms)';

    final walAttemptLines = {
      for (final (i, attempt) in walAttempts.indexed)
        'WAL attempt ${i + 1}': attemptText(attempt),
    };
    if (!applyStarted) {
      return {
        'Run id': runId,
        'Step': '$fromVersion->$toVersion (${stepIndex + 1}/$totalSteps)',
        ...walAttemptLines,
        'Apply': 'n/a - not started; continuing without WAL',
        'Sidecars':
            'wal=${sizeOf('$dbPath-wal')}, shm=${sizeOf('$dbPath-shm')}',
      };
    }

    return {
      'Run id': runId,
      'Step': '$fromVersion->$toVersion (${stepIndex + 1}/$totalSteps)',
      'Failure stage': failureStage,
      'Last apply stage': lastStage,
      ...walAttemptLines,
      for (final (i, attempt) in writeLockAttempts.indexed)
        'Write-lock attempt ${i + 1}':
            '${attempt.acquired ? 'acquired' : 'busy'} '
            '(code=${attempt.code}/${attempt.extendedCode}, '
            'elapsed=${attempt.elapsedMs}ms)',
      if (lastStage != null)
        'Attached': 'patch (read-only, attached by PatchApplier)',
      'After-failure lock probe': afterFailureProbe,
      'Transaction started': '$transactionStarted',
      'Rollback': rollbackResult ?? 'not needed',
      'db_version after failure': '${dbVersionAfter ?? 'unknown'}',
      'Apply elapsed': '${applyElapsedMs}ms',
      'Sidecars': 'wal=${sizeOf('$dbPath-wal')}, shm=${sizeOf('$dbPath-shm')}',
      'Reopen after failure': reopenResult,
    };
  }
}
