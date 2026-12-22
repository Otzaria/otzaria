// seforim-engine branch: semantic search on the KleiKodesh engine
// (seforim_search). The search itself is the engine's own Otzaria layer
// (package:seforim_search/otzaria_semantic.dart: openSemanticArtifact, the
// hybrid session with Otzaria's window growth, grouping and restarts, passage
// highlights), run on a helper isolate ([EngineSemanticHost]). This backend
// keeps the host's part: the facet filter, titles, references and text status
// from SQLite, the embedded window shown, and the snippet painting with the
// engine's index highlight matchers; installs, verification, coverage and
// compaction stay on the engine calls they used.
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/models/books.dart' show PdfBook;
import 'package:otzaria/search/seforim/app_seforim_db.dart'
    show openAppSeforimConnection;
import 'package:otzaria/search/seforim/seforim_backend.dart'
    show BookCatalog, SeforimBackend;
import 'package:otzaria/search/utils/facet_helper.dart' show FacetHelper;
import 'package:otzaria/semantic_search/engine/seforim_vector_install.dart';
import 'package:otzaria/semantic_search/engine/semantic_engine_backend.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_types.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/models/semantic_search_request.dart';
import 'package:otzaria/semantic_search/engine/engine_semantic_host.dart';
import 'package:seforim_search/otzaria_semantic.dart' as os;
import 'package:seforim_search/seforim_db.dart' as sdb;
import 'package:seforim_search/seforim_search.dart' as se;

/// Otzaria's `MAX_SEMANTIC_CANDIDATE_WINDOW`.
const int kMaxSemanticCandidateWindow = 10000;

/// Otzaria's `HighlightConfig::default().max_chars`: the snippet budget.
const int kSemanticSnippetBudget = 800;

/// One book's raw rows and notes (coverage, compaction's live keys, a short
/// hit's context lines).
class SemanticBookRows {
  const SemanticBookRows(this.bookId, this.lineIds, this.rows, this.notes);
  final int bookId;
  final List<int> lineIds;
  final List<Uint8List> rows;
  final List<se.VectorBookNote> notes;
}

/// Where a result line opens and what its card says.
class SemanticLinePlace {
  const SemanticLinePlace({
    required this.title,
    required this.reference,
    required this.filePath,
    required this.segment,
    this.isPdf = false,
  });
  final String title;
  final String reference;
  final String filePath;
  final int segment;
  final bool isPdf;
}

/// A line's stored text as the result card reads it: null [text] = no text
/// row ([TextStatus.stale]) or [unreadable] ([TextStatus.unavailable]).
class SemanticLineText {
  const SemanticLineText(this.text, {this.unreadable = false});
  final String? text;
  final bool unreadable;

  TextStatus get status => text != null
      ? TextStatus.ok
      : unreadable
      ? TextStatus.unavailable
      : TextStatus.stale;
}

/// Paints a result line (Otzaria's semantic snippet painter).
abstract interface class SemanticSnippetPainter {
  /// The snippet html of [lineHtml] and whether it carries a highlight;
  /// [lexical]: the lexical query matched the line.
  (String, bool) paint(String lineHtml, {required bool lexical});
}

/// What [SeforimSemanticBackend] needs from the engine and the app's
/// databases (the real one: [SeforimLibraryPort]).
abstract interface class SeforimSemanticPort {
  /// Bumped when the library reopens: sessions over an older one end.
  int get generation;

  /// Starts the engine's Otzaria backend ([EngineSemanticHost]) on the open
  /// library's index and seforim.db.
  Future<EngineSemanticHost> spawnHost();
  Future<se.VectorsDirInfo> dirInfo(String dir);

  /// Compacts the set; [liveLibraryVersion] (Otzaria's): the library version
  /// the app holds; when it is the set's, the live library is fed so records
  /// are re-anchored on their live lines and stale ones pruned.
  Future<void> compact(String dir, se.SearchCancelToken cancel, {int? liveLibraryVersion});

  /// Otzaria's `semanticCoverage`: every live book's lines against the set.
  Future<se.VectorCoverage> coverage(String dir, se.SearchCancelToken cancel);

  /// The engine book filter of the app's facets (null = every book).
  Future<List<int>?> booksFor(List<String> facets);
  Future<Map<int, SemanticLinePlace>> places(List<(int lineId, int bookId)> lines);
  Future<Map<int, SemanticLineText>> texts(List<int> lineIds);

  SemanticSnippetPainter painter(String query, {required bool exact});

  /// The passage target of each highlight target (null: its line is gone).
  Future<List<se.PassageTarget?>> passageTargets(List<SemanticHighlightTarget> targets);

  /// The embedded window text of each target (Otzaria's
  /// `embedded_window_texts`), null where the line itself is shown.
  Future<List<String?>> windowTexts(List<se.PassageTarget?> targets, int chunkingIdentity);
}

class _Entry {
  _Entry(this.hit, this.siblings, this.mergedCount);
  final se.FusedHit hit;

  /// The group's other lines shown with it: (line id, book id).
  final List<(int, int)> siblings;
  final int mergedCount;
}

/// One result list: the engine's session of that id.
class _Session {
  _Session(this.id);
  final String id;
  bool fellBack = false;
  SemanticSnippetPainter? painter;
  DateTime lastUse = DateTime.now();
}

