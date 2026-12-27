import 'package:otzaria/semantic_search/models/semantic_plugin_types.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart'
    show SeforimBackend;
import 'package:otzaria/semantic_search/models/semantic_search_request.dart';
import 'package:otzaria/search/search_engine_gateway.dart'
    show identicalTextLexicalGrouping;
import 'package:otzaria/search/search_query_builder.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search_feedback/search_feedback_api.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_mode_gate.dart';
import 'package:otzaria/semantic_search/models/semantic_result_item.dart';
import 'package:otzaria/semantic_search/repository/semantic_search_repository.dart';
import 'package:otzaria/semantic_search/services/semantic_fallback_log.dart';
import 'package:otzaria/semantic_search/services/semantic_slow_search_log.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/semantic_search/models/semantic_engine_types.dart'
    show
        MergedSibling,
        SemanticGroupingMode,
        TextStatus,
        SemanticHighlightTarget,
        SemanticPassageHighlight,
        SemanticRetrievalMode;

/// מקור עמודי התוצאות של מסך החיפוש הסמנטי.
abstract interface class SemanticResultsSource {
  /// תצוגה מקדימה בפיתוח (חיפוש מילולי בתחפושת), לא המנוע.
  bool get isDebugPreview;

  /// הדירוג שנשלח למנוע; `null` = ברירות המחדל שלו.
  SemanticRankingConfig? get ranking;

  /// `null` כשחיפוש חדש יותר החליף את זה. זורק `SemanticFailure` בכשל.
  /// [votes] הם הסימונים הפעילים שמשפיעים על העמודים שטרם הוצגו.
  /// [onSearching] נקרא כשההכנה הסתיימה והחיפוש עצמו מתחיל.
  Future<SemanticResultsPage?> fetch(
    SemanticQueryOptions options, {
    required int offset,
    required int limit,
    List<SemanticVote> votes = const [],
    void Function()? onSearching,
  });

  void cancel();

  /// Drop the snapshot of a list that will no longer be paged.
  Future<void> endSession();

  /// הקטע הקרוב ל-[query] בשורה של כל אחד מ-[items], בסדרם; זורק בכשל.
  Future<List<SemanticPassageHighlight>> passageHighlights(
    String query,
    List<SemanticResultItem> items,
    SemanticCancelHandle cancel,
  );

  Future<SemanticEngineSnapshot> engineSnapshot();
}

/// בוחר מקור לפי הזמינות הנוכחית; `null` = המצב אינו שמיש.
typedef SemanticSourceResolver = Future<SemanticResultsSource?> Function();

/// מקור ברירת המחדל: המנוע כשהוא מוכן, תצוגה מקדימה בפיתוח כשחסרים נתונים.
Future<SemanticResultsSource?> resolveSemanticResultsSource({
  SemanticSearchRepository? repository,
  bool debug = kDebugMode,
}) async {
  final repo = repository ?? SemanticSearchRepository.instance;
  final availability = await repo.refresh();
  if (availability.isUsable) return EngineSemanticResultsSource(repo);
  if (isSemanticDebugPreview(availability, debug: debug)) {
    return DebugLexicalPreviewSource(engineSnapshot: repo.engineSnapshot);
  }
  return null;
}

/// חיפוש דרך [SemanticSearchRepository].
class EngineSemanticResultsSource implements SemanticResultsSource {
  EngineSemanticResultsSource(
    this._repository, {
    SemanticFallbackLog? fallbackLog,
    SemanticSlowSearchLog? slowSearchLog,
  }) : _fallbackLog = fallbackLog ?? SemanticFallbackLog.shared,
       _slowSearchLog = slowSearchLog ?? SemanticSlowSearchLog.shared;

  static final _paginationIdRandom = Random.secure();

  final SemanticSearchRepository _repository;
  final SemanticFallbackLog _fallbackLog;
  final SemanticSlowSearchLog _slowSearchLog;

