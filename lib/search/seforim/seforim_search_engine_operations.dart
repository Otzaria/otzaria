// SearchEngineOperations on the KleiKodesh seforim engine (seforim-engine
// branch). One engine search per request:
// results, exact totals and per-book counts come from the same search
// (streamed, no re-query for counts, no top-K), snippets and highlights from
// the engine's located window.
import 'dart:async';

import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/models/search_match_policy.dart'
    show SearchQuerySemantics;

import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/models/books.dart' show PdfBook;
import 'package:otzaria/search/models/search_configuration.dart'
    show SearchMode;
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria_search/seforim_db.dart' as sdb;
import 'package:otzaria_search/otzaria_search.dart' as se;
import 'package:otzaria_search/otzaria_text.dart' as se;

import 'request_translation.dart' as tr;
import 'seforim_backend.dart';
import 'seforim_highlight.dart';
import 'seforim_highlight_prime.dart';

class SeforimSearchEngineOperations extends SearchEngineOperations
    implements SearchSnapshotEngineOperations {
  SeforimSearchEngineOperations(this._lib, this._catalog, this._snapshot);

  final sdb.SeforimLibrary _lib;
  final BookCatalog _catalog;
  final String _snapshot;
  static final _cancels = <int, (se.SearchCancelToken, int)>{};
  static final _cancelled = <int>{};
  static Set<int>? _baseBooks;

  @override
  Future<String> searchSnapshot() async => _snapshot;

  // ---- request translation (dart/otzaria_demo's mapping) ----

  /// Otzaria's `{word}_{index}` option keys by word index.
  static Map<int, Set<String>> wordOptions(Map<String, Map<String, bool>> m) {
    final out = <int, Set<String>>{};
    for (final e in m.entries) {
      final i = int.tryParse(e.key.substring(e.key.lastIndexOf('_') + 1));
      if (i == null) continue;
      out[i] = {
        for (final o in e.value.entries)
          if (o.value) o.key,
      };
    }
    return out;
  }

  static Map<int, int>? _spacing(Map<String, String> m) {
    if (m.isEmpty) return null;
    final out = <int, int>{};
    for (final e in m.entries) {
      final i = int.tryParse(e.key.split('-').first);
      final v = int.tryParse(e.value.trim());
      if (i != null && v != null) out[i] = v < 0 ? 0 : v;
    }
    return out;
  }

  /// The fuzzy mode's edit distance: the request's distance clamped to
  /// 0..2 (Otzaria's `_fuzzyDistance`, kMaxFuzzyDistance = 2).
  static int fuzzyDistanceOf(int distance) => distance.clamp(0, 2).toInt();

  se.SearchOptions options(SearchEngineRequest r, {bool forceExact = false}) {
    final mode = forceExact
        ? tr.SearchMode.exact
        : switch (r.searchMode) {
            SearchMode.exact => tr.SearchMode.exact,
            SearchMode.advanced => tr.SearchMode.advanced,
            SearchMode.fuzzy => tr.SearchMode.fuzzy,
          };
    final t = tr.OtzariaSearch(
      query: r.query,
      mode: mode,
      wordOptions: wordOptions(r.searchOptions),
      alternativeWords: r.alternativeWords,
      distance: r.distance,
      fuzzyDistance: fuzzyDistanceOf(r.distance),
      anyOrder: r.anyOrder,
      wordMatchMode: switch (r.wordMatchMode) {
        WordMatchMode.all => tr.WordMatchMode.all,
        WordMatchMode.anyWord => tr.WordMatchMode.anyWord,
        WordMatchMode.mostWords => tr.WordMatchMode.mostWords,
        WordMatchMode.atLeast => tr.WordMatchMode.atLeast,
      },
      wordMatchCount: r.wordMatchCount ?? 1,
      customSpacing: _spacing(r.customSpacing),
      negativeQuery: r.negativeQuery,
      // Otzaria's negativeDistance (the bloc passes the positive distance)
      negativeDistance: r.negativeDistance,
      negativeScope: switch (r.negativeScope) {
        SearchScope.wordDistance => tr.NegativeScope.wordDistance,
        SearchScope.sameParagraph => tr.NegativeScope.sameParagraph,
        SearchScope.sameSection => tr.NegativeScope.sameSection,
      },
      negativeWordOptions: wordOptions(r.negativeSearchOptions),
      negativeAlternativeWords: r.negativeAlternativeWords,
      // nikud / te'amim as typed: vocalized walks on the keep-marks index
      marksIndex: SeforimBackend.indexOptions.keepMarks,
      positionsIndex: SeforimBackend.indexOptions.positions,
      globalOptions: {
        if (r.matchNikud) tr.OtzariaOption.nikud: true,
        if (r.matchTaamim) tr.OtzariaOption.teamim: true,
      },
      // Otzaria's lexicons, where its engine applies them
      translations: SeforimBackend.instance.translations,
      acronymLexicon: SeforimBackend.instance.acronyms,
      magicDictionary: mode == tr.SearchMode.fuzzy
          ? SeforimBackend.instance.magicDictionary
          : null,
    );
    final o = t.toOptions();
    // a line regex runs only inside one book's text: library search stops it
    if (o.lineRegex != null) throw tr.LineRegexInLibrarySearch(r.query);
    // the positive scope: the whole line, or the whole section
    if (mode == tr.SearchMode.advanced && r.scope != SearchScope.wordDistance) {
      o.proximity = null;
      o.sameSection = r.scope == SearchScope.sameSection;
    }
    // hidden library books stay out of the search (Otzaria drops them from its index)
    o.books = _catalog.booksFor(
      r.facets,
      hidden: const HiddenLibraryStore().load(),
    );
    // Otzaria's engine continues a match onto the next line (continuesToNextLine)
    o.crossLine = true;
    switch (r.order) {
      case ResultsOrder.relevance:
        o.order = se.ResultsOrder.relevance;
        o.baseBooks.addAll(
          _baseBooks ??= (_lib.source as sdb.SeforimSqlDb).baseBooks(),
        );
      case ResultsOrder.generation:
        o.order = se.ResultsOrder.generation;
        o.bookGenerations.addAll(SeforimBackend.instance.generations);
      case ResultsOrder.catalogue:
        o.order = se.ResultsOrder.catalog;
    }
    return o;
  }

  /// The opened book's index highlight pattern from the engine's matched
  /// terms (a search primes it too; a restored tab primes it alone).
  @override
  void primeHighlightPattern(SearchEngineRequest request) => unawaited(
    SeforimHighlightPrime.prime(
      request,
      SearchQuerySemantics.regular,
      options: options,
      worker: _lib.worker,
    ),
  );

  @override
  void primeSmartHighlightPattern(SearchEngineRequest request) => unawaited(
    SeforimHighlightPrime.prime(
      request,
      SearchQuerySemantics.smart,
      options: options,
      worker: _lib.worker,
    ),
  );

  se.SearchCancelToken? _token(SearchEngineRequest r) {
    final id = r.cancelRequestId;
    if (id == null) return null;
    final e = _cancels[id];
    final t = e?.$1 ?? se.SearchCancelToken();
    _cancels[id] = (t, (e?.$2 ?? 0) + 1);
    if (_cancelled.contains(id)) t.cancel();
    return t;
  }

  void _release(SearchEngineRequest r, se.SearchCancelToken? t) {
    final id = r.cancelRequestId;
    final e = id == null ? null : _cancels[id];
    if (e == null || !identical(e.$1, t)) return;
    if (e.$2 <= 1) {
      _cancels.remove(id);
    } else {
      _cancels[id!] = (e.$1, e.$2 - 1);
    }
  }

  @override
  Future<void> cancelLexicalSearch(int requestId) async {
    // a cancel before the search starts is remembered (ids are not reused)
    _cancelled.add(requestId);
    if (_cancelled.length > 256) _cancelled.remove(_cancelled.first);
    _cancels[requestId]?.$1.cancel();
  }

  // ---- results ----

  static final _tag = RegExp(r'<[^>]*>');

  static String _plain(String html) => html
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), ' ')
      .replaceAll(_tag, '');

  /// The snippet as the results page expects it: HTML with `<mark>` around
  /// the matched words (the engine's marks), other tags dropped, ellipses
  /// for a cut window, the plain context around a short window.
  static String snippetHtml(sdb.SearchHit h) {
    final s = h.snippet;
    if (s == null) return _plain(h.text);
    final text = h.text;
    final out = StringBuffer();
    if (h.before.isNotEmpty) out.write('${_plain(h.before)} ');
    if (s.leadingEllipsis) out.write('... ');
    var at = s.start;
    // a window that starts inside a tag: skip to its end
    final lead = text.substring(s.start, s.end);
    final gt = lead.indexOf('>'), lt = lead.indexOf('<');
    if (gt >= 0 && (lt < 0 || gt < lt)) at = s.start + gt + 1;
    final marks = [...s.marks]..sort((a, b) => a.start.compareTo(b.start));
    for (final m in marks) {
      if (m.start < at || m.start + m.length > s.end) continue;
      out.write(_plain(text.substring(at, m.start)).replaceAll('\n', ' '));
      out.write(
        '<mark>${_plain(text.substring(m.start, m.start + m.length))}</mark>',
      );
      at = m.start + m.length;
    }
    // a window that cut a tag in half: drop the half tag
    var tail = text.substring(at, s.end).replaceAll('\n', ' ');
    final open = tail.lastIndexOf('<');
    if (open > tail.lastIndexOf('>')) tail = tail.substring(0, open);
    out.write(_plain(tail));
    if (s.trailingEllipsis) out.write(' ...');
    if (h.after.isNotEmpty) out.write(' ${_plain(h.after)}');
    return out.toString();
  }

  /// Where a hit opens, as the old engine's results say it: a user PDF at
  /// its page (0-based; the viewer opens page + 1), a user text book at its
  /// line, a footnote at its source line, a library line at its line index.
  Future<(int segment, bool isPdf, String key)> _place(
    int lineId,
    int bookId,
    int lineIndex,
    sdb.UserLineSource? user,
  ) async {
    final book = _catalog.of(bookId);
    if (user != null) {
      // a document the catalogue does not know yet: its key's extension says
      final pdf = book != null
          ? book.book is PdfBook
          : user.key.toLowerCase().endsWith('.pdf');
      return (pdf ? user.locator : user.line, pdf, book?.key ?? user.key);
    }
    var segment = lineIndex;
    if (sdb.isVirtualId(lineId)) {
      // a footnote opens at its source line
      final src = sdb.noteSourceOf(lineId)!.sourceLineId;
      segment = (await _lib.source.lineLocations([src]))[src]?.lineIndex ?? 0;
    }
    return (segment, false, book?.key ?? 'id:$bookId');
  }

  /// A grouped hit's sibling opens as a hit does (a user PDF at its page).
  Future<MergedSibling> _sibling(sdb.GroupSibling x) async {
    final (segment, isPdf, key) = await _place(
      x.lineId,
      x.bookId,
      x.lineIndex,
      x.userSource,
    );
    return MergedSibling(
      title: _catalog.of(x.bookId)?.book.title ?? x.bookTitle,
      reference: x.reference,
      id: BigInt.from(x.lineId),
      segment: BigInt.from(segment),
      isPdf: isPdf,
      filePath: key,
    );
  }

  Future<SearchResult> _result(sdb.SearchHit h) async {
    final book = _catalog.of(h.bookId);
    final (segment, isPdf, key) = await _place(
      h.lineId,
      h.bookId,
      h.lineIndex,
      h.userSource,
    );
    return SearchResult(
      title: book?.book.title ?? h.bookTitle,
      reference: h.reference,
      text: snippetHtml(h),
      id: BigInt.from(h.lineId),
      segment: BigInt.from(segment),
      isPdf: isPdf,
      filePath: key,
      mergedCount: h.groupSize,
      merged: [
        for (final x in h.siblings) await _sibling(x),
      ],
      textStatus: h.snippet == null ? TextStatus.stale : TextStatus.ok,
      continuesToNextLine: h.nextLineId != null,
    );
  }

  Map<String, int> _bookCounts(se.HitCounts c) {
    final out = <String, int>{};
    for (final e in c.byBook.entries) {
      final key = _catalog.of(e.key)?.key ?? 'id:${e.key}';
      out[key] = (out[key] ?? 0) + e.value;
    }
    return out;
  }

  /// The one search behind every call: pages of ready results and, when
  /// [withCounts], the exact totals on the last update. A user regex marks
  /// every occurrence (all-matches); grouping is Otzaria's, on the host.
  Stream<(SearchStreamUpdate, List<sdb.SearchHit>)> _hits(
    SearchEngineRequest r, {
    required int chunkSize,
    bool withCounts = true,
    bool forceExact = false,
  }) async* {
    final token = _token(r);
    final o = options(r, forceExact: forceExact);
    try {
      await for (final page in _lib.search(
        o,
        cancel: token,
        pageSize: chunkSize <= 0 ? 50 : chunkSize,
        offset: r.offset,
        limit: r.limit,
        withCounts: withCounts,
        matchMode: tr.isRegexSearch(o)
            ? se.SnippetMatchMode.allMatches
            : se.SnippetMatchMode.bestWindow,
        grouping: switch (r.grouping) {
          ResultGrouping.sameSection => sdb.Grouping.sameSection,
          // identical-text grouping is not in the engine yet (roadmap G6): flat
          ResultGrouping.identicalText => null,
          null => null,
        },
      )) {
        SeforimHighlight.addTerms(r.query, page.terms);
        final c = page.counts;
        // an in-book search of a section: the book's hits inside its lines
        final ranges = r.lineRanges;
        final hits = ranges == null
            ? page.results
            : [
                for (final h in page.results)
                  if (ranges.any(
                    (x) => x.contains(
                      _catalog.of(h.bookId)?.key ?? '',
                      h.lineIndex,
                    ),
                  ))
                    h,
              ];
        if (hits.isNotEmpty) {
          yield (
            SearchStreamUpdate(
              results: [for (final h in hits) await _result(h)],
              truncated: false,
            ),
            hits,
          );
        }
        if (c != null) {
          yield (
            SearchStreamUpdate(
              totalCount: c.total,
              bookCounts: _bookCounts(c),
              results: const [],
              truncated: false,
              groupCount: page.groupCount,
            ),
            const <sdb.SearchHit>[],
          );
        } else if (!page.complete) {
          yield (
            SearchCountProgress(foundSoFar: page.hitCount, truncated: false),
            const <sdb.SearchHit>[],
          );
        }
      }
    } on se.SearchCancelledException {
      return;
    } finally {
      _release(r, token);
    }
  }

  Stream<SearchStreamUpdate> _stream(
    SearchEngineRequest r, {
    required int chunkSize,
    bool withCounts = true,
    bool forceExact = false,
  }) => _hits(
    r,
    chunkSize: chunkSize,
    withCounts: withCounts,
    forceExact: forceExact,
  ).map((x) => x.$1);

  Future<List<SearchResult>> _list(
    SearchEngineRequest r, {
    bool forceExact = false,
  }) async => [
    await for (final u in _stream(
      r,
      chunkSize: 200,
      withCounts: false,
      forceExact: forceExact,
    ))
      ...u.results,
  ];

  Future<SearchPageResult> _page(SearchEngineRequest r) async {
    final results = <SearchResult>[];
    var total = 0;
    await for (final u in _stream(r, chunkSize: 200)) {
      results.addAll(u.results);
      if (u.totalCount != null && u is! SearchCountProgress) {
        total = u.totalCount!;
      }
    }
    return SearchPageResult(
      totalCount: total,
      results: results,
      truncated: false,
    );
  }

  Future<se.HitCounts> _counts(SearchEngineRequest r) async {
    final token = _token(r);
    try {
      return await _lib.counts(options(r), cancel: token);
    } finally {
      _release(r, token);
    }
  }

  /// Facet counts under [prefix]: every facet path of the hit books at or
  /// below it (category ancestors and dimension facets), as the app's
  /// FacetHelper.buildFacetCountsFromBookCounts counts them.
  Future<List<FacetCount>> _facets(SearchEngineRequest r, String prefix) async {
    final byBook = _bookCounts(await _counts(r));
    bool under(String f) {
      if (prefix == '/' || prefix.isEmpty) return true;
      final pre = prefix.endsWith('/')
          ? prefix.substring(0, prefix.length - 1)
          : prefix;
      return f == pre || f.startsWith('$pre/');
    }

    final out = <String, int>{};
    for (final b in _catalog.byId.values) {
      final n = byBook[b.key];
      if (n == null) continue;
      for (final path in b.facets) {
        // the path and each of its ancestors
        for (var at = path.length; at > 0; at = path.lastIndexOf('/', at - 1)) {
          final f = path.substring(0, at);
          if (under(f)) out[f] = (out[f] ?? 0) + n;
        }
      }
    }
    return [
      for (final e in out.entries)
        FacetCount(path: e.key, count: BigInt.from(e.value)),
    ];
  }

  // ---- SearchEngineOperations ----

  @override
  Stream<SearchStreamUpdate> searchStreamWithCounts(
    SearchEngineRequest request, {
    required int chunkSize,
  }) => _stream(request, chunkSize: chunkSize);

  @override
  Future<List<SearchResult>> searchExact(SearchEngineRequest request) =>
      _list(request);
  @override
  Future<List<SearchResult>> searchAdvanced(SearchEngineRequest request) =>
      _list(request);
  @override
  Future<List<SearchResult>> searchFuzzy(SearchEngineRequest request) =>
      _list(request);

  /// Literal phrase in the given books (the in-book exact search).
  @override
  Future<List<SearchResult>> searchInlineExact(SearchEngineRequest request) =>
      _list(request, forceExact: true);

  @override
  Future<SearchPageResult> searchAndCountExact(SearchEngineRequest request) =>
      _page(request);
  @override
  Future<SearchPageResult> searchAndCountAdvanced(
    SearchEngineRequest request,
  ) => _page(request);
  @override
  Future<SearchPageResult> searchAndCountFuzzy(SearchEngineRequest request) =>
      _page(request);

  Stream<List<SearchResult>> _results(SearchEngineRequest r, int chunkSize) =>
      _stream(
        r,
        chunkSize: chunkSize,
        withCounts: false,
      ).where((u) => u.results.isNotEmpty).map((u) => u.results);

  @override
  Stream<List<SearchResult>> searchExactStream(
    SearchEngineRequest request, {
    required int chunkSize,
  }) => _results(request, chunkSize);
  @override
  Stream<List<SearchResult>> searchAdvancedStream(
    SearchEngineRequest request, {
    required int chunkSize,
  }) => _results(request, chunkSize);
  @override
  Stream<List<SearchResult>> searchFuzzyStream(
    SearchEngineRequest request, {
    required int chunkSize,
  }) => _results(request, chunkSize);

  @override
  Future<int> countExact(SearchEngineRequest request) async =>
      (await _counts(request)).total;
  @override
  Future<int> countAdvanced(SearchEngineRequest request) async =>
      (await _counts(request)).total;
  @override
  Future<int> countFuzzy(SearchEngineRequest request) async =>
      (await _counts(request)).total;

  @override
  Future<Map<String, int>> countByBookExact(
    SearchEngineRequest request,
  ) async => _bookCounts(await _counts(request));
  @override
  Future<Map<String, int>> countByBookAdvanced(
    SearchEngineRequest request,
  ) async => _bookCounts(await _counts(request));
  @override
  Future<Map<String, int>> countByBookFuzzy(
    SearchEngineRequest request,
  ) async => _bookCounts(await _counts(request));

  @override
  Future<List<FacetCount>> getFacetCountsExact(
    SearchEngineRequest request, {
    required String facetPrefix,
  }) => _facets(request, facetPrefix);
  @override
  Future<List<FacetCount>> getFacetCountsAdvanced(
    SearchEngineRequest request, {
    required String facetPrefix,
  }) => _facets(request, facetPrefix);
  @override
  Future<List<FacetCount>> getFacetCountsFuzzy(
    SearchEngineRequest request, {
    required String facetPrefix,
  }) => _facets(request, facetPrefix);

  // ---- user regex `/.../` (the engine's word / words / line kinds; library search rejects line) ----

  static se.UserRegexKind _kind(String q) => se.parseUserRegex(q.trim()).kind;

  @override
  Stream<UserRegexStreamUpdate> searchUserRegexStream(
    SearchEngineRequest request, {
    required int chunkSize,
  }) async* {
    final kind = _kind(request.query);
    var found = 0;
    await for (final (u, hits) in _hits(request, chunkSize: chunkSize)) {
      found += u.results.length;
      final done = u.totalCount != null && u is! SearchCountProgress;
      yield UserRegexStreamUpdate(
        kind: kind,
        results: u.results,
        // every occurrence in the line (the locator's all-matches mode),
        // UTF-16 offsets into the line text
        matchRanges: [
          for (final h in hits)
            UserRegexLineMatches(
              ranges: [
                for (final (a, b) in h.highlights) se.HighlightRange(a, b),
              ],
            ),
        ],
        totalCount: done ? u.totalCount : null,
        bookCounts: done ? u.bookCounts : null,
        foundSoFar: found,
        progressDone: 0,
        progressTotal: 0,
        truncated: false,
        done: done,
        cancelled: false,
      );
    }
  }

  @override
  Future<CountResult> countUserRegex(SearchEngineRequest request) async =>
      CountResult(count: (await _counts(request)).total, truncated: false);

  @override
  Future<BookCountResult> countByBookUserRegex(
    SearchEngineRequest request,
  ) async => BookCountResult(
    counts: _bookCounts(await _counts(request)),
    truncated: false,
  );

  @override
  Future<FacetCountsResult> getFacetCountsUserRegex(
    SearchEngineRequest request, {
    required String facetPrefix,
  }) async => FacetCountsResult(
    counts: await _facets(request, facetPrefix),
    truncated: false,
  );
}
