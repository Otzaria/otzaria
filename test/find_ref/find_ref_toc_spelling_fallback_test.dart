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

/// issue #7721: כתיב מלא/חסר בכותרות הפנימיות ("גרז ריבית" ← "הלכות רבית
/// ועיסקא"), כמו ב-AltToc (#4895) — רק כשהכתיב שבשאילתה לא מצא דבר, כך
/// ש"דינים" עדיין אינו "דיינים" (#1888, #3436).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<SeforimRepository> seedDb(Map<int, (String, _Toc)> books) async {
    final dir = await Directory.systemTemp.createTemp('otzaria_toc_spelling');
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
    Map<int, String> titles, {
    Map<int, Map<int, String>> heRefs = const {},
  }) {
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
              matchRank: normalized.startsWith(query) ? 0 : 2,
              matchedTerm: query,
              orderIndex: id.toDouble(),
            ),
      ],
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

  const harav = 'שולחן ערוך הרב';
  final haravToc = <({int id, int? parent, int level, String text})>[
    (id: 1, parent: null, level: 1, text: 'יורה דעה'),
    (id: 2, parent: 1, level: 2, text: 'הלכות רבית ועיסקא'),
    (id: 3, parent: 2, level: 3, text: 'סעיף א'),
    (id: 4, parent: 1, level: 2, text: 'הלכות דינים'),
  ];

  group('כתיב מלא/חסר בכותרות הפנימיות', () {
    test('"ריבית" מוצא את "הלכות רבית ועיסקא"', () async {
      final repo = buildRepo(
        await seedDb({1: (harav, haravToc)}),
        {1: harav},
      );
      for (final query in ['$harav ריבית', '$harav הלכות ריבית']) {
        final rows = await repo.findRefs(query);
        expect(rows.map((r) => r.reference), [
          '$harav יורה דעה הלכות רבית ועיסקא',
        ], reason: query);
        expect(rows.single.isPartialTocMatch, isFalse, reason: query);
      }
      final rows = await repo.findRefs('$harav ריבית סעיף א');
      expect(rows.map((r) => r.reference), [
        '$harav יורה דעה הלכות רבית ועיסקא סעיף א',
      ]);
    });

    test('"רבית" מוצא ספר שכתוב בו "ריבית"', () async {
      const title = 'קיצור שולחן ערוך';
      final repo = buildRepo(
        await seedDb({
          1: (
            title,
            [(id: 1, parent: null, level: 1, text: 'הלכות ריבית')],
          ),
        }),
        {1: title},
      );
      final rows = await repo.findRefs('$title רבית');
      expect(rows.map((r) => r.reference), ['$title הלכות ריבית']);
    });

    test('התאמה בכתיב שבשאילתה מכריעה — הכתיב החלופי אינו מצטרף', () async {
      const title = 'ספר ההלכות';
      final repo = buildRepo(
        await seedDb({
          1: (
            title,
            [
              (id: 1, parent: null, level: 1, text: 'הלכות רבית'),
              (id: 2, parent: null, level: 1, text: 'הלכות ריבית'),
            ],
          ),
        }),
        {1: title},
      );
      expect((await repo.findRefs('$title ריבית')).map((r) => r.reference), [
        '$title הלכות ריבית',
      ]);
      expect((await repo.findRefs('$title רבית')).map((r) => r.reference), [
        '$title הלכות רבית',
      ]);
    });

    test('"דינים" אינו "דיינים" (#1888, #3436)', () async {
      const title = 'שולחן ערוך חושן משפט';
      final repo = buildRepo(
        await seedDb({
          1: (
            title,
            [
              (id: 1, parent: null, level: 1, text: 'הלכות דיינים'),
              (id: 2, parent: null, level: 1, text: 'הלכות הלואה'),
            ],
          ),
          2: (harav, haravToc),
        }),
        {1: title, 2: harav},
      );
      // הכפלה אינה כתיב חלופי, גם כשהכתיב שבשאילתה לא נמצא בספר.
      // רק התאמות חלקיות ל"הלכות", לא "הלכות דיינים" כהתאמה מלאה.
      expect(
        (await repo.findRefs(
          '$title הלכות דינים',
        )).where((r) => !r.isPartialTocMatch),
        isEmpty,
      );
      expect(
        (await repo.findRefs('$title דיינים')).map((r) => r.reference),
        ['$title הלכות דיינים'],
      );
      expect((await repo.findRefs('$harav דינים')).map((r) => r.reference), [
        '$harav יורה דעה הלכות דינים',
      ]);
    });
  });
}
