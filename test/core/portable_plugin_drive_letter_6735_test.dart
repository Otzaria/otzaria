import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/portable_paths.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:path/path.dart' as p;

import '../test_helpers/memory_cache_provider.dart';

/// #6735: the same stick seen under two drive letters (A ↔ B).
void main() {
  final database = PluginSystemDatabase.instance;
  late Directory temp;
  late String letterA;
  late String letterB;
  late String stickAt; // where the stick currently is

  Future<String> mount(String letter) async {
    if (stickAt != letter) {
      await database.close();
      database.resetForTests();
      await Directory(stickAt).rename(letter);
      stickAt = letter;
    }
    AppPaths.debugOverrideDataRootPath(null);
    AppPaths.debugOverrideResolvedExecutable(p.join(letter, 'otzaria.exe'));
    final root = await AppPaths.getDataRootPath();
    await Directory(root).create(recursive: true);
    return root;
  }

  Future<void> start(String letter) async {
    await mount(letter);
    await PortablePaths.migrateIfMoved();
  }

  Future<void> install(String id) async {
    final root = await AppPaths.getDataRootPath();
    final dir = p.join(root, 'plugins', 'installed', id, 'current');
    await Directory(dir).create(recursive: true);
    await File(p.join(dir, 'index.html')).writeAsString(id);
    await database.insertOrUpdatePlugin(
      InstalledPlugin(
        pluginId: id,
        name: id,
        version: '1.0.0',
        installPath: dir,
        entrypointPath: 'index.html',
        iconPath: 'icon.svg',
        enabled: true,
        pinned: true,
        pinnedToNavRail: false,
        userOrder: 0,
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
        installedAt: DateTime.utc(2026, 11, 13),
        updatedAt: DateTime.utc(2026, 11, 13),
        sourceType: 'packaged',
      ),
    );
  }

  Future<Map<String, bool>> opens(List<String> ids) async => {
    for (final id in ids)
      id: File(
        p.join(
          (await database.getInstalledPlugin(id))!.installPath,
          'index.html',
        ),
      ).existsSync(),
  };

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    database.resetForTests();
    temp = await Directory.systemTemp.createTemp('stick_6735_');
    letterA = p.join(temp.path, 'D');
    letterB = p.join(temp.path, 'E');
    await Directory(letterA).create();
    await File(p.join(letterA, 'otzaria.exe')).writeAsString('');
    await File(p.join(letterA, AppPaths.portableMarkerFileName))
        .writeAsString('');
    stickAt = letterA;
    final root = await mount(letterA);
    await Settings.setValue(
      SettingsRepository.keyDatabasesPath,
      p.join(root, 'databases'),
    );
  });

  tearDown(() async {
    await database.close();
    database.resetForTests();
    AppPaths.debugOverrideDataRootPath(null);
    AppPaths.debugOverrideResolvedExecutable(null);
    await Settings.clearCache();
    await temp.delete(recursive: true);
  });

  test('alternating letters A→B→A keep every packaged plugin', () async {
    await start(letterA);
    await install('store');
    await start(letterB);
    await install('beit');
    expect(await opens(['store', 'beit']), {'store': true, 'beit': true});
    await start(letterA);
    expect(await opens(['store', 'beit']), {'store': true, 'beit': true});
    await start(letterB);
    expect(await opens(['store', 'beit']), {'store': true, 'beit': true});
  });

  // A database written by 463030539460: plugin paths are never rewritten,
  // the root record only follows the last run.
  Future<void> oldBuildMixedRoots() async {
    await mount(letterA);
    await install('store');
    final root = await mount(letterB);
    await File(p.join(root, '.otzaria_portable_root')).writeAsString(root);
    // The old build already rewrote the settings paths.
    await Settings.setValue(
      SettingsRepository.keyDatabasesPath,
      p.join(root, 'databases'),
    );
    await install('beit');
  }

  test(
    'an upgraded database with mixed roots moves to the next letter',
    () async {
      await oldBuildMixedRoots();
      await start(letterA);
      expect(await opens(['store', 'beit']), {'store': true, 'beit': true});
      await start(letterB);
      expect(await opens(['store', 'beit']), {'store': true, 'beit': true});
    },
  );
}
