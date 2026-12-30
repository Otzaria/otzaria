import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/sqlite3_utils.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/user_content_import/models/user_import_models.dart';
import 'package:otzaria/user_content_import/services/user_headings_builder.dart';
import 'package:path/path.dart' as p;

/// גישת כתיבה/קריאה לנתוני-המשתמש ב-user_books.db: דור הספר (book_generation)
/// וקישורי-משתמש מיובאים (user_link).
///
/// משתמש ב-SQL ישיר על אותו [MyDatabase] של user_books.db (writable).
class UserContentRepository {
  final MyDatabase _db;
  bool _seeded = false;

  UserContentRepository(this._db);

  /// צד [side] של הקישור אינו ספר אישי, או שהספר עדיין בספרייה האישית.
  /// קישור שיובא ידנית נשאר גם אחרי שהספר שלו נמחק, ואין לו תוכן להציג.
  static String _bookExists(String side, {String alias = ''}) =>
      '($alias${side}IsUserBook = 0 OR EXISTS '
      '(SELECT 1 FROM book WHERE title = $alias${side}Title))';

  /// מוחק את כל נתוני-הייבוא (דור + קישורים). ב-user_books.db טבלאות אלה
  /// מנוהלות אך ורק ע"י הייבוא, לכן בטוח לרוקן. משמש את פעולת "נקה הכל"
  /// (הייבוא עצמו מצטבר ואינו מנקה).
  Future<void> clearAllUserContent() async {
    final db = await _db.database;
    db.execute('DELETE FROM book_generation');
    // רק ייבוא ידני: קישורים עם source שייכים לתיקיית הספרים, ומחיקתם כאן
    // הייתה מעלימה אותם עד הסריקה הבאה.
    db.execute('DELETE FROM user_link WHERE source IS NULL');
    db.execute('DELETE FROM book_author');
    db.execute('DELETE FROM author');
    // כותרות וגרסאות מקובצי התיקייה אינן "מיובאות" — הן חוזרות בסריקה הבאה.
    await forgetSidecar(manualImportSource);
  }

  /// מה ש-[clearAllUserContent] מוחק, לפי טבלה, בסדר שמכבד את התלויות.
  static const Map<String, String> _manualContentFilters = {
    'book_generation': '1',
    'author': '1',
    'book_author': '1',
    'user_link': 'source IS NULL',
    'user_alt_toc_structure': "source = '$manualImportSource'",
    'user_alt_toc_entry':
        'structureId IN (SELECT id FROM user_alt_toc_structure '
        "WHERE source = '$manualImportSource')",
    'user_book_version': "source = '$manualImportSource'",
    'user_attached_book_version': "source = '$manualImportSource'",
  };

  /// האם יש משהו ש-[clearAllUserContent] ימחק. EXISTS בלבד — זול.
  Future<bool> hasManualContent() async {
    final db = await _db.database;
    return _manualContentFilters.entries.any(
      (e) => db
          .select('SELECT 1 FROM ${e.key} WHERE ${e.value} LIMIT 1')
          .isNotEmpty,
    );
  }

  static String _baselineTable(String table) => 'import_baseline_$table';

  /// שומר את הנתונים הידניים הקיימים כבסיס שכל בנייה מחדש משחזרת. כך ייבוא
  /// מגרסה שקדמה לספריית הקבצים אינו נמחק כשנוסף אליה הקובץ הראשון.
  Future<void> captureManualBaseline() async {
    final db = await _db.database;
    for (final MapEntry(key: table, value: filter)
        in _manualContentFilters.entries) {
      final baseline = _baselineTable(table);
      db.execute('DROP TABLE IF EXISTS $baseline');
      db.execute(
        'CREATE TABLE $baseline AS SELECT * FROM $table WHERE $filter',
      );
    }
  }

  /// מחזיר את הבסיס שנשמר ב-[captureManualBaseline], אם נשמר. ⚠️ OR IGNORE:
  /// קובץ תיקייה שכתב מאז את אותו ספר מנצח, אחרת השחזור נופל על מפתח ייחודי.
  Future<void> restoreManualBaseline() async {
    final db = await _db.database;
    for (final table in _manualContentFilters.keys) {
      final baseline = _baselineTable(table);
      final baselineColumns = _columns(db, baseline);
      if (baselineColumns.isEmpty) continue;
      // רק העמודות המשותפות: שדרוג סכמה אחרי השמירה מוסיף עמודות ליעד.
      final columns = _columns(
        db,
        table,
      ).where(baselineColumns.contains).join(', ');
      // ערכים רק של מבנים שהוחזרו בפועל, אחרת נשארים יתומים.
      final where = table == 'user_alt_toc_entry'
          ? ' WHERE structureId IN (SELECT id FROM user_alt_toc_structure '
                "WHERE source = '$manualImportSource')"
          : '';
      db.execute(
        'INSERT OR IGNORE INTO $table ($columns) '
        'SELECT $columns FROM $baseline$where',
      );
    }
  }

