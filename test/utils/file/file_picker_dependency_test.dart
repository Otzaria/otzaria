import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

void main() {
  test('רק מימושי בורר הקבצים שעדיין דורשים התאמות נטענים מהמזלג', () {
    const directories = {
      'android_file_picker': 'file_picker_android',
      'file_picker_darwin': 'file_picker_darwin',
      'file_picker_linux': 'file_picker_linux',
      'file_picker_web': 'file_picker_web',
      'windows_file_picker': 'file_picker_windows',
    };
    const hosted = ['file_picker', 'file_picker_platform_interface'];
    final configFile = File('.dart_tool/package_config.json').absolute;
    final config = jsonDecode(configFile.readAsStringSync()) as Map;
    final packages = (config['packages'] as List).cast<Map>();
    final locked =
        (loadYaml(File('pubspec.lock').readAsStringSync())
                as YamlMap)['packages']
            as YamlMap;
    final checkouts = <Uri>{};
    final commits = <String>{};
    final overrides =
        (loadYaml(File('pubspec.yaml').readAsStringSync())
                as YamlMap)['dependency_overrides']
            as YamlMap;

    for (final name in hosted) {
      final dependency = locked[name] as YamlMap;
      expect(dependency['source'], 'hosted', reason: name);
      expect((dependency['description'] as YamlMap)['url'], 'https://pub.dev');
      expect(overrides.containsKey(name), isFalse, reason: name);
    }

    for (final entry in directories.entries) {
      final package = packages.singleWhere((p) => p['name'] == entry.key);
      final root = Directory.fromUri(
        configFile.uri.resolve(package['rootUri'] as String),
      ).uri;
      expect(root.path, endsWith('/packages/${entry.value}/'));
      checkouts.add(root.resolve('../../'));
      final dependency = locked[entry.key] as YamlMap;
      expect(dependency['source'], 'git');
      final source = dependency['description'] as YamlMap;
      expect(source['url'], 'https://github.com/Otzaria/flutter_file_picker');
      expect(source['ref'], matches(RegExp(r'^[0-9a-f]{40}$')));
      expect(source['ref'], source['resolved-ref']);
      expect(source['path'], 'packages/${entry.value}');
      commits.add(source['resolved-ref'] as String);
    }

    expect(checkouts, hasLength(1));
    expect(commits, hasLength(1));
  });
}
