import 'dart:isolate';

import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;

import '../sqlite3_utils.dart';
import '../query_loader.dart';
import '../untrusted_database.dart';
import 'database.dart';

class AuthorDao {
  final MyDatabase _db;
  late final Map<String, String> _queries;

  AuthorDao(this._db) {
    _queries = QueryLoader.loadQueries('AuthorQueries.sq');
  }

  Future<sqlite3.Database> get database => _db.database;

  Future<int> insertAuthor(String name) async {
    final db = await database;
    db.execute(_queries['insert']!, [name]);
    return db.lastInsertRowId;
  }

  Future<int?> getAuthorIdByName(String name) async {
    final db = await database;
    final result = db.select(_queries['selectIdByName']!, [name]).toMapList();
    if (result.isEmpty) return null;
    return result.first['id'] as int;
  }

  // Junction table operations
  Future<int> linkBookAuthor(int bookId, int authorId) async {
    final db = await database;
    db.execute(_queries['linkBookAuthor']!, [bookId, authorId]);
    return db.lastInsertRowId;
  }

  /// מחזירה מיפוי title ← שם תקופה לכל הספרים שיש להם מחבר עם תקופה ידועה.
  /// נקרא ב-isolate: על דיסק עמוס ה-JOIN חוסם את ה-UI לשניות (#6926).
  Future<Map<String, String>> getAllBookTitleToGeneration() async {
    if (!(await _db.capabilities).hasGenerations) return {};
    final target = _db.readOnlyTarget;
    final read = _selectTitleToGeneration(
      target,
      _queries['selectAllBookTitleToGeneration']!,
    );
    // כתיבה חיצונית ל-seforim.db ממתינה לקריאה הרשומה ב-[DbReadWorker].
    return _db.isOfficial
        ? DbReadWorker.runOnFreshIsolate(
            read,
            requestArguments: {'dbPath': target.path},
          )
        : Isolate.run(read);
  }
}

// פונקציה נפרדת: סגירה בתוך המתודה הייתה לוכדת את ה-DAO, שאינו נשלח.
Map<String, String> Function() _selectTitleToGeneration(
  ReadOnlyDbTarget target,
  String sql,
) => () {
  final db = openReadOnlyTarget(target);
  try {
    // user_books.db נכתב במקביל מה-isolate הראשי.
    if (!target.untrusted) db.execute('PRAGMA busy_timeout=5000');
    final result = <String, String>{};
    for (final row in db.select(sql)) {
      final title = row['title'] as String?;
      final gen = row['generationName'] as String?;
      if (title != null && gen != null) result[title] = gen;
    }
    return result;
  } finally {
    db.close();
  }
};
