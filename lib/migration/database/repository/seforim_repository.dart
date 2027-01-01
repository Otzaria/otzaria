import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:logging/logging.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;
import 'package:otzaria/find_ref/repository/alt_toc_flat_entry.dart';
import 'package:otzaria/user_content_import/repository/user_alt_toc_repository.dart';

import '../../../book_protection/utils/banner_title.dart';
import '../../../utils/text/numeral_formats.dart';
import '../../../utils/text/ref_key.dart';
import '../../../utils/text/text_manipulation.dart';
import '../../models/author.dart';
import '../../models/book.dart';
import '../../models/category.dart';
import '../../models/docx_text_cache_entry.dart';
import '../../models/line.dart';
import '../daos/line_dh_dao.dart';
import '../daos/line_ref_dao.dart';
import '../../models/pdf_anchor_cache_entry.dart';
import '../../models/pdf_outline_cache_entry.dart';
import '../../models/pub_date.dart';
import '../../models/pub_place.dart';
import '../../models/source.dart';
import '../../models/toc_entry.dart';
import '../../models/toc_text.dart';
import '../../models/topic.dart';
import '../daos/database.dart';
import '../book_read.dart';
import '../db_capabilities.dart';
import '../line_content_encoder.dart';
import '../sqlite3_utils.dart';
import '../untrusted_database.dart';

part 'alt_toc_flat_index.dart';

/// רמות הגבלת המו"ל ([levels]) והבאנרים ([banners]) לפי bookId, ו-[booksByTitle]
/// — רק הספרים שבטבלאות, לאיתור לפי כותרת בלי שאילתה.
typedef BookProtectionTables = ({
  Map<int, int> levels,
  Map<int, String> banners,
  Map<String, List<({int id, int? categoryId})>> booksByTitle,
});

/// Repository class for accessing and manipulating the Seforim database.
/// Provides methods for CRUD operations on books, categories, lines, TOC entries, and links.
///
/// This is a Dart conversion of the original Kotlin SeforimRepository.
class SeforimRepository {
  final MyDatabase _database;
  final Logger _logger = Logger('SeforimRepository');

  /// Expose database for advanced operations
  MyDatabase get database => _database;

  bool _initialized = false;

  /// דוחס את השורות ש-[insertLinesBatch] כותב; רק ל-user_books.db.
  LineContentWriter? lineContentWriter;

  /// קאש LRU לערכי TOC מעובדים לכל ספר (מפתח: bookId), חסום לפי מספר הערכים
  /// הכולל — ראו [defaultTocCacheMaxEntries]. סדר ההכנסה הוא סדר השימוש.
  final Map<int, _TocBookCache> _tocCache = <int, _TocBookCache>{};
  int _tocCacheEntryCount = 0;
  final int _tocCacheMaxEntries;

  /// מספיק לכמה מהספרים הגדולים ביותר יחד; ספר שגדול מהתקרה לבדו עדיין נשמר.
  static const int defaultTocCacheMaxEntries = 200000;

  /// קאש LRU לערכי AltToc (כותרות-משנה) לכל ספר, ממוינים לפי segment, חסום
  /// לפי מספר הערכים — כמו [_tocCache].
  final _altTocCache = <(int, bool), List<AltTocIndexEntry>>{};
  int _altTocCacheEntryCount = 0;

  /// הספר הגדול ביותר כ-28 אלף ערכים; כ-5MB של אובייקטים.
  static const int _altTocCacheMaxEntries = 50000;

  /// אינדקס גלובלי לחיפוש ישיר, ללא בניית אובייקטים לכל ערכי הספר.
  AltTocFlatIndex? _altTocIndex;

  SeforimRepository(
    this._database, {
    this._tocCacheMaxEntries = defaultTocCacheMaxEntries,
  });

  Future<DbCapabilities> get _capabilities => _database.capabilities;

  /// מבטל תוכן עניינים שנשמר לפני עדכון הספר בחיבור worker נפרד.
  void invalidateExternalBookToc(int bookId) =>
      _invalidateTocCache(bookId: bookId);

  /// מבטל את ערך הקאש של [getTocEntriesForReference] ו-[getAltTocEntriesForReference].
  /// אם [bookId] סופק — מבטל רק את הערך של אותו ספר; אחרת מנקה הכול.
  void _invalidateTocCache({int? bookId}) {
    if (bookId != null) {
      _tocCacheEntryCount -= _tocCache.remove(bookId)?.all.length ?? 0;
      _altTocCacheEntryCount -=
          _altTocCache.remove((bookId, false))?.length ?? 0;
      _altTocCacheEntryCount -=
          _altTocCache.remove((bookId, true))?.length ?? 0;
    } else {
      _tocCache.clear();
      _tocCacheEntryCount = 0;
      _altTocCache.clear();
      _altTocCacheEntryCount = 0;
    }
    _altTocIndex = null;
  }

  /// מגיש את ה-AltToc הפר-ספר מתוך [index] הגלובלי, עד לאיפוס הבא.
  void attachAltTocIndex(AltTocFlatIndex index) {
    _altTocIndex = index;
    _altTocCache.clear();
    _altTocCacheEntryCount = 0;
  }

  List<AltTocIndexEntry> _putAltTocCache(
    (int, bool) key,
    List<AltTocIndexEntry> entries,
  ) {
    _altTocCacheEntryCount -= _altTocCache.remove(key)?.length ?? 0;
    _altTocCache[key] = entries;
    _altTocCacheEntryCount += entries.length;
    while (_altTocCacheEntryCount > _altTocCacheMaxEntries &&
        _altTocCache.length > 1) {
      final oldest = _altTocCache.keys.first;
      _altTocCacheEntryCount -= _altTocCache.remove(oldest)!.length;
    }
    return entries;
  }

  /// מפנה את הספרים שלא נקראו זמן רב ביותר עד שהקאש בתוך התקרה. הספר החדש
  /// נשאר גם כשהוא לבדו גדול מהתקרה — אחרת כל חיפוש בו היה בונה אותו מחדש.
  void _putTocCache(int bookId, _TocBookCache cache) {
    _tocCacheEntryCount -= _tocCache.remove(bookId)?.all.length ?? 0;
    _tocCache[bookId] = cache;
    _tocCacheEntryCount += cache.all.length;
    while (_tocCacheEntryCount > _tocCacheMaxEntries && _tocCache.length > 1) {
      final oldest = _tocCache.keys.first;
      _tocCacheEntryCount -= _tocCache.remove(oldest)!.all.length;
    }
  }

  @visibleForTesting
  int get debugTocCacheEntryCount => _tocCacheEntryCount;

  @visibleForTesting
  Iterable<int> get debugTocCachedBookIds => _tocCache.keys;

  @visibleForTesting
  int get debugAltTocCacheEntryCount => _altTocCacheEntryCount;

  @visibleForTesting
  Iterable<int> get debugAltTocCachedBookIds =>
      _altTocCache.keys.map((key) => key.$1);

  int? _lastDataVersion;

  static int _dataVersion(sqlite3.Database db) =>
      db.select('PRAGMA data_version').first.columnAt(0) as int;

  /// מחזיר בדיקה לגרסת הנתונים מאותו חיבור, כולל commits חיצוניים ב-WAL.
  Future<void Function()> captureDataVersion() async {
    final db = await _database.database;
    final version = _dataVersion(db);
    return () {
      if (_dataVersion(db) != version) {
        throw StateError('Library data changed during verification');
      }
    };
  }

  /// מנקה את קאש ה-TOC אם חיבור אחר כתב למסד מאז הקריאה הקודמת — לחיבור
  /// קריאה נוסף (worker), שאינו רואה את ה-invalidate של החיבור הכותב.
  Future<void> invalidateTocCacheIfChangedExternally() async {
    final db = await _database.database;
    final version = _dataVersion(db);
    if (_lastDataVersion != null && version != _lastDataVersion) {
      _invalidateTocCache();
    }
    _lastDataVersion = version;
  }

  /// Ensures the database is initialized before use
  Future<void> ensureInitialized() async {
    if (_initialized) return;
    await _initialize();
    _initialized = true;
  }

  /// מכוונן את החיבור לקריאות המאגר גם לפני טעינת המטא־נתונים.
  Future<void> configureConnection() async {
    final db = await _database.database;
    // cache_size שלילי נמדד בקילובייטים. למסדים מצורפים תקרה קטנה יותר
    // כי כמה חיבורים כאלה עשויים להישאר פתוחים במקביל.
    db.execute(
      _database.isUntrusted
          ? 'PRAGMA cache_size=-8000' // 8MB
          : 'PRAGMA cache_size=-32000', // 32MB
    );
    db.execute('PRAGMA temp_store=MEMORY');
    // מסד מצורף: mmap כבוי בכוונה — ראה openUntrustedReadOnlyDatabase.
    if (!_database.isUntrusted) {
      db.execute('PRAGMA mmap_size=67108864'); // 64MB
    }
    if (!_database.isReadOnly) {
      db.execute('PRAGMA page_size=4096');
    }
  }

  Future<void> _initialize() async {
    _logger.info('Initializing SeforimRepository');
    await configureConnection();

    try {
      // ה-worker סופר בחיבור שלו; אין לפתוח אותו בשביל לוג בזמן אתחול ה-UI.
      if (_database.bookReadDelegate == null) {
        final count = await _database.bookDao.countAllBooks();
        _logger.info('Database contains $count books');
      }

      // Initialize connection types cache
      await initializeConnectionTypes();
    } catch (e) {
      _logger.info('Error initializing book metadata: ${e.toString()}');
    }
  }

  // --- Line ⇄ TOC mapping ---

  /// Builds all mappings for a given book by assigning to each line
  /// the latest TOC entry whose start line index is <= line's index.
  Future<void> rebuildLineTocForBook(int bookId) async {
    final db = await _database.database;
    // המחיקה והבנייה חייבות להיות אטומיות: כשל באמצע אינו רשאי להשאיר ספר
    // ללא מיפויי line_toc. כל העבודה כאן סינכרונית בתוך טרנזקציית sqlite3.
    withTransaction(db, () {
      db.execute(
        'DELETE FROM line_toc WHERE lineId IN (SELECT id FROM line WHERE bookId = ?)',
        [bookId],
      );

      // מיזוג לינארי במקום שאילתת-משנה מתואמת פר-שורה (80 אלף פעמים):
      // כל שורה ממופה ל-tocEntry האחרון שה-lineIndex שלו <= lineIndex שלה.
      // אם כמה כותרות מתחילות באותה שורה, העמוקה ביותר היא הפעילה.
      final tocRows = db
          .select(
            '''
          SELECT t.id AS tocId, sl.lineIndex AS lineIndex
          FROM tocEntry t
          JOIN line sl ON sl.id = t.lineId
          WHERE t.bookId = ? AND t.lineId IS NOT NULL
          ORDER BY sl.lineIndex ASC, t.level ASC, t.id ASC
          ''',
            [bookId],
          )
          .toMapList();
      if (tocRows.isEmpty) return;

      final tocLineIndex = <int>[];
      final tocId = <int>[];
      for (final row in tocRows) {
        tocLineIndex.add(row['lineIndex'] as int);
        tocId.add(row['tocId'] as int);
      }

      final lineRows = db.select(
        'SELECT id, lineIndex FROM line WHERE bookId = ? ORDER BY lineIndex ASC',
        [bookId],
      ).toMapList();

      final stmt = db.prepare(
        'INSERT INTO line_toc(lineId, tocEntryId) VALUES (?, ?)',
      );
      try {
        var ti = 0;
        for (final row in lineRows) {
          final lineIndex = row['lineIndex'] as int;
          while (ti + 1 < tocLineIndex.length &&
              tocLineIndex[ti + 1] <= lineIndex) {
            ti++;
          }
          // שורות לפני הכותרת הראשונה אינן ממופות (NOT NULL על tocEntryId).
          if (tocLineIndex[ti] > lineIndex) continue;
          stmt.execute([row['id'] as int, tocId[ti]]);
        }
      } finally {
        stmt.close();
      }
    });
  }

  // --- Transactions ---

  /// Runs a synchronous block of code in a transaction.
  /// The block must be synchronous — do NOT use async/await inside it.
  /// sqlite3 is a synchronous API and using await inside a transaction
  /// would yield control to other tasks, risking database locked errors.
  Future<T> runInTransaction<T>(T Function() block) async {
    final db = await _database.database;
    late T result;
    withTransaction(db, () {
      result = block();
    });
    return result;
  }

  Future<void> setJournalMode(String mode) async {
    await executeRawQuery('PRAGMA journal_mode=$mode');
  }

  /// Rebuilds the category_closure table from the current category tree.
  Future<void> rebuildCategoryClosure() async {
    final db = await _database.database;
    // Clear existing closure data
    db.execute('DELETE FROM category_closure');

    // Load all categories
    final rows = db.select('SELECT id, parentId FROM category').toMapList();
    final parentMap = <int, int?>{};
    for (final row in rows) {
      parentMap[row['id'] as int] = row['parentId'] as int?;
    }

    // For each category, walk up to root and insert pairs
    for (final row in rows) {
      final descId = row['id'] as int;
      int? ancId = descId;

      // Self
      db.execute(
        'INSERT INTO category_closure (ancestorId, descendantId) VALUES (?, ?)',
        [descId, descId],
      );

      ancId = parentMap[descId];
      var guard = 0;
      const safety = 128;

      while (ancId != null && guard++ < safety) {
        db.execute(
          'INSERT INTO category_closure (ancestorId, descendantId) VALUES (?, ?)',
          [ancId, descId],
        );
        ancId = parentMap[ancId];
      }
    }
  }

  /// מוסיף את הרשומות הנדרשות ל-category_closure עבור קטגוריה שזה עתה הוכנסה.
  /// יש לקרוא לזה אחרי כל הכנסה מוצלחת ב-[insertCategory], כדי לשמור על הטבלה עקבית
  /// בלי צורך ב-rebuildCategoryClosure גלובלי.
  Future<void> _insertClosureForCategory(int categoryId, int? parentId) async {
    final db = await _database.database;
    // הפניה עצמית — כל קטגוריה היא צאצא של עצמה.
    db.execute(
      'INSERT OR IGNORE INTO category_closure (ancestorId, descendantId) VALUES (?, ?)',
      [categoryId, categoryId],
    );
    // ירושת כל האבות של ההורה — כולל ההורה עצמו (דרך ה-self-loop שלו).
    if (parentId != null) {
      db.execute(
        'INSERT OR IGNORE INTO category_closure (ancestorId, descendantId) '
        'SELECT ancestorId, ? FROM category_closure WHERE descendantId = ?',
        [categoryId, parentId],
      );
    }
  }

  /// Returns all descendant category IDs (including the category itself) using the
  /// category_closure table.
  Future<List<int>> getDescendantCategoryIds(int ancestorId) async {
    if (!(await _capabilities).hasCategoryClosure) return const [];
    final db = await _database.database;
    final result = db.select(
      'SELECT descendantId FROM category_closure WHERE ancestorId = ?',
      [ancestorId],
    ).toMapList();
    return result.map((row) => row['descendantId'] as int).toList();
  }

  /// האם בענף יש ספר שהמקור או הנתיב שלו מוכיחים שיוך לתיקייה מוגדרת.
  Future<bool> hasCustomFolderOwnership(
    int categoryId,
    bool Function(String? sourceName, String? filePath) ownsBook,
  ) async {
    final capabilities = await _capabilities;
    if (!capabilities.hasCategoryClosure || !capabilities.hasBookCategories) {
      return false;
    }
    final filePath = capabilities.column('book', 'filePath', qualifier: 'b');
    final hasSource = capabilities.hasColumn('source', 'name');
    final sourceId = capabilities.hasColumn('book', 'sourceId')
        ? 'COALESCE(b.sourceId, 0)'
        : '0';
    final sourceName = hasSource ? 's.name' : 'NULL';
    final sourceJoin = hasSource
        ? 'LEFT JOIN source s ON s.id = $sourceId'
        : '';
    final db = await _database.database;
    // מתחילים בצאצאי הענף, כדי לעצור בלי לסרוק ספרים מחוץ לענף.
    final statement = db.prepare('''
      SELECT $sourceName AS sourceName, $filePath
      FROM category_closure c
      CROSS JOIN book b ON b.categoryId = c.descendantId
      $sourceJoin
      WHERE c.ancestorId = ?
    ''');
    try {
      final cursor = statement.selectCursor([categoryId]);
      while (cursor.moveNext()) {
        final row = cursor.current;
        if (ownsBook(
          row['sourceName'] as String?,
          row['filePath'] as String?,
        )) {
          return true;
        }
      }
      return false;
    } finally {
      statement.close();
    }
  }

  // --- Categories ---

  /// Retrieves all categories.
  ///
  /// @return A list of all categories
  Future<List<Category>> getAllCategories() async {
    return await _database.categoryDao.getAllCategories();
  }

  /// Retrieves a category by its ID.
  ///
  /// @param id The ID of the category to retrieve
  /// @return The category if found, null otherwise
  Future<Category?> getCategory(int id) async {
    return await _database.categoryDao.getCategoryById(id);
  }

  /// מחזיר את נתיב הקטגוריה מהשורש, או מחרוזת ריקה אם היא חסרה.
  Future<String> getCategoryPath(int id) =>
      _database.categoryDao.getCategoryPath(id);

  /// Retrieves all root categories (categories without a parent).
  ///
  /// @return A list of root categories
  Future<List<Category>> getRootCategories() async {
    return await _database.categoryDao.getRootCategories();
  }

  /// Retrieves all child categories of a parent category.
  ///
  /// @param parentId The ID of the parent category
  /// @return A list of child categories
  Future<List<Category>> getCategoryChildren(int parentId) async {
    return await _database.categoryDao.getCategoriesByParentId(parentId);
  }

  /// Inserts a category into the database.
  /// If a category with the same title already exists, returns its ID instead.
  ///
  /// @param category The category to insert
  /// @return The ID of the inserted or existing category
  /// @throws Exception If the insertion fails
  Future<int> insertCategory(Category category) async {
    try {
      // בדוק אם קיימת קטגוריה עם אותו שם ואותו הורה
      final existingCategories = await _getCategoriesByParent(
        category.parentId,
      );
      final existingCategory = existingCategories.firstWhere(
        (cat) => cat.title == category.title,
        orElse: () => Category(id: 0, title: '', parentId: null, level: 0),
      );
      if (existingCategory.id != 0) {
        return existingCategory.id;
      }

      final insertedId = await _database.categoryDao.insertCategory(
        category.parentId,
        category.title,
        category.level,
      );

      // ודא שההכנסה הצליחה
      if (insertedId == 0) {
        // בדוק שוב אם הקטגוריה נוספה למרות הכל
        final updatedCategories = await _getCategoriesByParent(
          category.parentId,
        );
        final newCategory = updatedCategories.firstWhere(
          (cat) => cat.title == category.title,
          orElse: () => Category(id: 0, title: '', parentId: null, level: 0),
        );
        if (newCategory.id != 0) {
          // עדכון אינקרמנטלי של category_closure — מונע rebuild גלובלי בעלייה.
          await _insertClosureForCategory(newCategory.id, category.parentId);
          return newCategory.id;
        }
        throw Exception(
          'Failed to insert category \'${category.title}\' with parent ${category.parentId}',
        );
      }
      // עדכון אינקרמנטלי של category_closure — מונע rebuild גלובלי בעלייה.
      await _insertClosureForCategory(insertedId, category.parentId);
      return insertedId;
    } catch (e) {
      _logger.warning(
        'Repository: Error inserting category \'${category.title}\': ${e.toString()}',
      );
      // במקרה של שגיאה, בדוק אם הקטגוריה קיימת בכל זאת
      final categories = await _getCategoriesByParent(category.parentId);
      final existingCategory = categories.firstWhere(
        (cat) => cat.title == category.title,
        orElse: () => Category(id: 0, title: '', parentId: null, level: 0),
      );
      if (existingCategory.id != 0) {
        return existingCategory.id;
      }
      rethrow;
    }
  }