  /// ערוץ משלו: חיפוש בכרטיסייה אחרת אינו מבטל את החיפוש כאן.
  final SemanticSearchSession _session = SemanticSearchSession();
  String? _paginationSessionId;

  @override
  bool get isDebugPreview => false;

  @override
  SemanticRankingConfig? get ranking => const SemanticRankingConfig();

  @override
  Future<SemanticResultsPage?> fetch(
    SemanticQueryOptions options, {
    required int offset,
    required int limit,
    List<SemanticVote> votes = const [],
    void Function()? onSearching,
  }) async {
    if (offset == 0) {
      unawaited(endSession());
      _paginationSessionId = base64Url.encode(
        List.generate(16, (_) => _paginationIdRandom.nextInt(256)),
      );
    }
    final stopwatch = Stopwatch()..start();
    Duration? prepare;
    final outcome = await _repository.search(
      SemanticSearchRequest(
        query: options.query,
        facets: options.facets,
        insideBook: options.insideBook,
        limit: limit,
        offset: offset,
        votes: votes,
        paginationSessionId: _paginationSessionId,
        order: options.order,
        lexicalMode: kSmartSearchLexicalMode,
        fuzzyMaxDistance: kSmartSearchFuzzyMaxDistance,
        lexicalCount: options.includeLexical,
        retrievalMode: options.includeLexical
            ? SemanticRetrievalMode.hybrid
            : SemanticRetrievalMode.semanticOnly,
        grouping: options.groupIdenticalText
            ? SemanticGroupingMode.identicalText
            : null,
      ),
      ranking: ranking,
      session: _session,
      onSearching: () {
        prepare = stopwatch.elapsed;
        onSearching?.call();
      },
    );
    if (outcome == null) return null;
    final response = outcome.response;
    _slowSearchLog.record(
      total: stopwatch.elapsed,
      prepare: prepare,
      response: response,
      countQueryWords: () => RegExp(r'\S+').allMatches(options.query).length,
      facets: options.allLibrary ? 0 : options.facets.length,
      offset: offset,
    );
    final fallbackKind = outcome.fallbackKind;
    if (fallbackKind != null) {
      _fallbackLog.record(
        fallbackKind,
        response.fallbackReason,
        requestedMode: response.requestedMode.name,
        executedMode: response.executedMode.name,
      );
    }
    return SemanticResultsPage(
      items: [
        for (final result in response.results)
          SemanticResultItem.fromEngine(result),
      ],
      hasMore: response.hasMore,
      sessionRestarted: response.sessionRestarted,
      executedMode: response.executedMode.name,
      semanticAvailable: response.semanticAvailable,
      fallbackReason: response.fallbackReason,
      fallbackKind: fallbackKind?.name,
      latencyMs: response.latencyMs.toInt(),
      totalCount: response.totalCount,
      lexicalTotalCount: response.lexicalCountSkipped
          ? null
          : response.lexicalTotalCount,
      groupCount: response.groupCount,
      countsAreExact: response.countsAreExact,
      truncated: response.truncated,
      candidateWindowTruncated: response.candidateWindowTruncated,
    );
  }

  @override
  void cancel() => _repository.cancelSearch(session: _session);

  @override
  Future<void> endSession() async {
    final id = _paginationSessionId;
    _paginationSessionId = null;
    if (id != null) await _repository.endResultSession(id);
  }

  @override
  Future<List<SemanticPassageHighlight>> passageHighlights(
    String query,
    List<SemanticResultItem> items,
    SemanticCancelHandle cancel,
  ) => _repository.passageHighlights(query, [
    for (final item in items)
      SemanticHighlightTarget(
        filePath: item.filePath,
        id: item.id,
        window: item.matchedWindow,
      ),
  ], cancel);

  @override
  Future<SemanticEngineSnapshot> engineSnapshot() =>
      _repository.engineSnapshot();
}

