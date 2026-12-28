import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/link_visibility_sql.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/db_capabilities.dart';
import 'package:otzaria/migration/database/query_loader.dart';
import 'package:otzaria/migration/database/untrusted_database.dart';
import 'package:path/path.dart' as path;

const _baseBook = 1;
const _commentaryA = 2;
const _commentaryB = 3;
const _otherBook = 4;
const _linesPerBook = 40;

int _lineId(int bookId, int lineIndex) => bookId * 1000 + lineIndex;

/// צורת האינדקסים על link: של seforim.db, או רק המורכבים שמומלצים למסד מצורף
/// (docs/personal_databases.md). בשתיהן בלי sqlite_stat1.
/// bare: מסד מצורף בלי שום אינדקס על link.
enum _Shape {
  seforim,
  // seforim.db בלי idx_link_source_line: רק האינדקס המורכב מכסה את sourceLineId,
  // ובלי סטטיסטיקה המתכנן נמשך ל-idx_link_source_book.
  seforimTargetOrder,
  attached,
  bare,
}

const _officialShapes = {_Shape.seforim, _Shape.seforimTargetOrder};

const _seforimLinkIndexes = '''
    CREATE INDEX idx_link_source_line ON link(sourceLineId);
$_seforimTargetOrderLinkIndexes''';

const _seforimTargetOrderLinkIndexes = '''
    ALTER TABLE link ADD COLUMN targetLineIndex INTEGER NOT NULL DEFAULT 0;
    ALTER TABLE link ADD COLUMN targetBookOrderIndex INTEGER NOT NULL DEFAULT 0;
    CREATE INDEX idx_link_source_book ON link(sourceBookId);
    CREATE INDEX idx_link_source_targetorder
      ON link(sourceLineId, targetBookOrderIndex, targetLineIndex);
    CREATE INDEX idx_link_target_book ON link(targetBookId);
    CREATE INDEX idx_link_target_line ON link(targetLineId);
    CREATE INDEX idx_link_type ON link(connectionTypeId);
    CREATE INDEX idx_link_type_source_line ON link(connectionTypeId, sourceLineId);
    CREATE INDEX idx_link_type_target_line ON link(connectionTypeId, targetLineId);
''';

const _attachedLinkIndexes = '''
    CREATE INDEX idx_link_source ON link(sourceBookId, sourceLineId);
    CREATE INDEX idx_link_target ON link(targetBookId, targetLineId);
''';

