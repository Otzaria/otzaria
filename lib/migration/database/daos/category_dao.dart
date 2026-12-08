import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;

import '../db_capabilities.dart';
import '../sqlite3_utils.dart';
import '../../models/category.dart';
import '../query_loader.dart';
import 'database.dart';

class CategoryDao {
  final MyDatabase _db;
  late final Map<String, String> _queries;

  CategoryDao(this._db) {
    _queries = QueryLoader.loadQueries('CategoryQueries.sq');
  }

  Future<sqlite3.Database> get database => _db.database;

  Future<bool> get _hasCategories async =>
      (await _db.capabilities).hasCategories;

  Future<List<Category>> getAllCategories() => _selectVisible('selectAll');

  /// Gets all category rows, optionally within an ongoing transaction.
  /// Used by [DatabaseLibraryProvider] to load books and categories atomically.
  /// Must be called synchronously inside a [withTransaction] block.
  List<Map<String, dynamic>> getAllCategoryRows(sqlite3.Database db) =>
      selectCategoryRows(db, DbCapabilities.forDatabase(_db.path, db));

  /// גוף [getAllCategoryRows] בלי תלות במופע — לקריאה ב-isolate.
  static List<Map<String, dynamic>> selectCategoryRows(
    sqlite3.Database db,
    DbCapabilities capabilities,
  ) {
    // בלי book.categoryId הספרים אינם משויכים לאף קטגוריה, והעץ נבנה משורש יחיד.
    if (!capabilities.hasBookCategories) return const [];
    final order = capabilities.hasColumn('category', 'orderIndex')
        ? 'orderIndex, title, id'
        : 'title, id';
    return db.select('SELECT * FROM category ORDER BY $order').toMapList();
  }

  Future<Category?> getCategoryById(int id) async {
    if (!await _hasCategories) return null;
    final db = await database;
    final result = db.select(_queries['selectById']!, [id]).toMapList();
    if (result.isEmpty) return null;
    return Category.fromJson(result.first);
  }

  /// מרכיב נתיב עד השורש, או עד הורה חסר או חוזר במסד ישן.
  Future<String> getCategoryPath(int id) async {
    final capabilities = await _db.capabilities;
    if (!capabilities.hasCategories) return '';
    if (!capabilities.hasColumn('category', 'parentId')) {
      return (await getCategoryById(id))?.title ?? '';
    }

    final db = await database;
    // UNION שומר כל מזהה פעם אחת, גם כאשר יש מעגל בקשרי ההורות.
    final categories = {
      for (final row in db.select(_queries['selectAncestry']!, [id]))
        row['id'] as int: Category.fromJson(row),
    };
    final titles = <String>[];
    int? currentId = id;
    while (currentId != null) {
      final category = categories.remove(currentId);
      if (category == null) break;
      titles.add(category.title);
      currentId = category.parentId;
    }
    return titles.reversed.join(', ');
  }

  Future<List<Category>> getRootCategories() => _selectVisible('selectRoot');

  Future<List<Category>> _selectVisible(String query) async {
    if (!await _hasCategories) return const [];
    final db = await database;
    final categories = db
        .select(_queries[query]!)
        .toMapList()
        .map((row) => Category.fromJson(row))
        .toList();

    // Filter out special categories (except in debug mode)
    if (!kDebugMode) {
      return categories
          .where((cat) => cat.title != 'ספרים מספריות חיצוניות')
          .toList();
    }
    return categories;
  }

  Future<List<Category>> getCategoriesByParentId(int parentId) async {
    if (!await _hasCategories) return const [];
    final db = await database;
    return db
        .select(_queries['selectByParentId']!, [parentId])
        .toMapList()
        .map((row) => Category.fromJson(row))
        .toList();
  }

  Future<int> insertCategory(
    int? parentId,
    String title,
    int level, {
    int orderIndex = 999,
  }) async {
    final db = await database;
    db.execute(_queries['insert']!, [parentId, title, level, orderIndex]);
    return db.lastInsertRowId;
  }

  Future<int> deleteCategory(int id) async {
    final db = await database;
    db.execute(_queries['delete']!, [id]);
    return db.updatedRows;
  }

  /// Gets a category by its title and parent ID.
  Future<Category?> getCategoryByTitleAndParent(
    String title,
    int? parentId,
  ) async {
    if (!await _hasCategories) return null;
    final db = await database;
    final result = db.select(
      _queries['selectByTitleAndParent']!,
      [title, parentId, parentId],
    ).toMapList();
    if (result.isEmpty) return null;
    return Category.fromJson(result.first);
  }
}
