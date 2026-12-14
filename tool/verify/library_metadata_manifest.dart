import 'dart:convert';
import 'dart:typed_data';

// ignore: avoid_relative_lib_imports
import '../../lib/update/signature/library_metadata.dart';
import '../release/generate_release_manifest.dart' show validateReleaseManifest;

Never _reject(String detail) => throw LibraryMetadataException(
  LibraryMetadataRejection.malformed,
  detail,
);

List<Map<String, Object?>> _installerSelection(
  List<Map<String, Object?>> components,
) {
  final profiled = components.any((component) {
    final compatibility = component['compatibility'] as Map;
    return compatibility.containsKey('modelProfileId') ||
        compatibility.containsKey('preferredForInstaller');
  });
  final byPlatform = <String, List<Map<String, Object?>>>{};
  for (final component in components) {
    final platform = component['platform'] ?? 'any';
    if (platform is! String || platform.isEmpty) {
      _reject('semantic components need a valid platform');
    }
    if (profiled) {
      final compatibility = component['compatibility'] as Map;
      final profile = compatibility['modelProfileId'];
      if (profile is! String ||
          profile.isEmpty ||
          compatibility['preferredForInstaller'] is! bool ||
          !const {'windows', 'linux', 'macos'}.contains(platform)) {
        _reject('profiled and legacy semantic components cannot be mixed');
      }
    }
    byPlatform.putIfAbsent(platform, () => []).add(component);
  }
  if (byPlatform.containsKey('any') && byPlatform.length > 1) {
    _reject('generic and platform-specific semantic components overlap');
  }
  final selected = <Map<String, Object?>>[];
  for (final rows in byPlatform.values) {
    final candidates = profiled
        ? rows
              .where(
                (row) =>
                    (row['compatibility'] as Map)['preferredForInstaller'] ==
                    true,
              )
              .toList()
        : rows;
    final models = candidates
        .where((row) => row['type'] == 'semantic-model')
        .toList();
    final vectors = candidates
        .where((row) => row['type'] == 'semantic-vectors')
        .toList();
    if (models.length != 1 ||
        vectors.length > 1 ||
        (profiled && vectors.length != 1)) {
      _reject(
        'each platform needs one unambiguous installer model and vectors pair',
      );
    }
    final model = models.single;
    final modelDepends = model['dependsOn'];
    if (modelDepends is! List || modelDepends.isNotEmpty) {
      _reject('an installer model cannot depend on an alternative component');
    }
    if (vectors.isEmpty) {
      if (model['partOf'] != null) {
        _reject('a standalone model cannot be a missing component part');
      }
    } else {
      final vector = vectors.single;
      final vectorDepends = vector['dependsOn'];
      if (vectorDepends is! List ||
          vectorDepends.length != 1 ||
          vectorDepends.single != model['id'] ||
          model['partOf'] != vector['id'] ||
          vector['partOf'] != null) {
        _reject(
          'installer model and vectors must refer to each other within their pair',
        );
      }
      final modelCompatibility = model['compatibility'] as Map;
      final vectorCompatibility = vector['compatibility'] as Map;
      if (profiled &&
          (modelCompatibility['modelProfileId'] !=
                  vectorCompatibility['modelProfileId'] ||
              modelCompatibility['modelFamilyId'] is! String ||
              (modelCompatibility['modelFamilyId'] as String).isEmpty ||
              modelCompatibility['modelFamilyId'] !=
                  vectorCompatibility['modelFamilyId'])) {
        _reject(
          'the preferred model and vectors belong to different profiles or model families',
        );
      }
    }
    selected.addAll(candidates);
  }
  return selected;
}

/// משלים רק רכיבים משתנים שתואמים למסד שנארז בגרסה הקבועה.
Uint8List libraryMetadataManifest(
  Uint8List permanent,
  LibraryMetadataVerdict verdict,
) {
  final document = verdict.document;
  if (!verdict.allowAutomaticUpdate || document == null) {
    throw LibraryMetadataException(
      LibraryMetadataRejection.malformed,
      'only fresh online metadata may select download components',
    );
  }
  Never reject(String detail) => throw LibraryMetadataException(
    LibraryMetadataRejection.malformed,
    detail,
  );
  final decoded = jsonDecode(utf8.decode(permanent));
  if (decoded is! Map<String, dynamic> ||
      decoded['releaseTag'] != document.appReleaseTag ||
      sha256Hex(permanent) != document.permanentManifestDigest) {
    reject('the permanent manifest is not the verified application release');
  }
  final manifest = decoded;
  final permanentErrors = validateReleaseManifest(manifest);
  if (permanentErrors.isNotEmpty) reject(permanentErrors.join('; '));
  if (manifest['libraryReleaseTag'] != document.libraryReleaseTag) {
    reject('metadata cannot replace the packaged database');
  }
  final original = manifest['components'];
  if (original is! List) reject('the permanent manifest has no components');
  const types = {'semantic-model', 'semantic-vectors'};
  for (final component in document.components) {
    final compatibility = component['compatibility'];
    if (!types.contains(component['type']) ||
        compatibility is! Map ||
        compatibility['libraryReleaseTag'] != document.libraryReleaseTag) {
      reject('metadata components must match the packaged library');
    }
  }
  final updated = {
    ...manifest,
    'components': [
      for (final component in original)
        if (component is Map && !types.contains(component['type'])) component,
      ..._installerSelection(document.components),
    ],
  };
  final errors = validateReleaseManifest(updated);
  if (errors.isNotEmpty) reject(errors.join('; '));
  return Uint8List.fromList(utf8.encode('${jsonEncode(updated)}\n'));
}