/// Semantic search on the seforim engine: Otzaria's hybrid session over its
/// own vector set, with the host's part done here.
class SeforimSemanticBackend implements SemanticEngineBackend {
  SeforimSemanticBackend({
    SeforimSemanticPort? port,
    this.sessionIdle = const Duration(minutes: 10),
  }) : _port = port ?? SeforimLibraryPort();

  final SeforimSemanticPort _port;

  /// Otzaria's: a session idle this long starts afresh.
  final Duration sessionIdle;

  String? _vectorsDir;
  int _chunkingIdentity = 0;
  int _epoch = 0;
  final _sessions = <String, _Session>{};

  /// The engine's Otzaria backend (vectors, model, hybrid sessions) and the
  /// library generation it was opened on.
  EngineSemanticHost? _host;
  int _hostGeneration = -1;
  SemanticOpenRequest? _opened;
  Future<EngineSemanticHost>? _spawning;

  /// The host on the current library: a reopened library (or a host closed by
  /// [EngineSemanticHost.closeAll]) starts a new one, opened as before.
  Future<EngineSemanticHost> _engine() async {
    final generation = _port.generation;
    final kept = _host;
    if (kept != null && !kept.isClosed && _hostGeneration == generation) return kept;
    final spawning = _spawning;
    if (spawning != null) return spawning;
    final started = _spawning = () async {
      _host = null;
      _sessions.clear();
      await kept?.close();
      final h = await _port.spawnHost();
      _host = h;
      _hostGeneration = _port.generation;
      final opened = _opened;
      if (opened != null) {
        try {
          await h.run(EngineOpen(_engineOpen(opened)));
        } catch (_) {
          // reported by the next status / search
        }
      }
      return h;
    }();
    try {
      return await started;
    } finally {
      _spawning = null;
    }
  }

  static os.SemanticOpenRequest _engineOpen(SemanticOpenRequest r) => os.SemanticOpenRequest(
    vectorsDir: r.vectorsDir,
    modelPath: r.modelPath,
    modelIdentityJson: r.modelIdentityJson,
    onnxRuntimePath: r.onnxRuntimePath ?? defaultOnnxRuntimeLibrary(),
  );

  /// The engine backend's status as the app's.
  static SemanticBackendStatus mapEngineStatus(os.SemanticBackendStatus s) => SemanticBackendStatus(
    state: SemanticBackendState.values.byName(s.state.name),
    rawState: s.rawState,
    errorKind: s.errorKind == null ? null : SemanticFailureKind.values.byName(s.errorKind!.name),
    lastError: s.lastError,
    vectorsLibraryVersion: s.vectorsLibraryVersion,
    vectorSegments: s.vectorSegments,
    needsCompaction: s.needsCompaction,
  );

  @override
  bool get supportsLongLineWindows => true;

  @override
  Future<SemanticBackendStatus> status() async {
    if (_vectorsDir == null) return mapStatus(se.SemanticStatus.of(null, modelLoaded: false));
    return _guard(() async => mapEngineStatus(await (await _engine()).run(const EngineStatus())));
  }

  @override
  Future<SemanticVectorsSummary> vectorsInfo(String vectorsDir) =>
      _guard(() async => mapVectorsInfo(await _port.dirInfo(vectorsDir)));

  @override
  Future<SemanticInstallSummary> installVectors(
    SemanticInstallRequest request, {
    required SemanticCancelHandle cancel,
  }) => SeforimVectorInstall.install(request, cancel: cancel);

  @override
  Future<void> verifyVectors(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) => SeforimVectorInstall.verify(vectorsDir, cancel: cancel);

