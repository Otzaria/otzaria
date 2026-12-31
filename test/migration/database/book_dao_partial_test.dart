import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/migration/database/daos/book_dao.dart';
import 'package:otzaria/migration/database/db_capabilities.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

/// `book_partial` דלילה נקראת עם הקטלוג; במסד בלי הטבלה אף ספר אינו חלקי.
void main() {
  sqlite3.Database open({List<int>? partialIds}) {
    final db = sqlite3.sqlite3.openInMemory();
    addTearDown(db.close);
    db.execute(
      'CREATE TABLE book (id INTEGER PRIMARY KEY, categoryId INTEGER NOT NULL, '
      'title TEXT NOT NULL, orderIndex INTEGER NOT NULL DEFAULT 999)',
    );
    db.execute(
      'INSERT INTO book (id, categoryId, title) VALUES '
      "(1, 7, 'חובות הלבבות'), (2, 7, 'מרפא לנפש')",
    );
    if (partialIds != null) {
      db.execute(
        'CREATE TABLE book_partial (bookId INTEGER PRIMARY KEY NOT NULL '
        'REFERENCES book(id) ON DELETE CASCADE)',
      );
      for (final id in partialIds) {
        db.execute('INSERT INTO book_partial VALUES ($id)');
      }
    }
    return db;
  }

  Map<int, Object?> partialById(sqlite3.Database db) => {
    for (final row in BookDao.selectBooksMinimal(
      db,
      DbCapabilities.probe(db),
      withStoredFileColumns: true,
    ))
      row['id'] as int: row['isPartial'],
  };

  test('מסד בלי הטבלה: אף ספר אינו חלקי', () {
    expect(partialById(open()), {1: 0, 2: 0});
  });

  test('טבלה ריקה: אף ספר אינו חלקי', () {
    expect(partialById(open(partialIds: [])), {1: 0, 2: 0});
  });

  test('רק הספר שבטבלה חלקי', () {
    expect(partialById(open(partialIds: [2])), {1: 0, 2: 1});
  });
}
