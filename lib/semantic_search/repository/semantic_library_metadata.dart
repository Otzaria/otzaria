import 'dart:io';

import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/models/semantic_model_release.dart';
import 'package:otzaria/semantic_search/models/semantic_vectors_family.dart';
import 'package:otzaria/semantic_search/models/semantic_vectors_release.dart';
import 'package:otzaria/semantic_search/repository/semantic_release_locator.dart';
import 'package:otzaria/semantic_search/repository/semantic_staged_import.dart';
import 'package:otzaria/update/library_metadata_check.dart';
import 'package:otzaria/update/signature/library_metadata.dart';
import 'package:otzaria/update/signature/release_verification.dart';

typedef SemanticLibraryTagResolver = Future<String?> Function(
  int version, {
  String? libraryTag,
});

/// נתונים חתומים נשלפים רק מתוך עבודת הורדה שהמשתמש התיר.
class SemanticLibraryMetadataClient {
  SemanticLibraryMetadataClient({
    LibraryMetadataCheck? check,
    SemanticLibraryTagResolver? resolveLibraryTag,
    ReleaseAssetFetch? fetchAsset,
    String? platform,
  }) : check = check ?? productionLibraryMetadataCheck(),
       _resolveLibraryTag =
           resolveLibraryTag ??
           SemanticVectorsReleaseLocator().resolveLibraryTag,
       _fetch =
           fetchAsset ??
           ((url, maxBytes) => fetchSmallFile(url, maxBytes: maxBytes)),
       platform = platform ?? Platform.operatingSystem;

  final LibraryMetadataCheck check;
  final SemanticLibraryTagResolver _resolveLibraryTag;
  final ReleaseAssetFetch _fetch;
  final String platform;
  bool get enabled => check.enabled;

  Future<SemanticLibraryMetadata> load(
    int libraryVersion, {
    required String modelFamilyId,
    String? libraryTag,
  }) async {
    if (!enabled || check.minimumSequence < 1) {
      throw _unverified('library metadata is not configured');
    }
    final tag = await _resolveLibraryTag(
      libraryVersion,
      libraryTag: libraryTag,
    );
    if (tag == null ||
        SemanticVectorsReleaseLocator.versionOfTag(tag) != libraryVersion) {
      throw _unverified('the installed library release is unknown');
    }
    final outcome = await check.run(libraryTag: tag);
    final verdict = outcome.verdict;
    if (verdict == null || !verdict.allowAutomaticUpdate) {
      throw _unverified('library metadata rejected: ${outcome.fallbackReason}');
    }
    return SemanticLibraryMetadata.fromVerified(
      verdict,
      libraryVersion: libraryVersion,
      modelFamilyId: modelFamilyId,
      platform: platform,
      fetchAsset: _fetch,
    );
  }
}

/// בוחר כתובות ו-hashes רק מהרכיבים שאומתו עבור הספרייה המותקנת.
class SemanticLibraryMetadata {
  SemanticLibraryMetadata._(
    this.document,
    this.libraryVersion,
    this._model,
    this._vectors,
    this._modelFamilyId,
    this._manifestDigest,
    this._fetch,
  );

