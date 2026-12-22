// seforim-engine branch, book-view highlight phase 2: an opened book
// highlights exactly the words the engine matched for the query (the
// search's matched index terms), found in the line with the engine's own
// word rules (findAllMatches: HTML, entities, marks, quotes).
import 'package:otzaria_search/otzaria_search.dart' show findAllMatches;

abstract final class SeforimHighlight {
  static final _terms = <String, Set<String>>{};

  static String _key(String query) => query.trim();

  /// Records terms a search of [query] matched (called per result page).
  static void addTerms(String query, List<String> terms) {
    if (terms.isEmpty) return;
    if (_terms.length > 64 && !_terms.containsKey(_key(query))) {
      _terms.remove(_terms.keys.first);
    }
    (_terms[_key(query)] ??= {}).addAll(terms);
  }

  /// The highlight ranges ([start, end], UTF-16) of [query]'s matched words
  /// in [data]; null when the query has not been searched (the app's own highlighter runs then).
  static List<List<int>>? rangesFor(String data, String query) {
    final terms = _terms[_key(query)];
    if (terms == null || terms.isEmpty || data.isEmpty) return null;
    try {
      return [
        for (final m in findAllMatches(data, terms.toList()))
          [m.start, m.start + m.length],
      ];
    } catch (_) {
      return null;
    }
  }
}
