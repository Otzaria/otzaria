import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/find_ref/repository/db_reference_result.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/utils/text/ref_key.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';

class _MockDataRepository extends Mock implements DataRepository {}

typedef _Toc = List<({int id, int? parent, int level, String text})>;

/// ערך AltToc: [line] הוא מזהה ערך ה-TOC שבשורה שלו, [number] כמו
/// `alt_toc_entry_number` בספרייה.
typedef _Alt =
    List<({int id, int? parent, String text, int? line, int? number})>;

/// issue #7955 — מספר אחרי שם ספר מדויק הוא מיקום בספר, גם כשהוא תחילת מילה
/// בשם של ספר אחר ("דברים טו" ו"דברים טובים על קהלת"): רק כשה-worker מוכיח
/// מהמבנה של הספר שזה היעד היחיד בו, והרשימה שלפני התיקון נשארת אחריו כמות
/// שהיא.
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

  Future<SeforimRepository> seedDb(
    Map<int, (String, _Toc)> books, {
    Map<int, _Alt> alt = const {},
  }) async {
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
    if (alt.isNotEmpty) {
      db.execute(
        'CREATE TABLE IF NOT EXISTS alt_toc_entry_number '
        '(altTocEntryId INTEGER PRIMARY KEY NOT NULL, number INTEGER NOT NULL)',
      );
    }
    for (final MapEntry(key: bookId, value: entries) in alt.entries) {
      db.execute(
        "INSERT INTO alt_toc_structure(id,bookId,key) VALUES(?,?,'alt')",
        [bookId, bookId],
      );
      for (final e in entries) {
        final id = bookId * 1000 + e.id;
        final textId = textIds.putIfAbsent(e.text, () {
          db.execute('INSERT INTO tocText(id,text) VALUES(?,?)', [
            textIds.length + 1,
            e.text,
          ]);
          return textIds.length + 1;
        });
        db.execute(
          'INSERT INTO alt_toc_entry(id,structureId,parentId,textId,level,lineId) '
          'VALUES(?,?,?,?,?,?)',
          [
            id,
            bookId,
            e.parent == null ? null : bookId * 1000 + e.parent!,
            textId,
            e.parent == null ? 0 : 1,
            e.line == null ? null : bookId * 1000 + e.line!,
          ],
        );
        if (e.number case final number?) {
          db.execute('INSERT INTO alt_toc_entry_number VALUES(?,?)', [
            id,
            number,
          ]);
        }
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
    double Function(int id)? orderIndex,
    List<List<String>?>? tocCalls,
    bool locate = true,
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
      getAltTocEntriesForReference: (id, title, {queryTokens}) =>
          seforim.getAltTocEntriesForReference(
            id,
            title,
            queryTokens: queryTokens,
          ),
      getAltStructureBookIds: seforim.getAltStructureBookIds,
      // [locate] false: הרשימה כפי שהיא בלי המיקום, כלומר כמו ב-dev.
      getSoleTocLocation: (id, title, tokens, {amudTokens = 0}) async => locate
          ? seforim.getSoleTocLocation(
              id,
              title,
              tokens,
              amudTokens: amudTokens,
            )
          : null,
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
    // "שער א" בשורש, ו"פרק א" בתוך שער אחר (כמו ב"עץ חיים" שבספרייה).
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
    // שני ערכים עצמאיים, אחד מתחיל בטקסט של השני (סקירת #8232).
    15: (
      'שערי קדושה',
      [
        (id: 1, parent: null, level: 1, text: 'שער ג'),
        (id: 2, parent: null, level: 1, text: 'שער ג נספח'),
      ],
    ),
    16: ('שערי קדושה גדולים', [(id: 1, parent: null, level: 1, text: 'פרק א')]),
    // צאצא אמיתי לפי parentId הוא אותו יעד.
    17: (
      'חובות',
      [
        (id: 1, parent: null, level: 1, text: 'שער יג'),
        (id: 2, parent: 1, level: 2, text: 'פרק יג'),
      ],
    ),
    18: ('חובות יגיעים', [(id: 1, parent: null, level: 1, text: 'פרק א')]),
    // ספר דפים שיש בו רק עמוד א של דף ה (סקירת #8232: "דף ה." ל"ה:").
    19: (
      'זבחים',
      [
        (id: 1, parent: null, level: 1, text: 'דף ד:'),
        (id: 2, parent: null, level: 1, text: 'דף ה.'),
      ],
    ),
    20: ('זבחים הלכות', [(id: 1, parent: null, level: 1, text: 'פרק א')]),
  };
  final titles = {
    for (final MapEntry(key: id, value: (title, _)) in books.entries) id: title,
  };
  const aliases = {8: 'לקט נ"ח'};

  Future<FindRefRepository> repo({
    Map<int, _Alt> alt = const {},
    bool locate = true,
  }) async => buildRepo(
    await seedDb(books, alt: alt),
    titles,
    aliases: aliases,
    locate: locate,
  );

  Future<List<String>> refs(FindRefRepository r, String query) async => [
    for (final row in await r.findRefs(query)) row.reference,
  ];

  /// הרשימה בלי המיקום: מה ש-dev מחזיר לאותה שאילתה.
  Future<List<String>> devRefs(String query, {Map<int, _Alt> alt = const {}}) =>
      repo(alt: alt, locate: false).then((r) => refs(r, query));

  test('מספר שהוא תחילת מילה בשם ספר אחר הוא מיקום בספר שנקרא בשמו', () async {
    final r = await repo();
    for (final (query, expected) in [
      ('דברים טו', 'דברים פרק טו'),
      ('משלי י', 'משלי פרק י'),
      // אין בדברים כותרות עמוד: סימן העמוד נשמט רק אחרי שלא נמצא לו יעד.
      ('דברים טו:', 'דברים פרק טו'),
      ('חובות יג', 'חובות שער יג'),
    ]) {
      final located = await refs(r, query);
      expect(located.first, expected, reason: query);
      expect(
        located.skip(1),
        (await devRefs(query)).where((ref) => ref != expected),
        reason: query,
      );
    }
    // הרשימות של dev עצמן (29ee380c6).
    expect(await devRefs('דברים טו'), ['דברים טובים על קהלת']);
    expect(await devRefs('משלי י'), ['משלי יעקב פרק י']);
  });

  test('בלי יעד יחיד בספר שנקרא בשמו, התוצאות זהות ל-dev', () async {
    final r = await repo();
    for (final query in [
      'שמות רב',
      'דברים רב',
      'דברים טובים',
      // מיקום חלקי: בפרק טו של דברים אין ז.
      'דברים טו ז',
      // כינוי מדויק לשם הארוך.
      'לקט נ"ח',
      // "פרק עשירי" בשתי הלכות.
      'אור הישר י',
      // "שער א" בשורש ו"פרק א" בשער ב.
      'עץ חיים א',
      // "שער ג" ו"שער ג נספח" הם שני ערכים, לא ערך וצאצא.
      'שערי קדושה ג',
    ]) {
      expect(await refs(r, query), await devRefs(query), reason: query);
    }
    expect(await devRefs('אור הישר י'), ['אור הישר ירושלמי']);
    expect(await devRefs('עץ חיים א'), ['עץ חיים אבולעפיה']);
  });

  test('ערכים עצמאיים שאחד מתחיל בטקסט של השני הם שני יעדים', () async {
    final seforim = await seedDb(books);
    expect(
      await seforim.getSoleTocLocation(15, 'שערי קדושה', const ['ג']),
      isNull,
    );
    // צאצא לפי parentId: אותו יעד, והיעד הוא הערך העליון.
    expect(
      (await seforim.getSoleTocLocation(17, 'חובות', const [
        'יג',
      ]))?['reference'],
      'חובות שער יג',
    );
  });

  test('ערך AltToc שמתאים במספר הפרק שלו במקום אחר מבטל את המיקום', () async {
    // "כיצד מערימין" עם מספר פרק 15 (alt_toc_entry_number), בלי המספר בטקסט.
    _Alt chapterAt(int line) => [
      (id: 1, parent: null, text: 'כיצד מערימין', line: line, number: 15),
    ];
    final elsewhere = await repo(alt: {2: chapterAt(1)});
    expect(
      await refs(elsewhere, 'דברים טו'),
      await devRefs('דברים טו', alt: {2: chapterAt(1)}),
    );
    // באותה שורה של פרק טו: אותו מקום.
    final same = await repo(alt: {2: chapterAt(2)});
    expect((await refs(same, 'דברים טו')).first, 'דברים פרק טו');
  });

  test('ערך AltToc מתאים בתוך ערך שאינו מתאים נבדק גם הוא', () async {
    // "סדר טו" תחת "חלק שני": אין לו התאמה בטקסט של העלה בלבד.
    final alt = <int, _Alt>{
      2: [
        (id: 1, parent: null, text: 'סדר טו', line: 1, number: null),
        (id: 2, parent: 1, text: 'עליה א', line: 1, number: null),
      ],
    };
    final r = await repo(alt: alt);
    expect(await refs(r, 'דברים טו'), await devRefs('דברים טו', alt: alt));
  });

  test('סימן עמוד שאין לו יעד בספר דפים אינו נשמט', () async {
    final r = await repo();
    // "ה:" אינו "דף ה.".
    expect(await refs(r, 'זבחים ה:'), await devRefs('זבחים ה:'));
    expect(
      await refs(r, 'זבחים ה:'),
      isNot(contains('זבחים דף ה.')),
    );
    // "ה." הוא היעד היחיד שלו.
    expect((await refs(r, 'זבחים ה.')).first, 'זבחים דף ה.');
  });

  test('תוצאה ממסד אחר באותו bookId ובאותה הפניה אינה נמחקת', () {
    const located = DbReferenceResult(
      title: 'דברים',
      reference: 'דברים פרק טו',
      segment: 1,
      bookId: 2,
    );
    final attached = located.copyWith(source: BookSource.attached('lib'));
    expect(FindRefRepository.withLocationFirst(located, [attached, located]), [
      located,
      attached,
    ]);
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

  test('כל תוכן העניינים לא עובר מה-worker', () async {
    final calls = <List<String>?>[];
    final r = buildRepo(await seedDb(books), titles, tocCalls: calls);
    for (final query in ['דברים טו', 'אור הישר י', 'דברים טובים']) {
      await r.findRefs(query);
    }
    expect(calls.where((tokens) => tokens == null || tokens.isEmpty), isEmpty);
  });

  group('סקירת #8297', () {
    Future<List<String>> refsOf(
      Map<int, (String, _Toc)> shelf,
      String query, {
      Map<int, _Alt> alt = const {},
      Map<int, String> aliases = const {},
      bool locate = true,
    }) async => refs(
      buildRepo(
        await seedDb(shelf, alt: alt),
        {
          for (final MapEntry(key: id, value: (title, _)) in shelf.entries)
            id: title,
        },
        aliases: aliases,
        locate: locate,
      ),
      query,
    );

    test('דף ועמוד נבדקים לפי הסדר: "ב." אינו "דף א:"', () async {
      Map<int, (String, _Toc)> shelf(List<String> pages) => {
        1: (
          'זבחים',
          [
            for (final (i, page) in pages.indexed)
              (id: i + 1, parent: null, level: 1, text: page),
          ],
        ),
        2: ('זבחים ביאור', [(id: 1, parent: null, level: 1, text: 'פרק א')]),
      };
      // "דף א:" ו"דף ב.": "ב." הוא "דף ב." בלבד.
      final both = shelf(['דף א:', 'דף ב.']);
      expect((await refsOf(both, 'זבחים ב.')).first, 'זבחים דף ב.');
      // רק "דף א:": אין יעד ל"ב.", והרשימה זהה ל-dev.
      final onlyA = shelf(['דף א:', 'דף ג.']);
      final located = await refsOf(onlyA, 'זבחים ב.');
      expect(located, await refsOf(onlyA, 'זבחים ב.', locate: false));
      expect(located, isNot(contains('זבחים דף א:')));
      final seforim = await seedDb(both);
      expect(
        (await seforim.getSoleTocLocation(1, 'זבחים', const [
          'ב',
          'א',
        ], amudTokens: 1))?['reference'],
        'זבחים דף ב.',
      );
      // ה-worker עצמו: "ב." אינו "דף א:".
      expect(
        await (await seedDb(onlyA)).getSoleTocLocation(1, 'זבחים', const [
          'ב',
          'א',
        ], amudTokens: 1),
        isNull,
      );
    });

    test('דף מקוצר ב-AltToc שמצביע לשורה אחרת מבטל את המיקום', () async {
      const shelf = {
        1: (
          'זבחים',
          [
            (id: 1, parent: null, level: 1, text: 'דף ב.'),
            (id: 2, parent: null, level: 1, text: 'דף ג.'),
          ],
        ),
        2: ('זבחים ביאור', [(id: 1, parent: null, level: 1, text: 'פרק א')]),
      };
      const alt = {
        1: [(id: 1, parent: null, text: 'ב.', line: 2, number: null)],
      };
      final seforim = await seedDb(shelf, alt: alt);
      expect(
        await seforim.getSoleTocLocation(
          1,
          'זבחים',
          const ['ב', 'א'],
          amudTokens: 1,
        ),
        isNull,
      );
      expect((await refsOf(shelf, 'זבחים ב.')).first, 'זבחים דף ב.');
      expect(
        await refsOf(shelf, 'זבחים ב.', alt: alt),
        await refsOf(shelf, 'זבחים ב.', alt: alt, locate: false),
      );
    });

    test('בלי סימן עמוד, צד העמוד אינו מספר: "ב" אינו "דף ד:"', () async {
      // כמו "הגהות הב"ח על רי"ף מכות" ב-v44: רק "דף א." ו"דף ד:".
      Map<int, (String, _Toc)> shelf(List<String> pages) => {
        1: (
          'זבחים',
          [
            for (final (i, page) in pages.indexed)
              (id: i + 1, parent: null, level: 1, text: page),
          ],
        ),
        2: ('זבחים ביאור', [(id: 1, parent: null, level: 1, text: 'פרק א')]),
      };
      final pages = shelf(['דף א.', 'דף ד:']);
      final located = await refsOf(pages, 'זבחים ב');
      expect(located, await refsOf(pages, 'זבחים ב', locate: false));
      expect(located, isNot(contains('זבחים דף ד:')));
      expect(
        await (await seedDb(
          pages,
        )).getSoleTocLocation(1, 'זבחים', const ['ב']),
        isNull,
      );
      // "דף ב עמוד א": גם "עמוד" והצד אינם מספר.
      final words = shelf(['דף ד עמוד ב']);
      expect(
        await (await seedDb(
          words,
        )).getSoleTocLocation(1, 'זבחים', const ['ב']),
        isNull,
      );
      // מספר הדף עצמו עדיין מיקום.
      expect(
        (await (await seedDb(
          pages,
        )).getSoleTocLocation(1, 'זבחים', const ['ד']))?['reference'],
        'זבחים דף ד:',
      );
    });

    test('עמוד בספר פרקים אינו "פסוק ב" בתוך הפרק', () async {
      final shelf = <int, (String, _Toc)>{
        1: books[1]!,
        2: (
          'דברים',
          [
            (id: 1, parent: null, level: 1, text: 'פרק יד'),
            (id: 2, parent: null, level: 1, text: 'פרק טו'),
            (id: 3, parent: 2, level: 2, text: 'פסוק א'),
            (id: 4, parent: 2, level: 2, text: 'פסוק ב'),
          ],
        ),
      };
      // אין בספר כותרות דף: סימן העמוד נשמט, והיעד הוא הפרק כולו.
      expect((await refsOf(shelf, 'דברים טו:')).first, 'דברים פרק טו');
      final seforim = await seedDb(shelf);
      expect(
        (await seforim.getSoleTocLocation(2, 'דברים', const [
          'טו',
          'ב',
        ], amudTokens: 1))?['reference'],
        'דברים פרק טו',
      );
    });

    test('כינוי מדויק של ספר אחר (isExactAlias) מונע ייחוס לספר אחד', () async {
      final shelf = <int, (String, _Toc)>{
        1: books[1]!,
        2: books[2]!,
        7: books[7]!,
      };
      // "דברים" הוא גם כינוי של "דברים רבה": שתי התאמות מדויקות.
      const alias = {7: 'דברים'};
      expect(
        await refsOf(shelf, 'דברים טו', aliases: alias),
        await refsOf(shelf, 'דברים טו', aliases: alias, locate: false),
      );
      expect(
        await refsOf(shelf, 'דברים טו', aliases: alias),
        isNot(contains('דברים פרק טו')),
      );
    });

    test('כינוי אינו מוכיח את הספר: אין מיקום בכרך שרירותי', () async {
      // ב-v44 כינוי כללי שייך לפעמים לכרך אחד בלבד ("תשובות הרשבא" לחלק ד,
      // "טורי זהב" לחושן משפט, "תשובות" לתשובות הרדב"ז חלק א). רק הכותרת
      // המלאה של הספר מוכיחה שזה הספר.
      final shelf = <int, (String, _Toc)>{
        1: books[1]!,
        2: ('ספר דברים חלק ב', books[2]!.$2),
      };
      const alias = {2: 'דברים'};
      final located = await refsOf(shelf, 'דברים טו', aliases: alias);
      expect(
        located,
        await refsOf(shelf, 'דברים טו', aliases: alias, locate: false),
      );
      expect(located, isNot(contains('ספר דברים חלק ב פרק טו')));
    });

    Map<int, (String, _Toc)> chapters(List<String> names) => {
      1: books[1]!,
      2: (
        'דברים',
        [
          for (final (i, name) in names.indexed)
            (id: i + 1, parent: null, level: 1, text: name),
        ],
      ),
    };

    test('כותרת AltToc בלי שורת יעד אינה יעד מתחרה', () async {
      // פרק טו בשורה השנייה. בגלגול הקודם הכותרת שבלי שורה נספרה כיעד 0.
      final shelf = chapters(['פרק יד', 'פרק טו', 'פרק טז']);
      final lineless = <int, _Alt>{
        2: [(id: 1, parent: null, text: 'סדר טו', line: null, number: null)],
      };
      expect(
        (await refsOf(shelf, 'דברים טו', alt: lineless)).first,
        'דברים פרק טו',
      );
    });

    test('ערך בתוך כותרת AltToc בלי שורה נבדק לפי השורה שלו', () async {
      // פרק טו בשורה הראשונה (0), והערך שבתוך הכותרת מצביע על פרק טז: יעד
      // מתחרה. בגלגול הקודם הכותרת נחשבה לאותו יעד, והערך שבתוכה לא נבדק.
      final shelf = chapters(['פרק טו', 'פרק טז']);
      final hidden = <int, _Alt>{
        2: [
          (id: 1, parent: null, text: 'סדר טו', line: null, number: null),
          (id: 2, parent: 1, text: 'עליה א', line: 2, number: null),
        ],
      };
      expect(
        await refsOf(shelf, 'דברים טו', alt: hidden),
        await refsOf(shelf, 'דברים טו', alt: hidden, locate: false),
      );
    });

    test('AltToc לא נבנה לפני שיש יעד יחיד בתוכן העניינים', () async {
      final alt = <int, _Alt>{
        2: [(id: 1, parent: null, text: 'סדר א', line: 1, number: null)],
        11: [(id: 1, parent: null, text: 'סדר א', line: 1, number: null)],
      };
      final seforim = await seedDb(books, alt: alt);
      // שני יעדים ("פרק עשירי" בשתי הלכות), ובלי יעד ("ז" בדברים).
      expect(
        await seforim.getSoleTocLocation(11, 'אור הישר', const ['י']),
        isNull,
      );
      expect(
        await seforim.getSoleTocLocation(2, 'דברים', const ['ז']),
        isNull,
      );
      expect(seforim.debugAltTocCachedBookIds, isEmpty);
      // יעד יחיד: רק עכשיו נבדק ה-AltToc.
      expect(
        (await seforim.getSoleTocLocation(2, 'דברים', const [
          'טו',
        ]))?['reference'],
        'דברים פרק טו',
      );
      expect(seforim.debugAltTocCachedBookIds, [2]);
    });
  });
}