  factory SemanticLibraryMetadata.fromVerified(
    LibraryMetadataVerdict verdict, {
    required int libraryVersion,
    required String modelFamilyId,
    required String platform,
    required ReleaseAssetFetch fetchAsset,
  }) {
    final document = verdict.document;
    if (!verdict.allowAutomaticUpdate ||
        document == null ||
        SemanticVectorsReleaseLocator.versionOfTag(
              document.libraryReleaseTag,
            ) !=
            libraryVersion) {
      throw _unverified('metadata does not match the installed library');
    }
    Map<String, Object?>? model;
    Map<String, Object?>? vectors;
    for (final component in document.components) {
      if (!const {
        'semantic-model',
        'semantic-vectors',
      }.contains(component['type'])) {
        throw _unverified('unsupported metadata component');
      }
      if (component['platform'] != platform) continue;
      final compatibility = component['compatibility'];
      if (compatibility is! Map ||
          compatibility['libraryReleaseTag'] != document.libraryReleaseTag) {
        throw _unverified('component library binding is missing');
      }
      if (compatibility['modelFamilyId'] != modelFamilyId) continue;
      if (component['type'] == 'semantic-model') {
        if (model != null) throw _unverified('duplicate model component');
        model = component;
      } else {
        if (vectors != null) throw _unverified('duplicate vectors component');
        vectors = component;
      }
    }
    final modelFiles = _assets(model);
    final vectorFiles = _assets(vectors);
    if ((model == null) != (vectors == null)) {
      throw _unverified('incomplete semantic component pair');
    }
    if (model != null && vectors != null) {
      final modelCompatibility = model['compatibility'] as Map;
      final vectorCompatibility = vectors['compatibility'] as Map;
      final profile = modelCompatibility['modelProfileId'];
      if (profile != vectorCompatibility['modelProfileId'] ||
          (profile != null &&
              (profile is! String ||
                  !RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$')
                      .hasMatch(profile) ||
                  model['partOf'] != vectors['id'] ||
                  vectors['dependsOn'] is! List ||
                  (vectors['dependsOn'] as List).length != 1 ||
                  (vectors['dependsOn'] as List).single != model['id']))) {
        throw _unverified('semantic profile dependencies do not match');
      }
      if (vectorCompatibility['libraryVersion'] != libraryVersion ||
          modelCompatibility['modelFamilyId'] is! String ||
          vectorCompatibility['vectorsManifestSha256'] is! String ||
          !RegExp(
            r'^[0-9a-f]{64}$',
          ).hasMatch(vectorCompatibility['vectorsManifestSha256'] as String) ||
          modelCompatibility['modelFamilyId'] !=
              vectorCompatibility['modelFamilyId']) {
        throw _unverified('model and vectors are incompatible');
      }
    }
    return SemanticLibraryMetadata._(
      document,
      libraryVersion,
      modelFiles,
      vectorFiles,
      model == null
          ? null
          : (model['compatibility'] as Map)['modelFamilyId'] as String,
      vectors == null
          ? null
          : (vectors['compatibility'] as Map)['vectorsManifestSha256']
                as String?,
      fetchAsset,
    );
  }

  final LibraryMetadataDocument document;
  final int libraryVersion;
  final Map<String, _MetadataAsset> _model;
  final Map<String, _MetadataAsset> _vectors;
  final String? _modelFamilyId;
  String? get modelFamilyId => _modelFamilyId;
  final String? _manifestDigest;
  final ReleaseAssetFetch _fetch;

  /// הזהות המצורפת באפליקציה נשארת קובעת; ה-ledger בוחר מקור לאותם בתים.
  String modelUrl(SemanticModelFile file) {
    final asset = _model[file.name];
    if (asset == null ||
        asset.size != file.size ||
        asset.sha256 != file.sha256) {
      throw _unverified('model file ${file.name} is not authorized');
    }
    return asset.url.toString();
  }

  void validateModel(SemanticModelRelease model) {
    for (final file in [
      model.graph,
      model.tokenizer,
      model.identity,
      model.license,
      if (model.notice != null) model.notice!,
    ]) {
      modelUrl(_model.containsKey(file.name) ? file : file.zipped ?? file);
    }
  }

