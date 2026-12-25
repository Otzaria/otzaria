import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';

class MockDataRepository extends Mock implements DataRepository {}

/// issue #8215: "תמורה ה:" הביא ראשון את "משנה תמורה פרק ה" ולא את הגמרא,
/// אף שהנקודתיים אחרי המספר מציינות עמוד של דף — כמו "תמורה ה ע"ב".
void main() {
  const bavli = 1;
  const mishnah = 2;
  const tanakh = 3;
  const zohar = 4;
  const titles = {
    bavli: 'תמורה',
    mishnah: 'משנה תמורה',
    tanakh: 'שמות',
    zohar: 'הזהר המתורגם - שמות',
  };
  const paths = {
    bavli: 'תלמוד בבלי, סדר קדשים',
    mishnah: 'משנה, סדר קדשים',
    tanakh: 'תנ"ך, תורה',
    zohar: 'קבלה',
  };

  /// כותרות ה-TOC בפורמט של ה-DB ("דף ה." = עמוד א).
  const tocByBook = {
    bavli: ['דף ה.', 'דף ה:'],
    mishnah: ['פרק ה'],
    tanakh: ['פרק כ'],
    zohar: ['דף כ.'],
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
        orderIndex: bookId == bavli ? 5 : 1,
      );

  /// כמו בספרייה: "תמורה" מוצא גם את "משנה תמורה".
  List<ReferenceBookHit> searchBooks(String query, {int limit = 50}) => [
    if (query == 'תמורה') ...[hit(bavli, 0, query), hit(mishnah, 2, query)],
    if (query == 'שמות') ...[hit(tanakh, 0, query), hit(zohar, 2, query)],
  ];

  /// כמו החיפוש ההיררכי בייצור: ציטוט דף מותאם מיקומית, השאר לפי טוקנים.
  List<Map<String, dynamic>> tocFor(
    int bookId,
    String bookTitle,
    List<String>? queryTokens,
  ) {
    final cite = queryTokens == null ? null : parseDafCitation(queryTokens);
    final headings = tocByBook[bookId] ?? const <String>[];
    return [
      for (final (i, heading) in headings.indexed)
        if (queryTokens == null ||
            ((cite == null
                    ? null
                    : matchDafCitation(
                        normalizeForFindRefMatch(heading).split(' '),
                        cite,
                      )) ??
                queryTokens.any(
                  normalizeForFindRefMatch(heading).split(' ').contains,
                )))
          {'reference': '$bookTitle $heading', 'segment': i * 10, 'level': 1},
    ];
  }

  FindRefRepository buildRepo() => FindRefRepository(
    resolveLineRefs: (bookIds, key) async => const {},
    dataRepository: MockDataRepository(),
    isReferenceBooksCacheLoaded: () => true,
    warmUpReferenceBooksCache: () async {},
    searchReferenceBooks: searchBooks,
    getAltStructureBookIds: () async => const [],
    getAllAltTocFlatEntries: () async => const [],
    getTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async =>
        tocFor(bookId, bookTitle, queryTokens),
    getCategoryPath: (bookId) async => paths[bookId] ?? '',
    getCategoryPathSync: (bookId) => paths[bookId],
  );

  Future<List<String>> refs(String query) async => [
    for (final r in await buildRepo().findRefs(query)) r.reference,
  ];

  test('"תמורה ה:" — הגמרא דף ה עמוד ב ראשונה, לפני משנה פרק ה', () async {
    final results = await refs('תמורה ה:');
    expect(results.first, 'תמורה דף ה:');
    expect(results, contains('משנה תמורה פרק ה'));
  });

  test('"תמורה ה." — הגמרא דף ה עמוד א ראשונה, לפני משנה פרק ה', () async {
    final results = await refs('תמורה ה.');
    expect(results.first, 'תמורה דף ה.');
    expect(results, contains('משנה תמורה פרק ה'));
  });

  test('נקודה אחרי פרק בתנ״ך משמרת את סדר התוצאות', () async {
    final results = await refs('שמות כ.');
    expect(results.first, 'שמות פרק כ');
    expect(results, contains('הזהר המתורגם - שמות דף כ.'));
  });

  test('"תמורה ה ע"ב" — כמו הנקודתיים: הגמרא ראשונה', () async {
    expect((await refs('תמורה ה ע"ב')).first, 'תמורה דף ה:');
  });
}