  Future<List<Category>> _getCategoriesByParent(int? parentId) async {
    if (parentId != null) {
      return await _database.categoryDao.getCategoriesByParentId(parentId);
    } else {
      return await _database.categoryDao.getRootCategories();
    }
  }

  /// Gets a category by its title and parent ID.
  Future<Category?> getCategoryByTitleAndParent(
    String title,
    int? parentId,
  ) async {
    return await _database.categoryDao.getCategoryByTitleAndParent(
      title,
      parentId,
    );
  }

  // --- Books ---

  /// Retrieves a book by its ID, including all related data (authors, topics, etc.).
  ///
  /// @param id The ID of the book to retrieve
  /// @return The book if found, null otherwise
  Future<Book?> getBook(int id) async {
    if (_database.bookReadDelegate != null) {
      return _database.readBooks(
        BookReadOperation.byId,
        [id],
        includeRelations: true,
      );
    }
    final bookData = await _database.bookDao.getBookById(id);
    if (bookData == null) return null;

    final authors = await _getBookAuthors(id);
    final topics = await _getBookTopics(id);
    final pubPlaces = await _getBookPubPlaces(id);
    final pubDates = await _getBookPubDates(id);

    return bookData.copyWith(
      authors: authors,
      topics: topics,
      pubPlaces: pubPlaces,
      pubDates: pubDates,
    );
  }

  /// ספרי קטגוריה ללא טעינת היחסים, כשדרושים רק שדות שורת הספר.
  Future<List<Book>> getBooksByCategoryLean(int categoryId) =>
      _database.bookDao.getBooksByCategory(categoryId);

  /// Retrieves all books in a specific category.
  ///
  /// @param categoryId The ID of the category
  /// @return A list of books in the category
  Future<List<Book>> getBooksByCategory(int categoryId) async {
    if (_database.bookReadDelegate != null) {
      return _database.readBooks(
        BookReadOperation.byCategory,
        [categoryId],
        includeRelations: true,
      );
    }
    final books = await _database.bookDao.getBooksByCategory(categoryId);
    return Future.wait(
      books.map((bookData) async {
        final authors = await _getBookAuthors(bookData.id);
        final topics = await _getBookTopics(bookData.id);
        final pubPlaces = await _getBookPubPlaces(bookData.id);
        final pubDates = await _getBookPubDates(bookData.id);
        return bookData.copyWith(
          authors: authors,
          topics: topics,
          pubPlaces: pubPlaces,
          pubDates: pubDates,
        );
      }),
    );
  }

  // Get all authors for a book
  Future<List<Author>> _getBookAuthors(int bookId) async {
    if (!(await _capabilities).hasAuthors) return const [];
    final db = await _database.database;
    final result = db
        .select(
          '''
      SELECT a.* FROM author a
      JOIN book_author ba ON a.id = ba.authorId
      WHERE ba.bookId = ?
    ''',
          [bookId],
        )
        .toMapList();
    return result.map((row) => Author.fromJson(row)).toList();
  }

  // Get all topics for a book
  Future<List<Topic>> _getBookTopics(int bookId) async {
    if (!(await _capabilities).hasTopics) return const [];
    final db = await _database.database;
    final result = db
        .select(
          '''
      SELECT t.* FROM topic t
      JOIN book_topic bt ON t.id = bt.topicId
      WHERE bt.bookId = ?
    ''',
          [bookId],
        )
        .toMapList();
    return result.map((row) => Topic.fromJson(row)).toList();
  }

  // Get all publication places for a book
  Future<List<PubPlace>> _getBookPubPlaces(int bookId) async {
    if (!(await _capabilities).hasPubPlaces) return const [];
    final db = await _database.database;
    final result = db
        .select(
          '''
      SELECT pp.* FROM pub_place pp
      JOIN book_pub_place bpp ON pp.id = bpp.pubPlaceId
      WHERE bpp.bookId = ?
    ''',
          [bookId],
        )
        .toMapList();
    return result.map((row) => PubPlace.fromJson(row)).toList();
  }

  // Get all publication dates for a book
  Future<List<PubDate>> _getBookPubDates(int bookId) async {
    if (!(await _capabilities).hasPubDates) return const [];
    final db = await _database.database;
    final result = db
        .select(
          '''
      SELECT pd.* FROM pub_date pd
      JOIN book_pub_date bpd ON pd.id = bpd.pubDateId
      WHERE bpd.bookId = ?
    ''',
          [bookId],
        )
        .toMapList();
    return result.map((row) => PubDate.fromJson(row)).toList();
  }

  /// שמות המחברים שמכילים כל אחת ממילות השאילתה, בכל סדר — להשלמה אוטומטית
  /// בסינון "לפי ממדים" של החיפוש. מחזיר שמות בלבד, בלי לטעון ספרים.
  Future<List<String>> searchAuthorNames(
    String prefix, {
    int limit = 20,
  }) async {
    final trimmed = prefix.trim();
    if (trimmed.isEmpty || limit <= 0 || !(await _capabilities).hasAuthors) {
      return const [];
    }
    final db = await _database.database;
    final words = trimmed.split(RegExp(r'\s+'));
    final result = db.select(
      'SELECT name FROM author WHERE '
      '${words.map((_) => "name LIKE ? ESCAPE '\\'").join(' AND ')} '
      'ORDER BY name LIMIT ?',
      [for (final word in words) '%${escapeLike(word)}%', limit],
    ).toMapList();
    return [
      for (final row in result)
        if (row['name'] is String) row['name'] as String,
    ];
  }

  /// כל טבלת `book_base_text` עם כותרת ספר הבסיס; ריק במסד שאין בו הטבלה.
  Future<List<Map<String, dynamic>>> loadBookBaseTexts() async {
    if (!(await _capabilities).has('book_base_text')) return const [];
    final db = await _database.database;
    return db
        .select(
          'SELECT bt.bookId AS bookId, bt.baseBookId AS baseBookId, '
          'b.title AS baseTitle FROM book_base_text bt '
          'JOIN book b ON b.id = bt.baseBookId',
        )
        .toMapList();
  }

  // Insert an author and return its ID
  Future<int> insertAuthor(String name) async {
    // Check if author already exists
    final existingId = await _database.authorDao.getAuthorIdByName(name);
    if (existingId != null) {
      return existingId;
    }

    // Insert the author
    await _database.authorDao.insertAuthor(name);

    // Get the ID by name (handles INSERT OR IGNORE case)
    final insertedId = await _database.authorDao.getAuthorIdByName(name);
    if (insertedId != null) {
      return insertedId;
    }

    // If all else fails, return a dummy ID that will be used for this session only
    _logger.warning(
      'Could not insert author \'$name\' after multiple attempts, using temporary ID',
    );
    return 999999;
  }

  // Link an author to a book
  Future<void> linkAuthorToBook(int authorId, int bookId) async {
    await _database.authorDao.linkBookAuthor(bookId, authorId);
  }

  Future<Book?> getBookByTitle(String title) async {
    if (_database.bookReadDelegate != null) {
      return _database.readBooks(
        BookReadOperation.byTitle,
        [title],
        includeRelations: true,
      );
    }
    final bookData = await _database.bookDao.getBookByTitle(title);
    if (bookData == null) return null;

    final authors = await _getBookAuthors(bookData.id);
    final topics = await _getBookTopics(bookData.id);
    final pubPlaces = await _getBookPubPlaces(bookData.id);
    final pubDates = await _getBookPubDates(bookData.id);

    return bookData.copyWith(
      authors: authors,
      topics: topics,
      pubPlaces: pubPlaces,
      pubDates: pubDates,
    );
  }

  Future<Book?> getBookByTitleAndCategory(String title, int categoryId) async {
    if (_database.bookReadDelegate != null) {
      return _database.readBooks(
        BookReadOperation.byTitleAndCategory,
        [title, categoryId],
        includeRelations: true,
      );
    }
    final bookData = await _database.bookDao.getBookByTitleAndCategory(
      title,
      categoryId,
    );
    if (bookData == null) return null;

    final authors = await _getBookAuthors(bookData.id);
    final topics = await _getBookTopics(bookData.id);
    final pubPlaces = await _getBookPubPlaces(bookData.id);
    final pubDates = await _getBookPubDates(bookData.id);

    return bookData.copyWith(
      authors: authors,
      topics: topics,
      pubPlaces: pubPlaces,
      pubDates: pubDates,
    );
  }

  Future<Book?> getBookByTitleCategoryAndFileType(
    String title,
    int categoryId,
    String fileType,
  ) async {
    if (_database.bookReadDelegate != null) {
      return _database.readBooks(
        BookReadOperation.byTitleCategoryAndFileType,
        [title, categoryId, fileType],
        includeRelations: true,
      );
    }
    final bookData = await _database.bookDao.getBookByTitleCategoryAndFileType(
      title,
      categoryId,
      fileType,
    );
    if (bookData == null) return null;

    final authors = await _getBookAuthors(bookData.id);
    final topics = await _getBookTopics(bookData.id);
    final pubPlaces = await _getBookPubPlaces(bookData.id);
    final pubDates = await _getBookPubDates(bookData.id);

    return bookData.copyWith(
      authors: authors,
      topics: topics,
      pubPlaces: pubPlaces,
      pubDates: pubDates,
    );
  }

  // Get a publication place by name, returns null if not found
  Future<PubPlace?> getPubPlaceByName(String name) async {
    return await _database.pubPlaceDao.getPubPlaceByName(name);
  }

  // Get a publication date by date, returns null if not found
  Future<PubDate?> getPubDateByDate(String date) async {
    return await _database.pubDateDao.getPubDateByDate(date);
  }

  // Insert a topic and return its ID
  Future<int> insertTopic(String name) async {
    // Check if topic already exists
    final existingId = await _database.topicDao.getTopicIdByName(name);
    if (existingId != null) {
      return existingId;
    }

    // Insert the topic
    await _database.topicDao.insertTopic(name);

    // Get the ID by name (handles INSERT OR IGNORE case)
    final insertedId = await _database.topicDao.getTopicIdByName(name);
    if (insertedId != null) {
      return insertedId;
    }

    // If all else fails, return a dummy ID that will be used for this session only
    _logger.warning(
      'Could not insert topic \'$name\' after multiple attempts, using temporary ID',
    );
    return 999999;
  }

  // Link a topic to a book
  Future<void> linkTopicToBook(int topicId, int bookId) async {
    await _database.topicDao.linkBookTopic(bookId, topicId);
  }

  // Insert a publication place and return its ID
  Future<int> insertPubPlace(String name) async {
    // Check if publication place already exists
    final existingPubPlace = await getPubPlaceByName(name);
    if (existingPubPlace != null) {
      return existingPubPlace.id;
    }

    // Insert the publication place
    await _database.pubPlaceDao.insertPubPlace(name);

    // Get the ID by name (handles INSERT OR IGNORE case)
    final insertedPubPlace = await getPubPlaceByName(name);
    if (insertedPubPlace != null) {
      return insertedPubPlace.id;
    }

    // If all else fails, return a dummy ID that will be used for this session only
    _logger.warning(
      'Could not insert publication place \'$name\' after multiple attempts, using temporary ID',
    );
    return 999999;
  }

  // Insert a publication date and return its ID
  Future<int> insertPubDate(String date) async {
    // Check if publication date already exists
    final existingPubDate = await getPubDateByDate(date);
    if (existingPubDate != null) {
      return existingPubDate.id;
    }

    // Insert the publication date
    await _database.pubDateDao.insertPubDate(date);

    // Get the ID by date (handles INSERT OR IGNORE case)
    final insertedPubDate = await getPubDateByDate(date);
    if (insertedPubDate != null) {
      return insertedPubDate.id;
    }

    // If all else fails, return a dummy ID that will be used for this session only
    _logger.warning(
      'Could not insert publication date \'$date\' after multiple attempts, using temporary ID',
    );
    return 999999;
  }

  // Link a publication place to a book
  Future<void> linkPubPlaceToBook(int pubPlaceId, int bookId) async {
    await _database.pubPlaceDao.linkBookPubPlace(bookId, pubPlaceId);
  }

  // Link a publication date to a book
  Future<void> linkPubDateToBook(int pubDateId, int bookId) async {
    await _database.pubDateDao.linkBookPubDate(bookId, pubDateId);
  }

  /// Inserts a book into the database, including all related data (authors, topics, etc.).
  /// SQLite assigns the ID via AUTOINCREMENT.
  ///
  /// @param book The book to insert
  /// @return The ID of the inserted book
  Future<int> insertBook(Book book) async {
    final bookId = await _database.bookDao.insertBook(
      book.categoryId,
      book.sourceId,
      book.title,
      book.heShortDesc,
      book.order,
      book.totalLines,
      book.isBaseBook,
      hasTargumConnection: book.hasTargumConnection,
      hasReferenceConnection: book.hasReferenceConnection,
      hasSourceConnection: book.hasSourceConnection,
      hasCommentaryConnection: book.hasCommentaryConnection,
      hasOtherConnection: book.hasOtherConnection,
      hasAltStructures: book.hasAltStructures,
      hasTeamim: book.hasTeamim,
      hasNekudot: book.hasNekudot,
      isPersonal: book.isPersonal,
      filePath: book.filePath,
      fileType: book.fileType,
      fileSize: book.fileSize,
      lastModified: book.lastModified,
      pages: book.pages,
      volume: book.volume,
    );

    for (final author in book.authors) {
      final authorId = await insertAuthor(author.name);
      await linkAuthorToBook(authorId, bookId);
    }
    for (final topic in book.topics) {
      final topicId = await insertTopic(topic.name);
      await linkTopicToBook(topicId, bookId);
    }
    for (final pubPlace in book.pubPlaces) {
      final pubPlaceId = await insertPubPlace(pubPlace.name);
      await linkPubPlaceToBook(pubPlaceId, bookId);
    }
    for (final pubDate in book.pubDates) {
      final pubDateId = await insertPubDate(pubDate.date);
      await linkPubDateToBook(pubDateId, bookId);
    }
    return bookId;
  }

  // --- Book banner / protection ---

  DbCapabilities? _protectionTablesCapabilities;
  Future<BookProtectionTables>? _protectionTables;

  /// רמות ההגבלה והבאנרים לפי bookId. הטבלאות זעירות ונטענות פעם אחת לכל
  /// מפת יכולות — טבלה שנוספה או הוחלפה מעדכנת את המפה ונטענת מחדש.
  Future<BookProtectionTables> getBookProtectionTables() async {
    final capabilities = await _capabilities;
    if (!identical(capabilities, _protectionTablesCapabilities) ||
        _protectionTables == null) {
      _protectionTablesCapabilities = capabilities;
      _protectionTables = _loadBookProtectionTables(capabilities);
    }
    try {
      return await _protectionTables!;
    } catch (_) {
      _protectionTables = null;
      rethrow;
    }
  }

  /// קורא את מדיניות הפלט העדכנית גם אחרי commit ללא שינוי סכמה.
  Future<BookProtectionTables> readFreshBookProtectionTables() async =>
      _loadBookProtectionTables(await _capabilities);

  Future<BookProtectionTables> _loadBookProtectionTables(
    DbCapabilities capabilities,
  ) async {
    if (!capabilities.hasBookProtection && !capabilities.hasBookBanners) {
      return (
        levels: const <int, int>{},
        banners: const <int, String>{},
        booksByTitle: const <String, List<({int id, int? categoryId})>>{},
      );
    }
    if (!_database.isOfficial) {
      return _readBookProtectionTables(await _database.database, capabilities);
    }
    return DbReadWorker.runMetadataOnFreshIsolate(
      _protectionTablesOnTarget(_database.readOnlyTarget, capabilities),
    );
  }

  // --- Sources ---

  /// Returns a Source by id, or null if not found.
  Future<Source?> getSourceById(int id) async {
    final db = await _database.database;
    final result = db.select('SELECT * FROM source WHERE id = ?', [
      id,
    ]).toMapList();
    if (result.isEmpty) return null;
    return Source.fromJson(result.first);
  }

  /// Returns a Source by name, or null if not found.
  Future<Source?> getSourceByName(String name) async {
    final db = await _database.database;
    final result = db.select('SELECT * FROM source WHERE name = ?', [
      name,
    ]).toMapList();
    if (result.isEmpty) return null;
    return Source.fromJson(result.first);
  }

  /// Inserts a source if missing and returns its id.
  Future<int> insertSource(String name, int newSourceId) async {
    // Check existing
    final existing = await getSourceByName(name);
    if (existing != null) return existing.id;

    final db = await _database.database;
    if (newSourceId > 0) {
      db.execute(
        'INSERT OR IGNORE INTO source (id, name) VALUES (?, ?)',
        [newSourceId, name],
      );
    } else {
      db.execute(
        'INSERT OR IGNORE INTO source (name) VALUES (?)',
        [name],
      );
    }
    final again = await getSourceByName(name);
    if (again != null) return again.id;
    throw Exception('Failed to insert source \'$name\'');
  }

  Future<void> updateBookTotalLines(int bookId, int totalLines) async {
    await _database.bookDao.updateBookTotalLines(bookId, totalLines);
  }

  // --- External Content Books ---

  /// Inserts an external content book (content stored externally, metadata in DB).
  /// External content books store file path, type, size, and last modified.
  /// Also creates TOC entries for the book if it's a text file.
  ///
  /// @param categoryId The category ID for the book
  /// @param title The book title
  /// @param filePath The full path to the file
  /// @param fileType The file type (pdf, txt, docx, etc.)
  /// @param fileSize The file size in bytes
  /// @param lastModified The last modified timestamp (milliseconds since epoch)
  /// @param heShortDesc Optional short description
  /// @param orderIndex Optional order index (defaults to 999)
  /// @param isPersonal Whether this is a personal/user-added book
  /// @param tocEntries Optional list of TOC entries to create
  /// @return The ID of the inserted book
  Future<int> insertExternalContentBook({
    required int categoryId,
    required String title,
    required String filePath,
    required String fileType,
    required int fileSize,
    required int lastModified,
    String? heShortDesc,
    double orderIndex = 999,
    bool isPersonal = false,
    List<TocEntry>? tocEntries,
    int? sourceId,
  }) async {
    // Get or create a source for external content books
    final resolvedSourceId = sourceId ?? await insertSource('external', -1);

    // הכנסת הספר וכל רשומות ה-TOC שלו בטרנזקציה אחת — commit נפרד לכל
    // רשומה מאט דרמטית ספרים עם outline גדול.
    final db = await _database.database;
    late final int bookId;
    withTransaction(db, () {
      bookId = _database.bookDao.insertBookSync(
        db,
        categoryId,
        resolvedSourceId,
        title,
        heShortDesc,
        orderIndex,
        0,
        false,
        isPersonal: isPersonal,
        filePath: filePath,
        fileType: fileType,
        fileSize: fileSize,
        lastModified: lastModified,
      );

      if (tocEntries != null && tocEntries.isNotEmpty) {
        _insertTocEntriesForExternalBookSync(db, bookId, tocEntries);
      }
    });

    return bookId;
  }

  /// Updates an external book's metadata (file size and last modified).
  Future<void> updateExternalBookMetadata(
    int bookId,
    int fileSize,
    int lastModified,
  ) async {
    _logger.fine('Updating external book metadata: bookId=$bookId');
    await _database.bookDao.updateExternalMetadata(
      bookId,
      fileSize,
      lastModified,
    );
  }

