// The app's side of the Otzaria request mapping. The mapping itself
// (OtzariaSearch: Otzaria's modes, options, distance, negative query, regex
// queries and every Otzaria value the engine leaves to its host) is the engine
// package's Otzaria profile, package:otzaria_search/otzaria_query.dart; only
// what library search adds is here.
export 'package:otzaria_search/otzaria_query.dart';

/// A line-kind user regex (a pattern crossing spaces) sent to library search:
/// the engine searches it only inside one book's text (ABI 45), so the app
/// stops it before the engine and tells the user.
class LineRegexInLibrarySearch implements Exception {
  final String query;
  const LineRegexInLibrarySearch(this.query);
  @override
  String toString() =>
      'LineRegexInLibrarySearch: a regex crossing spaces runs only inside a book';
}
