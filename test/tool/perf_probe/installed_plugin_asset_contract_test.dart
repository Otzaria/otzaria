import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;

import '../../../integration_test/support/installed_plugin_asset_fixture.dart';
import '../../../integration_test/support/installed_plugin_fixture.dart';
import '../../../tool/perf_probe/src/installed_plugin_asset_contract.dart';
import '../../../tool/perf_probe/src/installed_plugin_contract.dart';

Map<String, dynamic> fixture() => jsonDecode(
  File('test/tool/perf_probe/fixtures/installed_plugin_assets.json')
      .readAsStringSync(),
) as Map<String, dynamic>;

void main() {
  test(
    'actual installed probe page includes its module without a body end tag',
    () {
      expect(installedPluginProbeHtml, isNot(contains('</body>')));
      final original = html_parser.parse(installedPluginProbeHtml);
      final document = html_parser.parse(
        withInstalledPluginAssets(installedPluginProbeHtml),
      );
      final modules = document.querySelectorAll('script[type="module"]');
      expect(
        modules,
        hasLength(1),
        reason: 'ASSET_MODULE_COMPOSITION_ACTUAL_PAGE',
      );
      expect(modules.single.attributes['src'], 'assets/probe.mjs');
      expect(modules.single.parent, same(document.body));
      expect(document.body!.children.last, same(modules.single));
      expect(
        document.querySelector('script:not([src])')!.text,
        original.querySelector('script:not([src])')!.text,
      );
      expect(
        document.querySelectorAll('[id]').map((node) => node.id),
        original.querySelectorAll('[id]').map((node) => node.id),
      );
    },
  );
  test(
    'asset composition preserves an explicit body and its existing script',
    () {
      const source =
          '<html><body><p id="content">fixture</p>'
          '<script>window.existing = true;</script></body></html>';
      final document = html_parser.parse(withInstalledPluginAssets(source));
      final scripts = document.body!.querySelectorAll('script');
      expect(scripts, hasLength(2));
      expect(scripts.first.text, 'window.existing = true;');
      expect(scripts.last.attributes['type'], 'module');
      expect(scripts.last.attributes['src'], 'assets/probe.mjs');
      expect(document.body!.children.last, same(scripts.last));
      expect(document.querySelector('#content')!.text, 'fixture');
    },
  );
  test('asset composition rejects a page without an insertion anchor', () {
    expect(
      () => withInstalledPluginAssets('<html><body>incomplete fixture'),
      throwsStateError,
      reason: 'ASSET_MODULE_COMPOSITION_ANCHOR_REQUIRED',
    );
  });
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
