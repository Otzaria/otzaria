import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

void main() {
  for (final (workflow, job) in [
    ('flutter_tests', 'responsive_ui'),
    ('responsive_nightly', 'responsive_full'),
  ]) {
    test('$workflow prepares Linux native dependencies before build hooks', () {
      final config = loadYaml(
        File('.github/workflows/$workflow.yml').readAsStringSync(),
      ) as YamlMap;
      final steps = (config['jobs'][job]['steps'] as YamlList).cast<YamlMap>();
      final checkout = steps.indexWhere(
        (step) => '${step['uses']}'.startsWith('actions/checkout@'),
      );
      final setup = steps.indexWhere(
        (step) => step['uses'] == './.github/actions/setup-flutter',
      );
      final buildHooks = steps.indexWhere((step) {
        final run = step['run'] as String? ?? '';
        return run.contains('dart run ') || run.contains('flutter test ');
      });

      expect(checkout, greaterThanOrEqualTo(0));
      expect(
        setup,
        greaterThan(checkout),
        reason: 'The shared setup installs GTK and prepares verified SQLite.',
      );
      expect(buildHooks, greaterThan(setup));
    });
  }
}