  /// Otzaria's `semanticCoverage`: the engine rebuilds every live book's
  /// lines from its raw rows + notes and counts the keys the set holds.
  @override
  Future<SemanticCoverageSummary> coverage(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) => SeforimVectorInstall.withToken(cancel, (token) async {
    final c = await _port.coverage(vectorsDir, token);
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
  Future<SemanticBackendStatus> open(SemanticOpenRequest request) => _guard(() async {
    await _closeSessions();
    _epoch++;
    _vectorsDir = null;
    _opened = null;
    _checkModelFiles(request);
    // the engine's openSemanticArtifact: vectors + query model in one call,
    // with Otzaria's identity check (maps nothing: hits resolve lazily)
    final host = await _engine();
    final status = await host.run(EngineOpen(_engineOpen(request)));
    if (status.state != os.SemanticBackendState.ready) {
      throw SemanticFailure(
        status.errorKind == null
            ? SemanticFailureKind.modelInvalid
            : SemanticFailureKind.values.byName(status.errorKind!.name),
        status.lastError ?? 'semantic set did not open',
      );
    }
    _opened = request;
    _chunkingIdentity = chunkingIdentityOf(request.modelIdentityJson);
    _vectorsDir = request.vectorsDir;
    return mapEngineStatus(status);
  });

  void _checkModelFiles(SemanticOpenRequest request) {
    final model = File(request.modelPath);
    if (!model.existsSync()) {
      throw SemanticFailure(SemanticFailureKind.modelMissing, request.modelPath);
    }
    final ort = request.onnxRuntimePath ?? defaultOnnxRuntimeLibrary();
    if (request.onnxRuntimePath != null && !File(ort).existsSync()) {
      throw SemanticFailure(SemanticFailureKind.onnxRuntimeMissing, ort);
    }
  }

  @override
  Future<void> compactVectors(
    String vectorsDir, {
    int? liveLibraryVersion,
    required SemanticCancelHandle cancel,
  }) => SeforimVectorInstall.withToken(cancel, (token) async {
    await _port.compact(vectorsDir, token, liveLibraryVersion: liveLibraryVersion);
    // the open set reads the new generation (the line mapping stays)
    final opened = _opened;
    if (_vectorsDir == vectorsDir && opened != null) {
      await _closeSessions();
      _epoch++;
      await (await _engine()).run(EngineOpen(_engineOpen(opened)));
    }
  });

  @override
  Future<void> disable() async {
    await _closeSessions();
    _epoch++;
    _vectorsDir = null;
    _opened = null;
    final host = _host;
    if (host != null && !host.isClosed) await _guard(() => host.run(const EngineDisable()));
  }

  // -- search: Otzaria's session (search_semantic / expand_semantic_session) --

  @override
  Future<SemanticSearchOutcome> search(
    SemanticSearchRequest request, {
    required SemanticCancelHandle cancel,
    SemanticRankingConfig? ranking,
  }) => SeforimVectorInstall.withToken(cancel, (token) async {
    final started = Stopwatch()..start();
    await _evictIdle();
    final host = await _engine();
    final books = await _port.booksFor(request.facets);
    final foundational = await _port.booksFor(const [FacetHelper.baseDimensionFacet]);
    final engineRanking = ranking == null ? null : engineRankingOf(ranking);
    final key = jsonEncode([
      request.query,
      ([...{...request.facets}]..sort()),
      request.lexicalMode.name,
      request.effectiveFuzzyMaxDistance,
      request.retrievalMode.name,
      request.grouping?.name,
      request.matchNikud,
      request.matchTaamim,
      ranking == null ? const {} : mapRanking(ranking),
      request.limit,
      _epoch,
      _port.generation,
    ]);
    // a continuation keeps its session; a first page searches again when the
    // kept session's semantic half failed (Otzaria)
    var kept = _sessions[key];
    if (kept != null && request.offset == 0 && kept.fellBack) {
      _sessions.remove(key);
      await _endSession(kept);
      kept = null;
    }
    final session = kept ?? _Session('otzaria-${_nextSession++}');
    _sessions[key] = session;
    session.lastUse = DateTime.now();
    // the engine's Otzaria session: window growth, grouping (same section /
    // identical text, one card per group, a line shown once), restarts
    final outcome = await host.run(
      EngineSearch(
        os.SemanticSearchRequest(
          query: request.query,
          limit: request.limit,
          offset: request.offset,
          retrievalMode: switch (request.retrievalMode) {
            SemanticRetrievalMode.hybrid => se.HybridRetrieval.hybrid,
            SemanticRetrievalMode.semanticOnly => se.HybridRetrieval.semanticOnly,
            SemanticRetrievalMode.lexicalOnly => se.HybridRetrieval.lexicalOnly,
          },
          lexicalMode: switch (request.lexicalMode) {
            SemanticLexicalMode.exact => se.HybridLexicalMode.exact,
            SemanticLexicalMode.fuzzy => se.HybridLexicalMode.fuzzy,
          },
          fuzzyMaxDistance: request.effectiveFuzzyMaxDistance,
          matchNikud: request.matchNikud,
          matchTaamim: request.matchTaamim,
          books: books,
          foundationalBooks: foundational,
          paginationSessionId: session.id,
          grouping: switch (request.grouping) {
            SemanticGroupingMode.sameSection => se.HybridGrouping.sameSection,
            SemanticGroupingMode.identicalText => se.HybridGrouping.identicalText,
            null => null,
          },
        ),
        engineRanking,
      ),
      cancel: cancel,
    );
    if (cancel.isCancelled) throw const SemanticFailure(SemanticFailureKind.cancelled);
    final got = outcome.response;
    session.fellBack = got.fallbackReason != null;
    final sessionRestarted = got.sessionRestarted;
    final hasMore = got.hasMore;
    final page = [
      for (final h in got.page.hits)
        _Entry(h, [
          for (final (line, book) in h.merged) (line, book),
        ], h.mergedCount),
    ];
    final places = await _port.places([
      for (final e in page) ...[
        (e.hit.lineId, e.hit.bookId),
        ...e.siblings,
      ],
    ]);
    final texts = await _port.texts([for (final e in page) e.hit.lineId]);
    // the embedded window Otzaria shows in place of the line (a short line's
    // context, a long line's matched window past its first)
    final windows = await _port.windowTexts(
      await _port.passageTargets([
        for (final e in page)
          SemanticHighlightTarget(
            filePath: 'id:${e.hit.bookId}',
            id: BigInt.from(e.hit.lineId),
            // Otzaria's matched window (255 = found through a neighbour);
            // the engine's value carries a flag bit the window calls refuse
            window: os.otzariaMatchedWindow(e.hit.matchedWindow),
          ),
      ]),
      _chunkingIdentity,
    );
    final painter = session.painter ??= _port.painter(
      request.query,
      exact: request.lexicalMode == SemanticLexicalMode.exact,
    );
    final results = <SemanticSearchResult>[];
    for (final (at, e) in page.indexed) {
      final h = e.hit;
      final place = places[h.lineId] ?? _unknownPlace(h);
      final text = texts[h.lineId] ?? const SemanticLineText(null);
      // a line whose text changed since it was embedded: Otzaria's stale status
      final status = text.status == TextStatus.ok && h.stale ? TextStatus.stale : text.status;
      final (snippet, highlighted) = switch (status) {
        TextStatus.ok || TextStatus.stale when text.text != null => paintShown(painter, text.text!, windows[at], lexical: h.lexical != null),
        _ => ('', false),
      };
      results.add(
        SemanticSearchResult(
          title: place.title,
          reference: place.reference,
          snippetHtml: snippet,
          isHighlighted: highlighted,
          id: BigInt.from(h.lineId),
          segment: BigInt.from(place.segment),
          isPdf: place.isPdf,
          filePath: place.filePath,
          mergedCount: e.mergedCount,
          merged: [
            for (final (line, _) in e.siblings)
              if (places[line] case final sp?)
                MergedSibling(
                  title: sp.title,
                  reference: sp.reference,
                  id: BigInt.from(line),
                  segment: BigInt.from(sp.segment),
                  isPdf: sp.isPdf,
                  filePath: sp.filePath,
                ),
          ],
          lexicalScore: h.lexical,
          semanticScore: h.semantic,
          fusedScore: h.fused,
          source: SemanticResultSource.values.byName(h.source),
          needsHydration: false,
          textStatus: status,
          matchedWindow: os.otzariaMatchedWindow(h.matchedWindow),
        ),
      );
    }
    final response = SemanticSearchResponse(
      results: results,
      totalCount: got.totalCount,
      lexicalTotalCount: got.lexicalTotalCount,
      groupCount: got.groupCount,
      countsAreExact: got.countsAreExact,
      requestedMode: request.retrievalMode,
      executedMode: SemanticExecutedMode.values.byName(got.executedMode.name),
      semanticAvailable: got.semanticAvailable,
      fallbackReason: got.fallbackReason,
      fallbackKind: got.fallbackKind == null ? null : SemanticFailureKind.values.byName(got.fallbackKind!.name),
      latencyMs: BigInt.from(started.elapsedMilliseconds),
      candidateWindowTruncated: got.candidateWindowTruncated,
      truncated: got.truncated,
      hasMore: hasMore,
      sessionRestarted: sessionRestarted,
    );
    return SemanticSearchOutcome(response: response, fallbackKind: response.fallbackKind);
  });

  /// Otzaria's `paint_display_shown`: the embedded [window] first; the line
  /// when the window carries no highlight though the lexical query matched.
  static (String, bool) paintShown(
    SemanticSnippetPainter painter,
    String line,
    String? window, {
    required bool lexical,
  }) {
    if (window != null) {
      final painted = painter.paint(window, lexical: lexical);
      if (painted.$2 || !lexical) return painted;
    }
    return painter.paint(line, lexical: lexical);
  }

  SemanticLinePlace _unknownPlace(se.FusedHit h) =>
      SemanticLinePlace(title: '', reference: '', filePath: 'id:${h.bookId}', segment: 0);

  Future<void> _evictIdle() async {
    final now = DateTime.now();
    final idle = [
      for (final e in _sessions.entries)
        if (now.difference(e.value.lastUse) > sessionIdle) e.key,
    ];
    for (final k in idle) {
      await _endSession(_sessions.remove(k)!);
    }
    // a bounded cache: the least recently used goes first
    while (_sessions.length >= 16) {
      final oldest = _sessions.entries.reduce((a, b) => a.value.lastUse.isBefore(b.value.lastUse) ? a : b).key;
      await _endSession(_sessions.remove(oldest)!);
    }
  }

  Future<void> _closeSessions() async {
    final all = _sessions.values.toList();
    _sessions.clear();
    for (final s in all) {
      await _endSession(s);
    }
  }

  Future<void> _endSession(_Session s) async {
    final host = _host;
    if (host == null || host.isClosed) return;
    try {
      await host.run(EngineEndSession(s.id));
    } catch (_) {}
  }

  int _nextSession = 0;

  /// The app's ranking config as the engine layer's (the same fields).
  static os.SemanticRankingConfig engineRankingOf(SemanticRankingConfig c) => os.SemanticRankingConfig(
    fusion: os.SemanticFusion.values.byName(c.fusion.name),
    rrfK: c.rrfK,
    alphaOverride: c.alphaOverride,
    alphaQuotedPhrase: c.alphaQuotedPhrase,
    alphaExactReference: c.alphaExactReference,
    alphaShort: c.alphaShort,
    alphaMixed: c.alphaMixed,
    alphaConceptual: c.alphaConceptual,
    alphaUnknown: c.alphaUnknown,
    bm25SaturationK: c.bm25SaturationK,
    semanticThreshold: c.semanticThreshold,
    agreementBonus: c.agreementBonus,
    phraseMatchBonus: c.phraseMatchBonus,
    rareTermBonus: c.rareTermBonus,
    sectionCoverageBonus: c.sectionCoverageBonus,
    duplicatePenalty: c.duplicatePenalty,
    metadataRankingEnabled: c.metadataRankingEnabled,
    candidateWindowMultiplier: c.candidateWindowMultiplier,
    foundationalBonus: c.foundationalBonus,
    foundationalCandidateShare: c.foundationalCandidateShare,
    windowPenalty: c.windowPenalty,
  );

  @override
  Future<List<SemanticPassageHighlight>> passageHighlights(
    String query,
    List<SemanticHighlightTarget> targets, {
    required SemanticCancelHandle cancel,
  }) => SeforimVectorInstall.withToken(cancel, (_) async {
    final planned = await _port.passageTargets(targets);
    final present = planned.whereType<se.PassageTarget>().toList();
    final marked = present.isEmpty
        ? const <se.PassageHighlight>[]
        : await (await _engine()).run(EngineHighlights(query, present), cancel: cancel);
    if (cancel.isCancelled) throw const SemanticFailure(SemanticFailureKind.cancelled);
    var next = 0;
    return [
      for (var i = 0; i < targets.length; i++)
        if (planned[i] == null)
          SemanticPassageHighlight(
            filePath: targets[i].filePath,
            id: targets[i].id,
            snippetHtml: '',
            isHighlighted: false,
          )
        else
          () {
            final h = marked[next++];
            return SemanticPassageHighlight(
              filePath: targets[i].filePath,
              id: targets[i].id,
              snippetHtml: h.snippetHtml,
              isHighlighted: h.isHighlighted,
              spanScore: h.spanScore,
            );
          }(),
    ];
  });

  // -- mappings --

  /// The engine's status as the app's.
  static SemanticBackendStatus mapStatus(se.SemanticStatus status) {
    final errorKind = status.errorKind;
    return SemanticBackendStatus(
      state: switch (status.state) {
        se.SemanticState.notInBuild => SemanticBackendState.notInBuild,
        se.SemanticState.notConfigured => SemanticBackendState.notConfigured,
        se.SemanticState.ready => SemanticBackendState.ready,
        _ => SemanticBackendState.other,
      },
      rawState: status.state.name,
      errorKind: errorKind == null ? null : SemanticFailureKind.fromEngineName(errorKind),
      lastError: status.lastError,
      vectorsLibraryVersion: status.vectorsLibraryVersion,
      vectorSegments: status.vectorSegments,
      needsCompaction: status.needsCompaction,
    );
  }

  static SemanticVectorsSummary mapVectorsInfo(se.VectorsDirInfo info) {
    if (!info.present) return SemanticVectorsSummary.absent;
    return SemanticVectorsSummary(
      present: true,
      identityDigest: info.identityDigest,
      modelFamilyId: info.modelFamilyId,
      libraryVersion: info.libraryVersion,
      libraryReleaseTag: info.libraryReleaseTag,
      segments: [
        for (final s in info.segments)
          SemanticSegmentSummary(
            id: s.id,
            kind: s.kind,
            fromLibraryVersion: s.fromLibraryVersion,
            toLibraryVersion: s.toLibraryVersion,
            sizeBytes: s.size,
          ),
      ],
      bytesOnDisk: info.bytesOnDisk,
      needsCompaction: info.needsCompaction,
      recoveredFromPrevious: info.recoveredFromPrevious,
    );
  }

  /// The app's ranking config as the engine's `RankingProfile` JSON.
  static Map<String, Object?> mapRanking(SemanticRankingConfig c) => {
    'fusion_strategy': switch (c.fusion) {
      SemanticFusion.weighted => {'strategy': 'weighted'},
      SemanticFusion.rrf => {'strategy': 'rrf', 'k': c.rrfK},
      SemanticFusion.adaptive => {'strategy': 'adaptive'},
    },
    'alpha_override': c.alphaOverride,
    'alpha_by_query_type': {
      'quoted_phrase': c.alphaQuotedPhrase,
      'exact_reference': c.alphaExactReference,
      'short': c.alphaShort,
      'mixed': c.alphaMixed,
      'conceptual': c.alphaConceptual,
      'unknown': c.alphaUnknown,
    },
    'bm25_saturation_k': c.bm25SaturationK,
    'semantic_threshold': c.semanticThreshold,
    'agreement_bonus': c.agreementBonus,
    'phrase_match_bonus': c.phraseMatchBonus,
    'rare_term_bonus': c.rareTermBonus,
    'section_coverage_bonus': c.sectionCoverageBonus,
    'duplicate_penalty': c.duplicatePenalty,
    'metadata_ranking_enabled': c.metadataRankingEnabled,
    'candidate_window_multiplier': c.candidateWindowMultiplier,
    'foundational_bonus': c.foundationalBonus,
    'foundational_candidate_share': c.foundationalCandidateShare,
    'window_penalty': c.windowPenalty,
  };

  static SemanticFailureKind? fallbackKindOf(String? engineKind) => switch (engineKind) {
    null => null,
    'not_configured' => SemanticFailureKind.notConfigured,
    'query_failed' => SemanticFailureKind.queryFailed,
    _ => SemanticFailureKind.internal,
  };

  /// The model identity's `chunking_identity`; 0 (= the set's) when absent.
  static int chunkingIdentityOf(String modelIdentityJson) {
    try {
      final j = jsonDecode(modelIdentityJson);
      final v = j is Map ? j['chunking_identity'] : null;
      return v is int ? v : v is String ? int.tryParse(v) ?? 0 : 0;
    } on FormatException {
      return 0;
    }
  }

  static String defaultOnnxRuntimeLibrary() => Platform.isWindows
      ? 'onnxruntime.dll'
      : Platform.isMacOS
      ? 'libonnxruntime.dylib'
      : 'libonnxruntime.so';

  static Future<T> _guard<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on se.SearchCancelledException {
      throw const SemanticFailure(SemanticFailureKind.cancelled);
    } on se.SeforimEngineException catch (e) {
      throw SemanticFailure(SeforimVectorInstall.failureKindOf(e), e.message);
    }
  }
}


/// Paints with the engine's index highlight matcher (Otzaria's smart
/// highlight of the query), cropped to [kSemanticSnippetBudget] around the
/// first match; an unmatched or purely semantic line is a bounded escaped
/// snippet (Otzaria's `bounded_display_snippet`).
class IndexMatcherPainter implements SemanticSnippetPainter {
  IndexMatcherPainter(this._matcher);
  final se.HighlightMatcher? _matcher;