  /// מחליף אטומית את תוכן העניינים ומנקה שורות שנשמרו במסד,
  /// כדי שכשל כתיבה ישמר את התוכן הקודם לניסיון חוזר.
  Future<void> replaceExternalBookToc(
    int bookId,
    List<TocEntry> tocEntries,
  ) async {
    final db = await _database.database;
    _invalidateTocCache(bookId: bookId);
    withTransaction(db, () {
      db.execute(
        'DELETE FROM line_toc WHERE lineId IN '
        '(SELECT id FROM line WHERE bookId = ?) OR tocEntryId IN '
        '(SELECT id FROM tocEntry WHERE bookId = ?)',
        [bookId, bookId],
      );
      db.execute('DELETE FROM line_ref WHERE bookId = ?', [bookId]);
      db.execute('DELETE FROM line WHERE bookId = ?', [bookId]);
      db.execute('DELETE FROM tocEntry WHERE bookId = ?', [bookId]);
      db.execute('UPDATE book SET totalLines = 0 WHERE id = ?', [bookId]);
      _insertTocEntriesForExternalBookSync(db, bookId, tocEntries);
    });
  }

  /// Updates a book's storage details (file path, file size, last modified).
  /// Required when a book transitions between being stored externally and within the DB.
  Future<void> updateBookStorage(
    int bookId,
    String? filePath,
    int? fileSize,
    int? lastModified,
  ) async {
    _logger.fine('Updating book storage: bookId=$bookId, filePath=$filePath');
    final db = await _database.database;
    db.execute(
      'UPDATE book SET filePath = ?, fileSize = ?, lastModified = ? WHERE id = ?',
      [filePath, fileSize, lastModified, bookId],
    );
  }

  Future<void> updateBookSourceId(int bookId, int sourceId) async {
    _logger.fine('Updating book source: bookId=$bookId, sourceId=$sourceId');
    final db = await _database.database;
    db.execute(
      'UPDATE book SET sourceId = ? WHERE id = ?',
      [sourceId, bookId],
    );
  }

  /// Gets an external book by its file path.
  Future<Book?> getExternalBookByFilePath(String filePath) async {
    return await _database.bookDao.getBookByFilePath(filePath);
  }

  /// מוסיף תוכן עניינים בטרנזקציה פתוחה, עם קאש טקסטים מקומי.
  void _insertTocEntriesForExternalBookSync(
    sqlite3.Database db,
    int bookId,
    List<TocEntry> entries,
  ) {
    _invalidateTocCache(bookId: bookId);
    _logger.fine(
      'Inserting ${entries.length} TOC entries for external book $bookId',
    );
    final localToActualIds = <int, int>{};
    final tocTextIdCache = <String, int>{};

    for (final entry in entries) {
      final textId = tocTextIdCache[entry.text] ??= _database.tocTextDao
          .getOrCreateIdSync(db, entry.text);
      final actualParentId = entry.parentId == null
          ? null
          : localToActualIds[entry.parentId];

      if (entry.parentId != null && actualParentId == null) {
        throw StateError(
          'Unresolved external TOC parentId ${entry.parentId} for book $bookId',
        );
      }

      // For external books, use lineIndex (not lineId) to store the line number.
      final tocEntry = TocEntry(
        id: 0,
        bookId: bookId,
        parentId: actualParentId,
        textId: textId,
        level: entry.level,
        lineId: null,
        lineIndex: entry.lineIndex,
        isLastChild: entry.isLastChild,
        hasChildren: entry.hasChildren,
      );

      final actualTocId = _database.tocDao.insertTocEntrySync(db, tocEntry);

      if (entry.id != 0) {
        localToActualIds[entry.id] = actualTocId;
      }
    }

    _logger.fine('Inserted TOC entries for external book $bookId');
  }

  /// מוסיף בטרנזקציה אחת את כל רשומות ה-TOC של ספר שנוצר, עם קאש tocText.
  /// [entries] בסדר הוספה; `id` הוא האינדקס המקומי ו-`parentId` מפנה ל-`id`
  /// המקומי של ההורה. מחזיר מיפוי id-מקומי → id אמיתי ב-DB.
  Future<Map<int, int>> insertGeneratedTocEntries(
    int bookId,
    List<TocEntry> entries,
  ) async {
    _invalidateTocCache(bookId: bookId);
    final db = await _database.database;
    final localToDbId = <int, int>{};
    final tocTextIdCache = <String, int>{};

    withTransaction(db, () {
      for (final entry in entries) {
        final textId = tocTextIdCache[entry.text] ??= _database.tocTextDao
            .getOrCreateIdSync(db, entry.text);
        final parentDbId = entry.parentId == null
            ? null
            : localToDbId[entry.parentId];
        if (entry.parentId != null && parentDbId == null) {
          throw StateError(
            'TOC entry ${entry.id} references missing local parent '
            '${entry.parentId}',
          );
        }

        final tocEntry = TocEntry(
          id: 0,
          bookId: bookId,
          parentId: parentDbId,
          textId: textId,
          level: entry.level,
          lineId: null,
          lineIndex: entry.lineIndex,
          isLastChild: false,
          hasChildren: false,
        );

        localToDbId[entry.id] = _database.tocDao.insertTocEntrySync(
          db,
          tocEntry,
        );
      }
    });

    return localToDbId;
  }

  // --- Lines ---

  /// בודק קיום שורות מוטמעות. [uniqueTitle] דורש יעד יחיד לקישור ללא מזהה.
  Future<bool> hasStoredLines(
    int bookId, {
    String? uniqueTitle,
    int? categoryId,
  }) async {
    final caps = await _capabilities;
    if (!caps.hasLines) return false;
    final db = await _database.database;
    final matchCategory = categoryId != null && caps.hasBookCategories;
    final uniqueTitleClause = uniqueTitle == null
        ? ''
        : 'AND NOT EXISTS (SELECT 1 FROM book WHERE title = ? AND id <> ? '
              '${matchCategory ? 'AND categoryId = ?' : ''}) ';
    return db.select(
      'SELECT 1 FROM line WHERE bookId = ? ${uniqueTitleClause}LIMIT 1',
      [
        bookId,
        if (uniqueTitle != null) ...[
          uniqueTitle,
          bookId,
          if (matchCategory) categoryId,
        ],
      ],
    ).isNotEmpty;
  }

  Future<Line?> getLineByIndex(int bookId, int lineIndex) async {
    return await _database.lineDao.selectByBookIdAndIndex(bookId, lineIndex);
  }

  Future<List<Line>> getLines(int bookId, int startIndex, int endIndex) async {
    return await _database.lineDao.selectByBookIdRange(
      bookId,
      startIndex,
      endIndex,
    );
  }

  /// שורת יעד של נתיב מלא בן שלוש כותרות במבנה AltToc מסוים.
  Future<int?> getAltTocLineAtPath(
    int bookId,
    String structureKey,
    String rootTitle,
    String branchTitle,
    String leafTitle,
  ) async {
    if (!(await _capabilities).hasAltToc) return null;
    final db = await _database.database;
    final rows = db.select(
      '''
      SELECT l.lineIndex FROM alt_toc_structure st
      JOIN alt_toc_entry r ON r.structureId = st.id AND r.parentId IS NULL
      JOIN alt_toc_entry b ON b.structureId = st.id AND b.parentId = r.id
      JOIN alt_toc_entry e ON e.structureId = st.id AND e.parentId = b.id
      JOIN line l ON l.id = e.lineId AND l.bookId = st.bookId
      WHERE st.bookId = ? AND st.key = ?
      AND r.textId = (SELECT id FROM tocText WHERE text = ?)
      AND b.textId = (SELECT id FROM tocText WHERE text = ?)
      AND e.textId = (SELECT id FROM tocText WHERE text = ?)
      ORDER BY l.lineIndex LIMIT 1
      ''',
      [bookId, structureKey, rootTitle, branchTitle, leafTitle],
    );
    return rows.firstOrNull?['lineIndex'] as int?;
  }

  /// קורא שורות עוקבות שיש להן אותה קידומת heRef, עד הרכיב האחרון.
  Future<List<Line>> getRefSectionLines(int bookId, int firstLine) async {
    final firstRef = await getLineHeRef(bookId, firstLine);
    final separator = firstRef?.lastIndexOf(',') ?? -1;
    if (separator < 0) return const [];
    final prefix = firstRef!.substring(0, separator + 1);
    final db = await _database.database;
    final next = db.select(
      'SELECT lineIndex FROM line WHERE bookId = ? AND lineIndex > ? '
      'AND (heRef IS NULL OR substr(ltrim(heRef), 1, ?) <> ?) '
      'ORDER BY lineIndex LIMIT 1',
      [bookId, firstLine, prefix.length, prefix],
    );
    final end = next.isEmpty
        ? 0x7fffffffffffffff
        : (next.first['lineIndex'] as int) - 1;
    return getLines(bookId, firstLine, end);
  }

  /// תוכן כל שורות הספר בסדר השורות — מסלול קריאה רזה לאינדוקס
  /// (ראה [LineDao.selectContentByBookId]).
  Future<List<String>> getLineContents(int bookId) async {
    return await _database.lineDao.selectContentByBookId(bookId);
  }

  /// השורה שמפתחה [refKey] בכל אחד מ-[bookIds], בשאילתה מאוגדת אחת.
  ///
  /// כל מועמד מאומת מול ה-heRef שלו — טוקני המפתח חייבים להיות סיומת של
  /// טוקני ה-heRef — כך שהתנגשות hash אינה יכולה לנווט למקום שגוי.
  Future<Map<int, LineRefCandidate>> resolveRefKeyInBooks(
    List<int> bookIds,
    String refKey,
  ) async {
    final candidates = await _database.lineRefDao.candidatesForBooks(
      bookIds,
      refKeyHash(refKey),
    );
    final keyTokens = refKeyTokens(refKey);
    final resolved = <int, LineRefCandidate>{};
    for (final candidate in candidates) {
      if (resolved.containsKey(candidate.bookId)) continue;
      final heRef = candidate.heRef;
      if (heRef == null ||
          !endsWithRefKeyTokens(refKeyTokens(heRef), keyTokens)) {
        continue;
      }
      resolved[candidate.bookId] = candidate;
    }
    return resolved;
  }

  /// בונה מחדש את שורות [bookId] באינדקס ההפניות — נקרא בסיום ייצור ספר
  /// אישי, כדי שאותה רזולוציה לרמת שורה תעבוד גם ב-user_books.db.
  Future<void> rebuildLineRefIndex(int bookId) async {
    final bookTitle =
        (await _database.bookDao.getBookById(bookId))?.title ?? '';
    final refs = await _database.lineDao.selectRefsByBookId(bookId);
    final db = await _database.database;
    final entries = lineRefIndexEntries(
      refs,
      (heRef) => lineRefKeyHashes(heRef, bookTitle),
    );
    await runInTransaction(() {
      db.execute('DELETE FROM line_ref WHERE bookId = ?', [bookId]);
      final insert = db.prepare(
        'INSERT OR IGNORE INTO line_ref (bookId, refKeyHash, lineIndex) '
        'VALUES (?, ?, ?)',
      );
      try {
        for (final (hash, lineIndex) in entries) {
          insert.execute([bookId, hash, lineIndex]);
        }
      } finally {
        insert.close();
      }
    });
  }

  /// הכתובת המלאה של השורה (`heRef`, למשל "בראשית א, ב"), או `null` לשורה בלי.
  Future<String?> getLineHeRef(int bookId, int lineIndex) async {
    final db = await _database.database;
    final rows = db.select(
      'SELECT heRef FROM line WHERE bookId = ? AND lineIndex = ?',
      [bookId, lineIndex],
    );
    final heRef = rows.isEmpty
        ? null
        : (rows.first['heRef'] as String?)?.trim();
    return heRef == null || heRef.isEmpty ? null : heRef;
  }

  /// נתיב הכותרות של שורה [lineIndex] בספר [bookId] — "פרק לב", "סימן ד, סעיף ב" —
  /// זהה לפלט של `refFromTocList`, אבל בשאילתה אחת במקום טעינת כל עץ ה-TOC.
  ///
  /// נשען על `line_toc` (שורה → הכותרת שמכילה אותה) ומטפס ב-`parentId`; רמה 0
  /// אינה חלק מהכתובת, כמו במסלול העץ. `null` כשאין מיפוי לשורה.
  Future<String?> getLineBreadcrumb(int bookId, int lineIndex) async {
    if (!(await _capabilities).hasLineToc) return null;
    final db = await _database.database;
    final rows = db.select(
      'WITH RECURSIVE chain(id, parentId, textId, level) AS ('
      '  SELECT te.id, te.parentId, te.textId, te.level '
      '  FROM line l '
      '  JOIN line_toc lt ON lt.lineId = l.id '
      '  JOIN tocEntry te ON te.id = lt.tocEntryId '
      '  WHERE l.bookId = ? AND l.lineIndex = ? '
      '  UNION ALL '
      '  SELECT te.id, te.parentId, te.textId, te.level '
      '  FROM tocEntry te JOIN chain c ON te.id = c.parentId'
      ') '
      // CROSS JOIN: עם sqlite_stat1 המתכנן סורק את כל tocText במקום חיפוש לפי id.
      'SELECT t.text FROM chain c CROSS JOIN tocText t ON t.id = c.textId '
      'WHERE c.level > 0 ORDER BY c.level',
      [bookId, lineIndex],
    );
    final texts = rows
        .map((row) => (row.values.first as String?)?.trim() ?? '')
        .where((text) => text.isNotEmpty);
    final breadcrumb = texts.join(', ');
    return breadcrumb.isEmpty ? null : breadcrumb;
  }

  /// Bump when the line_ref key format changes, so existing books are
  /// re-indexed once by [backfillMissingLineRefIndexes].
  static const int lineRefIndexVersion = 2;
  static const String _lineRefIndexVersionKey = 'line_ref_index_version';

  /// בונה את האינדקס לספרים שיש להם שורות עם heRef אך אין להם שורות
  /// באינדקס, או שחסרים להם המפתחות החלקיים — ספרים אישיים שנוצרו קודם.
  Future<void> backfillMissingLineRefIndexes() async {
    final db = await _database.database;
    // Every import builds its own index (generator.dart), so the full scan
    // below is needed only once per index format.
    final done = db.select('SELECT value FROM db_meta WHERE key = ?', [
      _lineRefIndexVersionKey,
    ]);
    if (done.isNotEmpty && done.first['value'] == '$lineRefIndexVersion') {
      return;
    }
    final missing = db
        .select(
          "SELECT DISTINCT l.bookId FROM line l "
          "WHERE l.heRef IS NOT NULL AND l.heRef <> '' "
          "AND NOT EXISTS (SELECT 1 FROM line_ref lr WHERE lr.bookId = l.bookId)",
        )
        .map((row) => row['bookId'] as int)
        .toSet();
    // מפתח חלקי דורש לפחות שלושה רכיבים ב-heRef, ולכן רק שורות כאלה נבדקות.
    final candidates = db.select(
      "SELECT DISTINCT l.bookId, b.title, l.heRef FROM line l "
      "JOIN book b ON b.id = l.bookId WHERE l.heRef LIKE '%,%,%'",
    );
    final checked = <int>{};
    for (final row in candidates) {
      final bookId = row['bookId'] as int;
      if (missing.contains(bookId) || checked.contains(bookId)) continue;
      final partial = partialLineRefKeys(
        row['heRef'] as String,
        [row['title'] as String],
      );
      if (partial.isEmpty) continue;
      checked.add(bookId);
      final indexed = db.select(
        'SELECT 1 FROM line_ref WHERE bookId = ? AND refKeyHash = ? LIMIT 1',
        [bookId, refKeyHash(partial.first)],
      );
      if (indexed.isEmpty) missing.add(bookId);
    }
    for (final bookId in missing) {
      await rebuildLineRefIndex(bookId);
    }
    db.execute('INSERT OR REPLACE INTO db_meta (key, value) VALUES (?, ?)', [
      _lineRefIndexVersionKey,
      '$lineRefIndexVersion',
    ]);
  }

  /// מועמדי מפתח חלקי ([buildPartialRefKey]) בכל ספר — אחד לכל חלק שהושמט
  /// ("שט ג" בחושן משפט וביורה דעה), השורה הראשונה של כל אחד. מסד שנבנה
  /// לפני המפתחות החלקיים מחזיר map ריק.
  Future<Map<int, List<LineRefCandidate>>> resolvePartialRefKeyInBooks(
    List<int> bookIds,
    String partialKey,
  ) async {
    final candidates = await _database.lineRefDao.candidatesForBooks(
      bookIds,
      refKeyHash(partialKey),
    );
    final keyTokens = refKeyTokens(partialKey);
    final resolved = <int, List<LineRefCandidate>>{};
    final seenParts = <(int, String)>{};
    for (final candidate in candidates) {
      final heRef = candidate.heRef;
      if (heRef == null) continue;
      final tokens = refKeyTokens(heRef);
      if (!endsWithRefKeyTokens(tokens, keyTokens)) continue;
      final part = tokens
          .sublist(0, tokens.length - keyTokens.length)
          .join(' ');
      if (!seenParts.add((candidate.bookId, part))) continue;
      (resolved[candidate.bookId] ??= []).add(candidate);
    }
    return resolved;
  }

  /// דיבורי-המתחיל שתחילתם [prefix] בכל אחד מ-[bookIds] (`line_dh`).
  ///
  /// כשהתחילית לא החזירה כלום נעשה ניסיון שני של "מכיל" על [containsBookIds]
  /// בלבד — סריקה יקרה יותר, ולכן על קבוצת ספרים מצומצמת.
  /// ספר שיש לו ציון ב-[locations] מחזיר רק דיבורים שבתוכו.
  Future<List<DibburCandidate>> resolveDibburimInBooks(
    List<int> bookIds,
    String prefix, {
    List<int> containsBookIds = const [],
    Map<int, DibburLocation> locations = const {},
    int limit = 40,
  }) async {
    final rangesByBook = <int, List<(int, int)>>{};
    for (final MapEntry(key: bookId, value: location) in locations.entries) {
      rangesByBook[bookId] = location.keyTokens.isEmpty
          ? const []
          : await _dibburLocationRanges(bookId, location);
    }
    bool numeric(String token) =>
        isHebrewNumeral(token) || int.tryParse(token) != null;
    final hasKnownLocation =
        rangesByBook.values.any((ranges) => ranges.isNotEmpty) ||
        locations.values.any((location) => location.keyTokens.every(numeric));
    bool withinLocation(DibburCandidate dibbur) {
      final location = locations[dibbur.bookId];
      if (location == null || location.keyTokens.isEmpty) return true;
      final ranges = rangesByBook[dibbur.bookId]!;
      if (ranges.isNotEmpty) {
        return ranges.any(
          (range) =>
              dibbur.lineIndex >= range.$1 && dibbur.lineIndex < range.$2,
        );
      }
      // כשאף ספר לא פתר את הציון, שם לא מוכר אינו עילה למחיקת כל הדיבורים.
      if (!hasKnownLocation) {
        return true;
      }
      final heRef = dibbur.heRef;
      return heRef != null &&
          heRefWithinLocation(heRef, location.bookTitle, location.keyTokens);
    }

    final where =
        locations.values.every((location) => location.keyTokens.isEmpty)
        ? null
        : withinLocation;
    final dao = _database.lineDhDao;
    final byPrefix = await dao.dibburimForBooks(
      bookIds,
      prefix,
      limit: limit,
      where: where,
    );
    if (byPrefix.isNotEmpty || containsBookIds.isEmpty) return byPrefix;
    return dao.dibburimForBooks(
      containsBookIds,
      prefix,
      contains: true,
      limit: limit,
      where: where,
    );
  }

  /// גרסת ספר יחיד של [resolveRefKeyInBooks].
  Future<LineRefCandidate?> resolveRefKeyInBook(
    int bookId,
    String refKey,
  ) async => (await resolveRefKeyInBooks([bookId], refKey))[bookId];

