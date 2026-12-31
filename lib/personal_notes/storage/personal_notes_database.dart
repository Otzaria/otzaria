import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:otzaria/book_common/text_anchor/paragraph_evidence.dart';
import 'package:otzaria/core/messages/notes_messages.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';

import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/search/personal_notes_read_worker.dart';
import 'package:otzaria/personal_notes/search/personal_notes_search_cancellation.dart';
import 'package:otzaria/personal_notes/search/personal_notes_search_normalizer.dart';
import 'package:otzaria/personal_notes/search/personal_notes_sql_read.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_changes.dart';
import 'package:otzaria/personal_notes/utils/note_collection_utils.dart';
import 'package:otzaria/migration/database/sqlite3_utils.dart';

/// האם ההערה היא של הספר שהפעולה התבקשה בו.
typedef NoteOwnership = bool Function(PersonalNote note);

/// מסד SQLite להערות אישיות, עם אינדקסים לפי ספר ושורה.
class PersonalNotesDatabase {
  static const _tableNotes = 'personal_notes';

  // Column names
  static const _columnId = 'id';
  static const _columnBookId = 'book_id';
  static const _columnLineNumber = 'line_number';
  static const _columnEndLineNumber = 'end_line_number';
  static const _columnScope = 'scope';

  static const _columnDisplayTitle = 'display_title';
  static const _columnAnchorText = 'anchor_text';
  static const _columnAnchorPrefix = 'anchor_prefix';
  static const _columnAnchorSuffix = 'anchor_suffix';
  static const _columnAnchorStart = 'anchor_start';
  static const _columnAnchorEnd = 'anchor_end';
  static const _columnAnchorEvidence = 'anchor_evidence';
  static const _columnPdfPage = 'pdf_page';
  static const _columnPdfX = 'pdf_x';
  static const _columnPdfY = 'pdf_y';
  static const _columnPdfDocumentId = 'pdf_document_id';
  static const _columnLastKnownLine = 'last_known_line';
  static const _columnStatus = 'status';
  static const _columnContent = 'content';
  static const _columnContentPlain = 'content_plain';
  static const _columnContentSearch = 'content_search';
  static const _columnContentFormat = 'content_format';
  static const _columnTags = 'tags';
  static const _columnCreatedAt = 'created_at';
  static const _columnUpdatedAt = 'updated_at';

  static const _tableUserBookKeys = 'personal_notes_user_book_keys';
  static const _tableKeyMoves = 'personal_notes_key_moves';
  static const _tableMeta = 'personal_notes_meta';
  static const _searchContentVersion = '2';
  static const _searchRevisionKey = 'notes_search_revision';

  PersonalNotesDatabase._();

  static final PersonalNotesDatabase instance = PersonalNotesDatabase._();

  Database? _database;
  Future<Database>? _opening;
  Future<void>? _closing;
  Future<void>? _reopenAfter;
  String? _databasePath;
  int _generation = 0;
  final _searchReads =
      <
        ({
          PersonalNotesSearchCancellation cancellation,
          Completer<void> done,
        })
      >{};

  /// עולה בכל הוספה, עדכון או מחיקה של הערה, מכל מסלול שמירה.
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// מחזיר את חיבור ההערות, ופותח אותו בעת הצורך.
  Future<Database> get database => _connection();

  Future<Database> _connection() {
    final reopenAfter = _reopenAfter;
    if (reopenAfter != null) return reopenAfter.then((_) => _connection());
    final closing = _closing;
    if (closing != null) return closing.then((_) => _connection());
    final open = _database;
    if (open != null) return Future.value(open);
    // קריאות שנרשמו לפתיחה מקבלות את החיבור לפני הסגירה שממתינה לה.
    return _opening ??= _open();
  }

  Future<Database> _open() async {
    try {
      await PersonalNotesSearchNormalizer.ensureLoaded();
      final dbPath = await AppPaths.resolveNotesDbPath('personal_notes.db');
      final db = await _openInBackground(dbPath);
      _databasePath = dbPath;
      return _database = db;
    } finally {
      _opening = null;
    }
  }

