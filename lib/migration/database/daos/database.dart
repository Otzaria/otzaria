import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;

import 'author_dao.dart';
import 'book_dao.dart';
import 'category_dao.dart';
import 'docx_text_cache_dao.dart';
import 'line_dao.dart';
import 'line_dh_dao.dart';
import 'line_ref_dao.dart';
import 'link_dao.dart';
import 'pdf_anchor_cache_dao.dart';
import 'pdf_outline_cache_dao.dart';
import 'pub_date_dao.dart';
import 'pub_place_dao.dart';
import 'toc_dao.dart';
import 'toc_text_dao.dart';
import 'topic_dao.dart';
import '../book_read.dart';
import '../db_capabilities.dart';
import '../query_loader.dart';
import '../sqlite3_utils.dart';
import '../untrusted_database.dart';

part 'database_schema.dart';

typedef CapabilitiesProbeRunner = Future<(int, DbCapabilities?)> Function(
  (int, DbCapabilities?) Function(),
);

class MyDatabase {
  // הקובץ מוחזק ברמת המופע, לא static. זה מאפשר ליצור כמה מופעים
  // (למשל seforim.db לצד user_books.db) שלא יתנגשו זה בזה.
  sqlite3.Database? _database;
  final String _path;

  /// כשהוא true, ה-DB נפתח read-only: ללא יצירת קובצי WAL, ללא DDL
  /// (`CREATE TABLE`), ועם `PRAGMA query_only=ON`. משמש כדי לפתוח את
  /// `seforim.db` הרשמי בלי לדרוש הרשאת כתיבה. ברירת המחדל היא כתיב
  /// (false) כדי לשמר את התנהגות user_books.db / cache.db / ה-generator.
  final bool _readOnly;

  /// מסד שאינו בשליטת התוכנה — נפתח מוקשח דרך [openUntrustedReadOnlyDatabase].
  final bool _untrusted;
  final bool _immutable;

  /// seforim.db הרשמי: רק בו מותר לבחור שאילתות שנשענות על האינדקסים שלו.
  final bool _official;

  final BookReadDelegate? bookReadDelegate;

  /// חיבור ה-UI למסד הרשמי בודק סכמה על חיבור נפרד מחוץ ל-UI (#7832).
  final CapabilitiesProbeRunner? _runBackgroundCapabilitiesProbe;

  Future<T> readBooks<T>(
    BookReadOperation operation,
    List<Object?> arguments, {
    bool includeRelations = false,
  }) async {
    _checkNotRetired();
    final result = await bookReadDelegate!(
      operation,
      arguments,
      includeRelations: includeRelations,
    );
    _checkNotRetired();
    return result as T;
  }

  /// האם החיבור נפתח במצב read-only.
  bool get isReadOnly => _readOnly;

  /// היעד לפתיחת אותו קובץ ב-isolate אחר, באותה רמת הקשחה.
  ReadOnlyDbTarget get readOnlyTarget {
    _checkNotRetired();
    return (path: _path, untrusted: _untrusted, immutable: _immutable);
  }

  /// האם המסד אינו בשליטת התוכנה (מסד ספרים מצורף).
  bool get isUntrusted => _untrusted;

  bool get isOfficial => _official;

  /// האם יש כרגע חיבור פתוח. אחרי [close] החיבור נפתח מחדש בגישה הבאה.
  bool get isOpen => _database != null;

  /// נתיב קובץ ה-DB. חיבור sqlite שייך ל-isolate שפתח אותו, ולכן isolate
  /// שמבצע סריקה כבדה חייב את הנתיב כדי לפתוח חיבור read-only משלו.
  String get path => _path;

  // (no platform initialization required – sqlite3 handles all platforms natively)

  // נוצרים בגישה הראשונה: הבנאי טוען שאילתות מ-QueryLoader.
  late final AuthorDao authorDao = AuthorDao(this);
  late final BookDao bookDao = BookDao(this);
  late final CategoryDao categoryDao = CategoryDao(this);
  late final DocxTextCacheDao docxTextCacheDao = DocxTextCacheDao(this);
  late final LineDao lineDao = LineDao(this);
  late final LineDhDao lineDhDao = LineDhDao(this);
  late final LineRefDao lineRefDao = LineRefDao(this);
  late final LinkDao linkDao = LinkDao(this);
  late final PdfAnchorCacheDao pdfAnchorCacheDao = PdfAnchorCacheDao(this);
  late final PdfOutlineCacheDao pdfOutlineCacheDao = PdfOutlineCacheDao(this);
  late final PubDateDao pubDateDao = PubDateDao(this);
  late final PubPlaceDao pubPlaceDao = PubPlaceDao(this);
  late final TocDao tocDao = TocDao(this);
  late final TocTextDao tocTextDao = TocTextDao(this);
  late final TopicDao topicDao = TopicDao(this);

