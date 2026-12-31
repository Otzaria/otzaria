import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/migration/database/sqlite3_utils.dart';
import 'package:path/path.dart' as p;

/// מסד מצב המשתמש המשותף לכל החלונות: היסטוריה, סימניות, שולחנות, סשני
/// חלונות ותורי דיווח.
///
/// חיבור אחד ב-isolate לכל החלונות (WAL); הנעילה של SQLite חשובה רק מול
/// תהליך אחר (גיבוי, checkpoint) ומול [enqueueWrite], שכותב מחיבור משני.
class UserStateDatabase {
  UserStateDatabase._();

  static final UserStateDatabase instance = UserStateDatabase._();

  /// טבלאות הטיוטה נפרדות ואינן משנות את החוזה שקוראי התור מכירים.
  static const int _schemaVersion = 1;

  /// כתיבה ב-isolate הנוכחי: FakeAsync של `testWidgets` אינו מקבל את התשובה
  /// מ-`Isolate.run`, ובדיקות שמריצות את האפליקציה כולה היו נתקעות.
  static bool debugWriteInline = false;

  Database? _database;
  String? _pathOverride;
  String? _path;
  List<(String, List<Object?>)>? _openWriteBatch;
  Future<void>? _writeTail;
  Future<Database>? _opening;
  final Set<Future<void>> _activeReads = {};
  Future<bool>? _recovery;
  final Set<String> _recoveredPaths = {};
  int _recoveryAttempts = 0;

  /// הפתיחה האחרונה יצרה את הקובץ — אין בו עדיין גרסת סכמה.
  bool get createdOnOpen => _createdOnOpen;
  bool _createdOnOpen = false;

  /// פותח את המסד בנתיב הזה במקום בתיקיית המסדים; לבדיקות בלבד.
  @visibleForTesting
  static UserStateDatabase openAt(String path) =>
      UserStateDatabase._().._pathOverride = path;

  @visibleForTesting
  void overridePath(String path) {
    close();
    _pathOverride = path;
  }

  /// המסד הפתוח, אחרי הכתיבות שכבר בתור: כתיבה על החיבור הזה בזמן שאצווה
  /// נכתבת ב-isolate הייתה נחסמת על הנעילה שלה, על ה-UI.
  Future<Database> get database async {
    // בלי כתיבה ממתינה אין await: מתחת ל-FakeAsync הוא לא היה מתקדם.
    if (_writeTail case final tail?) await _settled(tail);
    return _connection();
  }

  Future<Database> _connection() async {
    if (_database case final open?) return open;
    return _opening ??= _openConnection().whenComplete(() => _opening = null);
  }

  Future<Database> _openConnection() async {
    final path =
        _pathOverride ?? await AppPaths.resolveNotesDbPath('user_state.db');
    if (_recovery case final running?) await running;
    if (_database case final db?) return db;
    final pending = _pendingRecovery(path);
    if (debugWriteInline ? pending.existsSync() : await pending.exists()) {
      await _runRecoveryJob(path, _finishPendingRecovery);
    }
    try {
      return _database = _open(path);
    } catch (error) {
      if (!isCorruptionError(error) || !await _recover(path, error)) rethrow;
      final db = _database;
      if (db == null) rethrow;
      return db;
    }
  }

  /// המסד הפתוח, כשכבר נפתח; לקוראים סינכרוניים שרצים אחרי האתחול.
  Database? get openDatabase => _database;

  Database _open(String path) {
    _path = path;
    // ההמתנה חוסמת את ה-thread המשותף לכל החלונות, ולכן קצרה: היא עוזרת
    // רק מול תהליך אחר (גיבוי, checkpoint).
    final db = openWritableDatabase(
      path,
      'UserStateDatabase',
      busyTimeoutMs: 1000,
    );
    try {
      _createSchema(db);
      _migrateSchema(db);
    } catch (_) {
      // קובץ שנשאר פתוח לא היה זז הצידה ב-[_recover].
      db.close();
      rethrow;
    }
    return db;
  }