  static const _prefix = '<font color=red>';
  static const _postfix = '</font>';

  @override
  (String, bool) paint(String lineHtml, {required bool lexical}) {
    final plain = plainText(lineHtml);
    final m = _matcher;
    if (m != null && lexical && plain.isNotEmpty) {
      var ranges = [
        for (final x in m.findMatches(plain))
          for (final r in x.wordRanges) (x.start + r.start, x.start + r.end),
      ];
      if (ranges.isEmpty) {
        ranges = [
          for (final x in m.findWordMatches(plain))
            for (final r in x.wordRanges) (x.start + r.start, x.start + r.end),
        ];
      }
      ranges.sort((a, b) => a.$1.compareTo(b.$1));
      if (ranges.isNotEmpty) return (_painted(plain, ranges), true);
    }
    return (bounded(plain), false);
  }

  static String _painted(String text, List<(int, int)> ranges) {
    // a budget window around the first match, at word edges
    var start = 0, end = text.length;
    if (text.length > kSemanticSnippetBudget) {
      final first = ranges.first.$1;
      start = (first - kSemanticSnippetBudget ~/ 4).clamp(0, text.length);
      end = (start + kSemanticSnippetBudget).clamp(0, text.length);
      if (start > 0) {
        final sp = text.indexOf(' ', start);
        if (sp >= 0 && sp < first) start = sp + 1;
      }
      if (end < text.length) {
        final sp = text.lastIndexOf(' ', end);
        if (sp > start) end = sp;
      }
    }
    final out = StringBuffer();
    if (start > 0) out.write('…');
    var at = start;
    for (final (a, b) in ranges) {
      if (b <= at || a >= end) continue;
      final s = a < at ? at : a;
      final e = b > end ? end : b;
      out
        ..write(escape(text.substring(at, s)))
        ..write(_prefix)
        ..write(escape(text.substring(s, e)))
        ..write(_postfix);
      at = e;
    }
    out.write(escape(text.substring(at, end)));
    if (end < text.length) out.write('…');
    return out.toString();
  }