  // החיבור הראשון מקצר את קובץ ה-shm (SetEndOfFile), וסורק או דיסק איטי
  // תוקעים זאת לשניות — לכן לא על ה-UI. סטטית כדי לא ללכוד את this.
  static Future<Database> _openInBackground(String dbPath) {
    final libraryPath = PersonalNotesSearchNormalizer.workerLibraryPath;
    return openSqliteInBackground(() => _initDatabase(dbPath, libraryPath));
  }

  /// המסד, רק אם כבר נפתח.
  Database? get openDatabase => _database;

  /// מונה הכתיבות המקומי, בלי לפתוח את המסד או לקרוא מהקובץ.
  int? get localSearchRevision {
    final db = _database;
    return db == null ? null : _localSearchRevision(db);
  }

  /// Initialize the database
  static Future<Database> _initDatabase(
    String dbPath,
    String? libraryPath,
  ) async {
    final db = openWritableDatabase(dbPath, 'PersonalNotesDatabase');
    var ownsNormalizer = false;
    try {
      while (true) {
        var migrateSearch = false;
        withTransaction(db, () {
          migrateSearch = _needsSearchMigration(db);
          // טוענים את המנרמל בלי להחזיק נעילת כתיבה, ואז בודקים שוב תחת נעילה.
          if (migrateSearch && !ownsNormalizer) return;
          _createSchema(db);
          _migrateSchema(db);
          if (migrateSearch) _migrateSearchText(db);
          _ensureSearchRevisionSchema(db);
        }, immediate: true);
        if (!migrateSearch || ownsNormalizer) return db;
        ownsNormalizer = await PersonalNotesSearchNormalizer.initializeInWorker(
          libraryPath,
        );
      }
    } catch (_) {
      db.close();
      rethrow;
    } finally {
      if (ownsNormalizer) PersonalNotesSearchNormalizer.disposeInWorker();
    }
  }

  static bool _needsSearchMigration(Database db) =>
      !db
          .select('PRAGMA table_info($_tableNotes)')
          .any((row) => row['name'] == _columnContentSearch) ||
      db.select(
        "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
        [_tableMeta],
      ).isEmpty ||
      db.select(
        "SELECT 1 FROM $_tableMeta WHERE key = 'content_search_version' AND value = ?",
        [_searchContentVersion],
      ).isEmpty;

  static void _migrateSearchText(Database db) {
    final update = db.prepare(
      'UPDATE $_tableNotes SET $_columnContentSearch = ? WHERE $_columnId = ?',
    );
    try {
      for (final row in db.select(
        'SELECT $_columnId, $_columnContentPlain, $_columnContent FROM $_tableNotes',
      )) {
        update.execute([
          normalizePersonalNotesSearchText(
            row[_columnContentPlain] as String? ??
                row[_columnContent] as String,
          ),
          row[_columnId],
        ]);
      }
    } finally {
      update.close();
    }
    // כותב ישן אינו מעדכן את העמודה הנגזרת. ערך ריק מחושב מחדש בקריאה.
    db.execute('''
      CREATE TRIGGER IF NOT EXISTS notes_invalidate_cached_search
      AFTER UPDATE OF $_columnContentPlain ON $_tableNotes
      WHEN OLD.$_columnContentPlain IS NOT NEW.$_columnContentPlain
        AND OLD.$_columnContentSearch IS NEW.$_columnContentSearch
        AND NEW.$_columnContentSearch != ''
      BEGIN
        UPDATE $_tableNotes SET $_columnContentSearch = '' WHERE $_columnId = NEW.$_columnId;
      END
    ''');
    db.execute(
      "INSERT OR REPLACE INTO $_tableMeta VALUES ('content_search_version', ?)",
      [_searchContentVersion],
    );
  }

  static int? _searchDataVersion(Database db) => firstIntValue(
    db.select(
      'SELECT CAST(value AS INTEGER) FROM $_tableMeta WHERE key = ?',
      [_searchRevisionKey],
    ),
  );

  static void _ensureSearchRevisionSchema(Database db) {
    if (_searchDataVersion(db) != null) return;
    db.execute("INSERT INTO $_tableMeta VALUES ('$_searchRevisionKey', '0')");
    for (final event in ['INSERT', 'UPDATE', 'DELETE']) {
      db.execute('''
        CREATE TRIGGER IF NOT EXISTS notes_search_revision_$event
        AFTER $event ON $_tableNotes
        BEGIN
          UPDATE $_tableMeta SET value = CAST(value AS INTEGER) + 1
          WHERE key = '$_searchRevisionKey';
        END
      ''');
    }
  }

