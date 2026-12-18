import 'package:otzaria/library_update/mirror/mirror_companion_gate.dart';
import 'package:otzaria/library_update/mirror/mirror_semantic_vectors.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:otzaria/semantic_search/repository/semantic_mirror_source.dart';
import 'package:otzaria/semantic_search/repository/semantic_search_repository.dart';
import 'package:otzaria/semantic_search/repository/semantic_settings_store.dart';

/// עדכון החיפוש הסמנטי של [SemanticSearchRepository] מכונן המראה. המאגר נוצר
/// רק כשהחיפוש החכם הופעל, כדי שעדכון מהכונן לא ייצור אותו סתם.
class SemanticSearchMirrorVectors implements MirrorSemanticVectors {
  SemanticSearchMirrorVectors(
    this._source, {
    SemanticSearchRepository Function()? repository,
    bool Function()? dataEnabled,
  }) : _repository = repository ?? (() => SemanticSearchRepository.instance),
       _dataEnabled =
           dataEnabled ??
           (() => const SettingsSemanticSettingsStore().dataEnabled);

  final SemanticMirrorSource _source;
  final SemanticSearchRepository Function() _repository;
  final bool Function() _dataEnabled;

  @override
  Future<CompanionMarker?> offer() async {
    if (!_dataEnabled()) return null;
    final release = await _repository().mirrorVectorsOffer(_source);
    return release == null
        ? null
        : CompanionMarker(
            tag: release.releaseTag,
            digest: release.publishedManifestSha256,
          );
  }

  @override
  CompanionSemanticVectorsRun get update => _update;

  Future<bool> _update({
    CompanionAssetStatusCallback? onStatus,
    void Function(int received, int? total)? onDownloadProgress,
    required bool Function() isCancelled,
  }) => _repository().updateVectorsFromMirror(
    source: _source,
    onStatus: onStatus,
    onProgress: onDownloadProgress,
    isCancelled: isCancelled,
  );
}