  Future<void> dropManualBaseline() async {
    final db = await _db.database;
    for (final table in _manualContentFilters.keys) {
      db.execute('DROP TABLE IF EXISTS ${_baselineTable(table)}');
    }
  }

  static List<String> _columns(sqlite3.Database db, String table) => [
    for (final row in db.select('PRAGMA table_info($table)'))
      row['name'] as String,
  ];

  // ---- דורות ----

  /// מוסיף את שמות הדורות הקנוניים (idempotent). מבוצע פעם אחת לכל instance —
  /// קריאות חוזרות (למשל מכל setBookGeneration) הן no-op.
  Future<void> seedCanonicalGenerations() async {
    if (_seeded) return;
    final db = await _db.database;
    for (final name in kCanonicalEraNames) {
      db.execute('INSERT OR IGNORE INTO generation (name) VALUES (?)', [name]);
    }
    _seeded = true;
  }

  Future<int?> generationIdByName(String name) async {
    final db = await _db.database;
    final rows = db.select('SELECT id FROM generation WHERE name = ? LIMIT 1', [
      name,
    ]);
    return rows.isEmpty ? null : rows.first['id'] as int;
  }

  Future<int?> bookIdByTitle(String title, {int? categoryId}) async {
    final db = await _db.database;
    final rows = categoryId != null
        ? db.select(
            'SELECT id FROM book WHERE title = ? AND categoryId = ? LIMIT 1',
            [title, categoryId],
          )
        : db.select('SELECT id FROM book WHERE title = ? LIMIT 1', [title]);
    return rows.isEmpty ? null : rows.first['id'] as int;
  }

  /// קובע את דור הספר לפי שם דור קנוני (מחליף דור קודם — idempotent).
  Future<void> setBookGeneration(int bookId, String eraName) async {
    await seedCanonicalGenerations();
    final genId = await generationIdByName(eraName);
    if (genId == null) return;
    final db = await _db.database;
    db.execute('DELETE FROM book_generation WHERE bookId = ?', [bookId]);
    db.execute(
      'INSERT INTO book_generation (bookId, generationId) VALUES (?, ?)',
      [bookId, genId],
    );
  }

  /// קובע את מחבר הספר (מחליף מחבר קודם — idempotent). המחבר מוזרם משם
  /// ל-`book.author` ומשתתף באיתור בספרייה (issue #1082).
  Future<void> setBookAuthor(int bookId, String authorName) async {
    final db = await _db.database;
    db.execute('INSERT OR IGNORE INTO author (name) VALUES (?)', [authorName]);
    final authorId =
        db.select('SELECT id FROM author WHERE name = ? LIMIT 1', [
              authorName,
            ]).first['id']
            as int;
    db.execute('DELETE FROM book_author WHERE bookId = ?', [bookId]);
    db.execute('INSERT INTO book_author (bookId, authorId) VALUES (?, ?)', [
      bookId,
      authorId,
    ]);
  }

  // ---- כותרות וגרסאות ----

  /// המקור של נתונים שיובאו מדיאלוג ההגדרות (ולא מקובץ שבתיקיית הספרים).
  static const manualImportSource = 'import';