  /// Create the database schema
  static void _createSchema(Database db) {
    db.execute('''
      CREATE TABLE IF NOT EXISTS $_tableUserBookKeys (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        generation INTEGER NOT NULL,
        completed_generation INTEGER NOT NULL
      )
    ''');
    db.execute('INSERT OR IGNORE INTO $_tableUserBookKeys VALUES (1, 0, -1)');
    db.execute(
      'CREATE TABLE IF NOT EXISTS $_tableMeta '
      '(key TEXT PRIMARY KEY, value TEXT NOT NULL)',
    );
    db.execute('''
      CREATE TABLE IF NOT EXISTS $_tableKeyMoves (
        from_key TEXT NOT NULL,
        to_key TEXT NOT NULL,
        note_ids TEXT NOT NULL,
        moved_at TEXT NOT NULL
      )
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS $_tableNotes (
        $_columnId TEXT PRIMARY KEY,
        $_columnBookId TEXT NOT NULL,
        $_columnLineNumber INTEGER,
        $_columnEndLineNumber INTEGER,
        $_columnScope TEXT,
        $_columnDisplayTitle TEXT,
        $_columnAnchorText TEXT,
        $_columnAnchorPrefix TEXT,
        $_columnAnchorSuffix TEXT,
        $_columnAnchorStart INTEGER,
        $_columnAnchorEnd INTEGER,
        $_columnAnchorEvidence TEXT,
        $_columnPdfPage INTEGER,
        $_columnPdfX REAL,
        $_columnPdfY REAL,
        $_columnPdfDocumentId TEXT,
        $_columnLastKnownLine INTEGER,
        $_columnStatus TEXT NOT NULL,
        $_columnContent TEXT NOT NULL,
        $_columnContentPlain TEXT NOT NULL DEFAULT '',
        $_columnContentSearch TEXT NOT NULL DEFAULT '',
        $_columnContentFormat TEXT NOT NULL DEFAULT 'plain',
        $_columnTags TEXT NOT NULL DEFAULT '[]',
        $_columnCreatedAt TEXT NOT NULL,
        $_columnUpdatedAt TEXT NOT NULL
      )
    ''');
    db.execute(
      'CREATE INDEX IF NOT EXISTS idx_book_id ON $_tableNotes($_columnBookId)',
    );
    db.execute(
      'CREATE INDEX IF NOT EXISTS idx_book_line ON $_tableNotes($_columnBookId, $_columnLineNumber)',
    );
  }

  /// מוסיף עמודות ל-DB קיים (התקנות ישנות) אם הן חסרות.
  static void _migrateSchema(Database db) {
    final existing = db
        .select('PRAGMA table_info($_tableNotes)')
        .map((row) => row['name'] as String)
        .toSet();

    const additionalColumns = <String, String>{
      'anchor_text': 'TEXT',
      'anchor_prefix': 'TEXT',
      'anchor_suffix': 'TEXT',
      'anchor_start': 'INTEGER',
      'anchor_end': 'INTEGER',
      _columnAnchorEvidence: 'TEXT',
      'pdf_page': 'INTEGER',
      'pdf_x': 'REAL',
      'pdf_y': 'REAL',
      'pdf_document_id': 'TEXT',
      'end_line_number': 'INTEGER',
      'scope': 'TEXT',
      _columnTags: "TEXT NOT NULL DEFAULT '[]'",
      _columnContentSearch: "TEXT NOT NULL DEFAULT ''",
    };

    for (final entry in additionalColumns.entries) {
      if (!existing.contains(entry.key)) {
        db.execute(
          'ALTER TABLE $_tableNotes ADD COLUMN ${entry.key} ${entry.value}',
        );
      }
    }
  }

  /// Load all notes for a specific book
  Future<List<PersonalNote>> loadNotes(String bookId) async {
    final db = await database;
    final maps = db.select(
      'SELECT * FROM $_tableNotes WHERE $_columnBookId = ?',
      [bookId],
    ).toMapList();
    final notes = sortPersonalNotes(maps.map(decodeNote).toList());
    _readAt[notes] = revision.value;
    return notes;
  }