  /// Otzaria's `bounded_plain_snippet`: escaped, cut to the budget, with an
  /// ellipsis where cut.
  static String bounded(String text) => text.length <= kSemanticSnippetBudget
      ? escape(text)
      : '${escape(text.substring(0, kSemanticSnippetBudget))}…';

  /// The line's displayed text: tags as spaces, entities decoded,
  /// whitespace collapsed.
  static String plainText(String html) {
    final noTags = html.replaceAll(RegExp(r'<[^>]*>'), ' ');
    final decoded = noTags
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&amp;', '&');
    return decoded.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).join(' ');
  }

  static String escape(String s) =>
      s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');
}

/// [SeforimSemanticPort] over the app's open seforim library
/// ([SeforimBackend]) and its seforim.db.
// -- the real port: the app's open seforim library and its SQLite --

class SeforimLibraryPort implements SeforimSemanticPort {
  Future<(sdb.SeforimLibrary, BookCatalog)> get _lib => SeforimBackend.instance.library();

  // the user id range (footnote ids, from 1 << 52, are library lines)
  static const _userBase = 1 << 51;
  static bool _isUser(int id) => id >= _userBase && id < 2 * _userBase;

  /// Whether [id] is a user-document line (a footnote is a library line).
  static bool isUserLineId(int id) => _isUser(id);