  static void _createSchema(Database db) {
    db.execute('''
      CREATE TABLE IF NOT EXISTS lists (
        box TEXT NOT NULL,
        key TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (box, key)
      )
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS window_sessions (
        slot INTEGER PRIMARY KEY,
        tabs_json TEXT NOT NULL,
        current_index INTEGER NOT NULL,
        active_workspace_id TEXT,
        bounds_json TEXT,
        plugin_closure_seq INTEGER,
        updated_at INTEGER NOT NULL
      )
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS pending_reports (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        kind TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        created_at INTEGER NOT NULL
      )
    ''');
    db.execute(
      'CREATE INDEX IF NOT EXISTS pending_reports_kind ON pending_reports(kind)',
    );
    // Drafts deliberately have no row in pending_reports. The offline updater
    // and report exporters only read the explicit outgoing queues.
    db.execute('''
      CREATE TABLE IF NOT EXISTS report_drafts (
        id TEXT PRIMARY KEY,
        kind TEXT NOT NULL,
        title TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        revision INTEGER NOT NULL
      )
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS report_draft_attachments (
        draft_id TEXT PRIMARY KEY REFERENCES report_drafts(id) ON DELETE CASCADE,
        payload_json TEXT NOT NULL
      )
    ''');
  }

  void _migrateSchema(Database db) {
    final current = firstIntValue(db.select('PRAGMA user_version')) ?? 0;
    _createdOnOpen = current == 0;
    // לפי העמודות ולא לפי הגרסה: גרסה קודמת של התוכנה שפותחת את המסד אחר
    // כך אינה מורידה את המספר, ואינה מכירה את העמודה (#7883).
    final sessionColumns = db
        .select('PRAGMA table_info(window_sessions)')
        .map((row) => row['name']);
    if (!sessionColumns.contains('plugin_closure_seq')) {
      db.execute(
        'ALTER TABLE window_sessions ADD COLUMN plugin_closure_seq INTEGER',
      );
    }
    if (current >= _schemaVersion) return;
    db.execute('PRAGMA user_version = $_schemaVersion');
  }

  /// מריץ את [statements] בטרנזקציה ב-isolate, אחרי הכתיבות שקדמו; מה
  /// שמצטבר בינתיים — באצווה אחת.
  Future<void> enqueueWrite(List<(String, List<Object?>)> statements) {
    if (_openWriteBatch case final open?) {
      open.addAll(statements);
      return _writeTail!;
    }
    final batch = _openWriteBatch = [...statements];
    final tail = _writeTail = _runWriteBatch(_writeTail, batch);
    _settled(tail).then((_) {
      if (identical(_writeTail, tail)) _writeTail = null;
    });
    return tail;
  }

  /// מנקז את כל הכתיבות, גם אלה שנכנסו בזמן הניקוז.
  Future<void> flushWrites() async {
    for (var tail = _writeTail; tail != null; tail = _writeTail) {
      await _settled(tail);
    }
  }

  /// מריץ את [body] בתור הכתיבות: אחרי מה שקדם, ו-[database] ממתין לו.
  /// [body] מקבל את החיבור הראשי, לקריאה בלבד.
  Future<R> runInWriteQueue<R>(Future<R> Function(Database db) body) {
    _openWriteBatch = null;
    final result = _runAfter(_writeTail, body);
    final tail = _writeTail = _settled(result);
    tail.then((_) {
      if (identical(_writeTail, tail)) _writeTail = null;
    });
    return result;
  }

  Future<R> _runAfter<R>(
    Future<void>? previous,
    Future<R> Function(Database db) body,
  ) async {
    if (previous != null) await _settled(previous);
    await _connection();
    return _retryAfterRecovery(() async => body(await _connection()));
  }

