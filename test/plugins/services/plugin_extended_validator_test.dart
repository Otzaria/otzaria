import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/services/plugin_extended_validator.dart';
import 'package:path/path.dart' as p;

part 'plugin_extended_validator_manifest_cases.dart';
part 'plugin_extended_validator_network_cases.dart';
part 'plugin_extended_validator_scanning_cases.dart';

Map<String, dynamic> _baseManifest({
  List<String> permissions = const [],
  Map<String, dynamic>? network,
  String name = 'Test Plugin',
  String? title,
  String minAppVersion = '0.9.94',
}) => {
  'schemaVersion': 1,
  'id': 'test.extended.plugin',
  'name': name,
  'version': '1.0.0',
  'description': '',
  'author': '',
  'homepage': '',
  'entrypoint': 'index.html',
  'minAppVersion': minAppVersion,
  'sdkVersion': '1.x',
  'permissions': permissions,
  'network': ?network,
  'contributes': {
    'toolTab': {'title': title ?? name, 'order': 900, 'defaultPinned': true},
    'publishedDataTypes': const [],
  },
};

PluginValidationReport _runOn(
  Directory tempDir, {
  Map<String, dynamic>? manifestOverride,
  Map<String, String> files = const {
    'index.html': '<!doctype html><html lang="he" dir="rtl"></html>',
  },
}) {
  final json = manifestOverride ?? _baseManifest();
  final dir = Directory(p.join(tempDir.path, 'plugin'))..createSync();
  File(p.join(dir.path, 'manifest.json')).writeAsStringSync(jsonEncode(json));
  files.forEach((rel, contents) {
    final file = File(p.join(dir.path, rel));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(contents);
  });
  final manifest = PluginManifest.fromJson(json);
  return PluginExtendedValidator.validate(
    manifest: manifest,
    manifestJson: json,
    directoryPath: dir.path,
  );
}

late Directory tempDir;

void main() {
  setUp(() {
    tempDir = Directory.systemTemp.createTempSync(
      'otzaria_ext_validator_test_',
    );
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  _networkTests();

  _scanningTests();

  _manifestTests();
}
