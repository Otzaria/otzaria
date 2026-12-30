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

  void _ensureUserScanFailureSchema(sqlite3.Database db) {
    bool hasCurrentColumns() {
      final columns = db
          .select('PRAGMA table_info(user_scan_failure)')
          .map((row) => row['name'])
          .toSet();
      return columns.containsAll({'fileChanged', 'converterVersion'});
    }

    if (hasCurrentColumns()) return;
    withTransaction(db, () {
      if (hasCurrentColumns()) return;
      db.execute('DROP TABLE user_scan_failure');
      db.execute(_userScanFailureCreateSql);
    }, immediate: true);
  }

  void _ensureGenerationSchema(sqlite3.Database db) {
    final columns = db
        .select('PRAGMA table_info(generation)')
        .map((row) => row['name'] as String)
        .toSet();

    if (!columns.contains('startYear')) {
      db.execute('ALTER TABLE generation ADD COLUMN startYear INTEGER');
    }
    if (!columns.contains('endYear')) {
      db.execute('ALTER TABLE generation ADD COLUMN endYear INTEGER');
    }
    if (!columns.contains('parentGenerationId')) {
      db.execute(
        'ALTER TABLE generation ADD COLUMN parentGenerationId INTEGER',
      );
    }
  }

  void _ensureAuthorSchema(sqlite3.Database db) {
    final columns = db
        .select('PRAGMA table_info(author)')
        .map((row) => row['name'] as String)
        .toSet();

    if (!columns.contains('generationId')) {
      db.execute('ALTER TABLE author ADD COLUMN generationId INTEGER');
    }
  }

  /// משדרג user_link מהסכמה הישנה (מקור=FK sourceBookId לספר אישי) לסכמה
  /// חוצה-DB (מקור לפי כותרת+דגל). מריצים לפני יצירת האינדקסים החדשים כי הם
  /// מתייחסים לעמודות החדשות. שורות קיימות נשמרות כמקור אישי (הסמנטיקה הישנה).
  void _ensureUserLinkSchema(sqlite3.Database db) {
    var columns = db
        .select('PRAGMA table_info(user_link)')
        .map((row) => row['name'] as String)
        .toSet();
    if (!columns.contains('sourceTitle')) {
      // ⚠️ טרנזקציה אחת: קריסה בין DROP ל-RENAME הייתה משאירה טבלה ריקה
      // שכבר יש בה sourceTitle — השדרוג מדלג, והקישורים אבודים בשקט.
      db.execute('SAVEPOINT upgrade_user_link');
      try {
        _rebuildUserLinkTable(db);
        db.execute('RELEASE upgrade_user_link');
      } catch (_) {
        db.execute('ROLLBACK TO upgrade_user_link');
        db.execute('RELEASE upgrade_user_link');
        rethrow;
      }
      columns = db
          .select('PRAGMA table_info(user_link)')
          .map((row) => row['name'] as String)
          .toSet();
    }

    const additions = {
      'anchorStart': 'INTEGER',
      'anchorEnd': 'INTEGER',
      'anchorLabel': 'TEXT',
      'sourceLineIndexEnd': 'INTEGER',
      'targetLineIndexEnd': 'INTEGER',
      'targetRefEnd': 'TEXT',
      // נתיב קובץ הקישורים שבתיקיית הספרים שממנו הגיעה השורה; NULL = ייבוא
      // ידני מההגדרות. מפריד בין השניים כדי שכל אחד יימחק בנפרד.
      'source': 'TEXT',
      // slug של מסד מצורף כשהצד נמצא בו; NULL = אישי/רשמי לפי הדגל.
      'sourceDb': 'TEXT',
      'targetDb': 'TEXT',
    };
    for (final entry in additions.entries) {
      if (!columns.contains(entry.key)) {
        db.execute(
          'ALTER TABLE user_link ADD COLUMN ${entry.key} ${entry.value}',
        );
      }
    }
  }

  /// בונה את user_link מהסכמה הישנה (מקור = FK לספר אישי) לחדשה (מקור לפי
  /// כותרת+דגל). נקרא רק מתוך טרנזקציה — ראה [_ensureUserLinkSchema].
  void _rebuildUserLinkTable(sqlite3.Database db) {
    // שארית מריצה קודמת שנקטעה, אחרת ה-CREATE שאחריה נכשל.
    db.execute('DROP TABLE IF EXISTS user_link_new');
    db.execute('''
      CREATE TABLE user_link_new (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          sourceTitle TEXT NOT NULL,
          sourceCategoryId INTEGER,
          sourceIsUserBook INTEGER NOT NULL DEFAULT 0,
          sourceLineIndex INTEGER NOT NULL,
          targetTitle TEXT NOT NULL,
          targetCategoryId INTEGER,
          targetIsUserBook INTEGER NOT NULL DEFAULT 0,
          targetRef TEXT,
          targetLineIndex INTEGER,
          anchorStart INTEGER,
          anchorEnd INTEGER,
          anchorLabel TEXT,
          sourceLineIndexEnd INTEGER,
          targetLineIndexEnd INTEGER,
          targetRefEnd TEXT,
          connectionType TEXT NOT NULL
      );
    ''');
    db.execute('''
      INSERT INTO user_link_new (sourceTitle, sourceCategoryId, sourceIsUserBook,
          sourceLineIndex, targetTitle, targetCategoryId, targetIsUserBook,
          targetRef, targetLineIndex, connectionType)
      SELECT b.title, b.categoryId, 1, ul.sourceLineIndex, ul.targetTitle,
          ul.targetCategoryId, ul.targetIsUserBook, ul.targetRef,
          ul.targetLineIndex, ul.connectionType
      FROM user_link ul JOIN book b ON b.id = ul.sourceBookId;
    ''');
    db.execute('DROP TABLE user_link');
    db.execute('ALTER TABLE user_link_new RENAME TO user_link');
  }

  /// משדרג user_book_version לסכמה שבה הראשי יכול להיות ספר ממקור אחר
  /// (רשמי/מסד מצורף) לפי כותרת. שורות קיימות נשמרות כראשי אישי לפי מזהה.
  void _ensureUserBookVersionSchema(sqlite3.Database db) {
    final columns = db
        .select('PRAGMA table_info(user_book_version)')
        .map((row) => row['name'] as String)
        .toSet();
    if (columns.contains('primarySource')) return;

    // נקודת שמירה: קריסה באמצע ההעתקה לא תשאיר טבלה חלקית או ישנה שנמחקה.
    db.execute('SAVEPOINT upgrade_user_book_version');
    try {
      _copyUserBookVersionToNewSchema(db);
      db.execute('RELEASE upgrade_user_book_version');
    } catch (_) {
      db.execute('ROLLBACK TO upgrade_user_book_version');
      db.execute('RELEASE upgrade_user_book_version');
      rethrow;
    }
  }

  void _copyUserBookVersionToNewSchema(sqlite3.Database db) {
    db.execute('''
      CREATE TABLE user_book_version_new (
          versionBookId INTEGER PRIMARY KEY,
          primaryBookId INTEGER,
          primarySource TEXT NOT NULL DEFAULT 'u',
          primaryTitle TEXT,
          primaryCategoryPath TEXT,
          versionTitle TEXT NOT NULL,
          versionNotes TEXT,
          priority REAL,
          source TEXT NOT NULL
      );
    ''');
    db.execute('''
      INSERT INTO user_book_version_new (versionBookId, primaryBookId,
          primarySource, versionTitle, versionNotes, priority, source)
      SELECT versionBookId, primaryBookId, 'u', versionTitle, versionNotes,
          priority, source
      FROM user_book_version;
    ''');
    db.execute('DROP TABLE user_book_version');
    db.execute('ALTER TABLE user_book_version_new RENAME TO user_book_version');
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

  List<String> _getCreateScripts() {
    return [
      // Categories table
      '''
      CREATE TABLE IF NOT EXISTS category (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          parentId INTEGER,
          title TEXT NOT NULL,
          level INTEGER NOT NULL DEFAULT 0,
          orderIndex INTEGER NOT NULL DEFAULT 999,
          FOREIGN KEY (parentId) REFERENCES category(id) ON DELETE CASCADE
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_category_parent ON category(parentId);',
      'CREATE INDEX IF NOT EXISTS idx_category_order ON category(orderIndex);',

      // Category closure table
      '''
      CREATE TABLE IF NOT EXISTS category_closure (
          ancestorId INTEGER NOT NULL,
          descendantId INTEGER NOT NULL,
          PRIMARY KEY (ancestorId, descendantId),
          FOREIGN KEY (ancestorId) REFERENCES category(id) ON DELETE CASCADE,
          FOREIGN KEY (descendantId) REFERENCES category(id) ON DELETE CASCADE
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_category_closure_ancestor ON category_closure(ancestorId);',
      'CREATE INDEX IF NOT EXISTS idx_category_closure_descendant ON category_closure(descendantId);',

      // Generations table
      '''
        CREATE TABLE IF NOT EXISTS generation (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL UNIQUE,
          startYear INTEGER,
          endYear INTEGER,
          parentGenerationId INTEGER,
          FOREIGN KEY (parentGenerationId) REFERENCES generation(id),
          CHECK (startYear IS NULL OR endYear IS NULL OR startYear <= endYear)
        );
        ''',
      'CREATE INDEX IF NOT EXISTS idx_generation_name ON generation(name);',
      'CREATE INDEX IF NOT EXISTS idx_generation_start_year ON generation(startYear);',
      'CREATE INDEX IF NOT EXISTS idx_generation_end_year ON generation(endYear);',
      'CREATE INDEX IF NOT EXISTS idx_generation_parent ON generation(parentGenerationId);',

      // Authors table
      '''
        CREATE TABLE IF NOT EXISTS author (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL UNIQUE,
          generationId INTEGER,
          FOREIGN KEY (generationId) REFERENCES generation(id) ON DELETE SET NULL
        );
        ''',
      'CREATE INDEX IF NOT EXISTS idx_author_name ON author(name);',
      'CREATE INDEX IF NOT EXISTS idx_author_generation ON author(generationId);',

      // Table des topics
      '''
      CREATE TABLE IF NOT EXISTS topic (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL UNIQUE
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_topic_name ON topic(name);',

      // Publication places table
      '''
      CREATE TABLE IF NOT EXISTS pub_place (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL UNIQUE
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_pub_place_name ON pub_place(name);',

      // Publication dates table
      '''
      CREATE TABLE IF NOT EXISTS pub_date (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          date TEXT NOT NULL UNIQUE
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_pub_date_date ON pub_date(date);',

      // Sources table
      '''
      CREATE TABLE IF NOT EXISTS source (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL UNIQUE
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_source_name ON source(name);',

      // Books table
      '''
      CREATE TABLE IF NOT EXISTS book (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          categoryId INTEGER NOT NULL,
          sourceId INTEGER NOT NULL,
          title TEXT NOT NULL,
          heShortDesc TEXT,
          orderIndex INTEGER NOT NULL DEFAULT 999,
          totalLines INTEGER NOT NULL DEFAULT 0,
          isBaseBook INTEGER NOT NULL DEFAULT 0,
          hasTargumConnection INTEGER NOT NULL DEFAULT 0,
          hasReferenceConnection INTEGER NOT NULL DEFAULT 0,
          hasSourceConnection INTEGER NOT NULL DEFAULT 0,
          hasCommentaryConnection INTEGER NOT NULL DEFAULT 0,
          hasOtherConnection INTEGER NOT NULL DEFAULT 0,
          hasAltStructures INTEGER NOT NULL DEFAULT 0,
          hasTeamim INTEGER NOT NULL DEFAULT 0,
          hasNekudot INTEGER NOT NULL DEFAULT 0,
          isContentExternal INTEGER DEFAULT 0,
          externalLibraryId TEXT DEFAULT NULL,
          isPersonal INTEGER DEFAULT 0,
          filePath TEXT DEFAULT NULL,
          fileType TEXT DEFAULT 'txt',
          fileSize INTEGER DEFAULT NULL,
          lastModified INTEGER DEFAULT NULL,
          pages INTEGER DEFAULT NULL,
          volume TEXT DEFAULT NULL,
          FOREIGN KEY (categoryId) REFERENCES category(id) ON DELETE CASCADE,
          FOREIGN KEY (sourceId) REFERENCES source(id) ON DELETE RESTRICT
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_book_category ON book(categoryId);',
      'CREATE INDEX IF NOT EXISTS idx_book_title ON book(title);',
      'CREATE INDEX IF NOT EXISTS idx_book_order ON book(orderIndex);',
      'CREATE INDEX IF NOT EXISTS idx_book_source ON book(sourceId);',

      // Book-publication place junction table
      '''
      CREATE TABLE IF NOT EXISTS book_pub_place (
          bookId INTEGER NOT NULL,
          pubPlaceId INTEGER NOT NULL,
          PRIMARY KEY (bookId, pubPlaceId),
          FOREIGN KEY (bookId) REFERENCES book(id) ON DELETE CASCADE,
          FOREIGN KEY (pubPlaceId) REFERENCES pub_place(id) ON DELETE CASCADE
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_book_pub_place_book ON book_pub_place(bookId);',
      'CREATE INDEX IF NOT EXISTS idx_book_pub_place_place ON book_pub_place(pubPlaceId);',

      // Book-publication date junction table
      '''
      CREATE TABLE IF NOT EXISTS book_pub_date (
          bookId INTEGER NOT NULL,
          pubDateId INTEGER NOT NULL,
          PRIMARY KEY (bookId, pubDateId),
          FOREIGN KEY (bookId) REFERENCES book(id) ON DELETE CASCADE,
          FOREIGN KEY (pubDateId) REFERENCES pub_date(id) ON DELETE CASCADE
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_book_pub_date_book ON book_pub_date(bookId);',
      'CREATE INDEX IF NOT EXISTS idx_book_pub_date_date ON book_pub_date(pubDateId);',

      // Book-topic junction table
      '''
      CREATE TABLE IF NOT EXISTS book_topic (
          bookId INTEGER NOT NULL,
          topicId INTEGER NOT NULL,
          PRIMARY KEY (bookId, topicId),
          FOREIGN KEY (bookId) REFERENCES book(id) ON DELETE CASCADE,
          FOREIGN KEY (topicId) REFERENCES topic(id) ON DELETE CASCADE
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_book_topic_book ON book_topic(bookId);',
      'CREATE INDEX IF NOT EXISTS idx_book_topic_topic ON book_topic(topicId);',

      // Book-author junction table
      '''
      CREATE TABLE IF NOT EXISTS book_author (
          bookId INTEGER NOT NULL,
          authorId INTEGER NOT NULL,
          PRIMARY KEY (bookId, authorId),
          FOREIGN KEY (bookId) REFERENCES book(id) ON DELETE CASCADE,
          FOREIGN KEY (authorId) REFERENCES author(id) ON DELETE CASCADE
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_book_author_book ON book_author(bookId);',
      'CREATE INDEX IF NOT EXISTS idx_book_author_author ON book_author(authorId);',

      // Lines table
      '''
      CREATE TABLE IF NOT EXISTS line (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          bookId INTEGER NOT NULL,
          lineIndex INTEGER NOT NULL,
          content TEXT NOT NULL,
          heRef TEXT,
          tocEntryId INTEGER,
          FOREIGN KEY (bookId) REFERENCES book(id) ON DELETE CASCADE,
          FOREIGN KEY (tocEntryId) REFERENCES tocEntry(id) ON DELETE SET NULL
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_line_book_index ON line(bookId, lineIndex);',
      'CREATE INDEX IF NOT EXISTS idx_line_toc ON line(tocEntryId);',
      'CREATE INDEX IF NOT EXISTS idx_line_heref ON line(heRef);',

      // אינדקס ההפניות הקנוני — (bookId, refKeyHash) → lineIndex.
      // WITHOUT ROWID: עץ המפתח הוא הטבלה עצמה.
      '''
      CREATE TABLE IF NOT EXISTS line_ref (
          bookId INTEGER NOT NULL,
          refKeyHash INTEGER NOT NULL,
          lineIndex INTEGER NOT NULL,
          PRIMARY KEY (bookId, refKeyHash, lineIndex)
      ) WITHOUT ROWID;
      ''',

      // TOC texts table
      '''
      CREATE TABLE IF NOT EXISTS tocText (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          text TEXT NOT NULL UNIQUE
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_toc_text ON tocText(text);',
      'CREATE INDEX IF NOT EXISTS idx_toctext_text_length ON tocText(text, length(text));',

      // TOC entries table
      '''
      CREATE TABLE IF NOT EXISTS tocEntry (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          bookId INTEGER NOT NULL,
          parentId INTEGER,
          textId INTEGER NOT NULL,
          level INTEGER NOT NULL,
          lineId INTEGER,
          lineIndex INTEGER,
          isLastChild INTEGER NOT NULL DEFAULT 0,
          hasChildren INTEGER NOT NULL DEFAULT 0,
          FOREIGN KEY (bookId) REFERENCES book(id) ON DELETE CASCADE,
          FOREIGN KEY (parentId) REFERENCES tocEntry(id) ON DELETE CASCADE,
          FOREIGN KEY (textId) REFERENCES tocText(id) ON DELETE CASCADE,
          FOREIGN KEY (lineId) REFERENCES line(id) ON DELETE SET NULL
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_toc_book ON tocEntry(bookId);',
      'CREATE INDEX IF NOT EXISTS idx_toc_parent ON tocEntry(parentId);',
      'CREATE INDEX IF NOT EXISTS idx_toc_text_id ON tocEntry(textId);',
      'CREATE INDEX IF NOT EXISTS idx_toc_line ON tocEntry(lineId);',
      'CREATE INDEX IF NOT EXISTS idx_tocentry_text_level ON tocEntry(textId, level);',
      'CREATE INDEX IF NOT EXISTS idx_tocentry_level_book ON tocEntry(level, bookId);',

      // Connection types table
      '''
      CREATE TABLE IF NOT EXISTS connection_type (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL UNIQUE
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_connection_type_name ON connection_type(name);',

      // DB meta table
      '''
        CREATE TABLE IF NOT EXISTS db_meta (
          key TEXT PRIMARY KEY,
          value TEXT NOT NULL
        );
        ''',
      'CREATE INDEX IF NOT EXISTS idx_db_meta_key ON db_meta(key);',

      // Persistent cache for outlines of external PDF files
      '''
        CREATE TABLE IF NOT EXISTS pdf_outline_cache (
          filePath TEXT PRIMARY KEY,
          fileSize INTEGER NOT NULL,
          lastModified INTEGER NOT NULL,
          outlineJson TEXT NOT NULL,
          createdAt INTEGER NOT NULL,
          accessedAt INTEGER NOT NULL
        );
        ''',
      'CREATE INDEX IF NOT EXISTS idx_pdf_outline_cache_accessed_at ON pdf_outline_cache(accessedAt);',

      // Persistent cache of PDF page-map anchors (text<->PDF page conversion)
      '''
        CREATE TABLE IF NOT EXISTS pdf_anchor_cache (
          filePath TEXT PRIMARY KEY,
          fileSize INTEGER NOT NULL,
          lastModified INTEGER NOT NULL,
          anchorsJson TEXT NOT NULL,
          createdAt INTEGER NOT NULL,
          accessedAt INTEGER NOT NULL
        );
        ''',
      'CREATE INDEX IF NOT EXISTS idx_pdf_anchor_cache_accessed_at ON pdf_anchor_cache(accessedAt);',

      // Persistent cache of converted external DOCX text (populated in cache.db)
      '''
        CREATE TABLE IF NOT EXISTS docx_text_cache (
          filePath TEXT PRIMARY KEY,
          fileSize INTEGER NOT NULL,
          lastModified INTEGER NOT NULL,
          converterVersion INTEGER NOT NULL DEFAULT 0,
          text TEXT NOT NULL,
          createdAt INTEGER NOT NULL,
          accessedAt INTEGER NOT NULL
        );
        ''',
      'CREATE INDEX IF NOT EXISTS idx_docx_text_cache_accessed_at ON docx_text_cache(accessedAt);',

      // Links table
      '''
      CREATE TABLE IF NOT EXISTS link (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          sourceBookId INTEGER NOT NULL,
          targetBookId INTEGER NOT NULL,
          sourceLineId INTEGER NOT NULL,
          targetLineId INTEGER NOT NULL,
          connectionTypeId INTEGER NOT NULL,
          FOREIGN KEY (sourceBookId) REFERENCES book(id) ON DELETE CASCADE,
          FOREIGN KEY (targetBookId) REFERENCES book(id) ON DELETE CASCADE,
          FOREIGN KEY (sourceLineId) REFERENCES line(id) ON DELETE CASCADE,
          FOREIGN KEY (targetLineId) REFERENCES line(id) ON DELETE CASCADE,
          FOREIGN KEY (connectionTypeId) REFERENCES connection_type(id) ON DELETE CASCADE
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_link_source_book ON link(sourceBookId);',
      'CREATE INDEX IF NOT EXISTS idx_link_source_line ON link(sourceLineId);',
      'CREATE INDEX IF NOT EXISTS idx_link_target_book ON link(targetBookId);',
      'CREATE INDEX IF NOT EXISTS idx_link_target_line ON link(targetLineId);',
      'CREATE INDEX IF NOT EXISTS idx_link_type ON link(connectionTypeId);',
      'CREATE INDEX IF NOT EXISTS idx_link_type_source_line ON link(connectionTypeId, sourceLineId);',

      // FTS5 removed - no longer using SQLite full-text search
      // View and virtual table have been removed

      // Table to track whether books have links (as source or target)
      '''
      CREATE TABLE IF NOT EXISTS book_has_links (
          bookId INTEGER PRIMARY KEY,
          hasSourceLinks INTEGER NOT NULL DEFAULT 0,
          hasTargetLinks INTEGER NOT NULL DEFAULT 0,
          FOREIGN KEY (bookId) REFERENCES book(id) ON DELETE CASCADE
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_book_has_source_links ON book_has_links(hasSourceLinks);',
      'CREATE INDEX IF NOT EXISTS idx_book_has_target_links ON book_has_links(hasTargetLinks);',

      // Line to TOC mapping table
      '''
      CREATE TABLE IF NOT EXISTS line_toc (
          lineId INTEGER PRIMARY KEY,
          tocEntryId INTEGER NOT NULL,
          FOREIGN KEY (lineId) REFERENCES line(id) ON DELETE CASCADE,
          FOREIGN KEY (tocEntryId) REFERENCES tocEntry(id) ON DELETE CASCADE
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_linetoc_toc ON line_toc(tocEntryId);',

      // Book acronyms table
      '''
      CREATE TABLE IF NOT EXISTS book_acronym (
          bookId INTEGER NOT NULL,
          term TEXT NOT NULL,
          PRIMARY KEY (bookId, term),
          FOREIGN KEY (bookId) REFERENCES book(id) ON DELETE CASCADE
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_book_acronym_term ON book_acronym(term);',

      // Alternative TOC structures (e.g., Parasha/Aliyah)
      '''
      CREATE TABLE IF NOT EXISTS alt_toc_structure (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          bookId INTEGER NOT NULL,
          key TEXT NOT NULL,
          title TEXT,
          heTitle TEXT,
          UNIQUE (bookId, key),
          FOREIGN KEY (bookId) REFERENCES book(id) ON DELETE CASCADE
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_alt_toc_structure_book ON alt_toc_structure(bookId);',
      'CREATE INDEX IF NOT EXISTS idx_alt_toc_structure_key ON alt_toc_structure(key);',

      // Alternative TOC entries
      '''
      CREATE TABLE IF NOT EXISTS alt_toc_entry (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          structureId INTEGER NOT NULL,
          parentId INTEGER,
          textId INTEGER NOT NULL,
          level INTEGER NOT NULL,
          lineId INTEGER,
          isLastChild INTEGER NOT NULL DEFAULT 0,
          hasChildren INTEGER NOT NULL DEFAULT 0,
          FOREIGN KEY (structureId) REFERENCES alt_toc_structure(id) ON DELETE CASCADE,
          FOREIGN KEY (parentId) REFERENCES alt_toc_entry(id) ON DELETE CASCADE,
          FOREIGN KEY (textId) REFERENCES tocText(id) ON DELETE CASCADE,
          FOREIGN KEY (lineId) REFERENCES line(id) ON DELETE SET NULL
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_alt_toc_entry_structure ON alt_toc_entry(structureId);',
      'CREATE INDEX IF NOT EXISTS idx_alt_toc_entry_parent ON alt_toc_entry(parentId);',
      'CREATE INDEX IF NOT EXISTS idx_alt_toc_entry_text ON alt_toc_entry(textId);',
      'CREATE INDEX IF NOT EXISTS idx_alt_toc_entry_line ON alt_toc_entry(lineId);',

      // Line to alternative TOC mapping
      '''
      CREATE TABLE IF NOT EXISTS line_alt_toc (
          lineId INTEGER NOT NULL,
          structureId INTEGER NOT NULL,
          altTocEntryId INTEGER NOT NULL,
          PRIMARY KEY (lineId, structureId),
          FOREIGN KEY (lineId) REFERENCES line(id) ON DELETE CASCADE,
          FOREIGN KEY (structureId) REFERENCES alt_toc_structure(id) ON DELETE CASCADE,
          FOREIGN KEY (altTocEntryId) REFERENCES alt_toc_entry(id) ON DELETE CASCADE
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_line_alt_toc_entry ON line_alt_toc(altTocEntryId);',
      'CREATE INDEX IF NOT EXISTS idx_line_alt_toc_structure ON line_alt_toc(structureId);',

      // Default commentators table
      '''
      CREATE TABLE IF NOT EXISTS default_commentator (
          bookId INTEGER NOT NULL,
          commentatorBookId INTEGER NOT NULL,
          position INTEGER NOT NULL,
          PRIMARY KEY (bookId, commentatorBookId),
          FOREIGN KEY (bookId) REFERENCES book(id) ON DELETE CASCADE,
          FOREIGN KEY (commentatorBookId) REFERENCES book(id) ON DELETE CASCADE
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_default_commentator_book ON default_commentator(bookId);',
      'CREATE INDEX IF NOT EXISTS idx_default_commentator_commentator ON default_commentator(commentatorBookId);',

      // Default targum table
      '''
      CREATE TABLE IF NOT EXISTS default_targum (
          bookId INTEGER NOT NULL,
          targumBookId INTEGER NOT NULL,
          position INTEGER NOT NULL,
          PRIMARY KEY (bookId, targumBookId),
          FOREIGN KEY (bookId) REFERENCES book(id) ON DELETE CASCADE,
          FOREIGN KEY (targumBookId) REFERENCES book(id) ON DELETE CASCADE
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_default_targum_book ON default_targum(bookId);',
      'CREATE INDEX IF NOT EXISTS idx_default_targum_target ON default_targum(targumBookId);',

      // Book ↔ generation (זהה ל-seforim.db). ב-seforim.db נבנה חיצונית;
      // כאן נוצר עבור user_books.db כדי שספר אישי יקבל דור דרך אותו מסלול.
      '''
      CREATE TABLE IF NOT EXISTS book_generation (
          bookId INTEGER NOT NULL,
          generationId INTEGER NOT NULL,
          PRIMARY KEY (bookId, generationId),
          FOREIGN KEY (bookId) REFERENCES book(id) ON DELETE CASCADE,
          FOREIGN KEY (generationId) REFERENCES generation(id) ON DELETE CASCADE
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_book_generation_generation ON book_generation(generationId);',

      // קישורי-משתמש שיובאו מ-CSV. גם המקור וגם היעד מזוהים לפי כותרת+דגל
      // (לא FK שלם), כדי לתמוך בקישור חוצה-DB בשני הצדדים — כולל ספר רשמי
      // כמקור — בלי לכתוב ל-seforim.db (FK חוצה-קבצים אינו אפשרי).
      '''
      CREATE TABLE IF NOT EXISTS user_link (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          sourceTitle TEXT NOT NULL,
          sourceCategoryId INTEGER,
          sourceIsUserBook INTEGER NOT NULL DEFAULT 0,
          sourceLineIndex INTEGER NOT NULL,
          targetTitle TEXT NOT NULL,
          targetCategoryId INTEGER,
          targetIsUserBook INTEGER NOT NULL DEFAULT 0,
          targetRef TEXT,
          targetLineIndex INTEGER,
          anchorStart INTEGER,
          anchorEnd INTEGER,
          anchorLabel TEXT,
          sourceLineIndexEnd INTEGER,
          targetLineIndexEnd INTEGER,
          targetRefEnd TEXT,
          connectionType TEXT NOT NULL,
          source TEXT,
          sourceDb TEXT,
          targetDb TEXT
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_user_link_source_line ON user_link(sourceTitle, sourceIsUserBook, sourceLineIndex);',
      'CREATE INDEX IF NOT EXISTS idx_user_link_origin ON user_link(source);',
      'CREATE INDEX IF NOT EXISTS idx_user_link_target_line ON user_link(targetTitle, targetIsUserBook, targetLineIndex);',
      'DROP INDEX IF EXISTS idx_user_link_source;',
      'DROP INDEX IF EXISTS idx_user_link_target;',

      // כותרות חלופיות ('כותרות') לספרים אישיים. נפרדות מ-alt_toc_*: לספר אישי
      // אין שורות במסד, ולכן הערך מצביע על lineIndex ולא על line.id.
      // [source] — נתיב קובץ הכותרות או 'import'; מחיקת הקובץ מוחקת רק את שלו.
      '''
      CREATE TABLE IF NOT EXISTS user_alt_toc_structure (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          bookId INTEGER NOT NULL,
          key TEXT NOT NULL,
          heTitle TEXT NOT NULL,
          position INTEGER NOT NULL DEFAULT 0,
          source TEXT NOT NULL,
          UNIQUE (bookId, key)
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_user_alt_toc_structure_source ON user_alt_toc_structure(source);',
      '''
      CREATE TABLE IF NOT EXISTS user_alt_toc_entry (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          structureId INTEGER NOT NULL,
          parentId INTEGER,
          level INTEGER NOT NULL,
          text TEXT NOT NULL,
          lineIndex INTEGER,
          isLastChild INTEGER NOT NULL DEFAULT 0,
          hasChildren INTEGER NOT NULL DEFAULT 0
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_user_alt_toc_entry_structure ON user_alt_toc_entry(structureId, lineIndex);',

      // גרסאות של ספר אישי: כל גרסה היא קובץ-ספר נפרד, והראשית בלבד מוצגת בעץ.
      // ראשי אישי — לפי primaryBookId; ראשי ממקור אחר — לפי כותרת (מזהה רשמי משתנה).
      '''
      CREATE TABLE IF NOT EXISTS user_book_version (
          versionBookId INTEGER PRIMARY KEY,
          primaryBookId INTEGER,
          primarySource TEXT NOT NULL DEFAULT 'u',
          primaryTitle TEXT,
          primaryCategoryPath TEXT,
          versionTitle TEXT NOT NULL,
          versionNotes TEXT,
          priority REAL,
          source TEXT NOT NULL
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_user_book_version_primary ON user_book_version(primaryBookId);',
      'CREATE INDEX IF NOT EXISTS idx_user_book_version_source ON user_book_version(source);',

      // גרסה שספרה במסד מצורף: מזוהה לפי slug וכותרת, כי מזהי המסד פנימיים לו.
      '''
      CREATE TABLE IF NOT EXISTS user_attached_book_version (
          versionDb TEXT NOT NULL,
          versionBookTitle TEXT NOT NULL,
          primarySource TEXT NOT NULL,
          primaryTitle TEXT NOT NULL,
          primaryCategoryPath TEXT,
          versionTitle TEXT NOT NULL,
          versionNotes TEXT,
          priority REAL,
          source TEXT NOT NULL,
          PRIMARY KEY (versionDb, versionBookTitle)
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_user_attached_book_version_source ON user_attached_book_version(source);',

      // קובצי כותרות/גרסאות שנקלטו בסריקת תיקייה. [signature] מצרף את מצב
      // הקובץ ואת מזהי ומצב הספרים שאליהם נפתר — שינוי באחד מהם מחייב יישום מחדש.
      '''
      CREATE TABLE IF NOT EXISTS user_sidecar_file (
          path TEXT PRIMARY KEY,
          signature TEXT NOT NULL
      );
      ''',
      '''
      CREATE TABLE IF NOT EXISTS user_sidecar_link_book (
          path TEXT NOT NULL,
          title TEXT NOT NULL,
          categoryId INTEGER NOT NULL,
          PRIMARY KEY (path, title, categoryId)
      ) WITHOUT ROWID;
      ''',

      // [content] הוא הקובץ כפי שנקרא: ממנו מייצאים ובונים מחדש, ולכן השהיה
      // ומחיקה אינן דורשות מעקב פר-שורה בטבלאות התוכן.
      '''
      CREATE TABLE IF NOT EXISTS user_import_file (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          originPath TEXT,
          kind TEXT NOT NULL,
          content TEXT NOT NULL,
          enabled INTEGER NOT NULL DEFAULT 1,
          importedAt INTEGER NOT NULL,
          UNIQUE (name, originPath)
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_user_import_file_kind ON user_import_file(kind);',

      _userScanFailureCreateSql,
    ];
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
