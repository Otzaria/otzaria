import 'dart:io';

import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/search/search_engine_gateway.dart'
    show SemanticSearchRequest;
import 'package:otzaria/semantic_search/engine/semantic_engine_backend.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';
import 'package:path/path.dart' as p;

/// מממש את [SemanticEngineBackend] מעל ה-API של המנוע: התקנה, פתיחה וחיפוש
/// של סט וקטורים מוכן, עם ביטול דרך [SemanticCancellationToken].
class OnnxSemanticEngineAdapter implements SemanticEngineBackend {
  OnnxSemanticEngineAdapter({
    Future<SearchEngine> Function()? engine,
    SemanticCancellationToken Function()? tokenFactory,
  }) : _engine = engine ?? (() => TantivyDataProvider.instance.engine),
       _searchEngine =
           engine ?? (() => TantivyDataProvider.instance.engineForMorphology()),
       _newToken = tokenFactory ?? SemanticCancellationToken.new;

  final Future<SearchEngine> Function() _engine;
  final Future<SearchEngine> Function() _searchEngine;
  final SemanticCancellationToken Function() _newToken;

  @override
  bool get supportsLongLineWindows => true;

  @override
  Future<SemanticBackendStatus> status() async =>
      mapStatus(await (await _engine()).semanticStatus());

  @override
  Future<SemanticVectorsSummary> vectorsInfo(String vectorsDir) => _guard(
    () async => mapVectorsInfo(
      await (await _engine()).semanticVectorsInfo(vectorsDir: vectorsDir),
    ),
  );

  @override
  Future<SemanticInstallSummary> installVectors(
    SemanticInstallRequest request, {
    required SemanticCancelHandle cancel,
  }) => _withToken(cancel, (token) async {
    final report = await (await _engine()).installSemanticVectors(
      input: SemanticVectorsInstallInput(
        vectorsDir: request.vectorsDir,
        segmentPath: request.segmentPath,
        manifestJson: request.manifestJson,
        publishedManifestSha256: request.publishedManifestSha256,
        modelIdentityJson: request.modelIdentityJson,
        updateFromIdentityDigest: request.updateFromIdentityDigest,
      ),
      cancellation: token,
    );
    return SemanticInstallSummary(
      kind: report.kind.name,
      libraryVersion: report.libraryVersion,
      segments: report.segments,
      bytesOnDisk: report.bytesOnDisk.toInt(),
      needsCompaction: report.needsCompaction,
      alreadyApplied: report.alreadyApplied,
    );
  });

  @override
  Future<void> verifyVectors(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) => _withToken(cancel, (token) async {
    await (await _engine()).verifySemanticVectors(
      vectorsDir: vectorsDir,
      cancellation: token,
    );
  });

  @override
  Future<SemanticCoverageSummary> coverage(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) => _withToken(cancel, (token) async {
    final coverage = await (await _engine()).semanticCoverage(
      vectorsDir: vectorsDir,
      cancellation: token,
    );
    return SemanticCoverageSummary(
      liveKeyedLines: coverage.liveKeyedLines.toInt(),
      coveredLines: coverage.coveredLines.toInt(),
      booksLive: coverage.booksLive,
      booksCovered: coverage.booksCovered,
      vectorsLibraryVersion: coverage.vectorsLibraryVersion,
      ratio: coverage.ratio,
    );
  });

  @override
  Future<String?> coveredBooksStamp(String vectorsDir) => _guard(() async {
    final engine = await _engine();
    final info = await engine.semanticVectorsInfo(vectorsDir: vectorsDir);
    if (!info.present || info.recoveredFromPrevious) return null;
    // CURRENT מכיל את ה-SHA של תיאור הדור, גם אם הותקן שוב באותו מספר.
    try {
      return await File(p.join(vectorsDir, 'CURRENT')).readAsString();
    } on PathNotFoundException {
      return null;
    }
  });