  Future<int> insertLine(Line line) async {
    _logger.fine('Repository inserting line with bookId: ${line.bookId}');

    final lineId = await _database.lineDao.insertLine(line);
    if (lineId == 0) {
      final existingLine = await getLineByIndex(line.bookId, line.lineIndex);
      if (existingLine != null) {
        return existingLine.id;
      }

      throw Exception(
        'Failed to insert line for book ${line.bookId} at index ${line.lineIndex} - insertion returned ID 0. Context: content=\'${line.content.substring(0, line.content.length < 50 ? line.content.length : 50)}${line.content.length > 50 ? "..." : ""}\'',
      );
    }

    return lineId;
  }

  /// Inserts multiple lines in a single batch operation for better performance
  Future<void> insertLinesBatch(List<Line> lines) async {
    if (lines.isEmpty) return;

    final db = await _database.database;
    withTransaction(db, () {
      final encoder = lineContentWriter?.encoderFor(
        db,
        bookId: lines.first.bookId,
      );
      // הכנה חד-פעמית של ה-statement — sqlite3 מכין מחדש בכל db.execute,
      // ובאצווה של 80 אלף שורות זה הצוואר.
      final stmt = db.prepare(
        'INSERT INTO line (bookId, lineIndex, content, heRef, tocEntryId) VALUES (?, ?, ?, ?, ?)',
      );
      try {
        for (final line in lines) {
          stmt.execute([
            line.bookId,
            line.lineIndex,
            encoder?.encode(line.content) ?? line.content,
            line.heRef,
            null,
          ]);
        }
      } finally {
        stmt.close();
      }
    });
  }

  // --- Table of Contents ---
  Future<List<TocEntry>> getBookTocs(int bookId) async {
    return _database.tocDao.selectByBookId(bookId);
  }

  Future<List<TocEntry>> getBookToc(int bookId) async {
    return await _database.tocDao.selectByBookId(bookId);
  }

  // --- Persistent external PDF outline cache ---

  Future<PdfOutlineCacheEntry?> getPdfOutlineCacheEntry(String filePath) async {
    return _database.pdfOutlineCacheDao.selectByFilePath(filePath);
  }

  Future<void> upsertPdfOutlineCacheEntry(PdfOutlineCacheEntry entry) async {
    await _database.pdfOutlineCacheDao.upsert(entry);
  }

  Future<void> touchPdfOutlineCacheEntry(
    String filePath,
    int accessedAt,
  ) async {
    await _database.pdfOutlineCacheDao.updateAccessedAt(filePath, accessedAt);
  }

  Future<void> deletePdfOutlineCacheEntry(String filePath) async {
    await _database.pdfOutlineCacheDao.deleteByFilePath(filePath);
  }

  Future<void> prunePdfOutlineCacheAccessedBefore(int cutoffMillis) async {
    await _database.pdfOutlineCacheDao.deleteAccessedBefore(cutoffMillis);
  }

  // --- Persistent PDF page-map anchor cache ---

  Future<PdfAnchorCacheEntry?> getPdfAnchorCacheEntry(String filePath) async {
    return _database.pdfAnchorCacheDao.selectByFilePath(filePath);
  }

  Future<void> upsertPdfAnchorCacheEntry(PdfAnchorCacheEntry entry) async {
    await _database.pdfAnchorCacheDao.upsert(entry);
  }

  Future<void> touchPdfAnchorCacheEntry(String filePath, int accessedAt) async {
    await _database.pdfAnchorCacheDao.updateAccessedAt(filePath, accessedAt);
  }

  Future<void> deletePdfAnchorCacheEntry(String filePath) async {
    await _database.pdfAnchorCacheDao.deleteByFilePath(filePath);
  }

  Future<void> prunePdfAnchorCacheAccessedBefore(int cutoffMillis) async {
    await _database.pdfAnchorCacheDao.deleteAccessedBefore(cutoffMillis);
  }

  // --- Persistent external DOCX text cache ---

  Future<DocxTextCacheEntry?> getDocxTextCacheEntry(String filePath) async {
    return _database.docxTextCacheDao.selectByFilePath(filePath);
  }

  Future<void> upsertDocxTextCacheEntry(DocxTextCacheEntry entry) async {
    await _database.docxTextCacheDao.upsert(entry);
  }

  Future<void> touchDocxTextCacheEntry(String filePath, int accessedAt) async {
    await _database.docxTextCacheDao.updateAccessedAt(filePath, accessedAt);
  }

  Future<void> pruneDocxTextCacheAccessedBefore(int cutoffMillis) async {
    await _database.docxTextCacheDao.deleteAccessedBefore(cutoffMillis);
  }

  Future<void> prunePdfOutlineCacheExceptFilePaths(
    Set<String> keepFilePaths,
  ) async {
    await _database.pdfOutlineCacheDao.deleteAllExceptFilePaths(keepFilePaths);
  }

  // --- TocText methods ---

  // Get or create a tocText entry and return its ID
  Future<int> _getOrCreateTocText(String text) async {
    // Truncate text for logging if it's too long
    final truncatedText = text.length > 50
        ? '${text.substring(0, 50)}...'
        : text;

    try {
      // Check if the text already exists
      final existingId = await _database.tocTextDao.selectIdByText(text);
      if (existingId > 0) {
        return existingId;
      }

      // Insert the text
      final tocText = TocText(id: 0, text: text);
      await _database.tocTextDao.insert(tocText);

      // Get the ID of the inserted text
      final insertedId = await _database.tocTextDao.selectIdByText(text);
      if (insertedId > 0) {
        return insertedId;
      }

      // If we can't find the text by exact match, this is unexpected
      final totalTocTexts = await _database.tocTextDao.countAll();
      _logger.warning(
        'Failed to insert tocText and couldn\'t find it after insertion. Text: \'$truncatedText\', Length: ${text.length}, Total TocTexts: $totalTocTexts',
      );

      throw Exception(
        'Failed to insert tocText \'$truncatedText\' - couldn\'t find text afterward. Context: textLength=${text.length}, totalTocTexts=$totalTocTexts',
      );
    } catch (e) {
      _logger.warning(
        'Exception in getOrCreateTocText for text: \'$truncatedText\', Length: ${text.length}}. Error: ${e.toString()}',
      );
      rethrow;
    }
  }

  Future<int> insertTocEntry(TocEntry entry) async {
    _invalidateTocCache(bookId: entry.bookId);
    final textId = entry.textId ?? await _getOrCreateTocText(entry.text);

    final entryWithTextId = TocEntry(
      id: 0,
      bookId: entry.bookId,
      parentId: entry.parentId,
      textId: textId,
      text: entry.text,
      level: entry.level,
      lineId: entry.lineId,
      lineIndex: entry.lineIndex,
      isLastChild: entry.isLastChild,
      hasChildren: entry.hasChildren,
    );

    return _database.tocDao.insertTocEntry(entryWithTextId);
  }

  /// Bulk update TOC entries hasChildren flag
  Future<void> bulkUpdateTocEntryHasChildren(
    List<int> tocEntryIds,
    bool hasChildren,
  ) async {
    if (tocEntryIds.isEmpty) return;
    _invalidateTocCache();
    final db = await _database.database;
    final placeholders = List.filled(tocEntryIds.length, '?').join(',');
    db.execute(
      'UPDATE tocEntry SET hasChildren = ? WHERE id IN ($placeholders)',
      [hasChildren ? 1 : 0, ...tocEntryIds],
    );
  }

  /// Bulk update TOC entries isLastChild flag
  Future<void> bulkUpdateTocEntryIsLastChild(
    List<int> tocEntryIds,
    bool isLastChild,
  ) async {
    if (tocEntryIds.isEmpty) return;
    _invalidateTocCache();
    final db = await _database.database;
    final placeholders = List.filled(tocEntryIds.length, '?').join(',');
    db.execute(
      'UPDATE tocEntry SET isLastChild = ? WHERE id IN ($placeholders)',
      [isLastChild ? 1 : 0, ...tocEntryIds],
    );
  }

  // --- Connection Types ---

  // Cache for connection types
  final Map<String, int> _connectionTypeCache = {};

  /// Pre-loads all connection types into memory.
  /// Should be called before processing links.
  Future<void> initializeConnectionTypes() async {
    if (_connectionTypeCache.isNotEmpty) return;

    // טוענים את *כל* הסוגים שקיימים ב-DB לפי שם→id. ב-seforim.db v3 יש 14
    // סוגים, וה-id שלהם נקבע ע"י היוצר ואינו זהה למבנה הישן — לכן חובה לטעון
    // לפי שם ולא להניח מספרים קבועים.
    final db = await _database.database;
    // VIEW מתחזה במסד מצורף אינו טבלה מוכרת ואינו נקרא.
    if ((await _capabilities).has('connection_type')) {
      for (final row
          in db.select('SELECT id, name FROM connection_type').toMapList()) {
        _connectionTypeCache[row['name'] as String] = row['id'] as int;
      }
    }

    // DB כתיב (user_books/generator) שעדיין חסר סוגים בסיסיים — יוצרים אותם
    // כדי שכתיבת links תמצא connectionTypeId. ב-read-only מדלגים.
    if (!_database.isReadOnly) {
      for (final type in const [
        'OTHER',
        'COMMENTARY',
        'SOURCE',
        'TARGUM',
        'REFERENCE',
      ]) {
        if (!_connectionTypeCache.containsKey(type)) {
          _connectionTypeCache[type] = await _fetchOrCreateConnectionType(type);
        }
      }
    }
    _logger.info('Initialized connection types cache: $_connectionTypeCache');
  }

  /// Internal method to fetch or create connection type without cache check
  Future<int> _fetchOrCreateConnectionType(String name) async {
    final db = await _database.database;
    final existingResult = db.select(
      'SELECT id FROM connection_type WHERE name = ?',
      [name],
    ).toMapList();
    if (existingResult.isNotEmpty) {
      return existingResult.first['id'] as int;
    }

    if (_database.isReadOnly) {
      throw StateError(
        'Connection type "$name" is missing in a read-only database',
      );
    }

    db.execute('INSERT INTO connection_type (name) VALUES (?)', [name]);
    final typeId = db.lastInsertRowId;

    if (typeId == 0) {
      final insertedResult = db.select(
        'SELECT id FROM connection_type WHERE name = ?',
        [name],
      ).toMapList();
      if (insertedResult.isNotEmpty) {
        return insertedResult.first['id'] as int;
      }
      throw Exception('Failed to insert connection type $name');
    }
    return typeId;
  }

  /// Gets a connection type by name, or creates it if it doesn't exist.
  /// Uses in-memory cache for performance.
  ///
  /// @param name The name of the connection type
  /// @return The ID of the connection type
  Future<int> getOrCreateConnectionType(String name) async {
    // Check cache first
    if (_connectionTypeCache.containsKey(name)) {
      return _connectionTypeCache[name]!;
    }

    // If not in cache, fetch/create and cache it
    final id = await _fetchOrCreateConnectionType(name);
    _connectionTypeCache[name] = id;
    return id;
  }

  // --- Links ---

  Future<List<CommentatorInfo>> getAvailableCommentators(int bookId) async {
    final capabilities = await _capabilities;
    if (!capabilities.hasLinks) return const [];
    final hasAuthors = capabilities.hasAuthors;
    final db = await _database.database;
    final result = db
        .select(
          '''
      SELECT b.id as targetBookId, b.title as targetBookTitle,
        ${hasAuthors ? 'a.name' : 'NULL'} as author, COUNT(l.id) as linkCount
      FROM link l
      JOIN book b ON l.targetBookId = b.id
      ${hasAuthors ? 'LEFT JOIN book_author ba ON b.id = ba.bookId LEFT JOIN author a ON ba.authorId = a.id' : ''}
      WHERE l.sourceBookId = ?
      GROUP BY b.id, b.title${hasAuthors ? ', a.name' : ''}
      ORDER BY b.title
    ''',
          [bookId],
        )
        .toMapList();

    return result
        .map(
          (row) => CommentatorInfo(
            bookId: row['targetBookId'] as int,
            title: row['targetBookTitle'] as String,
            author: row['author'] as String?,
            linkCount: row['linkCount'] as int,
          ),
        )
        .toList();
  }

  /// מחזיר את מידע הדור של ספר לפי ה-ID שלו
  ///
  /// [bookId] - מזהה הספר
  /// מחזיר [BookGenerationInfo] עם שם הדור וסדר המיון, או null אם לא נמצא
  Future<BookGenerationInfo?> getBookGenerationInfo(int bookId) async {
    if (!(await _capabilities).hasGenerations) return null;
    final db = await _database.database;
    final result = db
        .select(
          '''
      SELECT g.id, g.name
      FROM book b
      LEFT JOIN book_generation bg ON bg.bookId = b.id
      LEFT JOIN generation g ON g.id = bg.generationId
      WHERE b.id = ?
      LIMIT 1
    ''',
          [bookId],
        )
        .toMapList();

    if (result.isEmpty || result.first['id'] == null) {
      return null;
    }

    return BookGenerationInfo(
      generationId: result.first['id'] as int,
      generationName: result.first['name'] as String,
    );
  }

  /// מחזיר את מידע הדור של ספר לפי שם הספר
  ///
  /// [bookTitle] - שם הספר
  /// מחזיר [BookGenerationInfo] עם שם הדור וסדר המיון, או null אם לא נמצא
  Future<BookGenerationInfo?> getBookGenerationInfoByTitle(
    String bookTitle,
  ) async {
    if (!(await _capabilities).hasGenerations) return null;
    final db = await _database.database;
    final result = db
        .select(
          '''
      SELECT g.id, g.name
      FROM book b
      LEFT JOIN book_generation bg ON bg.bookId = b.id
      LEFT JOIN generation g ON g.id = bg.generationId
      WHERE b.title = ?
      LIMIT 1
    ''',
          [bookTitle],
        )
        .toMapList();

    if (result.isEmpty || result.first['id'] == null) {
      return null;
    }

    return BookGenerationInfo(
      generationId: result.first['id'] as int,
      generationName: result.first['name'] as String,
    );
  }

  // --- Helpers ---

  /// Executes a raw SQL query.
  /// This is useful for operations that are not covered by the generated queries,
  /// such as enabling or disabling foreign key constraints.
  ///
  /// @param sql The SQL query to execute
  Future<void> executeRawQuery(String sql) async {
    final db = await _database.database;
    db.execute(sql);
  }

  /// Gets all books from the database.
  ///
  /// @return A list of all books
  Future<List<Book>> getAllBooks() async {
    _logger.fine('Getting all books with optimized query');

    // Use the optimized query that loads all relations in a single batch
    // External catalog books (fileType='link') are excluded since they are in a separate DB
    final booksWithRelations = await _database.bookDao
        .getAllBooksWithRelations();
    _logger.fine('Found ${booksWithRelations.length} books');

    // Convert to Book objects
    var all = booksWithRelations
        .map((bookData) => _database.bookDao.bookFromRow(bookData))
        .toList();
    return all;
  }

  /// כל הספרים בשאילתה רזה אחת — *ללא* טעינת יחסים (authors/topics/pub).
  /// לשימוש בסנכרון התיקיות האישיות ו-prune, שזקוקים רק לשדות הבסיס של הספר
  /// (id, title, categoryId, sourceId, filePath, fileType, fileSize,
  /// lastModified), ולכן חוסכים את מעברי היחסים היקרים של [getAllBooks].
  Future<List<Book>> getAllBooksLean() async {
    return _database.bookDao.getAllBooks();
  }

  /// Checks if a book with the given title, category and file type already exists in the database.
  /// Returns the book if found, null otherwise.
  Future<Book?> checkBookExistsInCategoryWithFileType(
    String title,
    int categoryId,
    String fileType,
  ) async {
    return await _database.bookDao.getBookByTitleCategoryAndFileType(
      title,
      categoryId,
      fileType,
    );
  }

  /// Deletes a book and all its related data (lines, TOC entries, links, etc.)
  /// This is useful when replacing an existing book.
  Future<void> deleteBookCompletely(int bookId) async {
    _invalidateTocCache(bookId: bookId);
    _logger.info('Deleting book completely: $bookId');

    final db = await _database.database;
    withTransaction(db, () {
      // Delete links where this book is source or target
      db.execute(
        'DELETE FROM link WHERE sourceBookId = ? OR targetBookId = ?',
        [bookId, bookId],
      );

      // Delete book_has_links
      db.execute('DELETE FROM book_has_links WHERE bookId = ?', [bookId]);

      // Delete line_toc mappings for lines of this book
      db.execute(
        'DELETE FROM line_toc WHERE lineId IN (SELECT id FROM line WHERE bookId = ?)',
        [bookId],
      );

      // Delete line_toc mappings for tocEntries of this book
      db.execute(
        'DELETE FROM line_toc WHERE tocEntryId IN (SELECT id FROM tocEntry WHERE bookId = ?)',
        [bookId],
      );

      // Delete TOC entries
      db.execute('DELETE FROM tocEntry WHERE bookId = ?', [bookId]);

      // Delete lines
      db.execute('DELETE FROM line WHERE bookId = ?', [bookId]);

      // Delete junction tables
      db.execute('DELETE FROM book_author WHERE bookId = ?', [bookId]);
      db.execute('DELETE FROM book_topic WHERE bookId = ?', [bookId]);
      db.execute('DELETE FROM book_pub_place WHERE bookId = ?', [bookId]);
      db.execute('DELETE FROM book_pub_date WHERE bookId = ?', [bookId]);

      // כותרות וגרסאות של ספר אישי (foreign_keys כבויים — אין CASCADE).
      db.execute(
        'DELETE FROM user_alt_toc_entry WHERE structureId IN (SELECT id FROM user_alt_toc_structure WHERE bookId = ?)',
        [bookId],
      );
      db.execute('DELETE FROM user_alt_toc_structure WHERE bookId = ?', [
        bookId,
      ]);
      db.execute(
        'DELETE FROM user_book_version WHERE versionBookId = ? OR primaryBookId = ?',
        [bookId, bookId],
      );

      // Finally delete the book itself
      db.execute('DELETE FROM book WHERE id = ?', [bookId]);
    });

    _logger.info('Book $bookId deleted completely');
  }

  /// Deletes tocText entries that are no longer referenced by any tocEntry or alt_toc_entry.
  /// Should be called after bulk deletions of books/categories.
  Future<void> deleteOrphanedTocTexts() async {
    final db = await _database.database;
    db.execute(
      'DELETE FROM tocText WHERE id NOT IN (SELECT DISTINCT textId FROM tocEntry) AND id NOT IN (SELECT DISTINCT textId FROM alt_toc_entry)',
    );
    final count = db.updatedRows;
    _logger.info('Deleted $count orphaned tocText entries');
  }

  /// Updates tocEntry.lineId for all entries in a book by matching lineIndex.
  /// Should be called after lines and tocEntries are inserted for a book (insertContent=true).
  Future<void> updateTocEntryLineIdsByLineIndex(int bookId) async {
    _invalidateTocCache(bookId: bookId);
    final db = await _database.database;
    db.execute(
      '''
      UPDATE tocEntry SET lineId = (
        SELECT l.id FROM line l
        WHERE l.bookId = tocEntry.bookId AND l.lineIndex = tocEntry.lineIndex
      ) WHERE bookId = ? AND lineIndex IS NOT NULL
    ''',
      [bookId],
    );
    final count = db.updatedRows;
    _logger.info('Updated lineId for $count tocEntry rows in book $bookId');
  }

  /// Deletes orphaned line_toc rows (where lineId or tocEntryId no longer exist in their tables).
  /// Should be called after bulk deletions of books/categories.
  Future<void> deleteOrphanedLineToc() async {
    final db = await _database.database;
    db.execute('''
      DELETE FROM line_toc
      WHERE lineId NOT IN (SELECT id FROM line)
         OR tocEntryId NOT IN (SELECT id FROM tocEntry)
    ''');
    final count = db.updatedRows;
    _logger.info('Deleted $count orphaned line_toc entries');
  }