/// פיתוח בלבד: חיפוש מילולי שממופה לאותו מבנה, עם ציונים מדומים.
class DebugLexicalPreviewSource implements SemanticResultsSource {
  DebugLexicalPreviewSource({
    required this._engineSnapshot,
    this._searchRepository = const SearchRepository(),
  });

  final Future<SemanticEngineSnapshot> Function() _engineSnapshot;
  final SearchRepository _searchRepository;
  int _generation = 0;

  @override
  bool get isDebugPreview => true;

  @override
  SemanticRankingConfig? get ranking => null;

  @override
  Future<SemanticResultsPage?> fetch(
    SemanticQueryOptions options, {
    required int offset,
    required int limit,
    List<SemanticVote> votes = const [],
    void Function()? onSearching,
  }) async {
    final generation = ++_generation;
    onSearching?.call();
    final stopwatch = Stopwatch()..start();
    final page = await _searchRepository.searchTextsAndCount(
      SearchEngineRequest(
        query: SearchQueryBuilder.sanitizeQuery(options.query),
        facets: options.facets,
        insideBook: options.insideBook,
        limit: limit,
        offset: offset,
        grouping: options.groupIdenticalText
            ? identicalTextLexicalGrouping
            : null,
        order: options.order,
      ),
    );
    if (generation != _generation) return null;
    return SemanticResultsPage(
      items: [
        for (var i = 0; i < page.results.length; i++)
          _debugItem(page.results[i], offset + i + 1),
      ],
      hasMore:
          offset + page.results.length < (page.groupCount ?? page.totalCount),
      executedMode: 'lexicalOnly',
      semanticAvailable: false,
      fallbackReason: kSemanticDebugPreviewFallbackReason,
      latencyMs: stopwatch.elapsedMilliseconds,
      totalCount: page.totalCount,
      lexicalTotalCount: page.totalCount,
      groupCount: page.groupCount,
      countsAreExact: true,
      truncated: page.truncated,
      candidateWindowTruncated: false,
    );
  }

  @override
  void cancel() => _generation++;

  @override
  Future<void> endSession() async {}

  /// A lexical hit as a preview item; the score is fake on purpose (by rank).
  static SemanticResultItem _debugItem(dynamic result, int rank) =>
      SemanticResultItem.debugFromLexical(
        title: result.title as String,
        reference: result.reference as String,
        text: result.text as String,
        // the lexical TextStatus has the same values in the same order
        textStatus: TextStatus.values[result.textStatus.index as int],
        id: result.id as BigInt,
        segment: (result.segment as BigInt).toInt(),
        isPdf: result.isPdf as bool,
        filePath: result.filePath as String,
        mergedCount: result.mergedCount as int,
        merged: [
          for (final m in result.merged as List)
            MergedSibling(
              title: m.title as String,
              reference: m.reference as String,
              id: m.id as BigInt,
              segment: m.segment as BigInt,
              isPdf: m.isPdf as bool,
              filePath: m.filePath as String,
            ),
        ],
        rank: rank,
      );

  /// בתצוגה המקדימה אין מודל, ולכן אין מה לסמן.
  @override
  Future<List<SemanticPassageHighlight>> passageHighlights(
    String query,
    List<SemanticResultItem> items,
    SemanticCancelHandle cancel,
  ) async => const [];

  @override
  Future<SemanticEngineSnapshot> engineSnapshot() => _engineSnapshot();
}

/// The result's full line, read by its line id from seforim.db (the seforim
/// engine's index keeps no text); `null` when it is gone, or no longer a line
/// of the result's book.
Future<String?> resolveSemanticPassage(SemanticResultItem item) async {
  final text = await SeforimBackend.instance
      .lineText(item.id.toInt(), filePath: item.filePath)
      .timeout(const Duration(seconds: 5));
  if (text == null) return null;
  return utils.stripHtmlIfNeeded(text).trim();
}
