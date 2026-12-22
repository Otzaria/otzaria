// seforim-engine branch: the semantic vector set is installed and verified by
// the KleiKodesh engine (seforim_search `installVectorSegment` / `verifyOxv`,
// a port of the sidecar's install_package). Release lookup, download and the
// delta chain stay with the app's own code; these helpers only run the two
// calls on the downloaded, expanded segment / the installed set, for
// [SeforimSemanticBackend].
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_search/seforim_search.dart'
    show
        SearchCancelToken,
        SearchCancelledException,
        SeforimEngineException,
        installVectorSegment,
        vectorInstallErrorKind,
        verifyOxv;

/// The vector set install / verify of the seforim engine.
abstract final class SeforimVectorInstall {
  /// Installs one downloaded segment into [SemanticInstallRequest.vectorsDir].
  static Future<SemanticInstallSummary> install(
    SemanticInstallRequest request, {
    required SemanticCancelHandle cancel,
  }) => withToken(cancel, (token) async {
    final address = token.address;
    final r = await Isolate.run(
      () => installVectorSegment(
        request.vectorsDir,
        request.segmentPath,
        request.manifestJson,
        publishedManifestSha256: request.publishedManifestSha256,
        expectedModelJson: request.modelIdentityJson,
        cancelAddress: address,
      ),
    );
    return SemanticInstallSummary(
      kind: r.kind,
      libraryVersion: r.libraryVersion,
      segments: r.segments,
      bytesOnDisk: r.bytesOnDisk,
      needsCompaction: r.needsCompaction,
      alreadyApplied: r.alreadyApplied,
    );
  });

  /// Verifies every segment of the installed generation.
  static Future<void> verify(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) => withToken(cancel, (token) async {
    final address = token.address;
    for (final (file, manifest) in currentSegments(vectorsDir)) {
      await Isolate.run(
        () => verifyOxv(file, manifestJson: manifest, cancelAddress: address),
      );
    }
  });

  /// The installed generation's segments and their manifests (CURRENT ->
  /// set.json -> `segments/<id>.oxv` + `<id>.package.json`).
  static List<(String, String?)> currentSegments(String dir) {
    final pointer = File(p.join(dir, 'CURRENT'));
    if (!pointer.existsSync()) {
      // As the sidecar: no pointer = nothing installed; an unreadable set = damage.
      throw SemanticFailure(
        File(p.join(dir, 'PREVIOUS')).existsSync()
            ? SemanticFailureKind.artifactCorrupt
            : SemanticFailureKind.artifactMissing,
        'no installed vector set',
      );
    }
    final Map<String, dynamic> set;
    try {
      final cur = jsonDecode(pointer.readAsStringSync()) as Map<String, dynamic>;
      set =
          jsonDecode(File(p.join(dir, cur['set'] as String)).readAsStringSync())
              as Map<String, dynamic>;
    } on Object catch (e) {
      throw SemanticFailure(SemanticFailureKind.artifactCorrupt, '$e');
    }
    return [
      for (final s in (set['segments'] as List).cast<Map<String, dynamic>>())
        (
          p.join(dir, s['file'] as String),
          _readOrNull(p.join(dir, 'segments', '${s['id']}.package.json')),
        ),
    ];
  }

  static String? _readOrNull(String path) {
    final f = File(path);
    return f.existsSync() ? f.readAsStringSync() : null;
  }

  /// Runs [body] with a native cancel token fed by [cancel]; engine errors
  /// become [SemanticFailure]s.
  static Future<T> withToken<T>(
    SemanticCancelHandle cancel,
    Future<T> Function(SearchCancelToken token) body,
  ) async {
    if (cancel.isCancelled) {
      throw const SemanticFailure(SemanticFailureKind.cancelled);
    }
    final token = SearchCancelToken();
    final remove = cancel.onCancel(token.cancel);
    try {
      return await body(token);
    } on SearchCancelledException {
      throw const SemanticFailure(SemanticFailureKind.cancelled);
    } on SeforimEngineException catch (e) {
      throw SemanticFailure(failureKindOf(e), e.message);
    } on StateError catch (e) {
      throw SemanticFailure(SemanticFailureKind.internal, e.message);
    } on ArgumentError catch (e) {
      throw SemanticFailure(SemanticFailureKind.internal, '$e');
    } finally {
      remove();
    }
  }

  /// The engine's install error kind as the app's, as Otzaria's former search engine's
  /// `semantic_errors.rs` maps the sidecar's errors (`artifact_kind`).
  static SemanticFailureKind failureKindOf(SeforimEngineException e) =>
      switch (vectorInstallErrorKind(e)) {
        'corrupt' => SemanticFailureKind.artifactCorrupt,
        'missing' => SemanticFailureKind.artifactMissing,
        'incompatible' => SemanticFailureKind.artifactIncompatible,
        'not_published' => SemanticFailureKind.artifactNotPublished,
        'busy' => SemanticFailureKind.vectorsBusy,
        'no_space' => SemanticFailureKind.insufficientDiskSpace,
        'invalid' => SemanticFailureKind.invalidInput,
        _ => SemanticFailureKind.internal,
      };
}