  static final _readAt = Expando<int>();

  /// האם [notes] נקראו מ-[loadNotes] ומאז לא נכתבה אף הערה.
  bool isCurrent(List<PersonalNote> notes) => _readAt[notes] == revision.value;

  /// Insert a new note
  Future<void> insertNote(PersonalNote note) => _insertNote(note);

  Future<void> _insertNote(
    PersonalNote note, {
    Set<String>? notificationBatch,
  }) async {
    final db = await database;
    final m = _noteToMap(note);
    final cols = m.keys.join(', ');
    final placeholders = List.filled(m.length, '?').join(', ');
    db.execute(
      'INSERT OR REPLACE INTO $_tableNotes ($cols) VALUES ($placeholders)',
      m.values.toList(),
    );
    if (db.updatedRows > 0) {
      _notifyChanges([note.bookId], notificationBatch: notificationBatch);
    }
  }

  /// Update an existing note
  Future<void> updateNote(PersonalNote note) => _updateNote(note);

  Future<void> _updateNote(
    PersonalNote note, {
    Set<String>? notificationBatch,
  }) async {
    await _updateColumns(
      note,
      _noteToMap(note).keys,
      notificationBatch: notificationBatch,
    );
  }

  Future<void> _updateColumns(
    PersonalNote note,
    Iterable<String> columns, {
    Set<String>? notificationBatch,
    NoteOwnership? owns,
  }) async {
    final db = await database;
    final m = _noteToMap(note);
    final setClause = columns.map((k) => '$k = ?').join(', ');
    _whileOwned(db, note.id, owns, () {
      db.execute('UPDATE $_tableNotes SET $setClause WHERE $_columnId = ?', [
        for (final column in columns) m[column],
        note.id,
      ]);
      if (db.updatedRows == 0) {
        throw StateError(NotesMessages.noteNoLongerExists);
      }
    });
    _notifyChanges([note.bookId], notificationBatch: notificationBatch);
  }

  /// מבצע את [write] רק אם [owns] מאשר את ההערה כפי שהיא עכשיו במסד. הבדיקה
  /// והכתיבה הן טרנזקציה אחת, גם מול חלון אחר.
  void _whileOwned(
    Database db,
    String noteId,
    NoteOwnership? owns,
    void Function() write,
  ) {
    if (owns == null) return write();
    withTransaction(db, () {
      final rows = db.select(
        'SELECT * FROM $_tableNotes WHERE $_columnId = ?',
        [noteId],
      );
      if (rows.isNotEmpty && !owns(decodeNote(rows.first))) {
        throw StateError(NotesMessages.noteMovedToDifferentBook);
      }
      write();
    }, immediate: true);
  }

  /// עריכת תוכן בלבד: המיקום נשאר כפי שהוא עכשיו במסד, גם אם נקבע מאז שההערה
  /// נקראה.
  Future<void> updateNoteContent(PersonalNote note, {NoteOwnership? owns}) =>
      _updateColumns(note, const [
        _columnContent,
        _columnContentPlain,
        _columnContentSearch,
        _columnContentFormat,
        _columnTags,
        _columnUpdatedAt,
      ], owns: owns);

  /// קביעת מיקום בלבד: תוכן שנערך מאז שההערה נקראה נשאר.
  Future<void> updateNotePlace(
    PersonalNote note, {
    NoteOwnership? owns,
  }) => _updateColumns(note, const [
    ..._locationColumns,
    _columnScope,
    _columnDisplayTitle,
    _columnAnchorText,
    _columnAnchorPrefix,
    _columnAnchorSuffix,
    _columnAnchorStart,
    _columnAnchorEnd,
    _columnPdfPage,
    _columnPdfX,
    _columnPdfY,
    _columnPdfDocumentId,
    _columnUpdatedAt,
  ], owns: owns);

  /// Delete a note
  Future<void> deleteNote(String noteId, {NoteOwnership? owns}) async {
    final db = await database;
    final books = <String>[];
    _whileOwned(db, noteId, owns, () {
      books.addAll(
        db
            .select(
              'SELECT $_columnBookId FROM $_tableNotes WHERE $_columnId = ?',
              [noteId],
            )
            .map((row) => row[_columnBookId] as String),
      );
      db.execute('DELETE FROM $_tableNotes WHERE $_columnId = ?', [noteId]);
    });
    _notifyChanges(books);
  }