  /// Deletes a category from the database.
  /// Note: Make sure to delete all books and subcategories first!
  Future<void> deleteCategory(int categoryId) async {
    _logger.info('Deleting category: $categoryId');

    // Delete from category_closure table first to maintain hierarchy integrity
    final db = await _database.database;
    db.execute(
      'DELETE FROM category_closure WHERE ancestorId = ? OR descendantId = ?',
      [categoryId, categoryId],
    );

    // Delete the category itself
    await _database.categoryDao.deleteCategory(categoryId);

    _logger.info('Category $categoryId deleted');
  }
}

// Data classes for enriched results

/// Information about a commentator (author who comments on other books).
///
/// @property bookId The ID of the commentator's book
/// @property title The title of the commentator's book
/// @property author The name of the commentator
/// @property linkCount The number of links (comments) by this commentator
class CommentatorInfo {
  final int bookId;
  final String title;
  final String? author;
  final int linkCount;

  const CommentatorInfo({
    required this.bookId,
    required this.title,
    this.author,
    required this.linkCount,
  });
}

/// מידע על הדור של ספר
///
/// @property generationId מזהה הדור
/// @property generationName שם הדור (תורה שבכתב, חז"ל, ראשונים, אחרונים, מחברי זמננו)
class BookGenerationInfo {
  final int generationId;
  final String generationName;

  const BookGenerationInfo({
    required this.generationId,
    required this.generationName,
  });

  @override
  String toString() =>
      'BookGenerationInfo(id: $generationId, name: $generationName)';
}

/// Extension methods for file sync operations
extension FileSyncRepository on SeforimRepository {
  /// Deletes all lines for a specific book.
  /// Used when updating book content.
  Future<void> deleteBookLines(int bookId) async {
    final db = await database.database;
    db.execute('DELETE FROM line_ref WHERE bookId = ?', [bookId]);
    db.execute('DELETE FROM line WHERE bookId = ?', [bookId]);
  }

  /// Deletes all TOC entries for a specific book.
  /// Used when updating book content.
  Future<void> deleteBookTocEntries(int bookId) async {
    _invalidateTocCache(bookId: bookId);
    final db = await database.database;
    db.execute('DELETE FROM tocEntry WHERE bookId = ?', [bookId]);
  }

  /// Clears book content (lines and TOC entries) for updating.
  /// Preserves book metadata.
  Future<void> clearBookContent(int bookId) async {
    // Clean mapping rows explicitly to avoid orphans when foreign_keys PRAGMA is off.
    final db = await database.database;
    db.execute(
      'DELETE FROM line_toc WHERE lineId IN (SELECT id FROM line WHERE bookId = ?)',
      [bookId],
    );
    db.execute(
      'DELETE FROM line_toc WHERE tocEntryId IN (SELECT id FROM tocEntry WHERE bookId = ?)',
      [bookId],
    );

    await deleteBookLines(bookId);
    await deleteBookTocEntries(bookId);
    await updateBookTotalLines(bookId, 0);
  }
}

/// Extension methods for book acronyms
extension BookAcronymRepository on SeforimRepository {
  /// Gets TOC entries for a book that match a reference query.
  /// Returns entries with their full path (e.g., "פרק א" -> "בראשית פרק א")
  ///
  /// [bookId] - The book ID
  /// [bookTitle] - The book title (for building full reference)
  /// [queryTokens] - Optional tokens to filter TOC entries
  ///
  /// בנייה ראשונית של ערכי ה-TOC (SQL + הרכבת reference + נורמליזציה)
  /// נשמרת במטמון פר-ספר. שיחות חוזרות (אופייניות בעת הקלדה הדרגתית של
  /// המשתמש) מסננות in-memory בלבד.
  ///
  /// [responsaUnitAlias] — שם הספר נקרא במלואו לפני "שאלה"/"תשובה", ובספר
  /// [_TocBookCache.unitAsSiman] היא מחפשת גם "סימן" (#8486). השורות שנמצאו
  /// כך מסומנות `unitAlias`.
  Future<List<Map<String, dynamic>>> getTocEntriesForReference(
    int bookId,
    String bookTitle, {
    List<String>? queryTokens,
    bool responsaUnitAlias = false,
  }) async {
    final cache = await _buildTocCacheForBook(bookId, bookTitle);

    if (cache.all.isEmpty || queryTokens == null || queryTokens.isEmpty) {
      return cache.all.map((e) => e.toMap()).toList();
    }

    final exact = await _getTocEntriesForQuery(
      bookId,
      bookTitle,
      cache,
      queryTokens,
    );
    if (exact.any((entry) => entry['partialMatch'] != true)) return exact;

    // מספר מעל אלף בכתיב שבכותרות הספר ("אלף כה" ← "תתרכה", #8378).
    late final hasLetterThousands =
        cache.all.any((e) => findRefHeadingHasLetterThousands(e.ownTokens)) &&
        !cache.all.any(
          (e) => findRefHeadingHasLetterThousands(e.ownTokens, word: true),
        );
    Iterable<List<String>> spellings(List<String> baseTokens) sync* {
      // כתיב מלא/חסר רק כשהכתיב שבשאילתה לא השלים את ההפניה (#4895).
      final spelled = _tocSpellingVariants(cache, baseTokens);
      if (spelled != null) yield spelled;
      for (final (:tokens, :number, :needsLetterThousands)
          in findRefThousandsSpellings(baseTokens)) {
        if ((!needsLetterThousands || hasLetterThousands) &&
            cache.all.any(
              (e) => findRefHeadingHasNumber(e.ownTokens, number),
            )) {
          yield tokens;
        }
      }
    }

    for (final tokens in spellings(queryTokens)) {
      final variant = await _getTocEntriesForQuery(
        bookId,
        bookTitle,
        cache,
        tokens,
      );
      if (variant.any((entry) => entry['partialMatch'] != true)) return variant;
    }

    final unitAlias = responsaUnitAlias && cache.unitAsSiman
        ? responsaUnitAsSiman(queryTokens)
        : null;
    if (unitAlias != null) {
      for (final tokens in [unitAlias].followedBy(spellings(unitAlias))) {
        final variant = await _getTocEntriesForQuery(
          bookId,
          bookTitle,
          cache,
          tokens,
        );
        final responsa = [
          for (final entry in variant)
            if (!cache.responsaAppendices.contains(entry['reference']))
              {...entry, 'unitAlias': true},
        ];
        if (responsa.any((entry) => entry['partialMatch'] != true)) {
          return responsa;
        }
      }
    }
    return exact;
  }

  /// היעד היחיד ב-[bookId] שכל [locationTokens] בכותרות שבנתיב שלו (#7955),
  /// או null. ההוכחה לפי המבנה: ערך שבתוך יעד (צאצא לפי `parentId`) הוא אותו
  /// יעד; יעד שני בתוכן העניינים, או ערך AltToc מתאים (גם לפי מספר הפרק
  /// שלו) שמצביע על שורה אחרת, הוא יעד מתחרה, והבדיקה נעצרת בו. ה-AltToc
  /// נבנה רק אחרי שנמצא יעד יחיד בתוכן העניינים.
  /// [amudTokens] — הטוקן האחרון הוא סימן עמוד ("ה:"). בספר שיש בו כותרות
  /// דף או עמוד, הדף והעמוד נבדקים לפי הסדר ב-[matchDafCitation]; בספר
  /// אחר הסימן נשמט.
  /// מוחזר ערך ה-TOC, ו-`locationTokens` הן המילים שהוכחו.
  Future<Map<String, dynamic>?> getSoleTocLocation(
    int bookId,
    String bookTitle,
    List<String> locationTokens, {
    int amudTokens = 0,
  }) async {
    if (locationTokens.isEmpty) return null;
    final cache = await _buildTocCacheForBook(bookId, bookTitle);
    if (cache.all.isEmpty) return null;
    var words = locationTokens;
    DafCitation? cite;
    final amudInToc = amudTokens > 0 && _hasAmudHeadings(cache);
    if (amudTokens > 0) {
      if (locationTokens.length <= amudTokens) return null;
      final dafAt = locationTokens.length - amudTokens - 1;
      if (amudInToc) {
        cite = parseDafCitation(locationTokens.sublist(dafAt));
        if (cite == null) return null;
        words = locationTokens.sublist(0, dafAt);
      } else {
        words = locationTokens.sublist(0, dafAt + 1);
      }
    }
    final target = _soleTocTarget(cache, words, cite);
    if (target == null) return null;
    final altToc = await _buildAltTocCacheForBook(bookId, bookTitle);
    // סימן העמוד נשמט, אבל ב-AltToc יש כותרות עמוד: אין הוכחה.
    if (amudTokens > 0 && !amudInToc && _hasAmudAltHeadings(altToc)) {
      return null;
    }
    if (_altTocCompetes(altToc, target, words, cite)) return null;
    return {
      ...target.toMap(),
      'locationTokens': cite == null ? words : locationTokens,
    };
  }

  static final _amudMarkPattern = RegExp(
    r'[א-ת]["״׳'
    "'"
    r']?[.:](?=\s|$)',
  );

  static bool _isAmudHeading(List<String> tokens, String text) =>
      tokens.contains('דף') ||
      tokens.contains('עמוד') ||
      _amudMarkPattern.hasMatch(text);

  /// כותרת של דף או עמוד בתוכן העניינים: בספר כזה סימן העמוד הוא חלק
  /// מהיעד.
  static bool _hasAmudHeadings(_TocBookCache cache) =>
      cache.hasBareDafHeadings ||
      cache.all.any((e) => _isAmudHeading(e.ownTokens, e.reference));

  static bool _hasAmudAltHeadings(List<AltTocIndexEntry> altToc) =>
      altToc.any((e) => _isAmudHeading(e.ownTokens, e.text));

  /// מילות כותרת אחת לבדיקת היעד: גם כתיב סודר ("פרק עשירי") ומספר הפרק
  /// שנשמר לצד הכותרת ב-AltToc. צד העמוד ("דף ד:", "דף ד עמוד ב", ובספר
  /// דפים גם "ד:") אינו מספר: "ב" אינו "דף ד:". נשמרות לכל רשימת מילים
  /// (משותפת לכל ערך עם אותו טקסט באותו ספר) או לכל ערך AltToc.
  static final _locationWordsOf = Expando<List<String>>();

  static List<String> _locationWords(
    Object key,
    List<String> heading, {
    int? chapter,
    bool implicitDaf = false,
  }) => _locationWordsOf[key] ??= () {
    final sideAt = heading.firstOrNull == 'דף' && heading.length > 2
        ? (heading[2] == 'עמוד' ? 3 : 2)
        : implicitDaf && heading.length == 2 && heading.first.length <= 3
        ? 1
        : -1;
    final ownTokens =
        sideAt > 0 &&
            sideAt < heading.length &&
            const {'א', 'ב', 'עא', 'עב'}.contains(heading[sideAt])
        ? [
            ...heading.take(sideAt == 3 ? 2 : sideAt),
            ...heading.skip(sideAt + 1),
          ]
        : heading;
    final numerals = findRefOrdinalsAsNumerals(ownTokens);
    return [
      ...ownTokens,
      if (!identical(numerals, ownTokens))
        for (final (i, word) in numerals.indexed)
          if (word != ownTokens[i]) word,
      if (chapter != null && chapter > 0) toHebrewNumeral(chapter),
    ];
  }();

  /// [left] בלי המילים שבכותרת אחת; כל מילת כותרת נספרת פעם אחת.
  /// [alternatives] — החלופות של כל מילה ([hebrewTokenAlternatives]).
  static List<String> _consumeLocation(
    List<String> left,
    List<String> words,
    Map<String, List<String>> alternatives,
  ) {
    List<String>? pool;
    List<String>? out;
    for (final (i, token) in left.indexed) {
      final available = pool ?? words;
      final word = alternatives[token]!.where(available.contains).firstOrNull;
      if (word == null) {
        out?.add(token);
        continue;
      }
      if (pool == null) {
        pool = words.toList();
        out = left.sublist(0, i);
      }
      pool.remove(word);
    }
    return out ?? left;
  }

  /// היעד היחיד בתוכן העניינים, או null כשאין יעד או כשיש יותר מאחד.
  /// [cite] — ציון דף ועמוד, שמתאים רק לכותרת הדף עצמה.
  _CachedTocEntry? _soleTocTarget(
    _TocBookCache cache,
    List<String> tokens,
    DafCitation? cite,
  ) {
    final alternatives = {
      for (final token in tokens) token: hebrewTokenAlternatives(token),
    };
    _CachedTocEntry? target;
    // מעבר על העץ: יעד הוא הערך הראשון בנתיב שמכסה את כל המילים, וצאצאיו
    // הם אותו יעד ולכן לא נבדקים.
    bool walk(List<_CachedTocEntry> entries, List<String> left) {
      for (final entry in entries) {
        final rest = _consumeLocation(
          left,
          _locationWords(
            entry.ownTokens,
            entry.ownTokens,
            implicitDaf: cache.hasBareDafHeadings,
          ),
          alternatives,
        );
        if (rest.isEmpty &&
            (cite == null ||
                matchDafCitation(
                      entry.ownTokens,
                      cite,
                      implicitDaf: cache.hasBareDafHeadings,
                    ) ==
                    true)) {
          // ערך בלי שורה אינו יעד שאפשר לפתוח.
          if (target != null || entry.dbLineId == 0) return false;
          target = entry;
          continue;
        }
        final children = cache.childrenByParentId[entry.id];
        if (children != null && !walk(children, rest)) return false;
      }
      return true;
    }

    final roots = cache.titleHeadingChildren.isNotEmpty
        ? cache.titleHeadingChildren
        : cache.rootEntries;
    return walk(roots, tokens) ? target : null;
  }

  /// ערך AltToc שמכסה את [tokens] (ואת [cite]) ומצביע על שורה אחרת מ-
  /// [place]. כותרת בלי שורה אינה יעד, אבל הערכים שבתוכה נבדקים; ערך בתוך
  /// יעד שיש לו שורה הוא אותו יעד.
  static bool _altTocCompetes(
    List<AltTocIndexEntry> altToc,
    _CachedTocEntry place,
    List<String> tokens,
    DafCitation? cite,
  ) {
    if (altToc.isEmpty) return false;
    final alternatives = {
      for (final token in tokens) token: hebrewTokenAlternatives(token),
    };
    final leftOf = <AltTocIndexEntry, List<String>>{};
    List<String> leftAt(AltTocIndexEntry entry) =>
        leftOf[entry] ??= _consumeLocation(
          entry.parent == null ? tokens : leftAt(entry.parent!),
          _locationWords(entry, entry.ownTokens, chapter: entry.chapter),
          alternatives,
        );
    final citeOf = <AltTocIndexEntry, bool>{};
    bool citeAt(AltTocIndexEntry entry) => citeOf[entry] ??= () {
      final bareDaf = _bareDafHeadingPattern.hasMatch(entry.text.trim());
      final heading = bareDaf
          ? findRefHeadingTokens(entry.text)
          : entry.ownTokens;
      return matchDafCitation(heading, cite!, implicitDaf: bareDaf) == true ||
          (entry.parent != null && citeAt(entry.parent!));
    }();
    bool covers(AltTocIndexEntry entry) =>
        leftAt(entry).isEmpty && (cite == null || citeAt(entry));
    for (final entry in altToc) {
      if (entry.dbLineId == 0 ||
          entry.dbLineId == place.dbLineId ||
          !covers(entry)) {
        continue;
      }
      var inTarget = false;
      for (var p = entry.parent; p != null && !inTarget; p = p.parent) {
        inTarget = p.dbLineId != 0 && covers(p);
      }
      if (!inTarget) return true;
    }
    return false;
  }

  /// מילות הכותרות של כל ספר — נבנות פעם אחת לכל קאש TOC.
  static final _tocBookTokens = Expando<Set<String>>();

  /// [queryTokens] כשמילה שאינה בכותרות הספר מופיעה בהן בכתיב מלא/חסר אחד
  /// ([AltTocQueryWord]) או עם ה' הידיעה — אותה מילה בכתיב שבספר; null אם אין
  /// שינוי.
  static List<String>? _tocSpellingVariants(
    _TocBookCache cache,
    List<String> queryTokens,
  ) {
    final bookTokens = _tocBookTokens[cache] ??= {
      for (final e in cache.all) ...e.ownTokens,
    };
    List<String>? spelled;
    for (final (i, token) in queryTokens.indexed) {
      if (bookTokens.contains(token)) continue;
      final word = AltTocQueryWord(token, variants: true);
      var variants = bookTokens.where(word.matches).take(2).toList();
      // ה' הידיעה שלא הוקלדה ("וסתות" ← "הוסתות"), כמו בשם הספר — אבל לא
      // מילה משם הספר עצמו ("קובץ הערות ערות"), שאינה מוסיפה מיקום.
      final withArticle = 'ה$token';
      if (variants.isEmpty &&
          word.isWord &&
          bookTokens.contains(withArticle) &&
          !cache.titleHeadingTokens.contains(withArticle)) {
        variants = [withArticle];
      }
      if (variants.length != 1) continue;
      (spelled ??= [...queryTokens])[i] = variants.single;
    }
    return spelled;
  }

  Future<List<Map<String, dynamic>>> _getTocEntriesForQuery(
    int bookId,
    String bookTitle,
    _TocBookCache cache,
    List<String> queryTokens,
  ) async {
    final numeralTokens = findRefOrdinalsAsNumerals(queryTokens);
    final literal = await _getTocEntriesForTokens(
      bookId,
      bookTitle,
      cache,
      queryTokens,
    );
    if (identical(numeralTokens, queryTokens) ||
        literal.any((entry) => entry['partialMatch'] != true)) {
      return literal;
    }

    // כתיב מספרי הוא נסיגה רק אם הוא משלים את ההפניה שהוקלדה.
    final numeric = await _getTocEntriesForTokens(
      bookId,
      bookTitle,
      cache,
      numeralTokens,
    );
    return numeric.any((entry) => entry['partialMatch'] != true)
        ? numeric
        : literal;
  }

