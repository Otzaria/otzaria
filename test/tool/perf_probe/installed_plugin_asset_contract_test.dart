import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../../tool/perf_probe/src/installed_plugin_asset_contract.dart';
import '../../../tool/perf_probe/src/installed_plugin_contract.dart';

Map<String, dynamic> fixture() => jsonDecode(
  File('test/tool/perf_probe/fixtures/installed_plugin_assets.json')
      .readAsStringSync(),
) as Map<String, dynamic>;

void main() {
  test('asset contract accepts four complete synthetic app observations', () {
    expect(installedAssetOriginErrors(fixture()), isEmpty);
  });
  test('asset contract rejects missing or boot-only evidence', () {
    for (final value in [
      null,
      {},
      {'ready': true, 'sdkBooted': true},
    ]) {
      expect(installedAssetOriginErrors(value), isNotEmpty);
    }
  });
  final mutations = jsonDecode(
    File(
      'test/tool/perf_probe/fixtures/installed_plugin_asset_negative_cases.json',
    ).readAsStringSync(),
  ) as List;
  for (final mutation in mutations) {
    test('asset contract rejects ${mutation['name']}', () {
      final value = fixture();
      final path = mutation['path'] as List;
      dynamic parent = value;
      for (final component in path.take(path.length - 1)) {
        parent = parent[component];
      }
      parent[path.last] = mutation['value'];
      expect(installedAssetOriginErrors(value), isNotEmpty);
    });
  }
  test('asset contract requires each boundary exactly once', () {
    final missing = fixture();
    (missing['observations'] as List).removeLast();
    expect(installedAssetOriginErrors(missing), isNotEmpty);
    final duplicate = fixture();
    (duplicate['observations'] as List).add(duplicate['observations'][0]);
    expect(installedAssetOriginErrors(duplicate), isNotEmpty);
  });
  test('Linux report gate requires assets even after all phase flags pass', () {
    final report = <String, Object?>{
      'platform': 'linux',
      'phases': [
        for (final name in installedPluginRequiredPhases)
          {'name': name, 'status': 'passed'},
      ],
    };
    expect(
      installedReportErrors(report),
      contains('Missing actual-app plugin asset observations'),
    );
    report['assetOrigin'] = fixture();
    expect(
      installedReportErrors(report),
      isNot(contains('Missing actual-app plugin asset observations')),
    );
  });
}