  /// Get a single note by ID
  Future<PersonalNote?> getNote(String noteId) async {
    final db = await database;
    final maps = db.select(
      'SELECT * FROM $_tableNotes WHERE $_columnId = ? LIMIT 1',
      [noteId],
    ).toMapList();
    if (maps.isEmpty) return null;
    return decodeNote(maps.first);
  }

  /// Get all books that have notes
  Future<List<BookNotesInfo>> listBooksWithNotes() async {
    final db = await database;
    final result = db.select('''
      SELECT 
        $_columnBookId,
        COUNT(*) as note_count,
        MAX($_columnUpdatedAt) as last_updated
      FROM $_tableNotes
      GROUP BY $_columnBookId
      ORDER BY $_columnBookId ASC
    ''').toMapList();
    return result.map((row) {
      return BookNotesInfo(
        bookId: row[_columnBookId] as String,
        noteCount: row['note_count'] as int,
        lastUpdated: DateTime.parse(row['last_updated'] as String),
      );
    }).toList();
  }

  /// זמני העדכון של כל ההערות, בלי לטעון את התוכן. שורה פגומה מדולגת.
  Future<List<DateTime>> listNoteUpdateTimes() async {
    final db = await database;
    return db
        .select('SELECT $_columnUpdatedAt FROM $_tableNotes')
        .map((row) => DateTime.tryParse(row[_columnUpdatedAt] as String))
        .nonNulls
        .toList();
  }

  /// שומר מיקומים שחושבו מול הספר: רק את שדות המיקום, ורק להערה שלא השתנתה
  /// מאז שנקראה ([was]). מחזיר את מזהי ההערות שהשתנו או נמחקו בינתיים, שיש
  /// לחשב מחדש. אינו מודיע למאזינים, כדי למנוע לולאת טעינות.
  Future<Set<String>> updateNoteLocations(
    List<({PersonalNote was, PersonalNote now})> located,
  ) async {
    final db = await database;
    final skipped = <String>{};
    withTransaction(db, () {
      for (final (:was, :now) in located) {
        final rows = db.select(
          'SELECT * FROM $_tableNotes WHERE $_columnId = ?',
          [was.id],
        );
        if (rows.isEmpty || decodeNote(rows.first) != was) {
          skipped.add(was.id);
          continue;
        }
        final m = _noteToMap(now);
        db.execute(
          'UPDATE $_tableNotes SET '
          '${_locationColumns.map((k) => '$k = ?').join(', ')} '
          'WHERE $_columnId = ?',
          [for (final column in _locationColumns) m[column], was.id],
        );
      }
    }, immediate: true);
    return skipped;
  }

  static const _locationColumns = [
    _columnLineNumber,
    _columnEndLineNumber,
    _columnAnchorEvidence,
    _columnLastKnownLine,
    _columnStatus,
  ];

  /// האם הערות תחת כותרת בלבד עדיין ממתינות לשיוך לספר אישי.
  Future<bool> userBookKeysPending() async {
    final db = await database;
    final row = db.select('SELECT * FROM $_tableUserBookKeys').first;
    return row['generation'] != row['completed_generation'];
  }

  /// דור השיוך נשמר במסד כדי לזהות גם ייבוא מחלון אחר.
  Future<int> userBookKeysGeneration() async {
    final db = await database;
    final row = db.select('SELECT generation FROM $_tableUserBookKeys').first;
    return row['generation'] as int;
  }

  /// [pending] false אחרי השיוך; true אחרי שחזור או ייבוא של הערות ישנות.
  /// [ifGeneration] משאיר בקשות ייבוא חדשות ממתינות לריצה הבאה.
  Future<void> setUserBookKeysPending(bool pending, {int? ifGeneration}) async {
    final db = await database;
    db.execute(
      pending
          ? 'UPDATE $_tableUserBookKeys SET generation = generation + 1'
          : 'UPDATE $_tableUserBookKeys SET completed_generation = generation '
                'WHERE (? IS NULL OR generation = ?)',
      pending ? const [] : [ifGeneration, ifGeneration],
    );
  }