void _buildFixture(sqlite3.Database db, _Shape shape) {
  db.execute('''
    CREATE TABLE book (id INTEGER PRIMARY KEY, title TEXT, categoryId INTEGER,
      fileType TEXT, orderIndex INTEGER);
    CREATE TABLE line (id INTEGER PRIMARY KEY, bookId INTEGER NOT NULL,
      lineIndex INTEGER NOT NULL, heRef TEXT);
    CREATE INDEX idx_line_book_index ON line(bookId, lineIndex);
    CREATE TABLE connection_type (id INTEGER PRIMARY KEY, name TEXT);
    CREATE TABLE link (id INTEGER PRIMARY KEY, sourceBookId INTEGER NOT NULL,
      targetBookId INTEGER NOT NULL, sourceLineId INTEGER NOT NULL,
      targetLineId INTEGER NOT NULL, connectionTypeId INTEGER NOT NULL);
    CREATE TABLE link_anchor (linkId INTEGER, side INTEGER, charStart INTEGER,
      charEnd INTEGER, label TEXT, PRIMARY KEY (linkId, side, charStart));
    CREATE TABLE link_range (linkId INTEGER, side INTEGER, endLineId INTEGER,
      endLineIndex INTEGER, PRIMARY KEY (linkId, side));
    CREATE TABLE link_coverage (lineId INTEGER, linkId INTEGER, side INTEGER,
      PRIMARY KEY (lineId, linkId, side));
    CREATE TABLE link_suppressed_side (linkId INTEGER NOT NULL,
      side INTEGER NOT NULL, reasonMask INTEGER NOT NULL,
      PRIMARY KEY (linkId, side));
    CREATE TABLE author (id INTEGER PRIMARY KEY, name TEXT);
    CREATE TABLE book_author (bookId INTEGER, authorId INTEGER);
  ''');
  switch (shape) {
    case _Shape.seforim:
      db.execute(_seforimLinkIndexes);
    case _Shape.seforimTargetOrder:
      db.execute(_seforimTargetOrderLinkIndexes);
    case _Shape.attached:
      db.execute(_attachedLinkIndexes);
    case _Shape.bare:
      break;
  }
  final books = {
    _baseBook: 'base',
    _commentaryA: 'commentary-a',
    _commentaryB: 'commentary-b',
    _otherBook: 'other',
  };
  for (final MapEntry(key: id, value: title) in books.entries) {
    db.execute('INSERT INTO book VALUES (?, ?, 7, ?, ?)', [
      id,
      title,
      'txt',
      id,
    ]);
    for (var i = 0; i < _linesPerBook; i++) {
      db.execute('INSERT INTO line VALUES (?, ?, ?, ?)', [
        _lineId(id, i),
        id,
        i,
        '$title $i',
      ]);
    }
  }
  db.execute("INSERT INTO author VALUES (1, 'author-a')");
  db.execute('INSERT INTO book_author VALUES (?, 1)', [_commentaryA]);
  db.execute('''
    INSERT INTO connection_type VALUES
      (1, 'COMMENTARY'), (2, 'TARGUM'), (3, 'REFERENCE'), (4, 'QUOTATION')
  ''');

  var linkId = 0;
  var seed = 17;
  int next(int bound) {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    return seed % bound;
  }

  void link(int sb, int si, int tb, int ti, int type) {
    linkId++;
    db.execute(
      'INSERT INTO link (id, sourceBookId, targetBookId, sourceLineId, '
      'targetLineId, connectionTypeId) VALUES (?, ?, ?, ?, ?, ?)',
      [
        linkId,
        sb,
        tb,
        _lineId(sb, si),
        _lineId(tb, ti),
        type,
      ],
    );
    if (next(4) == 0) {
      db.execute('INSERT INTO link_anchor VALUES (?, ?, ?, ?, ?)', [
        linkId,
        next(2),
        next(20),
        20 + next(20),
        'l$linkId',
      ]);
    }
    if (next(9) == 0) {
      db.execute('INSERT INTO link_suppressed_side VALUES (?, ?, 1)', [
        linkId,
        next(2),
      ]);
    }
  }

  // השורות הגבוהות של ספר הבסיס נשארות בלי קישור, כדי שהמקסימום יהיה נמוך מהסוף.
  for (var i = 0; i < _linesPerBook - 6; i++) {
    link(_baseBook, i, _commentaryA, next(_linesPerBook), 1 + next(2));
    if (next(2) == 0) {
      link(_baseBook, i, _commentaryB, next(_linesPerBook), 1);
    }
    link(_otherBook, next(_linesPerBook), _baseBook, i, 3 + next(2));
  }
  // הפניות בתוך אותו ספר, וקישור-טווח שמכסה שורות בספר המפרש (side=1).
  link(_commentaryA, 3, _commentaryA, 9, 3);
  link(_commentaryA, 12, _commentaryA, 12, 3);
  link(_baseBook, 5, _commentaryA, 20, 1);
  db.execute('INSERT INTO link_range VALUES (?, 1, ?, 23)', [
    linkId,
    _lineId(_commentaryA, 23),
  ]);
  for (var i = 21; i <= 23; i++) {
    db.execute('INSERT INTO link_coverage VALUES (?, ?, 1)', [
      _lineId(_commentaryA, i),
      linkId,
    ]);
  }
  if (_officialShapes.contains(shape)) {
    db.execute('''
      UPDATE link SET
        targetLineIndex = (SELECT lineIndex FROM line WHERE id = targetLineId),
        targetBookOrderIndex = (SELECT orderIndex FROM book WHERE id = targetBookId)
    ''');
  }
}

