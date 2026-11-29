import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_portability.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/portable_paths.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_file_server.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:path/path.dart' as p;

import '../test_helpers/memory_cache_provider.dart';

void main() {
  final database = PluginSystemDatabase.instance;
  late Directory executableRoot;
  late String dataRoot;
  late AttachedLibraryPortability originalPortability;

  Future<void> selectRoot() async {
    AppPaths.debugOverrideDataRootPath(null);
    AppPaths.debugOverrideResolvedExecutable(
      p.join(executableRoot.path, 'otzaria.exe'),
    );
    dataRoot = await AppPaths.getDataRootPath();
    await Directory(dataRoot).create(recursive: true);
  }

  Future<void> recordRoot(String root) => File(
    p.join(dataRoot, '.otzaria_portable_root'),
  ).writeAsString(root, flush: true);

  Future<String> recordedRoot() =>
      File(p.join(dataRoot, '.otzaria_portable_root')).readAsString();

  InstalledPlugin plugin(
    String id,
    String installPath, {
    String sourceType = 'packaged',
    String? devRootPath,
  }) => InstalledPlugin(
    pluginId: id,
    name: id,
    version: '1.0.0',
    installPath: installPath,
    entrypointPath: 'index.html',
    iconPath: 'icon.svg',
    enabled: true,
    pinned: true,
    pinnedToNavRail: true,
    userOrder: 3,
    manifest: PluginManifest.fromJson({
      'schemaVersion': 1,
      'id': id,
      'name': id,
      'version': '1.0.0',
      'entrypoint': 'index.html',
      'contributes': {
        'toolTab': {'title': id},
      },
    }),
    installedAt: DateTime.utc(2026, 1, 1),
    updatedAt: DateTime.utc(2026, 2, 1),
    sourceType: sourceType,
    devRootPath: devRootPath,
  );

  Future<List<Map<String, Object?>>> rows(String table) async =>
      (await database.database)
          .select('SELECT * FROM $table')
          .map((row) => Map<String, Object?>.from(row))
          .toList();

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    database.resetForTests();
    originalPortability = AttachedLibraryPortability.instance;
    AttachedLibraryPortability.instance = AttachedLibraryPortability();
    executableRoot = await Directory.systemTemp.createTemp('portable_plugins_');
    await File(p.join(executableRoot.path, 'otzaria.exe')).writeAsString('');
    await File(
      p.join(executableRoot.path, AppPaths.portableMarkerFileName),
    ).writeAsString('');
    await selectRoot();
    await Settings.setValue(
      SettingsRepository.keyDatabasesPath,
      p.join(dataRoot, 'databases'),
    );
  });

  tearDown(() async {
    await database.close();
    database.resetForTests();
    AttachedLibraryPortability.instance = originalPortability;
    AppPaths.debugOverrideDataRootPath(null);
    AppPaths.debugOverrideResolvedExecutable(null);
    await Settings.clearCache();
    await executableRoot.delete(recursive: true);
  });

  for (final release in ['current', '.release-saved']) {
    test(
      'recovers a matching $release package after an older version advanced the marker',
      () async {
        final oldRoot = Platform.isWindows
            ? r'Z:\portable\otzaria_data'
            : p.join(executableRoot.parent.path, 'old', 'otzaria_data');
        final installed = plugin(
          'legacy',
          p.join(oldRoot, 'plugins', 'installed', 'legacy', release),
        ).copyWith(enabled: release == 'current');
        final newPath = p.join(
          dataRoot,
          'plugins',
          'installed',
          'legacy',
          release,
        );
        await Directory(newPath).create(recursive: true);
        await File(p.join(newPath, 'manifest.json')).writeAsString(
          jsonEncode(installed.manifest.toJson()),
        );
        await File(p.join(newPath, 'index.html'))
            .writeAsString('preserved package');
        await database.insertOrUpdatePluginWithPermissions(
          installed,
          {'network.access': false},
        );
        await database.close();
        // The old PortablePaths already updated this marker without fixing the DB.
        await recordRoot(dataRoot);

        await PortablePaths.migrateIfMoved();
        final restored =
            (await PluginRegistryRepository().getAllPlugins()).single;

        expect(restored.installPath, newPath);
        expect(restored.manifest.toJson(), installed.manifest.toJson());
        expect(restored.enabled, installed.enabled);
        expect(restored.pinnedToNavRail, installed.pinnedToNavRail);
        expect(
          await database.getPermission('legacy', 'network.access'),
          isFalse,
        );
        expect(await recordedRoot(), dataRoot);
        await database.close();
        expect(
          (await database.getInstalledPlugin('legacy'))!.installPath,
          newPath,
        );
      },
    );
  }

  test('legacy recovery does not infer roots for different packages or external development', () async {
    final oldRoot = p.join(executableRoot.parent.path, 'old', 'otzaria_data');
    for (final kind in [
      'id',
      'version',
      'permissions',
      'entrypoint',
      'missing',
      'external',
      'development',
      'invalid-json',
      'oversized',
    ]) {
      final root = kind == 'external'
          ? p.join(executableRoot.parent.path, 'external_data')
          : oldRoot;
      final path = p.join(root, 'plugins', 'installed', kind, '.release-saved');
      final installed = plugin(
        kind,
        path,
        sourceType: kind == 'development' ? 'development' : 'packaged',
        devRootPath: kind == 'development' ? path : null,
      );
      final newPath = p.join(
        dataRoot,
        'plugins',
        'installed',
        kind,
        '.release-saved',
      );
      await Directory(newPath).create(recursive: true);
      final manifest = installed.manifest.toJson();
      if (kind == 'id') manifest['id'] = 'another-plugin';
      if (kind == 'version') manifest['version'] = '2.0.0';
      if (kind == 'permissions') manifest['permissions'] = ['network.access'];
      if (kind == 'entrypoint') manifest['entrypoint'] = 'other.html';
      await File(p.join(newPath, 'manifest.json')).writeAsString(switch (kind) {
        'invalid-json' => '{not a manifest',
        'oversized' => ' ' * (1024 * 1024 + 1),
        _ => jsonEncode(manifest),
      });
      if (kind != 'missing') {
        await File(p.join(newPath, 'index.html')).writeAsString('candidate');
      }
      await database.insertOrUpdatePlugin(installed);
    }
    final before = await rows('plugin_installation');
    await database.close();
    await recordRoot(dataRoot);

    await PortablePaths.migrateIfMoved();

    expect(await rows('plugin_installation'), before);
  });

  for (final linkedPart in [
    'package',
    'manifest',
    'entrypoint',
    'internal-entrypoint',
  ]) {
    test(
      'legacy recovery verifies the canonical $linkedPart destination',
      () async {
        final oldRoot = p.join(
          executableRoot.parent.path,
          'old',
          'otzaria_data',
        );
        final installed = plugin(
          'linked',
          p.join(oldRoot, 'plugins', 'installed', 'linked', 'current'),
        );
        final candidate = p.join(
          dataRoot,
          'plugins',
          'installed',
          'linked',
          'current',
        );
        final external = p.join(executableRoot.path, 'outside-package');
        await Directory(external).create(recursive: true);
        await Directory(p.dirname(candidate)).create(recursive: true);
        if (linkedPart == 'package') {
          await Link(candidate).create(external);
        } else {
          await Directory(candidate).create();
        }
        final manifest = p.join(candidate, 'manifest.json');
        final entry = p.join(candidate, 'index.html');
        if (linkedPart == 'manifest') {
          final target = p.join(external, 'manifest.json');
          await File(target)
              .writeAsString(jsonEncode(installed.manifest.toJson()));
          await Link(manifest).create(target);
        } else {
          await File(manifest)
              .writeAsString(jsonEncode(installed.manifest.toJson()));
        }
        if (linkedPart.endsWith('entrypoint')) {
          final target = linkedPart == 'internal-entrypoint'
              ? p.join(candidate, 'page.html')
              : p.join(external, 'page.html');
          await File(target).writeAsString('matching package');
          await Link(entry).create(target);
        } else {
          await File(entry).writeAsString('matching package');
        }
        await database.insertOrUpdatePlugin(installed);
        await database.close();
        await recordRoot(dataRoot);

        await PortablePaths.migrateIfMoved();

        expect(
          (await PluginRegistryRepository().getAllPlugins()).single.installPath,
          linkedPart == 'internal-entrypoint'
              ? candidate
              : installed.installPath,
        );
      },
      // Windows symbolic links require privileges absent from the test runner.
      skip: Platform.isWindows,
    );
  }

  test('legacy recovery rolls back all packages when a write fails', () async {
    final oldRoot = p.join(executableRoot.parent.path, 'old', 'otzaria_data');
    for (final id in ['a', 'b']) {
      final value = plugin(
        id,
        p.join(oldRoot, 'plugins', 'installed', id, 'current'),
      );
      await database.insertOrUpdatePlugin(value);
      final folder = Directory(
        p.join(dataRoot, 'plugins', 'installed', id, 'current'),
      );
      await folder.create(recursive: true);
      await File(p.join(folder.path, 'manifest.json'))
          .writeAsString(jsonEncode(value.manifest.toJson()));
      await File(p.join(folder.path, 'index.html'))
          .writeAsString('same release');
    }
    final before = await rows('plugin_installation');
    (await database.database).execute('''
      CREATE TRIGGER reject_recovery BEFORE UPDATE OF install_path
      ON plugin_installation WHEN OLD.plugin_id = 'b'
      BEGIN SELECT RAISE(ABORT, 'simulated recovery write failure'); END
    ''');
    final path = await AppPaths.resolvePluginsDbPath();
    await database.close();
    await recordRoot(dataRoot);

    await expectLater(
      PluginRegistryRepository().getAllPlugins(),
      throwsA(isA<SqliteException>()),
    );

    final connection = sqlite3.open(path);
    try {
      expect(
        connection
            .select('SELECT * FROM plugin_installation')
            .map(
              (row) => Map<String, Object?>.from(row),
            )
            .toList(),
        before,
      );
      connection.execute('DROP TRIGGER reject_recovery');
    } finally {
      connection.close();
    }
    final restored = await PluginRegistryRepository().getAllPlugins();
    for (final value in restored) {
      expect(
        value.installPath,
        p.join(dataRoot, 'plugins', 'installed', value.pluginId, 'current'),
      );
    }
    expect(restored, hasLength(2));
  });

  test(
    'moving the portable folder preserves a working installed plugin',
    () async {
      await PortablePaths.migrateIfMoved();
      final oldRoot = dataRoot;
      final oldInstall = p.join(
        oldRoot,
        'plugins',
        'installed',
        'sample',
        'current',
      );
      await Directory(oldInstall).create(recursive: true);
      const html = '<html><body>portable plugin</body></html>';
      await File(p.join(oldInstall, 'index.html')).writeAsString(html);
      await database.insertOrUpdatePluginWithPermissions(
        plugin('sample', oldInstall),
        {'network.access': false, 'app.run_on_startup': true},
      );
      await database.setPluginKV('sample', 'preferences', 'draft', '"keep me"');
      await database.createPluginGroup('לימוד', ['sample']);
      final installations = await rows('plugin_installation');
      final preserved = <String, List<Map<String, Object?>>>{};
      for (final table in [
        'plugin_permission_grant',
        'plugin_kv_store',
        'plugin_group',
        'plugin_group_member',
      ]) {
        preserved[table] = await rows(table);
      }
      await database.close();
      executableRoot = await executableRoot.rename(
        '${executableRoot.path}_moved',
      );
      await selectRoot();
      expect(await Directory(oldInstall).exists(), isFalse);

      await PortablePaths.migrateIfMoved();

      final registry = PluginRegistryRepository();
      final installed = (await registry.getAllPlugins()).single;
      final newInstall = p.join(
        dataRoot,
        'plugins',
        'installed',
        'sample',
        'current',
      );
      expect(installed.resolvedRootPath, newInstall);
      expect(
        await rows('plugin_installation'),
        [
          Map<String, Object?>.from(installations.single)
            ..['install_path'] = newInstall,
        ],
      );
      for (final entry in preserved.entries) {
        expect(await rows(entry.key), entry.value, reason: entry.key);
      }
      expect(await recordedRoot(), dataRoot);
      final server = PluginFileServer();
      final client = HttpClient();
      try {
        final registration = await server.register(
          pluginId: installed.pluginId,
          canonicalPath: p.join(
            installed.resolvedRootPath,
            installed.entrypointPath,
          ),
        );
        final response = await (await client.getUrl(
          Uri.parse(registration.url),
        )).close();
        expect(response.statusCode, HttpStatus.ok);
        expect(await response.transform(utf8.decoder).join(), html);
      } finally {
        client.close(force: true);
        await server.close();
      }
    },
  );

  test('rewrites internal development paths and preserves external roots and URLs', () async {
    final oldRoot = p.join(executableRoot.parent.path, 'old_portable_data');
    await recordRoot(oldRoot);
    final internal = p.join(oldRoot, 'development', 'internal');
    final external = p.join(executableRoot.parent.path, 'external-plugin');
    final prefixSibling = '${oldRoot}_sibling';
    const localhost = 'http://localhost:3000';
    for (final value in [
      plugin(
        'internal',
        internal,
        sourceType: 'development',
        devRootPath: internal,
      ),
      plugin(
        'external',
        external,
        sourceType: 'development',
        devRootPath: external,
      ),
      plugin('sibling', prefixSibling),
      plugin('localhost', localhost, sourceType: 'localhost_dev'),
      plugin('relative', 'relative/plugin'),
    ]) {
      await database.insertOrUpdatePlugin(value);
    }
    // Warm the installation cache before a worker connection changes the rows.
    await database.getAllInstalledPlugins();

    await PortablePaths.migrateIfMoved();

    final plugins = {
      for (final value in await PluginRegistryRepository().getAllPlugins())
        value.pluginId: value,
    };
    final moved = p.join(dataRoot, 'development', 'internal');
    expect(plugins['internal']!.installPath, moved);
    expect(plugins['internal']!.devRootPath, moved);
    expect(plugins['external']!.resolvedRootPath, external);
    expect(plugins['sibling']!.installPath, prefixSibling);
    expect(plugins['localhost']!.installPath, localhost);
    expect(plugins['relative']!.installPath, 'relative/plugin');
  });

  test(
    'a nested destination and repeated migration do not rewrite current paths',
    () async {
      final oldRoot = executableRoot.path;
      await recordRoot(oldRoot);
      final current = p.join(dataRoot, 'plugins', 'current');
      final old = p.join(oldRoot, 'plugins', 'old');
      await database.insertOrUpdatePlugin(plugin('current', current));
      await database.insertOrUpdatePlugin(plugin('old', old));

      await PortablePaths.migrateIfMoved();
      final after = await rows('plugin_installation');
      expect(
        (await database.getInstalledPlugin('current'))!.installPath,
        current,
      );
      expect(
        (await database.getInstalledPlugin('old'))!.installPath,
        p.join(dataRoot, 'plugins', 'old'),
      );
      await PortablePaths.migrateIfMoved();
      expect(await rows('plugin_installation'), after);
    },
  );

  test(
    'a failed plugin transaction retains the old marker and can be retried',
    () async {
      final oldRoot = p.join(executableRoot.parent.path, 'old_portable_data');
      await recordRoot(oldRoot);
      for (final id in ['a', 'b']) {
        await database.insertOrUpdatePlugin(plugin(id, p.join(oldRoot, id)));
      }
      final before = await rows('plugin_installation');
      (await database.database).execute('''
      CREATE TRIGGER reject_second_path BEFORE UPDATE OF install_path
      ON plugin_installation WHEN OLD.plugin_id = 'b'
      BEGIN SELECT RAISE(ABORT, 'simulated path write failure'); END
    ''');

      await PortablePaths.migrateIfMoved();

      expect(await rows('plugin_installation'), before);
      expect(await recordedRoot(), oldRoot);
      (await database.database).execute('DROP TRIGGER reject_second_path');
      await PortablePaths.retryFailedStartupMigration();
      expect(await recordedRoot(), dataRoot);
      for (final id in ['a', 'b']) {
        expect(
          (await database.getInstalledPlugin(id))!.installPath,
          p.join(dataRoot, id),
        );
      }
    },
  );

  test(
    'moving without a plugin database does not create an empty database',
    () async {
      final oldRoot = p.join(executableRoot.parent.path, 'old_portable_data');
      await recordRoot(oldRoot);
      final path = await AppPaths.resolvePluginsDbPath();
      expect(await File(path).exists(), isFalse);

      await PortablePaths.migrateIfMoved();

      expect(await recordedRoot(), dataRoot);
      expect(await File(path).exists(), isFalse);
      expect(database.openDatabase, isNull);
    },
  );

  test('installed mode does not rewrite plugin roots', () async {
    final oldRoot = p.join(executableRoot.parent.path, 'old', 'otzaria_data');
    await recordRoot(oldRoot);
    final original = p.join(
      oldRoot,
      'plugins',
      'installed',
      'sample',
      'current',
    );
    final value = plugin('sample', original);
    await database.insertOrUpdatePlugin(value);
    final candidate = Directory(
      p.join(dataRoot, 'plugins', 'installed', 'sample', 'current'),
    );
    await candidate.create(recursive: true);
    await File(p.join(candidate.path, 'manifest.json'))
        .writeAsString(jsonEncode(value.manifest.toJson()));
    await File(p.join(candidate.path, 'index.html')).writeAsString('candidate');
    await database.close();
    await File(
      p.join(executableRoot.path, AppPaths.portableMarkerFileName),
    ).delete();
    AppPaths.debugOverrideResolvedExecutable(
      p.join(executableRoot.path, 'otzaria.exe'),
    );
    AppPaths.debugOverrideDataRootPath(dataRoot);

    await PortablePaths.migrateIfMoved();

    expect(
      (await database.getInstalledPlugin('sample'))!.installPath,
      original,
    );
    expect(await recordedRoot(), oldRoot);
  });
}