  /// מעביר את [notes] למפתח [bookId] רק אם לא השתנו; מחזיר false אם נדרשת הכרעה מחדש.
  Future<bool> moveNotesToBook(
    Iterable<PersonalNote> notes,
    String bookId, {
    bool recordMove = false,
  }) async {
    final expected = {for (final note in notes) note.id: note};
    if (expected.isEmpty) return true;
    final db = await database;
    final changedBooks = <String>{};
    final movedByKey = <String, List<String>>{};
    var complete = true;
    withTransaction(db, () {
      for (final note in expected.values) {
        final rows = db.select(
          'SELECT * FROM $_tableNotes WHERE $_columnId = ?',
          [note.id],
        );
        if (rows.isEmpty) continue;
        final current = decodeNote(rows.first);
        if (current.bookId == bookId) continue;
        if (current != note) {
          complete = false;
          continue;
        }
        changedBooks.addAll([current.bookId, bookId]);
        db.execute(
          'UPDATE $_tableNotes SET $_columnBookId = ? WHERE $_columnId = ?',
          [bookId, note.id],
        );
        if (recordMove) {
          (movedByKey[current.bookId] ??= []).add(note.id);
        }
      }
      for (final entry in movedByKey.entries) {
        db.execute('INSERT INTO $_tableKeyMoves VALUES (?, ?, ?, ?)', [
          entry.key,
          bookId,
          jsonEncode(entry.value),
          DateTime.now().toIso8601String(),
        ]);
      }
    });
    _notifyChanges(changedBooks);
    return complete;
  }

  Future<String?> metaValue(String key) async {
    final db = await database;
    final rows = db.select('SELECT value FROM $_tableMeta WHERE key = ?', [
      key,
    ]);
    return rows.isEmpty ? null : rows.first['value'] as String;
  }

  Future<void> setMetaValue(String key, String value) async {
    final db = await database;
    db.execute('INSERT OR REPLACE INTO $_tableMeta VALUES (?, ?)', [
      key,
      value,
    ]);
  }

  /// מכניס הערות בעסקה אחת, ומדלג על מזהה קיים אלא אם נבחר [replace].
  /// [resolveIds] מקבל בדיקת מזהים מאותה עסקה שבה ייכתבו ההערות.
  Future<int> batchInsertNotes(
    List<PersonalNote> notes, {
    bool replace = false,
    List<PersonalNote> Function(bool Function(String) exists)? resolveIds,
  }) async {
    if (notes.isEmpty) return 0;
    final db = await database;
    int count = 0;
    final changedBooks = <String>{};
    withTransaction(db, () {
      final prepared = resolveIds?.call(
        (id) => db.select(
          'SELECT 1 FROM $_tableNotes WHERE $_columnId = ?',
          [id],
        ).isNotEmpty,
      );
      for (final note in prepared ?? notes) {
        final m = _noteToMap(note);
        final cols = m.keys.join(', ');
        final placeholders = List.filled(m.length, '?').join(', ');
        db.execute(
          'INSERT OR ${replace ? 'REPLACE' : 'IGNORE'} INTO $_tableNotes ($cols) VALUES ($placeholders)',
          m.values.toList(),
        );
        if (db.updatedRows > 0) {
          count++;
          changedBooks.add(note.bookId);
        }
      }
    });
    if (count > 0) await setUserBookKeysPending(true);
    _notifyChanges(changedBooks);
    return count;
  }

  /// מאגד הודעות בלבד; כתיבות שהצליחו נשמרות ומפורסמות גם אם הפעולה נכשלת.
  Future<T> batchNotifications<T>(
    Future<T> Function(PersonalNotesNotificationBatch batch) action,
  ) async {
    final batch = PersonalNotesNotificationBatch._(this);
    try {
      return await action(batch);
    } finally {
      _notifyChanges(batch._changedBooks);
    }
  }

  void _notifyChanges(
    Iterable<String> bookIds, {
    Set<String>? notificationBatch,
  }) {
    if (notificationBatch != null) {
      notificationBatch.addAll(bookIds);
      return;
    }
    final changedBooks = bookIds.toSet();
    if (changedBooks.isEmpty) return;
    revision.value++;
    changedBooks.forEach(PersonalNotesChanges.notify);
  }

