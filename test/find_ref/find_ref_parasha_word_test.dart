import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/find_ref/repository/find_ref_db_isolate.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../helpers/seforim_fixture_db.dart';
import 'support/seeded_reference_library.dart';

/// issue #8617: בספרייה, ערכי מבנה הפרשות (`alt_toc_structure.key = 'Parasha'`)
/// הם שם הפרשה לבדו ("בשלח"), ולכן "פרשת בשלח" לא מצא דבר.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late MyDatabase database;
  late SeforimRepository repo;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('otzaria_parasha');
    final dbPath = SeforimFixtureDb.create(
      tempDir,
      SeforimFixtureVariant.full,
    );
    final db = sqlite3.sqlite3.open(dbPath);
    try {
      // כמו בספרייה: שם הפרשה לבדו, עליה מתחתיו, ומבנה אחר עם אותה מילה.
      db.execute("UPDATE tocText SET text = 'כי תשא' WHERE id = 2");
      db.execute(
        "INSERT INTO tocText VALUES (3, 'שני'), (4, 'בשלח'), (5, 'פרשת נח')",
      );
      db.execute(
        "INSERT INTO alt_toc_structure VALUES (2, 1, 'Topic', 'Topic', 'נושאים')",
      );
      db.execute(
        'INSERT INTO alt_toc_entry (id, structureId, parentId, textId, level, '
        'lineId) VALUES (2, 1, 1, 3, 2, 1), (3, 2, NULL, 4, 1, 1), '
        '(4, 1, NULL, 5, 1, 1)',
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

  Future<List<String>> perBook(List<String> tokens) async => [
    for (final row in await repo.getAltTocEntriesForReference(
      SeforimFixtureIds.bereshitId,
      SeforimFixtureIds.bereshitTitle,
      queryTokens: tokens,
    ))
      row['reference'] as String,
  ];

  Future<AltTocFlatIndex> flatIndex() async {
    final build = repo.beginAltTocFlatIndex();
    while (!await build.step()) {}
    return build.index;
  }

  List<String> global(
    AltTocFlatIndex index,
    List<String> tokens, {
    int? maxRefTokens,
  }) => [
    for (final i in matchAltTocFlatIndex(
      index,
      altTocParashaQueryTokens(tokens),
      maxRefTokens: maxRefTokens,
    ))
      index.referenceOf(i),
  ];

  test('"פרשת כי תשא" מוצא את הפרשה בספר (מסלול הספר)', () async {
    expect(await perBook(['פרשת', 'כי', 'תשא']), ['כי תשא']);
    expect(await perBook(['פרשת', 'כי', 'תשא', 'שני']), ['כי תשא שני']);
  });

  test('"פרשת כי תשא" מוצא את הפרשה בחיפוש הגלובלי', () async {
    final index = await flatIndex();
    // כמו "כי תשא" בלי "פרשת": הפרשה ותתי-הכותרות שלה.
    expect(global(index, ['פרשת', 'כי', 'תשא']), ['כי תשא', 'כי תשא שני']);
    expect(global(index, ['פרשת', 'כי', 'תשא', 'שני']), ['כי תשא שני']);
    // הכותרת המוצגת נשארת כפי שהיא בספרייה.
    expect(index.flatRowOf(0)['reference'], 'כי תשא');
  });

  test('אותו טיפול כשהאינדקס הגלובלי משרת את מסלול הספר', () async {
    repo.attachAltTocIndex(await flatIndex());
    expect(await perBook(['פרשת', 'כי', 'תשא']), ['כי תשא']);
  });

  test('בלי "פרשת" — כמו קודם, גם במגבלת המילה הבודדת', () async {
    final index = await flatIndex();
    expect(global(index, ['תשא'], maxRefTokens: 2), ['כי תשא']);
    expect(await perBook(['כי', 'תשא']), ['כי תשא']);
  });

  test('"פרשת" אינה נוספת לערך שאינו פרשה, ואינה כפולה', () async {
    final index = await flatIndex();
    expect(global(index, ['פרשת', 'בשלח']), isEmpty);
    expect(await perBook(['פרשת', 'בשלח']), isEmpty);
    expect(global(index, ['פרשת', 'נח']), ['פרשת נח']);
    expect(global(index, ['נח'], maxRefTokens: 2), ['פרשת נח']);
  });

  group('מסלול האיתור המלא', () {
    tearDown(resetSeededLibrary);

    // "פרשת" לבדה מזהה את "העמק דבר על שמות" דרך הכינוי "העמק דבר פרשת שמות"
    // (נתוני אמת), ובתוכן העניינים שלו יש "בשלח".
    Future<List<String>> find(String query) async {
      seedLibrary(const [
        (id: 2, title: 'שמות', acronyms: <String>[]),
        (
          id: 3470,
          title: 'העמק דבר על שמות',
          acronyms: <String>['העמק דבר פרשת שמות'],
        ),
      ]);
      final finder = FindRefRepository(
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        getTocEntriesForReference: (id, title, {queryTokens}) async => [
          if (id == 3470 && queryTokens?.last == 'בשלח')
            {
              'reference': 'העמק דבר על שמות בשלח',
              'segment': 960,
              'level': 2,
              'dbLineId': 0,
            },
        ],
        getAltTocEntriesForReference: (id, title, {queryTokens}) async =>
            const [],
        getAllAltTocFlatEntries: () async => [
          {
            'bookId': 2,
            'bookTitle': 'שמות',
            'bookOrderIndex': 0,
            'reference': 'בשלח',
            'segment': 365,
            'level': 0,
            'dbLineId': 0,
            'parasha': true,
          },
        ],
        getCategoryPath: (_) async => '',
      );
      addTearDown(finder.dispose);
      return [for (final r in await finder.findRefs(query)) r.reference];
    }

    test('"פרשת בשלח" מגיע לפרשה בספר "שמות"', () async {
      expect(await find('פרשת בשלח'), contains('שמות בשלח'));
    });
  });

  test('"פרשת" נקשרת למילה שאחריה, לא לשם הספר', () async {
    final index = await flatIndex();
    // "בראשית" הוא שם הספר, ו"כי תשא" אינה פרשת בראשית.
    expect(global(index, ['פרשת', 'בראשית']), isEmpty);
    // "תשא" היא מילה משם הפרשה עצמה, ולכן "פרשת תשא" מוצא את "כי תשא".
    expect(global(index, ['פרשת', 'תשא']), ['כי תשא', 'כי תשא שני']);
    expect(await perBook(['פרשת', 'שני']), isEmpty);
  });
}