  /// יוצרת מופע MyDatabase שמצביע על נתיב DB ספציפי.
  ///
  /// כל מופע מחזיק את ה-connection וה-DAOs שלו, כך שניתן להריץ
  /// בו-זמנית את seforim.db ואת user_books.db ללא התנגשויות.
  /// אין סינגלטון ברירת-מחדל — כל קוד הצורך גישה ל-seforim.db עובר דרך
  /// [SqliteDataProvider], וקוד הצורך גישה ל-user_books.db דרך
  /// [UserBooksDatabaseHolder].
  MyDatabase.withPath(
    String path, {
    this._readOnly = false,
    this._official = false,
    this.bookReadDelegate,
    CapabilitiesProbeRunner? runBackgroundCapabilitiesProbe,
  }) : assert(bookReadDelegate == null || (_readOnly && _official)),
       assert(
         runBackgroundCapabilitiesProbe == null || (_readOnly && _official),
       ),
       _runBackgroundCapabilitiesProbe = runBackgroundCapabilitiesProbe,
       _path = path,
       _untrusted = false,
       _immutable = false;

  /// פותח חיבור כתיב ומכין את הסכמה ב-isolate לפני מסירת החיבור לקורא.
  /// [prepare] פועלת על החיבור ב-isolate אחרי הכנת הסכמה ולפני מסירתו.
  static Future<MyDatabase> openWritableInBackground(
    String path, {
    Future<void> Function(MyDatabase)? prepare,
  }) async {
    await QueryLoader.initialize();
    final queries = prepare == null ? null : QueryLoader.cacheSnapshot;
    final db = await sqlite3.openSqliteInBackground(() async {
      final database = MyDatabase.withPath(path);
      final connection = database._database = database._initDatabase();
      if (prepare != null) {
        try {
          QueryLoader.seedCache(queries!);
          await prepare(database);
        } catch (_) {
          database.retire();
          rethrow;
        }
      }
      return connection;
    });
    return MyDatabase.withPath(path).._database = db;
  }

  /// מסד ספרים מצורף: read-only ומוקשח; [immutable] — ראה
  /// [openUntrustedReadOnlyDatabase].
  MyDatabase.untrusted(String path, {this._immutable = false})
    : _path = path,
      _readOnly = true,
      _untrusted = true,
      _official = false,
      _runBackgroundCapabilitiesProbe = null,
      bookReadDelegate = null;

  Future<sqlite3.Database> get database async {
    if (_database != null) return _database!;
    _checkNotRetired();
    // Initialize QueryLoader before creating DAOs
    await QueryLoader.initialize();
    _checkNotRetired();
    return _database ??= _initDatabase();
  }

  /// מפת הטבלאות והעמודות של המסד — מקור יחיד לבדיקת קיום טבלה/עמודה.
  Future<DbCapabilities> get capabilities async {
    final db = await database;
    if (!(_official && _readOnly)) return DbCapabilities.forDatabase(_path, db);
    final entry = _officialCapabilities;
    final cached = entry != null && identical(entry.db, db) ? entry : null;
    if (cached != null &&
        _officialCapabilitiesAge.elapsed < _officialCapabilitiesRecheck) {
      return cached.capabilities;
    }
    final run = _runBackgroundCapabilitiesProbe;
    if (run == null) return _recheckOfficial(db, cached);
    if (!identical(_database, db)) {
      _checkNotRetired();
      throw StateError('Database $_path was closed');
    }
    final pending = _capabilitiesRecheck;
    if (pending != null && identical(pending.db, db)) return pending.future;
    final future = _recheckOfficialInBackground(db, cached, run);
    _capabilitiesRecheck = (db: db, future: future);
    future.whenComplete(() {
      if (identical(_capabilitiesRecheck?.future, future)) {
        _capabilitiesRecheck = null;
      }
    }).ignore();
    return future;
  }