  /// Convert PersonalNote to database map
  Map<String, dynamic> _noteToMap(PersonalNote note) {
    return {
      _columnId: note.id,
      _columnBookId: note.bookId,
      _columnLineNumber: note.lineNumber,
      _columnEndLineNumber: note.endLineNumber,
      _columnScope: note.isBookNote ? PersonalNoteScope.book.name : null,
      _columnDisplayTitle: note.displayTitle,
      _columnAnchorText: note.anchorText,
      _columnAnchorPrefix: note.anchorPrefix,
      _columnAnchorSuffix: note.anchorSuffix,
      _columnAnchorStart: note.anchorStart,
      _columnAnchorEnd: note.anchorEnd,
      _columnAnchorEvidence: note.evidence?.encode(),
      _columnPdfPage: note.pdfAnchor?.pageNumber,
      _columnPdfX: note.pdfAnchor?.x,
      _columnPdfY: note.pdfAnchor?.y,
      _columnPdfDocumentId: note.pdfAnchor?.documentId,
      _columnLastKnownLine: note.lastKnownLineNumber,
      _columnStatus: note.storedStatusName,
      _columnContent: note.content,
      _columnContentPlain: note.contentPlain,
      _columnContentSearch: normalizePersonalNotesSearchText(note.contentPlain),
      _columnContentFormat: note.contentFormat.name,
      _columnTags: jsonEncode(normalizePersonalNoteTags(note.tags)),
      _columnCreatedAt: note.createdAt.toIso8601String(),
      _columnUpdatedAt: note.updatedAt.toIso8601String(),
    };
  }

  /// Convert database map to PersonalNote
  static PersonalNote decodeNote(Map<String, dynamic> map) {
    return PersonalNote(
      id: map[_columnId] as String,
      bookId: map[_columnBookId] as String,
      lineNumber: map[_columnLineNumber] as int?,
      endLineNumber: map[_columnEndLineNumber] as int?,
      displayTitle: map[_columnDisplayTitle] as String?,
      anchorText: map[_columnAnchorText] as String?,
      anchorPrefix: map[_columnAnchorPrefix] as String?,
      anchorSuffix: map[_columnAnchorSuffix] as String?,
      anchorStart: map[_columnAnchorStart] as int?,
      anchorEnd: map[_columnAnchorEnd] as int?,
      evidence: ParagraphEvidence.decode(map[_columnAnchorEvidence]),
      pdfAnchor: map[_columnPdfPage] == null
          ? null
          : PdfNoteAnchor.fromJson({
              'pageNumber': map[_columnPdfPage],
              'x': map[_columnPdfX],
              'y': map[_columnPdfY],
              'documentId': map[_columnPdfDocumentId],
            }),
      lastKnownLineNumber: map[_columnLastKnownLine] as int?,
      status: PersonalNote.storedStatus(
        map[_columnStatus] as String,
        map[_columnScope],
      ),
      content: map[_columnContent] as String,
      contentPlain:
          map[_columnContentPlain] as String? ??
          (map[_columnContent] as String),
      contentFormat: PersonalNoteContentFormat.values.byName(
        map[_columnContentFormat] as String? ??
            PersonalNoteContentFormat.plain.name,
      ),
      tags: normalizePersonalNoteTags(
        (jsonDecode(map[_columnTags] as String? ?? '[]') as List)
            .cast<String>(),
      ),
      createdAt: DateTime.parse(map[_columnCreatedAt] as String),
      updatedAt: DateTime.parse(map[_columnUpdatedAt] as String),
    );
  }

  // המונה של החיבור אינו קורא מהקובץ וכולל גם כתיבה שטרם פורסמה למאזינים.
  int _localSearchRevision(Database db) =>
      db.select('SELECT total_changes()').single.values.single as int;

