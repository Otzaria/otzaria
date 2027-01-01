import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/find_ref/repository/find_ref_db_isolate.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/utils/text/find_ref_text_matching.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../helpers/seforim_fixture_db.dart';

/// #8617 הפך את "פרשת X" למפתח אחד, שנבנה רק מהמילה שמיד אחרי "פרשת"
/// (או מהמילה הראשונה של כותרת שורש במבנה הפרשות). בספרייה יש כותרות של
/// פרשות מחוברות ("פרשת תזריע-מצורע", "פרשת נצבים וילך", "פרשת דברים
/// ואתחנן"), ו"פרשת" + הפרשה השנייה כבר לא מצא אותן. לפני #8617 נמצאו.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late MyDatabase database;
  late SeforimRepository repo;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('otzaria_parasha_joined');
    final dbPath = SeforimFixtureDb.create(
      tempDir,
      SeforimFixtureVariant.full,
    );
    final db = sqlite3.sqlite3.open(dbPath);
    try {
      // שורש במבנה הפרשות (שם לבדו) ועליה מתחתיו; וכותרות "פרשת ..." במבנה אחר.
      db.execute("UPDATE tocText SET text = 'נצבים וילך' WHERE id = 2");
      db.execute(
        "INSERT INTO tocText VALUES (3, 'שני'), (4, 'פרשת תזריע-מצורע'), "
        "(5, 'פרשת דברים ואתחנן'), (6, 'פרשת חקת ובלק'), "
        "(7, 'פרשת שלח לך'), (8, 'פרשת לך לך'), (9, 'פרשת כי תשא'), "
        "(10, 'פרשת כי תבוא'), (11, 'פרשת חיי שרה')",
      );
      db.execute(
        "INSERT INTO alt_toc_structure VALUES (2, 1, 'Topic', 'Topic', 'נושאים')",
      );
      db.execute(
        'INSERT INTO alt_toc_entry (id, structureId, parentId, textId, level, '
        'lineId) VALUES (2, 1, 1, 3, 2, 1), (3, 2, NULL, 4, 1, 1), '
        '(4, 2, NULL, 5, 1, 1), (5, 2, NULL, 6, 1, 1), (6, 2, NULL, 7, 1, 1), '
        '(7, 2, NULL, 8, 1, 1), (8, 2, NULL, 9, 1, 1), (9, 2, NULL, 10, 1, 1), '
        '(10, 2, NULL, 11, 1, 1)',
      );
    } finally {
      db.close();
    }
    database = MyDatabase.withPath(dbPath, readOnly: true);
    repo = SeforimRepository(database);
    await repo.ensureInitialized();
  });

  tearDown(() async {
    database.close();
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  Future<List<String>> perBook(String query) async => [
    for (final row in await repo.getAltTocEntriesForReference(
      SeforimFixtureIds.bereshitId,
      SeforimFixtureIds.bereshitTitle,
      queryTokens: query.split(' '),
    ))
      row['reference'] as String,
  ];

  Future<AltTocFlatIndex> flatIndex() async {
    final build = repo.beginAltTocFlatIndex();
    while (!await build.step()) {}
    return build.index;
  }

  Future<List<String>> global(String query) async {
    final index = await flatIndex();
    return [
      for (final i in matchAltTocFlatIndex(
        index,
        altTocParashaQueryTokens(query.split(' ')),
      ))
        index.referenceOf(i),
    ];
  }

  // כל מקרה נבדק בשני המסלולים: החיפוש הגלובלי ומסלול הספר.
  Future<void> expectBoth(String query, List<String> expected) async {
    expect(await global(query), expected, reason: 'global: $query');
    expect(await perBook(query), expected, reason: 'book: $query');
  }

  test('הפרשה השנייה בכותרת מחוברת נמצאת, וגם הראשונה', () async {
    await expectBoth('פרשת מצורע', ['פרשת תזריע-מצורע']);
    await expectBoth('פרשת תזריע', ['פרשת תזריע-מצורע']);
    await expectBoth('פרשת ואתחנן', ['פרשת דברים ואתחנן']);
    await expectBoth('פרשת דברים', ['פרשת דברים ואתחנן']);
  });

  test('הפרשה השנייה עם ו החיבור נמצאת בשמה, וגם עם הו', () async {
    await expectBoth('פרשת בלק', ['פרשת חקת ובלק']);
    await expectBoth('פרשת ובלק', ['פרשת חקת ובלק']);
    await expectBoth('פרשת חקת', ['פרשת חקת ובלק']);
  });

  test('שורש מחובר במבנה הפרשות, והכותרת שמתחתיו', () async {
    // כמו "פרשת כי תשא": בחיפוש הגלובלי הפרשה ותתי-הכותרות, בספר הפרשה.
    for (final query in ['פרשת וילך', 'פרשת נצבים']) {
      expect(await global(query), ['נצבים וילך', 'נצבים וילך שני']);
      expect(await perBook(query), ['נצבים וילך']);
    }
    await expectBoth('פרשת וילך שני', ['נצבים וילך שני']);
  });

  test('שם של שתי מילים אינו הופך את מילתו השנייה לפרשה', () async {
    await expectBoth('פרשת לך לך', ['פרשת לך לך']);
    await expectBoth('פרשת שלח לך', ['פרשת שלח לך']);
    await expectBoth('פרשת שלח', ['פרשת שלח לך']);
  });

  test('המילה השנייה של שם בן שתי מילים מוצאת אותו, כמו לפני #8617', () async {
    await expectBoth('פרשת תשא', ['פרשת כי תשא']);
    await expectBoth('פרשת תבוא', ['פרשת כי תבוא']);
    await expectBoth('פרשת שרה', ['פרשת חיי שרה']);
    await expectBoth('פרשת כי תשא', ['פרשת כי תשא']);
  });

  test('מפתחות הכותרת: פרשה שנייה, ו החיבור, ושם של שתי מילים', () {
    List<String> keysOf(String heading, {bool root = false}) => [
      for (final token in withParashaKeys(
        findRefHeadingTokens(heading),
        parashaRoot: root,
      ))
        if (token.startsWith('\u0000')) token.substring(1),
    ];
    expect(keysOf('פרשת נצבים וילך'), ['פרשתנצבים', 'פרשתוילך', 'פרשתילך']);
    expect(withParashaKeys(['פרשת', 'חקת', 'ובלק']), contains('בלק'));
    expect(keysOf('פרשת תזריע ומצורע'), [
      'פרשתתזריע',
      'פרשתומצורע',
      'פרשתמצורע',
    ]);
    expect(keysOf('פרשת לך לך'), ['פרשתלך']);
    expect(keysOf('פרשת אחרי מות קדושים'), [
      'פרשתאחרי',
      'פרשתמות',
      'פרשתקדושים',
    ]);
    expect(keysOf('נצבים וילך', root: true), [
      'פרשתנצבים',
      'פרשתוילך',
      'פרשתילך',
    ]);
    // מה ש-#8617 תיקן נשאר: "בראשית" בשם הספר אינו מפתח של פרשה.
    expect(keysOf('בראשית פרק א'), isEmpty);
  });
}
