// SearchEngineOperations on the KleiKodesh seforim engine (seforim-engine
// branch). One engine search per request:
// results, exact totals and per-book counts come from the same search
// (streamed, no re-query for counts, no top-K), snippets and highlights from
// the engine's located window.
import 'dart:async';
import 'dart:math' show max, min;

import 'package:collection/collection.dart';

import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/models/search_match_policy.dart'
    show SearchQuerySemantics;

import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/models/books.dart' show PdfBook;
import 'package:otzaria/search/models/search_configuration.dart'
    show SearchMode;
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show holyNameForPlaceholderWord;
import 'package:otzaria_search/otzaria_query.dart' as tr;
import 'package:otzaria_search/seforim_db.dart' as sdb;
import 'package:otzaria_search/otzaria_search.dart' as se;
import 'package:otzaria_search/otzaria_text.dart' as se;

import 'app_seforim_db.dart';
import 'identical_text_groups.dart';
import 'noted_line.dart';
import 'seforim_backend.dart';
import 'seforim_highlight_prime.dart';
import 'seforim_index_writer.dart' show appUserKey;
import 'seforim_snippet.dart';
import 'user_headings.dart';

class SeforimSearchEngineOperations extends SearchEngineOperations
    implements SearchSnapshotEngineOperations, SearchRowLocatorOperations {
  SeforimSearchEngineOperations(this._lib, this._catalog, this._snapshot);

  final sdb.SeforimLibrary _lib;
  final BookCatalog _catalog;
  final String _snapshot;
  static final _cancels = <int, (se.SearchCancelToken, int)>{};
  static final _cancelled = <int>{};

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
    // [AppSeforimDb.heRefs] and [UserHeadings] give Otzaria's references
    final o = t.toOptions()..hitReference = se.HitReference.heRef;
    if (o.lineRegex == null && tr.isRegexSearch(o)) {
      _adjacentRegexWords(o, r.query);
    } else if (o.lineRegex == null) {
      // the positive scope: the whole line, or the whole section
      if (mode == tr.SearchMode.advanced &&
          r.scope != SearchScope.wordDistance) {
        o.proximity = null;
        o.sameSection = r.scope == SearchScope.sameSection;
      }
      _negativeSpacing(o, r);
      _multiWordAlternatives(o);
    }
    // a search inside an open book reads it also when it is hidden
    o.books = _catalog.booksFor(
      r.facets,
      hidden: r.insideBook ? null : const HiddenLibraryStore().load(),
    );
    o.crossLine =
        !forceExact && mode != tr.SearchMode.fuzzy && _crossesLines(o);
    // the texts decide a regex of a whole line: a capped word would lose lines
    o.maxExpandedTerms = o.lineRegex == null ? _maxForms : 0;
    o.capInScope = true;
    _orderBy(o, r.order);
    return o;
  }

  /// Orders the hits of [o], over the books it reads now, by [order].
  void _orderBy(se.SearchOptions o, ResultsOrder order) {
    // relevance is not defined for a regex of a whole line
    if (o.lineRegex != null) order = ResultsOrder.catalogue;
    o.bookGenerations.clear();
    final books = o.books;
    if (order == ResultsOrder.relevance) {
      o.order = se.ResultsOrder.relevance;
      o.baseBooks.addAll(
        _catalog.baseBooks ??= (_lib.source as AppSeforimDb).baseBooks(),
      );
    } else if (order == ResultsOrder.generation || _hasUserBooks(books)) {
      final ranks = _catalog.ranks(order);
      o.order = se.ResultsOrder.generation;
      o.bookGenerations.addAll(
        books == null ? ranks : {for (final id in books) id: ?ranks[id]},
      );
    } else {
      o.order = se.ResultsOrder.catalog;
    }
  }

  /// Whether [books] (null: all) are several, with user documents among them:
  /// the engine's own catalogue order is not the app's for those.
  bool _hasUserBooks(List<int>? books) => books == null
      ? _catalog.byUserBookId.isNotEmpty
      : books.length > 1 && books.any(sdb.isUserId);

  /// The most forms one word expands to (Otzaria's ceiling; the engine's own
  /// default, 2,000, drops results of short words with "part of word").
  static const _maxForms = 50000;

  /// A regex of several words is one phrase, as in Otzaria: its words
  /// adjacent, in order.
  static void _adjacentRegexWords(se.SearchOptions o, String query) {
    final words = se.parseUserRegex(query.trim()).words;
    if (words.length < 2) return;
    // the parsed words: `\s+` separates words too
    o.terms
      ..clear()
      ..addAll([for (final w in words) se.WordSpec(w, regex: w)]);
    o.proximity = se.Proximity.ordered(List.filled(words.length - 1, 0));
  }

  /// The negative words' own spacing: per pair, in order; a pair without one
  /// takes the negative distance.
  static void _negativeSpacing(se.SearchOptions o, SearchEngineRequest r) {
    final gaps = _spacing(r.negativeCustomSpacing) ?? const {};
    final words = o.terms.where((t) => t.exclude == true).length;
    if (gaps.isEmpty ||
        words < 2 ||
        r.negativeScope != SearchScope.wordDistance) {
      return;
    }
    o.exclude?.proximity = se.Proximity.ordered([
      for (var i = 0; i < words - 1; i++) gaps[i] ?? r.negativeDistance,
    ]);
  }

  /// An alternative of several words is a phrase in its word's place. Where
  /// the engine cannot place one, it finds nothing (as in Otzaria), rather
  /// than each of its words alone.
  static void _multiWordAlternatives(se.SearchOptions o) {
    bool isPhrase(Object a) =>
        a is se.WordSpec && tr.splitQueryWords(a.text).length > 1;
    final positive = o.terms.where((t) => t.exclude != true).toList();
    // the engine makes a variant per choice of phrases, 64 at most
    final variants = positive.fold(
      1,
      (n, t) => n * (1 + t.alternatives.where(isPhrase).length),
    );
    // the engine refuses phrases with a partial word match, even of one word
    o.alternativesAsPhrases =
        !o.sameSection &&
        (o.wordMatch == null || o.wordMatch!.mode == 'all') &&
        (o.proximity?.gaps != null || positive.length == 1) &&
        variants <= 65;
    for (final t in o.terms) {
      if (t.exclude == true || !o.alternativesAsPhrases) {
        t.alternatives.removeWhere(isPhrase);
      }
    }
  }

  /// Otzaria continues a match onto the next line only for words in their
  /// typed order, and never in a search of nikud / te'amim.
  static bool _crossesLines(se.SearchOptions o) =>
      o.proximity?.gaps != null &&
      !o.matchNikud &&
      !o.matchTeamim &&
      !o.terms.any(
        (t) => t.options.matchNikud == true || t.options.matchTeamim == true,
      );

  /// The opened book's index highlight pattern from the engine's matched
  /// terms, prepared when a search has results.
  @override
  void primeHighlightPattern(SearchEngineRequest request) =>
      SeforimHighlightPrime.warmUp(
        () =>
            primeReaderHighlightPattern(request, SearchQuerySemantics.regular),
      );

  @override
  void primeSmartHighlightPattern(SearchEngineRequest request) =>
      SeforimHighlightPrime.warmUp(
        () => primeReaderHighlightPattern(request, SearchQuerySemantics.smart),
      );

  @override
  Future<bool> primeReaderHighlightPattern(
    SearchEngineRequest request,
    SearchQuerySemantics semantics, {
    bool Function()? isVisible,
  }) async {
    final token = _token(request);
    try {
      if (SeforimBackend.instance.lexiconsFor(request) case final pending?) {
        await pending;
      }
      return await SeforimHighlightPrime.prime(
        request,
        semantics,
        options: options,
        worker: _lib.worker,
        cancel: token,
        retryIfWaiting: isVisible,
      );
    } finally {
      _release(request, token);
    }
  }

  @override
  Future<HighlightPattern?> preparePdfWordHighlightPattern(
    SearchEngineRequest request, {
    required String indexedFilePath,
  }) async {
    final indexed = IndexHighlightRequests.indexHighlightRequest(request);
    if (indexed == null) return null;
    final documents = await _lib.documents();
    if (!documents.any((d) => appUserKey(d.key) == indexedFilePath)) {
      return null;
    }
    final token = _token(indexed);
    try {
      if (SeforimBackend.instance.lexiconsFor(indexed) case final pending?) {
        await pending;
      }
      return await SeforimHighlightPrime.pattern(
        indexed,
        SearchQuerySemantics.regular,
        options: options,
        worker: _lib.worker,
        cancel: token,
      );
    } finally {
      _release(indexed, token);
    }
  }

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
  Future<void> cancelLexicalSearch(int requestId) async => cancel(requestId);

  /// Cancels the calls of [requestId]; needs no open library.
  static void cancel(int requestId) {
    // a cancel before the search starts is remembered (ids are not reused)
    _cancelled.add(requestId);
    if (_cancelled.length > 256) _cancelled.remove(_cancelled.first);
    _cancels[requestId]?.$1.cancel();
  }

  // ---- results ----

  /// A document the catalogue does not know yet: its key's extension says.
  bool _isPdf(int bookId, sdb.UserLineSource user) =>
      switch (_catalog.of(bookId)?.book) {
        null => user.key.toLowerCase().endsWith('.pdf'),
        final book => book is PdfBook,
      };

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
      final pdf = _isPdf(bookId, user);
      return (
        pdf ? user.locator : user.line,
        pdf,
        book?.key ?? appUserKey(user.key),
      );
    }
    var segment = lineIndex;
    if (sdb.isVirtualId(lineId)) {
      // a footnote opens at its source line
      final src = sdb.noteSourceOf(lineId)!.sourceLineId;
      segment = (await _lib.source.lineLocations([src]))[src]?.lineIndex ?? 0;
    }
    return (segment, false, book?.key ?? 'id:$bookId');
  }

  /// The references of the personal documents' lines, by line id (the engine
  /// names library lines only).
  Future<Map<int, String>> userReferences(
    Map<int, sdb.UserLineSource> lines,
  ) => UserHeadings.of(_lib).references(
    lines,
    (bookId, source) => (
      title: _catalog.of(bookId)?.book.title ?? appUserKey(source.key),
      isPdf: _isPdf(bookId, source),
    ),
  );

  /// A grouped hit's sibling opens as a hit does (a user PDF at its page).
  Future<MergedSibling> _sibling(
    sdb.GroupSibling x,
    Map<int, String> userReferences,
  ) async {
    final (segment, isPdf, key) = await _place(
      x.lineId,
      x.bookId,
      x.lineIndex,
      x.userSource,
    );
    return MergedSibling(
      title: _catalog.of(x.bookId)?.book.title ?? x.bookTitle,
      reference: userReferences[x.lineId] ?? x.reference,
      id: BigInt.from(x.lineId),
      segment: BigInt.from(segment),
      isPdf: isPdf,
      filePath: key,
    );
  }

  Future<List<SearchResult>> _resultsOf(List<sdb.SearchHit> hits) async {
    final references = await userReferences({
      for (final h in hits) ...{
        h.lineId: ?h.userSource,
        for (final x in h.siblings) x.lineId: ?x.userSource,
      },
    });
    final notedLines = notedLinesOf(_lib.source as AppSeforimDb, {
      for (final h in hits)
        if (h.snippet?.breakAt case final breakAt?) ...{
          h.lineId: h.text.substring(0, breakAt),
          ?h.nextLineId: h.text.substring(breakAt + 1),
        } else
          h.lineId: h.text,
    });
    NotedLine? noted(sdb.SearchHit h) => switch (h.snippet?.breakAt) {
      null => notedLines[h.lineId],
      final breakAt => NotedLine.joined(
        h.text,
        breakAt,
        notedLines[h.lineId],
        notedLines[h.nextLineId],
      ),
    };
    return [for (final h in hits) await _result(h, references, noted(h))];
  }

  Future<SearchResult> _result(
    sdb.SearchHit h,
    Map<int, String> userReferences,
    NotedLine? noted,
  ) async {
    final book = _catalog.of(h.bookId);
    final (segment, isPdf, key) = await _place(
      h.lineId,
      h.bookId,
      h.lineIndex,
      h.userSource,
    );
    return SearchResult(
      title: book?.book.title ?? h.bookTitle,
      reference: userReferences[h.lineId] ?? h.reference,
      text: snippetHtml(h, noted),
      id: BigInt.from(h.lineId),
      segment: BigInt.from(segment),
      isPdf: isPdf,
      filePath: key,
      mergedCount: h.groupSize,
      merged: [
        for (final x in h.siblings) await _sibling(x, userReferences),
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

  /// The smart search's words, as the old engine read them: anywhere in the
  /// line with their near and dictionary forms, a quoted part also as written;
  /// an exact or wholly quoted query is one phrase. No other option applies.
  se.SearchOptions smartOptions(SearchEngineRequest r) {
    final words = tr.splitQueryWordsWithPhrases(r.query);
    final exact =
        r.searchMode == SearchMode.exact || words.every((w) => w.$2 == 0);
    final o = options(
      SearchEngineRequest(
        query: exact ? words.map((w) => w.$1).join(' ') : r.query,
        facets: r.facets,
        lineRanges: r.lineRanges,
        insideBook: r.insideBook,
        order: r.order,
        searchMode: exact ? SearchMode.exact : SearchMode.fuzzy,
        distance: exact ? 0 : r.distance,
        matchNikud: r.matchNikud,
        matchTaamim: r.matchTaamim,
      ),
    );
    final names = {
      for (final (i, term) in o.terms.indexed)
        i: ?holyNameForPlaceholderWord(term.text),
    };
    names.forEach((i, name) {
      final options = o.terms[i].options;
      o.terms[i].alternatives.add(
        se.WordSpec(
          name,
          options: se.WordOptions(fuzzyDistance: options.fuzzyDistance),
        ),
      );
    });
    // the name's own dictionary forms
    if (o.lexicalFuzzy) {
      SeforimBackend.instance.magicDictionary?.expand(o, names);
    }
    // a quoted part is literal and adjacent, also without the dictionary
    if (!exact && words.any((w) => w.$2 != null)) {
      o.lexicalFuzzy = false;
      for (final (i, term) in o.terms.indexed) {
        term.phrase = words[i].$2;
      }
    }
    // only a phrase continues onto the next line
    o.crossLine &= exact;
    return o;
  }

  /// The words shown on each side of a match.
  static const _contextWords = 40;

  /// The request's search: [options], inside the lines the request names.
  se.SearchOptions _scoped(
    SearchEngineRequest r, {
    bool forceExact = false,
    bool smart = false,
  }) {
    final o = smart ? smartOptions(r) : options(r, forceExact: forceExact);
    o.contextWords = _contextWords;
    final ranges = r.lineRanges;
    if (ranges == null) return o;
    final allowed = o.books?.toSet();
    final scoped = [
      for (final range in ranges)
        if (_bookIdOf(range.filePath) case final id?
            when allowed?.contains(id) ?? true)
          (id, range),
    ];
    o.books = {for (final (id, _) in scoped) id}.toList();
    _orderBy(o, r.order);
    if (scoped.any((s) => s.$2.start > 0 || s.$2.end != null)) {
      o.lineRanges = [
        for (final (id, range) in scoped) ?_linesOf(id, range),
      ];
    }
    return o;
  }

  /// The engine's book id of an indexed file path; null for an unknown book.
  int? _bookIdOf(String key) => key.startsWith('id:')
      ? int.tryParse(key.substring(3))
      : _catalog.byUserBookId.entries
            .where((e) => e.value.key == key)
            .firstOrNull
            ?.key;

  /// A range as the engine takes it, its last line included; null when empty.
  (int, int, int)? _linesOf(int bookId, BookLineRange range) {
    final first = max(range.start, 0);
    final count = sdb.isUserId(bookId)
        ? 1 << sdb.userLineBits
        : (_lib.source as AppSeforimDb).bookLineCount(bookId);
    final end = min(range.end ?? count, count);
    return first < end ? (bookId, first, end - 1) : null;
  }

  /// The one search behind every call: ready results as they are found and,
  /// when [withCounts], the exact totals on the last update. A user regex marks
  /// every occurrence (all-matches); grouping is Otzaria's, on the host. The
  /// engine package holds the last searches: the next page of one, or another
  /// grouping of it, searches nothing.
  Stream<(SearchStreamUpdate, List<sdb.SearchHit>)> _hits(
    SearchEngineRequest r, {
    required int chunkSize,
    bool withCounts = true,
    bool forceExact = false,
    bool smart = false,
  }) async* {
    final token = _token(r);
    final size = chunkSize <= 0 ? 50 : chunkSize;
    final end = r.limit > 0 ? r.offset + r.limit : 1 << 62;
    var next = r.offset;
    var restarted = false;
    try {
      if (!forceExact && !smart) {
        if (SeforimBackend.instance.lexiconsFor(r) case final pending?) {
          await pending;
        }
      }
      final o = _scoped(r, forceExact: forceExact, smart: smart);
      final regex = o.lineRegex != null || tr.isRegexSearch(o);
      if (r.grouping == ResultGrouping.identicalText && !regex) {
        await for (final update in _identicalText(r, o, size, token)) {
          yield update;
        }
        return;
      }
      final grouped = r.grouping == ResultGrouping.sameSection;
      while (true) {
        try {
          await for (final list in _lib.search(
            o,
            cancel: token,
            matchMode: regex
                ? se.SnippetMatchMode.allMatches
                : se.SnippetMatchMode.bestWindow,
            grouping: grouped ? sdb.Grouping.sameSection : null,
          )) {
            // a group grows until the search ends
            final ready = grouped && !list.complete ? 0 : min(end, list.length);
            while (next < ready) {
              final hits = await _lib.rows(list, next, min(size, ready - next));
              next += hits.length;
              yield (
                SearchStreamUpdate(
                  results: await _resultsOf(hits),
                  truncated: false,
                ),
                hits,
              );
              // a held search has already ended, and its token stops nothing
              if (token?.isCancelled ?? false) return;
            }
            if (!withCounts) {
              if (next >= end) return;
            } else if (list.counts case final counts?) {
              yield (
                SearchStreamUpdate(
                  totalCount: counts.total,
                  bookCounts: _bookCounts(counts),
                  results: const [],
                  truncated: list.truncated,
                  groupCount: list.groupCount,
                ),
                const <sdb.SearchHit>[],
              );
            } else {
              yield (
                SearchCountProgress(
                  foundSoFar: list.hitCount,
                  truncated: false,
                ),
                const <sdb.SearchHit>[],
              );
            }
          }
          return;
        } on sdb.SearchEndedError {
          if (token?.isCancelled ?? false) return;
          // the user index was opened again: the search goes on in the new one
          final (lib, _) = await SeforimBackend.instance.library();
          if (restarted || !identical(lib, _lib)) rethrow;
          restarted = true;
        }
      }
    } on se.SearchCancelledException {
      return;
    } finally {
      _release(r, token);
    }
  }

  /// [_hits] with the lines of one text as one result: the engine finds the
  /// hits, their texts make the groups.
  Stream<(SearchStreamUpdate, List<sdb.SearchHit>)> _identicalText(
    SearchEngineRequest r,
    se.SearchOptions o,
    int size,
    se.SearchCancelToken? token,
  ) async* {
    final groups = await IdenticalTextGroups.of(
      _lib,
      o,
      snapshot: _snapshot,
      cancel: token,
    );
    yield (
      SearchStreamUpdate(
        totalCount: groups.counts.total,
        bookCounts: _bookCounts(groups.counts),
        results: const [],
        truncated: groups.truncated,
        groupCount: groups.length,
      ),
      const <sdb.SearchHit>[],
    );
    final lines = groups.firstLines(r.offset, r.limit);
    if (lines.isNotEmpty) {
      // the same search over these lines alone gives them ready. In another
      // order than its own the index reads every hit of the search again.
      o
        ..order = se.ResultsOrder.catalog
        ..bookGenerations.clear()
        ..positionRanges = [
          for (final p in await _lib.worker.firstValues('position', lines))
            (p, p),
        ];
      final list = await _lib.search(o, cancel: token).last;
      final places = {for (final (i, line) in lines.indexed) line: i};
      // while an update writes, two books may share a position
      final found = [
        for (final hit in await _lib.rows(list, 0, list.length))
          if (places.containsKey(hit.lineId)) hit,
      ]..sort((a, b) => places[a.lineId]!.compareTo(places[b.lineId]!));
      for (final part in found.slices(size)) {
        final hits = await _withOthers(part, groups);
        yield (
          SearchStreamUpdate(results: await _resultsOf(hits), truncated: false),
          hits,
        );
      }
    }
  }

  Future<List<sdb.SearchHit>> _withOthers(
    List<sdb.SearchHit> hits,
    IdenticalTextGroups groups,
  ) async {
    final others = [for (final h in hits) ...groups.group(h.lineId).others];
    final own = others.where((id) => !sdb.isUserId(id)).toList();
    final user = others.where(sdb.isUserId).toList();
    final where = await _lib.source.lineLocations(own);
    final references = await _lib.source.heRefs(own);
    final sources = Map.fromIterables(user, await _lib.lineSources(user));
    final titles = await _lib.bookTitles();
    sdb.GroupSibling sibling(int id) {
      final bookId = sdb.isUserId(id) ? sdb.userBookOf(id) : where[id]!.bookId;
      return sdb.GroupSibling(
        id,
        bookId,
        titles[bookId] ?? '',
        where[id]?.lineIndex ?? 0,
        references[id] ?? '',
        userSource: sources[id],
      );
    }

    return [
      for (final h in hits)
        sdb.SearchHit(
          hitIndex: h.hitIndex,
          lineId: h.lineId,
          bookId: h.bookId,
          bookTitle: h.bookTitle,
          lineIndex: h.lineIndex,
          reference: h.reference,
          text: h.text,
          snippet: h.snippet,
          before: h.before,
          after: h.after,
          nextLineId: h.nextLineId,
          groupSize: groups.group(h.lineId).size,
          siblings: [
            for (final id in groups.group(h.lineId).others)
              if (sdb.isUserId(id) || where.containsKey(id)) sibling(id),
          ],
          userSource: h.userSource,
        ),
    ];
  }

  Stream<SearchStreamUpdate> _stream(
    SearchEngineRequest r, {
    required int chunkSize,
    bool withCounts = true,
    bool forceExact = false,
    bool smart = false,
  }) => _hits(
    r,
    chunkSize: chunkSize,
    withCounts: withCounts,
    forceExact: forceExact,
    smart: smart,
  ).map((x) => x.$1);

  Future<List<SearchResult>> _list(
    SearchEngineRequest r, {
    bool forceExact = false,
    bool smart = false,
  }) async => [
    await for (final u in _stream(
      r,
      chunkSize: 200,
      withCounts: false,
      forceExact: forceExact,
      smart: smart,
    ))
      ...u.results,
  ];

  Future<SearchPageResult> _page(SearchEngineRequest r) async {
    final results = <SearchResult>[];
    var total = 0;
    var truncated = false;
    await for (final u in _stream(r, chunkSize: 200)) {
      results.addAll(u.results);
      if (u.totalCount != null && u is! SearchCountProgress) {
        total = u.totalCount!;
        truncated = u.truncated;
      }
    }
    return SearchPageResult(
      totalCount: total,
      results: results,
      truncated: truncated,
    );
  }

  Future<({se.HitCounts hits, bool truncated})> _counts(
    SearchEngineRequest r,
  ) async {
    final token = _token(r);
    try {
      if (SeforimBackend.instance.lexiconsFor(r) case final pending?) {
        await pending;
      }
      final o = _scoped(r);
      if (o.lineRegex != null) {
        final c = await _lib.counts(o, cancel: token);
        return (hits: c, truncated: c.total == o.maxHits);
      }
      final c = await _lib.count(o, cancel: token);
      return (
        hits: se.HitCounts(c.total, c.byBook, c.total, c.exact),
        truncated: c.truncated,
      );
    } finally {
      _release(r, token);
    }
  }

  /// Facet counts under [prefix]: every facet path of the hit books at or
  /// below it (category ancestors and dimension facets), as the app's
  /// FacetHelper.buildFacetCountsFromBookCounts counts them.
  Future<FacetCountsResult> _facets(
    SearchEngineRequest r,
    String prefix,
  ) async {
    final (:hits, :truncated) = await _counts(r);
    final byBook = _bookCounts(hits);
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
    return FacetCountsResult(
      counts: [
        for (final e in out.entries)
          FacetCount(path: e.key, count: BigInt.from(e.value)),
      ],
      truncated: truncated,
    );
  }

  /// In a flat list ordered by book (generation or catalogue) the hits of a
  /// book are in a row, so the first row of [facet] is the number of hits of
  /// the books before its first book: the held search's per-book counts give
  /// it without reading a row. The two rows around it are read to check it
  /// (an index built in another order, user documents): null when they do not
  /// agree, and for relevance or a grouping, whose order no count gives.
  @override
  Future<int?> firstRowOf(SearchEngineRequest r, String facet) async {
    if (r.grouping != null) return null;
    final o = _scoped(r);
    if (o.order == se.ResultsOrder.relevance) return null;
    final target = _catalog.booksFor([
      facet,
    ], hidden: const HiddenLibraryStore().load())?.toSet();
    if (target == null || target.isEmpty) return null;
    bool inTarget(int book) => target.contains(sdb.sourceBookOf(book) ?? book);
    final token = _token(r);
    try {
      // the same request again: the engine holds it and searches nothing
      final list = await _lib.search(o, cancel: token).last;
      final counts = list.counts;
      if (counts == null || list.length != counts.total) return null;

      final ids = _catalog.catalogueIds;
      final order = ids.isNotEmpty ? ids : _lib.source.catalogBookOrder();
      final place = {for (final (i, id) in order.indexed) id: i};
      const last = 1 << 40;
      // a notes book right after its book; an unknown book after them all
      int catalogue(int book) => switch (sdb.sourceBookOf(book)) {
        final source? => 2 * (place[source] ?? last) + 1,
        null => place[book] == null ? 2 * last + book : 2 * place[book]!,
      };
      final generation = o.order == se.ResultsOrder.generation
          ? o.bookGenerations
          : const <int, int>{};
      final books = counts.byBook.keys.toList()
        ..sort((a, b) {
          final c = (generation[a] ?? last).compareTo(generation[b] ?? last);
          return c != 0 ? c : catalogue(a).compareTo(catalogue(b));
        });
      var row = 0;
      for (final book in books) {
        if (inTarget(book)) break;
        row += counts.byBook[book]!;
      }
      if (row >= list.length) return null;
      final around = await _lib.rows(list, row == 0 ? 0 : row - 1, 2);
      if (row == 0) {
        return around.isNotEmpty && inTarget(around.first.bookId) ? row : null;
      }
      return around.length == 2 &&
              !inTarget(around.first.bookId) &&
              inTarget(around.last.bookId)
          ? row
          : null;
    } finally {
      _release(r, token);
    }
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
  Future<List<SearchResult>> searchSmartLexical(
    SearchEngineRequest request,
  ) async {
    final results = await _list(request, smart: true);
    if (request.offset == 0 && results.isNotEmpty) {
      primeSmartHighlightPattern(request);
    }
    return results;
  }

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
      (await _counts(request)).hits.total;
  @override
  Future<int> countAdvanced(SearchEngineRequest request) async =>
      (await _counts(request)).hits.total;
  @override
  Future<int> countFuzzy(SearchEngineRequest request) async =>
      (await _counts(request)).hits.total;

  @override
  Future<Map<String, int>> countByBookExact(
    SearchEngineRequest request,
  ) async => _bookCounts((await _counts(request)).hits);
  @override
  Future<Map<String, int>> countByBookAdvanced(
    SearchEngineRequest request,
  ) async => _bookCounts((await _counts(request)).hits);
  @override
  Future<Map<String, int>> countByBookFuzzy(
    SearchEngineRequest request,
  ) async => _bookCounts((await _counts(request)).hits);

  @override
  Future<List<FacetCount>> getFacetCountsExact(
    SearchEngineRequest request, {
    required String facetPrefix,
  }) async => (await _facets(request, facetPrefix)).counts;
  @override
  Future<List<FacetCount>> getFacetCountsAdvanced(
    SearchEngineRequest request, {
    required String facetPrefix,
  }) async => (await _facets(request, facetPrefix)).counts;
  @override
  Future<List<FacetCount>> getFacetCountsFuzzy(
    SearchEngineRequest request, {
    required String facetPrefix,
  }) async => (await _facets(request, facetPrefix)).counts;

  // ---- user regex `/.../` (the engine's word / words / line kinds) ----

  @override
  Stream<UserRegexStreamUpdate> searchUserRegexStream(
    SearchEngineRequest request, {
    required int chunkSize,
  }) async* {
    final kind = se.parseUserRegex(request.query.trim()).kind;
    // the lines are checked one by one: what was found so far is progress
    final scans = kind == se.UserRegexKind.crossSpace;
    var found = 0;
    await for (final (u, hits) in _hits(
      // Otzaria does not group a regex search
      request.copyWith(grouping: null),
      chunkSize: chunkSize,
    )) {
      final done = u.totalCount != null && u is! SearchCountProgress;
      found = u.totalCount ?? found + u.results.length;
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
        progressDone: done && scans ? 1 : 0,
        progressTotal: scans ? 1 : 0,
        truncated: u.truncated,
        done: done,
        cancelled: false,
      );
    }
  }

  @override
  Future<CountResult> countUserRegex(SearchEngineRequest request) async {
    final (:hits, :truncated) = await _counts(request);
    return CountResult(count: hits.total, truncated: truncated);
  }

  @override
  Future<BookCountResult> countByBookUserRegex(
    SearchEngineRequest request,
  ) async {
    final (:hits, :truncated) = await _counts(request);
    return BookCountResult(counts: _bookCounts(hits), truncated: truncated);
  }

  @override
  Future<FacetCountsResult> getFacetCountsUserRegex(
    SearchEngineRequest request, {
    required String facetPrefix,
  }) => _facets(request, facetPrefix);
}
