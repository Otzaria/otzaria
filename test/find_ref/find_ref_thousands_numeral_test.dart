import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';

Future<SeforimRepository> _bookWithToc(
  String title,
  List<String> headings,
) async {
  final dir = await Directory.systemTemp.createTemp('otzaria_thousands_toc');
  final database = MyDatabase.withPath('${dir.path}/seforim.db');
  addTearDown(() async {
    database.close();
    await dir.delete(recursive: true);
  });
  final db = await database.database;
  db.execute("INSERT INTO category(id,title,level) VALUES(1,'ספרייה',0)");
  db.execute("INSERT INTO source(id,name) VALUES(1,'אוצריא')");
  db.execute(
    'INSERT INTO book(id,categoryId,sourceId,title,orderIndex,filePath,fileType) '
    "VALUES(1,1,1,?,4,'/b.txt','txt')",
    [title],
  );
  for (final (index, text) in [title, ...headings].indexed) {
    final id = index + 1;
    db.execute(
      'INSERT INTO line(id,bookId,lineIndex,content) VALUES(?,1,?,?)',
      [id + 100, id, text],
    );
    db.execute('INSERT INTO tocText(id,text) VALUES(?,?)', [id, text]);
    db.execute(
      'INSERT INTO tocEntry(id,bookId,parentId,textId,level,lineId) '
      'VALUES(?,1,?,?,?,?)',
      [id, index == 0 ? null : 1, id, index == 0 ? 0 : 1, id + 100],
    );
  }
  final seforim = SeforimRepository(database);
  await seforim.ensureInitialized();
  return seforim;
}

Future<List<Object?>> _complete(
  SeforimRepository repo,
  String title,
  List<String> tokens,
) async => [
  for (final e in await repo.getTocEntriesForReference(
    1,
    title,
    queryTokens: tokens,
  ))
    if (e['partialMatch'] != true) e['reference'],
];

/// issue #8378: מספר מעל אלף נכתב בכותרות בשלושה כתיבים — "תשובה תתרכה"
/// (רדב"ז ח"ג), "תשובה א רא" (רדב"ז ח"ד–ו) ו"סימן אלף א" (שו"ת הרשב"א ח"א,
/// קובץ שיטות קמאי). ההפניה נמצאת בכל כתיב שהוקלד, כשהספר כותב אחרת.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('"סימן אלף כה" מוצא "תשובה תתרכה"', () async {
    const title = 'תשובות הרדב"ז חלק ג';
    final repo = await _bookWithToc(title, [
      'תשובה תתרכד',
      'תשובה תתרכה',
      'תשובה תתרכו',
    ]);
    for (final tokens in [
      ['סימן', 'אלף', 'כה'],
      ['סימן', 'א', 'כה'],
      ['תשובה', 'אלף', 'כה'],
    ]) {
      expect(await _complete(repo, title, tokens), [
        '$title תשובה תתרכה',
      ], reason: tokens.join(' '));
    }
  });

  test('"סימן אלף רא" ו"סימן תתתא" מוצאים "תשובה א רא"', () async {
    const title = 'תשובות הרדב"ז חלק ד';
    final repo = await _bookWithToc(title, [
      'תשובה א ר',
      'תשובה א רא',
      'תשובה א רב',
    ]);
    for (final tokens in [
      ['סימן', 'אלף', 'רא'],
      ['סימן', 'תתתא'],
    ]) {
      expect(await _complete(repo, title, tokens), [
        '$title תשובה א רא',
      ], reason: tokens.join(' '));
    }
  });

  test('"סימן תתרכה" ו"סימן א כה" מוצאים "סימן אלף כה"', () async {
    const title = 'שו"ת הרשב"א חלק א';
    final repo = await _bookWithToc(title, [
      'סימן תתקצט',
      'סימן אלף כד',
      'סימן אלף כה',
    ]);
    for (final tokens in [
      ['סימן', 'תתרכה'],
      ['סימן', 'א', 'כה'],
    ]) {
      expect(await _complete(repo, title, tokens), [
        '$title סימן אלף כה',
      ], reason: tokens.join(' '));
    }
  });

  test('ספר שכותב "סימן א" ו"סימן כה" אינו מקבל את סימן 1025', () async {
    const title = 'שו"ת בדיקה';
    final repo = await _bookWithToc(title, ['סימן א', 'סימן כה']);
    expect(await _complete(repo, title, ['סימן', 'אלף', 'כה']), isEmpty);
    expect(await _complete(repo, title, ['סימן', 'תתרכה']), isEmpty);
    // שו"ת הרשב"א ח"ד: "תשובה א" אינה סימן 1001.
    expect(await _complete(repo, title, ['סימן', 'אלף', 'א']), isEmpty);
    expect(
      await _complete(repo, title, ['סימן', 'כה']),
      ['$title סימן כה'],
    );
  });
}
