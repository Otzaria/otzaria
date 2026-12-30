import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_listing.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../helpers/memory_settings_cache.dart';

/// ספרייה שנוצרת על הדיסק לבדיקת חיי האינדקס של [SeforimBackend]: seforim.db
/// קטן, הגדרות האפליקציה שמצביעות אליו והקטלוג שהאפליקציה מחזיקה.
class SmallSeforimLibrary {
  SmallSeforimLibrary._(this.root) : libraryDir = p.join(root.path, 'library');

  final Directory root;
  String libraryDir;
  String get dbPath => p.join(libraryDir, 'seforim.db');
  String get indexRoot => p.join(root.path, 'index');
  String get libraryIndex => p.join(indexRoot, 'library');

  /// ספרים שמחוץ לספרייה הרשמית (קובצי המשתמש), על המדף של הספרייה.
  final List<Book Function(Category shelf)> personal = [];

  static Future<SmallSeforimLibrary> create({
    int books = 4,
    int linesPerBook = 5,
  }) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final root = await Directory.systemTemp.createTemp('small_seforim');
    final lib = SmallSeforimLibrary._(
      Directory(root.resolveSymbolicLinksSync()),
    );
    Directory(lib.libraryDir).createSync();
    createDatabase(lib.dbPath);
    lib.edit((db) {
      for (var id = 1; id <= books; id++) {
        writeBook(db, id, [
          for (var i = 0; i < linesPerBook; i++) 'שורה $i של ספר$id',
        ]);
      }
    });
    await lib.use();
    return lib;
  }

  static void createDatabase(String path) {
    final db = sqlite3.sqlite3.open(path);
    try {
      db.execute('''
CREATE TABLE schema_meta (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL);
CREATE TABLE category (id INTEGER PRIMARY KEY NOT NULL, parentId INTEGER,
  title TEXT NOT NULL, level INTEGER NOT NULL DEFAULT 0,
  orderIndex INTEGER NOT NULL DEFAULT 999);
CREATE TABLE category_closure (ancestorId INTEGER NOT NULL,
  descendantId INTEGER NOT NULL, PRIMARY KEY (ancestorId, descendantId));
CREATE TABLE source (id INTEGER PRIMARY KEY NOT NULL, name TEXT NOT NULL);
CREATE TABLE book (id INTEGER PRIMARY KEY NOT NULL,
  categoryId INTEGER NOT NULL, sourceId INTEGER NOT NULL DEFAULT 1,
  title TEXT NOT NULL, orderIndex INTEGER NOT NULL DEFAULT 999,
  totalLines INTEGER NOT NULL DEFAULT 0,
  isBaseBook INTEGER NOT NULL DEFAULT 0,
  contentHash INTEGER NOT NULL DEFAULT 0);
CREATE TABLE line (id INTEGER PRIMARY KEY NOT NULL, bookId INTEGER NOT NULL,
  lineIndex INTEGER NOT NULL, content TEXT, heRef TEXT, tocEntryId INTEGER);
CREATE INDEX idx_line_book_index ON line(bookId, lineIndex);
INSERT INTO schema_meta VALUES ('db_version','1'),('db_schema_version','7');
INSERT INTO category VALUES (1, NULL, 'מדף', 0, 1);
INSERT INTO category_closure VALUES (1, 1);
INSERT INTO source VALUES (1, 'בדיקה');
''');
    } finally {
      db.close();
    }
  }

  /// [contentHash] הוא חתימת התוכן שהמחולל כותב; כאן היא נגזרת מהשורות.
  static void writeBook(
    sqlite3.Database db,
    int id,
    List<String> lines, {
    int? order,
  }) {
    db
      ..execute('DELETE FROM line WHERE bookId = ?', [id])
      ..execute('DELETE FROM book WHERE id = ?', [id])
      ..execute(
        'INSERT INTO book (id, categoryId, title, orderIndex, totalLines, '
        'contentHash) VALUES (?, 1, ?, ?, ?, ?)',
        [
          id,
          titleOf(id),
          order ?? id,
          lines.length,
          Object.hashAll(lines) & 0x7fffffff,
        ],
      );
    for (final (i, text) in lines.indexed) {
      db.execute(
        'INSERT INTO line (id, bookId, lineIndex, content) '
        'VALUES (?, ?, ?, ?)',
        [lineId(id, i), id, i, text],
      );
    }
  }

  static String titleOf(int bookId) => 'ספר$bookId';
  static int lineId(int bookId, int index) => bookId * 1000 + index;

  /// כתיבה ישירה לקובץ המסד, כמו של תוכנה אחרת.
  void edit(void Function(sqlite3.Database db) change) {
    final db = sqlite3.sqlite3.open(dbPath);
    try {
      db.execute('BEGIN');
      change(db);
      db.execute('COMMIT');
    } finally {
      db.close();
    }
  }

  /// השורות במסד, לפי ספר ומקום בספר.
  Map<(int, int), String> lines() {
    final db = sqlite3.sqlite3.open(dbPath);
    try {
      return {
        for (final r in db.select(
          'SELECT bookId, lineIndex, content FROM line',
        ))
          (r['bookId'] as int, r['lineIndex'] as int): r['content'] as String,
      };
    } finally {
      db.close();
    }
  }

  /// קובצי האינדקס של הספרייה וזמני השינוי שלהם, בלי קובצי הנעילה.
  Map<String, DateTime> indexFiles() => {
    for (final file in Directory(libraryIndex).listSync())
      if (!file.path.endsWith('.lock'))
        p.basename(file.path): file.statSync().modified,
  };

  /// הגדרות האפליקציה והקטלוג, כמו אחרי עליית התוכנה.
  Future<void> use() async {
    AppPaths.configureDataRootPathForProcess(p.join(root.path, 'data'));
    await Settings.init(cacheProvider: MemorySettingsCache());
    for (final e in {
      SettingsRepository.keyLibraryPath: libraryDir,
      SettingsRepository.keyLibraryFolderName: '',
      SettingsRepository.keyIndexPath: indexRoot,
      SettingsRepository.keyDatabasesPath: p.join(root.path, 'databases'),
      SettingsRepository.keyDbEffectivePath: '',
    }.entries) {
      await Settings.setValue<String>(e.key, e.value);
    }
    await loadLibrary();
  }

  /// בחירת ספרייה אחרת בהגדרות, בתיקייה [name], עם אותה תיקיית אינדקס.
  Future<void> switchTo(
    String name,
    void Function(sqlite3.Database db) fill,
  ) async {
    libraryDir = p.join(root.path, name);
    Directory(libraryDir).createSync();
    createDatabase(dbPath);
    edit(fill);
    await SqliteDataProvider.instance.dispose();
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryPath,
      libraryDir,
    );
    await SqliteDataProvider.instance.initialize();
    await loadLibrary();
  }

  Library get library => DataRepository.instance.lastSuccessfulLibrary!;

  /// הקטלוג שהאפליקציה מחזיקה, מתוך המסד ומתוך [personal].
  Future<void> loadLibrary() async {
    final db = sqlite3.sqlite3.open(dbPath);
    final Library library;
    try {
      final shelf = Category(
        title: 'מדף',
        description: '',
        shortDescription: '',
        order: 1,
        subCategories: [],
        books: [],
        parent: null,
      );
      library = Library(categories: [shelf]);
      shelf.parent = library;
      for (final r in db.select('SELECT * FROM book ORDER BY orderIndex, id')) {
        shelf.books.add(
          TextBook(
            id: r['id'] as int,
            title: r['title'] as String,
            order: r['orderIndex'] as int,
            category: shelf,
            listing: BookListing.fromDb(r['unlisted']),
          ),
        );
      }
      shelf.books.addAll([for (final book in personal) book(shelf)]);
    } finally {
      db.close();
    }
    DataRepository.instance.library = Future.value(library);
    IndexingRepository.invalidateBookOrder();
    await DataRepository.instance.library;
  }

  /// עדכון ספרייה כמו שהאפליקציה עושה: סוגרת, כותבת ופותחת מחדש.
  Future<void> update(void Function(sqlite3.Database db) change) async {
    await SqliteDataProvider.instance.closeForExternalWrite();
    edit(change);
    await SqliteDataProvider.instance.reopenAfterExternalWrite();
    await loadLibrary();
  }

  /// פותח את הספרייה ובונה או מעדכן את האינדקס שלה עד הסוף.
  Future<void> buildIndex() => SeforimBackend.instance.buildLibraryIndex();

  Future<List<SearchResult>> search(
    String query, {
    List<String> facets = const ['/'],
    ResultsOrder order = ResultsOrder.catalogue,
    SearchMode mode = SearchMode.exact,
  }) async =>
      (await (await SeforimBackend.instance.operations()).searchAndCountExact(
        SearchEngineRequest(
          query: query,
          facets: facets,
          limit: 1000,
          order: order,
          searchMode: mode,
          distance: 0,
        ),
      )).results;

  Future<void> dispose() async {
    await SeforimBackend.instance.close();
    await SqliteDataProvider.instance.dispose();
    SeforimBackend.instance.releaseExternalWriteHold(reopened: false);
    await root.delete(recursive: true);
  }
}