  /// מריץ את [body] על חיבור משני ב-isolate מתוך [runInWriteQueue].
  Future<R> runOnWriteConnection<R>(FutureOr<R> Function(Database db) body) =>
      _onWriteConnection(_path!, body, inline: debugWriteInline);

  /// קריאה בחיבור לקריאה בלבד, אחרי החלפה פעילה של קובץ המסד.
  Future<R> runOnReadConnection<R>(R Function(Database db) read) async {
    while (_recovery != null) {
      await _recovery;
    }
    final job = _readJob(_path!, read);
    final result = debugWriteInline
        ? Future.sync(job)
        : Isolate.run(job, debugName: 'UserStateRead');
    final settled = _settled(result);
    _activeReads.add(settled);
    settled.whenComplete(() => _activeReads.remove(settled));
    return result;
  }

  static R Function() _readJob<R>(String path, R Function(Database db) read) =>
      () {
        final db = sqlite3.open(path, mode: OpenMode.readOnly);
        try {
          db.execute('PRAGMA busy_timeout=5000');
          return read(db);
        } finally {
          db.close();
        }
      };

  Future<void> _runWriteBatch(
    Future<void>? previous,
    List<(String, List<Object?>)> batch,
  ) async {
    if (previous != null) await _settled(previous);
    _openWriteBatch = null;
    await _connection();
    await _retryAfterRecovery(() => runOnWriteConnection(_batchWriter(batch)));
  }

  /// מריץ את [run]; כשהמסד פגום — מעביר אותו הצידה ומנסה פעם אחת שוב.
  Future<R> _retryAfterRecovery<R>(Future<R> Function() run) async {
    try {
      return await run();
    } catch (error) {
      if (!isCorruptionError(error) || !await _recover(_path!, error)) rethrow;
      return run();
    }
  }

  // static: closure בתוך מתודת מופע הייתה לוכדת את this ונכשלת בשליחה.
  static void Function(Database db) _batchWriter(
    List<(String, List<Object?>)> batch,
  ) =>
      (db) => withTransaction(db, () {
        for (final (sql, args) in batch) {
          db.execute(sql, args);
        }
      });

  static Future<R> _onWriteConnection<R>(
    String path,
    FutureOr<R> Function(Database db) write, {
    required bool inline,
  }) {
    if (inline) return Future.sync(() => _withWriteConnection(path, write));
    return Isolate.run(
      () => _withWriteConnection(path, write),
      debugName: 'UserStateWrite',
    );
  }

  static Future<R> _withWriteConnection<R>(
    String path,
    FutureOr<R> Function(Database db) write,
  ) async {
    final db = openSecondaryWritableConnection(path, 'UserStateWrite');
    try {
      return await write(db);
    } finally {
      db.close();
    }
  }

  /// SQLITE_CORRUPT או SQLITE_NOTADB (#7017). שגיאה שחצתה isolate כטקסט
  /// מזוהה לפי "SqliteException(N)".
  @visibleForTesting
  static bool isCorruptionError(Object error) {
    final int? code;
    if (error is SqliteException) {
      code = error.resultCode;
    } else {
      final match = RegExp(r'^SqliteException\((\d+)\)').firstMatch('$error');
      code = int.tryParse(match?.group(1) ?? '');
    }
    return code != null &&
        const {
          SqlError.SQLITE_CORRUPT,
          SqlError.SQLITE_NOTADB,
        }.contains(code & 0xFF);
  }

  /// פעם אחת לכל נתיב: מעביר את הקובץ הפגום הצידה, מעתיק ממנו למסד חדש את
  /// השורות שעוד נקראות, ופותח את החדש.
  Future<bool> _recover(String path, Object error) {
    if (_recovery case final running?) return running;
    if (_recoveredPaths.contains(path) || _recoveryAttempts >= 3) {
      return Future.value(false);
    }
    _recoveryAttempts++;
    final run = _recovery = _recoverOnce(path, error).then((recovered) {
      if (recovered) _recoveredPaths.add(path);
      return recovered;
    });
    run.whenComplete(() => _recovery = null).ignore();
    return run;
  }

