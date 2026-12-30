import 'package:otzaria/search/models/search_configuration.dart'
    show kMaxFuzzyDistance;
import 'package:otzaria/semantic_search/models/semantic_engine_types.dart';
import 'package:otzaria/semantic_search/models/semantic_plugin_types.dart';
import 'package:otzaria/search/models/search_engine_types.dart'
    show ResultsOrder;

/// בקשת חיפוש בציר האחזור הסמנטי.
///
/// [lexicalMode] קובע כיצד Tantivy מפרש את השאילתה הלקסיקלית, ואילו
/// [retrievalMode] קובע אם המועמדים מגיעים מ-Tantivy, מהמודל, או משניהם.
/// ההפרדה מ-[SearchEngineRequest] מכוונת: לחיפוש המתקדם אין כרגע ייצוג
/// בחוזה הסמנטי של המנוע.
class SemanticSearchRequest {
  final String query;
  final List<String> facets;

  /// ראו [SearchEngineRequest.insideBook].
  final bool insideBook;
  final int limit;
  final int offset;
  final SemanticLexicalMode lexicalMode;
  final int fuzzyMaxDistance;
  final SemanticRetrievalMode retrievalMode;
  final SemanticGroupingMode? grouping;
  final bool matchNikud;
  final bool matchTaamim;
  final List<SemanticVote> votes;
  final String? paginationSessionId;
  final ResultsOrder order;
  final bool lexicalCount;

  const SemanticSearchRequest({
    required this.query,
    required this.facets,
    this.insideBook = false,
    this.limit = 0,
    this.offset = 0,
    this.lexicalMode = SemanticLexicalMode.exact,
    this.fuzzyMaxDistance = 0,
    this.retrievalMode = SemanticRetrievalMode.hybrid,
    this.grouping,
    this.matchNikud = false,
    this.matchTaamim = false,
    this.votes = const [],
    this.paginationSessionId,
    this.order = ResultsOrder.relevance,
    this.lexicalCount = true,
  });

  /// מנוע החיפוש תומך במרחק עריכה עד [kMaxFuzzyDistance].
  int get effectiveFuzzyMaxDistance =>
      fuzzyMaxDistance.clamp(0, kMaxFuzzyDistance).toInt();
}
