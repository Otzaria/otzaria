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
/// בשם של ספר אחר ("דברים טו" ו"דברים טובים על קהלת"): רק כשזה המקום היחיד
/// בספר שמתאים למספר, והרשימה שלפני התיקון נשארת אחריו כמות שהיא.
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
    Map<int, String> titles, {
    Map<int, String> aliases = const {},
    Map<int, Map<int, String>> heRefs = const {},
    List<Map<String, dynamic>> altToc = const [],
    Map<int, List<Map<String, dynamic>>> bookAltToc = const {},
    double Function(int id)? orderIndex,
    List<List<String>?>? tocCalls,
  }) {
    final repo = FindRefRepository(
      dataRepository: _MockDataRepository(),
      isReferenceBooksCacheLoaded: () => true,
      warmUpReferenceBooksCache: () async {},
      searchReferenceBooks: (query, {int limit = 50}) => [
        for (final MapEntry(key: id, value: title) in titles.entries)
          if (normalizeForFindRefMatch(title) case final normalized)
            if (aliases[id] case final alias?
                when normalizeForFindRefMatch(alias) == query)
              // כינוי מדויק שהוא גם תחילת הכותרת: דרגה 1 עם isExactAlias.
              ReferenceBookHit(
                bookId: id,
                title: title,
                normalizedTitle: normalized,
                filePath: '',
                fileType: 'txt',
                matchRank: normalized.startsWith(query) ? 1 : 3,
                matchedTerm: alias,
                isExactAlias: true,
                orderIndex: orderIndex?.call(id) ?? id.toDouble(),
              )
            else if (normalized.contains(query))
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
                orderIndex: orderIndex?.call(id) ?? id.toDouble(),
              ),
      ],
      getCategoryPathSync: (id) => _categoryPaths[id],
      getTocEntriesForReference: (id, title, {queryTokens}) {
        tocCalls?.add(queryTokens);
        return seforim.getTocEntriesForReference(
          id,
          title,
          queryTokens: queryTokens,
        );
      },
      // כמו במסד: רק ערכים שכל המילים בנתיב שלהם.
      getAltTocEntriesForReference: (id, title, {queryTokens}) async => [
        for (final entry in bookAltToc[id] ?? const <Map<String, dynamic>>[])
          if ((queryTokens ?? const <String>[]).every(
            (token) =>
                (entry['reference'] as String).split(' ').contains(token),
          ))
            entry,
      ],
      getAltStructureBookIds: () async => bookAltToc.keys.toList(),
      getAllAltTocFlatEntries: () async => altToc,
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
  // "דברים" מגיע רק עד פרק טו, ו"דברים טובים על קהלת" מכיל גם פרק ז.
  final books = <int, (String, _Toc)>{
    1: (
      'דברים טובים על קהלת',
      [
        (id: 1, parent: null, level: 1, text: 'פרק ב'),
        (id: 2, parent: null, level: 1, text: 'פרק ז'),
      ],
    ),
    2: (
      'דברים',
      [
        (id: 1, parent: null, level: 1, text: 'פרק יד'),
        (id: 2, parent: null, level: 1, text: 'פרק טו'),
      ],
    ),
    3: (
      'משלי יעקב',
      [
        (id: 1, parent: null, level: 1, text: 'פרק א'),
        (id: 2, parent: null, level: 1, text: 'פרק י'),
      ],
    ),
    4: ('משלי', [(id: 1, parent: null, level: 1, text: 'פרק י')]),
    5: ('שמות רבה', [(id: 1, parent: null, level: 1, text: 'פרשה א')]),
    6: ('שמות', [(id: 1, parent: null, level: 1, text: 'פרק א')]),
    7: ('דברים רבה', [(id: 1, parent: null, level: 1, text: 'פרשה א')]),
    8: ('לקט נחמד', [(id: 1, parent: null, level: 1, text: 'פרק א')]),
    9: ('לקט', [(id: 1, parent: null, level: 1, text: 'פרק נח')]),
    10: ('ספר הזהר', [(id: 1, parent: null, level: 1, text: 'הקדמה')]),
    // "פרק עשירי" בשתי הלכות: "אור הישר י" אינו מציין מקום אחד בספר.
    11: (
      'אור הישר',
      [
        (id: 1, parent: null, level: 1, text: 'הלכות שבת'),
        (id: 2, parent: 1, level: 2, text: 'פרק עשירי'),
        (id: 3, parent: null, level: 1, text: 'הלכות עירובין'),
        (id: 4, parent: 3, level: 2, text: 'פרק עשירי'),
      ],
    ),
    12: ('אור הישר ירושלמי', [(id: 1, parent: null, level: 1, text: 'פרק א')]),
    // "שער א" בשורש, ו"פרק א" בתוך שער אחר (כמו ב"עץ חיים" שבספרייה):
    // החיפוש ההיררכי נעצר ב"שער א", אבל זה אינו המקום היחיד.
    13: (
      'עץ חיים',
      [
        (id: 1, parent: null, level: 1, text: 'שער א'),
        (id: 2, parent: 1, level: 2, text: 'ענף ב'),
        (id: 3, parent: null, level: 1, text: 'שער ב'),
        (id: 4, parent: 3, level: 2, text: 'פרק א'),
      ],
    ),
    14: (
      'עץ חיים אבולעפיה',
      [(id: 1, parent: null, level: 1, text: 'פרק ג')],
    ),
  };
  final titles = {
    for (final MapEntry(key: id, value: (title, _)) in books.entries) id: title,
  };
  const aliases = {8: 'לקט נ"ח'};
  // "פסקה ר"ב" בזהר, כמו התוצאה של "שמות רב" שנעלמה ב-#8014.
  final altToc = [
    {
      'bookId': 10,
      'bookTitle': 'ספר הזהר',
      'bookOrderIndex': 10.0,
      'reference': 'פרשת שמות ותרד בת פרעה פסקה רב',
      'segment': 1,
      'level': 2,
    },
  ];

  Future<FindRefRepository> repo() async =>
      buildRepo(await seedDb(books), titles, aliases: aliases, altToc: altToc);

  Future<List<String>> refs(FindRefRepository r, String query) async => [
    for (final row in await r.findRefs(query)) row.reference,
  ];

  test('מספר שהוא תחילת מילה בשם ספר אחר הוא מיקום בספר שנקרא בשמו', () async {
    final r = await repo();
    for (final (query, expected) in [
      ('דברים טו', 'דברים פרק טו'),
      ('דברים טו:', 'דברים פרק טו'),
      ('משלי י', 'משלי פרק י'),
    ]) {
      expect((await refs(r, query)).first, expected, reason: query);
    }
  });

  test('אחרי המיקום, הרשימה זהה לרשימה שלפני התיקון', () async {
    final r = await repo();
    // הרשימות כפי שהן ב-dev (5d1510840).
    for (final (query, dev) in [
      ('דברים טו', ['דברים טובים על קהלת']),
      ('דברים טו:', ['דברים טובים על קהלת פרק ב']),
      ('משלי י', ['משלי יעקב פרק י']),
    ]) {
      expect((await refs(r, query)).skip(1), dev, reason: query);
    }
  });

  test('בלי מקום יחיד בספר שנקרא בשמו, התוצאות זהות ל-dev', () async {
    final r = await repo();
    // הרשימות כפי שהן ב-dev (5d1510840).
    for (final (query, dev) in [
      ('שמות רב', ['שמות רבה', 'ספר הזהר פרשת שמות ותרד בת פרעה פסקה רב']),
      ('דברים רב', ['דברים רבה']),
      ('דברים טובים', ['דברים טובים על קהלת']),
      // מיקום חלקי: בפרק טו של דברים אין ז.
      ('דברים טו ז', ['דברים טובים על קהלת פרק ז', 'דברים פרק טו']),
      // כינוי מדויק לשם הארוך.
      ('לקט נ"ח', ['לקט נחמד']),
      // "פרק עשירי" בשתי הלכות.
      ('אור הישר י', ['אור הישר ירושלמי']),
      // "שער א" בשורש ו"פרק א" בשער ב: החיפוש ההיררכי נעצר בראשון.
      ('עץ חיים א', ['עץ חיים אבולעפיה']),
    ]) {
      expect(await refs(r, query), dev, reason: query);
    }
  });

  test('מספר שמתאים לערך רדוד ולערך עמוק במקום אחר אינו מוסיף דבר', () async {
    // "סימן י" בחלק רביעי (רמה 2) וגם עמוק יותר בחלק שני, כמו ב"אמרי בינה".
    final ambiguous = <int, (String, _Toc)>{
      1: (
        'אמרי בינה',
        [
          (id: 1, parent: null, level: 1, text: 'חלק שני'),
          (id: 2, parent: 1, level: 2, text: 'שאלות'),
          (id: 3, parent: 2, level: 3, text: 'סימן י'),
          (id: 4, parent: null, level: 1, text: 'חלק רביעי'),
          (id: 5, parent: 4, level: 2, text: 'סימן י'),
        ],
      ),
      2: (
        'אמרי בינה יורה דעה',
        [(id: 1, parent: null, level: 1, text: 'סימן י')],
      ),
    };
    final r = buildRepo(await seedDb(ambiguous), {
      for (final MapEntry(key: id, value: (title, _)) in ambiguous.entries)
        id: title,
    });
    expect(await refs(r, 'אמרי בינה י'), ['אמרי בינה יורה דעה סימן י']);
  });

  test('ערך AltToc שמתאים למספר במקום אחר מבטל את המיקום', () async {
    final seforim = await seedDb(books);
    // פרק טו של דברים הוא השורה 1.
    Future<List<String>> withAlt(int segment) => refs(
      buildRepo(
        seforim,
        titles,
        bookAltToc: {
          2: [
            {
              'reference': 'סדר טו',
              'segment': segment,
              'level': 1,
              'dbLineId': 2000 + segment,
            },
          ],
        },
      ),
      'דברים טו',
    );
    expect(await withAlt(0), ['דברים טובים על קהלת']);
    // אותה שורה היא אותו מקום.
    expect(await withAlt(1), ['דברים פרק טו', 'דברים טובים על קהלת']);
  });

  test('המיקום אינו דוחק אף תוצאה כשהרשימה מלאה עד התקרה', () async {
    // 120 ספרים שמתחילים ב"דברים טו": ב-dev הם ממלאים את התקרה (20).
    Map<int, (String, _Toc)> many(String chapter) => {
      1: ('דברים', [(id: 1, parent: null, level: 1, text: chapter)]),
      for (var i = 2; i <= 121; i++)
        i: (
          'דברים טובים $i',
          [(id: 1, parent: null, level: 1, text: 'פרק א')],
        ),
    };
    Future<List<String>> run(String chapter) async {
      final shelf = many(chapter);
      return refs(
        buildRepo(await seedDb(shelf), {
          for (final MapEntry(key: id, value: (title, _)) in shelf.entries)
            id: title,
        }),
        'דברים טו',
      );
    }

    final dev = await run('פרק יד');
    expect(dev, hasLength(20));
    final located = await run('פרק טו');
    expect(located.first, 'דברים פרק טו');
    expect(located.skip(1), dev);
  });

  test('בלי מספר אחרי שם ספר אין קריאה של כל תוכן העניינים', () async {
    final calls = <List<String>?>[];
    final r = buildRepo(await seedDb(books), titles, tocCalls: calls);
    await r.findRefs('דברים טובים');
    await r.findRefs('שמות רבה');
    expect(calls.where((tokens) => tokens == null || tokens.isEmpty), isEmpty);
  });
}
