import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/data/repository/data_repository.dart';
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
        mishnah: (lineIndex: 10, lineId: 110, heRef: 'משנה שבת כג, ב'),
      if (bookIds.contains(mishnah) && key == 'כג א')
        mishnah: (lineIndex: 9, lineId: 109, heRef: 'משנה שבת כג, א'),
      if (bookIds.contains(firstCommentary) && key == 'כג ב')
        firstCommentary: (
          lineIndex: 21,
          lineId: 121,
          heRef: '${commentaryTitle(firstCommentary)} כג, ב',
        ),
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
    getCategoryPathSync: (bookId) => switch (bookId) {
      bavli => 'תלמוד בבלי, סדר מועד',
      mishnah => 'משנה, סדר מועד',
      _ => '',
    },
  );

  Future<List<String>> refsOf(String query) async => [
    for (final r in await buildRepo().findRefs(query)) r.reference,
  ];

  test('"שבת כג ב" — שורת המשנה נשארת למרות עשרות מפרשי גמרא', () async {
    final refs = await buildRepo().findRefs('שבת כג ב');
    expect(refs.take(2).map((r) => r.reference), [
      'שבת דף כג:',
      'משנה שבת כג, ב',
    ]);
    expect(refs[1].segment, 10);
    expect(refs[1].sourceLineId, 110);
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

  test('שורת מקור בספר אחר אינה מקודמת יחד עם המשנה', () async {
    final refs = await refsOf('שבת כג ב');
    expect(refs, isNot(contains('${commentaryTitle(firstCommentary)} כג, ב')));
  });

  for (final (query, heading) in [
    ('שבת כג: ', 'שבת דף כג:'),
    ('שבת כג.', 'שבת דף כג.'),
    ('שבת כג עמוד ב', 'שבת דף כג:'),
    ('שבת כג ע"ב', 'שבת דף כג:'),
  ]) {
    test('"$query" — סימון עמוד מפורש אינו מקדם משנה', () async {
      final refs = await refsOf(query);
      expect(refs.first, heading);
      expect(refs.where((r) => r.startsWith('משנה שבת')), isEmpty);
    });
  }

  test('"שבת עא ב" — אין פרק עא: רק גמרא, בלי זיהוי שווא של משנה', () async {
    final refs = await refsOf('שבת עא ב');
    expect(refs, isNotEmpty);
    expect(refs.every((r) => r.contains('דף עא:')), isTrue);
  });
}
