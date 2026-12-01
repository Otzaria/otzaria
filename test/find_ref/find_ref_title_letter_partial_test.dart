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

/// issues #6459, #6458 — אות בודדת בשם הספר, מילת מבנה בלי המספר שאחריה,
/// ומילת כותרת שהיא גם שם החלק.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<SeforimRepository> seedDb(Map<int, (String, _Toc)> books) async {
    final dir = await Directory.systemTemp.createTemp('otzaria_title_letter');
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

  group('אות בודדת בשם הספר', () {
    const title = 'אבני מילואים א - ב';
    final toc = <({int id, int? parent, int level, String text})>[
      (id: 1, parent: null, level: 1, text: 'סימן ל'),
      (id: 2, parent: 1, level: 2, text: 'סעיף א'),
      (id: 3, parent: null, level: 1, text: 'סימן לא'),
      (id: 4, parent: 3, level: 2, text: 'סעיף א'),
      (id: 5, parent: 3, level: 2, text: 'סעיף ב'),
    ];

    test('אות המיקום אינה נבלעת כאות שבשם הספר', () async {
      final repo = buildRepo(await seedDb({1: (title, toc)}), {1: title});
      for (final query in ['$title סימן לא סעיף ב', 'אבני מילואים לא ב']) {
        final rows = await repo.findRefs(query);
        expect(rows.map((r) => r.reference), [
          '$title סימן לא סעיף ב',
        ], reason: query);
        expect(rows.single.isPartialTocMatch, isFalse);
      }
    });

    test('אות שבשם הספר בראש השאילתה עדיין מזהה אותו', () async {
      final repo = buildRepo(await seedDb({1: (title, toc)}), {1: title});
      final rows = await repo.findRefs('אבני מילואים ב סימן לא');
      expect(rows.first.reference, '$title סימן לא');
      expect(rows.first.isPartialTocMatch, isFalse);
    });

    test('סעיף מפורש אינו נפתר לסעיף קטן תחת סעיף אחר', () async {
      final headed = <({int id, int? parent, int level, String text})>[
        (id: 1, parent: null, level: 1, text: title),
        (id: 2, parent: 1, level: 2, text: 'סימן א'),
        (id: 3, parent: 2, level: 3, text: 'סעיף ג'),
        (id: 4, parent: 3, level: 4, text: 'ס"ק א'),
        (id: 5, parent: 2, level: 3, text: 'סעיף ז'),
        (id: 6, parent: 5, level: 4, text: 'ס"ק ב'),
        (id: 7, parent: 1, level: 2, text: 'סימן ג'),
        (id: 8, parent: 7, level: 3, text: 'סעיף ב'),
        (id: 9, parent: 1, level: 2, text: 'סימן לא'),
        (id: 10, parent: 9, level: 3, text: 'סעיף א'),
        (id: 11, parent: 10, level: 4, text: 'ס"ק ב'),
        (id: 12, parent: 1, level: 2, text: 'סימן ד'),
        (id: 13, parent: 12, level: 3, text: 'סעיף'),
        (id: 14, parent: 13, level: 4, text: 'ב'),
      ];
      const otherEdition = 'אבני מילואים';
      final repo = buildRepo(
        await seedDb({
          1: (title, headed),
          2: (
            otherEdition,
            [
              (id: 1, parent: null, level: 1, text: otherEdition),
              (id: 2, parent: 1, level: 2, text: 'סימן ג'),
              (id: 3, parent: 2, level: 3, text: 'סעיף ט'),
            ],
          ),
        }),
        {1: title, 2: otherEdition},
      );
      for (final (query, siman) in [
        ('אבני מילואים סימן לא סעיף ב', 'לא'),
        ('$title סימן א סעיף ב', 'א'),
      ]) {
        final rows = await repo.findRefs(query);
        expect(rows.map((r) => (r.reference, r.isPartialTocMatch)), [
          ('$title סימן $siman', true),
        ], reason: query);
      }
      for (final (query, location) in [
        ('$title א ב', 'סימן א סעיף ז ס"ק ב'),
        ('$title סימן א ס"ק ב', 'סימן א סעיף ז ס"ק ב'),
        ('אבני מילואים לא ב', 'סימן לא סעיף א ס"ק ב'),
        ('אבני מילואים סימן לא ס"ק ב', 'סימן לא סעיף א ס"ק ב'),
        ('אבני מילואים סימן ד סעיף ב', 'סימן ד סעיף ב'),
        ('אבני מילואים סימן ג סעיף ב', 'סימן ג סעיף ב'),
      ]) {
        final rows = await repo.findRefs(query);
        expect(rows.map((r) => (r.reference, r.isPartialTocMatch)), [
          ('$title $location', false),
        ], reason: query);
      }
    });

    test('כרך שבשם הספר אינו בולע את מספר הסימן', () async {
      final simanim = <({int id, int? parent, int level, String text})>[
        (id: 1, parent: null, level: 1, text: 'סימן א'),
        (id: 2, parent: null, level: 1, text: 'סימן ב'),
      ];
      final titles = {
        1: 'אגרות משה אורח חיים א',
        2: 'אגרות משה אורח חיים ב',
      };
      final repo = buildRepo(
        await seedDb({
          1: (titles[1]!, simanim),
          2: (titles[2]!, simanim),
        }),
        titles,
      );
      final rows = await repo.findRefs('אגרות משה אורח חיים א סימן ב');
      expect(rows.first.reference, 'אגרות משה אורח חיים א סימן ב');
      expect(
        rows.where((r) => !r.isPartialTocMatch).map((r) => r.reference),
        ['אגרות משה אורח חיים א סימן ב'],
      );
    });
  });

  group('מילת מבנה בלי המספר שאחריה', () {
    const title = 'קצות החושן';
    final toc = <({int id, int? parent, int level, String text})>[
      (id: 1, parent: null, level: 1, text: 'סימן נג'),
      (id: 2, parent: 1, level: 2, text: 'סעיף א'),
      (id: 3, parent: null, level: 1, text: 'סימן נד'),
      (id: 4, parent: 3, level: 2, text: 'סעיף א'),
      (id: 5, parent: 3, level: 2, text: 'סעיף ב'),
      (id: 6, parent: 3, level: 2, text: 'סעיף ג'),
    ];

    test('התאמה חלקית היא הסימן, לא הסעיף הראשון', () async {
      final seforim = await seedDb({1: (title, toc)});
      Future<List<(Object?, Object?)>> lookup(List<String> tokens) async => [
        for (final e in await seforim.getTocEntriesForReference(
          1,
          title,
          queryTokens: tokens,
        ))
          (e['reference'], e['partialMatch']),
      ];
      expect(await lookup(['נג', 'סעיף', 'ג']), [('$title סימן נג', true)]);
      expect(await lookup(['נד', 'סעיף', 'ט']), [('$title סימן נד', true)]);
      expect(await lookup(['נג', 'ג']), [('$title סימן נג', true)]);
      expect(await lookup(['נד', 'סעיף', 'ב']), [
        ('$title סימן נד סעיף ב', null),
      ]);
    });
  });

  group('מילת כותרת שהיא גם שם החלק', () {
    const title = 'שב שמעתתא';
    const perakim = ['א', 'ב', 'ג', 'ד', 'ה', 'ו', 'ז', 'ח'];
    final toc = <({int id, int? parent, int level, String text})>[
      (id: 1, parent: null, level: 0, text: title),
      for (final (s, shmaatta) in ['א', 'ב'].indexed) ...[
        (id: 10 + s * 10, parent: 1, level: 1, text: 'שמעתתא $shmaatta'),
        for (final (p, perek) in perakim.indexed)
          (
            id: 11 + s * 10 + p,
            parent: 10 + s * 10,
            level: 2,
            text: 'פרק $perek',
          ),
      ],
    ];
    final heRefs = {
      1: {
        for (final (s, shmaatta) in ['א', 'ב'].indexed)
          for (final (p, perek) in perakim.indexed)
            for (final (i, para) in perakim.indexed)
              1000 + s * 100 + p * 10 + i:
                  '$title, שמעתתא $shmaatta,  $perek, $para',
      },
    };

    test('"שמעתתא א ח" הוא פרק ח בשמעתתא א, לא קטע ח בפרק א', () async {
      final repo = buildRepo(
        await seedDb({1: (title, toc)}),
        {1: title},
        heRefs: heRefs,
      );
      for (final query in [
        'שמעתתא א ח',
        '$title א ח',
        '$title שמעתתא א ח',
      ]) {
        final rows = await repo.findRefs(query);
        expect(rows.first.reference, '$title שמעתתא א פרק ח', reason: query);
        expect(rows.where((r) => r.isSourceLine), isEmpty, reason: query);
      }
    });

    test('"שב שמעתתא א ח ג" מגיע לשורה', () async {
      final repo = buildRepo(
        await seedDb({1: (title, toc)}),
        {1: title},
        heRefs: heRefs,
      );
      final rows = await repo.findRefs('$title א ח ג');
      expect(rows.first.isSourceLine, isTrue);
      expect(rows.first.reference, '$title, שמעתתא א,  ח, ג');
    });
  });
}