  Future<SemanticVectorsRelease?> vectors(
    List<SemanticVectorsCandidate> candidates,
  ) async {
    if (_vectors.isEmpty) return null;
    final manifests = _vectors.values
        .where((asset) => asset.name.endsWith('-base.manifest.json'))
        .toList();
    if (manifests.length != 1) {
      throw _unverified('expected one signed base vectors manifest');
    }
    final manifest = manifests.single;
    if (manifest.sha256 != _manifestDigest || manifest.size > 4 * 1024 * 1024) {
      throw _unverified('vectors manifest exceeds the size limit');
    }
    final bytes = await _fetch(manifest.url, manifest.size);
    if (bytes.length != manifest.size || sha256Hex(bytes) != manifest.sha256) {
      throw _unverified('vectors manifest differs from signed metadata');
    }
    final parsed = SemanticStagedImport.parseStagedManifest(
      bytes,
      libraryVersion,
      candidates,
    );
    if (parsed == null ||
        parsed.libraryTag != document.libraryReleaseTag ||
        parsed.releaseTag != manifest.releaseTag ||
        parsed.modelFamilyId != _modelFamilyId ||
        parsed.segmentUncompressedSize < 0 ||
        parsed.files.isEmpty) {
      throw _unverified(
        'signed vectors are incompatible with this application',
      );
    }
    final seen = <String>{manifest.name};
    final files = <SemanticVectorsFile>[];
    for (final file in parsed.files) {
      final asset = _vectors[file.name];
      if (asset == null ||
          !seen.add(file.name) ||
          asset.size != file.size ||
          asset.sha256 != file.sha256 ||
          asset.releaseTag != manifest.releaseTag ||
          asset.repository != manifest.repository) {
        throw _unverified('vectors payload does not match its signed manifest');
      }
      files.add(
        SemanticVectorsFile(
          name: asset.name,
          downloadUrl: asset.url.toString(),
          size: asset.size,
          sha256: asset.sha256,
          assetId: 'ledger:${document.sequence}:${asset.sha256}',
        ),
      );
    }
    if (seen.length != _vectors.length) {
      throw _unverified('unexpected asset in the vectors component');
    }
    return SemanticVectorsRelease(
      libraryTag: parsed.libraryTag,
      releaseTag: parsed.releaseTag,
      toLibraryVersion: parsed.toLibraryVersion,
      kind: parsed.kind,
      manifestJson: parsed.manifestJson,
      publishedManifestSha256: manifest.sha256,
      files: files,
      segmentUncompressedSize: parsed.segmentUncompressedSize,
      identityDigest: parsed.identityDigest,
      modelFamilyId: parsed.modelFamilyId,
      chunkingIdentity: parsed.chunkingIdentity,
      family: parsed.family,
    );
  }

  static Map<String, _MetadataAsset> _assets(Map<String, Object?>? component) {
    if (component == null) return {};
    final raw = component['assets'];
    if (raw is! List || raw.isEmpty) {
      throw _unverified('component has no assets');
    }
    final result = <String, _MetadataAsset>{};
    var total = 0;
    for (final entry in raw) {
      final asset = _MetadataAsset.parse(entry);
      if (result.containsKey(asset.name)) {
        throw _unverified('duplicate component asset');
      }
      result[asset.name] = asset;
      total += asset.size;
    }
    if (component['downloadSize'] != total) {
      throw _unverified('component size does not match its assets');
    }
    return result;
  }
}

class _MetadataAsset {
  const _MetadataAsset(
    this.repository,
    this.releaseTag,
    this.name,
    this.size,
    this.sha256,
  );
  factory _MetadataAsset.parse(Object? raw) {
    if (raw is! Map ||
        raw['kind'] != 'single' ||
        raw['repository'] is! String ||
        !RegExp(r'^Otzaria/[A-Za-z0-9._-]+$')
            .hasMatch(raw['repository'] as String) ||
        raw['releaseTag'] is! String ||
        !RegExp(r'^[A-Za-z0-9._+-]{1,128}$')
            .hasMatch(raw['releaseTag'] as String) ||
        raw['name'] is! String ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9._+-]{0,254}$')
            .hasMatch(raw['name'] as String) ||
        raw['size'] is! int ||
        (raw['size'] as int) < 0 ||
        (raw['size'] as int) > kMaxLibraryMetadataSequence ||
        raw['sha256'] is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(raw['sha256'] as String)) {
      throw _unverified('invalid signed asset descriptor');
    }
    return _MetadataAsset(
      raw['repository'] as String,
      raw['releaseTag'] as String,
      raw['name'] as String,
      raw['size'] as int,
      raw['sha256'] as String,
    );
  }
  final String repository;
  final String releaseTag;
  final String name;
  final int size;
  final String sha256;
  Uri get url => Uri.parse(
    'https://github.com/$repository/releases/download/'
    '${Uri.encodeComponent(releaseTag)}/${Uri.encodeComponent(name)}',
  );
}

SemanticFailure _unverified(String detail) =>
    SemanticFailure(SemanticFailureKind.releaseUnverified, detail);
