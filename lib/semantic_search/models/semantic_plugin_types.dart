// The semantic request / response shapes of the plugin bridge and the result
// votes, owned by the app (the engine's own calls take plain maps:
// SemanticEngine.nearest / queryTokens / embed, HybridSession.setVotes).
import 'dart:typed_data';

/// One point of a nearest-lines request: a text (query or passage) or a vector.
class SemanticPoint {
  final String? text;
  final bool asPassage;
  final Float32List? vector;
  const SemanticPoint({this.text, required this.asPassage, this.vector});
}

/// How the hits of several points are pooled.
enum SemanticPool { best, perPoint }

/// A run of one book's lines (inclusive segments).
class SemanticLineSpan {
  final String filePath;
  final BigInt fromSegment;
  final BigInt toSegment;
  const SemanticLineSpan({
    required this.filePath,
    required this.fromSegment,
    required this.toSegment,
  });

  @override
  bool operator ==(Object other) =>
      other is SemanticLineSpan &&
      other.filePath == filePath &&
      other.fromSegment == fromSegment &&
      other.toSegment == toSegment;

  @override
  int get hashCode => Object.hash(filePath, fromSegment, toSegment);
}

class SemanticNearestInput {
  final List<SemanticPoint> points;
  final int topK;
  final List<String> facets;
  final List<String>? bookPaths;
  final List<SemanticLineSpan> exclude;
  final double? minScore;
  final SemanticPool pool;
  final int maxCandidates;
  final bool rescore;
  const SemanticNearestInput({
    required this.points,
    required this.topK,
    required this.facets,
    this.bookPaths,
    required this.exclude,
    this.minScore,
    required this.pool,
    required this.maxCandidates,
    required this.rescore,
  });
}

class SemanticNearestHit {
  final String filePath;
  final BigInt id;
  final String title;
  final String reference;
  final BigInt segment;
  final bool isPdf;
  final int matchedWindow;
  final double score;
  final int point;
  final Float32List pointScores;
  const SemanticNearestHit({
    required this.filePath,
    required this.id,
    required this.title,
    required this.reference,
    required this.segment,
    required this.isPdf,
    required this.matchedWindow,
    required this.score,
    required this.point,
    required this.pointScores,
  });
}

class SemanticNearestList {
  final List<SemanticNearestHit> hits;
  const SemanticNearestList({required this.hits});
}

class SemanticNearestResponse {
  final List<SemanticNearestHit> hits;
  final List<SemanticNearestList> perPoint;
  final BigInt generation;
  final int vectorsLibraryVersion;
  final int unresolved;
  final int staleDropped;
  final bool truncated;
  final BigInt embedMs;
  final BigInt scanMs;
  final BigInt resolveMs;
  final BigInt rescoreMs;
  const SemanticNearestResponse({
    required this.hits,
    required this.perPoint,
    required this.generation,
    required this.vectorsLibraryVersion,
    required this.unresolved,
    required this.staleDropped,
    required this.truncated,
    required this.embedMs,
    required this.scanMs,
    required this.resolveMs,
    required this.rescoreMs,
  });
}

class SemanticQueryTokens {
  final Uint32List counts;
  final int queryMaxTokens;
  final int overheadTokens;
  const SemanticQueryTokens({
    required this.counts,
    required this.queryMaxTokens,
    required this.overheadTokens,
  });
}

class SemanticEmbeddingBatch {
  final List<Float32List> vectors;
  final bool asPassage;
  final String modelFamilyId;
  final int embeddingDim;
  final int maxTokens;
  final BigInt generation;
  final int vectorsLibraryVersion;
  const SemanticEmbeddingBatch({
    required this.vectors,
    required this.asPassage,
    required this.modelFamilyId,
    required this.embeddingDim,
    required this.maxTokens,
    required this.generation,
    required this.vectorsLibraryVersion,
  });
}

/// A user's relevance vote on one result line.
class SemanticVote {
  final String filePath;
  final BigInt id;
  final bool relevant;
  const SemanticVote({
    required this.filePath,
    required this.id,
    required this.relevant,
  });

  @override
  bool operator ==(Object other) =>
      other is SemanticVote &&
      other.filePath == filePath &&
      other.id == id &&
      other.relevant == relevant;

  @override
  int get hashCode => Object.hash(filePath, id, relevant);
}
