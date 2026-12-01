import 'dart:convert';
import 'dart:io';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/services/plugin_asset_scheme.dart';
import 'package:otzaria/plugins/services/plugin_content_security_policy.dart';
import 'package:otzaria/plugins/services/plugin_headless_shell.dart';
import 'package:otzaria/plugins/services/plugin_network_policy.dart';
import 'package:path/path.dart' as p;

import '../../../integration_test/support/installed_plugin_asset_fixture.dart';

void main() {
  test('Linux and macOS use isolated asset origins without changing other platforms', () {
    final webkit = Platform.isLinux || Platform.isMacOS;
    expect(pluginAssetSchemeEnabled, webkit);
    expect(pluginUsesAssetScheme(headless: false), webkit);
    expect(pluginUsesAssetScheme(headless: true), webkit || Platform.isWindows);
  });

  group('installed plugin asset responses', () {
    late Directory root;
    const owners = ['test.owner', 'test.owner.second'];
    setUp(() async {
      root = await Directory.systemTemp.createTemp('plugin-origin-private-');
      for (final owner in owners) {
        for (final entry in installedPluginAssetFiles(owner).entries) {
          final file = File(p.join(root.path, owner, entry.key));
          await file.parent.create(recursive: true);
          await file.writeAsBytes(entry.value);
        }
      }
    });
    tearDown(() => root.delete(recursive: true));

    String csp(String owner) => buildPluginContentSecurityPolicy(
      pluginId: owner,
      policy: PluginNetworkPolicy.none,
      fileServerPort: 53111,
    );

    test(
      'same relative paths preserve each owner bytes, MIME and CSP',
      () async {
        for (final owner in owners) {
          for (final entry in installedPluginAssetFiles(owner).entries) {
            final response = await servePluginAsset(
              url: WebUri('otzaria-plugin://$owner/${entry.key}'),
              pluginId: owner,
              rootPath: p.join(root.path, owner),
              contentSecurityPolicy: csp(owner),
            );
            expect(response, isNotNull);
            expect(response!.data, entry.value);
            expect(response.contentType, pluginAssetContentType(entry.key));
            expect(response.headers, {'Content-Security-Policy': csp(owner)});
          }
        }
        final own = await servePluginAsset(
          url: WebUri('otzaria-plugin://test.owner/assets/payload.json'),
          pluginId: owners.first,
          rootPath: p.join(root.path, owners.first),
        );
        expect(jsonDecode(utf8.decode(own!.data)), {
          'owner': owners.first,
          'value': 'owned-resource-v1',
        });
      },
    );

    test(
      'foreign host and encoded traversal never reach another owner file',
      () async {
        for (final url in [
          'otzaria-plugin://test.owner.second/assets/payload.json',
          'otzaria-plugin://test.owner/%2e%2e/test.owner.second/assets/payload.json',
          'file://${p.join(root.path, owners.last, 'assets/payload.json')}',
        ]) {
          expect(
            await servePluginAsset(
              url: WebUri(url),
              pluginId: owners.first,
              rootPath: p.join(root.path, owners.first),
              contentSecurityPolicy: csp(owners.first),
            ),
            isNull,
            reason: url,
          );
        }
      },
    );

    test('empty data is a successful response and missing data remains unavailable', () async {
      final empty = await servePluginAsset(
        url: WebUri('otzaria-plugin://test.owner/assets/empty.bin'),
        pluginId: owners.first,
        rootPath: p.join(root.path, owners.first),
        contentSecurityPolicy: csp(owners.first),
      );
      expect(empty, isNotNull);
      expect(empty!.data, isEmpty);
      expect(empty.headers, {'Content-Security-Policy': csp(owners.first)});
      expect(
        await servePluginAsset(
          url: WebUri('otzaria-plugin://test.owner/assets/missing.bin'),
          pluginId: owners.first,
          rootPath: p.join(root.path, owners.first),
        ),
        isNull,
      );
    });

    test(
      'headless shell keeps its module entry and the same owner CSP',
      () async {
        final response = await servePluginAsset(
          url: WebUri(
            'otzaria-plugin://test.owner/$pluginHeadlessShellFileName',
          ),
          pluginId: owners.first,
          rootPath: p.join(root.path, owners.first),
          headlessEntrypoint: 'assets/probe.mjs',
          contentSecurityPolicy: csp(owners.first),
        );
        expect(response!.contentType, 'text/html');
        expect(response.headers, {
          'Content-Security-Policy': csp(owners.first),
        });
        expect(utf8.decode(response.data), contains('assets/probe.mjs'));
        expect(utf8.decode(response.data), contains('type="module"'));
      },
    );

    test('CSP grants only the owner scheme and omits file sources on WebKit desktops', () {
      final sources = csp(owners.last).split(RegExp(r'[;\s]+'));
      expect(sources, contains('otzaria-plugin://${owners.last}'));
      expect(sources, isNot(contains('otzaria-plugin://${owners.first}')));
      expect(
        sources.contains('file:'),
        !(Platform.isLinux || Platform.isMacOS),
      );
      expect(csp(owners.last), contains("base-uri 'self'"));
    });
  });
}