  @override
  int get generation => SeforimBackend.instance.generation;

  @override
  Future<EngineSemanticHost> spawnHost() async {
    await _lib; // the library index is built and open
    return EngineSemanticHost.spawn(
      indexDir: await SeforimBackend.indexDir(),
      userIndexDir: await SeforimBackend.userIndexDir(),
      dbPath: DatabaseConstants.getDatabasePath(),
    );
  }

  @override
  Future<se.VectorsDirInfo> dirInfo(String dir) async => se.readVectorsDirInfo(dir);

  /// The books' raw rows (`lineIndex, id` order) and their `line_note` rows
  /// with a body (`lineIndex, noteIndex` order), from seforim.db at [dbPath].
  static List<SemanticBookRows> readBookRows(String dbPath, List<int> bookIds) {
    final db = sdb.SeforimSqlDb(dbPath, openAppSeforimConnection);
    final notesConnection = db.hasNotes ? openAppSeforimConnection(dbPath) : null;
    try {
      final cols = notesConnection == null
          ? const <String>{}
          : {for (final r in notesConnection.select('PRAGMA table_info(line_note)')) r[1] as String};
      return [
        for (final bookId in bookIds)
          () {
            final ids = <int>[];
            final rows = <Uint8List>[];
            for (final (id, raw) in db.bookRawRows(bookId)) {
              ids.add(id);
              rows.add(raw);
            }
            final notes = <se.VectorBookNote>[];
            if (notesConnection != null && ids.isNotEmpty) {
              final rs = notesConnection.select(
                'SELECT l.lineIndex, ${cols.contains('charPos') ? 'n.charPos' : 'NULL'}, '
                '${cols.contains('hasMarker') ? 'n.hasMarker' : '0'}, typeof(n.body), CAST(n.body AS BLOB), n.lineId '
                'FROM line_note n JOIN line l ON l.id = n.lineId '
                'WHERE l.bookId = ? AND n.body IS NOT NULL ORDER BY l.lineIndex, l.id, n.noteIndex',
                [bookId],
              );
              for (final r in rs) {
                final body = db.rawContent(r[3] as String, r[4] as Uint8List?, r[5] as int);
                notes.add(
                  se.VectorBookNote(
                    r[0] as int,
                    keepBom(body),
                    charPos: (r[1] as int?) ?? -1,
                    hasMarker: ((r[2] as int?) ?? 0) != 0,
                  ),
                );
              }
            }
            return SemanticBookRows(bookId, ids, rows, notes);
          }(),
      ];
    } finally {
      notesConnection?.close();
      db.close();
    }
  }