  /// כותב מחדש את כל מבני הכותרות של [bookId] שמקורם ב-[source].
  Future<void> replaceBookHeadings(
    int bookId,
    List<UserAltTocStructureData> structures, {
    required String source,
  }) async {
    final db = await _db.database;
    db.execute(
      'DELETE FROM user_alt_toc_entry WHERE structureId IN '
      '(SELECT id FROM user_alt_toc_structure WHERE bookId = ? AND source = ?)',
      [bookId, source],
    );
    db.execute(
      'DELETE FROM user_alt_toc_structure WHERE bookId = ? AND source = ?',
      [bookId, source],
    );

    for (var position = 0; position < structures.length; position++) {
      final structure = structures[position];
      // שמות שונים יכולים לקבל אותו מפתח קנוני. מחליפים רק מבנה באותו שם.
      db.execute(
        'DELETE FROM user_alt_toc_entry WHERE structureId IN '
        '(SELECT id FROM user_alt_toc_structure WHERE bookId = ? AND heTitle = ?)',
        [bookId, structure.heTitle],
      );
      db.execute(
        'DELETE FROM user_alt_toc_structure WHERE bookId = ? AND heTitle = ?',
        [bookId, structure.heTitle],
      );
      String availableKey(String preferred, String title) {
        // מפתח חלופי גלוי נוצר רק בהתנגשות. גם שם משתמש הזהה למפתח
        // החלופי מקבל מפתח פנוי משלו, כדי שה-bridge יוכל לבחור כל מבנה במדויק.
        var candidate = preferred;
        var suffix = 1;
        while (db.select(
          'SELECT 1 FROM user_alt_toc_structure WHERE bookId = ? AND key = ?',
          [bookId, candidate],
        ).isNotEmpty) {
          candidate = suffix == 1
              ? '$preferred:$title'
              : '$preferred:$title:$suffix';
          suffix++;
        }
        return candidate;
      }

      // Headings היה גם שם משתמש חוקי לפני המיפוי החדש של כותרות.
      // שומרים את המפתח הישן של השם האנגלי ומפנים לעברי מפתח אחר.
      if (structure.heTitle == 'Headings' && structure.key == 'Headings') {
        final old = db.select(
          'SELECT id FROM user_alt_toc_structure '
          "WHERE bookId = ? AND key = 'Headings' AND heTitle = 'כותרות'",
          [bookId],
        );
        if (old.isNotEmpty) {
          db.execute(
            'UPDATE user_alt_toc_structure SET key = ? WHERE id = ?',
            [availableKey('Headings:כותרות', 'כותרות'), old.single['id']],
          );
        }
      }
      final key = availableKey(structure.key, structure.heTitle);
      db.execute(
        'INSERT INTO user_alt_toc_structure '
        '(bookId, key, heTitle, position, source) VALUES (?, ?, ?, ?, ?)',
        [bookId, key, structure.heTitle, position, source],
      );
      final structureId = db.lastInsertRowId;
      final ids = <int>[];
      for (final entry in structure.entries) {
        db.execute(
          'INSERT INTO user_alt_toc_entry '
          '(structureId, parentId, level, text, lineIndex, isLastChild, hasChildren) '
          'VALUES (?, ?, ?, ?, ?, ?, ?)',
          [
            structureId,
            entry.parentIndex == null ? null : ids[entry.parentIndex!],
            entry.level,
            entry.text,
            entry.lineIndex,
            entry.isLastChild ? 1 : 0,
            entry.hasChildren ? 1 : 0,
          ],
        );
        ids.add(db.lastInsertRowId);
      }
    }
  }