  @override
  Future<SemanticCoveredBooksSummary> coveredBooks(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) => _withToken(cancel, (token) async {
    final covered = await (await _engine()).semanticCoveredBooks(
      vectorsDir: vectorsDir,
      cancellation: token,
    );
    return SemanticCoveredBooksSummary(
      filePaths: covered.filePaths,
      setKey: covered.setKey,
      recoveredFromPrevious: covered.recoveredFromPrevious,
    );
  });

  @override
  Future<SemanticBackendStatus> open(SemanticOpenRequest request) => _guard(
    () async => mapStatus(
      await (await _engine()).openSemanticArtifact(
        config: SemanticArtifactInput(
          vectorsDir: request.vectorsDir,
          modelPath: request.modelPath,
          modelIdentityJson: request.modelIdentityJson,
          onnxRuntimePath: request.onnxRuntimePath,
        ),
      ),
    ),
  );

  @override
  Future<void> compactVectors(
    String vectorsDir, {
    int? liveLibraryVersion,
    required SemanticCancelHandle cancel,
  }) => _withToken(cancel, (token) async {
    await (await _engine()).compactSemanticVectors(
      vectorsDir: vectorsDir,
      liveLibraryVersion: liveLibraryVersion,
      cancellation: token,
    );
  });

  @override
  Future<bool> retirePreviousGeneration(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) => _withToken(cancel, (token) async {
    final report = await (await _engine())
        .retirePreviousOpenedSemanticGeneration(
          vectorsDir: vectorsDir,
          cancellation: token,
        );
    return report.retired;
  });

  @override
  Future<void> disable() async => (await _engine()).disableSemantic();

  @override
  Future<void> endResultSession(String id) => _guard(
    () async => (await _engine()).endSemanticSession(paginationSessionId: id),
  );

  @override
  Future<SemanticSearchOutcome> search(
    SemanticSearchRequest request, {
    required SemanticCancelHandle cancel,
    SemanticRankingConfig? ranking,
  }) => _withToken(cancel, (token) async {
    final response = await (await _searchEngine())
        .searchSemanticWithLexicalCount(
          lexicalCount: request.lexicalCount,
          query: request.query,
          facets: request.facets,
          limit: request.limit,
          offset: request.offset,
          lexicalMode: request.lexicalMode,
          fuzzyMaxDistance: request.effectiveFuzzyMaxDistance,
          retrievalMode: request.retrievalMode,
          grouping: request.grouping,
          matchNikud: request.matchNikud,
          matchTaamim: request.matchTaamim,
          ranking: ranking == null ? null : mapRanking(ranking),
          votes: request.votes,
          paginationSessionId: request.paginationSessionId,
          order: request.order,
          cancellation: token,
        );
    final fallback = response.fallbackKind;
    return SemanticSearchOutcome(
      response: response,
      fallbackKind: fallback == null
          ? null
          : SemanticFailureKind.fromEngineName(fallback.name),
    );
  });

  @override
  Future<List<SemanticPassageHighlight>> passageHighlights(
    String query,
    List<SemanticHighlightTarget> targets, {
    required SemanticCancelHandle cancel,
  }) => _withToken(
    cancel,
    (token) async => (await _searchEngine()).semanticPassageHighlights(
      query: query,
      targets: targets,
      cancellation: token,
    ),
  );

  @override
  Future<SemanticNearestResponse> nearest(
    SemanticNearestInput input, {
    required SemanticCancelHandle cancel,
  }) => _withToken(
    cancel,
    (token) async =>
        (await _engine()).semanticNearest(input: input, cancellation: token),
  );

  @override
  Future<SemanticQueryTokens> queryTokens(List<String> texts) => _guard(
    () async => (await _engine()).semanticQueryTokens(texts: texts),
  );

  @override
  Future<SemanticEmbeddingBatch> embed(
    List<String> texts, {
    required bool asPassage,
    required SemanticCancelHandle cancel,
  }) => _withToken(
    cancel,
    (token) async => (await _engine()).semanticEmbed(
      texts: texts,
      asPassage: asPassage,
      cancellation: token,
    ),
  );

