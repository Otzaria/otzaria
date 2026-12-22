// Semantic and combined search on the otzaria_search engine, for a vector
// set in the engine's own (keyed) format. Which backend serves a vectors
// folder is decided in one place, [isKeyedVectorsDir]: a keyed folder goes
// to [KeyedSemanticBackend], any other (Otzaria's OXV sets) stays on the
// app's existing backend ([createSemanticEngineBackend]).
import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/search/models/search_configuration.dart'
    show SearchMode;
import 'package:otzaria/search/models/search_engine_types.dart'
    show ResultsOrder;
import 'package:otzaria/search/search_engine_gateway.dart'
    show SearchEngineRequest;
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria/semantic_search/engine/semantic_engine_backend.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_types.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/models/semantic_plugin_types.dart';
import 'package:otzaria/semantic_search/models/semantic_search_request.dart';
import 'package:otzaria_search/async_search.dart' show SearchWorker;
import 'package:otzaria_search/async_semantic.dart';
import 'package:otzaria_search/otzaria_search.dart'
    show SearchCancelToken, SearchCancelledException, SearchOptions;
import 'package:otzaria_search/semantic_search.dart';
import 'package:otzaria_search/seforim_db.dart' show SeforimSqlDb;

/// The one decision between the two semantic backends: true when [dir] holds
/// a vector set in the engine's format (`keyed`). Anything else, a missing
/// folder or an engine that cannot be loaded, is false: the app's existing
/// backend keeps it.
Future<bool> isKeyedVectorsDir(String dir) async {
  if (dir.isEmpty || !await Directory(dir).exists()) return false;
  try {
    return await Isolate.run(
      () => SemanticEngine.vectorsFormat(dir) == 'keyed',
    );
  } catch (_) {
    return false;
  }
}

/// What the keyed backend needs from the app: the library index's worker,
/// the full-text side of a combined search, and where a line opens.
abstract interface class KeyedSemanticHost {
  /// The worker of the library index (full-text and semantic calls share it).
  Future<SearchWorker> worker();

  /// Bumped when the library index is reopened (open result lists restart).
  int get generation;

  /// The full-text side of [request] (null: semantic only).
  Future<SearchOptions?> fullText(SemanticSearchRequest request);

  /// The engine books of the app's facets (null: every book).
  Future<List<int>?> booksFor(List<String> facets);

  /// The texts of these lines (absent: unknown).
  Future<Map<int, String>> texts(List<int> lineIds);

  /// The line ids at these (book id, line index) places (absent: unknown).
  Future<Map<(int, int), int>> lineIdsAt(List<(int, int)> places);

  /// The reference (heRef) of these lines.
  Future<Map<int, String>> references(List<int> lineIds);

  /// A book's title and the key the app's results carry for it.
  Future<({String title, String filePath})> book(int bookId);

  /// The engine book id of a result key (null: not a library book).
  Future<int?> bookIdOf(String filePath);
}

/// [KeyedSemanticHost] over the app's open library ([SeforimBackend]).
class AppKeyedSemanticHost implements KeyedSemanticHost {
  const AppKeyedSemanticHost();

  SeforimBackend get _b => SeforimBackend.instance;

  @override
  Future<SearchWorker> worker() async => (await _b.library()).$1.worker;

  @override
  int get generation => _b.generation;

  @override
  Future<SearchOptions?> fullText(SemanticSearchRequest r) async {
    if (r.retrievalMode == SemanticRetrievalMode.semanticOnly) return null;
    final ops = await _b.operations();
    final o = ops.options(
      SearchEngineRequest(
        query: r.query,
        facets: r.facets,
        searchMode: r.lexicalMode == SemanticLexicalMode.fuzzy
            ? SearchMode.fuzzy
            : SearchMode.exact,
        distance: r.effectiveFuzzyMaxDistance,
        matchNikud: r.matchNikud,
        matchTaamim: r.matchTaamim,
        order: r.order,
      ),
    );
    return o;
  }

  @override
  Future<List<int>?> booksFor(List<String> facets) async {
    final (_, catalog) = await _b.library();
    return catalog.booksFor(facets, hidden: const HiddenLibraryStore().load());
  }

  @override
  Future<Map<int, String>> texts(List<int> lineIds) async {
    if (lineIds.isEmpty) return const {};
    final (lib, _) = await _b.library();
    // a line with its footnotes when the index holds them as its parts
    return lib.withNotes(Map.of(await lib.source.lineTexts(lineIds)));
  }

