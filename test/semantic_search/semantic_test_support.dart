import 'package:otzaria/semantic_search/models/semantic_search_request.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_types.dart';
import 'package:otzaria/semantic_search/models/semantic_plugin_types.dart';

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:otzaria/search_feedback/search_feedback_api.dart';
import 'package:otzaria/semantic_search/engine/semantic_engine_backend.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/models/semantic_model_identity.dart';
import 'package:otzaria/semantic_search/models/semantic_model_release.dart';
import 'package:otzaria/semantic_search/models/semantic_paths.dart';
import 'package:otzaria/semantic_search/models/semantic_update_frequency.dart';
import 'package:otzaria/semantic_search/models/semantic_vectors_family.dart';
import 'package:otzaria/semantic_search/repository/semantic_search_repository.dart';
import 'package:otzaria/semantic_search/repository/semantic_data_ownership.dart';
import 'package:otzaria/semantic_search/repository/semantic_settings_store.dart';
import 'package:otzaria/semantic_search/repository/semantic_release_locator.dart';
import 'package:otzaria/semantic_search/models/semantic_vectors_release.dart';
import 'package:otzaria/utils/file/disk_free_space.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart'
    show PatchDownloadCancelled;

/// ממתין עד ש-[condition] מתקיים (עבודת קבצים אמיתית אינה microtask).
Future<void> waitFor(bool Function() condition) async {
  for (var i = 0; i < 200 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// טקסט ה-model.json של [family] שמצורף לאפליקציה.
String bundledModelJson([
  SemanticVectorsFamily family = SemanticVectorsFamily.anchor,
]) => File(family.identityAsset).readAsStringSync();

class FakeConsentStore implements SearchFeedbackConsentStore {
  FakeConsentStore([this.current = SearchFeedbackConsent.granted]);

  final _controller = StreamController<SearchFeedbackConsent>.broadcast();
  SearchFeedbackConsent current;

  void set(SearchFeedbackConsent value) {
    current = value;
    _controller.add(value);
  }

  @override
  SearchFeedbackConsent get consent => current;

  @override
  Stream<SearchFeedbackConsent> get changes => _controller.stream;

  @override
  Future<void> grant() async => set(SearchFeedbackConsent.granted);

  @override
  Future<void> decline() async => set(SearchFeedbackConsent.declined);

  @override
  Future<void> revoke() async => set(SearchFeedbackConsent.declined);
}

class FakeSettingsStore implements SemanticSettingsStore {
  @override
  SemanticModelChoice modelChoice = SemanticModelChoice.meivin;
  @override
  Future<void> setModelChoice(SemanticModelChoice value) async =>
      modelChoice = value;

  @override
  SemanticQuantization quantization = SemanticQuantization.int8;
  @override
  bool dataEnabled = false;
  @override
  bool isOfflineMode = false;
  @override
  bool downloadPaused = false;
  @override
  String? skippedVectorsRelease;

  @override
  Future<void> setDownloadPaused(bool value) async => downloadPaused = value;

  @override
  Future<void> setSkippedVectorsRelease(String? value) async {
    if (value == null && failSkippedClear) {
      throw const FileSystemException('settings write failed');
    }
    skippedVectorsRelease = value;
  }

  /// מחיקת התג המדולג נכשלת, כמו כתיבת הגדרות שנכשלה.
  bool failSkippedClear = false;

  @override
  Future<void> setQuantization(SemanticQuantization value) async =>
      quantization = value;

  @override
  Future<void> setDataEnabled(bool value) async => dataEnabled = value;

  @override
  SemanticUpdateFrequency updateFrequency = SemanticUpdateFrequency.withLibrary;
  @override
  Future<void> setUpdateFrequency(SemanticUpdateFrequency value) async =>
      updateFrequency = value;

  @override
  DateTime? lastVectorsUpdate;
  @override
  Future<void> setLastVectorsUpdate(DateTime value) async =>
      lastVectorsUpdate = value;
}

const kTestModelFamilyId = 'otzaria/Meivin-Embed-QA491-native256';

/// מנוע מזויף שרושם קריאות. חיפוש ממתין ל-[searchGate] כשהוא מוגדר.
class FakeBackend implements SemanticEngineBackend {
  @override
  bool supportsLongLineWindows = false;

  /// ה-identity digest של הסט שההתקנה הבאה משאירה.
  String installedIdentityDigest = '';
  SemanticBackendStatus statusValue = const SemanticBackendStatus(
    state: SemanticBackendState.notConfigured,
    rawState: 'notConfigured',
  );
  SemanticVectorsSummary vectors = SemanticVectorsSummary.absent;
  SemanticFailure? openFailure;
  SemanticFailure? vectorsInfoFailure;

  /// כשלים להתקנות הבאות, לפי הסדר.
  final List<SemanticFailure> installFailures = [];

  /// מה ההתקנות הבאות מדווחות (במקום base של v30), לפי הסדר.
  final List<SemanticInstallSummary> installResults = [];

  /// כשלים לאיחודים הבאים; [compactGate] מעכב את האיחוד הבא.
  final List<SemanticFailure> compactFailures = [];
  Completer<void>? compactGate;
  final List<int?> compactVersions = [];
  final List<SemanticCancelHandle> compactHandles = [];
  Completer<void>? searchGate;
  Completer<void>? warmUpGate;
  final List<String> calls = [];
  final List<SemanticOpenRequest> openRequests = [];
  final List<SemanticInstallRequest> installRequests = [];
  final List<SemanticCancelHandle> searchHandles = [];
  final List<SemanticSearchRequest> searchRequests = [];
  final List<String> endedSessions = [];

  @override
  Future<void> endResultSession(String id) async => endedSessions.add(id);

  /// התשובה לחיפוש; `null` = [emptyResponse].
  SemanticSearchResponse? response;

  /// למה החלק הסמנטי לא שירת את החיפושים הבאים; `null` = שירת.
  SemanticFailureKind? fallbackKind;

  @override
  Future<SemanticBackendStatus> status() async => statusValue;

  @override
  Future<SemanticVectorsSummary> vectorsInfo(String vectorsDir) async {
    final failure = vectorsInfoFailure;
    if (failure != null) throw failure;
    return vectors;
  }

  @override
  Future<SemanticInstallSummary> installVectors(
    SemanticInstallRequest request, {
    required SemanticCancelHandle cancel,
  }) async {
    calls.add('install');
    installRequests.add(request);
    if (installFailures.isNotEmpty) throw installFailures.removeAt(0);
    vectorsInfoFailure = null;
    final identity = SemanticModelIdentity.parse(request.modelIdentityJson);
    if (installResults.isNotEmpty) {
      final result = installResults.removeAt(0);
      vectors = SemanticVectorsSummary(
        present: true,
        modelFamilyId: identity.familyId,
        chunkingIdentity: identity.chunkingIdentity,
        identityDigest: installedIdentityDigest,
        libraryVersion: result.libraryVersion,
        libraryReleaseTag: 'v${result.libraryVersion}-20260930165019',
        needsCompaction: result.needsCompaction,
      );
      return result;
    }
    vectors = SemanticVectorsSummary(
      present: true,
      modelFamilyId: identity.familyId,
      chunkingIdentity: identity.chunkingIdentity,
      identityDigest: installedIdentityDigest,
      libraryVersion: 30,
      libraryReleaseTag: 'v30-20260930165019',
      segments: const [
        SemanticSegmentSummary(
          id: 'f834cebcb6f8c72ece8884c9ce42a936',
          kind: 'base',
          fromLibraryVersion: 0,
          toLibraryVersion: 30,
          sizeBytes: 10,
        ),
      ],
    );
    return const SemanticInstallSummary(
      kind: 'base',
      libraryVersion: 30,
      segments: 1,
      bytesOnDisk: 10,
      needsCompaction: false,
      alreadyApplied: false,
    );
  }

  @override
  Future<void> verifyVectors(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) async => calls.add('verify');

  @override
  Future<SemanticCoverageSummary> coverage(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) async => throw UnimplementedError();

  /// מה [coveredBooks] מחזיר; `null` = כשל.
  SemanticCoveredBooksSummary? coveredBooksValue;
  Completer<void>? coveredBooksGate;

  String? coveredBooksStampValue = 'vectors';

  @override
  Future<String?> coveredBooksStamp(String vectorsDir) async =>
      coveredBooksStampValue;

  @override
  Future<SemanticCoveredBooksSummary> coveredBooks(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) async {
    calls.add('coveredBooks');
    final answer = coveredBooksValue;
    final gate = coveredBooksGate;
    if (gate != null) await gate.future;
    if (cancel.isCancelled) {
      throw const SemanticFailure(SemanticFailureKind.cancelled);
    }
    return answer ??
        (throw const SemanticFailure(SemanticFailureKind.artifactMissing));
  }

  @override
  Future<SemanticBackendStatus> open(SemanticOpenRequest request) async {
    calls.add('open');
    openRequests.add(request);
    final failure = openFailure;
    if (failure != null) throw failure;
    return statusValue = const SemanticBackendStatus(
      state: SemanticBackendState.ready,
      rawState: 'ready',
    );
  }

  @override
  Future<void> compactVectors(
    String vectorsDir, {
    int? liveLibraryVersion,
    required SemanticCancelHandle cancel,
  }) async {
    calls.add('compact');
    compactVersions.add(liveLibraryVersion);
    compactHandles.add(cancel);
    final gate = compactGate;
    if (gate != null) {
      compactGate = null;
      await gate.future;
    }
    if (cancel.isCancelled) {
      throw const SemanticFailure(SemanticFailureKind.cancelled);
    }
    if (compactFailures.isNotEmpty) throw compactFailures.removeAt(0);
    vectors = SemanticVectorsSummary(
      present: vectors.present,
      modelFamilyId: vectors.modelFamilyId,
      identityDigest: vectors.identityDigest,
      libraryVersion: vectors.libraryVersion,
      libraryReleaseTag: vectors.libraryReleaseTag,
    );
  }

  /// כשלים למחיקות הבאות של הדור הקודם, לפי הסדר.
  final List<SemanticFailure> retireFailures = [];
  final List<String> retireDirs = [];
  final List<String> retiredDirs = [];
  Completer<void>? retireGate;
  SemanticCancelHandle? retireCancel;

  @override
  Future<bool> retirePreviousGeneration(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) async {
    calls.add('retire');
    retireDirs.add(vectorsDir);
    retireCancel = cancel;
    final gate = retireGate;
    if (gate != null) await gate.future;
    if (cancel.isCancelled) {
      throw const SemanticFailure(SemanticFailureKind.cancelled);
    }
    if (retireFailures.isNotEmpty) throw retireFailures.removeAt(0);
    if (vectors.recoveredFromPrevious) return false;
    retiredDirs.add(vectorsDir);
    return true;
  }

  @override
  Future<void> disable() async => calls.add('disable');

  @override
  Future<SemanticSearchOutcome> search(
    SemanticSearchRequest request, {
    required SemanticCancelHandle cancel,
    SemanticRankingConfig? ranking,
  }) async {
    calls.add('search:${request.query}');
    searchHandles.add(cancel);
    searchRequests.add(request);
    final gate = request.query == kSemanticWarmUpQuery
        ? warmUpGate
        : searchGate;
    if (gate != null) await gate.future;
    if (cancel.isCancelled) {
      throw const SemanticFailure(SemanticFailureKind.cancelled);
    }
    return SemanticSearchOutcome(
      response: response ?? emptyResponse(),
      fallbackKind: fallbackKind,
    );
  }

  final List<SemanticCancelHandle> highlightHandles = [];
  final List<SemanticHighlightTarget> highlightTargets = [];

  @override
  Future<List<SemanticPassageHighlight>> passageHighlights(
    String query,
    List<SemanticHighlightTarget> targets, {
    required SemanticCancelHandle cancel,
  }) async {
    calls.add('highlight:$query:${targets.length}');
    highlightTargets.addAll(targets);
    highlightHandles.add(cancel);
    final gate = searchGate;
    if (gate != null) await gate.future;
    if (cancel.isCancelled) {
      throw const SemanticFailure(SemanticFailureKind.cancelled);
    }
    return [
      for (final target in targets)
        SemanticPassageHighlight(
          filePath: target.filePath,
          id: target.id,
          snippetHtml: '<mark>$query</mark>',
          isHighlighted: true,
        ),
    ];
  }

  final List<SemanticNearestInput> nearestInputs = [];
  final List<SemanticCancelHandle> nearestHandles = [];

  /// התשובה ל-nearest; `null` = [emptyNearestResponse].
  SemanticNearestResponse? nearestResponse;
  SemanticFailure? nearestFailure;

  @override
  Future<SemanticNearestResponse> nearest(
    SemanticNearestInput input, {
    required SemanticCancelHandle cancel,
  }) async {
    calls.add('nearest:${input.points.length}');
    nearestInputs.add(input);
    nearestHandles.add(cancel);
    final gate = searchGate;
    if (gate != null) await gate.future;
    if (cancel.isCancelled) {
      throw const SemanticFailure(SemanticFailureKind.cancelled);
    }
    final failure = nearestFailure;
    if (failure != null) throw failure;
    return nearestResponse ?? emptyNearestResponse();
  }

  final List<({List<String> texts, bool asPassage})> embedRequests = [];
  final List<SemanticCancelHandle> embedHandles = [];
  Completer<void>? embedGate;
  SemanticEmbeddingBatch? embedResponse;
  SemanticFailure? embedFailure;

  @override
  Future<SemanticEmbeddingBatch> embed(
    List<String> texts, {
    required bool asPassage,
    required SemanticCancelHandle cancel,
  }) async {
    calls.add('embed:${texts.length}');
    embedRequests.add((texts: List.of(texts), asPassage: asPassage));
    embedHandles.add(cancel);
    await embedGate?.future;
    if (cancel.isCancelled) {
      throw const SemanticFailure(SemanticFailureKind.cancelled);
    }
    final failure = embedFailure;
    if (failure != null) throw failure;
    return embedResponse ??
        SemanticEmbeddingBatch(
          vectors: [
            for (var i = 0; i < texts.length; i++)
              Float32List(256)..[i % 256] = 1,
          ],
          asPassage: asPassage,
          modelFamilyId: kTestModelFamilyId,
          embeddingDim: 256,
          maxTokens: asPassage ? 512 : 256,
          generation: BigInt.from(vectors.generation),
          vectorsLibraryVersion: vectors.libraryVersion,
        );
  }

  final List<List<String>> tokenRequests = [];

  @override
  Future<SemanticQueryTokens> queryTokens(List<String> texts) async {
    calls.add('tokens:${texts.length}');
    tokenRequests.add(texts);
    return SemanticQueryTokens(
      counts: Uint32List.fromList([for (final text in texts) text.length + 2]),
      queryMaxTokens: 256,
      overheadTokens: 2,
    );
  }
}

SemanticNearestResponse emptyNearestResponse({
  List<SemanticNearestHit> hits = const [],
  List<SemanticNearestList> perPoint = const [],
}) => SemanticNearestResponse(
  hits: hits,
  perPoint: perPoint,
  generation: BigInt.from(3),
  vectorsLibraryVersion: 30,
  unresolved: 0,
  staleDropped: 0,
  truncated: false,
  embedMs: BigInt.one,
  scanMs: BigInt.two,
  resolveMs: BigInt.from(3),
  rescoreMs: BigInt.zero,
);

SemanticSearchResponse emptyResponse() => SemanticSearchResponse(
  results: const [],
  totalCount: 0,
  lexicalTotalCount: 0,
  countsAreExact: false,
  requestedMode: SemanticRetrievalMode.hybrid,
  executedMode: SemanticExecutedMode.hybrid,
  semanticAvailable: true,
  latencyMs: BigInt.zero,
  candidateWindowTruncated: false,
  truncated: false,
);

/// מאתר מזויף: מחזיר [release] כשהמשפחה שלו בין המועמדים (אחרת `null` = לא
/// פורסם), ורושם את הגרסאות.
class FakeLocator extends SemanticVectorsReleaseLocator {
  FakeLocator([this.release]);

  SemanticVectorsRelease? release;
  final List<int> lookups = [];
  final List<String?> tags = [];
  final List<List<SemanticVectorsCandidate>> candidates = [];

  @override
  Future<SemanticVectorsRelease?> findForLibraryVersion(
    int libraryVersion, {
    String? libraryTag,
    required List<SemanticVectorsCandidate> candidates,
  }) async {
    lookups.add(libraryVersion);
    tags.add(libraryTag);
    this.candidates.add(candidates);
    final found = release;
    return found != null && candidates.any((c) => c.family == found.family)
        ? found
        : null;
  }

  /// מה [findUnrecognizedVectorsTag] מחזיר.
  String? unrecognizedTag;

  @override
  Future<String?> findUnrecognizedVectorsTag(
    int libraryVersion,
    Iterable<String> knownPrefixes,
  ) async => unrecognizedTag;

  /// מה [findDeltaChain] מחזיר; `null` = ה-base.
  List<SemanticVectorsRelease>? chain;
  final List<({SemanticVectorsRelease target, int installedVersion})>
  chainLookups = [];

  @override
  Future<List<SemanticVectorsRelease>?> findDeltaChain({
    required SemanticVectorsRelease target,
    required int installedVersion,
  }) async {
    chainLookups.add((target: target, installedVersion: installedVersion));
    return chain;
  }
}

/// הורדה מזויפת שכותבת קובץ קטן ורושמת את הכתובות.
class FakeDownloads {
  final List<String> urls = [];
  Object? error;

  /// ההורדה הבאה ממתינה לו; [isCancelled] האחרון נשמר לבדיקה.
  Completer<void>? gate;
  bool Function()? lastIsCancelled;

  Future<void> call({
    required String url,
    required String destPath,
    required String resumeIdentity,
    int? expectedSize,
    String? expectedSha256,
    void Function(int received, int? total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    urls.add(url);
    lastIsCancelled = isCancelled;
    final pending = gate;
    if (pending != null) {
      gate = null;
      await pending.future;
    }
    if (isCancelled?.call() ?? false) throw const PatchDownloadCancelled();
    final failure = error;
    if (failure != null) throw failure;
    final size = expectedSize ?? 1;
    onProgress?.call(size ~/ 2, size);
    onProgress?.call(size, size);
    await File(destPath).create(recursive: true);
    await File(destPath).writeAsString('x');
  }
}

/// בונה מאגר מעל תיקייה זמנית ו-fakes.
SemanticSearchRepository buildRepository({
  required Directory root,
  FakeBackend? backend,
  FakeConsentStore? consent,
  FakeSettingsStore? settings,
  SemanticVectorsReleaseLocator? locator,
  SemanticFileDownloader? download,
  int? libraryVersion = 30,
  bool platformSupported = true,
  int freeBytes = -1,
  Future<DiskSpaceInfo> Function(String path)? diskSpace,
  Map<SemanticQuantization, SemanticModelRelease?>? modelReleases,
  Duration busyRetryDelay = const Duration(milliseconds: 20),
  Future<String> Function(SemanticVectorsFamily family)? identityLoader,
  String? Function()? onnxRuntimePath,
  Future<String> Function()? indexStamp,
}) {
  return SemanticSearchRepository(
    backend: backend ?? FakeBackend(),
    consent: () => consent ?? FakeConsentStore(),
    settings: settings ?? FakeSettingsStore(),
    paths: () async => SemanticPaths(p.join(root.path, 'otzaria')),
    identityLoader:
        identityLoader ?? ((family) async => bundledModelJson(family)),
    locator: locator ?? FakeLocator(),
    download: download ?? FakeDownloads().call,
    libraryVersion: () async => libraryVersion,
    onnxRuntimePath:
        onnxRuntimePath ?? () => '/app/onnxruntime/onnxruntime.dll',
    isPlatformSupported: () => platformSupported,
    diskSpace:
        diskSpace ??
        (_) async => DiskSpaceInfo(volumeId: 'C', freeBytes: freeBytes),
    modelReleases: modelReleases ?? testModelReleases,
    busyRetryDelay: busyRetryDelay,
    indexStamp: indexStamp ?? () async => 'index',
  );
}

/// ה-release האמיתי של int8, מכתובת בדיקה.
final Map<SemanticQuantization, SemanticModelRelease?> testModelReleases = {
  SemanticQuantization.int8: SemanticModelRelease(
    baseUrl: 'https://models.test/meivin',
    graph: kSemanticModelReleases[SemanticQuantization.int8]!.graph,
    tokenizer: kSemanticModelReleases[SemanticQuantization.int8]!.tokenizer,
    identity: kSemanticModelReleases[SemanticQuantization.int8]!.identity,
    license: kSemanticModelReleases[SemanticQuantization.int8]!.license,
  ),
  SemanticQuantization.fp32: null,
};

/// יוצר את קובצי המודל של [quantization] כאילו הורדו.
void installModelFiles(
  Directory root, [
  SemanticQuantization quantization = SemanticQuantization.int8,
]) {
  final paths = SemanticPaths(p.join(root.path, 'otzaria'));
  File(paths.modelFile(quantization)).createSync(recursive: true);
  File(paths.tokenizerFile).createSync(recursive: true);
  File(paths.licenseFile).createSync(recursive: true);
  File(paths.identityFile).writeAsStringSync(bundledModelJson());
  File(p.join(paths.modelDirectory, kSemanticOwnerMarker)).createSync();
}

const SemanticVectorsSummary installedV30 = SemanticVectorsSummary(
  present: true,
  modelFamilyId: kTestModelFamilyId,
  libraryVersion: 30,
  libraryReleaseTag: 'v30-20260930165019',
  segments: [
    SemanticSegmentSummary(
      id: 'f834cebcb6f8c72ece8884c9ce42a936',
      kind: 'base',
      fromLibraryVersion: 0,
      toLibraryVersion: 30,
      sizeBytes: 1779752972,
    ),
  ],
);

SemanticVectorsRelease releaseV30({
  int parts = 1,
  SemanticVectorsFamily family = SemanticVectorsFamily.anchor,
  String identityDigest = '',
  int? chunkingIdentity,
}) => SemanticVectorsRelease(
  libraryTag: 'v30-20260930165019',
  releaseTag: '${family.releaseTagPrefix}v30-20260930165019',
  toLibraryVersion: 30,
  kind: 'base',
  manifestJson: '{"kind":"base"}',
  publishedManifestSha256:
      '3dc43c8c9164753959a7aec16d25a8c3e93a04f9139d85f20a72a5ae91b5c5b2',
  files: [
    for (var i = 0; i < parts; i++)
      SemanticVectorsFile(
        name: parts == 1
            ? 'otzaria-vectors-0c3f95be-v30-base.oxv.zst'
            : 'otzaria-vectors-0c3f95be-v30-base.oxv.zst.part-00$i',
        downloadUrl: 'https://github.test/vectors/$i',
        size: 1,
        sha256: 'ab' * 32,
        assetId: '$i',
      ),
  ],
  segmentUncompressedSize: 10,
  identityDigest: identityDigest,
  chunkingIdentity: chunkingIdentity,
  family: family,
);

/// delta של משפחת החלונות מ-[from] אל [to], בגודל הורדה [size].
SemanticVectorsRelease deltaRelease(
  int from,
  int to, {
  String identityDigest = '',
  int? chunkingIdentity,
  int size = 1,
}) => SemanticVectorsRelease(
  libraryTag: 'v$to-20260930165019',
  releaseTag: 'vectors-qa491-windows-delta-v$to-20260930165019',
  toLibraryVersion: to,
  kind: 'delta',
  fromLibraryVersion: from,
  manifestJson: '{"kind":"delta","from":$from,"to":$to}',
  publishedManifestSha256: 'cd' * 32,
  files: [
    SemanticVectorsFile(
      name: 'otzaria-vectors-5d1e7a20-v$from-v$to.oxv.zst',
      downloadUrl: 'https://github.test/delta/$from-$to',
      size: size,
      sha256: 'ef' * 32,
      assetId: 'd$to',
    ),
  ],
  segmentUncompressedSize: 5,
  identityDigest: identityDigest,
  chunkingIdentity: chunkingIdentity,
  family: SemanticVectorsFamily.windows,
);

/// סט חלונות מותקן של [digest]: הסימון שלו ותיקייה שלנו.
void markInstalledWindowsSet(Directory root, String digest) {
  final paths = SemanticPaths(p.join(root.path, 'otzaria'));
  File(p.join(paths.vectorsDirectory, kSemanticWindowsIdentityFileName))
    ..createSync(recursive: true)
    ..writeAsStringSync(digest);
  File(p.join(paths.vectorsDirectory, kSemanticOwnerMarker)).createSync();
}
