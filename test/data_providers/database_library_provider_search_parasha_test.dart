import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/migration/database/db_capabilities.dart';
import 'package:otzaria/models/books.dart';
import 'package:path/path.dart' as path;
import 'package:sqlite3/sqlite3.dart' as sqlite3;

void main() {
  late Directory directory;
  late String dbPath;
  late sqlite3.Database db;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('search_parasha');
    dbPath = path.join(directory.path, 'books.sqlite');
    db = sqlite3.sqlite3.open(dbPath);
    db.execute('CREATE TABLE book (id INTEGER PRIMARY KEY, title TEXT)');
    db.execute(
      'CREATE TABLE line (id INTEGER PRIMARY KEY, bookId INTEGER, '
      'lineIndex INTEGER)',
    );
    db.execute(
      'CREATE TABLE alt_toc_structure '
      '(id INTEGER PRIMARY KEY, bookId INTEGER, key TEXT)',
    );
    db.execute('CREATE TABLE tocText (id INTEGER PRIMARY KEY, text TEXT)');
    db.execute(
      'CREATE TABLE alt_toc_entry (id INTEGER PRIMARY KEY, structureId INTEGER, '
      'parentId INTEGER, level INTEGER, textId INTEGER)',
    );
    db.execute(
      'CREATE TABLE line_alt_toc '
      '(lineId INTEGER, structureId INTEGER, altTocEntryId INTEGER)',
    );
    db.execute("INSERT INTO book VALUES (1, 'בראשית'), (2, 'בראשית')");
    db.execute(
      "INSERT INTO alt_toc_structure VALUES (1, 1, 'Parasha'), "
      "(2, 2, 'Parasha'), (3, 1, 'Topic')",
    );
    db.execute(
      "INSERT INTO tocText VALUES (1, 'בראשית'), (8, 'שביעי'), (9, 'נח'), "
      "(10, 'ראשון'), (100, 'ויחי'), (200, 'הקדמה')",
    );
    db.execute(
      'INSERT INTO alt_toc_entry VALUES (1, 1, NULL, 0, 1), (8, 1, 1, 1, 8), '
      '(9, 1, NULL, 0, 9), (10, 1, 9, 1, 10), (100, 1, NULL, 0, 100), '
      '(101, 2, NULL, 0, 100), (102, 3, NULL, 0, 9)',
    );
    db.execute(
      'INSERT INTO line VALUES (6172871, 1, 0), (6173023, 1, 152), '
      '(6173024, 1, 153), (7000000, 1, 1532), (8000000, 2, 153)',
    );
    db.execute(
      'INSERT INTO line_alt_toc VALUES (6172871, 1, 1), (6173023, 1, 8), '
      '(6173024, 1, 10), (7000000, 1, 100), (8000000, 2, 101)',
    );
  });

  tearDown(() async {
    db.close();
    await directory.delete(recursive: true);
  });

  Map<int, SearchParashaLabel> readLabels(
    List<int> indices, {
    int bookId = 1,
    String title = 'בראשית',
    bool untrusted = false,
    String? sourcePath,
  }) => DatabaseLibraryProvider.loadSearchParashaLabelsForTesting(
    dbPath: sourcePath ?? dbPath,
    bookId: bookId,
    bookTitle: title,
    lineIndices: indices,
    untrusted: untrusted,
  );

  Map<int, String> load(
    List<int> indices, {
    int bookId = 1,
    String title = 'בראשית',
    bool untrusted = false,
    String? sourcePath,
  }) => readLabels(
    indices,
    bookId: bookId,
    title: title,
    untrusted: untrusted,
    sourcePath: sourcePath,
  ).map((index, entry) => MapEntry(index, entry.label));

  test('ו:ח וו:ט באותו פרק מקבלים פרשות שונות, ולא את שם העלייה', () {
    expect(load([152, 153]), {152: 'פרשת בראשית', 153: 'פרשת נח'});
  });

  test('תווית והפניה מוחזרות מאותה שורה, עם תמיכה במסד בלי heRef', () {
    expect(readLabels([153])[153], (label: 'פרשת נח', lineReference: null));
    db.execute('ALTER TABLE line ADD COLUMN heRef TEXT');
    db.execute("UPDATE line SET heRef = 'בראשית, ו, ח' WHERE id = 6173023");
    db.execute("UPDATE line SET heRef = 'בראשית, ו, ט' WHERE id = 6173024");
    expect(readLabels([152, 153]), {
      152: (label: 'פרשת בראשית', lineReference: 'בראשית, ו, ח'),
      153: (label: 'פרשת נח', lineReference: 'בראשית, ו, ט'),
    });
  });

  test('כולל תחילת וסוף הספר, בלי לנחש שורה שאינה קיימת', () {
    expect(load([0, 1532, 1533, -1]), {
      0: 'פרשת בראשית',
      1532: 'פרשת ויחי',
    });
  });

  test('מזהה וכותרת חייבים להתאים גם כשיש ספר אחר באותו שם', () {
    expect(load([153], bookId: 2), {153: 'פרשת ויחי'});
    expect(load([153], bookId: 3), isEmpty);
    expect(load([153], title: 'שמות'), isEmpty);
  });

  test('אותו מזהה וכותרת במסד מצורף אינם משתמשים במסד הרשמי', () {
    final otherPath = path.join(directory.path, 'attached.sqlite');
    db.execute('VACUUM INTO ?', [otherPath]);
    final other = sqlite3.sqlite3.open(otherPath);
    other.execute("UPDATE tocText SET text = 'פרשת שמות' WHERE id = 9");
    other.close();

    expect(
      load([153], sourcePath: otherPath, untrusted: true),
      {153: 'פרשת שמות'},
    );
    expect(load([153]), {153: 'פרשת נח'});
  });

  test('עולה כמה רמות ונשאר באותו מבנה גם כשהורה שגוי קיים במסד', () {
    db.execute(
      'INSERT INTO alt_toc_entry VALUES (110, 1, 10, 2, 8), '
      '(111, 1, 102, 1, 8)',
    );
    db.execute(
      'UPDATE line_alt_toc SET altTocEntryId = 110 WHERE lineId = 6173024',
    );
    expect(load([153]), {153: 'פרשת נח'});
    db.execute(
      'UPDATE line_alt_toc SET altTocEntryId = 111 WHERE lineId = 6173024',
    );
    expect(load([153]), isEmpty);
  });

  test('שיוך ממבנה אחר ותווית שאינה פרשה אינם מוצגים', () {
    db.execute(
      'UPDATE line_alt_toc SET structureId = 3 WHERE lineId = 6173024',
    );
    expect(load([153]), isEmpty);
    db.execute(
      'UPDATE line_alt_toc SET structureId = 1 WHERE lineId = 6173024',
    );
    db.execute('UPDATE alt_toc_entry SET textId = 200 WHERE id = 9');
    expect(load([153]), isEmpty);
  });

  test('מעגל והורה חסר מסתיימים ללא כותרת משוערת', () {
    db.execute(
      'INSERT INTO alt_toc_entry VALUES (200, 1, 201, 1, 8), '
      '(201, 1, 200, 1, 10), (202, 1, 999, 1, 8)',
    );
    db.execute(
      'UPDATE line_alt_toc SET altTocEntryId = 200 WHERE lineId = 6173023',
    );
    db.execute(
      'UPDATE line_alt_toc SET altTocEntryId = 202 WHERE lineId = 6173024',
    );
    expect(load([152, 153]), isEmpty);
  });

  test('מבנה הפרשות הראשון נבחר בלי לערבב שתי חלוקות', () {
    db.execute("INSERT INTO alt_toc_structure VALUES (4, 1, 'Parasha')");
    db.execute('INSERT INTO alt_toc_entry VALUES (300, 4, NULL, 0, 100)');
    db.execute('INSERT INTO line_alt_toc VALUES (6173024, 4, 300)');
    expect(load([153]), {153: 'פרשת נח'});
  });

  test('מסד ישן בלי שיוך חלופי ובלי מבני פרשות מחזיר מפה ריקה', () {
    db.execute('DROP TABLE line_alt_toc');
    expect(load([153]), isEmpty);
    db.execute('DROP TABLE alt_toc_structure');
    expect(load([153]), isEmpty);
  });

  test('אינו תלוי בעמודת התוכן הישנה או בטבלת התוכן המפוצלת', () {
    db.execute('ALTER TABLE line ADD COLUMN content TEXT');
    expect(load([152, 153]), {152: 'פרשת בראשית', 153: 'פרשת נח'});
  });

  test('בקשה גדולה מחולקת לקבוצות מתחת למגבלת פרמטרי SQLite', () {
    final indices = List.generate(1001, (i) => 2000 + i);
    db.execute('BEGIN');
    for (final index in indices) {
      db.execute('INSERT INTO line VALUES (?, 1, ?)', [9000000 + index, index]);
      db.execute('INSERT INTO line_alt_toc VALUES (?, 1, 10)', [
        9000000 + index,
      ]);
    }
    db.execute('COMMIT');
    final result = load([...indices, 2000, -1]);
    expect(result, {for (final index in indices) index: 'פרשת נח'});
  });

  test('מסלול ה-worker מחזיר את אותם גבולות ושומר את החיבור פתוח', () {
    final result = runRangeRequestOnConnection(
      'searchParashaLabels',
      {
        'dbPath': dbPath,
        'bookId': 1,
        'bookTitle': 'בראשית',
        'lineIndices': [152, 153],
      },
      (db: db, capabilities: DbCapabilities.probe(db)),
    );
    expect(result, {
      152: (label: 'פרשת בראשית', lineReference: null),
      153: (label: 'פרשת נח', lineReference: null),
    });
    expect(db.select('SELECT 1').single.values, [1]);
  });

  test('ספר ללא מזהה ושורות שליליות אינם פותחים מסד', () async {
    expect(
      await DatabaseLibraryProvider.instance.getSearchParashaLabels(
        TextBook(title: 'בראשית'),
        [153],
      ),
      isEmpty,
    );
    expect(
      await DatabaseLibraryProvider.instance.getSearchParashaLabels(
        TextBook(id: 1, title: 'בראשית'),
        [-1],
      ),
      isEmpty,
    );
  });
}