  /// כותב מחדש את רשומות הגרסאות שמקורן ב-[source].
  /// מחזיר false אם ספר אישי נמחק לפני כתיבת הרשומה שלו.
  Future<bool> replaceVersions(
    List<UserBookVersionRecord> versions, {
    required String source,
    List<AttachedBookVersionRecord> attachedVersions = const [],
  }) async {
    final db = await _db.database;
    db.execute('DELETE FROM user_book_version WHERE source = ?', [source]);
    db.execute('DELETE FROM user_attached_book_version WHERE source = ?', [
      source,
    ]);
    for (final version in attachedVersions) {
      db.execute(
        'INSERT OR REPLACE INTO user_attached_book_version '
        '(versionDb, versionBookTitle, primarySource, primaryTitle, '
        'primaryCategoryPath, versionTitle, versionNotes, priority, source) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          version.versionDb,
          version.versionBookTitle,
          version.primarySource.wireKey,
          version.primaryTitle,
          version.primaryCategoryPath,
          version.versionTitle,
          version.versionNotes,
          version.priority,
          source,
        ],
      );
    }
    var allApplied = true;
    for (final version in versions) {
      db.execute(
        'INSERT OR REPLACE INTO user_book_version '
        '(versionBookId, primaryBookId, primarySource, primaryTitle, '
        'primaryCategoryPath, versionTitle, versionNotes, priority, source) '
        'SELECT ?1, ?2, ?, ?, ?, ?, ?, ?, ? '
        'WHERE EXISTS (SELECT 1 FROM book WHERE id = ?1) '
        'AND (?2 IS NULL OR EXISTS (SELECT 1 FROM book WHERE id = ?2))',
        [
          version.versionBookId,
          version.primaryBookId,
          version.primarySource.wireKey,
          version.primaryTitle,
          version.primaryCategoryPath,
          version.versionTitle,
          version.versionNotes,
          version.priority,
          source,
        ],
      );
      if (db.updatedRows == 0) allApplied = false;
    }
    return allApplied;
  }

  /// מוחק את כל מה שנקלט מקובץ [source] (כותרות, גרסאות וקישורים), ואת רישום
  /// המעקב שלו.
  Future<void> forgetSidecar(String source) async {
    final db = await _db.database;
    db.execute(
      'DELETE FROM user_alt_toc_entry WHERE structureId IN '
      '(SELECT id FROM user_alt_toc_structure WHERE source = ?)',
      [source],
    );
    db.execute('DELETE FROM user_alt_toc_structure WHERE source = ?', [source]);
    db.execute('DELETE FROM user_book_version WHERE source = ?', [source]);
    db.execute('DELETE FROM user_attached_book_version WHERE source = ?', [
      source,
    ]);
    db.execute('DELETE FROM user_link WHERE source = ?', [source]);
    db.execute('DELETE FROM user_sidecar_link_book WHERE path = ?', [source]);
    db.execute('DELETE FROM user_sidecar_file WHERE path = ?', [source]);
  }

  /// חתימת היישום האחרון של קובץ נלווה, או null אם מעולם לא יושם.
  Future<String?> sidecarSignature(String path) async {
    final db = await _db.database;
    final rows = db.select(
      'SELECT signature FROM user_sidecar_file WHERE path = ? LIMIT 1',
      [path],
    );
    return rows.isEmpty ? null : rows.first['signature'] as String;
  }

  /// מצב הספרים האישיים בכותרות שקובץ הקישורים מזכיר.
  /// גם הופעת ספר אישי בכותרת שהייתה רשמית מבטלת את החתימה.
  Future<String> sidecarLinkBookSignature(String source) async {
    final db = await _db.database;
    final rows = db.select(
      '''
      SELECT d.title, d.categoryId, b.id, b.lastModified, b.totalLines
      FROM user_sidecar_link_book d LEFT JOIN book b
        ON b.title = d.title
        AND (d.categoryId = -1 OR b.categoryId = d.categoryId)
      WHERE d.path = ?
      ORDER BY d.title, d.categoryId, b.id
    ''',
      [source],
    );
    final state = jsonEncode([
      for (final row in rows)
        [
          row['title'],
          row['categoryId'],
          row['id'],
          row['lastModified'],
          row['totalLines'],
        ],
    ]);
    return sha256.convert(utf8.encode(state)).toString();
  }

  /// מעדכן רק בעת קליטת קובץ; בדיקת חתימה בסריקות הבאות קוראת רשימה מצומצמת.
  Future<void> replaceSidecarLinkBookDependencies(String source) async {
    final db = await _db.database;
    db.execute('DELETE FROM user_sidecar_link_book WHERE path = ?', [source]);
    db.execute(
      '''
      INSERT INTO user_sidecar_link_book (path, title, categoryId)
      SELECT ?, title, -1 FROM (
        SELECT sourceTitle AS title
        FROM user_link WHERE source = ?
        UNION
        SELECT targetTitle AS title
        FROM user_link WHERE source = ?
      )
    ''',
      [source, source, source],
    );
  }

  Future<void> setSidecarSignature(String path, String signature) async {
    final db = await _db.database;
    db.execute(
      'INSERT OR REPLACE INTO user_sidecar_file (path, signature) VALUES (?, ?)',
      [path, signature],
    );
  }

  /// נתיבי הקבצים הנלווים שכבר יושמו ויושבים תחת [folderPath].
  Future<List<String>> trackedSidecarsUnder(String folderPath) async {
    final db = await _db.database;
    // ⚠️ בלי המפריד "C:\ספרים" תופס גם את "C:\ספרים2", וסריקת האחת הייתה
    // שוכחת — ומוחקת את קישוריהם של — הקבצים הנלווים של השנייה.
    final prefix = folderPath.endsWith('/') || folderPath.endsWith('\\')
        ? folderPath
        : '$folderPath${p.separator}';
    final rows = db.select(
      "SELECT path FROM user_sidecar_file WHERE path LIKE ? ESCAPE '\\'",
      ['${escapeLike(prefix)}%'],
    );
    return [for (final row in rows) row['path'] as String];
  }

  /// ספר אישי לפי כותרת (ואם צוינה — קטגוריה), עם נתיב הקובץ שלו.
  Future<
    ({
      int id,
      String? filePath,
      String? fileType,
      int lastModified,
      int? fileSize,
    })?
  >
  bookFileByTitle(String title, {int? categoryId}) async {
    final db = await _db.database;
    final rows = categoryId != null
        ? db.select(
            'SELECT id, filePath, fileType, lastModified, fileSize FROM book '
            'WHERE title = ? AND categoryId = ? LIMIT 1',
            [title, categoryId],
          )
        : db.select(
            'SELECT id, filePath, fileType, lastModified, fileSize FROM book '
            'WHERE title = ? LIMIT 1',
            [title],
          );
    if (rows.isEmpty) return null;
    final row = rows.first;
    return (
      id: row['id'] as int,
      filePath: row['filePath'] as String?,
      fileType: row['fileType'] as String?,
      lastModified: row['lastModified'] as int? ?? 0,
      fileSize: row['fileSize'] as int?,
    );
  }

  /// מועמדים לכותרות של עותק עצמאי באותה תיקייה. שתי תוצאות הן עמימות.
  Future<List<({int id, String fileType, int lastModified, int? fileSize})>>
  storedBooksInFolder(
    String title, {
    required List<String> categoryPath,
    required String sourceName,
  }) async {
    int? categoryId;
    for (final name in categoryPath) {
      final category = await _db.categoryDao.getCategoryByTitleAndParent(
        name,
        categoryId,
      );
      if (category == null) return const [];
      categoryId = category.id;
    }
    final db = await _db.database;
    return [
      for (final row in db.select(
        'SELECT id, fileType, lastModified, fileSize FROM book '
        'WHERE title = ? AND categoryId = ? '
        'AND sourceId = (SELECT id FROM source WHERE name = ?) '
        "AND (filePath IS NULL OR trim(filePath) = '') "
        "AND fileType IN ('txt', 'text') LIMIT 2",
        [title, categoryId, sourceName],
      ))
        (
          id: row['id'] as int,
          fileType: row['fileType'] as String,
          lastModified: row['lastModified'] as int? ?? 0,
          fileSize: row['fileSize'] as int?,
        ),
    ];
  }

  /// שורות ספר ששמור כעותק עצמאי, כפי שהקורא מציג אותן (השורות מאוחות
  /// ב-`\n` ומפוצלות שוב). null = אין לספר שורות במסד.
  Future<List<String>?> storedBookLines(int bookId) async {
    final rows = await _db.lineDao.selectContentByBookId(bookId);
    if (rows.isEmpty) return null;
    return rows.join('\n').split('\n');
  }

  /// ספר אישי לפי נתיב הקובץ שלו.
  Future<({int id, String? fileType, int lastModified})?> bookByFilePath(
    String filePath,
  ) async {
    final db = await _db.database;
    final rows = db.select(
      'SELECT id, fileType, lastModified FROM book WHERE filePath = ? LIMIT 1',
      [filePath],
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    return (
      id: row['id'] as int,
      fileType: row['fileType'] as String?,
      lastModified: row['lastModified'] as int? ?? 0,
    );
  }

  // ---- קישורי-משתמש ----

  /// מוסיף קישור-משתמש, או דורס קישור זהה אם כבר קיים. שני קישורים נחשבים
  /// "זהים" כשכל שדות הזיהוי שווים (מקור, שורת-מקור, יעד ומיקומו) — targetRef
  /// הוא תצוגה בלבד ואינו חלק מהזהות. כך ייבוא חוזר מצטבר ואינו מכפיל.
  Future<void> upsertUserLink(UserLinkRecord link, {String? source}) async {
    final db = await _db.database;
    _deleteUserLinksAt(db, link, source);
    _insertUserLink(db, link, source);
  }

  /// כל צמד-שורות נמחק *פעם אחת* ואז נכתבות כל רשומותיו. ב-[upsertUserLink]
  /// לבדו, הרשומה השנייה של צמד רב-עוגנים הייתה מוחקת את הראשונה.
  Future<void> replaceUserLinks(
    Iterable<UserLinkRecord> links, {
    String? source,
  }) async {
    final db = await _db.database;
    // קובץ תיקייה מגדיר את קישוריו במלואם: כל מה שהיה ממנו יורד, ואז נכתב
    // מה שיש בו עכשיו. בייבוא ידני (source == null) הכתיבה נשארת מצטברת.
    if (source != null) {
      db.execute('DELETE FROM user_link WHERE source = ?', [source]);
    }
    // כשהמקור כבר נמחק במלואו, אין צמד לנקות.
    final cleared = <String>{};
    for (final link in links) {
      if (source != null) {
        _insertUserLink(db, link, source);
        continue;
      }
      final key = [
        link.sourceTitle,
        link.sourceIsUserBook,
        link.sourceCategoryId,
        link.sourceLineIndex,
        link.targetTitle,
        link.targetIsUserBook,
        link.targetCategoryId,
        link.targetLineIndex,
        link.sourceDb,
        link.targetDb,
      ].join('|');
      if (cleared.add(key)) _deleteUserLinksAt(db, link, source);
      _insertUserLink(db, link, source);
    }
  }

  /// מוחק את קישורי הצמד של [link] *מאותו [source]*. IS ולא =, כדי ש-NULL
  /// ישווה ל-NULL; כפילות בין מקורות מתמזגת בתצוגה ב-`dedupeUserLinks`.
  void _deleteUserLinksAt(
    sqlite3.Database db,
    UserLinkRecord link,
    String? source,
  ) {
    db.execute(
      'DELETE FROM user_link WHERE sourceTitle = ? AND sourceIsUserBook = ? '
      'AND sourceCategoryId IS ? AND sourceLineIndex = ? '
      'AND targetTitle = ? AND targetIsUserBook = ? AND targetCategoryId IS ? '
      'AND targetLineIndex IS ? AND source IS ? '
      'AND sourceDb IS ? AND targetDb IS ?',
      [
        link.sourceTitle,
        link.sourceIsUserBook ? 1 : 0,
        link.sourceCategoryId,
        link.sourceLineIndex,
        link.targetTitle,
        link.targetIsUserBook ? 1 : 0,
        link.targetCategoryId,
        link.targetLineIndex,
        source,
        link.sourceDb,
        link.targetDb,
      ],
    );
  }

  void _insertUserLink(
    sqlite3.Database db,
    UserLinkRecord link,
    String? source,
  ) {
    db.execute(
      'INSERT INTO user_link (sourceTitle, sourceCategoryId, sourceIsUserBook, '
      'sourceLineIndex, targetTitle, targetCategoryId, targetIsUserBook, '
      'targetRef, targetLineIndex, anchorStart, anchorEnd, anchorLabel, '
      'sourceLineIndexEnd, targetLineIndexEnd, targetRefEnd, connectionType, '
      'source, sourceDb, targetDb) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        link.sourceTitle,
        link.sourceCategoryId,
        link.sourceIsUserBook ? 1 : 0,
        link.sourceLineIndex,
        link.targetTitle,
        link.targetCategoryId,
        link.targetIsUserBook ? 1 : 0,
        link.targetRef,
        link.targetLineIndex,
        link.anchorStart,
        link.anchorEnd,
        link.anchorLabel,
        link.sourceLineIndexEnd,
        link.targetLineIndexEnd,
        link.targetRefEnd,
        link.connectionType,
        source,
        link.sourceDb,
        link.targetDb,
      ],
    );
  }

  /// קישורי-משתמש *יוצאים* מספר מקור (לפי כותרת+דגל), בטווח שורות (0-based,
  /// כולל). כשידועה קטגוריית המקור מסננים גם לפיה; שורות בלי קטגוריה עוברות.
  ///
  /// קישור-טווח נכלל גם כששורת הפתיחה שלו לפני החלון והטווח נמשך לתוכו —
  /// אחרת גלילה לאמצע טווח הייתה מאבדת את הקישור. [startLines] מצמצם לקישורים
  /// שמתחילים בשורות אלה.
  Future<List<UserLinkRecord>> forwardUserLinks(
    String sourceTitle, {
    required bool sourceIsUserBook,
    String? sourceDb,
    int? sourceCategoryId,
    int? startLineIndex,
    int? endLineIndex,
    Set<int>? startLines,
  }) async {
    final db = await _db.database;
    final categoryClause = sourceCategoryId != null
        ? 'AND (sourceCategoryId IS NULL OR sourceCategoryId = ?)'
        : '';
    final hasRange = startLineIndex != null && endLineIndex != null;
    final rangeClause = hasRange
        ? 'AND sourceLineIndex <= ? '
              'AND COALESCE(sourceLineIndexEnd, sourceLineIndex) >= ?'
        : '';
    final startsClause = startLines == null
        ? ''
        : 'AND sourceLineIndex IN (SELECT value FROM json_each(?))';
    final rows = db.select(
      'SELECT * FROM user_link WHERE sourceTitle = ? AND sourceIsUserBook = ? '
      'AND sourceDb IS ? AND ${_bookExists('target')} '
      '$categoryClause $rangeClause $startsClause '
      'ORDER BY sourceLineIndex, id',
      [
        sourceTitle,
        sourceIsUserBook ? 1 : 0,
        sourceDb,
        ?sourceCategoryId,
        if (hasRange) ...[endLineIndex, startLineIndex],
        if (startLines != null) '[${startLines.join(',')}]',
      ],
    );
    return rows.map(_fromRow).toList();
  }

  /// קישורי-משתמש *נכנסים* אל ספר יעד (לפי כותרת) — לתצוגה הפוכה. למשל
  /// מפרש-משתמש על ספר רשמי מופיע כשפותחים את הספר הרשמי.
  /// קישורי [LinkTypes.linker] חד-כיווניים.
  ///
  /// כמו ב-[forwardUserLinks], קישור-טווח נכלל גם כשהחלון מתחיל באמצעו.
  Future<List<UserLinkRecord>> inverseUserLinks(
    String targetTitle, {
    required bool targetIsUserBook,
    String? targetDb,
    int? targetCategoryId,
    int? startLineIndex,
    int? endLineIndex,
    Set<int>? startLines,
  }) async {
    final db = await _db.database;
    // כשידועה קטגוריית היעד, מסננים גם לפיה (כדי לא לערבב בין שני ספרי-יעד
    // בעלי אותה כותרת בקטגוריות שונות). שורות בלי קטגוריה תמיד עוברות.
    final categoryClause = targetCategoryId != null
        ? 'AND (ul.targetCategoryId IS NULL OR ul.targetCategoryId = ?)'
        : '';
    final hasRange = startLineIndex != null && endLineIndex != null;
    final rangeClause = hasRange
        ? 'AND ul.targetLineIndex <= ? '
              'AND COALESCE(ul.targetLineIndexEnd, ul.targetLineIndex) >= ?'
        : '';
    final startsClause = startLines == null
        ? ''
        : 'AND ul.targetLineIndex IN (SELECT value FROM json_each(?))';
    final rows = db.select(
      'SELECT ul.* FROM user_link ul '
      'WHERE ul.targetTitle = ? AND ul.targetIsUserBook = ? '
      'AND ul.targetDb IS ? AND UPPER(ul.connectionType) != ? '
      'AND ${_bookExists('source', alias: 'ul.')} '
      '$categoryClause $rangeClause $startsClause '
      'ORDER BY ul.targetLineIndex, ul.id',
      [
        targetTitle,
        targetIsUserBook ? 1 : 0,
        targetDb,
        LinkTypes.linker,
        ?targetCategoryId,
        if (hasRange) ...[endLineIndex, startLineIndex],
        if (startLines != null) '[${startLines.join(',')}]',
      ],
    );
    return rows.map(_fromRow).toList();
  }

  /// הכותרות לרשימת הבחירה, ולכל כותרת האם יש לפחות קישור פתיר אחד.
  Future<Map<String, bool>> userCommentatorAvailability(
    String sourceTitle, {
    required bool sourceIsUserBook,
    String? sourceDb,
    int? sourceCategoryId,
  }) async {
    final details = await userCommentatorDetails(
      sourceTitle,
      sourceIsUserBook: sourceIsUserBook,
      sourceDb: sourceDb,
      sourceCategoryId: sourceCategoryId,
    );
    return {
      for (final entry in details.entries) entry.key: entry.value.resolved,
    };
  }

  Future<Map<String, ({bool resolved, Set<BookSource?> sources})>>
  userCommentatorDetails(
    String sourceTitle, {
    required bool sourceIsUserBook,
    String? sourceDb,
    int? sourceCategoryId,
  }) async {
    final rows = await _userCommentatorRows(
      sourceTitle,
      sourceIsUserBook: sourceIsUserBook,
      sourceDb: sourceDb,
      sourceCategoryId: sourceCategoryId,
      resolvedOnly: false,
    );
    final details = <String, ({bool resolved, Set<BookSource?> sources})>{};
    for (final row in rows) {
      final title = row['title'] as String;
      final dbSlug = row['db'] as String?;
      final source = dbSlug == null
          ? BookSource.fromUserFlag(row['isUserBook'] == 1)
          : BookSource.tryParse('d:$dbSlug');
      final previous = details[title];
      final sources = previous?.sources ?? <BookSource?>{};
      sources.add(source);
      details[title] = (
        resolved: row['isResolved'] == 1 || previous?.resolved == true,
        sources: sources,
      );
    }
    return details;
  }

  /// יעדי מפרשים שיש להם קישור פתיר, לבדיקת זמינות בלי לטעון שורות.
  Future<List<UserCommentatorTarget>> resolvedUserCommentatorTargets(
    String sourceTitle, {
    required bool sourceIsUserBook,
    String? sourceDb,
    int? sourceCategoryId,
  }) async {
    final rows = await _userCommentatorRows(
      sourceTitle,
      sourceIsUserBook: sourceIsUserBook,
      sourceDb: sourceDb,
      sourceCategoryId: sourceCategoryId,
      resolvedOnly: true,
    );
    return [
      for (final row in rows)
        (
          title: row['title'] as String,
          source:
              (switch (row['db']) {
                final String slug => BookSource.tryParse('d:$slug'),
                _ => null,
              }) ??
              BookSource.fromUserFlag(row['isUserBook'] == 1),
          categoryId: row['categoryId'] as int?,
        ),
    ];
  }

  Future<sqlite3.ResultSet> _userCommentatorRows(
    String sourceTitle, {
    required bool sourceIsUserBook,
    required String? sourceDb,
    required int? sourceCategoryId,
    required bool resolvedOnly,
  }) async {
    final db = await _db.database;
    final depIn = LinkTypes.dependentTextTypes.map((t) => "'$t'").join(', ');
    String categoryClause(String side) => sourceCategoryId != null
        ? 'AND (${side}CategoryId IS NULL OR ${side}CategoryId = ?)'
        : '';
    final resolvedClause = resolvedOnly
        ? 'AND targetLineIndex IS NOT NULL'
        : '';
    final targetIdentity = resolvedOnly
        ? ''
        : ', targetLineIndex IS NOT NULL AS isResolved';
    final sourceIdentity = resolvedOnly ? '' : ', targetLineIndex IS NOT NULL';
    return db.select(
      'SELECT targetTitle AS title, targetIsUserBook AS isUserBook, targetDb AS db, targetCategoryId AS categoryId$targetIdentity FROM user_link '
      'WHERE sourceTitle = ? AND sourceIsUserBook = ? AND sourceDb IS ? '
      'AND ${_bookExists('target')} '
      '${categoryClause('source')} AND UPPER(connectionType) IN ($depIn) '
      '$resolvedClause '
      'UNION '
      'SELECT sourceTitle, sourceIsUserBook, sourceDb, sourceCategoryId$sourceIdentity FROM user_link '
      'WHERE targetTitle = ? AND targetIsUserBook = ? AND targetDb IS ? '
      "AND ${_bookExists('source')} "
      "${categoryClause('target')} AND UPPER(connectionType) = "
      "'${LinkTypes.source}' $resolvedClause ORDER BY title",
      [
        for (var i = 0; i < 2; i++) ...[
          sourceTitle,
          sourceIsUserBook ? 1 : 0,
          sourceDb,
          ?sourceCategoryId,
        ],
      ],
    );
  }

  UserLinkRecord _fromRow(Map<String, Object?> row) => UserLinkRecord(
    sourceTitle: row['sourceTitle'] as String,
    sourceCategoryId: row['sourceCategoryId'] as int?,
    sourceIsUserBook: (row['sourceIsUserBook'] as int? ?? 0) == 1,
    sourceLineIndex: row['sourceLineIndex'] as int,
    targetTitle: row['targetTitle'] as String,
    targetCategoryId: row['targetCategoryId'] as int?,
    targetIsUserBook: (row['targetIsUserBook'] as int? ?? 0) == 1,
    targetRef: row['targetRef'] as String?,
    targetLineIndex: row['targetLineIndex'] as int?,
    anchorStart: row['anchorStart'] as int?,
    anchorEnd: row['anchorEnd'] as int?,
    anchorLabel: row['anchorLabel'] as String?,
    sourceLineIndexEnd: row['sourceLineIndexEnd'] as int?,
    targetLineIndexEnd: row['targetLineIndexEnd'] as int?,
    targetRefEnd: row['targetRefEnd'] as String?,
    connectionType: row['connectionType'] as String,
    sourceDb: row['sourceDb'] as String?,
    targetDb: row['targetDb'] as String?,
  );
}