  @override
  Future<Map<(int, int), int>> lineIdsAt(List<(int, int)> places) async {
    if (places.isEmpty) return const {};
    final (lib, _) = await _b.library();
    final db = lib.source;
    if (db is! SeforimSqlDb) return const {};
    final out = <(int, int), int>{};
    for (final (book, index) in {...places}) {
      final rows = db.connection.select(
        'SELECT id FROM line WHERE bookId = ? AND lineIndex = ? LIMIT 1',
        [book, index],
      );
      if (rows.isNotEmpty) out[(book, index)] = (rows.first[0] as num).toInt();
    }
    return out;
  }

  @override
  Future<Map<int, String>> references(List<int> lineIds) async {
    if (lineIds.isEmpty) return const {};
    final (lib, _) = await _b.library();
    return lib.source.heRefs(lineIds);
  }

  @override
  Future<({String title, String filePath})> book(int bookId) async {
    final (_, catalog) = await _b.library();
    final b = catalog.of(bookId);
    return (title: b?.book.title ?? '', filePath: b?.key ?? 'id:$bookId');
  }

  @override
  Future<int?> bookIdOf(String filePath) async {
    if (filePath.startsWith('id:')) return int.tryParse(filePath.substring(3));
    final (_, catalog) = await _b.library();
    for (final e in catalog.byId.entries) {
      if (e.value.key == filePath) return e.key;
    }
    return null;
  }
}

class _Session {
  _Session(this.session, this.generation, this.key);
  final AsyncHybridSession session;
  final int generation;
  final String key;
  List<SemanticVote> votes = const [];
}

/// [SemanticEngineBackend] on the engine's [AsyncSemanticEngine] and
/// [AsyncHybridSession] (Otzaria 7.6.2's ranking: `otzariaRanking`).
class KeyedSemanticBackend implements SemanticEngineBackend {
  KeyedSemanticBackend([this.host = const AppKeyedSemanticHost()]);

  final KeyedSemanticHost host;

  AsyncSemanticEngine? _engine;
  String? _openDir;
  final Map<String, _Session> _sessions = {};

  static const _snippetChars = 400;

  @override
  bool get supportsLongLineWindows => true;

  static SemanticFailure _failure(Object e) => switch (e) {
    SemanticFailure f => f,
    SearchCancelledException() => const SemanticFailure(
      SemanticFailureKind.cancelled,
    ),
    _ => SemanticFailure(SemanticFailureKind.internal, '$e'),
  };

  static Future<T> _guard<T>(Future<T> Function() body) async {
    try {
      return await body();
    } catch (e) {
      throw _failure(e);
    }
  }

  /// A semantic cancel token tied to [cancel] (freed when [body] ends).
  static Future<T> _withSemanticToken<T>(
    SemanticCancelHandle cancel,
    Future<T> Function(SemanticCancelToken token) body,
  ) async {
    final token = SemanticCancelToken();
    final remove = cancel.onCancel(token.cancel);
    try {
      final r = await body(token);
      if (cancel.isCancelled) {
        throw const SemanticFailure(SemanticFailureKind.cancelled);
      }
      return r;
    } catch (e) {
      if (cancel.isCancelled) {
        throw const SemanticFailure(SemanticFailureKind.cancelled);
      }
      throw _failure(e);
    } finally {
      remove();
      token.dispose();
    }
  }

  Future<AsyncSemanticEngine> _open() async {
    final e = _engine;
    if (e == null) throw const SemanticFailure(SemanticFailureKind.notReady);
    return e;
  }

  @override
  Future<SemanticBackendStatus> status() async {
    final e = _engine;
    if (e == null) {
      return const SemanticBackendStatus(
        state: SemanticBackendState.notConfigured,
        rawState: 'notConfigured',
      );
    }
    try {
      final info = await e.info;
      return SemanticBackendStatus(
        state: SemanticBackendState.ready,
        rawState: 'ready',
        vectorsLibraryVersion: info.libraryVersion,
        vectorSegments: info.segments,
        needsCompaction: info.needsCompaction,
      );
    } catch (error) {
      return SemanticBackendStatus(
        state: SemanticBackendState.notConfigured,
        rawState: 'error',
        errorKind: SemanticFailureKind.internal,
        lastError: '$error',
      );
    }
  }

