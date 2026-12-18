// ציון דף בכרך: "זוהר ח"א דף ב." (issue #7703).
//
// בספר הזהר הדפים יושבים במבנה החלופי "דפים" תחת הכרך והפרשה
// ("כרך א" → "הקדמה" → "דף ב."), והמספור מתחיל מחדש בכל כרך. ציון מקובל
// מוסר את הכרך כ"ח"א" / "חלק א". המילים שלפני "דף" נבדקו כטוקנים בכל סדר,
// ולכן "חלק א" לא נמצא כלל (בכותרת כתוב "כרך"), ו"כרך א דף ב." התאים גם
// ל"כרך ב ... דף ב." (ה-"א" בא מסימן העמוד).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/find_ref/repository/find_ref_db_isolate.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/models/category.dart';
import 'package:otzaria/utils/text/ref_key.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';
import 'package:path/path.dart' as path;

class _MockDataRepository extends Mock implements DataRepository {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late MyDatabase database;
  late SeforimRepository repository;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('alt-toc-volume-daf-');
    database = MyDatabase.withPath(path.join(tempDir.path, 'test.db'));
    repository = SeforimRepository(database);
    await repository.ensureInitialized();
  });

  tearDown(() async {
    database.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  /// "ספר הזהר" כמו בספרייה: כרך → פרשה → דף, והדפים מתחילים מחדש בכל כרך.
  Future<int> buildZohar() async {
    final catId = await repository.insertCategory(
      const Category(title: 'זהר', parentId: null, level: 0),
    );
    final bookId = await repository.insertExternalContentBook(
      categoryId: catId,
      title: 'ספר הזהר',
      filePath: '/tmp/zohar.txt',
      fileType: 'txt',
      fileSize: 0,
      lastModified: 0,
      isPersonal: false,
    );
    final db = await database.database;
    db.execute(
      "INSERT INTO alt_toc_structure (bookId, key, title, heTitle) "
      "VALUES (?, 'Daf', 'Daf', 'דפים')",
      [bookId],
    );
    final structureId = db.lastInsertRowId;
    Future<int> entry(String text, int level, int? parentId) async {
      db.execute('INSERT OR IGNORE INTO tocText (text) VALUES (?)', [text]);
      final textId =
          db.select('SELECT id FROM tocText WHERE text = ?', [text]).first['id']
              as int;
      db.execute(
        'INSERT INTO alt_toc_entry (structureId, parentId, textId, level) '
        'VALUES (?, ?, ?, ?)',
        [structureId, parentId, textId, level],
      );
      return db.lastInsertRowId;
    }

    for (final (volume, parasha) in [
      ('כרך א', 'הקדמה'),
      ('כרך ב', 'שמות'),
      ('כרך ג', 'ויקרא'),
    ]) {
      final v = await entry(volume, 0, null);
      final p = await entry(parasha, 1, v);
      for (final daf in ['דף א.', 'דף א:', 'דף ב.', 'דף ב:']) {
        await entry(daf, 2, p);
      }
      if (volume == 'כרך ב') await entry('דף ג.', 2, p);
    }
    return bookId;
  }

  Future<List<String>> refs(int bookId, List<String> tokens) async => [
    for (final r in await repository.getAltTocEntriesForReference(
      bookId,
      'ספר הזהר',
      queryTokens: tokens,
    ))
      r['reference'] as String,
  ];

  test('"כרך א דף ב." מגיע רק לדף בכרך הראשון', () async {
    final bookId = await buildZohar();
    expect(await refs(bookId, ['כרך', 'א', 'דף', 'ב', 'א']), [
      'כרך א הקדמה דף ב.',
    ]);
    expect(await refs(bookId, ['כרך', 'ג', 'דף', 'ב']), [
      'כרך ג ויקרא דף ב.',
      'כרך ג ויקרא דף ב:',
    ]);
  });

  test('"חלק א" שקול ל"כרך א" שבכותרת', () async {
    final bookId = await buildZohar();
    expect(await refs(bookId, ['חלק', 'ב', 'דף', 'א', 'ב']), [
      'כרך ב שמות דף א:',
    ]);
  });

  test('"ח"ג ב." — כרך וציון דף בלי המילה "דף"', () async {
    final bookId = await buildZohar();
    expect(await refs(bookId, ['חלק', 'ג', 'ב', 'א']), [
      'כרך ג ויקרא דף ב.',
    ]);
  });

  test('איתור גלובלי אינו משלים מספר כרך מסימון העמוד', () async {
    final bookId = await buildZohar();
    final repo = FindRefRepository(
      dataRepository: _MockDataRepository(),
      isReferenceBooksCacheLoaded: () => true,
      searchReferenceBooks: (query, {limit = 50}) => const [],
      getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
      getAltStructureBookIds: () async => [bookId],
      getAllAltTocFlatEntries: repository.getAllAltTocFlatEntries,
      getCategoryPath: (id) async => '',
    );
    addTearDown(repo.dispose);
    final build = repository.beginAltTocFlatIndex();
    while (!await build.step()) {}
    final index = build.index;

    for (final cite in ['דף ג.', 'ג.']) {
      for (final (volume, expected) in [
        ('א', <String>[]),
        (
          'ב',
          [
            'כרך ב שמות דף ג.',
          ],
        ),
      ]) {
        final query = 'ספר הזהר כרך $volume $cite';
        final tokens = normalizeForFindRefMatch(query).split(' ');
        expect(
          (await repo.findRefs(query)).map((r) => r.reference),
          expected.map((ref) => 'ספר הזהר $ref'),
          reason: query,
        );
        expect(
          matchAltTocFlatIndex(index, tokens).map(index.referenceOf),
          expected,
          reason: query,
        );
      }
    }

    final db = await database.database;
    db.execute("INSERT INTO tocText (text) VALUES ('אות א')");
    db.execute(
      '''
      INSERT INTO alt_toc_entry (structureId, parentId, textId, level)
      SELECT e.structureId, e.id, ?, 3
      FROM alt_toc_entry e JOIN tocText t ON t.id = e.textId
      WHERE t.text = 'דף ג.'
    ''',
      [db.lastInsertRowId],
    );
    expect(await refs(bookId, ['כרך', 'א', 'דף', 'ג', 'א']), isEmpty);
    expect(await refs(bookId, ['כרך', 'א', 'ג', 'א']), isEmpty);
    expect(
      await refs(bookId, ['כרך', 'ב', 'דף', 'ג', 'א']),
      contains('כרך ב שמות דף ג. אות א'),
    );
    expect(
      await refs(bookId, ['כרך', 'ב', 'אות', 'א']),
      ['כרך ב שמות דף ג. אות א'],
    );
  });

  test('פרשה לפני "דף" עדיין נבדקת בנתיב', () async {
    final bookId = await buildZohar();
    expect(await refs(bookId, ['שמות', 'דף', 'ב', 'א']), [
      'כרך ב שמות דף ב.',
    ]);
    expect(await refs(bookId, ['כרך', 'א', 'שמות', 'דף', 'ב', 'א']), isEmpty);
  });

  /// איתור מלא: "זוהר" מזהה את ספר הזהר, והכותרות נשלפות מהמאגר האמיתי.
  FindRefRepository findRef(int bookId) => FindRefRepository(
    dataRepository: _MockDataRepository(),
    isReferenceBooksCacheLoaded: () => true,
    warmUpReferenceBooksCache: () async {},
    searchReferenceBooks: (query, {limit = 50}) => [
      if (query == 'זוהר')
        ReferenceBookHit(
          bookId: bookId,
          title: 'ספר הזהר',
          normalizedTitle: normalizeForFindRefMatch('ספר הזהר'),
          filePath: '',
          fileType: 'txt',
          matchRank: 3,
          matchedTerm: query,
          orderIndex: 1,
        ),
    ],
    getAltStructureBookIds: () async => [bookId],
    getAllAltTocFlatEntries: () async => const [],
    getTocEntriesForReference: (id, title, {queryTokens}) async => const [],
    getAltTocEntriesForReference: (id, title, {queryTokens}) =>
        repository.getAltTocEntriesForReference(
          id,
          title,
          queryTokens: queryTokens,
        ),
    getCategoryPath: (id) async => '',
  );

  test('"זוהר ח"א דף ב." ו"זוהר חלק ב דף א:" מגיעים לדף בכרך', () async {
    final repo = findRef(await buildZohar());
    expect(
      (await repo.findRefs('זוהר ח"א דף ב.')).map((r) => r.reference),
      ['ספר הזהר כרך א הקדמה דף ב.'],
    );
    expect(
      (await repo.findRefs('זוהר חלק ב דף א:')).map((r) => r.reference),
      ['ספר הזהר כרך ב שמות דף א:'],
    );
  });

  test('ר"ת "ח"א" בשאילתה הוא "חלק א"', () {
    expect(
      expandQueryLocatorAbbreviations('זוהר ח"א דף ב.'),
      'זוהר חלק א דף ב.',
    );
    expect(
      expandQueryLocatorAbbreviations('זהר ח״ג קנב.'),
      'זהר חלק ג קנב.',
    );
    // מילה ראשונה, או מילה שאינה ר"ת של מספר — ללא שינוי.
    for (final query in ['ח"א דף ב', 'זוהר חי"ם', 'זוהר חא דף ב']) {
      expect(expandQueryLocatorAbbreviations(query), query, reason: query);
    }
  });
}
