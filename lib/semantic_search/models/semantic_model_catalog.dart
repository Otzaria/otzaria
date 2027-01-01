import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'semantic_model_identity.dart';
import 'semantic_model_release.dart';
import 'semantic_paths.dart';
import 'semantic_vectors_family.dart';

/// Where a model may be downloaded from. The second is archived, and named by
/// catalogues already cached on users' machines.
const _modelRepositories = {
  'Otzaria/SeforimSemanticSearch',
  'Otzaria/otzaria-semantic-search',
};

/// Metadata from Otzaria's reviewed catalogue. It never supplies executable code.
class SemanticCatalogProfile {
  SemanticCatalogProfile({
    required this.id,
    required this.label,
    required this.identity,
    required this.release,
  });

  final String id;
  final String label;
  final SemanticModelIdentity identity;
  final SemanticModelRelease release;
  String get folder => '$kSemanticCatalogFolderPrefix$id';
  SemanticVectorsFamily get family => release.family!;

  factory SemanticCatalogProfile.parse(Map<String, dynamic> json) {
    final id = _slug(json['id']);
    final label = json['label'];
    final raw = json['identityJson'];
    if (label is! String ||
        label.isEmpty ||
        label.length > 120 ||
        raw is! String ||
        raw.length > 16384) {
      throw const FormatException('Invalid catalogue profile');
    }
    final identity = SemanticModelIdentity.parse(raw);
    final queryPackage = _supportedQueryPackage(identity, raw);
    final prefix = json['vectorReleasePrefix'];
    if (prefix is! String ||
        !RegExp(r'^vectors-[a-z0-9][a-z0-9-]*-$').hasMatch(prefix)) {
      throw const FormatException('Invalid vectors release prefix');
    }
    final baseUrl = json['baseUrl'];
    _checkArtifactOrigin(baseUrl);
    final graph = _catalogFile(json['graph']);
    final tokenizer = _catalogFile(json['tokenizer']);
    final identityFile = _catalogFile(json['identity']);
    final license = _catalogFile(json['license']);
    final notice = json['notice'] == null ? null : _catalogFile(json['notice']);
    final modelFiles = [graph, tokenizer]
      ..sort((a, b) => a.name.compareTo(b.name));
    final packageManifest = [
      'otzaria-onnx-package-v1\n',
      for (final file in modelFiles)
        '${file.name}\t${file.size}\t${file.sha256}\n',
    ].join();
    if (!graph.name.endsWith('.onnx') ||
        sha256.convert(utf8.encode(packageManifest)).toString() !=
            queryPackage.checksum ||
        tokenizer.name != 'tokenizer.json' ||
        identityFile.name != 'model.json' ||
        identityFile.size != utf8.encode(raw).length ||
        identityFile.sha256 != sha256.convert(utf8.encode(raw)).toString() ||
        tokenizer.sha256 != identity.tokenizerChecksum ||
        {
              graph.name,
              tokenizer.name,
              identityFile.name,
              license.name,
              if (notice != null) notice.name,
            }.length !=
            (notice == null ? 4 : 5)) {
      throw const FormatException(
        'Catalogue files disagree with model identity',
      );
    }
    return SemanticCatalogProfile(
      id: id,
      label: label,
      identity: identity,
      release: SemanticModelRelease(
        baseUrl: baseUrl as String,
        family: SemanticVectorsFamily.catalog(
          id: id,
          identityJson: raw,
          releaseTagPrefix: prefix,
        ),
        graph: graph,
        tokenizer: tokenizer,
        identity: identityFile,
        license: license,
        notice: notice,
      ),
    );
  }