  /// UTF-8 [bytes] as a String with a leading BOM kept (utf8.decode drops it).
  static String keepBom(Uint8List bytes) {
    final bom = bytes.length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF;
    return bom
        ? '﻿${utf8.decode(bytes.sublist(3), allowMalformed: true)}'
        : utf8.decode(bytes, allowMalformed: true);
  }

  @override
  Future<void> compact(String dir, se.SearchCancelToken cancel, {int? liveLibraryVersion}) async {
    final worker = (await _lib).$1.worker;
    // Otzaria re-anchors only when the app's library is the set's version
    final setVersion = se.readVectorsDirInfo(dir).libraryVersion;
    if (liveLibraryVersion == null || liveLibraryVersion != setVersion) {
      await worker.compactVectorSet(dir, cancel: cancel);
      return;
    }
    final live = se.VectorLiveKeys.open(dir, liveLibraryVersion);
    try {
      final address = live.handle.address;
      await _feedLibrary(cancel, (dbPath, batch) {
        final keys = se.VectorLiveKeys.borrow(address);
        for (final r in readBookRows(dbPath, batch)) {
          keys.addBookRows('id:${r.bookId}', r.rows, r.notes);
        }
      });
      await worker.compactVectorSet(dir, cancel: cancel, live: live);
    } finally {
      live.dispose();
    }
  }

  @override
  Future<se.VectorCoverage> coverage(String dir, se.SearchCancelToken cancel) async {
    final counter = se.VectorCoverageCounter.open(dir, cancel: cancel);
    try {
      final address = counter.address;
      await _feedLibrary(cancel, (dbPath, batch) {
        final c = se.VectorCoverageCounter.borrow(address);
        for (final r in readBookRows(dbPath, batch)) {
          if (r.rows.isNotEmpty) c.addBookRows(r.rows, r.notes);
        }
      });
      return counter.result();
    } finally {
      counter.dispose();
    }
  }

  /// Every library book (catalog order), [feed] run off this isolate on a
  /// batch of 32 at a time; [cancel] checked between batches.
  static Future<void> _feedLibrary(
    se.SearchCancelToken cancel,
    void Function(String dbPath, List<int> batch) feed,
  ) async {
    final dbPath = DatabaseConstants.getDatabasePath();
    final ids = await Isolate.run(() {
      final db = sdb.SeforimSqlDb(dbPath, openAppSeforimConnection);
      try {
        return db.catalogBookOrder().toList();
      } finally {
        db.close();
      }
    });
    for (var i = 0; i < ids.length; i += 32) {
      if (cancel.isCancelled) throw se.SearchCancelledException('cancelled');
      final batch = ids.sublist(i, i + 32 > ids.length ? ids.length : i + 32);
      await Isolate.run(() => feed(dbPath, batch));
    }
  }

  @override
  Future<List<int>?> booksFor(List<String> facets) async => (await _lib).$2.booksFor(facets, hidden: const HiddenLibraryStore().load());

  @override
  Future<Map<int, SemanticLinePlace>> places(List<(int, int)> lines) async {
    final (lib, catalog) = await _lib;
    final user = [for (final (id, _) in lines) if (_isUser(id)) id];
    final library = [for (final (id, _) in lines) if (!_isUser(id)) id];
    final sources = user.isEmpty ? const <se.UserLineSource?>[] : await lib.lineSources(user);
    final userSource = {for (var i = 0; i < user.length; i++) user[i]: sources[i]};
    // a footnote opens at its source line
    final noteSources = {
      for (final id in library)
        if (sdb.isVirtualId(id)) id: sdb.noteSourceOf(id)!.sourceLineId,
    };
    final where = library.isEmpty
        ? const <int, sdb.LineLocation>{}
        : await lib.source.lineLocations({...library, ...noteSources.values});
    final refs = library.isEmpty ? const <int, String>{} : await lib.source.heRefs(library);
    final titles = await lib.bookTitles();
    return {
      for (final (id, bookId) in lines)
        id: () {
          final book = catalog.of(bookId);
          final title = book?.book.title ?? titles[bookId] ?? '';
          if (userSource[id] case final u?) {
            final pdf = book?.book is PdfBook;
            return SemanticLinePlace(
              title: title,
              reference: '',
              filePath: book?.key ?? u.key,
              segment: pdf ? u.locator : u.line,
              isPdf: pdf,
            );
          }
          return SemanticLinePlace(
            title: title,
            reference: refs[id] ?? '',
            filePath: book?.key ?? 'id:$bookId',
            segment: where[noteSources[id] ?? id]?.lineIndex ?? 0,
          );
        }(),
    };
  }

