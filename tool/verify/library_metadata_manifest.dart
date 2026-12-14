import 'dart:convert';
import 'dart:typed_data';

// ignore: avoid_relative_lib_imports
import '../../lib/update/signature/library_metadata.dart';
import '../release/generate_release_manifest.dart' show validateReleaseManifest;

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
      ...document.components,
    ],
  };
  final errors = validateReleaseManifest(updated);
  if (errors.isNotEmpty) reject(errors.join('; '));
  return Uint8List.fromList(utf8.encode('${jsonEncode(updated)}\n'));
}
