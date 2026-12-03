import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;
import 'package:otzaria/tools/shamor_zachor/models/book_model.dart';
import 'package:otzaria/tools/shamor_zachor/services/mishnah_tracking_catalog.dart';
import 'package:otzaria/tools/shamor_zachor/services/shamor_zachor_bootstrap_worker.dart';

import 'helpers/mishnah_tracking_fixture.dart';

List<Map<String, dynamic>> _rows() {
  const letters = ['א', 'ב', 'ג', 'ד', 'ה'];
  return [
    for (var index = 0; index < 5; index++)
      {
        'id': 101 + index,
        'bookId': 42,
        'lineIndex': index + 2,
        'heRef': 'משנה ברכות, א, ${letters[index]}',
      },
    for (var index = 0; index < 3; index++)
      {
        'id': 201 + index,
        'bookId': 42,
        'lineIndex': index + 8,
        'heRef': 'משנה ברכות, ב, ${letters[index]}',
      },
  ];
}

Map<String, dynamic> _book({
  int sourceId = 2,
  int isBaseBook = 1,
  int isPersonal = 0,
  String reference = 'משנה ברכות',
}) => {
  'id': 42,
  'sourceId': sourceId,
  'isBaseBook': isBaseBook,
  'isPersonal': isPersonal,
  'heRef': reference,
};

Map<String, dynamic>? _build(
  List<Map<String, dynamic>> rows, {
  List<BookSection>? sections,
}) => buildMishnahTrackingCatalog(
  bookId: 42,
  bookReference: 'משנה ברכות',
  chapters: sections ?? mishnahBookFixture().sections!,
  lines: rows,
);

void _createDatabase(sqlite3.Database db, {bool withMetadata = true}) {
  db
    ..execute(
      'CREATE TABLE category (id INTEGER PRIMARY KEY, parentId INTEGER, '
      'title TEXT, level INTEGER, orderIndex INTEGER)',
    )
    ..execute('CREATE TABLE source (id INTEGER PRIMARY KEY, name TEXT)')
    ..execute(
      'CREATE TABLE book (id INTEGER PRIMARY KEY, categoryId INTEGER, '
      'title TEXT, totalLines INTEGER, isBaseBook INTEGER, '
      'orderIndex INTEGER, fileType TEXT'
      '${withMetadata ? ', heRef TEXT, sourceId INTEGER, isPersonal INTEGER' : ''})',
    )
    ..execute(
      'CREATE TABLE line (id INTEGER PRIMARY KEY, bookId INTEGER, '
      'lineIndex INTEGER, heRef TEXT)',
    )
    ..execute('CREATE TABLE tocText (id INTEGER PRIMARY KEY, text TEXT)')
    ..execute(
      'CREATE TABLE tocEntry (id INTEGER PRIMARY KEY, bookId INTEGER, '
      'parentId INTEGER, textId INTEGER, level INTEGER, lineId INTEGER, '
      'lineIndex INTEGER, isLastChild INTEGER, hasChildren INTEGER)',
    )
    ..execute("INSERT INTO category VALUES (3, NULL, 'משנה', 0, 1)")
    ..execute("INSERT INTO source VALUES (2, 'Sefaria')")
    ..execute(
      'INSERT INTO book (id, categoryId, title, totalLines, isBaseBook, '
      'orderIndex, fileType) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [42, 3, 'משנה ברכות', 11, 1, 1, 'txt'],
    );
  if (withMetadata) {
    db.execute('UPDATE book SET heRef = ?, sourceId = 2, isPersonal = 0', [
      'משנה ברכות',
    ]);
  }
  for (final heading in [(100, 0), (110, 1), (210, 7)]) {
    db.execute('INSERT INTO line VALUES (?, 42, ?, NULL)', [
      heading.$1,
      heading.$2,
    ]);
  }
  for (final row in _rows()) {
    db.execute('INSERT INTO line VALUES (?, ?, ?, ?)', [
      row['id'],
      row['bookId'],
      row['lineIndex'],
      row['heRef'],
    ]);
  }
  for (final text in [(30, 'משנה ברכות'), (10, 'פרק א'), (20, 'פרק ב')]) {
    db.execute('INSERT INTO tocText VALUES (?, ?)', [text.$1, text.$2]);
  }
  db
    ..execute('INSERT INTO tocEntry VALUES (30, 42, NULL, 30, 0, 100, 0, 1, 1)')
    ..execute('INSERT INTO tocEntry VALUES (10, 42, 30, 10, 1, 110, 1, 0, 0)')
    ..execute('INSERT INTO tocEntry VALUES (20, 42, 30, 20, 1, 210, 7, 1, 0)');
}