  DbCapabilities _recheckOfficial(
    sqlite3.Database db,
    _OfficialCapabilities? cached,
  ) {
    final schemaVersion = DbCapabilities.schemaVersion(db);
    final capabilities = cached != null && cached.schemaVersion == schemaVersion
        ? cached.capabilities
        : DbCapabilities.probe(db);
    _storeOfficialCapabilities(db, schemaVersion, capabilities);
    return capabilities;
  }

  Future<DbCapabilities> _recheckOfficialInBackground(
    sqlite3.Database db,
    _OfficialCapabilities? cached,
    CapabilitiesProbeRunner run,
  ) async {
    final (schemaVersion, probed) = await run(
      _fileProbe(_path, cached?.schemaVersion),
    );
    _checkNotRetired();
    final capabilities = probed ?? cached!.capabilities;
    // חיבור שנסגר בינתיים לא מקבל מטמון; הפתיחה הבאה תבדוק מחדש.
    if (identical(_database, db)) {
      _storeOfficialCapabilities(db, schemaVersion, capabilities);
    }
    return capabilities;
  }

  // הלכידה של Isolate.run כוללת נתיב וגרסת סכמה בלבד.
  static (int, DbCapabilities?) Function() _fileProbe(
    String path,
    int? knownVersion,
  ) =>
      () => _probeFile(path, knownVersion);

  /// גרסת הסכמה של הקובץ, והיכולות רק כשהיא שונה מ-[knownVersion].
  static (int, DbCapabilities?) _probeFile(String path, int? knownVersion) {
    final connection = _openReadOnly(path);
    try {
      // כמו בניסיון לנעילת כתיבה בספרייה, ממתינים לנעילה חולפת עד שתי שניות.
      connection.execute('PRAGMA busy_timeout=2000');
      final version = DbCapabilities.schemaVersion(connection);
      return (
        version,
        version == knownVersion ? null : DbCapabilities.probe(connection),
      );
    } finally {
      connection.close();
    }
  }

  void _storeOfficialCapabilities(
    sqlite3.Database db,
    int schemaVersion,
    DbCapabilities capabilities,
  ) {
    _officialCapabilities = (
      db: db,
      schemaVersion: schemaVersion,
      capabilities: capabilities,
    );
    _officialCapabilitiesAge
      ..reset()
      ..start();
  }

  /// סכמת המסד הרשמי משתנה רק בעדכון ספרייה, שסוגר בסופו את החיבור; עד אז, או
  /// עד 30 שניות. כל בדיקת schema_version ניגשת לקובץ ונתקעת ב-UI בדיסק עמוס (#6792).
  static const Duration _officialCapabilitiesRecheck = Duration(seconds: 30);
  _OfficialCapabilities? _officialCapabilities;
  ({sqlite3.Database db, Future<DbCapabilities> future})? _capabilitiesRecheck;
  final Stopwatch _officialCapabilitiesAge = Stopwatch();

  /// `schema_meta.db_schema_version`, או null במסד ישן שאין בו את השדה.
  Future<int?> readDbSchemaVersion() async {
    final caps = await capabilities;
    if (!caps.hasColumn('schema_meta', 'key') ||
        !caps.hasColumn('schema_meta', 'value')) {
      return null;
    }
    final rows = (await database).select(
      "SELECT value FROM schema_meta WHERE key = 'db_schema_version' LIMIT 1",
    );
    return rows.isEmpty ? null : int.tryParse('${rows.first['value']}');
  }

  static sqlite3.Database _openReadOnly(String path) {
    final db = sqlite3.sqlite3.open(path, mode: sqlite3.OpenMode.readOnly);
    try {
      db.execute('PRAGMA query_only=ON');
    } catch (_) {}
    return db;
  }