  @override
  Future<SemanticVectorsSummary> vectorsInfo(String vectorsDir) =>
      _guard(() async {
        final info = await AsyncSemanticEngine.vectorsInfo(
          await host.worker(),
          vectorsDir,
        );
        if (info == null) return SemanticVectorsSummary.absent;
        return SemanticVectorsSummary(
          present: true,
          modelFamilyId: info.modelFamily,
          libraryVersion: info.libraryVersion,
          libraryReleaseTag: info.libraryReleaseTag,
          generation: info.generation,
          bytesOnDisk: info.bytesOnDisk,
          needsCompaction: info.needsCompaction,
        );
      });

  /// A keyed set is installed and updated by the engine's own update
  /// ([SemanticUpdate]), never from a downloaded OXV segment.
  @override
  Future<SemanticInstallSummary> installVectors(
    SemanticInstallRequest request, {
    required SemanticCancelHandle cancel,
  }) => Future.error(
    const SemanticFailure(
      SemanticFailureKind.artifactIncompatible,
      'a keyed vector set is updated by the engine, not from an OXV segment',
    ),
  );

  @override
  Future<void> verifyVectors(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) => _withSemanticToken(cancel, (t) async {
    if (_openDir != vectorsDir) {
      throw const SemanticFailure(SemanticFailureKind.notReady);
    }
    await (await _open()).verify(cancel: t);
  });

  @override
  Future<SemanticCoverageSummary> coverage(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) => _withSemanticToken(cancel, (t) async {
    final c = await AsyncSemanticEngine.coverage(
      await host.worker(),
      vectorsDir,
      cancel: t,
    );
    return SemanticCoverageSummary(
      liveKeyedLines: c.liveKeyedLines,
      coveredLines: c.coveredLines,
      booksLive: c.booksLive,
      booksCovered: c.booksCovered,
      vectorsLibraryVersion: c.vectorsLibraryVersion,
      ratio: c.ratio,
    );
  });

