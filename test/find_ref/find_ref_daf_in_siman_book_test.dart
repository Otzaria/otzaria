import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';

class MockDataRepository extends Mock implements DataRepository {}

/// issue #8379: "ראש בבא מציעא דף כה" החזיר "אין תוצאות". פסקי הרא"ש על
/// הש"ס ממוספרים בפרקים ובהלכות (סימנים), ואין בהם "דף", ולכן ציון הדף לא
/// התאים לאף כותרת והספר שזוהה בשמו נעלם מהרשימה. הספר צריך להיות מוצע
/// כתוצאה חלקית ("המיקום המדויק לא נמצא"), כמו פרק שאינו קיים בו.
void main() {
  const rosh = 1; // "פסקי הרא"ש על בבא מציעא" — פרק + הלכה, בלי דפים
  const gemara = 2; // "בבא מציעא" — הדפים ב-TOC
  const mishna = 3; // "משנה שקלים" — "מסכת שקלים" כינוי שלה
  const meiri = 4; // "מאירי על מסכת שקלים" — רק מכיל את "מסכת שקלים"
  const tzlach = 5; // "ציון לנפש חיה על מגילה" — התאמה מקורבת ל"צלח מעילה"

  const titles = {
    rosh: 'פסקי הרא"ש על בבא מציעא',
    gemara: 'בבא מציעא',
    mishna: 'משנה שקלים',
    meiri: 'מאירי על מסכת שקלים',
    tzlach: 'ציון לנפש חיה על מגילה',
  };

  /// ראשי-התיבות כפי שהם ב-`book_acronym` של ספרייה 44.
  const acronyms = {
    rosh: ['פסקי ראש בבא מציעא', 'ראש בבא מציעא'],
    gemara: ['בבמ'],
    mishna: ['מסכת שקלים'],
    meiri: <String>[],
    tzlach: ['צלח מגילה'],
  };

  const tocByBook = {
    rosh: ['פרק א', 'פרק א הלכה א', 'פרק ב', 'פרק ב הלכה כה'],
    gemara: ['דף כה.', 'דף כה:'],
    mishna: ['פרק א', 'פרק א משנה א'],
    meiri: ['פרק א', 'פרק א משנה א'],
    tzlach: ['דף ג.', 'דף ג:'],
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

  /// דירוג ההתאמה ל"צלח מעילה" בבדיקה הנוכחית: 5 (ראשי-תיבות שרק מכילים)
  /// או [ReferenceBooksCache.fuzzyMatchRank] (כתיב מקורב, "מעילה" ~ "מגילה").
  var approximateRank = ReferenceBooksCache.fuzzyMatchRank;

  List<ReferenceBookHit> searchBooks(String query, {int limit = 50}) => [
    // דירוג 5 מתקבל רק במילה אחת (ב-n גדול יותר הוא נדחה).
    if (query == (approximateRank == 5 ? 'צלח' : 'צלח מעילה'))
      hit(tzlach, approximateRank, query),
    for (final entry in titles.entries)
      if (normalizeForFindRefMatch(entry.value) == query)
        hit(entry.key, 0, query)
      else if (acronyms[entry.key]!.contains(query))
        hit(entry.key, 3, query)
      else if (entry.key == meiri &&
          normalizeForFindRefMatch(entry.value).contains(query))
        hit(entry.key, 2, query),
  ].take(limit).toList();

  /// סינון כמו ב-DB: כל טוקני השאילתה בכותרת.
  List<Map<String, dynamic>> entriesFor(
    Iterable<String> references,
    List<String>? queryTokens,
    String bookTitle,
  ) => [
    for (final reference in references)
      if (queryTokens == null ||
          queryTokens.every(
            (token) => normalizeForFindRefMatch(
              reference,
            ).split(' ').contains(token),
          ))
        {
          'reference': '$bookTitle $reference',
          'segment': 10,
          'level': 2,
          'dbLineId': 1,
        },
  ];

  FindRefRepository buildRepo() => FindRefRepository(
    dataRepository: MockDataRepository(),
    isReferenceBooksCacheLoaded: () => true,
    warmUpReferenceBooksCache: () async {},
    searchReferenceBooks: searchBooks,
    getAltStructureBookIds: () async => const [],
    getAllAltTocFlatEntries: () async => const [],
    getTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async =>
        entriesFor(tocByBook[bookId] ?? const [], queryTokens, bookTitle),
    getAltTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async =>
        const [],
    getCategoryPath: (bookId) async => '',
  );

  for (final query in [
    'ראש בבא מציעא דף כה',
    'פסקי הרא"ש על בבא מציעא דף כה',
    'ראש בבא מציעא עמוד כה',
  ]) {
    test('"$query" מציע את פסקי הרא"ש כתוצאה חלקית', () async {
      final results = await buildRepo().findRefs(query);

      expect(
        results.map((r) => (r.bookId, r.reference, r.isPartialTocMatch)),
        [(rosh, titles[rosh], true)],
        reason: 'בספר שאין בו דפים ציון הדף אינו מבטל את הספר שזוהה בשמו',
      );
    });
  }

  test('ציון דף שקיים בספר — רק הדף, בלי הצעת הספר עצמו', () async {
    final results = await buildRepo().findRefs('בבמ דף כה');

    expect(results, isNotEmpty);
    expect(results.every((r) => r.bookId == gemara), isTrue);
    expect(results.every((r) => !r.isPartialTocMatch), isTrue);
    expect(results.map((r) => r.reference), contains('בבא מציעא דף כה.'));
  });

  test('הלכה שקיימת בפסקי הרא"ש — ללא שינוי', () async {
    final results = await buildRepo().findRefs('ראש בבא מציעא פרק ב הלכה כה');

    expect(results.map((r) => (r.reference, r.isPartialTocMatch)), [
      ('פסקי הרא"ש על בבא מציעא פרק ב הלכה כה', false),
    ]);
  });

  test('"מסכת שקלים דף יח" — כותרת שרק מכילה את השאילתה אינה מוצעת', () async {
    // בספרייה 44 אין "שקלים" בבבלי. "מאירי על מסכת שקלים" רק מכיל את
    // "מסכת שקלים" (דירוג 2), ולא זוהה בשמו, ולכן הוא אינו מוצע כתוצאה חלקית.
    final results = await buildRepo().findRefs('מסכת שקלים דף יח');

    expect(results.where((r) => r.bookId == meiri), isEmpty);
    expect(results.where((r) => r.isPartialTocMatch), isEmpty);
  });

  for (final (rank, query) in [
    (ReferenceBooksCache.fuzzyMatchRank, 'צל"ח מעילה דף קמח'),
    (5, 'צל"ח דף קמח'),
  ]) {
    test('"$query" — התאמה מקורבת (דירוג $rank) אינה מוצעת', () async {
      // בספרייה 44 אין צל"ח על מעילה. "ציון לנפש חיה על מגילה" נמצא רק
      // בכתיב מקורב או בראשי-תיבות שרק מכילים את השאילתה, ולכן הוא אינו
      // מוצע כתוצאה חלקית.
      approximateRank = rank;
      final results = await buildRepo().findRefs(query);

      expect(results.where((r) => r.bookId == tzlach), isEmpty);
      expect(results.where((r) => r.isPartialTocMatch), isEmpty);
    });
  }
}