  /// מחזיק את קובץ המסד עד סיום קורא הרקע. סגירה/העברה מבטלת ומנקזת אותו.
  /// הגרסה נבדקת גם אחרי הקריאה כדי לא להציג עמוד שהתיישן בזמן עריכה.
  Future<({T value, PersonalNotesSearchRevision revision})> readForSearch<T>(
    PersonalNotesSearchCancellation cancellation,
    PersonalNotesSqlRead<T> read, {
    PersonalNotesSearchRevision? expectedRevision,
  }) async {
    final generation = _generation;
    cancellation.throwIfCancelled();
    final db = await database;
    cancellation.throwIfCancelled();
    if (_generation != generation || !identical(db, _database)) {
      throw const PersonalNotesSearchCancelled();
    }
    final current = _localSearchRevision(db);
    if (expectedRevision != null &&
        (expectedRevision.generation != generation ||
            expectedRevision.revision != current)) {
      throw const PersonalNotesSearchStale();
    }
    final lease = (cancellation: cancellation, done: Completer<void>());
    _searchReads.add(lease);
    try {
      final result = await readPersonalNotesInWorker(
        _databasePath!,
        _VersionedSearchRead(read, expectedRevision?.dataVersion),
        cancellation,
      );
      cancellation.throwIfCancelled();
      if (current != _localSearchRevision(db)) {
        throw const PersonalNotesSearchStale();
      }
      return (
        value: result.value,
        revision: (
          generation: generation,
          revision: current,
          dataVersion: result.dataVersion,
        ),
      );
    } finally {
      _searchReads.remove(lease);
      lease.done.complete();
    }
  }

  /// סוגר את המסד. בהעברת תיקייה ממתינים ל-[reopenAfter] לפני פתיחה מחדש.
  Future<void> close({Future<void>? reopenAfter}) async {
    if (reopenAfter != null) {
      _reopenAfter = reopenAfter;
      void clearGate() {
        if (identical(_reopenAfter, reopenAfter)) _reopenAfter = null;
      }

      unawaited(
        reopenAfter.then<void>(
          (_) => clearGate(),
          onError: (Object _) => clearGate(),
        ),
      );
    }
    final closing = _closing;
    if (closing != null) return closing;
    _generation++;
    final opening = _opening;
    final reads = List.of(_searchReads);
    for (final read in reads) {
      read.cancellation.cancel();
    }
    return _closing = _finishClose(
      opening,
      reads.map((read) => read.done.future),
    ).whenComplete(() => _closing = null);
  }

  Future<void> _finishClose(
    Future<Database>? opening,
    Iterable<Future<void>> reads,
  ) async {
    if (opening != null) {
      try {
        await opening;
      } catch (_) {
        // כשל פתיחה כבר נמסר לקורא שביקש את החיבור.
      }
    }
    await Future.wait(reads);
    _closeDatabase();
  }

  void _closeDatabase() {
    final db = _database;
    if (db != null) {
      closeWithCheckpoint(db);
      _database = null;
      _databasePath = null;
    }
  }
}

class _VersionedSearchRead<T>
    implements PersonalNotesSqlRead<({T value, int dataVersion})> {
  const _VersionedSearchRead(this.read, this.expectedVersion);

  final PersonalNotesSqlRead<T> read;
  final int? expectedVersion;

  @override
  Future<({T value, int dataVersion})> run(
    Database db,
    Future<void> Function() checkpoint,
  ) async {
    final version = PersonalNotesDatabase._searchDataVersion(db)!;
    if (expectedVersion != null && expectedVersion != version) {
      throw const PersonalNotesSearchStale();
    }
    final value = await read.run(db, checkpoint);
    await checkpoint();
    if (version != PersonalNotesDatabase._searchDataVersion(db)) {
      throw const PersonalNotesSearchStale();
    }
    return (value: value, dataVersion: version);
  }
}

/// Information about a book that has notes
class BookNotesInfo {
  final String bookId;
  final int noteCount;
  final DateTime lastUpdated;

  BookNotesInfo({
    required this.bookId,
    required this.noteCount,
    required this.lastUpdated,
  });
}

/// כתיבות עצמאיות שהודעות השינוי שלהן נאספות עד לסיום הפעולה.
class PersonalNotesNotificationBatch {
  PersonalNotesNotificationBatch._(this._database);

  final PersonalNotesDatabase _database;
  final _changedBooks = <String>{};

  Future<void> insertNote(PersonalNote note) =>
      _database._insertNote(note, notificationBatch: _changedBooks);

  Future<void> updateNote(PersonalNote note) =>
      _database._updateNote(note, notificationBatch: _changedBooks);
}