  @override
  Future<String?> coveredBooksStamp(String vectorsDir) async {
    try {
      return await Isolate.run(
        () => SemanticEngine.coveredBooksStamp(vectorsDir),
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<SemanticCoveredBooksSummary> coveredBooks(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) => _withSemanticToken(cancel, (t) async {
    final c = await AsyncSemanticEngine.coveredBooks(
      await host.worker(),
      vectorsDir,
      cancel: t,
    );
    return SemanticCoveredBooksSummary(
      filePaths: [for (final id in c.bookIds) (await host.book(id)).filePath],
      setKey: c.setKey,
      recoveredFromPrevious: c.recoveredFromPrevious,
    );
  });

  @override
  Future<SemanticBackendStatus> open(SemanticOpenRequest request) =>
      _guard(() async {
        await disable();
        _engine = await AsyncSemanticEngine.open(
          await host.worker(),
          request.vectorsDir,
          onnxRuntime: request.onnxRuntimePath,
        );
        _openDir = request.vectorsDir;
        return status();
      });

  @override
  Future<void> compactVectors(
    String vectorsDir, {
    int? liveLibraryVersion,
    required SemanticCancelHandle cancel,
  }) => _withSemanticToken(cancel, (t) async {
    if (_openDir != vectorsDir) return;
    await (await _open()).compact(cancel: t);
    await _closeSessions();
  });

  @override
  Future<bool> retirePreviousGeneration(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) => _withSemanticToken(cancel, (t) async {
    if (_openDir != vectorsDir) return false;
    final r = await (await _open()).retirePrevious(cancel: t);
    return r['retired'] == true;
  });

  @override
  Future<void> disable() async {
    await _closeSessions();
    final e = _engine;
    _engine = null;
    _openDir = null;
    if (e != null) {
      try {
        await e.close();
      } catch (_) {}
    }
  }

  Future<void> _closeSessions() async {
    final all = [..._sessions.values];
    _sessions.clear();
    for (final s in all) {
      try {
        await s.session.close();
      } catch (_) {}
    }
  }

  @override
  Future<void> endResultSession(String id) async {
    final s = _sessions.remove(id);
    if (s != null) {
      try {
        await s.session.close();
      } catch (_) {}
    }
  }

  // -- search --

  static HybridMode _mode(SemanticRetrievalMode m) => switch (m) {
    SemanticRetrievalMode.hybrid => HybridMode.hybrid,
    SemanticRetrievalMode.semanticOnly => HybridMode.semantic,
    SemanticRetrievalMode.lexicalOnly => HybridMode.lexical,
  };

  static SemanticExecutedMode _executed(HybridMode m) => switch (m) {
    HybridMode.hybrid => SemanticExecutedMode.hybrid,
    HybridMode.semantic => SemanticExecutedMode.semanticOnly,
    HybridMode.lexical => SemanticExecutedMode.lexicalOnly,
  };

  Future<List<HybridVote>> _votes(List<SemanticVote> votes) async {
    if (votes.isEmpty) return const [];
    final ids = [for (final v in votes) v.id.toInt()];
    final texts = await host.texts(ids);
    return [
      for (final v in votes)
        if (texts[v.id.toInt()] case final t?)
          HybridVote(_plain(t), relevant: v.relevant),
    ];
  }

  Future<HybridSearchRequest> _request(SemanticSearchRequest r) async =>
      HybridSearchRequest(
        fullText: await host.fullText(r),
        query: r.query,
        k: r.limit <= 0 ? 20 : r.limit,
        offset: r.offset,
        books: await host.booksFor(r.facets),
        mode: _mode(r.retrievalMode),
        grouping: switch (r.grouping) {
          SemanticGroupingMode.sameSection => HybridGrouping.sameSection,
          SemanticGroupingMode.identicalText => HybridGrouping.identicalText,
          null => HybridGrouping.none,
        },
        votes: await _votes(r.votes),
        order: r.order == ResultsOrder.relevance
            ? HybridOrder.relevance
            : HybridOrder.books,
        otzariaRanking: true,
      ).withHostTexts();

  Future<List<String?>> _hostTexts(List<int> ids) async {
    final t = await host.texts(ids);
    return [for (final id in ids) t[id]];
  }

  @override
  Future<SemanticSearchOutcome> search(
    SemanticSearchRequest request, {
    required SemanticCancelHandle cancel,
    SemanticRankingConfig? ranking,
  }) async {
    final started = Stopwatch()..start();
    final vectors = request.retrievalMode == SemanticRetrievalMode.lexicalOnly
        ? null
        : _engine;
    final worker = await host.worker();
    final id = request.paginationSessionId;
    var restarted = false;
    var kept = id == null ? null : _sessions[id];
    if (kept != null && kept.generation != host.generation) {
      await endResultSession(id!);
      kept = null;
      restarted = request.offset > 0;
    }
    final hybrid = await _request(request);
    final session =
        kept ??
        _Session(
          await AsyncHybridSession.open(
            worker,
            hybrid,
            vectors: vectors,
            texts: _hostTexts,
          ),
          host.generation,
          id ?? '',
        );
    if (id != null) _sessions[id] = session;
    final token = SearchCancelToken();
    final remove = cancel.onCancel(token.cancel);
    try {
      if (kept != null && !_sameVotes(kept.votes, request.votes)) {
        await session.session.setVotes(hybrid.votes);
      }
      session.votes = request.votes;
      final page = await session.session.page(
        request.offset,
        hybrid.k,
        cancel: token,
      );
      if (cancel.isCancelled) {
        throw const SemanticFailure(SemanticFailureKind.cancelled);
      }
      final results = await _results(page.hits);
      final fellBack =
          request.retrievalMode != SemanticRetrievalMode.lexicalOnly &&
          !page.semanticAvailable;
      final response = SemanticSearchResponse(
        results: results,
        totalCount: page.total,
        lexicalTotalCount: page.fullTextTotal,
        groupCount: page.groupCount,
        countsAreExact: page.fullTextTotalExact,
        requestedMode: request.retrievalMode,
        executedMode: _executed(page.mode),
        semanticAvailable: page.semanticAvailable,
        fallbackReason: page.fallbackReason,
        fallbackKind: fellBack ? SemanticFailureKind.notReady : null,
        latencyMs: BigInt.from(started.elapsedMilliseconds),
        candidateWindowTruncated: page.fullTextCandidates < page.fullTextTotal,
        truncated: page.truncated,
        hasMore: page.hasMore,
        sessionRestarted: restarted,
      );
      return SemanticSearchOutcome(
        response: response,
        fallbackKind: response.fallbackKind,
      );
    } catch (e) {
      if (cancel.isCancelled) {
        throw const SemanticFailure(SemanticFailureKind.cancelled);
      }
      throw _failure(e);
    } finally {
      remove();
      if (id == null) {
        try {
          await session.session.close();
        } catch (_) {}
      }
    }
  }

  static bool _sameVotes(List<SemanticVote> a, List<SemanticVote> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static final _tag = RegExp(r'<[^>]*>');

  /// A line's text as the cards show it: no markup, one line.
  static String _plain(String html) => html
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), ' ')
      .replaceAll(_tag, '')
      .replaceAll('\n', ' ')
      .replaceAll('\u001f', ' ');

  static String _escape(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');

  static String _clip(String s) =>
      s.length <= _snippetChars ? s : '${s.substring(0, _snippetChars)} ...';

  Future<List<SemanticSearchResult>> _results(List<HybridHit> hits) async {
    final missing = [
      for (final h in hits)
        if (h.lineId == null) (h.bookId, h.lineIndex),
      for (final h in hits)
        for (final m in h.merged) (m.bookId, m.lineIndex),
    ];
    final at = await host.lineIdsAt(missing);
    int? lineOf(int book, int index, int? known) => known ?? at[(book, index)];
    final ids = <int>{
      for (final h in hits) ?lineOf(h.bookId, h.lineIndex, h.lineId),
      for (final h in hits)
        for (final m in h.merged) ?at[(m.bookId, m.lineIndex)],
    }.toList();
    final texts = await host.texts(ids);
    final refs = await host.references(ids);
    final out = <SemanticSearchResult>[];
    for (final h in hits) {
      final lineId = lineOf(h.bookId, h.lineIndex, h.lineId);
      final book = await host.book(h.bookId);
      final text = lineId == null ? null : texts[lineId];
      out.add(
        SemanticSearchResult(
          title: book.title,
          reference: lineId == null ? '' : refs[lineId] ?? '',
          snippetHtml: text == null ? '' : _escape(_clip(_plain(text))),
          isHighlighted: false,
          id: BigInt.from(lineId ?? 0),
          segment: BigInt.from(h.lineIndex),
          isPdf: false,
          filePath: book.filePath,
          mergedCount: h.mergedCount,
          merged: [
            for (final m in h.merged)
              if (at[(m.bookId, m.lineIndex)] case final mid?)
                MergedSibling(
                  title: (await host.book(m.bookId)).title,
                  reference: refs[mid] ?? '',
                  id: BigInt.from(mid),
                  segment: BigInt.from(m.lineIndex),
                  isPdf: false,
                  filePath: (await host.book(m.bookId)).filePath,
                ),
          ],
          lexicalScore: h.lexicalScore,
          semanticScore: h.semanticScore,
          fusedScore: h.score,
          source: switch (h.source) {
            HybridSource.both => SemanticResultSource.both,
            HybridSource.lexical => SemanticResultSource.lexical,
            HybridSource.semantic => SemanticResultSource.semantic,
          },
          needsHydration: false,
          textStatus: text == null ? TextStatus.stale : TextStatus.ok,
          matchedWindow: h.window ?? 0,
        ),
      );
    }
    return out;
  }

  @override
  Future<List<SemanticPassageHighlight>> passageHighlights(
    String query,
    List<SemanticHighlightTarget> targets, {
    required SemanticCancelHandle cancel,
  }) => _withSemanticToken(cancel, (t) async {
    final engine = await _open();
    final texts = await host.texts([for (final x in targets) x.id.toInt()]);
    // each target's shown passage: its matched window, else the line
    final shown = <String>[];
    for (final x in targets) {
      final line = _plain(texts[x.id.toInt()] ?? '');
      final span = x.window == 0
          ? null
          : SemanticEngine.windowSpan(line, x.window & 0x7fffffff);
      shown.add(span == null ? line : line.substring(span.$1, span.$2));
    }
    final marks = await engine.highlights(query, shown, cancel: t);
    return [
      for (var i = 0; i < targets.length; i++)
        _marked(targets[i], shown[i], i < marks.length ? marks[i] : null),
    ];
  });

  static SemanticPassageHighlight _marked(
    SemanticHighlightTarget target,
    String text,
    SemanticHighlight? h,
  ) {
    final ok =
        h != null && h.start >= 0 && h.end <= text.length && h.start < h.end;
    final html = ok
        ? '${_escape(text.substring(0, h.start))}<mark>'
              '${_escape(text.substring(h.start, h.end))}</mark>'
              '${_escape(text.substring(h.end))}'
        : _escape(text);
    return SemanticPassageHighlight(
      filePath: target.filePath,
      id: target.id,
      snippetHtml: html,
      isHighlighted: ok,
      spanScore: ok ? h.score : null,
    );
  }

  @override
  Future<SemanticNearestResponse> nearest(
    SemanticNearestInput input, {
    required SemanticCancelHandle cancel,
  }) => _withSemanticToken(cancel, (t) async {
    final engine = await _open();
    List<int>? books = await host.booksFor(input.facets);
    if (input.bookPaths != null) {
      final only = <int>{
        for (final p in input.bookPaths!) ?await host.bookIdOf(p),
      };
      books = books == null
          ? only.toList()
          : [
              for (final b in books)
                if (only.contains(b)) b,
            ];
    }
    final exclude = <Map<String, Object?>>[];
    for (final s in input.exclude) {
      final b = await host.bookIdOf(s.filePath);
      if (b == null) continue;
      exclude.add({
        'book_id': b,
        'from_line': s.fromSegment.toInt(),
        'to_line': s.toSegment.toInt(),
      });
    }
    final r = await engine.nearest({
      'points': [
        for (final p in input.points)
          {
            'text': ?p.text,
            'as_passage': p.asPassage,
            if (p.vector != null) 'vector': p.vector!.toList(),
          },
      ],
      'top_k': input.topK,
      'books': books,
      'exclude': exclude,
      'min_score': input.minScore,
      'pool': input.pool == SemanticPool.best ? 'Best' : 'PerPoint',
      'max_candidates': input.maxCandidates,
      'rescore': input.rescore,
    }, cancel: t);
    Future<List<SemanticNearestHit>> hitsOf(Object? list) async {
      final raw = [for (final h in (list as List? ?? const [])) h as Map];
      final at = await host.lineIdsAt([
        for (final h in raw)
          ((h['book_id'] as num).toInt(), (h['line_index'] as num).toInt()),
      ]);
      final refs = await host.references(at.values.toList());
      return [
        for (final h in raw)
          await () async {
            final book = (h['book_id'] as num).toInt();
            final index = (h['line_index'] as num).toInt();
            final id = at[(book, index)] ?? 0;
            final b = await host.book(book);
            return SemanticNearestHit(
              filePath: b.filePath,
              id: BigInt.from(id),
              title: b.title,
              reference: refs[id] ?? '',
              segment: BigInt.from(index),
              isPdf: false,
              matchedWindow: (h['window'] as num).toInt(),
              score: (h['score'] as num).toDouble(),
              point: (h['point'] as num).toInt(),
              pointScores: Float32List.fromList([
                for (final s in (h['point_scores'] as List? ?? const []))
                  (s as num?)?.toDouble() ?? double.nan,
              ]),
            );
          }(),
      ];
    }

    int n(String k) => (r[k] as num? ?? 0).toInt();
    return SemanticNearestResponse(
      hits: await hitsOf(r['hits']),
      perPoint: [
        for (final l in (r['per_point'] as List? ?? const []))
          SemanticNearestList(hits: await hitsOf(l)),
      ],
      generation: BigInt.from(n('generation')),
      vectorsLibraryVersion: n('vectors_library_version'),
      unresolved: n('unresolved'),
      staleDropped: 0,
      truncated: r['truncated'] == true,
      embedMs: BigInt.from(n('embed_ms')),
      scanMs: BigInt.from(n('scan_ms')),
      resolveMs: BigInt.from(n('resolve_ms')),
      rescoreMs: BigInt.from(n('rescore_ms')),
    );
  });

  @override
  Future<SemanticQueryTokens> queryTokens(List<String> texts) =>
      _guard(() async {
        final r = await (await _open()).queryTokens(texts);
        return SemanticQueryTokens(
          counts: Uint32List.fromList([
            for (final c in r['counts'] as List) (c as num).toInt(),
          ]),
          queryMaxTokens: (r['query_max_tokens'] as num).toInt(),
          overheadTokens: (r['overhead_tokens'] as num).toInt(),
        );
      });

  @override
  Future<SemanticEmbeddingBatch> embed(
    List<String> texts, {
    required bool asPassage,
    required SemanticCancelHandle cancel,
  }) => _withSemanticToken(cancel, (t) async {
    final engine = await _open();
    final vectors = await engine.embed(texts, asPassage: asPassage, cancel: t);
    final info = await engine.info;
    // the query cap, when the model reports token counts
    int maxTokens = 0;
    try {
      final tokens = await engine.queryTokens(const ['']);
      maxTokens = (tokens['query_max_tokens'] as num).toInt();
    } catch (_) {}
    return SemanticEmbeddingBatch(
      vectors: [for (final v in vectors) Float32List.fromList(v)],
      asPassage: asPassage,
      modelFamilyId: info.modelFamily,
      embeddingDim: info.embeddingDim,
      maxTokens: maxTokens,
      generation: BigInt.from(info.generation),
      vectorsLibraryVersion: info.libraryVersion,
    );
  });
}