/// העמודות שרק חלק מהשאילתות בוחרות (מזהי שורות, provenance) אינן בהשוואה.
List<String> _canonical(Iterable<Map<String, dynamic>> rows) =>
    rows
        .map(
          (row) => jsonEncode({
            for (final e in row.entries)
              if (!const {
                'sourceLineId',
                'targetLineId',
                'baseProvenance',
              }.contains(e.key))
                e.key: e.value,
          }),
        )
        .toList()
      ..sort();

String _plan(sqlite3.Database db, String sql, List<Object?> params) => db
    .select('EXPLAIN QUERY PLAN $sql', params)
    .map((r) => r['detail'])
    .join('\n');

/// אין סריקה מלאה של link, ואין חיפוש לפי ספר בלבד (כל קישורי הספר לכל שורה).
void _expectNoLinkScan(String plan, {required String reason}) {
  expect(plan, isNot(matches(RegExp(r'\bSCAN l\b'))), reason: reason);
  expect(plan, isNot(contains('idx_link_source_book')), reason: reason);
  expect(plan, isNot(contains('idx_link_target_book')), reason: reason);
}

String _breadcrumbSql(String join) =>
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
    'SELECT t.text FROM chain c $join tocText t ON t.id = c.textId '
    'WHERE c.level > 0 ORDER BY c.level';

