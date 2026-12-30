import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/find_ref/repository/db_reference_result.dart';
import 'package:otzaria/find_ref/repository/find_ref_db_isolate.dart';
import 'package:otzaria/find_ref/repository/find_ref_ranking.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';

import 'support/seeded_reference_library.dart';

/// מסלול הרב-מילי שולח את תוכן העניינים של כל הספרים המועמדים בבקשה אחת.
void main() {
  tearDown(resetSeededLibrary);

  const books = <SeedBook>[
    (id: 1, title: 'ספר ראשון', acronyms: []),
    (id: 2, title: 'ספר שני', acronyms: []),
    (id: 3, title: 'ספר שלישי', acronyms: []),
  ];

  // ערכי TOC/AltToc מזויפים; ערך מוחזר כשכל טוקני החיפוש בו.
  const tocByBook = <int, List<String>>{
    1: ['פרק א', 'פרק ב'],
    2: ['פרק א', 'סימן א'],
    3: ['פרק ג'],
  };
  const altByBook = <int, List<String>>{
    3: ['פרשה א', 'פרשה ב'],
  };

  List<Map<String, dynamic>> entriesFor(
    Map<int, List<String>> source,
    int bookId,
    String title,
    List<String>? tokens,
  ) {
    final refs = source[bookId] ?? const <String>[];
    return [
      for (var i = 0; i < refs.length; i++)
        if ((tokens ?? const []).every(refs[i].split(' ').contains))
          {
            'reference': '$title ${refs[i]}',
            'segment': i * 10,
            'level': 2,
            'dbLineId': bookId * 100 + i,
          },
    ];
  }

  Future<List<Map<String, dynamic>>> toc(
    int id,
    String title, {
    List<String>? queryTokens,
  }) async => entriesFor(tocByBook, id, title, queryTokens);

  Future<List<Map<String, dynamic>>> altToc(
    int id,
    String title, {
    List<String>? queryTokens,
  }) async => entriesFor(altByBook, id, title, queryTokens);

  FindRefRepository repoWith({
    Future<List<TocBatchResult>> Function(List<TocBatchRequest>)? batch,
    bool singleBookAllowed = true,
  }) {
    Never unexpected() => fail('בקשת TOC לספר בודד במקום בקשה מאוגדת');
    final repo = FindRefRepository(
      isReferenceBooksCacheLoaded: () => true,
      getAltStructureBookIds: () async => const [3],
      getTocEntriesForReference: (id, title, {queryTokens}) => singleBookAllowed
          ? toc(id, title, queryTokens: queryTokens)
          : unexpected(),
      getAltTocEntriesForReference: (id, title, {queryTokens}) =>
          singleBookAllowed
          ? altToc(id, title, queryTokens: queryTokens)
          : unexpected(),
      getTocForBooks: batch,
      getAllAltTocFlatEntries: () async => const [],
      getCategoryPath: (_) async => 'ספרייה',
    );
    addTearDown(repo.dispose);
    return repo;
  }

  Future<List<TocBatchResult>> fakeBatch(
    List<TocBatchRequest> requests,
  ) async => [
    for (final r in requests)
      (
        toc: await toc(r.bookId, r.bookTitle, queryTokens: r.queryTokens),
        altToc: r.altTocTokens == null
            ? const <Map<String, dynamic>>[]
            : await altToc(r.bookId, r.bookTitle, queryTokens: r.altTocTokens),
      ),
  ];

  List<String> describe(List<DbReferenceResult> results) => [
    for (final r in results)
      '${r.bookId}|${r.reference}|${r.segment}|${r.tocLevel}|${r.isAltToc}',
  ];

  test('שאילתה רב-מילית שולחת בקשת TOC מאוגדת אחת לכל הספרים', () async {
    seedLibrary(books);
    final batches = <List<TocBatchRequest>>[];
    final repo = repoWith(
      singleBookAllowed: false,
      batch: (requests) {
        batches.add(requests);
        return fakeBatch(requests);
      },
    );

    final results = await repo.findRefs('ספר פרק');

    expect(batches, hasLength(1));
    expect([for (final r in batches.single) r.bookId], [1, 2, 3]);
    expect(
      [for (final r in batches.single) r.altTocTokens],
      [
        null,
        null,
        ['פרק'],
      ],
      reason: 'AltToc מתבקש רק לספרים בעלי מבנה חלופי',
    );
    expect(describe(results), contains('3|ספר שלישי פרק ג|0|2|false'));
  });

  test('התוצאות זהות לאלה של בקשה נפרדת לכל ספר', () async {
    seedLibrary(books);
    final single = repoWith();
    final batched = repoWith(singleBookAllowed: false, batch: fakeBatch);

    for (final query in [
      'ספר פרק',
      'ספר פרק א',
      'ספר ראשון פרק ב',
      'ספר פרשה',
    ]) {
      expect(
        describe(await batched.findRefs(query)),
        describe(await single.findRefs(query)),
        reason: query,
      );
    }
  });

  test('ביטול בזמן שהבקשה המאוגדת רצה מבטל את החיפוש כולו', () async {
    seedLibrary(books);
    final entered = Completer<void>();
    final gate = Completer<List<TocBatchResult>>();
    var batches = 0;
    final repo = repoWith(
      singleBookAllowed: false,
      batch: (requests) {
        if (batches++ == 0) {
          entered.complete();
          return gate.future;
        }
        return fakeBatch(requests);
      },
    );

    final old = expectLater(
      repo.findRefs('ספר פרק'),
      throwsA(isA<FindRefQueryCancelled>()),
    );
    await entered.future;
    repo.cancelPendingSearch();
    gate.complete(const []);
    await old;
    expect(batches, 1, reason: 'אין בקשה נוספת אחרי הביטול');
  });

  // #8486: "תשובה קלג" נקראת "סימן קלג" רק אחרי שם הספר כולו.
  test('"שאלה"/"תשובה" מבקשת "סימן" רק אחרי שם ספר מלא', () async {
    seedLibrary(const [
      (id: 1, title: 'שות הרשבא חלק א', acronyms: []),
      (id: 2, title: 'עמק יהושע חלק א', acronyms: []),
      (id: 3, title: 'עמק שאלה', acronyms: []),
    ]);
    final requests = <TocBatchRequest>[];
    final repo = repoWith(
      batch: (batch) {
        requests.addAll(batch);
        return fakeBatch(batch);
      },
    );
    Future<Map<int, bool>> aliasFor(String query) async {
      requests.clear();
      await repo.findRefs(query);
      return {for (final r in requests) r.bookId: r.responsaUnitAlias};
    }

    expect(await aliasFor('שות הרשבא תשובה קלג'), {1: true});
    expect(await aliasFor('שות הרשבא חלק א שאלה קלג'), {1: true});
    expect(
      (await aliasFor('עמק שאלה א')).values,
      everyElement(isFalse),
      reason: '"שאלה" היא מילה משם הספר "עמק שאלה"',
    );
    expect((await aliasFor('עמק תשובה א'))[2], isFalse);
  });

  // #8486: "שות" הוא שם הקטגוריה, גם כשהוא כינוי של ספר בנתונים (ב-v44 של
  // "שו"ת רב פעלים" ושל עוד שישה ספרים): "שות תשובה יב" אינה קוראת שם ספר.
  test('"שות" לבדו אינו שם ספר מלא לחלופת "סימן"', () async {
    seedLibrary(const [
      (id: 1, title: 'שות רב פעלים', acronyms: ['שות', 'רפם']),
    ]);
    final requests = <TocBatchRequest>[];
    final repo = repoWith(
      batch: (batch) {
        requests.addAll(batch);
        return fakeBatch(batch);
      },
    );
    Future<bool?> aliasFor(String query) async {
      requests.clear();
      await repo.findRefs(query);
      return {for (final r in requests) r.bookId: r.responsaUnitAlias}[1];
    }

    expect(await aliasFor('שות תשובה יב'), isFalse);
    expect(await aliasFor('שו"ת שאלה יב'), isFalse);
    expect(await aliasFor('רפם תשובה יב'), isTrue);
  });

  // #8486: "רשב תשובה יב" — שורות "סימן" שנוספו לא דוחקות מחוץ לחיתוך את
  // "שו״ת רשב״ן ... תשובה י״ב", שורה מלאה ש-dev מחזיר.
  test('שורות "סימן" במקום "תשובה" אינן תופסות מקום בחיתוך התוצאות', () async {
    seedLibrary(const [
      (id: 1, title: 'ספר ראשון', acronyms: []),
      (id: 2, title: 'ספר שני', acronyms: []),
    ]);
    final repo = repoWith(
      batch: (batch) async => [
        for (final r in batch)
          (
            toc: [
              if (r.bookId == 1) ...[
                for (var i = 1; i < 20; i++)
                  {
                    'reference': 'ספר ראשון כרך $i תשובה יב',
                    'segment': i,
                    'level': 2,
                    'dbLineId': 100 + i,
                  },
                {
                  'reference': 'ספר ראשון סימן יב',
                  'segment': 50,
                  'level': 2,
                  'dbLineId': 150,
                  'unitAlias': true,
                },
              ] else
                {
                  'reference': 'ספר שני תשובה יב',
                  'segment': 7,
                  'level': 2,
                  'dbLineId': 207,
                },
            ],
            altToc: const <Map<String, dynamic>>[],
          ),
      ],
    );

    final results = describe(await repo.findRefs('ספר תשובה יב'));

    expect(results, contains('1|ספר ראשון סימן יב|50|2|false'));
    expect(results, contains('2|ספר שני תשובה יב|7|2|false'));
  });

  // #8486: שורת "סימן" שנוספה אינה דוחקת שורה מתוך 100 השורות של התקרה.
  test('שורת "סימן" אינה דוחקת שורה מעבר לתקרה העליונה', () async {
    seedLibrary(const [(id: 1, title: 'ספר ראשון', acronyms: [])]);
    final repo = repoWith(
      batch: (batch) async => [
        for (final _ in batch)
          (
            toc: [
              {
                'reference': 'ספר ראשון סימן יב',
                'segment': 0,
                'level': 2,
                'dbLineId': 100,
                'unitAlias': true,
              },
              for (var i = 1; i <= 100; i++)
                {
                  'reference': 'ספר ראשון כרך $i תשובה יב',
                  'segment': i,
                  'level': 2,
                  'dbLineId': 100 + i,
                },
            ],
            altToc: const <Map<String, dynamic>>[],
          ),
      ],
    );

    final results = describe(await repo.findRefs('ספר תשובה יב'));

    expect(results, hasLength(findRefMaxResultCap));
    expect(results, contains('1|ספר ראשון כרך 100 תשובה יב|100|2|false'));
  });

  // #8486: שורות "סימן" של ספר שהשאילתה קוראת בכינויו המדויק ("שות" = שו"ת
  // רב פעלים) אינן משנות את סדר שאר השורות ואת החיתוך ("שות תשובה יב": ב-v44
  // "התעוררות תשובה" ירדה מהמקום הראשון לאחרון ושתי שורות "תשובה שלמה" נחתכו).
  test('שורות "סימן" אינן משנות את דירוג שאר השורות', () async {
    seedLibrary(
      const [
        (id: 1, title: 'שות הרשבא חלק ד', acronyms: []),
        (id: 3, title: 'שות רב פעלים', acronyms: ['שות']),
        (id: 4, title: 'שותא דרבנן', acronyms: []),
      ],
      orderIndexes: const {4: -1},
    );
    Future<List<String>> rows({required bool withAlias}) async {
      final repo = repoWith(
        batch: (batch) async => [
          for (final r in batch)
            (
              toc: [
                if (r.bookId == 1)
                  {
                    'reference': 'שות הרשבא חלק ד תשובה יב',
                    'segment': 43,
                    'level': 2,
                    'dbLineId': 143,
                  },
                if (r.bookId == 4)
                  {
                    'reference': 'שותא דרבנן תשובה יב',
                    'segment': 12,
                    'level': 2,
                    'dbLineId': 412,
                  },
                if (r.bookId == 3 && withAlias && r.responsaUnitAlias)
                  {
                    'reference': 'שות רב פעלים סימן יב',
                    'segment': 829,
                    'level': 2,
                    'dbLineId': 329,
                    'unitAlias': true,
                  },
              ],
              altToc: const <Map<String, dynamic>>[],
            ),
        ],
      );
      return describe(await repo.findRefs('שות תשובה יב'));
    }

    final without = await rows(withAlias: false);
    final withAlias = await rows(withAlias: true);

    expect(withAlias, contains('3|שות רב פעלים סימן יב|829|2|false'));
    expect([
      for (final r in withAlias)
        if (!r.startsWith('3|')) r,
    ], without);
  });

  // #8486: גם כשרוב השורות הן "סימן" (ב-v44 "ראש תשובה א" החזירה 108 שורות
  // "כלל N סימן א"), הרשימה נעצרת בתקרה העליונה, וכל שורות ה"תשובה" נשארות.
  test('שורות "סימן" אינן מאריכות את הרשימה מעבר לתקרה העליונה', () async {
    seedLibrary(const [(id: 1, title: 'ספר ראשון', acronyms: [])]);
    final repo = repoWith(
      batch: (batch) async => [
        for (final _ in batch)
          (
            toc: [
              for (var i = 1; i <= 30; i++)
                {
                  'reference': 'ספר ראשון כרך $i תשובה יב',
                  'segment': i,
                  'level': 2,
                  'dbLineId': 100 + i,
                },
              for (var i = 1; i <= 120; i++)
                {
                  'reference': 'ספר ראשון כלל $i סימן יב',
                  'segment': 1000 + i,
                  'level': 2,
                  'dbLineId': 1000 + i,
                  'unitAlias': true,
                },
            ],
            altToc: const <Map<String, dynamic>>[],
          ),
      ],
    );

    final results = describe(await repo.findRefs('ספר תשובה יב'));

    expect(results, hasLength(findRefMaxResultCap));
    for (var i = 1; i <= 30; i++) {
      expect(results, contains('1|ספר ראשון כרך $i תשובה יב|$i|2|false'));
    }
  });
}