  @override
  Future<Map<int, SemanticLineText>> texts(List<int> lineIds) async {
    final lib = (await _lib).$1;
    final user = [for (final id in lineIds) if (_isUser(id)) id];
    final out = <int, SemanticLineText>{};
    final source = lib.source;
    for (final id in lineIds) {
      if (_isUser(id)) continue;
      if (source is sdb.SeforimSqlDb) {
        final r = source.readLine(id);
        out[id] = switch (r.status) {
          sdb.LineStatus.found => SemanticLineText(r.text),
          sdb.LineStatus.missing => const SemanticLineText(null),
          sdb.LineStatus.unreadable => const SemanticLineText(null, unreadable: true),
        };
      }
    }
    if (source is! sdb.SeforimSqlDb) {
      final t = await source.lineTexts([for (final id in lineIds) if (!_isUser(id)) id]);
      for (final id in lineIds) {
        if (!_isUser(id)) out[id] = SemanticLineText(t[id]);
      }
    }
    if (user.isNotEmpty) {
      final t = await lib.userLineTexts(user);
      for (var i = 0; i < user.length; i++) {
        out[user[i]] = SemanticLineText(t[i]);
      }
    }
    return out;
  }

  @override
  SemanticSnippetPainter painter(String query, {required bool exact}) {
    se.HighlightMatcher? matcher;
    try {
      matcher = se.generateIndexSmartHighlightPattern(query: query, exact: exact)?.matcher;
    } on se.SeforimEngineException {
      matcher = null;
    }
    return IndexMatcherPainter(matcher);
  }

  @override
  Future<List<se.PassageTarget?>> passageTargets(List<SemanticHighlightTarget> targets) async {
    final lib = (await _lib).$1;
    final ids = [for (final t in targets) t.id.toInt()];
    final texts = await this.texts(ids);
    final library = [for (final id in ids) if (!_isUser(id) && !sdb.isVirtualId(id)) id];
    final where = library.isEmpty ? const <int, sdb.LineLocation>{} : await lib.source.lineLocations(library);
    return [
      for (var i = 0; i < targets.length; i++)
        if (texts[ids[i]]?.text case final text?)
          await _withContext(ids[i], text, targets[i].window, where[ids[i]])
        else
          null,
    ];
  }

  /// A short line's context, as Otzaria's `context_window` reads it: its
  /// book's lines as the vector recipe builds them (raw rows + notes, rows
  /// split at newlines, heading-count sections: the engine's `book_lines`),
  /// up to 2 on each side. Only a line short enough to be embedded with its
  /// context needs it (a cheap superset of the recipe's 20 characters); a
  /// row that splits into several lines stands for its first.
  Future<se.PassageTarget> _withContext(
    int id,
    String text,
    int window,
    sdb.LineLocation? at,
  ) async {
    if (at == null || IndexMatcherPainter.plainText(text).trim().length >= 200) {
      return se.PassageTarget(text, window: window);
    }
    final book = await _bookLines(at.bookId);
    final row = book.lineIds.indexOf(id);
    final index = row < 0 ? -1 : book.lines.indexWhere((l) => l.row == row);
    if (index < 0) return se.PassageTarget(text, window: window);
    final from = index - 2 < 0 ? 0 : index - 2;
    final to = index + 3 > book.lines.length ? book.lines.length : index + 3;
    final around = book.lines.sublist(from, to);
    return se.PassageTarget(
      text,
      window: window,
      contextLines: [for (final l in around) l.text],
      contextSections: [for (final l in around) l.section],
      contextIndex: index - from,
    );
  }

  final _bookLinesCache = <int, ({List<int> lineIds, List<se.VectorBookLine> lines})>{};

  /// A book's lines as the recipe builds them (a few books kept).
  Future<({List<int> lineIds, List<se.VectorBookLine> lines})> _bookLines(int bookId) async {
    final kept = _bookLinesCache.remove(bookId);
    if (kept != null) return _bookLinesCache[bookId] = kept;
    final dbPath = DatabaseConstants.getDatabasePath();
    final built = await Isolate.run(() {
      final r = readBookRows(dbPath, [bookId]).single;
      return (lineIds: r.lineIds, lines: se.vectorBookLines(r.rows, r.notes));
    });
    if (_bookLinesCache.length >= 16) _bookLinesCache.remove(_bookLinesCache.keys.first);
    return _bookLinesCache[bookId] = built;
  }

  @override
  Future<List<String?>> windowTexts(List<se.PassageTarget?> targets, int chunkingIdentity) async {
    final present = targets.whereType<se.PassageTarget>().toList();
    if (present.isEmpty) return List.filled(targets.length, null);
    final texts = se.passageWindowTexts(present, chunkingIdentity: chunkingIdentity == 0 ? null : chunkingIdentity);
    var next = 0;
    return [for (final t in targets) t == null ? null : texts[next++]];
  }
}