  /// The model must be new to the app and follow a text recipe that this
  /// version knows. Returns the int8 query package.
  static SemanticQueryPackage _supportedQueryPackage(
    SemanticModelIdentity identity,
    String raw,
  ) {
    const bundledFamilies = {
      'otzaria/Meivin-Embed-QA491-native256',
      kCompactPardesModelFamilyId,
      'ArieLLL123/judaic-semantic-round2-onnx-zayit@1ec8dc68888bcea774ae9f735b2fe7cd9dc7f3ca',
    };
    if (bundledFamilies.contains(identity.familyId)) {
      throw const FormatException(
        'Catalogue profile must use a new model family',
      );
    }
    final parsedIdentity = jsonDecode(raw) as Map<String, dynamic>;
    // A new text algorithm still needs a software update. Never reinterpret it.
    const knownRecipes = {
      320260894818558297: (1, 2),
      2685558872390372738: (1, 2),
      -5112591541559345004: (2, 3),
      -5976147488481617769: (1, 4),
      5649720201833056504: (4, 3),
    };
    final recipe = knownRecipes[identity.chunkingIdentity];
    final queryPackage = identity.packageFor(SemanticQuantization.int8);
    if (recipe == null ||
        parsedIdentity['normalization_version'] != recipe.$1 ||
        parsedIdentity['embedding_text_version'] != recipe.$2 ||
        identity.embeddingDim < 1 ||
        identity.embeddingDim > 4096 ||
        parsedIdentity['max_tokens'] != 512 ||
        parsedIdentity['query_max_tokens'] != 128 ||
        parsedIdentity['pooling'] != 'in-graph' ||
        queryPackage == null) {
      throw const FormatException('Unsupported catalogue model contract');
    }
    return queryPackage;
  }

  static void _checkArtifactOrigin(Object? baseUrl) {
    final uri = baseUrl is String ? Uri.tryParse(baseUrl) : null;
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host != 'github.com' ||
        uri.port != 443 ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.userInfo.isNotEmpty ||
        uri.pathSegments.length != 5 ||
        !_modelRepositories.contains(uri.pathSegments.take(2).join('/')) ||
        uri.pathSegments[2] != 'releases' ||
        uri.pathSegments[3] != 'download' ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.+-]{0,127}$')
            .hasMatch(uri.pathSegments.last) ||
        uri.pathSegments.last.contains('..') ||
        uri.pathSegments.last == 'latest') {
      throw const FormatException('Untrusted catalogue artifact origin');
    }
  }

  static SemanticModelFile _catalogFile(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Missing catalogue file');
    }
    final name = value['name'];
    final size = value['size'];
    final hash = value['sha256'];
    if (name is! String ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$').hasMatch(name) ||
        name.contains('..') ||
        size is! int ||
        size < 1 ||
        size > 2000000000 ||
        hash is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(hash)) {
      throw const FormatException('Invalid catalogue file');
    }
    return SemanticModelFile(name: name, size: size, sha256: hash);
  }
}

class SemanticModelCatalog {
  SemanticModelCatalog({
    required this.revision,
    required this.recommended,
    required this.profiles,
    required this.replaceLegacySelection,
    required this.rawJson,
  });
  final int revision;
  final String? recommended;
  final Map<String, SemanticCatalogProfile> profiles;
  final bool replaceLegacySelection;
  final String rawJson;
  SemanticCatalogProfile? get preferred => profiles[recommended];

  factory SemanticModelCatalog.parse(String raw) {
    if (utf8.encode(raw).length > 262144) {
      throw const FormatException('Catalogue too large');
    }
    final json = jsonDecode(raw);
    if (json is! Map<String, dynamic> ||
        json['schemaVersion'] != 1 ||
        json['revision'] is! int ||
        (json['revision'] as int) < 1 ||
        json['profiles'] is! List ||
        (json['profiles'] as List).length > 16 ||
        (json['replaceLegacySelection'] != null &&
            json['replaceLegacySelection'] is! bool)) {
      throw const FormatException('Invalid catalogue');
    }
    final profiles = <String, SemanticCatalogProfile>{};
    final families = <String>{};
    for (final item in json['profiles'] as List) {
      if (item is! Map<String, dynamic>) {
        throw const FormatException('Invalid catalogue profile');
      }
      final profile = SemanticCatalogProfile.parse(item);
      if (profiles.containsKey(profile.id) ||
          !families.add(profile.identity.familyId)) {
        throw const FormatException('Duplicate catalogue profile');
      }
      profiles[profile.id] = profile;
    }
    final preferred = json['recommended'];
    if (preferred != null &&
        (preferred is! String || !profiles.containsKey(preferred))) {
      throw const FormatException('Unknown recommended profile');
    }
    return SemanticModelCatalog(
      revision: json['revision'] as int,
      recommended: preferred as String?,
      profiles: profiles,
      replaceLegacySelection: json['replaceLegacySelection'] == true,
      rawJson: raw,
    );
  }
}

String _slug(Object? value) {
  if (value is! String ||
      !RegExp(r'^[a-z0-9][a-z0-9-]{0,63}$').hasMatch(value)) {
    throw const FormatException('Invalid catalogue ID');
  }
  return value;
}
