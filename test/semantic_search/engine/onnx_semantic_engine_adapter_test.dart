import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/semantic_search/engine/onnx_semantic_engine_adapter.dart';
import 'package:otzaria/semantic_search/engine/semantic_engine_backend.dart';
import 'package:otzaria/semantic_search/repository/semantic_platform_support.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';
import 'package:path/path.dart' as p;

const onnxStatus = SemanticStatus(
  state: SemanticState.ready,
  enabled: true,
  available: true,
  modelLoaded: true,
  indexedBookCount: 1,
  vectorCount: 1,
  modelId: 'otzaria-v1',
  embeddingDim: 1024,
  embeddingBackend: 'onnxruntime-sentence-v1',
  vectorBackend: 'memory',
  vectorsPersisted: false,
  vectorSegments: 0,
  needsCompaction: false,
);

class _Token implements SemanticCancellationToken {
  bool cancelled = false;
  bool disposed = false;

  @override
  void cancel() => cancelled = true;

  @override
  bool get isCancelled => cancelled;

  @override
  void dispose() => disposed = true;

  @override
  bool get isDisposed => disposed;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeEngine implements SearchEngine {
  SemanticVectorsInstallInput? installInput;
  SemanticArtifactInput? openInput;
  SemanticRankingOptions? ranking;
  List<SemanticVote>? votes;
  String? paginationSessionId;
  ResultsOrder? order;
  List<BookLineRange>? lineRanges;
  bool? requestedLexicalCount;
  String? endedSession;

  @override
  Future<void> endSemanticSession({required String paginationSessionId}) async {
    endedSession = paginationSessionId;
  }

  SemanticCancellationToken? searchToken;
  Object? failure;
  Completer<void>? searchPause;
  SemanticStatus status = onnxStatus;
  bool vectorsRecovered = false;

  @override
  Future<SemanticVectorsInfo> semanticVectorsInfo({
    required String vectorsDir,
  }) async => SemanticVectorsInfo(
    present: true,
    identityDigest: 'ab' * 32,
    modelFamilyId: 'model-family',
    libraryVersion: 30,
    libraryReleaseTag: 'v30-test',
    generation: BigInt.one,
    segments: const [],
    slotsLive: BigInt.one,
    slotsDead: BigInt.zero,
    bytesOnDisk: BigInt.one,
    needsCompaction: false,
    recoveredFromPrevious: vectorsRecovered,
  );

  String? retiredDir;
  SemanticCancellationToken? retireToken;
  Completer<void>? retirePause;

  @override
  Future<SemanticGenerationRetireReport>
  retirePreviousOpenedSemanticGeneration({
    required String vectorsDir,
    required SemanticCancellationToken cancellation,
  }) async {
    final error = failure;
    if (error != null) throw error;
    retiredDir = vectorsDir;
    retireToken = cancellation;
    await retirePause?.future;
    return SemanticGenerationRetireReport(
      generation: BigInt.two,
      retired: true,
      retiredGeneration: BigInt.one,
      bytesFreed: BigInt.from(10),
    );
  }

  @override
  Future<SemanticStatus> semanticStatus() async => status;

  @override
  Future<SemanticVectorsInstallReport> installSemanticVectors({
    required SemanticVectorsInstallInput input,
    required SemanticCancellationToken cancellation,
  }) async {
    installInput = input;
    final error = failure;
    if (error != null) throw error;
    return SemanticVectorsInstallReport(
      kind: SemanticVectorsPackageKind.base,
      libraryVersion: 30,
      generation: BigInt.one,
      segments: 1,
      slotsAdded: BigInt.from(6347587),
      tombstonesApplied: BigInt.zero,
      duplicatesRemoved: BigInt.zero,
      foreignUnresolved: BigInt.zero,
      bytesOnDisk: BigInt.from(1779752972),
      needsCompaction: false,
      alreadyApplied: false,
    );
  }

  @override
  Future<SemanticStatus> openSemanticArtifact({
    required SemanticArtifactInput config,
  }) async {
    openInput = config;
    return status;
  }

  @override
  Future<SemanticSearchResponse> searchSemanticWithLexicalCount({
    required bool lexicalCount,
    required String query,
    required List<String> facets,
    required int limit,
    required int offset,
    required SemanticLexicalMode lexicalMode,
    required int fuzzyMaxDistance,
    required SemanticRetrievalMode retrievalMode,
    SemanticGroupingMode? grouping,
    required bool matchNikud,
    required bool matchTaamim,
    bool? boldOnly,
    ResultsOrder? order,
    List<BookLineRange>? lineRanges,
    SemanticRankingOptions? ranking,
    List<SemanticVote>? votes,
    String? paginationSessionId,
    required SemanticCancellationToken cancellation,
  }) async {
    this.ranking = ranking;
    this.votes = votes;
    this.paginationSessionId = paginationSessionId;
    this.order = order;
    this.lineRanges = lineRanges;
    requestedLexicalCount = lexicalCount;
    searchToken = cancellation;
    await searchPause?.future;
    return SemanticSearchResponse(
      results: const [],
      totalCount: 0,
      lexicalTotalCount: 0,
      countsAreExact: false,
      requestedMode: retrievalMode,
      executedMode: SemanticExecutedMode.lexicalOnly,
      semanticAvailable: false,
      fallbackKind: SemanticErrorKind.notConfigured,
      latencyMs: BigInt.zero,
      candidateWindowTruncated: false,
      truncated: false,
    );
  }

  String? highlightQuery;
  List<SemanticHighlightTarget>? highlightTargets;
  SemanticCancellationToken? highlightToken;

  @override
  Future<List<SemanticPassageHighlight>> semanticPassageHighlights({
    required String query,
    required List<SemanticHighlightTarget> targets,
    required SemanticCancellationToken cancellation,
  }) async {
    highlightQuery = query;
    highlightTargets = targets;
    highlightToken = cancellation;
    final error = failure;
    if (error != null) throw error;
    return [
      for (final target in targets)
        SemanticPassageHighlight(
          filePath: target.filePath,
          id: target.id,
          snippetHtml: '',
          isHighlighted: false,
        ),
    ];
  }

  SemanticNearestInput? nearestInput;
  SemanticCancellationToken? nearestToken;

  @override
  Future<SemanticNearestResponse> semanticNearest({
    required SemanticNearestInput input,
    required SemanticCancellationToken cancellation,
  }) async {
    nearestInput = input;
    nearestToken = cancellation;
    final error = failure;
    if (error != null) throw error;
    return SemanticNearestResponse(
      hits: const [],
      perPoint: const [],
      generation: BigInt.two,
      vectorsLibraryVersion: 30,
      unresolved: 0,
      staleDropped: 0,
      truncated: false,
      embedMs: BigInt.zero,
      scanMs: BigInt.zero,
      resolveMs: BigInt.zero,
      rescoreMs: BigInt.zero,
    );
  }

  List<String>? embedTexts;
  bool? embedAsPassage;
  SemanticCancellationToken? embedToken;
  Completer<void>? embedPause;

  @override
  Future<SemanticEmbeddingBatch> semanticEmbed({
    required List<String> texts,
    required bool asPassage,
    required SemanticCancellationToken cancellation,
  }) async {
    embedTexts = texts;
    embedAsPassage = asPassage;
    embedToken = cancellation;
    await embedPause?.future;
    final error = failure;
    if (error != null) throw error;
    return SemanticEmbeddingBatch(
      vectors: [
        for (final _ in texts) Float32List.fromList([1, 0]),
      ],
      asPassage: asPassage,
      modelFamilyId: 'model-family',
      embeddingDim: 2,
      maxTokens: asPassage ? 512 : 256,
      generation: BigInt.two,
      vectorsLibraryVersion: 30,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _FakeEngine engine;
  late List<_Token> tokens;
  late OnnxSemanticEngineAdapter adapter;

  setUp(() {
    engine = _FakeEngine();
    tokens = [];
    adapter = OnnxSemanticEngineAdapter(
      engine: () async => engine,
      tokenFactory: () {
        final token = _Token();
        tokens.add(token);
        return token;
      },
    );
  });

  test('factory בוחר ONNX בפלטפורמה נתמכת', () {
    expect(
      createSemanticEngineBackend(),
      isSemanticSearchPlatformSupported()
          ? isA<OnnxSemanticEngineAdapter>()
          : isA<UnavailableSemanticEngineBackend>(),
    );
  });

  test('משפחת הווקטורים מגיעה מהסט המותקן וריקה כשהוא חסר', () {
    for (final present in [true, false]) {
      final summary = OnnxSemanticEngineAdapter.mapVectorsInfo(
        SemanticVectorsInfo(
          present: present,
          identityDigest: 'ab' * 32,
          modelFamilyId: 'previous-model-family',
          libraryVersion: 30,
          libraryReleaseTag: 'v30-test',
          generation: BigInt.one,
          segments: const [],
          slotsLive: BigInt.one,
          slotsDead: BigInt.zero,
          bytesOnDisk: BigInt.one,
          needsCompaction: false,
          recoveredFromPrevious: false,
        ),
      );
      expect(summary.present, present);
      expect(summary.modelFamilyId, present ? 'previous-model-family' : '');
      expect(summary.identityDigest, present ? 'ab' * 32 : '');
    }
  });

  test('מטמון הכיסוי מזהה התקנה מחדש עם אותו מספר דור', () async {
    final directory = await Directory.systemTemp.createTemp('vectors-stamp');
    addTearDown(() => directory.delete(recursive: true));
    final pointer = File(p.join(directory.path, 'CURRENT'));
    final first = '{"generation":1,"set_sha256":"digest-one"}';
    final second = '{"generation":1,"set_sha256":"digest-two"}';

    await pointer.writeAsString(first);
    expect(await adapter.coveredBooksStamp(directory.path), first);

    await pointer.writeAsString(second);
    expect(await adapter.coveredBooksStamp(directory.path), second);

    engine.vectorsRecovered = true;
    expect(await adapter.coveredBooksStamp(directory.path), isNull);
  });

  test('installVectors מעביר את כל השדות ומחזיר את הדוח', () async {
    final summary = await adapter.installVectors(
      const SemanticInstallRequest(
        vectorsDir: '/root/vectors',
        segmentPath: '/root/vectors-download/v30-base.oxv.zst',
        manifestJson: '{}',
        publishedManifestSha256: 'ab',
        modelIdentityJson: '{"family_id":"x"}',
      ),
      cancel: SemanticCancelHandle(),
    );

    expect(engine.installInput?.vectorsDir, '/root/vectors');
    expect(engine.installInput?.publishedManifestSha256, 'ab');
    expect(summary.kind, 'base');
    expect(summary.libraryVersion, 30);
    expect(tokens.single.isDisposed, isTrue);
  });

  test('nearest מעביר את הקלט ומשחרר את ה-token', () async {
    const input = SemanticNearestInput(
      points: [SemanticPoint(text: 'א', asPassage: false)],
      topK: 3,
      facets: ['/'],
      exclude: [],
      pool: SemanticPool.best,
      maxCandidates: 10,
      rescore: false,
    );
    final response = await adapter.nearest(
      input,
      cancel: SemanticCancelHandle(),
    );

    expect(engine.nearestInput, same(input));
    expect(response.generation, BigInt.two);
    expect(tokens.single.isDisposed, isTrue);

    engine.failure = const SemanticError(
      kind: SemanticErrorKind.invalidInput,
      message: 'vector width',
    );
    await expectLater(
      adapter.nearest(input, cancel: SemanticCancelHandle()),
      throwsA(
        isA<SemanticFailure>().having(
          (failure) => failure.kind,
          'kind',
          SemanticFailureKind.invalidInput,
        ),
      ),
    );
  });

  test('SemanticError ממופה לפי סוג', () async {
    engine.failure = const SemanticError(
      kind: SemanticErrorKind.insufficientDiskSpace,
      message: 'need 1.78GB',
    );

    await expectLater(
      adapter.installVectors(
        const SemanticInstallRequest(
          vectorsDir: '/v',
          segmentPath: '/s',
          manifestJson: '{}',
          publishedManifestSha256: null,
          modelIdentityJson: '{}',
        ),
        cancel: SemanticCancelHandle(),
      ),
      throwsA(
        isA<SemanticFailure>().having(
          (f) => f.kind,
          'kind',
          SemanticFailureKind.insufficientDiskSpace,
        ),
      ),
    );
  });

  test('vectorsBusy ממופה לסוג האפליקציה', () async {
    engine.failure = const SemanticError(
      kind: SemanticErrorKind.vectorsBusy,
      message: 'another install is running',
      field: 'vectors_dir',
    );

    await expectLater(
      adapter.installVectors(
        const SemanticInstallRequest(
          vectorsDir: '/v',
          segmentPath: '/s',
          manifestJson: '{}',
          publishedManifestSha256: 'ab',
          modelIdentityJson: '{}',
        ),
        cancel: SemanticCancelHandle(),
      ),
      throwsA(
        isA<SemanticFailure>()
            .having((f) => f.kind, 'kind', SemanticFailureKind.vectorsBusy)
            .having((f) => f.field, 'field', 'vectors_dir'),
      ),
    );
  });

  const openRequest = SemanticOpenRequest(
    vectorsDir: '/v',
    modelPath: '/m/query.onnx',
    modelIdentityJson: '{}',
  );

  test('פינוי גיבוי מעביר למנוע את הנתיב ואת הביטול', () async {
    await adapter.open(openRequest);
    final pause = engine.retirePause = Completer<void>();
    final cancel = SemanticCancelHandle();
    final pending = adapter.retirePreviousGeneration('/v', cancel: cancel);
    await Future<void>.delayed(Duration.zero);
    expect(engine.retiredDir, '/v');
    expect(engine.retireToken, same(tokens.single));
    cancel.cancel();
    expect(tokens.single.isCancelled, isTrue);
    expect(tokens.single.isDisposed, isFalse);
    pause.complete();
    expect(await pending, isTrue);
    expect(tokens.single.isDisposed, isTrue);
  });

  test('פינוי גיבוי ממפה סט תפוס', () async {
    await adapter.open(openRequest);
    engine.failure = const SemanticError(
      kind: SemanticErrorKind.vectorsBusy,
      message: 'compaction is running',
      field: 'vectors_dir',
    );
    await expectLater(
      adapter.retirePreviousGeneration('/v', cancel: SemanticCancelHandle()),
      throwsA(
        isA<SemanticFailure>().having(
          (failure) => failure.kind,
          'kind',
          SemanticFailureKind.vectorsBusy,
        ),
      ),
    );
  });

  test('search: ביטול מגיע ל-token, והדירוג ו-fallbackKind ממופים', () async {
    final cancel = SemanticCancelHandle();
    final outcome = await adapter.search(
      const SemanticSearchRequest(query: 'חסד', facets: ['/']),
      cancel: cancel,
      ranking: const SemanticRankingConfig(
        fusion: SemanticFusion.rrf,
        rrfK: 30,
      ),
    );
    cancel.cancel();

    expect(engine.ranking?.fusionStrategy, SemanticFusionStrategy.rrf);
    expect(engine.ranking?.rrfK, 30);
    expect(outcome.fallbackKind, SemanticFailureKind.notConfigured);
    expect(identical(engine.searchToken, tokens.single), isTrue);

    final early = SemanticCancelHandle()..cancel();
    await adapter.search(
      const SemanticSearchRequest(query: 'אמת', facets: ['/']),
      cancel: early,
    );
    expect(tokens.last.isCancelled, isTrue);
  });

  test('הסימונים, הסדר ומזהה העימוד מגיעים למנוע', () async {
    final votes = [
      SemanticVote(filePath: 'id:1', id: BigInt.one, relevant: true),
    ];
    await adapter.search(
      SemanticSearchRequest(
        query: 'חסד',
        facets: ['/'],
        offset: 30,
        votes: votes,
        paginationSessionId: 'local-session',
        order: ResultsOrder.generation,
        retrievalMode: SemanticRetrievalMode.semanticOnly,
        lexicalCount: false,
      ),
      cancel: SemanticCancelHandle(),
    );
    expect(engine.votes, votes);
    expect(engine.paginationSessionId, 'local-session');
    expect(engine.order, ResultsOrder.generation);
    expect(engine.requestedLexicalCount, isFalse);
    await adapter.endResultSession('local-session');
    expect(engine.endedSession, 'local-session');
  });

  test('צמצום לטווח שורות (כותרת בעץ הסינון, #2445) מגיע למנוע', () async {
    const range = BookLineRange(filePath: 'id:7', start: 12, end: 40);
    await adapter.search(
      const SemanticSearchRequest(
        query: 'שבת',
        facets: ['/'],
        lineRanges: [range],
      ),
      cancel: SemanticCancelHandle(),
    );
    expect(engine.lineRanges, [range]);
  });

  test('mapRanking ממפה את כל השדות, כולל ספרי היסוד', () {
    const config = SemanticRankingConfig(
      foundationalBonus: 0.004,
      foundationalCandidateShare: 0.25,
      windowPenalty: 0.03,
    );
    final options = OnnxSemanticEngineAdapter.mapRanking(config);
    expect(options.foundationalBonus, 0.004);
    expect(options.foundationalCandidateShare, 0.25);
    expect(options.windowPenalty, 0.03);

    final defaults = OnnxSemanticEngineAdapter.mapRanking(
      const SemanticRankingConfig(),
    );
    // ברירות המחדל של האפליקציה זהות לאלה של המנוע.
    expect(defaults, const SemanticRankingOptions());
  });

  test('passageHighlights מעביר שאילתה ויעדים, ומשחרר את ה-token', () async {
    final targets = [
      SemanticHighlightTarget(filePath: 'id:1', id: BigInt.one),
      SemanticHighlightTarget(filePath: 'id:2', id: BigInt.two),
    ];
    final marked = await adapter.passageHighlights(
      'כבוד אב',
      targets,
      cancel: SemanticCancelHandle(),
    );

    expect(engine.highlightQuery, 'כבוד אב');
    expect(engine.highlightTargets, targets);
    expect(identical(engine.highlightToken, tokens.single), isTrue);
    expect(tokens.single.isDisposed, isTrue);
    expect(marked.map((h) => h.id), [BigInt.one, BigInt.two]);

    engine.failure = const SemanticError(
      kind: SemanticErrorKind.cancelled,
      message: 'cancelled',
    );
    await expectLater(
      adapter.passageHighlights(
        'כבוד אב',
        targets,
        cancel: SemanticCancelHandle(),
      ),
      throwsA(
        isA<SemanticFailure>().having(
          (f) => f.kind,
          'kind',
          SemanticFailureKind.cancelled,
        ),
      ),
    );
  });

  for (final asPassage in [false, true]) {
    test('embed מעביר טקסטים, תפקיד $asPassage ו-token ומשחרר בסיום', () async {
      final texts = ['  אמר רבא  ', 'אמר אביי'];
      final batch = await adapter.embed(
        texts,
        asPassage: asPassage,
        cancel: SemanticCancelHandle(),
      );
      expect(engine.embedTexts, texts);
      expect(engine.embedAsPassage, asPassage);
      expect(identical(engine.embedToken, tokens.single), isTrue);
      expect(tokens.single.isDisposed, isTrue);
      expect(batch.vectors, hasLength(texts.length));
      expect(batch.asPassage, asPassage);
      expect(batch.maxTokens, asPassage ? 512 : 256);
      expect(batch.generation, BigInt.two);
    });
  }

  test('embed מבטל את ה-token החי וממפה כשל בלי להחזיר prefix', () async {
    engine.embedPause = Completer<void>();
    engine.failure = const SemanticError(
      kind: SemanticErrorKind.cancelled,
      message: 'cancelled',
    );
    final cancel = SemanticCancelHandle();
    final pending = expectLater(
      adapter.embed(['א', 'ב'], asPassage: false, cancel: cancel),
      throwsA(
        isA<SemanticFailure>().having(
          (failure) => failure.kind,
          'kind',
          SemanticFailureKind.cancelled,
        ),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(engine.embedTexts, ['א', 'ב']);
    cancel.cancel();
    expect(engine.embedToken?.isCancelled, isTrue);
    expect(tokens.single.isDisposed, isFalse);
    engine.embedPause!.complete();
    await pending;
    expect(tokens.single.isDisposed, isTrue);
  });

  test('ביטול בזמן חיפוש נשלח למנוע ומשחרר את ה-token בסיום', () async {
    engine.searchPause = Completer<void>();
    final cancel = SemanticCancelHandle();
    final pending = adapter.search(
      const SemanticSearchRequest(query: 'אמת', facets: ['/']),
      cancel: cancel,
    );
    await Future<void>.delayed(Duration.zero);
    cancel.cancel();
    expect(engine.searchToken?.isCancelled, isTrue);
    expect(tokens.single.isDisposed, isFalse);
    engine.searchPause!.complete();
    await pending;
    expect(tokens.single.isDisposed, isTrue);
  });

  test('open מעביר את ONNX Runtime המצורף', () async {
    await adapter.open(
      const SemanticOpenRequest(
        vectorsDir: '/root/vectors',
        modelPath: '/root/otzaria/m/query.int8.onnx',
        modelIdentityJson: '{}',
        onnxRuntimePath: '/app/onnxruntime/onnxruntime.dll',
      ),
    );
    expect(
      engine.openInput?.onnxRuntimePath,
      '/app/onnxruntime/onnxruntime.dll',
    );
  });

  test('מצבי המנוע', () {
    expect(
      OnnxSemanticEngineAdapter.mapStatus(onnxStatus).rawState,
      'ready',
    );
    const notInBuild = SemanticStatus(
      state: SemanticState.notInBuild,
      enabled: false,
      available: false,
      modelLoaded: false,
      indexedBookCount: 0,
      vectorCount: 0,
      modelId: '',
      embeddingDim: 0,
      vectorBackend: '',
      vectorsPersisted: false,
      errorKind: SemanticErrorKind.featureNotInBuild,
      vectorSegments: 0,
      needsCompaction: false,
    );
    final mapped = OnnxSemanticEngineAdapter.mapStatus(notInBuild);
    expect(mapped.state, SemanticBackendState.notInBuild);
    expect(mapped.errorKind, SemanticFailureKind.featureNotInBuild);
  });
}
