import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria_search/otzaria_query.dart' as tr;
import 'package:otzaria/search/seforim/seforim_search_engine_operations.dart';

/// The fuzzy mode passes the request's distance (clamped to 0..2, as the old
/// engine's `_fuzzyDistance`) as each word's `fuzzy_distance`, on the words
/// sent as `terms`.
void main() {
  Map<String, Object?> json(int distance, {String query = 'abc def'}) =>
      tr.OtzariaSearch(
        query: query,
        mode: tr.SearchMode.fuzzy,
        fuzzyDistance: SeforimSearchEngineOperations.fuzzyDistanceOf(distance),
      ).toOptions().toJson();

  List<Object?> distances(Map<String, Object?> j) => [
    for (final w in j['terms'] as List) (w as Map)['fuzzy_distance'],
  ];

  test('request distance is clamped to 0..2', () {
    expect(SeforimSearchEngineOperations.fuzzyDistanceOf(-3), 0);
    expect(SeforimSearchEngineOperations.fuzzyDistanceOf(0), 0);
    expect(SeforimSearchEngineOperations.fuzzyDistanceOf(2), 2);
    expect(SeforimSearchEngineOperations.fuzzyDistanceOf(30), 2);
  });

  for (final d in [0, 1, 2, 7]) {
    test('distance $d reaches every word', () {
      final j = json(d);
      expect(j.containsKey('query'), isFalse);
      expect(
        [for (final w in j['terms'] as List) (w as Map)['text']],
        ['abc', 'def'],
      );
      expect(distances(j), List.filled(2, d.clamp(0, 2)));
    });
  }

  test('exact mode sends no fuzzy distance', () {
    final j = tr.OtzariaSearch(
      query: 'abc def',
      mode: tr.SearchMode.exact,
      fuzzyDistance: 2,
    ).toOptions().toJson();
    expect(j.toString(), isNot(contains('fuzzy_distance')));
  });
}