  Future<bool> _recoverOnce(String path, Object error) async {
    final db = _database;
    _database = null;
    try {
      // קריאה פתוחה ב-isolate מונעת ב-Windows את העברת הקובץ הצידה.
      if (_activeReads.isNotEmpty) {
        await Future.wait(_activeReads);
      }
      db?.close();
      final (aside, salvaged) = await _runRecoveryJob(path, _recoverOnDisk);
      _database = _open(path);
      ErrorLogFile.appendInBackground(
        title: 'מסד מצב המשתמש היה פגום ונוצר מחדש',
        error: error,
        details: {
          'הקובץ הפגום': aside,
          for (final MapEntry(:key, :value) in salvaged.entries)
            'שורות ב-$key': '$value',
        },
      );
      return true;
    } catch (recoveryError, stackTrace) {
      ErrorLogFile.appendInBackground(
        title: 'שחזור מסד מצב המשתמש נכשל',
        error: recoveryError,
        stackTrace: stackTrace,
        details: {'שגיאת המקור': '$error', 'המסד': path},
      );
      return false;
    }
  }

  static Future<R> _runRecoveryJob<R>(String path, R Function(String) work) =>
      debugWriteInline
      ? Future.sync(() => work(path))
      : Isolate.run(() => work(path), debugName: 'UserStateSalvage');

  static Directory _pendingRecovery(String path) =>
      Directory('$path.corrupt-pending');

  static const _replacementName = 'replacement.db';

  static (String, Map<String, int>) _recoverOnDisk(String path) {
    final pending = _pendingRecovery(path);
    if (pending.existsSync()) {
      throw FileSystemException('Recovery is already pending', pending.path);
    }
    pending.createSync();
    final original = p.join(pending.path, 'original.db');
    final replacement = p.join(pending.path, _replacementName);
    final Map<String, int> counts;
    try {
      counts = _salvage(path, replacement);
      File(path).renameSync(original);
      _moveSidecars(path, original);
      if (File(path).existsSync()) throw _unexpectedDatabase(path);
      File(replacement).renameSync(path);
    } catch (_) {
      _finishPendingRecovery(path);
      rethrow;
    }
    return (_finishPendingRecovery(path)!, counts);
  }

  static String? _finishPendingRecovery(String path) {
    final pending = _pendingRecovery(path);
    if (!pending.existsSync()) return null;
    final original = File(p.join(pending.path, 'original.db'));
    if (original.existsSync()) {
      // אם ההחלפה נקטעה, מחזירים את המסד רק אחרי שכל קובצי הליווי במקומם.
      if (!File(path).existsSync()) {
        _moveSidecars(original.path, path);
        original.renameSync(path);
      } else {
        if (File(p.join(pending.path, _replacementName)).existsSync()) {
          throw _unexpectedDatabase(path);
        }
        final archive =
            '$path.corrupt-${DateTime.now().microsecondsSinceEpoch}';
        try {
          return p.join(pending.renameSync(archive).path, 'original.db');
        } on FileSystemException catch (error) {
          debugPrint('[UserStateDatabase] archive rename failed: $error');
          return original.path;
        }
      }
    }
    pending.deleteSync(recursive: true);
    return null;
  }

  static FileSystemException _unexpectedDatabase(
    String path,
  ) => FileSystemException(
    'Active database appeared before recovery could publish its replacement',
    path,
  );

  static void _moveSidecars(String from, String to) {
    for (final suffix in ['-wal', '-shm', '-journal']) {
      final sidecar = File('$from$suffix');
      if (sidecar.existsSync()) sidecar.renameSync('$to$suffix');
    }
  }

  static const _tables = [
    'lists',
    'window_sessions',
    'pending_reports',
    'report_drafts',
    'report_draft_attachments',
  ];

