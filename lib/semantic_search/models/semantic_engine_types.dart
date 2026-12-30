// The semantic search value types the app reads, owned by the app (they used
// to come from Otzaria's former search engine). Same fields and meaning as
// Otzaria's former search engine 7.2.0's SemanticSearchResponse / SemanticSearchResult
// and friends, so the screens, blocs and telemetry read them unchanged.
import 'package:otzaria/search/models/search_engine_types.dart' show TextStatus;
export 'package:otzaria/search/models/search_engine_types.dart' show TextStatus;
export 'package:otzaria_search/otzaria_text.dart' show SemanticLexicalMode;
import 'package:flutter/foundation.dart';

import 'semantic_failure.dart';

/// Which sides retrieve candidates.
enum SemanticRetrievalMode { hybrid, semanticOnly, lexicalOnly }

/// The mode that ran.
enum SemanticExecutedMode { disabled, hybrid, semanticOnly, lexicalOnly }

/// Result grouping of a semantic search.
enum SemanticGroupingMode { sameSection, identicalText }

/// Which side found a result.
enum SemanticResultSource { lexical, semantic, both }

/// Whether the result line's stored text is usable.

/// A location merged into a grouped result.
@immutable
class MergedSibling {
  final String title;
  final String reference;
  final BigInt id;
  final BigInt segment;
  final bool isPdf;
  final String filePath;

  const MergedSibling({
    required this.title,
    required this.reference,
    required this.id,
    required this.segment,
    required this.isPdf,
    required this.filePath,
  });

  @override
  int get hashCode =>
      Object.hash(title, reference, id, segment, isPdf, filePath);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MergedSibling &&
          title == other.title &&
          reference == other.reference &&
          id == other.id &&
          segment == other.segment &&
          isPdf == other.isPdf &&
          filePath == other.filePath;
}

/// One result of a semantic search.
@immutable
class SemanticSearchResult {
  final String title;
  final String reference;
  final String snippetHtml;
  final bool isHighlighted;
  final BigInt id;
  final BigInt segment;
  final bool isPdf;
  final String filePath;
  final int mergedCount;
  final List<MergedSibling> merged;
  final double? lexicalScore;
  final double? semanticScore;
  final double fusedScore;
  final SemanticResultSource source;
  final bool needsHydration;
  final TextStatus textStatus;

  /// The window of a long line the semantic match is in (bit 31 = through a
  /// neighbour's vector); 0 = the line's start.
  final int matchedWindow;

  const SemanticSearchResult({
    required this.title,
    required this.reference,
    required this.snippetHtml,
    required this.isHighlighted,
    required this.id,
    required this.segment,
    required this.isPdf,
    required this.filePath,
    required this.mergedCount,
    required this.merged,
    this.lexicalScore,
    this.semanticScore,
    required this.fusedScore,
    required this.source,
    required this.needsHydration,
    required this.textStatus,
    required this.matchedWindow,
  });
}

/// One page of a semantic search.
@immutable
class SemanticSearchResponse {
  final List<SemanticSearchResult> results;
  final int totalCount;
  final int lexicalTotalCount;
  final int? groupCount;
  final bool countsAreExact;
  final SemanticRetrievalMode requestedMode;
  final SemanticExecutedMode executedMode;
  final bool semanticAvailable;
  final String? fallbackReason;

  /// Why the semantic side did not serve, when it was asked and did not.
  final SemanticFailureKind? fallbackKind;
  final BigInt latencyMs;
  final bool candidateWindowTruncated;
  final bool truncated;
  final bool hasMore;
  final bool sessionRestarted;
  final SemanticTimings? timings;
  final bool lexicalCountSkipped;

  const SemanticSearchResponse({
    required this.results,
    required this.totalCount,
    required this.lexicalTotalCount,
    this.groupCount,
    required this.countsAreExact,
    required this.requestedMode,
    required this.executedMode,
    required this.semanticAvailable,
    this.fallbackReason,
    this.fallbackKind,
    required this.latencyMs,
    required this.candidateWindowTruncated,
    required this.truncated,
    this.hasMore = false,
    this.sessionRestarted = false,
    this.timings,
    this.lexicalCountSkipped = false,
  });
}

/// Per-stage times of one semantic search, in milliseconds.
@immutable
class SemanticTimings {
  final int expansions;
  final double lexicalMs;
  final double semanticMs;
  final double? embedMs;
  final double? scanMs;
  final double? resolveMs;
  final double fuseMs;
  final double hydrateMs;
  final double pageMs;
  final double totalMs;

  const SemanticTimings({
    required this.expansions,
    required this.lexicalMs,
    required this.semanticMs,
    this.embedMs,
    this.scanMs,
    this.resolveMs,
    required this.fuseMs,
    required this.hydrateMs,
    required this.pageMs,
    required this.totalMs,
  });
}

/// A line to mark the passage nearest the query in.
@immutable
class SemanticHighlightTarget {
  final String filePath;
  final BigInt id;
  final int window;

  const SemanticHighlightTarget({
    required this.filePath,
    required this.id,
    this.window = 0,
  });

  @override
  int get hashCode => Object.hash(filePath, id, window);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SemanticHighlightTarget &&
          filePath == other.filePath &&
          id == other.id &&
          window == other.window;
}

/// The marked passage of one [SemanticHighlightTarget].
@immutable
class SemanticPassageHighlight {
  final String filePath;
  final BigInt id;
  final String snippetHtml;
  final bool isHighlighted;
  final double? spanScore;

  const SemanticPassageHighlight({
    required this.filePath,
    required this.id,
    required this.snippetHtml,
    required this.isHighlighted,
    this.spanScore,
  });

  @override
  int get hashCode =>
      Object.hash(filePath, id, snippetHtml, isHighlighted, spanScore);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SemanticPassageHighlight &&
          filePath == other.filePath &&
          id == other.id &&
          snippetHtml == other.snippetHtml &&
          isHighlighted == other.isHighlighted &&
          spanScore == other.spanScore;
}