  Future<List<Map<String, dynamic>>> _getTocEntriesForTokens(
    int bookId,
    String bookTitle,
    _TocBookCache cache,
    List<String> queryTokens,
  ) async {
    // חיפוש היררכי: יורד רמה-אחר-רמה עם תמיכה בטרנספוזיציית אותיות.
    final startsWithLocationLetter =
        cache.titleHeadingChildren.isNotEmpty && queryTokens.first.length == 1;
    final (:matches, :complete) = startsWithLocationLetter
        ? (matches: const <_CachedTocEntry>[], complete: false)
        : _searchTocHierarchically(cache, queryTokens);
    if (matches.isNotEmpty) {
      // כותרת שם הספר תואמת מילה שחוזרת על השם ("חזוא טהרות טהרות").
      if (complete &&
          matches.length == 1 &&
          cache.titleHeadingChildren.isNotEmpty &&
          identical(
            cache.childrenByParentId[matches.single.id],
            cache.titleHeadingChildren,
          )) {
        final under = [
          for (final e in _searchUnderTitleHeading(cache, queryTokens))
            if (!e.ownTokens.every(cache.titleHeadingTokens.contains)) e,
        ];
        if (under.isNotEmpty) return [for (final e in under) e.toMap()];
      }
      return [
        for (final e in matches)
          if (complete) e.toMap() else {...e.toMap(), 'partialMatch': true},
      ];
    }

    // Fallback שטוח — רק כשההיררכי לא מצא דבר. מאפשר לציטוט להגיע לכותרת
    // עמוקה בלי שמות הביניים ("דף לו" תחת ספר→פרשה→דף ב"הזוהר המתורגם",
    // "סימן ה" תחת בית יוסף→אורח חיים).
    final index = _altTocIndex;
    final compactEntries = index?._entriesOfBook(bookId);
    final altCache = index == null
        ? await _buildAltTocCacheForBook(bookId, bookTitle)
        : const <AltTocIndexEntry>[];
    if (compactEntries?.isNotEmpty ?? altCache.isNotEmpty) {
      late final hasAltMatch = index != null
          ? _searchAltTocFlat(
              compactEntries!,
              queryTokens,
              ownTokensOf: index._ownTokensOf,
              pathTokensOf: index.refTokensOf,
              refMaskOf: (i) => index.refMasks[i],
            ).isNotEmpty
          : _searchAltTocFlat(
              altCache,
              queryTokens,
              ownTokensOf: (entry) => entry.ownTokens,
              pathTokensOf: (entry) => entry.pathTokens,
            ).isNotEmpty;

      final isDafCitation = _isDafCitationForAltTocFallback(queryTokens);
      if (queryTokens.length == 1 && hasAltMatch) return const [];
      if (isDafCitation &&
          (queryTokens.contains('דף') || queryTokens.contains('עמוד'))) {
        return const [];
      }
      if (!isDafCitation) {
        final strict = _searchTocFlat(
          cache,
          queryTokens,
          requireAllTokensInOwnHeading: true,
        );
        if (strict.isNotEmpty) return strict.map((e) => e.toMap()).toList();
      }

      // אות א/ב יכולה לציין גם סעיף קטן וגם עמוד. התאמה תחת סימן
      // מותרת רק כשהמבנה החלופי אינו מציע יעד קיים.
      final underTitle = _searchUnderTitleHeading(
        cache,
        queryTokens,
        simanimOnly: isDafCitation,
      );
      if (underTitle.isEmpty || hasAltMatch) return const [];
      return underTitle.map((e) => e.toMap()).toList();
    }

    final titleChildren = cache.titleHeadingChildren;
    late final flat = _searchTocFlat(cache, queryTokens);
    late final underTitle = _searchTocHierarchically(
      cache,
      queryTokens,
      roots: titleChildren,
    );
    // מתחת לשורש שהוא שם הספר, ציון מספרי נקרא לפי סדר הרמות.
    if (titleChildren.isNotEmpty && queryTokens.length > 1) {
      final numeralTokens = findRefOrdinalsAsNumerals(queryTokens);
      final explicit = queryTokens
          .take(queryTokens.length - 1)
          .indexed
          .any(
            (pair) =>
                isStructureWord(pair.$2) &&
                _isTocNumber(numeralTokens[pair.$1 + 1]),
          );
      if (explicit || queryTokens.every(_isTocNumber)) {
        final (:matches, :complete) = underTitle;
        // התאמה חלקית מחליפה פגיעה שטוחה בסעיף אחר באותו סימן.
        if (matches.isNotEmpty && (complete || (explicit && flat.isNotEmpty))) {
          return [
            for (final e in matches)
              if (complete) e.toMap() else {...e.toMap(), 'partialMatch': true},
          ];
        }
      }
    }
    final entries =
        flat.isEmpty && titleChildren.isNotEmpty && underTitle.complete
        ? underTitle.matches
        : flat;
    return entries.map((e) => e.toMap()).toList();
  }

  /// שם הספר כבר נצרך מהשאילתה, וכשכותרת שם הספר היא השורש ("חוות דעת צד י")
  /// מנסים שוב מילדיה. רק התאמה שלמה, כדי לא להחליף "לא נמצא" בניחוש.
  List<_CachedTocEntry> _searchUnderTitleHeading(
    _TocBookCache cache,
    List<String> tokens, {
    bool simanimOnly = false,
  }) {
    final children = cache.titleHeadingChildren;
    if (children.isEmpty) return const [];
    final roots = simanimOnly
        ? children.where((e) => e.ownTokens.firstOrNull == 'סימן').toList()
        : children;
    final result = _searchTocHierarchically(cache, tokens, roots: roots);
    return result.complete ? result.matches : const [];
  }

  /// [parseDafCitation] מקבל בכוונה כל רצף קצר של אותיות עבריות, כדי לתמוך
  /// בציוני דף מקוצרים. כאן צריך להבחין בו ממילות מבנה קצרות כמו "פרק א" —
  /// אחרת הן היו נחסמות מה-fallback של issue #1200.
  bool _isDafCitationForAltTocFallback(List<String> tokens) {
    if (parseDafCitation(tokens) == null) return false;
    if (tokens.contains('דף') || tokens.contains('עמוד')) return true;
    if (tokens.length != 2 || (tokens.last != 'א' && tokens.last != 'ב')) {
      return false;
    }

    const structureTokens = {
      'פרק',
      'חלק',
      'משנה',
      'הלכה',
      'סעיף',
      'סימן',
      'סק',
    };
    return !structureTokens.contains(tokens.first);
  }

  /// מחזיר את שורות המפרשים הגולמיות עבור תוצאת איתור מקורות, מוכנות לעיבוד
  /// ב-`FindRefRepository` (dedupe, מיון דורות). כל row כולל `targetBookTitle`,
  /// `targetBookId` ו-`targetLineIndex` (המיקום המקביל הראשון בספר המפרש).
  ///
  /// אסטרטגיית הטווח:
  ///   - תוצאת כותרת/דף ([sourceLineId] > 0): כל המפרשים מ-[startLineIndex]
  ///     ועד הכותרת הבאה ברמה <= [level] (לא כולל) — כלומר כל תוכן הקטע,
  ///     כולל תת-כותרות (רמה עמוקה יותר), ללא קישורי הקטע הבא.
  ///   - תוצאת ספר ([sourceLineId] == 0): אם לספר יש יותר מכותרת פנימית אחת
  ///     מוחזר ריק — על המשתמש לבחור כותרת ספציפית. אחרת מוחזרים כל מפרשי
  ///     הספר (טווח מלא), כל אחד במיקומו הראשון.
  ///
  /// [isAltToc] בוחר את מבנה הכותרות שלפיו נחשב הגבול (TOC רגיל מול AltToc).
  Future<List<Map<String, dynamic>>> getCommentatorsForReference({
    required int bookId,
    required String bookTitle,
    required int sourceLineId,
    required int startLineIndex,
    required int level,
    bool isAltToc = false,
    bool isSourceLine = false,
  }) async {
    // גבול עליון "אינסופי" לטווח — אף ספר לא מתקרב ל-2 מיליון שורות.
    const maxLineIndex = 0x7fffffff;
    final int startIdx;
    final int endIdx;

    if (isSourceLine) {
      // שורת מקור מדויקת (פסוק/הלכה): רק המפרשים עליה, ולא עד הכותרת הבאה.
      startIdx = startLineIndex;
      endIdx = startLineIndex + 1;
    } else if (sourceLineId > 0) {
      // קטע ספציפי: מהכותרת ועד הכותרת הבאה ברמה <= level.
      final entries = isAltToc
          ? await _buildAltTocCacheForBook(bookId, bookTitle)
          : (await _buildTocCacheForBook(bookId, bookTitle)).all;
      startIdx = startLineIndex;
      endIdx = _nextHeadingLineIndex(entries, startLineIndex, level);
    } else {
      // תוצאת ספר: אם יש כותרות פנימיות — אין קטע נבחר, מחזירים ריק.
      // אחרת — כל הספר (ספר ללא TOC פנימי, כל מפרשיו רלוונטיים).
      // כותרת אחת אינה מחלקת את הספר (לרוב הכותרת עצמה); שתיים ומעלה כן.
      // ספירה ולא `level >= 2` — שולחן ערוך מחלק ל-698 סימנים ברמה 1, וכל
      // הספר נסרק (130 אלף קישורים, ~2 שניות) בכל הקלדה.
      final cached = _tocCache[bookId];
      final int tocCount;
      if (cached != null) {
        tocCount = cached.all.length;
      } else if (!(await _capabilities).hasToc) {
        tocCount = 0;
      } else {
        final db = await _database.database;
        tocCount = db
            .select(
              '''
              SELECT 1 FROM tocEntry t
              JOIN tocText tt ON tt.id = t.textId
              WHERE t.bookId = ? AND t.level != 0
              LIMIT 2
              ''',
              [bookId],
            )
            .length;
      }
      if (tocCount > 1) return const [];
      startIdx = 0;
      endIdx = maxLineIndex;
    }

    return _database.linkDao.selectCommentatorsByLineRange(
      bookId,
      startIdx,
      endIdx,
    );
  }

  /// מחזיר את כל **המפרשים על הקטע** שבו יושבת שורת מקור שרירותית [lineIndex]
  /// בספר [bookId] — לפיצ'ר "מפרשים נוספים על הדף". הקטע נקבע לפי הכותרת
  /// העמוקה ביותר שמכילה את השורה (segment <= lineIndex) ועד הכותרת הבאה ברמתה.
  /// [excludeBookId] הוא ספר המפרש הפתוח (מוחרג). כשלספר אין TOC — כל הספר.
  Future<List<Map<String, dynamic>>> getSiblingCommentaryLinkRowsForLine({
    required int bookId,
    required String bookTitle,
    required int lineIndex,
    required int excludeBookId,
    bool isAltToc = false,
  }) async {
    final entries = isAltToc
        ? await _buildAltTocCacheForBook(bookId, bookTitle)
        : (await _buildTocCacheForBook(bookId, bookTitle)).all;

    // הכותרת המכילה: העמוקה ביותר מבין אלו שה-segment שלהן <= lineIndex.
    _TocSpan? containing;
    for (final e in entries) {
      if (e.segment > lineIndex) continue;
      if (containing == null ||
          e.segment > containing.segment ||
          (e.segment == containing.segment && e.level > containing.level)) {
        containing = e;
      }
    }

    final startIdx = containing?.segment ?? 0;
    final endIdx = containing == null
        ? 0x7fffffff
        : _nextHeadingLineIndex(entries, startIdx, containing.level);

    return _database.linkDao.selectCommentaryLinksByLineRange(
      bookId,
      startIdx,
      endIdx,
      excludeBookId,
      lineIndex,
    );
  }

  /// מחזיר את ה-`segment` (=lineIndex) של ערך ה-TOC הבא **ברמה <= [level]**
  /// אחרי [afterLineIndex], או 0x7fffffff אם אין כזה (=עד סוף הספר).
  /// הכותרת הבאה באותה רמה או רדודה יותר חוסמת את הקטע, בעוד תת-כותרות
  /// (רמה עמוקה יותר) נכללות בו.
  int _nextHeadingLineIndex(
    List<_TocSpan> entries,
    int afterLineIndex,
    int level,
  ) {
    var end = 0x7fffffff;
    for (final e in entries) {
      if (e.level >= 1 &&
          e.level <= level &&
          e.segment > afterLineIndex &&
          e.segment < end) {
        end = e.segment;
      }
    }
    return end;
  }

  Future<List<(int, int)>> _dibburLocationRanges(
    int bookId,
    DibburLocation location,
  ) async {
    final ranges = <(int, int)>[];
    void addRanges(
      List<Map<String, dynamic>> matches,
      List<_TocSpan> entries,
    ) {
      final boundaries = <int, List<int>>{
        for (final match in matches)
          if (match['partialMatch'] != true) match['level'] as int: [],
      };
      for (final entry in entries) {
        for (final MapEntry(key: level, value: starts) in boundaries.entries) {
          if (entry.level <= level &&
              (starts.isEmpty || starts.last != entry.segment)) {
            starts.add(entry.segment);
          }
        }
      }
      for (final match in matches) {
        if (match['partialMatch'] == true) continue;
        final start = match['segment'] as int;
        final starts = boundaries[match['level']]!;
        var low = 0;
        var high = starts.length;
        while (low < high) {
          final middle = (low + high) ~/ 2;
          if (starts[middle] <= start) {
            low = middle + 1;
          } else {
            high = middle;
          }
        }
        final end = low == starts.length ? 0x7fffffff : starts[low];
        ranges.add((start, end));
      }
    }

    addRanges(
      await getTocEntriesForReference(
        bookId,
        location.bookTitle,
        queryTokens: location.keyTokens,
      ),
      (await _buildTocCacheForBook(bookId, location.bookTitle)).all,
    );
    if (ranges.isNotEmpty) return ranges;
    final altMatches = await getAltTocEntriesForReference(
      bookId,
      location.bookTitle,
      queryTokens: location.keyTokens,
    );
    if (altMatches.isNotEmpty) {
      final matched = {
        for (final match in altMatches)
          (match['segment'], match['level'], match['reference']),
      };
      final db = await _database.database;
      final structures = {
        for (final row in db.select(
          'SELECT e.id, e.structureId FROM alt_toc_entry e '
          'JOIN alt_toc_structure s ON s.id = e.structureId WHERE s.bookId = ?',
          [bookId],
        ))
          row['id'] as int: row['structureId'] as int,
      };
      final entries = await _buildAltTocCacheForBook(
        bookId,
        location.bookTitle,
      );
      final entriesByStructure = <int, List<_TocSpan>>{};
      final matchesByStructure = <int, List<Map<String, dynamic>>>{};
      for (final entry in entries) {
        final structure = structures[entry.id]!;
        (entriesByStructure[structure] ??= []).add(entry);
        if (matched.contains((entry.segment, entry.level, entry.reference))) {
          (matchesByStructure[structure] ??= []).add(entry.toTocMap());
        }
      }
      for (final MapEntry(key: structure, value: matches)
          in matchesByStructure.entries) {
        addRanges(matches, entriesByStructure[structure]!);
      }
    }
    return ranges;
  }

  bool _hasLineBookIndex(sqlite3.Database db) =>
      DbCapabilities.forDatabase(_database.path, db).hasLineBookIndex;

  /// מיפוי `line.id → line.lineIndex` ל-[neededLineIds], מהאינדקס המכסה בלבד:
  /// ה-`+` מונע חיפוש לפי rowid, שקורא את עמודי טבלת `line` עצמה.
  Map<int, int> _lineIndexesForBook(
    sqlite3.Database db,
    int bookId,
    Iterable<int> neededLineIds,
  ) {
    if (!_hasLineBookIndex(db)) {
      return _lineIndexesByIds(db, neededLineIds);
    }
    final rows = db.select(
      'SELECT id, lineIndex FROM line WHERE bookId = ? '
      'AND +id IN (SELECT value FROM json_each(?))',
      [bookId, '[${neededLineIds.join(',')}]'],
    );
    return {
      for (final row in rows) row['id'] as int: row['lineIndex'] as int,
    };
  }

  /// מיפוי לפי rowid — מסלול הנסיגה כשאין אינדקס מכסה, ואין אז דרך
  /// זולה יותר מקריאת השורות עצמן.
  Map<int, int> _lineIndexesByIds(sqlite3.Database db, Iterable<int> lineIds) {
    final ids = lineIds.toSet().toList(growable: false);
    final result = <int, int>{};
    const chunkSize = 900; // מתחת ל-SQLITE_MAX_VARIABLE_NUMBER.
    for (var start = 0; start < ids.length; start += chunkSize) {
      final end = start + chunkSize < ids.length
          ? start + chunkSize
          : ids.length;
      final chunk = ids.sublist(start, end);
      final placeholders = List.filled(chunk.length, '?').join(',');
      final rows = db.select(
        'SELECT id, lineIndex FROM line WHERE id IN ($placeholders)',
        chunk,
      );
      for (final row in rows) {
        result[row['id'] as int] = row['lineIndex'] as int;
      }
    }
    return result;
  }

  /// בונה (פעם אחת לכל [bookId]) את רשימת ערכי ה-TOC המעובדים.
  /// כל ערך כולל את ה-reference המלא (כולל נתיב אבות שלם) ואת הטוקנים המנורמלים
  /// שלו מראש. מבנה היררכי (childrenByParentId) מאפשר חיפוש רמה-אחר-רמה.
  Future<_TocBookCache> _buildTocCacheForBook(
    int bookId,
    String bookTitle,
  ) async {
    final cached = _tocCache.remove(bookId);
    if (cached != null) return _tocCache[bookId] = cached;
    if (!(await _capabilities).hasToc) return _TocBookCache.empty;

    final db = await _database.database;
    // ספר חיצוני (קובץ בתיקייה אישית) שומר את המיקום ב-tocEntry.lineIndex.
    final tocLineIndex = (await _capabilities).hasTocEntryLineIndex
        ? 't.lineIndex'
        : 'NULL';

    final rawRows = db
        .select(
          '''
        SELECT t.id, tt.text, t.level, t.textId, t.lineId, t.parentId,
               $tocLineIndex
        FROM tocEntry t
        JOIN tocText tt ON t.textId = tt.id
        WHERE t.bookId = ?
      ''',
          [bookId],
        )
        .rows;

    if (rawRows.isEmpty) {
      _putTocCache(bookId, _TocBookCache.empty);
      return _TocBookCache.empty;
    }

    final lineIndexes = _lineIndexesForBook(db, bookId, [
      for (final r in rawRows)
        if (r[4] case final int lineId) lineId,
    ]);
    final tocEntries = [
      for (final r in rawRows)
        (
          id: r[0] as int,
          text: r[1] as String,
          level: r[2] as int,
          textId: r[3] as int,
          lineId: r[4] as int?,
          parentId: r[5] as int?,
          // כמו COALESCE(l.lineIndex, t.lineIndex, t.lineId) ב-TocQueries.sq.
          lineIndex: lineIndexes[r[4]] ?? r[6] as int? ?? r[4] as int?,
        ),
    ];
    // כמו `ORDER BY lineIndex, level` (NULL ראשון), ו-`id` שובר שוויון.
    tocEntries.sort((a, b) {
      final ai = a.lineIndex;
      final bi = b.lineIndex;
      if (ai != bi) {
        if (ai == null) return -1;
        if (bi == null) return 1;
        return ai.compareTo(bi);
      }
      final levelCompare = a.level.compareTo(b.level);
      if (levelCompare != 0) return levelCompare;
      return a.id.compareTo(b.id);
    });

    // מפות עזר לבניית נתיב אבות ומבנה היררכי.
    final entryTexts = <int, String>{};
    final entryLevels = <int, int>{};
    final entryParentIds = <int, int?>{};
    for (final e in tocEntries) {
      entryTexts[e.id] = e.text;
      entryLevels[e.id] = e.level;
      entryParentIds[e.id] = e.parentId;
    }

    // קיצור מותר רק לשם הספר; כותרת עם הקשר נוסף נשארת בכתובת. השם יכול
    // להיות מקוצר (#8423): "בית מאיר יורה דעה" ב"בית מאיר על שולחן ערוך יורה
    // דעה" — כל מילה בשם הספר, לפי הסדר, ומאותה מילה ראשונה ("חלק ראשון"
    // ב"ימי מוהרנת חלק ראשון" הוא כותרת תוכן).
    String titleKey(String text) =>
        normalizeForFindRefMatch(text)
            .replaceFirst(RegExp(r'^(?:(?:ספר|שות) )+'), '')
            .replaceAll('על מסכת ', 'על ')
            .split(' ')
            .map((word) => word == 'חידושי' ? 'חדושי' : word)
            .join(' ');
    final title = titleKey(bookTitle);
    final titleWords = title.split(' ');
    bool isTitleName(String heading) {
      final words = titleKey(heading).split(' ');
      if (words.first != titleWords.first) return false;
      var at = 0;
      for (final word in words) {
        at = titleWords.indexOf(word, at) + 1;
        if (at == 0) return false;
      }
      return true;
    }

    final roots = tocEntries
        .where((e) {
          final parentLevel = entryLevels[e.parentId];
          return e.level != 0 && (parentLevel == null || parentLevel == 0);
        })
        .toList(growable: false);
    final titleHeadingId =
        roots.length == 1 &&
            roots.single.level == 1 &&
            roots.single.parentId == null &&
            roots.single.lineIndex == 0 &&
            title.isNotEmpty &&
            isTitleName(roots.single.text)
        ? roots.single.id
        : null;

    final pathById = <int, String>{};
    String buildPath(int? id) {
      if (id == null || id == titleHeadingId) return bookTitle;
      final lvl = entryLevels[id];
      if (lvl == null || lvl == 0) return bookTitle;
      return pathById[id] ??=
          '${buildPath(entryParentIds[id])} ${entryTexts[id]!}';
    }

    final built = <_CachedTocEntry>[];
    final childrenByParentId = <int, List<_CachedTocEntry>>{};
    final rootEntries = <_CachedTocEntry>[];
    final tokensByTextId = <int, List<String>>{};

    for (final e in tocEntries) {
      final id = e.id;
      final level = e.level;
      if (level == 0) continue;

      final text = e.text;
      final lineIndex = e.lineIndex ?? 0;
      final dbLineId = e.lineId ?? 0;
      final parentId = e.parentId;

      final ancestorPath = buildPath(parentId);
      final fullRef = text.isEmpty ? ancestorPath : buildPath(id);

      // `tocText` ייחודי, וכותרת חוזרת ("פרק א") מופיעה באלפי ערכים באותו
      // ספר — 30 אלף ערכים חולקים כ-1,000 טקסטים. בלי המטמון אותה מחרוזת
      // מנורמלת מחדש בכל ערך.
      final ownTokens = id == titleHeadingId
          ? normalizeForFindRefMatch(text).split(' ')
          : tokensByTextId.putIfAbsent(
              e.textId,
              () => withBookHeadingUnitAlias(title, findRefHeadingTokens(text)),
            );

      final entry = _CachedTocEntry(
        id: id,
        reference: fullRef,
        segment: lineIndex,
        level: level,
        dbLineId: dbLineId,
        ownTokens: ownTokens,
      );

      built.add(entry);

      final parentLevel = parentId == null ? null : entryLevels[parentId];
      final isRoot =
          parentId == null || parentLevel == null || parentLevel == 0;
      if (isRoot) {
        rootEntries.add(entry);
      } else {
        childrenByParentId.putIfAbsent(parentId, () => []).add(entry);
      }
    }

    // מיון לפי segment — כך הסינון העוקב שומר על הסדר.
    built.sort((a, b) => a.segment.compareTo(b.segment));
    rootEntries.sort((a, b) => a.segment.compareTo(b.segment));
    for (final children in childrenByParentId.values) {
      children.sort((a, b) => a.segment.compareTo(b.segment));
    }

    bool hasBareDafMark(String mark) => entryTexts.values.any(
      (t) => _bareDafHeadingPattern.firstMatch(t.trim())?.group(1) == mark,
    );

    final unitAsSiman =
        !built.any(
          (e) => e.id != titleHeadingId && _isResponsaUnitHeading(e.ownTokens),
        ) &&
        db.select(_responsaBookSql, [bookId]).isNotEmpty;
    final responsaAppendices = <String>{};
    if (unitAsSiman) {
      // באותו ספר יש סימנים גם בנספחים (למשל מפתחות רב פעלים). מסמנים את
      // הענף כולו פעם אחת כדי ש"תשובה" לא תגיע אליו אף ש"סימן" יכול להגיע.
      void collectAppendices(_CachedTocEntry entry, bool inAppendix) {
        final excluded =
            inAppendix ||
            (entry.id != titleHeadingId &&
                _isResponsaAppendix(entry.ownTokens));
        if (excluded) responsaAppendices.add(entry.reference);
        for (final child
            in childrenByParentId[entry.id] ?? const <_CachedTocEntry>[]) {
          collectAppendices(child, excluded);
        }
      }

      for (final root in rootEntries) {
        collectAppendices(root, false);
      }
    }

    final cache = _TocBookCache(
      all: built,
      rootEntries: rootEntries,
      childrenByParentId: childrenByParentId,
      titleHeadingChildren: childrenByParentId[titleHeadingId] ?? const [],
      titleHeadingTokens: titleHeadingId == null
          ? const []
          : rootEntries.single.ownTokens,
      hasBareDafHeadings: hasBareDafMark('.') && hasBareDafMark(':'),
      titleTokenCount: findRefHeadingTokens(bookTitle, wholePath: true).length,
      // ספר שיש בו כותרת "שאלה"/"תשובה" משלו קורא לתשובה בשם זה, ו"סימן"
      // שבו הוא חיבור אחר (הגהות, מפתחות).
      unitAsSiman: unitAsSiman,
      responsaAppendices: responsaAppendices,
    );
    _putTocCache(bookId, cache);
    return cache;
  }

