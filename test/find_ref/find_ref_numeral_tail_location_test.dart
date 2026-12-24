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
    Map<int, String> titles, {
    Map<int, String> aliases = const {},
    Map<int, Map<int, String>> heRefs = const {},
    List<Map<String, dynamic>> altToc = const [],
    double Function(int id)? orderIndex,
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
      getTocEntriesForReference: (id, title, {queryTokens}) => seforim
          .getTocEntriesForReference(id, title, queryTokens: queryTokens),
      getAltTocEntriesForReference: (id, title, {queryTokens}) async => [],
      getAltStructureBookIds: () async => [],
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
  // "דברים" מגיע רק עד פרק טו, ו"דברים טובים על קהלת" מכיל גם פרק ז (כמו
  // בקטלוג הבדיקה של הסקירה ל-#8014).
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
  };
  final titles = {
    for (final MapEntry(key: id, value: (title, _)) in books.entries) id: title,
  };
  const aliases = {8: 'לקט נ"ח'};
  // פסוק ב בפרק טו של דברים, כמו בספרייה: שורה עם heRef ולא ערך בתוכן.
  const heRefs = {
    2: {5: 'דברים טו, ב'},
  };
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

  Future<FindRefRepository> repo() async => buildRepo(
    await seedDb(books),
    titles,
    aliases: aliases,
    heRefs: heRefs,
    altToc: altToc,
  );

  test('מספר שהוא תחילת מילה בשם ספר אחר הוא מיקום בספר שנקרא בשמו', () async {
    final r = await repo();
    for (final (query, expected) in [
      ('דברים טו', 'דברים פרק טו'),
      ('דברים טו:', 'דברים פרק טו'),
      ('דברים טו ב', 'דברים טו, ב'),
      ('משלי י', 'משלי פרק י'),
    ]) {
      final rows = await r.findRefs(query);
      expect(rows.first.reference, expected, reason: query);
    }
  });

  test('הספר שרק מתחיל באותן אותיות נשאר ברשימה, אחרי המיקום', () async {
    final r = await repo();
    final references = [
      for (final row in await r.findRefs('דברים טו')) row.reference,
    ];
    expect(references, containsAll(['דברים פרק טו', 'דברים טובים על קהלת']));
    expect(
      references.indexOf('דברים פרק טו'),
      lessThan(references.indexOf('דברים טובים על קהלת')),
    );
  });

  test('בלי מיקום מאומת בספר, התוצאות זהות לתוצאות שלפני התיקון', () async {
    final r = await repo();
    // הרשימות כפי שהן ב-dev (4badfe05e).
    for (final (query, expected) in [
      ('שמות רב', ['שמות רבה', 'ספר הזהר פרשת שמות ותרד בת פרעה פסקה רב']),
      ('דברים רב', ['דברים רבה']),
      ('דברים טובים', ['דברים טובים על קהלת']),
    ]) {
      final rows = await r.findRefs(query);
      expect([for (final row in rows) row.reference], expected, reason: query);
    }
  });

  test('תוצאות קיימות אינן נעלמות כשנוסף מיקום מאומת', () async {
    final r = await repo();
    final references = [
      for (final row in await r.findRefs('משלי י')) row.reference,
    ];
    expect(references, containsAll(['משלי פרק י', 'משלי יעקב פרק י']));
  });

  test('מיקום חלקי אינו דוחק התאמה מלאה', () async {
    final r = await repo();
    final rows = await r.findRefs('דברים טו ז');
    expect(rows.first.reference, 'דברים טובים על קהלת פרק ז');
  });

  test('כינוי מדויק נשאר ראשון גם כשיש מיקום בשם קצר יותר', () async {
    final r = await repo();
    final rows = await r.findRefs('לקט נ"ח');
    expect(rows.first.title, 'לקט נחמד');
  });

  test('מספר שמתאים לכמה ערכים בספר אינו מוסיף דבר', () async {
    final r = await repo();
    final rows = await r.findRefs('אור הישר י');
    // הרשימה כפי שהיא ב-dev.
    expect([for (final row in rows) row.reference], ['אור הישר ירושלמי']);
  });

  test('מיקום בלי תוצאות אחרות אינו דוחק השלמה של המילה הקטועה', () async {
    // 120 ספרים באותו מקום במדף שמתחילים ב"באר שבע ע": ההשלמות ממלאות את
    // התקרה (100), והמיקום נוסף לפניהן בלי לדחוק אף אחת.
    final many = <int, (String, _Toc)>{
      1: ('באר שבע', [(id: 1, parent: null, level: 1, text: 'סימן ע')]),
      for (var i = 2; i <= 121; i++) i: ('באר שבע על ספר $i', const []),
    };
    final r = buildRepo(
      await seedDb(many),
      {
        for (final MapEntry(key: id, value: (title, _)) in many.entries)
          id: title,
      },
      orderIndex: (id) => id == 1 ? 1 : 999,
    );
    final rows = await r.findRefs('באר שבע ע');
    expect(rows.first.reference, 'באר שבע סימן ע');
    expect(rows.length, 101);
  });

  test('מספר שמתאים לערך רדוד ולערך עמוק במקום אחר אינו מוסיף דבר', () async {
    // "סימן י" בחלק רביעי (רמה 1) וגם בתוך חלק ראשון (רמה 2), כמו ב"אמרי
    // בינה" שבספרייה: המספר אינו מציין מקום אחד בספר.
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
    final rows = await r.findRefs('אמרי בינה י');
    // הרשימה כפי שהיא ב-dev.
    expect(
      [for (final row in rows) row.reference],
      [
        'אמרי בינה יורה דעה סימן י',
      ],
    );
  });
}