/// ספר אחד עם עץ כותרות בשלוש רמות, בתוך tocText גדול משל ספרים אחרים.
void _buildTocFixture(sqlite3.Database db) {
  db.execute('''
    CREATE TABLE line (id INTEGER PRIMARY KEY, bookId INTEGER NOT NULL,
      lineIndex INTEGER NOT NULL);
    CREATE INDEX idx_line_book_index ON line(bookId, lineIndex);
    CREATE TABLE tocText (id INTEGER PRIMARY KEY, text TEXT NOT NULL UNIQUE);
    CREATE INDEX idx_toc_text ON tocText(text);
    CREATE TABLE tocEntry (id INTEGER PRIMARY KEY, bookId INTEGER NOT NULL,
      parentId INTEGER, textId INTEGER NOT NULL, level INTEGER NOT NULL);
    CREATE INDEX idx_toc_book ON tocEntry(bookId);
    CREATE TABLE line_toc (lineId INTEGER PRIMARY KEY,
      tocEntryId INTEGER NOT NULL);
    CREATE INDEX idx_linetoc_toc ON line_toc(tocEntryId);
  ''');
  for (var i = 1; i <= 500; i++) {
    db.execute('INSERT INTO tocText VALUES (?, ?)', [i, 'toc $i']);
  }
  db.execute('INSERT INTO tocEntry VALUES (1, 1, NULL, 400, 0)');
  var entryId = 1;
  for (var chapter = 0; chapter < 4; chapter++) {
    final chapterId = ++entryId;
    db.execute('INSERT INTO tocEntry VALUES (?, 1, 1, ?, 1)', [
      chapterId,
      10 + chapter,
    ]);
    for (var section = 0; section < 3; section++) {
      final sectionId = ++entryId;
      db.execute('INSERT INTO tocEntry VALUES (?, 1, ?, ?, 2)', [
        sectionId,
        chapterId,
        100 + chapter * 3 + section,
      ]);
      for (var k = 0; k < 2; k++) {
        final lineIndex = (chapter * 3 + section) * 2 + k;
        db.execute('INSERT INTO line VALUES (?, 1, ?)', [
          lineIndex + 1,
          lineIndex,
        ]);
        db.execute('INSERT INTO line_toc VALUES (?, ?)', [
          lineIndex + 1,
          k == 0 ? sectionId : chapterId,
        ]);
      }
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  final paths = <_Shape, String>{};
  final dbs = <_Shape, sqlite3.Database>{};

  setUpAll(() async {
    await QueryLoader.initialize();
    tempDir = await Directory.systemTemp.createTemp('link_range_queries');
    for (final shape in _Shape.values) {
      final dbFile = path.join(tempDir.path, '${shape.name}.db');
      final db = sqlite3.sqlite3.open(dbFile);
      _buildFixture(db, shape);
      paths[shape] = dbFile;
      dbs[shape] = db;
    }
  });

  tearDownAll(() async {
    for (final db in dbs.values) {
      db.close();
    }
    await tempDir.delete(recursive: true);
  });

  String linkQuery(sqlite3.Database db, String name) {
    final capabilities = DbCapabilities.probe(db);
    return capabilities
        .adaptBookQuery(QueryLoader.loadQueries('LinkQueries.sq')[name]!)
        .replaceFirst(
          linkVisibilityFilterMarker,
          suppressedSideFilter(true, displayedSide: 0),
        );
  }

  const windows = [(0, 0), (0, 9), (3, 17), (18, 25), (30, 39), (0, 39)];

  test('שאילתת ציוני פתיחה תואמת לקישורים בכל סוגי המסדים', () {
    for (final shape in _Shape.values) {
      final official = _officialShapes.contains(shape);
      for (final title in ['base', 'commentary-a', 'commentary-b', 'other']) {
        for (final (start, end) in windows) {
          List<Map<String, dynamic>> read({required bool anchorLinesOnly}) =>
              DatabaseLibraryProvider.loadBookLinksRowsInRangeForTesting(
                dbPath: paths[shape]!,
                untrusted: !official,
                official: official,
                title: title,
                categoryId: 7,
                fileType: 'txt',
                startLineIndex: start,
                endLineIndex: end,
                anchorLinesOnly: anchorLinesOnly,
              );

          expect(
            read(anchorLinesOnly: true)
                .map((row) => row['sourceLineIndex'])
                .toSet(),
            {
              for (final row in read(anchorLinesOnly: false))
                if (row['anchorCharStart'] != null) row['sourceLineIndex'],
            },
            reason: '${shape.name}: $title [$start, $end]',
          );
        }
      }
    }
  });

  test('שאילתת ציוני הפתיחה תומכת במסד ישן ובמסד בלי טבלת עוגנים', () {
    final dbPath = path.join(tempDir.path, 'old-anchors.db');
    final db = sqlite3.sqlite3.open(dbPath);
    addTearDown(db.close);
    _buildFixture(db, _Shape.seforimTargetOrder);
    db.execute('''
      DELETE FROM link_anchor;
      DELETE FROM link_range;
      DELETE FROM link_coverage;
      DELETE FROM link;
      DROP TABLE link_suppressed_side;
      INSERT INTO link (id, sourceBookId, targetBookId, sourceLineId, targetLineId, connectionTypeId)
        VALUES (1, 2, 1, 2000, 1001, 1), (2, 3, 1, 3000, 1002, 3),
               (3, 1, 2, 1003, 2001, 1);
      INSERT INTO link_anchor VALUES (1, 1, 0, 1, 'א'), (2, 1, 0, 1, 'ב'), (3, 0, 0, 1, 'ג');
      INSERT INTO link_range VALUES (3, 0, 1004, 4);
      INSERT INTO link_coverage VALUES (1004, 3, 0);
    ''');
    Set<int> read() =>
        DatabaseLibraryProvider.loadBookLinksRowsInRangeForTesting(
          dbPath: dbPath,
          official: true,
          title: 'base',
          categoryId: 7,
          fileType: 'txt',
          startLineIndex: 0,
          endLineIndex: 5,
          anchorLinesOnly: true,
        ).map((row) => row['sourceLineIndex'] as int).toSet();

    expect(read(), {1, 3});
    db.execute('DROP TABLE link_anchor');
    expect(read(), isEmpty);
  });

  test('הקישורים הנכנסים לחלון נקראים לפי סוג במסד הרשמי, בלי LINKER', () {
    // LINKER הוא רוב הקישורים הנכנסים במסד האמיתי (26,705 מ-31,431 בבראשית
    // 0-215), ושתי השאילתות ההפוכות אינן מחזירות אותו לעולם.
    final db = sqlite3.sqlite3.openInMemory();
    addTearDown(db.close);
    _buildFixture(db, _Shape.seforim);
    final capabilities = DbCapabilities.probe(db);
    for (final anchorLinesOnly in [true, false]) {
      final statements = <String>[];
      db.trace = sqlite3.SqliteTraceCallback(
        (event) {
          if (event is sqlite3.SqliteTraceStatement) statements.add(event.sql!);
          return 0;
        },
        row: false,
        profile: false,
      );
      final rows = runRangeRequestOnConnection(
        'linksRange',
        {
          'dbPath': 'unused',
          'title': 'base',
          'categoryId': 7,
          'fileType': 'txt',
          'startLineIndex': 0,
          'endLineIndex': _linesPerBook - 1,
          'targetBookTitles': null,
          'anchorLinesOnly': anchorLinesOnly,
        },
        (db: db, capabilities: capabilities),
      ) as List;
      db.trace = null;
      expect(rows, isNotEmpty);

      final plans = [
        for (final sql in statements)
          _plan(db, sql, List.filled('?'.allMatches(sql).length, 0)),
      ].join('\n');
      expect(
        plans,
        isNot(contains('idx_link_target_line')),
        reason: 'anchorLinesOnly=$anchorLinesOnly',
      );
      expect(
        plans,
        contains(
          'idx_link_type_target_line (connectionTypeId=? AND targetLineId=?)',
        ),
        reason: 'anchorLinesOnly=$anchorLinesOnly',
      );
    }
  });

  test('סדר הקישורים ההפוכים נשמר לפני חיתוך התוצאות בתוסף', () {
    final db = sqlite3.sqlite3.openInMemory();
    addTearDown(db.close);
    _buildFixture(db, _Shape.seforim);
    db.execute('''
      DELETE FROM link_coverage;
      DELETE FROM link_suppressed_side;
      DELETE FROM link;
      INSERT INTO link (id, sourceBookId, targetBookId, sourceLineId,
        targetLineId, connectionTypeId) VALUES
        (1, 4, 1, 4000, 1004, 3),
        (2, 4, 1, 4001, 1005, 4),
        (3, 4, 1, 4002, 1005, 3);
      INSERT INTO link_coverage VALUES (1005, 1, 1);
    ''');
    final rows = (runRangeRequestOnConnection(
      'linksRange',
      {
        'dbPath': 'unused',
        'title': 'base',
        'categoryId': 7,
        'fileType': 'txt',
        'startLineIndex': 5,
        'endLineIndex': 5,
      },
      (db: db, capabilities: DbCapabilities.probe(db)),
    ) as List).cast<Map<String, dynamic>>();

    expect(rows.map((row) => row['targetLineIndex']), [1, 2, 0]);
  });

  test('inverse anchors are read only after visibility and type filtering', () {
    final db = sqlite3.sqlite3.openInMemory();
    addTearDown(db.close);
    _buildFixture(db, _Shape.seforim);
    db.execute('''
      DELETE FROM link_anchor;
      DELETE FROM link_range;
      DELETE FROM link_coverage;
      DELETE FROM link_suppressed_side;
      DELETE FROM link;
      INSERT INTO connection_type VALUES (5, 'LINKER');
      INSERT INTO link (id, sourceBookId, targetBookId, sourceLineId,
        targetLineId, connectionTypeId) VALUES
        (10001, 4, 1, 4000, 1005, 1),
        (10002, 4, 1, 4001, 1005, 5),
        (10003, 4, 1, 4002, 1005, 3);
      INSERT INTO link_suppressed_side VALUES (10003, 1, 1);
      INSERT INTO link_anchor VALUES
        (10001, 1, 2, 4, 'visible'),
        (10001, 0, 3, 5, 'linked'),
        (10002, 1, 6, 8, 'linker'),
        (10003, 1, 9, 11, 'suppressed');
    ''');
    final capabilities = DbCapabilities.probe(db);
    final observed = <int>[];
    db.createFunction(
      functionName: 'observe_anchor',
      argumentCount: const sqlite3.AllowedArgumentCount(2),
      directOnly: false,
      function: (args) {
        observed.add(args[0] as int);
        return args[1];
      },
    );
    db.execute('''
      ALTER TABLE link_anchor RENAME TO stored_anchors;
      CREATE VIEW link_anchor AS SELECT linkId, side,
        observe_anchor(linkId, charStart) AS charStart, charEnd, label
        FROM stored_anchors;
    ''');
    final rows = (runRangeRequestOnConnection(
      'linksRange',
      {
        'dbPath': 'unused',
        'title': 'base',
        'categoryId': 7,
        'fileType': 'txt',
        'startLineIndex': 5,
        'endLineIndex': 5,
        'targetBookTitles': null,
      },
      (db: db, capabilities: capabilities),
    ) as List).cast<Map<String, dynamic>>();
    expect(rows, hasLength(1));
    expect(rows.single['anchorCharStart'], 2);
    expect(rows.single['anchorCharEnd'], 4);
    expect(rows.single['anchorLabel'], 'visible');
    expect(rows.single['anchorLinkedCharStart'], 3);
    expect(rows.single['anchorLinkedCharEnd'], 5);
    expect(observed, isNotEmpty);
    expect(observed.toSet(), {10001});
  });

  for (final shape in _Shape.values) {
    final untrusted = !_officialShapes.contains(shape);

    test(
      '${shape.name}: חלון הקישורים זהה לסינון הספר המלא, רשמי ולא רשמי',
      () {
        for (final title in ['commentary-a', 'commentary-b', 'base']) {
          final all = DatabaseLibraryProvider.loadBookLinksRowsForTesting(
            dbPath: paths[shape]!,
            untrusted: untrusted,
            title: title,
            categoryId: 7,
            fileType: 'txt',
          );
          for (final official in [true, false]) {
            for (final (start, end) in windows) {
              final ranged =
                  DatabaseLibraryProvider.loadBookLinksRowsInRangeForTesting(
                    dbPath: paths[shape]!,
                    untrusted: untrusted,
                    official: official,
                    title: title,
                    categoryId: 7,
                    fileType: 'txt',
                    startLineIndex: start,
                    endLineIndex: end,
                  );
              final expected = all.where((r) {
                final index = r['sourceLineIndex'] as int;
                return index >= start && index <= end;
              });
              expect(
                _canonical(ranged),
                _canonical(expected),
                reason: '$title [$start, $end] official=$official',
              );
            }
          }
        }
      },
    );

    test(
      '${shape.name}: שאילתות המפרשים הרשמיות מחזירות כמו המקוריות',
      () async {
        final db = dbs[shape]!;
        for (final name in [
          'selectCommentatorsByLineRange',
          'selectCommentaryLinksByLineRange',
        ]) {
          expect(linkQuery(db, name), isNot(contains('CROSS JOIN')));
          expect(linkQuery(db, '${name}Official'), contains('CROSS JOIN'));
        }
        for (final (start, end) in windows) {
          final exact = start + 1;
          final rangeParams = [_baseBook, start, end + 1];
          final linkParams = [exact, _baseBook, start, end + 1, _commentaryB];
          final commentators = db.select(
            linkQuery(db, 'selectCommentatorsByLineRange'),
            rangeParams,
          );
          expect(commentators, isNotEmpty);
          expect(
            _canonical(
              db.select(
                linkQuery(db, 'selectCommentatorsByLineRangeOfficial'),
                rangeParams,
              ),
            ),
            _canonical(commentators),
          );
          expect(
            _canonical(
              db.select(
                linkQuery(db, 'selectCommentaryLinksByLineRangeOfficial'),
                linkParams,
              ),
            ),
            _canonical(
              db.select(
                linkQuery(db, 'selectCommentaryLinksByLineRange'),
                linkParams,
              ),
            ),
          );
        }

        Future<List<String>> viaDao({required bool official}) async {
          final database = _officialShapes.contains(shape)
              ? MyDatabase.withPath(
                  paths[shape]!,
                  readOnly: true,
                  official: official,
                )
              : MyDatabase.untrusted(paths[shape]!);
          try {
            await database.database;
            return _canonical([
              ...await database.linkDao.selectCommentatorsByLineRange(
                _baseBook,
                0,
                40,
              ),
              ...await database.linkDao.selectCommentaryLinksByLineRange(
                _baseBook,
                0,
                40,
                _commentaryB,
                1,
              ),
            ]);
          } finally {
            database.close();
          }
        }

        expect(await viaDao(official: true), await viaDao(official: false));
      },
    );

    test('${shape.name}: שורת המקור האחרונה עם קישור שווה ל-MAX', () {
      final db = dbs[shape]!;
      for (final official in [true, false]) {
        for (final (bookId, title) in [
          (_baseBook, 'base'),
          (_commentaryA, 'commentary-a'),
          (_commentaryB, 'commentary-b'),
        ]) {
          final expected = db.select(
            'SELECT MAX(sl.lineIndex) AS m FROM link l '
            'JOIN line sl ON sl.id = l.sourceLineId WHERE l.sourceBookId = ?',
            [bookId],
          ).first['m'];
          final summary =
              DatabaseLibraryProvider.loadBookLinkTargetsSummaryRowsForTesting(
                dbPath: paths[shape]!,
                untrusted: untrusted,
                official: official,
                title: title,
                categoryId: 7,
              );
          expect(
            summary.maxSourceLineIndex,
            expected,
            reason: '$title official=$official',
          );
        }
      }
    });
  }

  for (final shape in _officialShapes) {
    test('${shape.name}: החלון הרשמי נשען על האינדקסים של seforim.db', () {
      final db = dbs[shape]!;
      final inversePlan = _plan(
        db,
        'WITH anchors(linkId, anchorLineId) AS '
        '(${officialInverseWindowLinksSql(const ['COMMENTARY'])}) '
        'SELECT * FROM anchors',
        [_commentaryA, 0, 10],
      );
      final forwardPlan = _plan(
        db,
        'WITH $officialForwardWindowSql) SELECT * FROM anchors',
        [_baseBook, 0, 10],
      );
      final sourceLineIndex = RegExp(
        shape == _Shape.seforim
            ? r'idx_link_source_(line|targetorder)\b'
            : r'idx_link_source_targetorder\b',
      );
      _expectNoLinkScan(inversePlan, reason: 'inverse');
      _expectNoLinkScan(forwardPlan, reason: 'forward');
      expect(inversePlan, contains('COVERING INDEX idx_link_type_target_line'));
      expect(forwardPlan, matches(sourceLineIndex));

      for (final (sql, params) in [
        (
          linkQuery(db, 'selectCommentatorsByLineRangeOfficial'),
          [_baseBook, 0, 10],
        ),
        (
          linkQuery(db, 'selectCommentaryLinksByLineRangeOfficial'),
          [1, _baseBook, 0, 10, _commentaryB],
        ),
      ]) {
        final plan = _plan(db, sql, params);
        _expectNoLinkScan(plan, reason: sql);
        expect(plan, contains('idx_line_book_index'));
        expect(plan, matches(sourceLineIndex));
      }
    });
  }

  test('seforim: טווח רחב מחזיר אותו מידע בספר דל ועתיר קישורים', () async {
    final file = path.join(tempDir.path, 'broad_range.db');
    final db = sqlite3.sqlite3.open(file);
    try {
      _buildFixture(db, _Shape.seforim);
      db.execute('BEGIN');
      for (var i = _linesPerBook; i < 2048; i++) {
        db.execute('INSERT INTO line VALUES (?, ?, ?, NULL)', [
          100000 + i,
          _baseBook,
          i,
        ]);
      }
      db.execute('COMMIT');

      bool usesReverse(int bookId) =>
          DatabaseLibraryProvider.usesReverseMaxSourceLineQueryForTesting(
            dbPath: file,
            bookId: bookId,
          );
      int? maxSource(String title) =>
          DatabaseLibraryProvider.loadBookLinkTargetsSummaryRowsForTesting(
            dbPath: file,
            official: true,
            title: title,
            categoryId: 7,
          ).maxSourceLineIndex;

      expect(usesReverse(_baseBook), isFalse);
      expect(maxSource('base'), _linesPerBook - 7);
      expect(usesReverse(_commentaryB), isFalse);
      expect(maxSource('commentary-b'), isNull);

      Future<void> verify(int endLineIndex) async {
        final database = MyDatabase.withPath(
          file,
          readOnly: true,
          official: true,
        );
        try {
          final dao = database.linkDao;
          expect(
            _canonical(
              await dao.selectCommentatorsByLineRange(
                _baseBook,
                0,
                endLineIndex,
              ),
            ),
            _canonical(
              db.select(
                linkQuery(db, 'selectCommentatorsByLineRange'),
                [_baseBook, 0, endLineIndex],
              ),
            ),
          );
          expect(
            _canonical(
              await dao.selectCommentaryLinksByLineRange(
                _baseBook,
                0,
                endLineIndex,
                _commentaryB,
                5,
              ),
            ),
            _canonical(
              db.select(
                linkQuery(db, 'selectCommentaryLinksByLineRange'),
                [5, _baseBook, 0, endLineIndex, _commentaryB],
              ),
            ),
          );
        } finally {
          database.close();
        }
      }

      await verify(0x7fffffff); // Sparse whole-book range.

      db.execute('BEGIN');
      for (var i = _linesPerBook; i < 2048; i++) {
        db.execute(
          'INSERT INTO link (id, sourceBookId, targetBookId, sourceLineId, '
          'targetLineId, connectionTypeId) VALUES (NULL, ?, ?, ?, ?, 1)',
          [
            _baseBook,
            _commentaryA,
            100000 + i,
            _lineId(_commentaryA, i % _linesPerBook),
          ],
        );
      }
      db.execute('COMMIT');
      expect(usesReverse(_baseBook), isTrue);
      expect(maxSource('base'), 2047);
      await verify(600); // Dense partial range keeps the line-first query.
      await verify(0x7fffffff); // Whole-book range uses the link-first query.
    } finally {
      db.close();
    }
  });

  test(
    'בלי sqlite_stat1 השאילתה המקורית בוחרת ב-idx_link_source_book',
    () {
      final db = dbs[_Shape.seforim]!;
      expect(
        _plan(db, linkQuery(db, 'selectCommentatorsByLineRange'), [
          _baseBook,
          0,
          10,
        ]),
        contains('idx_link_source_book'),
      );
    },
  );

  test('חיבור read-only מהימן מכוונן; מצורף נשאר בלי mmap', () {
    int pragma(sqlite3.Database conn, String name) =>
        conn.select('PRAGMA $name').first.values.first as int;

    final dbPath = paths[_Shape.seforim]!;
    final trusted = openReadOnlyTarget(trustedDbTarget(dbPath));
    try {
      expect(pragma(trusted, 'query_only'), 1);
      expect(pragma(trusted, 'temp_store'), 2);
      expect(pragma(trusted, 'mmap_size'), 67108864);
    } finally {
      trusted.close();
    }
    final attached = openReadOnlyTarget((
      path: dbPath,
      untrusted: true,
      immutable: false,
    ));
    try {
      expect(pragma(attached, 'query_only'), 1);
      expect(pragma(attached, 'mmap_size'), 0);
    } finally {
      attached.close();
    }
  });

  test('שביל הכותרות של שורה זהה לנוסח הקודם, עם sqlite_stat1 ובלעדיה', () {
    final tocDb = sqlite3.sqlite3.openInMemory();
    try {
      _buildTocFixture(tocDb);
      final oldSql = _breadcrumbSql('JOIN');
      final newSql = _breadcrumbSql('CROSS JOIN');
      void expectSame() {
        for (var lineIndex = 0; lineIndex < 25; lineIndex++) {
          final params = [1, lineIndex];
          expect(
            tocDb.select(newSql, params).map((r) => r['text']).toList(),
            tocDb.select(oldSql, params).map((r) => r['text']).toList(),
            reason: 'line $lineIndex',
          );
        }
      }

      expectSame();
      tocDb.execute('ANALYZE');
      expectSame();
      expect(
        _plan(tocDb, newSql, [1, 0]),
        contains('SEARCH t USING INTEGER PRIMARY KEY'),
      );
    } finally {
      tocDb.close();
    }
  });
}