  bool _isTocNumber(String token) =>
      isHebrewNumeral(token) ||
      int.tryParse(token) != null ||
      hebrewTokenAlternatives(token).skip(1).any(isHebrewNumeral);

  static bool _isNumberedHeading(List<String> tokens) =>
      tokens.length >= 2 &&
      (isStructureWord(tokens.first) ||
          responsaUnitWords.contains(tokens.first) ||
          const {
            'פרק',
            'משנה',
            'חלק',
            'כרך',
            'דף',
            'עמוד',
            'מזמור',
            'רמז',
          }.contains(tokens.first)) &&
      readsAsHebrewNumber(tokens[1]);

  /// חיפוש היררכי ב-TOC: יורד רמה-אחר-רמה עבור כל טוקן.
  /// [complete] = false כשהירידה נעצרה לפני סוף השאילתה ("פרק א" ל"א ב").
  ({List<_CachedTocEntry> matches, bool complete}) _searchTocHierarchically(
    _TocBookCache cache,
    List<String> tokens, {
    List<_CachedTocEntry>? roots,
  }) {
    final rootEntries = roots ?? cache.rootEntries;
    // קיצור ציטוט-דף: כשהרמה העליונה מורכבת מערכי "דף" (מסכת גמרא רגילה)
    // והשאילתה היא ציטוט דף, התאמה מיקומית מכריעה — גם כשהתוצאה ריקה.
    // נפילה לחיפוש הרגיל הייתה מציפה: טוקן "ב" בודד נתפס ע"י סימון צד ע"ב
    // של כל דף (פירוש דליל שאין בו דף ב' החזיר את דפי ה:/ו:/ז:).
    final cite = parseDafCitation(tokens);
    if (cite != null) {
      final rootHasDaf = rootEntries.any(
        (e) => e.ownTokens.isNotEmpty && e.ownTokens.first == 'דף',
      );
      if (rootHasDaf) {
        return (
          matches: rootEntries
              .where((e) => matchDafCitation(e.ownTokens, cite) == true)
              .toList(),
          complete: true,
        );
      }
    }

    var searchScope = rootEntries;
    var currentMatches = <_CachedTocEntry>[];
    // המספר של "סעיף" חל על כותרת הסעיף עצמה. כשל נסוג למיקום שלפניה.
    List<_CachedTocEntry>? beforeStructureWord;
    final numeralTokens = findRefOrdinalsAsNumerals(tokens);

    for (var i = 0; i < tokens.length; i++) {
      final token = tokens[i];
      final alts = hebrewTokenAlternatives(token);

      List<_CachedTocEntry> found = const [];
      for (final alt in alts) {
        final hits = searchScope
            .where((e) => e.ownTokens.contains(alt))
            .toList();
        if (hits.isNotEmpty) {
          found = hits;
          break;
        }
      }

      // ראשי-תיבות של כותרת רב-מילים ("יו"ד" ← "יורה דעה") — רק אחרי שההתאמה
      // המילולית נכשלה, כדי שלא ייתפסו טוקני-מיקום לגיטימיים.
      if (found.isEmpty && token.length >= 3) {
        final isNumber = readsAsHebrewNumber(token);
        // "תקמח" לא מקצר "תשובה קמח", אבל "שנח" יכול לקצר "שבת נחמו".
        found = searchScope
            .where(
              (e) =>
                  (!isNumber || !_isNumberedHeading(e.ownTokens)) &&
                  hebrewAbbreviationMatchesWords(token, e.ownTokens),
            )
            .toList();
      }

      // "פ"ב" ← "פרק ב" כשאין "פרק פב" ("תהלים פ"ב" נשאר מזמור 82).
      if (found.isEmpty && token.length == 2 && token.startsWith('פ')) {
        found = searchScope
            .where(
              (e) =>
                  e.ownTokens.length >= 2 &&
                  e.ownTokens[0] == 'פרק' &&
                  e.ownTokens[1] == token[1],
            )
            .toList();
      }

      // "סימן מז" מול "שאלה מז", "כלל לה" מול "שער לה": רק בכותרת שבה גם
      // המספר שאחריו.
      if (found.isEmpty && isStructureWord(token) && i + 1 < tokens.length) {
        final next = hebrewTokenAlternatives(tokens[i + 1]);
        found = searchScope
            .where(
              (e) =>
                  matchesOtherStructureWord(token, e.ownTokens) &&
                  next.any(e.ownTokens.contains),
            )
            .toList();
      }

      if (found.isEmpty) {
        // מילה נוספת של הכותרת שכבר הותאמה ("חיים" אחרי "אורח") אינה מצמצמת,
        // אבל אסור שתפיל את שאר השאילתה ("סימן יב" שבא אחריה).
        if (currentMatches.isNotEmpty &&
            currentMatches.every(
              (e) => alts.any((a) => e.ownTokens.contains(a)),
            )) {
          continue;
        }
        return (
          matches: beforeStructureWord ?? currentMatches,
          complete: false,
        );
      }

      beforeStructureWord = isStructureWord(token) ? currentMatches : null;
      found = _withoutFloodingOrdinals(found, alts);
      // שומר רק את הרמה הרדודה ביותר בין ההתאמות.
      var minLevel = found.first.level;
      for (final e in found) {
        if (e.level < minLevel) minLevel = e.level;
      }
      currentMatches = found.where((e) => e.level == minLevel).toList();

      // מספר צמוד שייך לכותרת. כותרת כמו "סעיף" לבדה משאירה מקום למספר בילד.
      if (beforeStructureWord != null &&
          i + 1 < tokens.length &&
          _isTocNumber(numeralTokens[i + 1]) &&
          found.every((e) => e.ownTokens.length > 1)) {
        searchScope = found;
        continue;
      }

      // מכין את מרחב החיפוש לטוקן הבא:
      // אם יש ילדים ישירים — יורדים אליהם (+ כל צאצאיהם).
      // אם אין ילדים — נשארים ב-currentMatches לסינון נוסף באותה רמה.
      final directChildren = currentMatches
          .expand(
            (m) => cache.childrenByParentId[m.id] ?? const <_CachedTocEntry>[],
          )
          .toList();

      if (directChildren.isNotEmpty) {
        // כשיש מרובה התאמות (למשל כל הפרקים אחרי "פרק") — כולל את currentMatches
        // בסקופ הבא כדי שהטוקן הבא יוכל לחדד **באותה רמה** (למשל "כ" → "פרק כ").
        // כשיש התאמה יחידה — יורדים לילדים בלבד, כי הטוקן הבא נועד להעמיק.
        final includeCurrentLevel = currentMatches.length > 1;
        searchScope = [
          if (includeCurrentLevel) ...currentMatches,
          ...directChildren,
          ...directChildren.expand((c) => _getAllDescendants(cache, c)),
        ];
      } else {
        searchScope = currentMatches;
      }
    }

    return (matches: currentMatches, complete: true);
  }

  /// מספר שנגזר ממספר סודר ("פרק ראשון") אינו מציף התאמות למספר ככתבו; נשאר רק ברמה גבוהה מהן.
  static List<_CachedTocEntry> _withoutFloodingOrdinals(
    List<_CachedTocEntry> matches,
    List<String> alts,
  ) {
    final token = alts.first;
    if (token.length != 1) return matches;

    bool derivedOnly(_CachedTocEntry e) =>
        e.ownTokens.contains(token) &&
        !findRefHasLiteralToken(e.ownTokens, token);
    int? highestLiteralLevel;
    var hasDerived = false;
    for (final e in matches) {
      if (derivedOnly(e)) {
        hasDerived = true;
      } else {
        highestLiteralLevel = math.min(highestLiteralLevel ?? e.level, e.level);
      }
    }
    if (!hasDerived || highestLiteralLevel == null) return matches;
    return [
      for (final e in matches)
        if (e.level < highestLiteralLevel || !derivedOnly(e)) e,
    ];
  }

  /// מחזיר את כל הצאצאים (ילדים, נכדים, ...) של [entry].
  Iterable<_CachedTocEntry> _getAllDescendants(
    _TocBookCache cache,
    _CachedTocEntry entry,
  ) sync* {
    final children =
        cache.childrenByParentId[entry.id] ?? const <_CachedTocEntry>[];
    for (final child in children) {
      yield child;
      yield* _getAllDescendants(cache, child);
    }
  }

