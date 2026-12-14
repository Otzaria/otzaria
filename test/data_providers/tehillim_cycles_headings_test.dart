import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:sqlite3/sqlite3.dart';

const _weekly = [
  (1, 'יום ראשון'),
  (30, 'יום שני'),
  (51, 'יום שלישי'),
  (73, 'יום רביעי'),
  (90, 'יום חמישי'),
  (107, 'יום שישי'),
  (120, 'יום שבת'),
];
const _books = [
  (1, 'ספר ראשון'),
  (42, 'ספר שני'),
  (73, 'ספר שלישי'),
  (90, 'ספר רביעי'),
  (107, 'ספר חמישי'),
];

void main() {
  for (final splitContent in [false, true]) {
    test('חלוקות תהלים השבועית ולספרים מעל כותרת הפרק ($splitContent)', () {
      final directory = Directory.systemTemp.createTempSync('tehillim_cycles');
      addTearDown(() => directory.deleteSync(recursive: true));
      final dbPath = '${directory.path}/library.db';
      final db = sqlite3.open(dbPath);
      try {
        db.execute('BEGIN');
        db.execute('CREATE TABLE book (id INTEGER PRIMARY KEY, title TEXT)');
        db.execute("INSERT INTO book VALUES (1, 'תהלים')");
        db.execute("INSERT INTO book VALUES (2, 'ילקוט שמעוני על נ\"ך')");
        db.execute(
          'CREATE TABLE line (id INTEGER PRIMARY KEY, bookId INTEGER, '
          'lineIndex INTEGER${splitContent ? '' : ', content TEXT'})',
        );
        if (splitContent) {
          db.execute('CREATE TABLE line_content (id INTEGER, content TEXT)');
        }
        db.execute(
          'INSERT INTO line VALUES (1000, 2, 0${splitContent ? '' : ', ?'})',
          splitContent ? const [] : ['פתיחת הספר'],
        );
        if (splitContent) {
          db.execute(
            "INSERT INTO line_content VALUES (1000, 'פתיחת הספר')",
          );
        }
        for (var chapter = 1; chapter <= 150; chapter++) {
          for (var offset = 0; offset < 2; offset++) {
            final index = (chapter - 1) * 2 + offset;
            final text = offset == 0
                ? '<h2>$chapter</h2>'
                : 'פסוק א בפרק $chapter';
            db.execute(
              'INSERT INTO line VALUES (?, 1, ?${splitContent ? '' : ', ?'})',
              [index + 1, index, if (!splitContent) text],
            );
            if (splitContent) {
              db.execute('INSERT INTO line_content VALUES (?, ?)', [
                index + 1,
                text,
              ]);
            }
          }
        }
        db.execute('CREATE TABLE tocText (id INTEGER PRIMARY KEY, text TEXT)');
        db.execute(
          'CREATE TABLE alt_toc_structure (id INTEGER, bookId INTEGER, key TEXT)',
        );
        db.execute(
          'CREATE TABLE alt_toc_entry (id INTEGER, structureId INTEGER, textId INTEGER, lineId INTEGER, level INTEGER, hasChildren INTEGER)',
        );
        db.execute("INSERT INTO tocText VALUES (1000, 'יהושע')");
        db.execute("INSERT INTO alt_toc_structure VALUES (3, 2, 'Book')");
        db.execute(
          'INSERT INTO alt_toc_entry VALUES (1000, 3, 1000, 1000, 0, 0)',
        );
        var id = 0;
        for (final (structure, key, entries) in [
          (1, 'Book', _books),
          (2, '7 Day Cycle', _weekly),
        ]) {
          db.execute('INSERT INTO alt_toc_structure VALUES (?, 1, ?)', [
            structure,
            key,
          ]);
          for (final (chapter, label) in entries) {
            id++;
            db.execute('INSERT INTO tocText VALUES (?, ?)', [id, label]);
            db.execute('INSERT INTO alt_toc_entry VALUES (?, ?, ?, ?, 0, 0)', [
              id,
              structure,
              id,
              chapter * 2,
            ]);
          }
        }
        db.execute('COMMIT');
      } finally {
        db.close();
      }

      final marks = DatabaseLibraryProvider.loadInlineSectionMarksForTesting(
        dbPath: dbPath,
        bookTitle: 'תהלים',
      );
      expect(marks.markers, isEmpty);
      final expected = <int, List<String>>{};
      for (final (chapter, label) in [..._books, ..._weekly]) {
        expected.putIfAbsent((chapter - 1) * 2, () => []).add(label);
      }
      expect(marks.headings.keys, unorderedEquals(expected.keys));
      for (final entry in expected.entries) {
        expect(
          marks.headings[entry.key]!.map((heading) => heading.label),
          unorderedEquals(entry.value),
        );
      }
      expect(
        DatabaseLibraryProvider.loadInlineSectionMarksForTesting(
          dbPath: dbPath,
          bookTitle: 'ילקוט שמעוני על נ"ך',
        ).headings,
        isEmpty,
      );
    });
  }
}
