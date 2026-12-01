import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_portability.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/portable_paths.dart';
import 'package:otzaria/core/portable_path_rewrite.dart';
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

  Future<void> recordRoot(String root) =>
      File(p.join(dataRoot, '.otzaria_portable_root'))
          .writeAsString(root, flush: true);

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
    await File(p.join(executableRoot.path, AppPaths.portableMarkerFileName))
        .writeAsString('');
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

  test(
    'opening a settled portable database needs no plugin write lock',
    () async {
      final installed = plugin('one', p.join(dataRoot, 'plugins', 'one'));
      await database.insertOrUpdatePlugin(installed);
      final path = await AppPaths.resolvePluginsDbPath();
      await database.close();
      final writer = sqlite3.open(path);
      try {
        writer.execute('BEGIN IMMEDIATE');
        expect(
          (await database.getInstalledPlugin('one'))!.installPath,
          installed.installPath,
        );
      } finally {
        writer.execute('ROLLBACK');
        writer.close();
      }
    },
  );

  test(
    'keeps an accessible external package with a matching local manifest',
    () async {
      final external = p.join(executableRoot.path, 'external', 'otzaria_data');
      final originalPath = p.join(
        external,
        'plugins',
        'installed',
        'one',
        'current',
      );
      final candidate = p.join(
        dataRoot,
        'plugins',
        'installed',
        'one',
        'current',
      );
      final installed = plugin('one', originalPath);
      await database.insertOrUpdatePlugin(installed);
      await database.close();
      for (final path in [originalPath, candidate]) {
        await Directory(path).create(recursive: true);
        await File(p.join(path, 'manifest.json'))
            .writeAsString(jsonEncode(installed.manifest.toJson()));
        await File(p.join(path, 'index.html')).writeAsString(path);
      }
      await recordRoot(dataRoot);

      expect(
        (await database.getInstalledPlugin('one'))!.installPath,
        originalPath,
      );
    },
  );

  test('recovers when the attached journal still knows the old root', () async {
    final oldRoot = p.join(executableRoot.path, 'old', 'otzaria_data');
    await recordRoot(dataRoot);
    await AttachedLibraryPortability.instance.recordMove(oldRoot, dataRoot);
    final path = p.join(oldRoot, 'plugins', 'installed', 'one', 'current');
    await database.insertOrUpdatePlugin(plugin('one', path));
    await database.close();

    await PortablePaths.migrateIfMoved();

    expect(
      (await database.getInstalledPlugin('one'))!.installPath,
      p.join(dataRoot, 'plugins', 'installed', 'one', 'current'),
    );
  });

  test(
    'leaves a matching copied release alone when its old root is unknown',
    () async {
      final oldRoot = p.join(executableRoot.path, 'old', 'otzaria_data');
      final original = p.join(
        oldRoot,
        'plugins',
        'installed',
        'one',
        '.release-saved',
      );
      final installed = plugin('one', original);
      final candidate = Directory(
        p.join(dataRoot, 'plugins', 'installed', 'one', '.release-saved'),
      );
      await candidate.create(recursive: true);
      await File(p.join(candidate.path, 'manifest.json')).writeAsString(
        jsonEncode(installed.manifest.toJson()),
      );
      await File(p.join(candidate.path, 'index.html')).writeAsString('copy');
      await database.insertOrUpdatePlugin(installed);
      await database.close();
      await recordRoot(dataRoot);

      await PortablePaths.migrateIfMoved();

      expect((await database.getInstalledPlugin('one'))!.installPath, original);
    },
  );

  test(
    'defers the plugin transaction until reveal and keeps its journal',
    () async {
      final oldRoot = p.join(executableRoot.path, 'old', 'otzaria_data');
      await recordRoot(oldRoot);
      await Settings.setValue(
        SettingsRepository.keyIndexPath,
        p.join(oldRoot, 'index'),
      );
      final original = p.join(
        oldRoot,
        'plugins',
        'installed',
        'one',
        'current',
      );
      await database.insertOrUpdatePlugin(plugin('one', original));
      await database.close();
      final reveal = Completer<void>();
      try {
        await PortablePaths.migrateIfMoved(pluginPathsGate: reveal.future);
        await PortablePaths.migrateIfMoved(pluginPathsGate: reveal.future);

        expect(
          Settings.getValue<String>(SettingsRepository.keyIndexPath),
          p.join(dataRoot, 'index'),
        );
        expect(database.openDatabase, isNull);
        expect(await recordedRoot(), oldRoot);
        final dbPath = await AppPaths.resolvePluginsDbPath();
        final raw = sqlite3.open(dbPath);
        try {
          expect(
            raw
                .select('SELECT install_path FROM plugin_installation')
                .single['install_path'],
            original,
          );
        } finally {
          raw.close();
        }
        final installed = database.getInstalledPlugin('one');
        final journalGate = PortablePaths.retryFailedStartupMigration();
        reveal.complete();
        await journalGate;
        expect(await recordedRoot(), dataRoot);
        expect(
          (await installed)!.installPath,
          p.join(dataRoot, 'plugins', 'installed', 'one', 'current'),
        );
      } finally {
        if (!reveal.isCompleted) reveal.complete();
        await PortablePaths.retryFailedStartupMigration();
      }
    },
  );

  test(
    'a queued relocation uses the database released by a storage move',
    () async {
      final oldRoot = p.join(executableRoot.path, 'old', 'otzaria_data');
      final oldPath = p.join(oldRoot, 'plugins', 'installed', 'one', 'current');
      await database.insertOrUpdatePlugin(plugin('one', oldPath));
      final oldDatabasePath = await AppPaths.resolvePluginsDbPath();
      final target = await Directory(p.join(dataRoot, 'moved-db')).create();
      const moveId = 'storage-move';
      await database.lockForStorageMove(moveId);
      final relocation = database.relocatePortablePaths([
        oldRoot,
        dataRoot,
      ], dataRoot);
      try {
        await File(oldDatabasePath)
            .copy(p.join(target.path, 'plugins_host.db'));
        await Settings.setValue(
          SettingsRepository.keyDatabasesPath,
          target.path,
        );
      } finally {
        database.releaseStorageMove(moveId);
        await relocation;
      }

      expect(
        (await database.getInstalledPlugin('one'))!.installPath,
        p.join(dataRoot, 'plugins', 'installed', 'one', 'current'),
      );
      final oldDatabase = sqlite3.open(
        oldDatabasePath,
        mode: OpenMode.readOnly,
      );
      try {
        expect(
          oldDatabase
              .select('SELECT install_path FROM plugin_installation')
              .single['install_path'],
          oldPath,
        );
      } finally {
        oldDatabase.close();
      }
    },
  );

  test('matches Windows drive and UNC components with native path rules', () {
    const previous = r'E:\Portable\otzaria_data';
    const current = r'F:\Portable\otzaria_data';
    expect(
      rewritePortablePath(
        'e:/portable/OTZARIA_DATA/plugins/entry',
        [previous, current],
        current,
        context: p.windows,
      ),
      r'F:\Portable\otzaria_data\plugins\entry',
    );
    expect(
      rewritePortablePath(
        r'E:\Portable\otzaria_data2\entry',
        [previous, current],
        current,
        context: p.windows,
      ),
      r'E:\Portable\otzaria_data2\entry',
    );
    expect(
      rewritePortablePath(
        r'\Portable\otzaria_data\entry',
        [previous, current],
        current,
        context: p.windows,
      ),
      r'\Portable\otzaria_data\entry',
    );
    const share = r'\\server\share\otzaria_data';
    expect(
      rewritePortablePath(
        r'\\SERVER\SHARE\otzaria_data\plugins\entry',
        [share, current],
        current,
        context: p.windows,
      ),
      r'F:\Portable\otzaria_data\plugins\entry',
    );
  });

  test('does not treat a literal backslash as a POSIX separator', () {
    const old = '/portable/data';
    const current = '/moved/data';
    const external = r'/portable/data\plugin';
    expect(
      rewritePortablePath(external, [current, old], current, context: p.posix),
      external,
    );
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
      expect(await rows('plugin_installation'), [
        Map<String, Object?>.from(installations.single)
          ..['install_path'] = newInstall,
      ]);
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
    final parentTraversal = '$oldRoot${p.separator}..${p.separator}external';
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
      plugin(
        'parent-traversal',
        parentTraversal,
        sourceType: 'development',
        devRootPath: parentTraversal,
      ),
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
    expect(plugins['parent-traversal']!.resolvedRootPath, parentTraversal);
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

  test(
    'an empty existing SQLite database does not block the root marker',
    () async {
      final oldRoot = p.join(executableRoot.path, 'old', 'otzaria_data');
      await recordRoot(oldRoot);
      final path = await AppPaths.resolvePluginsDbPath();
      final empty = sqlite3.open(path);
      empty.execute('PRAGMA user_version = 0');
      empty.close();
      expect(await File(path).exists(), isTrue);

      await PortablePaths.migrateIfMoved();

      expect(await recordedRoot(), dataRoot);
      expect(database.openDatabase, isNull);
      expect(await database.getAllInstalledPlugins(), isEmpty);
    },
  );

  test(
    'moves packaged plugins from the schema before development paths',
    () async {
      final oldRoot = p.join(executableRoot.path, 'old', 'otzaria_data');
      await recordRoot(oldRoot);
      final path = await AppPaths.resolvePluginsDbPath();
      final original = plugin('one', p.join(oldRoot, 'plugins', 'one'));
      final legacy = sqlite3.open(path);
      try {
        legacy.execute("""
        CREATE TABLE plugin_installation (
          plugin_id TEXT PRIMARY KEY,
          name TEXT NOT NULL,
          version TEXT NOT NULL,
          install_path TEXT NOT NULL,
          entrypoint_path TEXT NOT NULL,
          icon_path TEXT,
          enabled INTEGER NOT NULL,
          pinned INTEGER NOT NULL DEFAULT 1,
          manifest_json TEXT NOT NULL,
          installed_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        )
        """);
        legacy.execute('PRAGMA user_version = 1');
        legacy.execute(
          'INSERT INTO plugin_installation VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            original.pluginId,
            original.name,
            original.version,
            original.installPath,
            original.entrypointPath,
            original.iconPath,
            1,
            1,
            jsonEncode(original.manifest.toJson()),
            original.installedAt.toIso8601String(),
            original.updatedAt.toIso8601String(),
          ],
        );
      } finally {
        legacy.close();
      }

      await PortablePaths.migrateIfMoved();

      expect(await recordedRoot(), dataRoot);
      final installed = await database.getInstalledPlugin('one');
      expect(installed!.installPath, p.join(dataRoot, 'plugins', 'one'));
      expect(installed.sourceType, 'packaged');
      expect(installed.devRootPath, isNull);
      expect(installed.manifest.toJson(), original.manifest.toJson());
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
    await File(p.join(executableRoot.path, AppPaths.portableMarkerFileName))
        .delete();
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
