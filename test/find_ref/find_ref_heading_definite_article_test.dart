import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';

/// תוכן העניינים של "בעלי הנפש" כמו בספרייה v44.
Future<SeforimRepository> _baaleiHanefesh() async {
  final dir = await Directory.systemTemp.createTemp('otzaria_heading_article');
  final database = MyDatabase.withPath('${dir.path}/seforim.db');
  addTearDown(() async {
    database.close();
    await dir.delete(recursive: true);
  });
  final db = await database.database;
  db.execute("INSERT INTO category(id,title,level) VALUES(1,'ספרייה',0)");
  db.execute("INSERT INTO source(id,name) VALUES(1,'Sefaria')");
  db.execute(
    'INSERT INTO book(id,categoryId,sourceId,title,orderIndex) '
    "VALUES(1,1,1,'בעלי הנפש',1)",
  );
  final toc = [
    (id: 1, parent: null, level: 0, text: 'בעלי הנפש'),
    (id: 2, parent: 1, level: 1, text: 'שער הפרישה'),
    (id: 3, parent: 2, level: 2, text: 'סימן א'),
    (id: 4, parent: 1, level: 1, text: 'שער תיקון הוסתות'),
    (id: 5, parent: 4, level: 2, text: 'סימן א'),
    (id: 6, parent: 4, level: 2, text: 'סימן ב'),
    (id: 7, parent: 1, level: 1, text: 'שער הכתמים'),
    (id: 8, parent: 7, level: 2, text: 'סימן א'),
  ];
  for (final (i, e) in toc.indexed) {
    db.execute(
      'INSERT INTO line(id,bookId,lineIndex,content) VALUES(?,1,?,?)',
      [e.id + 100, i, e.text],
    );
    db.execute('INSERT OR IGNORE INTO tocText(text) VALUES(?)', [e.text]);
    db.execute(
      'INSERT INTO tocEntry(id,bookId,parentId,textId,level,lineId) '
      'VALUES(?,1,?,(SELECT id FROM tocText WHERE text = ?),?,?)',
      [e.id, e.parent, e.text, e.level, e.id + 100],
    );
  }
  final seforim = SeforimRepository(database);
  await seforim.ensureInitialized();
  return seforim;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<List<Object?>> references(List<String> tokens) async {
    final repo = await _baaleiHanefesh();
    final toc = await repo.getTocEntriesForReference(
      1,
      'בעלי הנפש',
      queryTokens: tokens,
    );
    return [
      for (final e in toc)
        if (e['partialMatch'] != true) e['reference'],
    ];
  }

  test('"בעלי הנפש וסתות" מוצא את "שער תיקון הוסתות" (issue #8141)', () async {
    expect(await references(['וסתות']), ['בעלי הנפש שער תיקון הוסתות']);
  });

  test(
    '"כתמים סימן א" מוצא את הסימן שתחת "שער הכתמים" (issue #8141)',
    () async {
      expect(await references(['כתמים', 'סימן', 'א']), [
        'בעלי הנפש שער הכתמים סימן א',
      ]);
    },
  );

  test('הכתיב עם ה\' הידיעה ממשיך להימצא כמו קודם', () async {
    expect(await references(['הוסתות']), ['בעלי הנפש שער תיקון הוסתות']);
  });
}
