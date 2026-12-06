import 'dart:collection';

/// Immutable page snapshots. Appending copies the page directory, never the
/// previously loaded hits. Keeping a previous state does not retain later pages.
final class SearchResultPages<T> extends ListBase<T> {
  SearchResultPages._(this._pages);

  final List<({int end, List<T> hits})> _pages;

  static List<T> append<T>(List<T> previous, List<T> next) {
    if (next.isEmpty) return previous;
    return SearchResultPages<T>._([
      if (previous is SearchResultPages<T>)
        ...previous._pages
      else if (previous.isNotEmpty)
        (end: previous.length, hits: List<T>.unmodifiable(previous)),
      (end: previous.length + next.length, hits: List<T>.unmodifiable(next)),
    ]);
  }

  @override
  int get length => _pages.last.end;

  @override
  T operator [](int index) {
    RangeError.checkValidIndex(index, this);
    var lo = 0;
    var hi = _pages.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (index < _pages[mid].end) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    return _pages[lo].hits[index - (lo == 0 ? 0 : _pages[lo - 1].end)];
  }

  @override
  Iterator<T> get iterator => _pages.expand((page) => page.hits).iterator;

  @override
  set length(int value) => throw UnsupportedError('Immutable search results');

  @override
  void operator []=(int index, T value) =>
      throw UnsupportedError('Immutable search results');
}
