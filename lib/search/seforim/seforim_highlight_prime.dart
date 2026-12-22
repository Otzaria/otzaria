// seforim-engine branch: the opened book's index-backed highlight pattern for
// a search request, made from the terms the engine's own walks matched (a
// search session's group terms) and Otzaria's index patterns over them
// (otzaria_text.dart). It runs for every search and for a restored tab or a
// reopened book, so the book highlights the same words without a new search.
import 'dart:async';

import 'package:otzaria/search/models/search_configuration.dart'
    show SearchMode;
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/models/search_match_policy.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as text_utils;
import 'package:otzaria_search/otzaria_search.dart' as se;
import 'package:otzaria_search/otzaria_text.dart' as se;

/// The engine calls the prime needs: the request's search options (the same
/// translation a real search uses) and a search session over them.
typedef PrimeOptions = se.SearchOptions Function(SearchEngineRequest request);

abstract final class SeforimHighlightPrime {
  /// Primes the highlight cache of [request] under [semantics] (Otzaria's
  /// `primeHighlightPattern` / `primeSmartHighlightPattern`). Fire-and-forget.
  static Future<void> prime(
    SearchEngineRequest request,
    SearchQuerySemantics semantics, {
    required PrimeOptions options,
    required se.SearchWorker worker,
  }) {
    final indexed = IndexHighlightRequests.indexHighlightRequest(request);
    if (indexed == null) return Future.value();
    request = indexed;
    if (request.searchMode != SearchMode.fuzzy) {
      semantics = SearchQuerySemantics.regular;
    }
    final r = request;
    final s = semantics;
    return text_utils.primeHighlightPattern(
      searchQuery: r.query,
      searchOptions: r.searchOptions,
      alternativeWords: r.alternativeWords,
      spacingValues: r.customSpacing,
      searchDistance: r.distance,
      isFuzzy: r.searchMode == SearchMode.fuzzy,
      anyOrder: r.anyOrder,
      querySemantics: s,
      fetch: () => pattern(r, s, options: options, worker: worker),
    );
  }

  /// The pattern itself: smart = Otzaria's index smart pattern, fuzzy = its
  /// index fuzzy pattern, advanced = its index highlight pattern; each word's
  /// terms are the ones the engine's walks matched for it.
  static Future<HighlightPattern?> pattern(
    SearchEngineRequest r,
    SearchQuerySemantics semantics, {
    required PrimeOptions options,
    required se.SearchWorker worker,
  }) async {
    Future<List<List<String>>> groupTerms(SearchEngineRequest q) async {
      final session = await worker.searchStreaming(options(q));
      try {
        return await session.groupTerms();
      } finally {
        await session.close();
      }
    }

    // One fuzzy word's matched terms (its edit-distance terms and dictionary
    // forms): a search of that word alone, as Otzaria scans each word alone.
    Future<List<String>> wordTerms(String word) async => [
      for (final g in await groupTerms(
        r.copyWith(
          query: word,
          searchOptions: const {},
          alternativeWords: const {},
          customSpacing: const {},
        ),
      ))
        ...g,
    ];

    if (semantics == SearchQuerySemantics.smart) {
      final words = se.smartIndexHighlightWords(r.query, exact: false);
      return HighlightPattern.of(
        se.generateIndexSmartHighlightPattern(
          query: r.query,
          exact: false,
          terms: {for (final w in words) w: await wordTerms(w)},
        ),
      );
    }
    switch (r.searchMode) {
      case SearchMode.fuzzy:
        final tokens =
            se.fuzzyIndexHighlightTokens(r.query) ?? const <String>[];
        return HighlightPattern.of(
          se.generateIndexFuzzyHighlightPattern(
            query: r.query,
            perTokenTerms: [for (final t in tokens) await wordTerms(t)],
          ),
        );
      case SearchMode.advanced:
        return HighlightPattern.of(
          se.generateIndexHighlightPattern(
            query: r.query,
            distance: r.distance < 0 ? 0 : r.distance,
            perWordTerms: await groupTerms(r),
            customSpacing: r.customSpacing,
            alternativeWords: r.alternativeWords,
            searchOptions: r.searchOptions,
            anyOrder: r.anyOrder,
          ),
        );
      case SearchMode.exact:
        return null;
    }
  }
}