  sqlite3.Database _initDatabase() {
    if (_untrusted) {
      return openUntrustedReadOnlyDatabase(_path, immutable: _immutable);
    }
    if (_readOnly) {
      // Read-only open: never create WAL side-files (-wal/-shm) and never run
      // DDL. This lets seforim.db be opened from read-only media / without
      // write permission. Assumes the file is already in a rollback journal
      // mode (DELETE) — SqliteDataProvider normalises it before opening.
      return _openReadOnly(_path);
    }

    final db = openWritableDatabase(_path, 'MyDatabase');

    try {
      for (final script in _getCreateScripts()) {
        db.execute(script);
        if (script.contains('CREATE TABLE IF NOT EXISTS generation')) {
          _ensureGenerationSchema(db);
        } else if (script.contains('CREATE TABLE IF NOT EXISTS author')) {
          _ensureAuthorSchema(db);
        } else if (script.contains('CREATE TABLE IF NOT EXISTS user_link')) {
          _ensureUserLinkSchema(db);
        } else if (script.contains(
          'CREATE TABLE IF NOT EXISTS user_book_version',
        )) {
          _ensureUserBookVersionSchema(db);
        } else if (script == _userScanFailureCreateSql) {
          _ensureUserScanFailureSchema(db);
        }
      }
      return db;
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  Future<void> _writeQueue = Future.value();
  bool _acceptBackgroundWrites = true;

  /// ראה [writeWithoutWaitingInBackground]. הכתיבות רצות בתור: שני חיבורים
  /// משניים במקביל היו נכשלים זה מול זה ב-SQLITE_BUSY.
  Future<void> writeInBackground(List<SqlStatement> statements) {
    if (statements.isEmpty) return Future.value();
    if (!_acceptBackgroundWrites) {
      return Future.error(StateError('Database $_path was released'));
    }
    final write = _writeQueue.then(
      (_) async => writeWithoutWaitingInBackground(
        await database,
        _path,
        statements,
        readOnly: _readOnly,
      ),
    );
    _writeQueue = write.catchError((Object _) {});
    return write;
  }

  /// מושלם כשתור כתיבות הרקע מתרוקן, גם אם חלקן נכשלו.
  Future<void> get backgroundWritesDone => _writeQueue;

  Object? _retirementError;

  void _checkNotRetired() {
    final error = _retirementError;
    if (error != null) throw error;
  }

  void _markRetired([Object? reason]) {
    _retirementError ??= reason ?? StateError('Database $_path was released');
  }

  /// סוגר לצמיתות: גישה נוספת זורקת במקום לפתוח את הקובץ מחדש — מאגר
  /// שמוחזק אחרי "שחרר קובץ" לא ינעל אותו שוב מאחורי גב ה-registry.
  void retire({Object? reason}) {
    close();
    _markRetired(reason);
  }

  /// משחרר לצמיתות כמו [retire], עם מיזוג WAL ברקע.
  Future<void> retireInBackground() {
    _markRetired();
    return closeInBackground();
  }

  /// מנקז את כתיבות המטמון ומעביר את החיבור עצמו למיזוג WAL וסגירה.
  Future<void> retireCacheInBackground() async {
    _acceptBackgroundWrites = false;
    await _writeQueue;
    _markRetired();
    _forgetCapabilities();
    final db = _database;
    _database = null;
    await db?.closeInIsolate(beforeClose: checkpointWal);
  }

  /// ראה [shrinkMemoryBestEffort]; לא פותח חיבור סגור.
  bool shrinkMemoryIfOpen() => shrinkMemoryBestEffort(_database);

  void _forgetCapabilities() {
    DbCapabilities.invalidate(_path);
    _officialCapabilities = null;
  }

  void close() {
    _forgetCapabilities();
    final db = _database;
    if (db != null) {
      _readOnly ? db.close() : closeWithCheckpoint(db);
    }
    _database = null;
  }

  /// כמו [close], אבל מיזוג ה-WAL, ובמסד לקריאה בלבד גם הסגירה עצמה, אינם
  /// רצים על ה-isolate הקורא.
  Future<void> closeInBackground() async {
    final db = _database;
    if (db == null) return close();
    _forgetCapabilities();
    _database = null;
    if (_readOnly) return db.closeInIsolate();
    await closeWithCheckpointInBackground(db, _path);
  }

  // כשל המרה בתיקייה אישית שכבר דווח, יחד עם חתימת הקובץ והממיר.
  static const _userScanFailureCreateSql = '''
    CREATE TABLE IF NOT EXISTS user_scan_failure (
        path TEXT PRIMARY KEY,
        fileSize INTEGER NOT NULL,
        lastModified INTEGER NOT NULL,
        fileChanged INTEGER NOT NULL,
        converterVersion TEXT NOT NULL
    ) WITHOUT ROWID;
    ''';
}

typedef _OfficialCapabilities = ({
  sqlite3.Database db,
  int schemaVersion,
  DbCapabilities capabilities,
});
