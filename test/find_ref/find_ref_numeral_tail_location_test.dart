import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/utils/text/ref_key.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';

class _MockDataRepository extends Mock implements DataRepository {}

typedef _Toc = List<({int id, int? parent, int level, String text})>;

/// issue #7955 — מספר אחרי שם ספר מדויק הוא מיקום בספר, גם כשהוא תחילת מילה
/// בשם של ספר אחר ("דברים טו" ו"דברים טובים על קהלת").
/// נתיבי התיקיות כמו בספרייה (#7955: "תנ"ך › אחרונים › אלשיך › כתובים").
const _categoryPaths = {
  1: 'תנ"ך, אחרונים, אלשיך, כתובים',
  2: 'תנ"ך, תורה',
  3: 'מחשבת ישראל',
  4: 'תנ"ך, כתובים',
  5: 'מדרש, מדרש רבה',
  6: 'תנ"ך, תורה',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<SeforimRepository> seedDb(Map<int, (String, _Toc)> books) async {
    final dir = await Directory.systemTemp.createTemp('otzaria_numeral_tail');
    final database = MyDatabase.withPath('${dir.path}/seforim.db');
    addTearDown(() async {
      database.close();
      await dir.delete(recursive: true);
    });
    final db = await database.database;
    db.execute("INSERT INTO category(id,title,level) VALUES(1,'ספרייה',0)");
    db.execute("INSERT INTO source(id,name) VALUES(1,'אוצריא')");
    final textIds = <String, int>{};
    for (final MapEntry(key: bookId, value: (title, toc)) in books.entries) {
      db.execute(
        'INSERT INTO book(id,categoryId,sourceId,title,orderIndex,filePath,fileType) '
        "VALUES(?,1,1,?,?,'/b$bookId.txt','txt')",
        [bookId, title, bookId],
      );
      for (final (i, e) in toc.indexed) {
        final id = bookId * 1000 + e.id;
        db.execute(
          'INSERT INTO line(id,bookId,lineIndex,content) VALUES(?,?,?,?)',
          [id, bookId, i, e.text],
        );
        final textId = textIds.putIfAbsent(e.text, () {
          db.execute('INSERT INTO tocText(id,text) VALUES(?,?)', [
            textIds.length + 1,
            e.text,
          ]);
          return textIds.length + 1;
        });
        db.execute(
          'INSERT INTO tocEntry(id,bookId,parentId,textId,level,lineId) '
          'VALUES(?,?,?,?,?,?)',
          [
            id,
            bookId,
            e.parent == null ? null : bookId * 1000 + e.parent!,
            textId,
            e.level,
            id,
          ],
        );
      }
    }
    final seforim = SeforimRepository(database);
    await seforim.ensureInitialized();
    return seforim;
  }

  FindRefRepository buildRepo(
    SeforimRepository seforim,
    Map<int, String> titles,
  ) {
    const heRefs = <int, Map<int, String>>{};
    final repo = FindRefRepository(
      dataRepository: _MockDataRepository(),
      isReferenceBooksCacheLoaded: () => true,
      warmUpReferenceBooksCache: () async {},
      searchReferenceBooks: (query, {int limit = 50}) => [
        for (final MapEntry(key: id, value: title) in titles.entries)
          if (normalizeForFindRefMatch(title) case final normalized
              when normalized.contains(query))
            ReferenceBookHit(
              bookId: id,
              title: title,
              normalizedTitle: normalized,
              filePath: '',
              fileType: 'txt',
              matchRank: normalized == query
                  ? 0
                  : normalized.startsWith(query)
                  ? 1
                  : 2,
              matchedTerm: query,
              orderIndex: id.toDouble(),
            ),
      ],
      getCategoryPathSync: (id) => _categoryPaths[id],
      getTocEntriesForReference: (id, title, {queryTokens}) => seforim
          .getTocEntriesForReference(id, title, queryTokens: queryTokens),
      getAltTocEntriesForReference: (id, title, {queryTokens}) async => [],
      getAltStructureBookIds: () async => [],
      getAllAltTocFlatEntries: () async => [],
      resolveLineRefs: (bookIds, refKey) async => {
        for (final id in bookIds)
          for (final line in (heRefs[id] ?? const {}).entries)
            if (buildLineRefKey(line.value, [titles[id]!]) == refKey)
              id: (lineIndex: line.key, lineId: line.key, heRef: line.value),
      },
      resolvePartialLineRefs: (bookIds, partialKey) async => {
        for (final id in bookIds)
          if ([
                for (final line in (heRefs[id] ?? const {}).entries)
                  if (partialLineRefKeys(line.value, [
                    titles[id]!,
                  ]).contains(partialKey))
                    (lineIndex: line.key, lineId: line.key, heRef: line.value),
              ]
              case final lines when lines.isNotEmpty)
            id: lines,
      },
    );
    addTearDown(repo.dispose);
    return repo;
  }

  // מספר הספר הוא גם מקומו במדף: הספר שרק מתחיל באותן אותיות קודם לו במדף.
  final books = <int, (String, _Toc)>{
    1: (
      'דברים טובים על קהלת',
      [(id: 1, parent: null, level: 1, text: 'פרק ב')],
    ),
    2: (
      'דברים',
      [
        (id: 1, parent: null, level: 1, text: 'פרק יד'),
        (id: 2, parent: null, level: 1, text: 'פרק טו'),
      ],
    ),
    3: ('משלי יעקב', [(id: 1, parent: null, level: 1, text: 'פרק א')]),
    4: ('משלי', [(id: 1, parent: null, level: 1, text: 'פרק י')]),
    5: ('שמות רבה', [(id: 1, parent: null, level: 1, text: 'פרשה א')]),
    6: ('שמות', [(id: 1, parent: null, level: 1, text: 'פרק א')]),
  };
  final titles = {
    for (final MapEntry(key: id, value: (title, _)) in books.entries) id: title,
  };

  test('מספר שהוא תחילת מילה בשם ספר אחר הוא מיקום בספר שנקרא בשמו', () async {
    final repo = buildRepo(await seedDb(books), titles);
    for (final (query, expected) in [
      ('דברים טו', 'דברים פרק טו'),
      ('דברים טו:', 'דברים פרק טו'),
      ('דברים טו ב', 'דברים פרק טו'),
      ('משלי י', 'משלי פרק י'),
    ]) {
      final rows = await repo.findRefs(query);
      expect(rows.first.reference, expected, reason: query);
    }
  });

  test('הספר שרק מתחיל באותן אותיות נשאר ברשימה, אחרי המיקום', () async {
    final repo = buildRepo(await seedDb(books), titles);
    final rows = await repo.findRefs('דברים טו');
    final references = rows.map((r) => r.reference).toList();
    expect(
      references,
      containsAll(['דברים פרק טו', 'דברים טובים על קהלת']),
    );
    expect(
      references.indexOf('דברים פרק טו'),
      lessThan(references.indexOf('דברים טובים על קהלת')),
    );
  });

  test('בלי מיקום כזה בספר, המילה נשארת השלמה של שם ספר', () async {
    final repo = buildRepo(await seedDb(books), titles);
    for (final (query, expected) in [
      ('שמות רב', 'שמות רבה'),
      ('דברים טובים', 'דברים טובים על קהלת'),
    ]) {
      final rows = await repo.findRefs(query);
      expect(rows.first.reference, expected, reason: query);
    }
  });
}
