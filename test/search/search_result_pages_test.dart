import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/models/search_result_pages.dart';

void main() {
  test('100 variable-length pages preserve snapshots and random access', () {
    final initial = [0];
    var results = initial;
    final snapshots = <List<int>>[];
    var next = 1;
    for (var page = 1; page <= 100; page++) {
      final incoming = List.generate(page % 7 + 1, (_) => next++);
      results = SearchResultPages.append(results, incoming);
      snapshots.add(results);
      incoming.clear();
    }
    initial.clear();
    for (final snapshot in snapshots) {
      expect(snapshot, List.generate(snapshot.length, (i) => i));
      for (var i = snapshot.length - 1; i >= 0; --i) {
        expect(snapshot[i], i);
      }
      expect(() => snapshot[snapshot.length], throwsRangeError);
      expect(() => snapshot[0] = 2, throwsUnsupportedError);
    }
    expect(SearchResultPages.append(results, const <int>[]), same(results));
  });
}
