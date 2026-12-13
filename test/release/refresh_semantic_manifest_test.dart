import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/release/refresh_semantic_manifest.dart' as refresh;

void main() {
  late Directory root;
  late File manifest;
  late File components;
  late Map<String, dynamic> original;
  late List<dynamic> semantic;
  late String tag;
  setUp(() {
    root = Directory.systemTemp.createTempSync('assistant_refresh_');
    original = jsonDecode(
      File('tool/download_assistant/fixtures/release-manifest.json')
          .readAsStringSync(),
    ) as Map<String, dynamic>;
    semantic = (original['components'] as List)
        .where(
          (c) => {'semantic-model', 'semantic-vectors'}.contains(c['type']),
        )
        .toList();
    tag =
        semantic.firstWhere(
              (c) => c['type'] == 'semantic-vectors',
            )['compatibility']['libraryReleaseTag']
            as String;
    original['libraryReleaseTag'] = tag;
    original['components'] = (original['components'] as List)
        .where((c) => !semantic.contains(c))
        .toList();
    manifest = File('${root.path}/manifest.json')
      ..writeAsStringSync(jsonEncode(original));
    components = File('${root.path}/components.json')
      ..writeAsStringSync(jsonEncode(semantic));
  });
  tearDown(() => root.deleteSync(recursive: true));

  test(
    'late vectors enter the assistant without changing application assets',
    () {
      refresh.main([manifest.path, components.path, tag]);
      final updated =
          jsonDecode(manifest.readAsStringSync()) as Map<String, dynamic>;
      final rows = updated['components'] as List;
      expect(
        rows.where(
          (c) => !{'semantic-model', 'semantic-vectors'}.contains(c['type']),
        ),
        original['components'],
      );
      expect(
        rows.where(
          (c) => {'semantic-model', 'semantic-vectors'}.contains(c['type']),
        ),
        semantic,
      );
      updated.remove('components');
      original.remove('components');
      expect(updated, original);
    },
  );

  test('another database cannot replace the published metadata', () {
    final before = manifest.readAsBytesSync();
    expect(
      () =>
          refresh.main([manifest.path, components.path, 'v999-20261206000000']),
      throwsFormatException,
    );
    expect(manifest.readAsBytesSync(), before);
  });

  test('missing vectors leave the published bytes intact', () {
    components.writeAsStringSync('[]');
    final before = manifest.readAsBytesSync();
    refresh.main([manifest.path, components.path, tag]);
    expect(manifest.readAsBytesSync(), before);
  });
  test(
    'a verified legacy tag can be recorded before its vectors are ready',
    () {
      original.remove('libraryReleaseTag');
      manifest.writeAsStringSync(jsonEncode(original));
      components.writeAsStringSync('[]');
      refresh.main([manifest.path, components.path, tag]);
      final updated =
          jsonDecode(manifest.readAsStringSync()) as Map<String, dynamic>;
      expect(updated.remove('libraryReleaseTag'), tag);
      expect(updated, original);
    },
  );
}
