import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/in_book_search_settings.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/utils/in_book_search_routing.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_types.dart'
    show SemanticLexicalMode;

import '../support/search_engine_test_init.dart';
import '../support/seforim_test_library.dart';

/// הדגשת מילות החיפוש החכם בספר שנפתח מתוצאה (issue #2508), באותו מסלול
/// רינדור של הקורא: [highLight] עם פרמטרי הטאב ושורות התוצאה.
Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final engineReady = await tryInitSearchEngine();

  // הפרמטרים שמסך התוצאות מוסר לטאב הקריאה.
  final smart = InBookSearchRouting.resolveForReadingTab(
    searchMode: switch (kSmartSearchLexicalMode) {
      SemanticLexicalMode.exact => SearchMode.exact,
      SemanticLexicalMode.fuzzy => SearchMode.fuzzy,
    },
    distance: kSmartSearchFuzzyMaxDistance,
    matchPolicy: SearchMatchPolicy.smart,
  );

  const query = 'ברך לחם';
  const reversed = 'לחם ואחר כך ברך עליו';
  const missingWord = 'לחם בלבד';
  const red = '<span style="color: otzaria-search-hit">';

  String render(
    String line,
    InBookSearchParameters params, {
    required bool isSearchResultLine,
    String searchQuery = query,
  }) => highLight(
    line,
    searchQuery,
    isFuzzy: params.searchMode == SearchMode.fuzzy,
    searchDistance: params.distance,
    matchPolicy: params.matchPolicy,
    isSearchResultLine: isSearchResultLine,
  );

  group('הדגשה בספר שנפתח מתוצאת חיפוש חכם', () {
    test('שורת תוצאה: מילים מפוזרות ובסדר הפוך מודגשות כל אחת', () {
      final html = render(reversed, smart, isSearchResultLine: true);
      expect(html, contains('$redלחם</span>'));
      expect(html, contains('$redברך</span>'));
    });

    test('הפרמטרים של גרסה 0.9.98 (מדויק, 0) לא הדגישו דבר', () {
      // לפני 0e30a6ff7 תוצאה חכמה נפתחה כחיפוש מדויק — רצף ליטרלי בלבד.
      const legacy = InBookSearchParameters(
        searchMode: SearchMode.exact,
        distance: 0,
      );
      expect(render(reversed, legacy, isSearchResultLine: true), reversed);
    });

    test('שורה שהחיפוש בספר לא החזיר אינה מודגשת מילה-מילה', () {
      // מילה אחת בלבד אינה התאמת AND; השליפה מאומתת בבדיקה הבאה.
      expect(
        render(missingWord, smart, isSearchResultLine: false),
        missingWord,
      );
    });

    test('שליפה והדגשה מסכימות על AND וציטוט לפני ואחרי priming', () async {
      const quoted = '"ברך לחם"';
      const lines = [reversed, query, missingWord];
      const highlighted = [
        '$redלחם</span> ואחר כך $redברך</span> עליו',
        '$redברך</span> $redלחם</span>',
        '$redלחם</span> בלבד',
      ];
      final fixture = await SeforimTestLibrary.create([
        const TestLibraryBook(1, 'ספר', lines),
      ]);
      addTearDown(fixture.dispose);

      void checkHighlights(String phase) {
        for (final searchQuery in [query, quoted]) {
          for (final marked in [false, true]) {
            for (var i = 0; i < lines.length; i++) {
              final expected = searchQuery == quoted
                  ? (i == 1 ? highlighted[i] : lines[i])
                  : (i < 2 || marked ? highlighted[i] : lines[i]);
              expect(
                render(
                  lines[i],
                  smart,
                  isSearchResultLine: marked,
                  searchQuery: searchQuery,
                ),
                expected,
                reason: '$phase query=$searchQuery line=$i marker=$marked',
              );
            }
          }
        }
      }

      checkHighlights('before priming');
      final engine = await SearchRepository.engineOperations();
      for (final searchQuery in [query, quoted]) {
        final revision = highlightPatternRevision.value;
        expect(
          await engine.primeReaderHighlightPattern(
            SearchEngineRequest(
              query: searchQuery,
              facets: const [],
              searchMode: smart.searchMode,
              distance: smart.distance,
            ),
            smart.matchPolicy.querySemantics,
          ),
          isTrue,
        );
        expect(highlightPatternRevision.value, greaterThan(revision));
      }
      checkHighlights('after priming');

      for (final searchQuery in [query, quoted]) {
        final results = await searchBookWithEngine(
          fixture.repository,
          query: searchQuery,
          bookPath: fixture.facetOf(1),
          limit: 100,
          settings: InBookSearchSettings(
            searchMode: smart.searchMode,
            distance: smart.distance,
            matchPolicy: smart.matchPolicy,
          ),
        );
        expect(
          results.map((hit) => hit.segment.toInt()),
          searchQuery == query ? [0, 1] : [1],
        );
      }
    });
  }, skip: engineReady ? false : 'search engine native library unavailable');
}
