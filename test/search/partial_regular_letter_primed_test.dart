import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';
import 'package:otzaria/search/models/search_engine_types.dart';

void main() {
  test(
    'תבנית שהמנוע הכין לשאילתה נשארת בשימוש גם בהתאמה חלקית עם אות סופית (#8552)',
    () async {
      const query = 'מלך';
      await primeHighlightPattern(
        searchQuery: query,
        searchOptions: const {},
        alternativeWords: const {},
        spacingValues: const {},
        searchDistance: 0,
        isFuzzy: false,
        fetch: () async => HighlightPattern(
          combinedPattern: 'שלטן',
          wordPatterns: ['שלטן'],
          wordBoundaryEligible: [true],
        ),
      );
      expect(
        highLight('אמר שלטן', query, partialWordMatch: true),
        contains('<span style="color: otzaria-search-hit">שלטן</span>'),
      );
    },
  );

  test('חיפוש ליטרלי בספר אינו יורש תבנית מחיפוש גלובלי', () async {
    const query = 'יין';
    await primeHighlightPattern(
      searchQuery: query,
      searchOptions: const {},
      alternativeWords: const {},
      spacingValues: const {},
      searchDistance: 0,
      isFuzzy: false,
      fetch: () async => const HighlightPattern(
        combinedPattern: query,
        wordPatterns: [query],
        wordBoundaryEligible: [true],
      ),
    );
    expect(
      highLight('דהיינו', query, partialWordMatch: true),
      'דהיינו',
    );
    expect(
      highLight(
        'דהיינו',
        query,
        partialWordMatch: true,
        localLiteralSearch: true,
      ),
      contains('<span style="color: otzaria-search-hit">יינ</span>'),
    );
  });
}
