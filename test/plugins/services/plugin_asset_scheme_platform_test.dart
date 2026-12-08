import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/services/plugin_asset_scheme.dart';
import 'package:otzaria/plugins/services/plugin_content_security_policy.dart';
import 'package:otzaria/plugins/services/plugin_headless_shell.dart';
import 'package:otzaria/plugins/services/plugin_network_policy.dart';
import 'package:path/path.dart' as p;

void main() {
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.windows);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  InstalledPlugin plugin({
    String id = 'com.example.plugin',
    PluginWindowsStorageOrigin? storageOrigin,
    bool headless = false,
    bool linuxIsolatedStorage = false,
  }) {
    final manifest = PluginManifest.fromJson({
      'id': id,
      'name': 'Storage fixture',
      'version': '1.0.0',
      'entrypoint': headless ? 'index.js' : 'index.html',
      'headless': headless,
    });
    return InstalledPlugin(
      pluginId: id,
      name: manifest.name,
      version: manifest.version,
      installPath: p.absolute('plugins', id),
      entrypointPath: manifest.entrypoint,
      enabled: true,
      pinned: false,
      manifest: manifest,
      installedAt: DateTime(2026),
      updatedAt: DateTime(2026),
      windowsStorageOrigin: storageOrigin,
      linuxIsolatedStorage: linuxIsolatedStorage,
    );
  }

  test('Windows visible installs keep their file origin in both hosts', () {
    final old = plugin();
    for (final path in ['index.html', 'background.html']) {
      final url = pluginEntrypointUriFor(old, p.join(old.installPath, path));
      expect(url.scheme, 'file');
    }
  });

  test('a legacy headless origin survives a change to a visible entry', () {
    final old = plugin(headless: true);
    final visible = old.copyWith(manifest: plugin().manifest);
    expect(pluginAssetOriginFor(old), startsWith('otzaria-plugin://'));
    expect(pluginAssetOriginFor(visible), pluginAssetOriginFor(old));
  });

  test('a legacy visible plugin can load its virtual module shell', () async {
    final old = plugin();
    final headless = old.copyWith(manifest: plugin(headless: true).manifest);
    final shell = pluginEntrypointUriFor(
      headless,
      pluginHeadlessShellPath(headless.installPath),
    );
    final response = await servePluginAsset(
      url: shell,
      pluginId: headless.pluginId,
      rootPath: headless.installPath,
      origin: pluginAssetOriginFor(headless),
      headlessEntrypoint: headless.manifest.entrypoint,
    );
    expect(shell.scheme, pluginAssetScheme);
    expect(String.fromCharCodes(response!.data), contains('type="module"'));
    expect(
      pluginAssetOriginFor(headless.copyWith(manifest: old.manifest)),
      isNull,
    );
  });

  test(
    'new Windows foreground and background share only their plugin origin',
    () {
      final a = plugin(storageOrigin: PluginWindowsStorageOrigin.isolated);
      final b = plugin(
        storageOrigin: PluginWindowsStorageOrigin.isolated,
        id: 'com.example.other',
      );
      final visible = pluginEntrypointUriFor(
        a,
        p.join(a.installPath, 'index.html'),
      );
      final background = pluginEntrypointUriFor(
        a,
        p.join(a.installPath, 'background.html'),
      );
      expect(visible.scheme, isolatedPluginAssetScheme);
      expect(background.host, visible.host);
      expect(pluginAssetOriginFor(a), isNot(pluginAssetOriginFor(b)));
      expect(
        pluginAssetOriginFor(
          a.copyWith(manifest: plugin(headless: true).manifest),
        ),
        pluginAssetOriginFor(a),
      );
      expect(
        pluginAssetOrigin('com.example.tool_one', isolated: true),
        isNot(pluginAssetOrigin('com.example.tool-one', isolated: true)),
      );
      final csp = buildPluginContentSecurityPolicy(
        pluginId: a.pluginId,
        assetOrigin: pluginAssetOriginFor(a),
        policy: PluginNetworkPolicy.none,
        fileServerPort: 1,
      );
      expect(csp.split(' '), isNot(contains('file:')));
      expect(csp, contains(pluginAssetOriginFor(a)!));
    },
  );

  test('macOS and Linux use the scheme and Android stays on file URLs', () {
    final fresh = plugin(
      storageOrigin: PluginWindowsStorageOrigin.isolated,
      linuxIsolatedStorage: true,
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    expect(pluginAssetOriginFor(fresh), startsWith('otzaria-plugin://'));
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    expect(
      pluginAssetOriginFor(fresh),
      pluginAssetOrigin(fresh.pluginId, isolated: true),
    );
    expect(pluginAssetResourceSchemes, [
      pluginAssetScheme,
      isolatedPluginAssetScheme,
    ]);
    final roundTrip = InstalledPlugin.fromDbMap(fresh.toDbMap());
    expect(pluginAssetOriginFor(roundTrip), pluginAssetOriginFor(fresh));
    expect(
      pluginAssetOriginFor(
        roundTrip.copyWith(manifest: plugin(headless: true).manifest),
      ),
      pluginAssetOriginFor(fresh),
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(pluginAssetOriginFor(fresh), isNull);
  });

  test('Linux installs that predate the scheme keep their file origin', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    for (final old in [
      plugin(),
      plugin(headless: true),
      plugin(storageOrigin: PluginWindowsStorageOrigin.legacyFile),
      plugin(storageOrigin: PluginWindowsStorageOrigin.legacyHeadless),
      // Pre-scheme dev installs and portable Windows installs have this marker.
      plugin(storageOrigin: PluginWindowsStorageOrigin.isolated),
      plugin(
        storageOrigin: PluginWindowsStorageOrigin.isolated,
        headless: true,
      ),
    ]) {
      expect(pluginAssetOriginFor(old), isNull);
      final updated = old.copyWith(manifest: plugin(headless: true).manifest);
      expect(pluginAssetOriginFor(updated), isNull);
    }
  });
}
