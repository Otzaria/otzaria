import 'dart:convert';
import 'dart:io';

import 'generate_release_manifest.dart';

void main(List<String> args) {
  final manifest =
      jsonDecode(File(args[0]).readAsStringSync()) as Map<String, dynamic>;
  final components = jsonDecode(File(args[1]).readAsStringSync()) as List;
  if (manifest['libraryReleaseTag'] != null &&
      manifest['libraryReleaseTag'] != args[2]) {
    throw const FormatException('Cannot replace the packaged database');
  }
  if (components.isEmpty && manifest['libraryReleaseTag'] == args[2]) return;
  final tags = components
      .map((c) => (c as Map)['compatibility']?['libraryReleaseTag'])
      .whereType<String>()
      .toSet();
  if (components.isNotEmpty && (tags.length != 1 || tags.single != args[2])) {
    throw const FormatException(
      'Semantic components belong to another database',
    );
  }
  manifest['libraryReleaseTag'] = args[2];
  if (components.isNotEmpty) {
    manifest['components'] = [
      for (final component in manifest['components'] as List)
        if (!{
          'semantic-model',
          'semantic-vectors',
        }.contains((component as Map)['type']))
          component,
      ...components,
    ];
  }
  final errors = validateReleaseManifest(manifest);
  if (errors.isNotEmpty) throw FormatException(errors.join('\n'));
  File(args[0]).writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert(manifest)}\n',
  );
}