  /// ממפה את מצב המנוע; מצב שאינו מוכר לאפליקציה הוא [SemanticBackendState.other].
  static SemanticBackendStatus mapStatus(SemanticStatus status) {
    final errorKind = status.errorKind;
    return SemanticBackendStatus(
      state: switch (status.state) {
        SemanticState.notInBuild => SemanticBackendState.notInBuild,
        SemanticState.notConfigured => SemanticBackendState.notConfigured,
        SemanticState.ready => SemanticBackendState.ready,
        _ => SemanticBackendState.other,
      },
      rawState: status.state.name,
      errorKind: errorKind == null
          ? null
          : SemanticFailureKind.fromEngineName(errorKind.name),
      lastError: status.lastError,
      vectorsLibraryVersion: status.vectorsLibraryVersion,
      vectorSegments: status.vectorSegments,
      needsCompaction: status.needsCompaction,
    );
  }

  static SemanticVectorsSummary mapVectorsInfo(SemanticVectorsInfo info) {
    if (!info.present) return SemanticVectorsSummary.absent;
    return SemanticVectorsSummary(
      present: true,
      identityDigest: info.identityDigest,
      modelFamilyId: info.modelFamilyId,
      chunkingIdentity: info.chunkingIdentity?.toSigned(64).toInt(),
      libraryVersion: info.libraryVersion,
      libraryReleaseTag: info.libraryReleaseTag,
      generation: info.generation.toInt(),
      segments: [
        for (final segment in info.segments)
          SemanticSegmentSummary(
            id: segment.id,
            kind: segment.kind.name,
            fromLibraryVersion: segment.fromLibraryVersion,
            toLibraryVersion: segment.toLibraryVersion,
            sizeBytes: segment.size.toInt(),
          ),
      ],
      bytesOnDisk: info.bytesOnDisk.toInt(),
      needsCompaction: info.needsCompaction,
      recoveredFromPrevious: info.recoveredFromPrevious,
    );
  }

  static SemanticRankingOptions mapRanking(SemanticRankingConfig config) {
    return SemanticRankingOptions(
      fusionStrategy: switch (config.fusion) {
        SemanticFusion.weighted => SemanticFusionStrategy.weighted,
        SemanticFusion.rrf => SemanticFusionStrategy.rrf,
        SemanticFusion.adaptive => SemanticFusionStrategy.adaptive,
      },
      rrfK: config.rrfK,
      alphaOverride: config.alphaOverride,
      alphaByQueryType: SemanticQueryTypeAlphas(
        quotedPhrase: config.alphaQuotedPhrase,
        exactReference: config.alphaExactReference,
        short: config.alphaShort,
        mixed: config.alphaMixed,
        conceptual: config.alphaConceptual,
        unknown: config.alphaUnknown,
      ),
      bm25SaturationK: config.bm25SaturationK,
      semanticThreshold: config.semanticThreshold,
      agreementBonus: config.agreementBonus,
      phraseMatchBonus: config.phraseMatchBonus,
      rareTermBonus: config.rareTermBonus,
      sectionCoverageBonus: config.sectionCoverageBonus,
      duplicatePenalty: config.duplicatePenalty,
      metadataRankingEnabled: config.metadataRankingEnabled,
      candidateWindowMultiplier: config.candidateWindowMultiplier,
      foundationalBonus: config.foundationalBonus,
      foundationalCandidateShare: config.foundationalCandidateShare,
      windowPenalty: config.windowPenalty,
    );
  }

  /// כל [SemanticError] של המנוע הופך ל-[SemanticFailure] של האפליקציה.
  static Future<T> _guard<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on SemanticError catch (error) {
      throw SemanticFailure(
        SemanticFailureKind.fromEngineName(error.kind.name),
        error.message,
        error.field,
      );
    }
  }

  /// token חדש לכל קריאה, מקושר ל-[cancel]; המנוע שואל אותו בעצמו.
  Future<T> _withToken<T>(
    SemanticCancelHandle cancel,
    Future<T> Function(SemanticCancellationToken token) body,
  ) {
    final token = _newToken();
    final unlink = cancel.onCancel(token.cancel);
    return _guard(() => body(token)).whenComplete(() {
      unlink();
      token.dispose();
    });
  }
}