void main() {
  test(
    'nested TOC uses the same DFS chapters without changing their indices',
    () {
      final book = mishnahBookFixture();
      final before = jsonEncode(book.sections!.map((s) => s.toJson()).toList());
      final catalog = _build(_rows())!;
      final sections = (catalog['sections'] as List)
          .map(
            (section) => BookSection.fromJson(
              Map<String, dynamic>.from(section as Map),
            ),
          )
          .toList();
      expect(book.learnableItems.map((item) => item.sectionId), [
        'chapter:א',
        'chapter:ב',
      ]);
      expect(sections.map((section) => section.children.length), [5, 3]);
      expect(sections.first.children.map((section) => section.title), [
        'משנה א',
        'משנה ב',
        'משנה ג',
        'משנה ד',
        'משנה ה',
      ]);
      expect(sections.first.children.map((section) => section.id), [
        'mishnah:101',
        'mishnah:102',
        'mishnah:103',
        'mishnah:104',
        'mishnah:105',
      ]);
      expect(sections.last.children.last.startPage, 10);
      expect(catalog['source'], jsonEncode([42, 'Sefaria', 'משנה ברכות']));
      expect(catalog['references'], book.mishnahUnitReferences);
      expect(
        jsonEncode(book.sections!.map((s) => s.toJson()).toList()),
        before,
      );
    },
  );

  test('flat and nested chapter trees produce the same optional catalog', () {
    expect(
      _build(_rows(), sections: mishnahBookFixture(nested: false).sections),
      _build(_rows()),
    );
  });

  final invalidRows = <String, void Function(List<Map<String, dynamic>>)>{
    'foreign book ID': (rows) => rows[0]['bookId'] = 43,
    'non-positive line ID': (rows) => rows[0]['id'] = 0,
    'duplicate line ID': (rows) => rows[1]['id'] = rows[0]['id'],
    'duplicate line index': (rows) =>
        rows[1]['lineIndex'] = rows[0]['lineIndex'],
    'another book reference': (rows) => rows[0]['heRef'] = 'משנה שבת, א, א',
    'missing Mishnah number': (rows) => rows[0]['heRef'] = 'משנה ברכות, א',
    'missing first Mishnah': (rows) => rows.removeAt(0),
    'number gap': (rows) => rows[1]['heRef'] = 'משנה ברכות, א, ג',
    'unknown chapter': (rows) => rows[0]['heRef'] = 'משנה ברכות, ג, א',
    'chapter outside its TOC range': (rows) =>
        rows[4]['heRef'] = 'משנה ברכות, ב, א',
    'uncovered chapter': (rows) => rows.removeRange(5, 8),
    'noncanonical number': (rows) => rows[0]['heRef'] = 'משנה ברכות, 1, 1',
  };
  for (final entry in invalidRows.entries) {
    test('ambiguous catalog is rejected: ${entry.key}', () {
      final rows = _rows();
      entry.value(rows);
      expect(_build(rows), isNull);
    });
  }

  test('SQLite catalog ignores structural headings and leaves the database unchanged', () {
    final db = sqlite3.sqlite3.openInMemory();
    try {
      _createDatabase(db);
      final before = db
          .select('SELECT * FROM line ORDER BY id')
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
      final catalog = loadMishnahTrackingCatalog(
        db,
        _book(),
        mishnahBookFixture().sections!,
      )!;
      expect((catalog['references'] as Map), hasLength(8));
      expect(
        (catalog['references'] as Map).keys,
        isNot(contains('mishnah:110')),
      );
      expect(
        db
            .select('SELECT * FROM line ORDER BY id')
            .map((row) => Map<String, dynamic>.from(row))
            .toList(),
        before,
      );
      expect(db.select('SELECT * FROM tocEntry'), hasLength(3));
    } finally {
      db.close();
    }
  });

  test('a non-heading without a reference prevents a partial catalog', () {
    final db = sqlite3.sqlite3.openInMemory();
    addTearDown(db.close);
    _createDatabase(db);
    db.execute('UPDATE line SET heRef = NULL WHERE id = 105');
    expect(
      loadMishnahTrackingCatalog(db, _book(), mishnahBookFixture().sections!),
      isNull,
    );
  });

  test('source, ownership, and book reference must all be verified', () {
    final db = sqlite3.sqlite3.openInMemory();
    try {
      _createDatabase(db);
      final chapters = mishnahBookFixture().sections!;
      expect(
        loadMishnahTrackingCatalog(db, _book(isBaseBook: 0), chapters),
        isNull,
      );
      expect(
        loadMishnahTrackingCatalog(db, _book(isPersonal: 1), chapters),
        isNull,
      );
      expect(
        loadMishnahTrackingCatalog(db, _book(sourceId: 9), chapters),
        isNull,
      );
      expect(
        loadMishnahTrackingCatalog(db, _book(reference: 'ברכות'), chapters),
        isNull,
      );
      db.execute("UPDATE source SET name = 'Another source'");
      expect(loadMishnahTrackingCatalog(db, _book(), chapters), isNull);
    } finally {
      db.close();
    }
  });

  test(
    'missing source or line metadata keeps ordinary chapter tracking available',
    () {
      for (final schema in [
        'CREATE TABLE line (id INTEGER, bookId INTEGER, lineIndex INTEGER)',
        'CREATE TABLE source (id INTEGER, name TEXT)',
      ]) {
        final db = sqlite3.sqlite3.openInMemory();
        try {
          db.execute(schema);
          expect(
            loadMishnahTrackingCatalog(
              db,
              _book(),
              mishnahBookFixture().sections!,
            ),
            isNull,
          );
        } finally {
          db.close();
        }
      }
    },
  );

  for (final withMetadata in [false, true]) {
    test(
      'worker keeps original TOC and transfers verified catalog: $withMetadata',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'mishnah_worker_',
        );
        final path = '${directory.path}/seforim.db';
        try {
          final db = sqlite3.sqlite3.open(path);
          try {
            _createDatabase(db, withMetadata: withMetadata);
          } finally {
            db.close();
          }
          final result = await ShamorZachorBootstrapWorker.loadCategoryTree(
            dbPath: path,
            trackedBookIds: const [],
          );
          final category = (result['categories'] as List).single as Map;
          final book = (category['books'] as Map)['משנה ברכות'] as Map;
          final roots = (book['sections'] as List)
              .map(
                (json) => BookSection.fromJson(
                  Map<String, dynamic>.from(json as Map),
                ),
              )
              .toList();
          expect(roots.single.title, 'משנה ברכות');
          expect(roots.single.children.map((child) => child.title), [
            'פרק א',
            'פרק ב',
          ]);
          expect(book.containsKey('mishnahCatalog'), withMetadata);
          if (withMetadata) {
            final catalog = book['mishnahCatalog'] as Map;
            expect((catalog['references'] as Map), hasLength(8));
            expect(
              (catalog['sections'] as List).map(
                (section) => (section['children'] as List).length,
              ),
              [5, 3],
            );
          }
        } finally {
          await directory.delete(recursive: true);
        }
      },
    );
  }
}
