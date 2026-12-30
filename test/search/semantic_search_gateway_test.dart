import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/semantic_search/models/semantic_search_request.dart';

void main() {
  group('SemanticSearchRequest', () {
    test('מרחק החיפוש המקורב נחתך לטווח שהמנוע תומך בו', () {
      expect(
        const SemanticSearchRequest(
          query: 'א',
          facets: ['/'],
          fuzzyMaxDistance: -1,
        ).effectiveFuzzyMaxDistance,
        0,
      );
      expect(
        const SemanticSearchRequest(
          query: 'א',
          facets: ['/'],
          fuzzyMaxDistance: 7,
        ).effectiveFuzzyMaxDistance,
        2,
      );
    });
  });
}