  /// חיפוש **שטוח** על ה-TOC הרגיל — מבנה זהה ל-[_searchAltTocFlat], אך מחשב
  /// את טוקני הנתיב מתוך ה-reference (ה-TOC הרגיל אינו שומר `pathTokens`).
  /// משמש כ-fallback בלבד (ראה [getTocEntriesForReference]). במצב הרגיל
  /// הטוקן האחרון חייב להופיע בעלה וכל הטוקנים בנתיב המלא; במצב
  /// [requireAllTokensInOwnHeading] כל הטוקנים חייבים להיות בעלה עצמו.
  List<_CachedTocEntry> _searchTocFlat(
    _TocBookCache cache,
    List<String> tokens, {
    bool requireAllTokensInOwnHeading = false,
    bool structureAliases = false,
  }) {
    if (tokens.isEmpty) return const [];

    // שם חלופי למילת מבנה ("סימן מז" מול "שאלה מז") — רק בכותרת העלה עצמה.
    bool isAlias(String token, _CachedTocEntry e) =>
        structureAliases && matchesOtherStructureWord(token, e.ownTokens);
    final cite = parseDafCitation(tokens);
    final implicitDaf = cache.hasBareDafHeadings && tokens.contains('דף');
    final lastAlts = hebrewTokenAlternatives(tokens.last);

    final allMatches = cache.all.where((e) {
      if (requireAllTokensInOwnHeading) {
        return tokens.every(
          (token) =>
              hebrewTokenAlternatives(token).any(e.ownTokens.contains) ||
              isAlias(token, e),
        );
      }
      if (cite != null) {
        final m = matchDafCitation(
          e.ownTokens,
          cite,
          implicitDaf: implicitDaf,
        );
        if (m != null) return m; // ערך "דף" — התאמה מיקומית מכריעה
      }
      if (!lastAlts.any((a) => e.ownTokens.contains(a))) return false;
      final pathTokens = findRefHeadingTokens(e.reference, wholePath: true);
      for (final token in tokens) {
        final alts = hebrewTokenAlternatives(token);
        // אות בודדת היא מיקום, לא האות שבשם הספר ("אבני מילואים א - ב").
        final isLetter = token.length == 1;
        final path = isLetter
            ? pathTokens.skip(cache.titleTokenCount)
            : pathTokens;
        if (!alts.any(
              (a) =>
                  path.contains(a) ||
                  (!isLetter && cache.titleHeadingTokens.contains(a)),
            ) &&
            !isAlias(token, e)) {
          return false;
        }
      }
      return true;
    }).toList();
    final matches = _withoutFloodingOrdinals(allMatches, lastAlts);
    // "תשובה ב" רק כשאין בספר "סימן ב" מילולי.
    if (matches.isNotEmpty ||
        structureAliases ||
        !tokens.any(isStructureWord)) {
      return matches;
    }
    return _searchTocFlat(
      cache,
      tokens,
      requireAllTokensInOwnHeading: requireAllTokensInOwnHeading,
      structureAliases: true,
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // AltToc (כותרות-משנה) — חיפוש במבנים חלופיים (עליות, פרשות, וכד')
  // ─────────────────────────────────────────────────────────────────────────

  /// מחפש בכותרות-משנה של [bookId], בפורמט של [getTocEntriesForReference].
  Future<List<Map<String, dynamic>>> getAltTocEntriesForReference(
    int bookId,
    String bookTitle, {
    List<String>? queryTokens,
  }) async {
    if (queryTokens == null || queryTokens.isEmpty) return const [];

    final index = _altTocIndex;
    if (index != null) {
      final entries = index._entriesOfBook(bookId);
      final matches = _searchAltTocFlat(
        entries,
        queryTokens,
        ownTokensOf: index._ownTokensOf,
        pathTokensOf: index.refTokensOf,
        refMaskOf: (i) => index.refMasks[i],
        rootOwnTokensOf: (i) {
          while (index.parentOf(i) >= 0) {
            i = index.parentOf(i);
          }
          return index._ownTokensOf(i);
        },
      ).toList();
      return index
          ._orderedMatches(bookId, entries, matches)
          .map(index._tocRowOf)
          .toList();
    }

    final entries = await _buildAltTocCacheForBook(bookId, bookTitle);
    if (entries.isEmpty) return const [];

    final matches = _searchAltTocFlat(
      entries,
      queryTokens,
      ownTokensOf: (entry) => entry.ownTokens,
      pathTokensOf: (entry) => entry.pathTokens,
      rootOwnTokensOf: (entry) {
        while (entry.parent != null) {
          entry = entry.parent!;
        }
        return entry.ownTokens;
      },
    );
    return matches.map((e) => e.toTocMap()).toList();
  }

  /// מחפש בכותרות שיובאו לספר אישי. היעד הוא מיקום בקובץ הספר.
  Future<List<Map<String, dynamic>>> getUserAltTocEntriesForReference(
    int bookId,
    String bookTitle, {
    required List<String> queryTokens,
  }) async {
    if (queryTokens.isEmpty) return const [];
    final key = (bookId, true);
    var entries = _altTocCache.remove(key);
    if (entries != null) {
      _altTocCache[key] = entries;
    } else {
      if (!(await _capabilities).hasUserAltToc) return const [];
      final rows = await UserAltTocRepository(_database).entriesForBook(bookId);
      final lines = UserAltTocRepository.navigationLines(rows);
      final book = AltTocBook(bookId, bookTitle, 0);
      final tokens = _AltTocTokenPool();
      final built = <int, AltTocIndexEntry>{};
      for (final row in rows) {
        final line = lines[row.id];
        if (line == null) continue;
        built[row.id] = AltTocIndexEntry(
          id: row.id,
          book: book,
          parent: built[row.parentId],
          text: row.text,
          segment: line,
          level: row.level,
          dbLineId: 0,
          ownTokens: tokens.tokensOf(row.text),
        );
      }
      entries = _putAltTocCache(
        key,
        built.values.toList()..sort((a, b) {
          final byLine = a.segment.compareTo(b.segment);
          if (byLine != 0) return byLine;
          final byLevel = a.level.compareTo(b.level);
          return byLevel != 0 ? byLevel : a.id.compareTo(b.id);
        }),
      );
    }
    return _searchAltTocFlat(
      entries,
      queryTokens,
      ownTokensOf: (entry) => entry.ownTokens,
      pathTokensOf: (entry) => entry.pathTokens,
    ).map((entry) => entry.toTocMap()).toList();
  }

  /// הטוקן האחרון חייב להופיע בעלה, כדי שחיפוש הורה לא יציף את כל ילדיו.
  Iterable<T> _searchAltTocFlat<T>(
    List<T> entries,
    List<String> tokens, {
    required List<String> Function(T) ownTokensOf,
    required List<String> Function(T) pathTokensOf,
    int Function(T)? refMaskOf,
    List<String> Function(T)? rootOwnTokensOf,
  }) {
    tokens = altTocParashaQueryTokens(tokens);
    Iterable<T> search(List<String> query) => _searchAltTocTokens(
      entries,
      query,
      ownTokensOf: ownTokensOf,
      pathTokensOf: pathTokensOf,
      refMaskOf: refMaskOf,
      rootOwnTokensOf: rootOwnTokensOf,
    );
    final literal = search(tokens);
    final numeralTokens = findRefOrdinalsAsNumerals(tokens);
    final chapterTokens = altTocChapterQueryTokens(numeralTokens);
    final hasOrdinals = !identical(numeralTokens, tokens);
    if ((!hasOrdinals && chapterTokens == null) || literal.isNotEmpty) {
      return literal;
    }
    final numerals = hasOrdinals ? search(numeralTokens) : literal;
    return chapterTokens == null || (hasOrdinals && numerals.isNotEmpty)
        ? numerals
        : search(chapterTokens);
  }

  Iterable<T> _searchAltTocTokens<T>(
    List<T> entries,
    List<String> tokens, {
    required List<String> Function(T) ownTokensOf,
    required List<String> Function(T) pathTokensOf,
    int Function(T)? refMaskOf,
    List<String> Function(T)? rootOwnTokensOf,
    bool structureAliases = false,
  }) {
    if (tokens.isEmpty) return const [];

    var cite = parseDafCitation(tokens);
    // "<פרק> דף ב": הציטוט מ"דף" ואילך, והשם שלפניו חייב להופיע בנתיב.
    var citePrefix = const <String>[];
    if (cite == null) {
      cite = parseDafCitationFromDafToken(tokens);
      if (cite != null) citePrefix = tokens.sublist(0, tokens.indexOf('דף'));
    }
    final volumeDaf = parseVolumeDafCitation(tokens, cite);
    // "ח"ג קנב.": כרך ואחריו ציון דף, בלי המילה "דף".
    if (cite == null &&
        volumeDaf != null &&
        volumeDaf.volumes.single.index == 0) {
      cite = volumeDaf.citation;
      citePrefix = tokens.sublist(0, 2);
    }
    final explicitDaf = cite != null && tokens.contains('דף');
    // כרך לפני "דף" ("ח"א דף ב") נבדק לפי מספרו: הדפים מתחילים מחדש בכל כרך.
    final citeVolumes = volumeDaf?.volumes ?? const <FindRefVolume>[];
    final alternatives = [
      for (final token in tokens) hebrewTokenAlternatives(token),
    ];
    final lastAlts = alternatives.last;
    final repeatsLastNumeral =
        isHebrewNumeral(tokens.last) &&
        tokens.take(tokens.length - 1).contains(tokens.last);
    // ציון דף עשוי להתאים גם בלי טוקן העמוד בעלה או בנתיב.
    final lastMask = cite == null && refMaskOf != null
        ? altTocTokenMask(lastAlts)
        : 0;

    final matches = entries.where((e) {
      if (lastMask != 0 && (refMaskOf!(e) & lastMask) == 0) return false;
      final ownTokens = ownTokensOf(e);
      if (cite != null) {
        final m = matchDafCitation(ownTokens, cite);
        if (m != null) {
          // ערך "דף" — התאמה מיקומית מכריעה
          if (!m || citePrefix.isEmpty) return m;
          final pathTokens = pathTokensOf(e);
          if (!findRefVolumesMatch(citeVolumes, pathTokens)) return false;
          for (var at = 0; at < citePrefix.length; at++) {
            if (citeVolumes.any((v) => at == v.index || at == v.index + 1)) {
              continue;
            }
            if (!alternatives[at].any(pathTokens.contains)) return false;
          }
          return true;
        }
      }
      // אנטי-הצפה: הטוקן האחרון חייב להתאים לטקסט של הערך עצמו (העלה).
      if (!lastAlts.any((a) => ownTokens.contains(a))) return false;
      if (tokens.length == 1) return true;
      // כל טוקני השאילתה חייבים להופיע בנתיב המלא (בכל סדר).
      final pathTokens = pathTokensOf(e);
      // תת-כותרת תחת דף ("דף יב." → "ב") שייכת לדף שמעליה.
      if (cite != null &&
          (explicitDaf || citeVolumes.isNotEmpty) &&
          pathTokens.contains('דף') &&
          (!nearestDafInPathMatches(pathTokens, cite) ||
              !findRefVolumesMatch(citeVolumes, pathTokens))) {
        return false;
      }
      // ב"סימן א סעיף א" המספר צריך להופיע גם בסימן שמעל הסעיף.
      if (repeatsLastNumeral &&
          (ownTokens.first == 'סימן' || ownTokens.first == 'סעיף') &&
          pathTokens.where(lastAlts.contains).take(2).length < 2) {
        return false;
      }
      for (var i = 0; i < tokens.length; i++) {
        if (alternatives[i].any(pathTokens.contains)) continue;
        // "אוח" ← "אורח חיים": ראשי תיבות של כותרת השורש, כמו בתוכן העניינים.
        if (i == 0 &&
            rootOwnTokensOf != null &&
            !isHebrewNumeral(tokens[0]) &&
            hebrewAbbreviationMatchesWords(tokens[0], rootOwnTokensOf(e))) {
          continue;
        }
        // כמו ב-[_searchTocFlat]: שם חלופי רק בכותרת העלה עצמה.
        if (structureAliases &&
            matchesOtherStructureWord(tokens[i], ownTokens)) {
          continue;
        }
        return false;
      }
      return true;
    });
    if (structureAliases ||
        !tokens.any(isStructureWord) ||
        matches.isNotEmpty) {
      return matches;
    }
    return _searchAltTocTokens(
      entries,
      tokens,
      ownTokensOf: ownTokensOf,
      pathTokensOf: pathTokensOf,
      refMaskOf: refMaskOf,
      rootOwnTokensOf: rootOwnTokensOf,
      structureAliases: true,
    );
  }

  /// ערכי ה-AltToc של [bookId] (כל המבנים החלופיים יחד), ממוינים לפי segment.
  /// נבנים מהמסד ונשמרים בקאש LRU חסום.
  Future<List<AltTocIndexEntry>> _buildAltTocCacheForBook(
    int bookId,
    String bookTitle,
  ) async {
    final key = (bookId, false);
    final cached = _altTocCache.remove(key);
    if (cached != null) return _altTocCache[key] = cached;
    final capabilities = await _capabilities;
    if (!capabilities.hasAltToc) return const [];

    final db = await _database.database;
    final numbered = capabilities.hasAltTocEntryNumber;
    final parasha = capabilities.hasColumn('alt_toc_structure', 'key')
        ? 'e.parentId IS NULL AND (SELECT key FROM alt_toc_structure '
              "WHERE id = e.structureId) = '$altTocParashaStructureKey'"
        : '0';

    final rawEntries = db
        .select(
          '''
        SELECT e.id, t.text, e.level, e.lineId, e.parentId, e.textId,
          ${numbered ? 'n.number' : 'NULL'} AS number, $parasha AS parasha
        FROM alt_toc_entry e
        JOIN tocText t ON e.textId = t.id
        ${numbered ? "LEFT JOIN alt_toc_entry_number n ON n.altTocEntryId = e.id AND typeof(n.number) = 'integer' AND n.number > 0" : ''}
        WHERE e.structureId IN (
            SELECT id FROM alt_toc_structure WHERE bookId = ?
        )
      ''',
          [bookId],
        )
        .toMapList();

    final lineIndexes = rawEntries.isEmpty
        ? const <int, int>{}
        : _lineIndexesForBook(db, bookId, [
            for (final e in rawEntries)
              if (e['lineId'] case final int lineId) lineId,
          ]);
    final rowsById = {for (final e in rawEntries) e['id'] as int: e};
    final built = <int, AltTocIndexEntry>{};
    final tokens = _AltTocTokenPool();
    final book = AltTocBook(bookId, bookTitle, 0);

    AltTocIndexEntry? entryFor(int? id) {
      if (id == null) return null;
      final existing = built[id];
      if (existing != null) return existing;
      final row = rowsById[id];
      if (row == null) return null;
      final lineId = row['lineId'] as int?;
      final ownTokens = withChapterNumber(
        tokens.ownTokens(row['textId'] as int, row['text'] as String),
        row['number'] as int?,
      );
      return built[id] = AltTocIndexEntry(
        id: id,
        book: book,
        parent: entryFor(row['parentId'] as int?),
        text: row['text'] as String,
        segment: lineId == null ? 0 : (lineIndexes[lineId] ?? 0),
        level: row['level'] as int,
        dbLineId: lineId ?? 0,
        ownTokens: withParashaKeys(
          ownTokens,
          parashaRoot: row['parasha'] == 1,
        ),
        chapter: row['number'] as int?,
        parasha: row['parasha'] == 1,
      );
    }

    final entries = [for (final id in rowsById.keys) entryFor(id)!];
    _sortAltTocForBook(
      entries,
      compareKeys: (a, b) {
        final segment = a.segment.compareTo(b.segment);
        if (segment != 0) return segment;
        final level = a.level.compareTo(b.level);
        return level != 0 ? level : a.id.compareTo(b.id);
      },
      compareSegments: (a, b) => a.segment.compareTo(b.segment),
    );
    return _putAltTocCache(key, entries);
  }

  /// מזהי כל הספרים שיש להם מבנה AltToc — מאפשר לצרכן לדלג על שאילתות
  /// AltToc פר-ספר עבור הרוב המכריע של הספרים שאין להם כזה.
  Future<List<int>> getAltStructureBookIds() async {
    if (!(await _capabilities).hasAltToc) return const [];
    final db = await _database.database;
    final rows = db.select('SELECT DISTINCT bookId FROM alt_toc_structure');
    return [for (final r in rows) r['bookId'] as int];
  }

  /// כל ערכי ה-AltToc בספרייה עם הנתיב המלא, לחיפוש הגלובלי של FindRef.
  /// מפתחות: bookId, bookTitle, bookOrderIndex, reference, segment, level, dbLineId.
  Future<List<Map<String, dynamic>>> getAllAltTocFlatEntries() async {
    final build = beginAltTocFlatIndex();
    while (!await build.step()) {}
    final index = build.index;
    return [for (var i = 0; i < index.length; i++) index.flatRowOf(i)];
  }

  /// אותם ערכים כמו [getAllAltTocFlatEntries], כ-[AltTocFlatIndex] ובמקטעים
  /// סינכרוניים קצרים — כדי ש-worker ישלב בקשות אחרות בין המקטעים.
  AltTocFlatIndexBuild beginAltTocFlatIndex({
    int rowsPerStep = 15000,
    int textsPerStep = 10000,
    int linesPerStep = 10000,
  }) => AltTocFlatIndexBuild._(this, rowsPerStep, textsPerStep, linesPerStep);
}

/// הסדר של `ORDER BY lineIndex, level, id` ואחריו מיון לפי segment. המיון
/// השני אינו יציב, ולכן חייב לרוץ על אותו קלט כדי לשמור על אותו סדר.
void _sortAltTocForBook<T>(
  List<T> entries, {
  required int Function(T, T) compareKeys,
  required int Function(T, T) compareSegments,
}) {
  entries.sort(compareKeys);
  entries.sort(compareSegments);
}

/// מה שחישוב טווח קטע צריך מכותרת: מיקומה ורמתה.
abstract interface class _TocSpan {
  int get segment;
  int get level;
}

/// ערך TOC מעובד שנשמר בקאש בזיכרון של [SeforimRepository].
class _CachedTocEntry implements _TocSpan {
  final int id;
  final String reference;
  @override
  final int segment;
  @override
  final int level;

  /// מזהה השורה הגלובלי ב-`line` table (או 0 אם לא ידוע).
  /// משמש לשאילתות segment-level כמו `link.sourceLineId`.
  final int dbLineId;

  /// טוקנים של הטקסט של ערך זה בלבד (ללא אבות) — לשימוש בחיפוש היררכי.
  final List<String> ownTokens;

  const _CachedTocEntry({
    required this.id,
    required this.reference,
    required this.segment,
    required this.level,
    required this.dbLineId,
    required this.ownTokens,
  });

  Map<String, dynamic> toMap() => {
    'reference': reference,
    'segment': segment,
    'level': level,
    'dbLineId': dbLineId,
  };
}

/// ספר של ערכי [AltTocIndexEntry] — אובייקט אחד לספר, משותף לכל ערכיו.
final class AltTocBook {
  const AltTocBook(this.id, this.title, this.orderIndex);

  final int id;
  final String title;
  final double orderIndex;
}

/// ערך AltToc של ספר. הנתיב וטוקניו נגזרים משרשרת [parent] ולא נשמרים בכל
/// ערך.
final class AltTocIndexEntry implements _TocSpan {
  AltTocIndexEntry({
    required this.id,
    required this.book,
    required this.parent,
    required this.text,
    required this.segment,
    required this.level,
    required this.dbLineId,
    required this.ownTokens,
    this.chapter,
    this.parasha = false,
  });

  /// `alt_toc_entry.id`.
  final int id;
  final AltTocBook book;
  final AltTocIndexEntry? parent;
  final String text;

  /// ה-`lineIndex` שאליו מנווטים; 0 כשהערך אינו מקושר לשורה.
  @override
  final int segment;
  @override
  final int level;

  /// `line.id` של השורה המקושרת, או 0.
  final int dbLineId;

  /// טוקני [text] המנורמלים; רשימה אחת לכל טקסט חוזר.
  final List<String> ownTokens;

  /// מספר הפרק מ-`alt_toc_entry_number`; כבר כלול ב-[ownTokens].
  final int? chapter;

  int? get _pathChapter => chapter ?? parent?._pathChapter;

  /// כותרת שורש במבנה הפרשות ([withParashaKeys]).
  final bool parasha;

  bool get _pathParasha => parasha || (parent?._pathParasha ?? false);

  String get _path {
    final parentPath = parent?._path ?? '';
    return parentPath.isEmpty ? text : '$parentPath $text';
  }

  /// הנתיב המלא, יחסי לספר (בלי שם הספר), למשל "פרשת לך לך עליה ו".
  String get reference => text.isEmpty ? (parent?._path ?? '') : _path;

  List<String> get pathTokens => [...?parent?.pathTokens, ...ownTokens];

  Map<String, dynamic> toTocMap() => {
    'reference': reference,
    'segment': segment,
    'level': level,
    'dbLineId': dbLineId,
    'chapter': ?_pathChapter,
    if (_pathParasha) 'parasha': true,
  };
}

/// מחרוזת אחת לכל טוקן חוזר ורשימה אחת לכל טקסט חוזר ("עליה א" בכל פרשה).
class _AltTocTokenPool {
  final Map<String, String> _strings = {};
  final Map<int, List<String>> _byTextId = {};

  List<String> ownTokens(int textId, String text) =>
      _byTextId[textId] ??= tokensOf(text);

  List<String> tokensOf(String text) => [
    for (final t in findRefHeadingTokens(text))
      _strings.putIfAbsent(t, () => t),
  ].toList(growable: false);
}

final _bareDafHeadingPattern = RegExp(r'^(?:תלמוד )?[א-ת]{1,3}([.:])$');

bool _isResponsaUnitHeading(List<String> tokens) {
  if (tokens.isEmpty) return false;
  bool isNumber(String token) =>
      int.tryParse(token) != null ||
      hebrewTokenAlternatives(token).any(readsAsHebrewNumber);

  if (responsaUnitWords.contains(tokens.first)) {
    return tokens.length == 1 ||
        isNumber(tokens[1]) ||
        findRefHeadingHasLetterThousands(tokens, word: true);
  }
  return tokens.length >= 2 &&
      responsaUnitWords.contains(tokens[1]) &&
      isNumber(tokens.first);
}

bool _isResponsaAppendix(List<String> tokens) =>
    const {'מפתח', 'מפתחות', 'המפתחות', 'הגהות'}.contains(tokens.firstOrNull) ||
    (tokens.length >= 2 && tokens[0] == 'לוח' && tokens[1] == 'המפתחות');

/// האם הספר [bookId] תחת קטגוריית השורש "שו"ת".
const _responsaBookSql = '''
  WITH RECURSIVE up(id, parentId, title) AS (
    SELECT c.id, c.parentId, c.title
    FROM category c JOIN book b ON b.categoryId = c.id
    WHERE b.id = ?
    UNION ALL
    SELECT c.id, c.parentId, c.title FROM category c JOIN up ON c.id = up.parentId
  )
  SELECT 1 FROM up WHERE up.parentId IS NULL AND up.title IN ('שו״ת', 'שו"ת')
  LIMIT 1
''';

/// קאש TOC לספר יחיד: רשימה שטוחה + מבנה היררכי לחיפוש.
class _TocBookCache {
  /// כל ערכי ה-TOC (ממוינים לפי segment).
  final List<_CachedTocEntry> all;

  /// ערכי שורש — ילדים ישירים של entry ברמה 0 (שם הספר).
  final List<_CachedTocEntry> rootEntries;

  /// מיפוי id → ילדים ישירים (ממוינים לפי segment).
  final Map<int, List<_CachedTocEntry>> childrenByParentId;

  /// ילדי כותרת שם הספר, כשהיא השורש היחיד של ה-TOC.
  final List<_CachedTocEntry> titleHeadingChildren;

  /// מילות השורש שקוצר בתצוגה; משותפות רק לספר שכל ערכיו תחת אותו שורש.
  final List<String> titleHeadingTokens;

  /// מספר הטוקנים של שם הספר שבראש כל `reference`.
  final int titleTokenCount;

  /// ספר שו"ת שאין בו כותרות "שאלה"/"תשובה": "תשובה קלג" בשאילתה היא
  /// "סימן קלג" שלו (שו"ת הרשב"א חלקים א-ג מול ד-ז, #8486).
  final bool unitAsSiman;
  final Set<String> responsaAppendices;

  /// כותרות דף בלי "דף" בשני העמודים ("ב." וגם "ב:") — ספר שבנוי מדפים, ולא
  /// סעיפים ממוספרים ("א.", "ב.").
  final bool hasBareDafHeadings;

  static const empty = _TocBookCache(
    all: [],
    rootEntries: [],
    childrenByParentId: {},
  );

  const _TocBookCache({
    required this.all,
    required this.rootEntries,
    required this.childrenByParentId,
    this.titleHeadingChildren = const [],
    this.hasBareDafHeadings = false,
    this.titleHeadingTokens = const [],
    this.titleTokenCount = 0,
    this.unitAsSiman = false,
    this.responsaAppendices = const {},
  });
}

// סגירת ה-isolate לוכדת רק את היעד ומפת הסכמה, בלי חיבור SQLite.
BookProtectionTables Function() _protectionTablesOnTarget(
  ReadOnlyDbTarget target,
  DbCapabilities capabilities,
) => () {
  final db = openReadOnlyTarget(target);
  try {
    return _readBookProtectionTables(db, capabilities);
  } finally {
    db.close();
  }
};

BookProtectionTables _readBookProtectionTables(
  sqlite3.Database db,
  DbCapabilities capabilities,
) {
  final levels = <int, int>{
    if (capabilities.hasBookProtection)
      for (final row in db.select(
        'SELECT bookId, level FROM book_protection',
      ))
        if (row['bookId'] is int && row['level'] is int)
          row['bookId'] as int: row['level'] as int,
  };
  final banners = <int, String>{
    if (capabilities.hasBookBanners)
      for (final row in db.select(
        'SELECT bb.bookId, b.title, n.text FROM book_banner bb '
        'JOIN banner n ON n.id = bb.bannerId JOIN book b ON b.id = bb.bookId',
      ))
        if (row['bookId'] is int &&
            row['title'] is String &&
            row['text'] is String)
          row['bookId'] as int: expandBannerTitle(
            row['text'] as String,
            row['title'] as String,
          ),
  };
  // רק הספרים שבטבלאות — כדי שאיתור לפי כותרת ייעשה בזיכרון.
  final booksByTitle = <String, List<({int id, int? categoryId})>>{};
  if (levels.isNotEmpty || banners.isNotEmpty) {
    final categoryColumn = capabilities.column('book', 'categoryId');
    final idSources = [
      if (capabilities.hasBookProtection) 'SELECT bookId FROM book_protection',
      if (capabilities.hasBookBanners) 'SELECT bookId FROM book_banner',
    ].join(' UNION ');
    for (final row in db.select(
      'SELECT id, title, $categoryColumn FROM book WHERE id IN ($idSources)',
    )) {
      booksByTitle.putIfAbsent(row['title'] as String, () => []).add((
        id: row['id'] as int,
        categoryId: row['categoryId'] as int?,
      ));
    }
  }
  return (levels: levels, banners: banners, booksByTitle: booksByTitle);
}
