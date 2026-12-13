import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:otzaria/data/data_providers/db_read_worker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('range reader keeps exact same-title same-category IDs across sequential loads', () async {
    final dir = await Directory.systemTemp.createTemp('daf-source-identity-');
    final file = '${dir.path}/source.db';
    final db = sqlite.sqlite3.open(file);
    try {
      for (final sql in [
        'CREATE TABLE category (id INTEGER PRIMARY KEY)',
        'CREATE TABLE book (id INTEGER PRIMARY KEY, title TEXT, categoryId INTEGER, fileType TEXT, orderIndex INTEGER)',
        'CREATE TABLE line (id INTEGER PRIMARY KEY, bookId INTEGER, lineIndex INTEGER, heRef TEXT)',
        'CREATE TABLE connection_type (id INTEGER PRIMARY KEY, name TEXT)',
        'CREATE TABLE link (id INTEGER PRIMARY KEY, sourceBookId INTEGER, sourceLineId INTEGER, targetLineId INTEGER, targetBookId INTEGER, connectionTypeId INTEGER)',
        "INSERT INTO book VALUES (1,'shared',7,'txt',1),(2,'shared',7,'txt',2),(3,'first target',8,'txt',1),(4,'second target',8,'txt',2)",
        "INSERT INTO line VALUES (10,1,0,'ref-a'),(20,2,0,'ref-b'),(30,3,0,'target-a'),(40,4,0,'target-b')",
        "INSERT INTO connection_type VALUES (1,'COMMENTARY')",
        'INSERT INTO link VALUES (1,1,10,30,3,1),(2,2,20,40,4,1)',
      ]) {
        db.execute(sql);
      }
      List<Map<String, dynamic>> load(int id, {int category = 7}) =>
          DatabaseLibraryProvider.loadBookLinksRowsInRangeForTesting(
            dbPath: file,
            title: 'shared',
            categoryId: category,
            fileType: 'txt',
            exactBookId: id,
            startLineIndex: 0,
            endLineIndex: 0,
          );
      expect(load(1).single['targetBookTitle'], 'first target');
      expect(load(2).single['targetBookTitle'], 'second target');
      expect(load(1).single['targetBookTitle'], 'first target');
      expect(() => load(2, category: 8), throwsStateError);
      expect(() => load(99), throwsStateError);
      expect(
        DatabaseLibraryProvider.loadBookLinksRowsInRangeForTesting(
          dbPath: file,
          title: 'shared',
          categoryId: 7,
          fileType: 'txt',
          startLineIndex: 0,
          endLineIndex: 0,
        ).single['targetBookTitle'],
        'first target',
      );
      for (final id in [1, 2, 1]) {
        final rows = await DbReadWorker.request('linksRange', {
          'dbPath': file,
          'title': 'shared',
          'categoryId': 7,
          'fileType': 'txt',
          'exactBookId': id,
          'startLineIndex': 0,
          'endLineIndex': 0,
        }) as List;
        expect(
          (rows.single as Map)['targetBookTitle'],
          id == 1 ? 'first target' : 'second target',
        );
      }
    } finally {
      DbReadWorker.disposeForTesting();
      db.close();
      await dir.delete(recursive: true);
    }
  });
}
