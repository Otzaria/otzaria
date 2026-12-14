import 'dart:convert';
import 'dart:io';

import 'generate_release_manifest.dart';

/// מוסיף רק אינדקס רשות למסד שנארז, בלי לשנות רכיבים שכבר פורסמו.
Map<String, Object?> appendLibraryIndex(
  Map<String, Object?> original,
  Directory directory, {
  Map<String, MeasuredAsset> measuredAssets = const {},
}) {
  final errors = validateReleaseManifest(original);
  if (errors.isNotEmpty) throw FormatException(errors.join('\n'));
  final components = (original['components'] as List)
      .map((c) => Map<String, Object?>.from(c as Map))
      .toList();
  if (components.any((c) => c['id'] == 'library-index')) {
    throw const FormatException('A published index component is immutable');
  }
  final capability =
      (original['installerCapabilities'] as Map?)?['deferredLibraryIndex'];
  final installers = capability is Map ? capability['installers'] : null;
  if (capability is! Map ||
      capability['schemaVersion'] != 1 ||
      installers is! List ||
      installers.isEmpty) {
    throw const FormatException(
      'Published installers do not support a deferred index',
    );
  }
  final provenance = jsonDecode(
    File('${directory.path}/otzaria-library-index.provenance.json')
        .readAsStringSync(),
  ) as Map;
  if (provenance['libraryReleaseTag'] != original['libraryReleaseTag'] ||
      provenance['seforimDbZstSha256'] != original['libraryDbSha256']) {
    throw const FormatException(
      'The index belongs to another packaged database',
    );
  }
  final generated = buildReleaseManifest(
    releaseTag: original['releaseTag'] as String,
    releaseVersion: original['releaseVersion'] as String,
    directory: directory,
    specs: kKnownComponents.where((c) => c.id == 'library-index').toList(),
    externalComponents: components,
    measuredAssets: measuredAssets,
  );
  final index = (generated['components'] as List)
      .cast<Map<String, Object?>>()
      .singleWhere((c) => c['id'] == 'library-index');
  index['installedBy'] = (index['installedBy'] as List)
      .where((id) => installers.contains(id) || id == 'otzaria-android')
      .toList();
  final position = components.indexWhere(
    (c) => (c['installOrder'] as int) > (index['installOrder'] as int),
  );
  components.insert(position < 0 ? components.length : position, index);
  final result = <String, Object?>{...original, 'components': components};
  final problems = validateReleaseManifest(result);
  if (problems.isNotEmpty) throw FormatException(problems.join('\n'));
  return result;
}

void main(List<String> args) {
  if (args.length != 4) {
    throw const FormatException(
      'usage: refresh_library_index_manifest.dart <manifest> <index-dir> <assets-json> <output>',
    );
  }
  final original = Map<String, Object?>.from(
    jsonDecode(File(args[0]).readAsStringSync()) as Map,
  );
  final result = appendLibraryIndex(
    original,
    Directory(args[1]),
    measuredAssets: readMeasuredAssets(File(args[2])),
  );
  File(args[3]).writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert(result)}\n',
  );
}
