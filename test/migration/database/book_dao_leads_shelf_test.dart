import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/migration/database/daos/book_dao.dart';
import 'package:otzaria/migration/database/db_capabilities.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

/// `book.leadsShelf` (סכמה 8, #6232) נקרא לקטלוג, ובמסד ישן בלי העמודה — 0.
void main() {
  sqlite3.Database open({required bool withColumn}) {
    final db = sqlite3.sqlite3.openInMemory();
    db.execute(
      'CREATE TABLE book (id INTEGER PRIMARY KEY, categoryId INTEGER NOT NULL, '
      'title TEXT NOT NULL, orderIndex INTEGER NOT NULL DEFAULT 999'
      '${withColumn ? ', leadsShelf INTEGER NOT NULL DEFAULT 0' : ''})',
    );
    db.execute(
      'INSERT INTO book (id, categoryId, title) VALUES '
      "(1, 7, 'חובות הלבבות'), (2, 7, 'מרפא לנפש')",
    );
    if (withColumn) db.execute('UPDATE book SET leadsShelf = 1 WHERE id = 1');
    addTearDown(db.close);
    return db;
  }

  Map<int, Object?> leadsById(
    sqlite3.Database db, {
    bool withFileColumns = false,
  }) => {
    for (final row in BookDao.selectBooksMinimal(
      db,
      DbCapabilities.probe(db),
      withFileColumns: withFileColumns,
      withStoredFileColumns: !withFileColumns,
    ))
      row['id'] as int: row['leadsShelf'],
  };

  for (final withFileColumns in [false, true]) {
    test('מסד בלי העמודה: 0 לכל ספר (withFileColumns=$withFileColumns)', () {
      final db = open(withColumn: false);
      expect(leadsById(db, withFileColumns: withFileColumns), {1: 0, 2: 0});
    });

    test('מסד עם העמודה: הערך מהמסד (withFileColumns=$withFileColumns)', () {
      final db = open(withColumn: true);
      expect(leadsById(db, withFileColumns: withFileColumns), {1: 1, 2: 0});
    });
  }
}
