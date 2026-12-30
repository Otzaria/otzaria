import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/data/cache/acronyms_cache.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/find_ref/repository/find_ref_ranking.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';
import 'package:otzaria/utils/text/find_ref_text_matching.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';

class MockDataRepository extends Mock implements DataRepository {}

/// "שבת כג ב" הוא גם דף כג עמוד ב וגם פרק כג משנה ב (#6892). מילה בשאילתה
/// שמכריעה ביניהם ("בגמרא", "במתני'") מציעה רק את מה שהיא מורה עליו
/// (issue #8411).
void main() {
  const bavli = 1;
  const mishnah = 2;
  const rashi = 3;
  const bartenura = 4;
  const gilyon = 5;
  const pesakim = 6;

  final titles = {
    bavli: 'שבת',
    mishnah: 'משנה שבת',
    rashi: 'רש"י על שבת',
    bartenura: 'ברטנורא על משנה שבת',
    gilyon: 'גליון הש"ס על שבת',
    pesakim: 'פסקי תוספות על שבת',
  };
  final tocByBook = {
    bavli: ['דף כג.', 'דף כג:', 'דף מט:'],
    mishnah: ['פרק כג', 'פרק כד'],
    rashi: ['דף כג.', 'דף כג:'],
    bartenura: ['פרק כג משנה א', 'פרק כג משנה ב'],
    gilyon: ['דף כג.', 'דף כג:'],
    pesakim: [],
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
    // ה-worker מחזיר כותרת שמכילה רק את המספר כהתאמה חלקית.
    if (bookId == pesakim) {
      return [
        if (queryTokens?.contains('קיג') ?? false)
          {
            'reference': '$bookTitle פירוש קיג',
            'segment': 0,
            'level': 1,
            'partialMatch': true,
          },
      ];
    }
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
    },
    dataRepository: MockDataRepository(),
    isReferenceBooksCacheLoaded: () => true,
    warmUpReferenceBooksCache: () async {},
    searchReferenceBooks: (query, {int limit = 50}) => [
      if (query == 'שבת') ...[
        hit(bavli, 0, query),
        hit(mishnah, 1, query),
        hit(rashi, 2, query),
        hit(bartenura, 2, query),
        hit(pesakim, 2, query),
      ],
      if (query == 'רשי על שבת') hit(rashi, 0, query),
      // כינוי של גליון הש"ס בספרייה ("הש"ס עירובין" וכו').
      // "ש.ס. שבת": "ס." הוא גם ס ע"א, ולכן גם "ש ס א שבת".
      if (query == 'השס שבת' || query == 'ש ס שבת' || query == 'ש ס א שבת')
        hit(gilyon, 3, query),
    ],
    getAltStructureBookIds: () async => const [],
    getAllAltTocFlatEntries: () async => const [],
    getTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async =>
        tocFor(bookId, bookTitle, queryTokens),
    getCategoryPath: (bookId) async => '',
    getCategoryPathSync: (bookId) => switch (bookId) {
      bavli => 'תלמוד בבלי, סדר מועד',
      rashi => 'תלמוד בבלי, ראשונים, רש״י, סדר מועד',
      mishnah => 'משנה, סדר מועד',
      bartenura => 'משנה, ראשונים, ברטנורא, סדר מועד',
      gilyon => 'תלמוד בבלי, אחרונים, גליון הש״ס, סדר מועד',
      pesakim => 'תלמוד בבלי, ראשונים, פסקי תוספות, סדר מועד',
      _ => '',
    },
  );

  Future<List<String>> refsOf(String query) async => [
    for (final r in await buildRepo().findRefs(query)) r.reference,
  ];

  test('בלי מילה מכרעת: גם גמרא וגם משנה (#6892)', () async {
    final refs = await refsOf('שבת כג ב');
    expect(refs, containsAll(['שבת דף כג:', 'משנה שבת כג, ב']));
  });

  for (final query in [
    'שבת כג ב בגמרא',
    'שבת כג ב גמרא',
    "שבת כג ב גמ'",
    'שבת כג ב בסוגיה',
    'שבת כג ב בש"ס',
    'גמרא שבת כג ב',
    'סוגיית שבת כג ב',
    'ש"ס שבת כג ב',
  ]) {
    test('"$query" — גמרא בלבד', () async {
      final refs = await refsOf(query);
      expect(refs.first, 'שבת דף כג:');
      expect(refs, contains('רש"י על שבת דף כג:'));
      expect(refs.where((r) => r.contains('משנה')), isEmpty);
    });
  }

  for (final query in [
    'שבת כג ב במשנה',
    'שבת כג ב משנה',
    "שבת כג ב במתני'",
    'שבת כג ב מתניתין',
    "מתני' שבת כג ב",
    'שבת פרק כג ב',
  ]) {
    test('"$query" — משנה בלבד', () async {
      final refs = await refsOf(query);
      expect(refs.first, 'משנה שבת כג, ב');
      expect(refs, contains('ברטנורא על משנה שבת פרק כג משנה ב'));
      expect(refs.where((r) => r.contains('דף')), isEmpty);
    });
  }

  test('"הש"ס שבת כג ב" הוא גליון הש"ס, לא מילה מכרעת', () async {
    // QA של #8411: "הש"ס עירובין ב א" ירד כמילת גמרא, וגליון הש"ס נעלם.
    expect(await refsOf('הש"ס שבת כג ב'), ['גליון הש"ס על שבת דף כג:']);
  });

  test(
    '"ש.ס. שבת כג ב": כינוי בנקודות של גליון הש"ס אינו מילה מכרעת',
    () async {
      // QA שני של #8411: בספרייה "ש.ס. מכות", "ש.ס תמורה" וכו' הם כינויים של
      // גליון/גליוני הש"ס, והכינוי לא זוהה כי הנקודות הופכות לרווח בנרמול.
      AcronymsCache.instance.setAcronymsForTesting({
        gilyon: ['ש.ס. שבת', 'ש.ס שבת'],
      });
      addTearDown(AcronymsCache.instance.clear);
      expect(await refsOf('ש.ס. שבת כג ב'), ['גליון הש"ס על שבת דף כג:']);
      expect(await refsOf('ש.ס שבת כג ב'), ['גליון הש"ס על שבת דף כג:']);
    },
  );

  test('"שבת קיג ב משנה": אין משנה כזו, ואין הצעה לפי המספר בלבד', () async {
    // QA של #8411: נשאר רק "פסקי תוספות על שבת פירוש קיג" בהתאמה חלקית.
    expect(await refsOf('שבת קיג ב משנה'), isEmpty);
  });

  test('"שבת מט ב משנה": אין פרק מט, והמשנה היא זו שבדף מט:', () async {
    // QA שני של #8411: "סוטה מט ב משנה" ו"בבלי שבת ב א משנה" מצאו ב-dev את
    // הדף, ובענף לא נמצא דבר.
    expect(await refsOf('שבת מט ב משנה'), ['שבת דף מט:']);
  });

  test('מילת משנה אינה מחזירה רק דף של מפרש בבלי שנקרא בשמו', () async {
    expect(await refsOf('רש"י על שבת כג ב'), ['רש"י על שבת דף כג:']);
    expect(await refsOf('רש"י על שבת כג ב במשנה'), isEmpty);
  });

  test('מילה שמכריעה נגד כל התוצאות: אין הצעה מהצד האחר', () async {
    // בבלי שבת אינו מגיע לדף כד בתרחיש, ופרק כד הוא משנה.
    expect(await refsOf('שבת כד בגמרא'), isEmpty);
  });

  group('findRefTalmudLayerWord', () {
    for (final query in [
      'משנה ברורה א ב',
      'במשנה ברורה סימן א ב',
      'משנה תורה שבת א ב',
      'רמב"ם שבת א ב כסף משנה',
      'הליכות עולם כללי הגמרא',
      'שו"ע או"ח סימן ש"ס',
      'שבת כג ב',
      'ברכות פרק ב',
      'שס דף לח',
      'שבת כג: במשנה',
      'שבת כג ע"ב במשנה',
    ]) {
      test('"$query" — אין מילה מכרעת', () {
        expect(findRefTalmudLayerWord(query), isNull);
      });
    }

    test('המילה יורדת מהשאילתה, "פרק" נשאר', () {
      expect(findRefTalmudLayerWord("שבת כג ב במתני'"), (
        query: 'שבת כג ב',
        layer: FindRefTalmudLayer.mishna,
        atStart: false,
      ));
      expect(findRefTalmudLayerWord('גמ\' שבת כג:'), (
        query: 'שבת כג:',
        layer: FindRefTalmudLayer.gemara,
        atStart: true,
      ));
      expect(findRefTalmudLayerWord('שבת פרק כג ב'), (
        query: 'שבת פרק כג ב',
        layer: FindRefTalmudLayer.mishna,
        atStart: false,
      ));
    });
  });
}