  /// מעתיק שורה אחר שורה עד העמוד הפגום הראשון בכל טבלה; מחזיר כמה שורות
  /// הועתקו מכל טבלה.
  static Map<String, int> _salvage(String from, String to) {
    // מסד ב-DELETE מועבר למקומו כקובץ אחד, לאחר ה-COMMIT והסגירה.
    final target = sqlite3.open(to);
    final counts = <String, int>{};
    try {
      target.execute('PRAGMA journal_mode=DELETE');
      withTransaction(target, () {
        _createSchema(target);
        final source = sqlite3.open(from, mode: OpenMode.readOnly);
        try {
          source.execute('BEGIN');
          for (final table in _tables) {
            counts[table] = _copyTable(source, target, table);
          }
          _restoreReportSequence(source, target);
        } finally {
          source.close();
        }
        target.execute('PRAGMA user_version = $_schemaVersion');
      });
    } finally {
      target.close();
    }
    return counts;
  }

  static int _copyTable(Database source, Database target, String table) {
    final PreparedStatement query;
    try {
      query = source.prepare('SELECT * FROM $table');
    } on SqliteException catch (error) {
      if (_unreadableTable(error, table)) return 0;
      rethrow;
    }
    var copied = 0;
    try {
      final rows = query.selectCursor();
      while (_nextRow(rows)) {
        final row = rows.current;
        final columns = row.keys.join(', ');
        final marks = List.filled(row.length, '?').join(', ');
        target.execute(
          'INSERT OR IGNORE INTO $table ($columns) VALUES ($marks)',
          row.values.toList(),
        );
        copied += target.updatedRows;
      }
    } finally {
      query.close();
    }
    return copied;
  }

  static void _restoreReportSequence(Database source, Database target) {
    final int? sequence;
    try {
      sequence = firstIntValue(
        source.select('''
        SELECT max(seq) FROM sqlite_sequence
        WHERE name = 'pending_reports' AND typeof(seq) = 'integer'
      '''),
      );
    } on SqliteException catch (error) {
      if (_unreadableTable(error, 'sqlite_sequence')) return;
      rethrow;
    }
    if (sequence == null) return;

    // שליחה שכבר החלה עשויה למחוק לפי rowid אחרי שהשחזור מסתיים.
    target.execute(
      "DELETE FROM sqlite_sequence WHERE name = 'pending_reports'",
    );
    target.execute(
      '''
      INSERT INTO sqlite_sequence (name, seq)
      SELECT 'pending_reports', max(?, coalesce(max(id), 0)) FROM pending_reports
    ''',
      [sequence],
    );
  }

  static bool _unreadableTable(SqliteException error, String table) =>
      isCorruptionError(error) ||
      (error.resultCode == SqlError.SQLITE_ERROR &&
          error.message == 'no such table: $table');

  /// שגיאה באמצע הסריקה עוצרת אותה, ומה שכבר הועתק נשמר.
  static bool _nextRow(IteratingCursor rows) {
    try {
      return rows.moveNext();
    } on SqliteException catch (error) {
      if (isCorruptionError(error)) return false;
      rethrow;
    }
  }

  static Future<void> _settled(Future<Object?> future) =>
      future.then((_) {}, onError: (_) {});

  /// סוגר את החיבור; הפתיחה הבאה דרך [database] תפתח מחדש.
  void close() {
    final db = _database;
    if (db != null) closeWithCheckpoint(db);
    _database = null;
  }

  /// סוגר ופותח מחדש — אחרי שינוי נתיב הספרייה, שמזיז את תיקיית המסדים.
  ///
  /// ⚠️ פותח מיד ולא בעצלות: `TabsRepository.loadTabs` קורא סינכרונית
  /// מהמסד הפתוח, ואחרי `RestartWidget` הוא רץ לפני כל `await` אחר.
  Future<void> reopen() async {
    await flushWrites();
    close();
    await database;
  }
}
