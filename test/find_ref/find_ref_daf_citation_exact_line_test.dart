import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/find_ref/repository/find_ref_ranking.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';
import 'package:otzaria/utils/text/find_ref_text_matching.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';

class MockDataRepository extends Mock implements DataRepository {}

/// "שבת כג ב" הוא גם דף כג עמוד ב וגם פרק כג משנה ב (issue #6892): שורת המשנה
/// המדויקת אינה נדחקת מתחת למפרשי הגמרא ונחתכת.
void main() {
  const bavli = 1;
  const mishnah = 2;
  const firstCommentary = 10;
  const commentaryCount = 40;

  String commentaryTitle(int i) {
    final n = i - firstCommentary;
    final tag = String.fromCharCodes([0x5d0 + n % 22, 0x5d0 + n ~/ 22]);
    return 'ספר$tag על שבת';
  }

  final titles = {
    bavli: 'שבת',
    mishnah: 'משנה שבת',
    for (var i = 0; i < commentaryCount; i++)
      firstCommentary + i: commentaryTitle(firstCommentary + i),
  };
  final tocByBook = {
    bavli: ['דף כג.', 'דף כג:', 'דף עא:'],
    mishnah: ['פרק כג', 'פרק כד'],
    for (var i = 0; i < commentaryCount; i++)
      firstCommentary + i: ['דף כג.', 'דף כג:', 'דף עא:'],
  };

  ReferenceBookHit hit(int bookId, int matchRank, String term) =>
      ReferenceBookHit(
        bookId: bookId,
        title: titles[bookId]!,
        normalizedTitle: normalizeForFindRefMatch(titles[bookId]!),
        filePath: '',
        fileType: 'txt',
        matchRank: matchRank,
        matchedTerm: term,
        orderIndex: bookId.toDouble(),
      );

  List<Map<String, dynamic>> tocFor(
    int bookId,
    String bookTitle,
    List<String>? queryTokens,
  ) {
    final cite = queryTokens == null ? null : parseDafCitation(queryTokens);
    return [
      for (final (i, heading) in tocByBook[bookId]!.indexed)
        if (queryTokens == null ||
            ((cite == null
                    ? null
                    : matchDafCitation(
                        normalizeForFindRefMatch(heading).split(' '),
                        cite,
                      )) ??
                queryTokens.every(
                  normalizeForFindRefMatch(heading).split(' ').contains,
                )))
          {'reference': '$bookTitle $heading', 'segment': i * 10, 'level': 1},
    ];
  }

  FindRefRepository buildRepo() => FindRefRepository(
    resolveLineRefs: (bookIds, key) async => {
      if (bookIds.contains(mishnah) && key == 'כג ב')
        mishnah: (lineIndex: 10, lineId: 10, heRef: 'משנה שבת כג, ב'),
    },
    dataRepository: MockDataRepository(),
    isReferenceBooksCacheLoaded: () => true,
    warmUpReferenceBooksCache: () async {},
    searchReferenceBooks: (query, {int limit = 50}) => [
      if (query == 'שבת') ...[
        hit(bavli, 0, query),
        hit(mishnah, 1, query),
        for (var i = 0; i < commentaryCount; i++)
          hit(firstCommentary + i, 2, query),
      ],
    ],
    getAltStructureBookIds: () async => const [],
    getAllAltTocFlatEntries: () async => const [],
    getTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async =>
        tocFor(bookId, bookTitle, queryTokens),
    getCategoryPath: (bookId) async => '',
  );

  Future<List<String>> refsOf(String query) async => [
    for (final r in await buildRepo().findRefs(query)) r.reference,
  ];

  test('"שבת כג ב" — שורת המשנה נשארת למרות עשרות מפרשי גמרא', () async {
    final refs = await refsOf('שבת כג ב');
    expect(refs, contains('משנה שבת כג, ב'));
    // החיתוך הבסיסי של הרשימה: התרחיש חייב להגיע אליו.
    expect(refs, hasLength(20));
  });

  test('"שבת כג ב" — פרק כג לבדו נשאר מתחת לגמרא ואינו עולה', () async {
    final refs = await refsOf('שבת כג ב');
    expect(refs, isNot(contains('משנה שבת פרק כג')));
  });

  test('"שבת דף כג ב" — דף מפורש: בלי משנה', () async {
    final refs = await refsOf('שבת דף כג ב');
    expect(refs, isNotEmpty);
    expect(refs.where((r) => r.contains('משנה')), isEmpty);
  });

  test('"שבת עא ב" — אין פרק עא: רק גמרא, בלי זיהוי שווא של משנה', () async {
    final refs = await refsOf('שבת עא ב');
    expect(refs, isNotEmpty);
    expect(refs.every((r) => r.contains('דף עא:')), isTrue);
  });

  group('findRefCitationMatch', () {
    FindRefRankQuery query(List<String> tokens) => FindRefRankQuery(tokens);

    test('שאילתה שאינה ציון דף — הכול מתאים', () {
      expect(
        findRefCitationMatch(query(['שבת', 'כג']), 'משנה שבת פרק כג'),
        true,
      );
    });

    test('ציון דף: ערך עם "דף" מתאים, ערך אחר נדחק', () {
      final q = query(['שבת', 'כג', 'ב']);
      expect(findRefCitationMatch(q, 'שבת דף כג:'), isTrue);
      expect(findRefCitationMatch(q, 'משנה שבת פרק כג'), isFalse);
    });

    test('ציון דף: שורת מקור מדויקת אינה נדחקת', () {
      final q = query(['שבת', 'כג', 'ב']);
      expect(
        findRefCitationMatch(q, 'משנה שבת כג, ב', isSourceLine: true),
        isTrue,
      );
    });

    test('"דף"/"עמוד" מפורשים: גם שורת מקור נדחקת', () {
      for (final tokens in [
        ['שבת', 'דף', 'כג', 'ב'],
        ['שבת', 'כג', 'עמוד', 'ב'],
      ]) {
        expect(
          findRefCitationMatch(
            query(tokens),
            'משנה שבת כג, ב',
            isSourceLine: true,
          ),
          isFalse,
          reason: tokens.join(' '),
        );
      }
    });
  });

  group('סדר בין משנה לבבלי בציון דף', () {
    FindRefRankKey<String> key(
      FindRefRankQuery query,
      String title,
      int? tier,
    ) {
      final match = query.titleMatch(title);
      return FindRefRankKey(
        item: title,
        normTitle: title,
        fuzzyBookMatch: false,
        exactMatch: match.exactMatch,
        startsWithMatch: match.startsWithMatch,
        titleWordMatches: match.titleWordMatches,
        citationMatch: true,
        bookRank: (foundationalTier: tier, eraOrder: 10),
        isOfficial: true,
        orderIndex: 5000,
        specificity: 1,
        reference: title,
        segment: 0,
        bookId: tier ?? 0,
      );
    }

    List<String> rank(List<String> tokens) {
      final query = FindRefRankQuery(tokens);
      return [
        for (final k in [
          key(query, 'מפרש', null),
          key(query, 'משנה', 2),
          key(query, 'בבלי', 3),
        ]..sort((a, b) => compareFindRefRelevance(a, b, query)))
          k.item,
      ];
    }

    test('"שבת כג ב" — בבלי, משנה, מפרש', () {
      expect(rank(['שבת', 'כג', 'ב']), ['בבלי', 'משנה', 'מפרש']);
    });

    test('"שבת פרק כג" — הסדר הרגיל: משנה לפני בבלי', () {
      expect(rank(['שבת', 'פרק', 'כג']), ['משנה', 'בבלי', 'מפרש']);
    });
  });
}
