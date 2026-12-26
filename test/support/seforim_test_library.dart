import 'dart:io';

import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/search/book_facet.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../helpers/seforim_fixture_db.dart';
import '../test_helpers/memory_cache_provider.dart';

/// ספר לספריית הבדיקה: שורות המקור כפי שהן נשמרות ב-seforim.db.
class TestLibraryBook {
  const TestLibraryBook(this.id, this.title, this.lines, {this.rootCategory});

  final int id;
  final String title;
  final List<String> lines;

  /// קטגוריית שורש משלו; null — הקטגוריה /תנ"ך/תורה.
  final String? rootCategory;
}

/// ספרייה אמיתית קטנה: seforim.db בתיקייה זמנית, שהאפליקציה פותחת ומאנדקסת
/// דרך [SeforimBackend] שלה, עם אינדקס בנוי.
class SeforimTestLibrary {
  SeforimTestLibrary._(this.root, this.library);

  final Directory root;
  final Library library;

  /// החיפוש כמו באפליקציה: בלי מנוע מוזרק.
  final repository = const SearchRepository();

  /// נתיב הסינון של ספר, כפי שהקורא מעביר לחיפוש בתוך הספר.
  String facetOf(int bookId) {
    final book = library.getAllBooks().firstWhere((book) => book.id == bookId);
    return BookFacet.buildFacetPath(
      title: book.title,
      topics: book.topics,
      bookId: book.id,
      source: book.source,
      categoryPath: book.category?.path ?? book.categoryPath,
      fileType: book.fileType,
      filePath: book.filePath,
    );
  }

  static Future<SeforimTestLibrary> create(List<TestLibraryBook> books) async {
    final root = await Directory.systemTemp.createTemp('seforim_test_library_');
    final folder = p.join(root.path, 'library');
    await Directory(folder).create();
    await Settings.init(cacheProvider: MemoryCacheProvider());
    AppPaths.debugOverrideDataRootPath(p.join(root.path, 'data'));
    for (final MapEntry(:key, :value) in {
      SettingsRepository.keyLibraryPath: folder,
      SettingsRepository.keyLibraryFolderName: '',
      SettingsRepository.keyDbEffectivePath: '',
      SettingsRepository.keyIndexPath: p.join(root.path, 'index'),
      SettingsRepository.keyDatabasesPath: p.join(root.path, 'databases'),
    }.entries) {
      await Settings.setValue<String>(key, value);
    }
    _writeDatabase(root, p.join(folder, 'seforim.db'), books);
    SearchRepository.debugEngine = null;
    LibraryProviderManager.instance.resetRuntimeState();
    await SqliteDataProvider.instance.initialize();
    final library = await LibraryProviderManager.instance.buildLibraryCatalog(
      {},
      folder,
    );
    DataRepository.instance.library = Future.value(library);
    IndexingRepository.invalidateBookOrder();
    await SeforimBackend.instance.buildLibraryIndex();
    return SeforimTestLibrary._(root, library);
  }

  static void _writeDatabase(
    Directory root,
    String path,
    List<TestLibraryBook> books,
  ) {
    final fixture = SeforimFixtureDb.create(root, SeforimFixtureVariant.full);
    final db = sqlite.sqlite3.open(fixture);
    try {
      db.execute('BEGIN');
      for (final table in const [
        'book',
        'line',
        'book_author',
        'book_topic',
        'book_pub_place',
        'book_pub_date',
        'book_generation',
        'line_dh',
        'tocEntry',
        'line_toc',
        'link',
        'book_acronym',
        'alt_toc_structure',
        'alt_toc_entry',
        'line_alt_toc',
        'default_commentator',
        'book_version',
        'version_line',
      ]) {
        db.execute('DELETE FROM $table');
      }
      db.execute(
        "INSERT OR REPLACE INTO schema_meta VALUES ('db_schema_version', ?)",
        ['${DatabaseConstants.readableDbSchemaVersion}'],
      );
      final insertLine = db.prepare(
        'INSERT INTO line (id, bookId, lineIndex, content) VALUES (?, ?, ?, ?)',
      );
      var lineId = 1;
      var nextCategory = 100;
      final roots = <String, int>{};
      for (final (index, book) in books.indexed) {
        final root = book.rootCategory;
        final categoryId = root == null
            ? SeforimFixtureIds.torahCategoryId
            : roots.putIfAbsent(root, () {
                final id = nextCategory++;
                db.execute(
                  'INSERT INTO category (id, parentId, title, level, '
                  'orderIndex) VALUES (?, NULL, ?, 0, ?)',
                  [id, root, id],
                );
                db.execute('INSERT INTO category_closure VALUES (?, ?)', [
                  id,
                  id,
                ]);
                return id;
              });
        db.execute(
          'INSERT INTO book (id, categoryId, sourceId, title, orderIndex, '
          'totalLines, isBaseBook) VALUES (?, ?, 1, ?, ?, ?, 1)',
          [
            book.id,
            categoryId,
            book.title,
            index + 1,
            book.lines.length,
          ],
        );
        for (final (i, line) in book.lines.indexed) {
          insertLine.execute([lineId++, book.id, i, line]);
        }
      }
      insertLine.close();
      db.execute('COMMIT');
    } finally {
      db.close();
    }
    File(fixture).renameSync(path);
  }

  Future<void> dispose() async {
    await SeforimBackend.instance.close();
    await SqliteDataProvider.instance.dispose();
    // סגירת המסד מחזיקה את המנוע; הספרייה הבאה בתהליך צריכה אותו פנוי.
    SeforimBackend.instance.releaseExternalWriteHold(reopened: false);
    await UserBooksDatabaseHolder.instance.close();
    LibraryProviderManager.instance.resetRuntimeState();
    DataRepository.instance.invalidateLibraryCache();
    AppPaths.debugOverrideDataRootPath(null);
    try {
      await root.delete(recursive: true);
    } on FileSystemException {
      // Windows עשוי להחזיק את קובצי האינדקס רגע אחרי הסגירה.
    }
  }
}
