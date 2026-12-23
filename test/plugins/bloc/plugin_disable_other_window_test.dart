import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_new_tab_page_service.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/plugins/utils/plugin_safe_mode.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tools/open_tool_tab.dart';

import '../../test_helpers/memory_cache_provider.dart';

const _pluginId = 'test.other-window';

InstalledPlugin _plugin() => InstalledPlugin(
  pluginId: _pluginId,
  name: 'תוסף',
  version: '1.0.0',
  installPath: '/plugins/$_pluginId',
  entrypointPath: 'index.html',
  enabled: true,
  pinned: false,
  manifest: PluginManifest.fromJson({
    'schemaVersion': 1,
    'id': _pluginId,
    'name': 'תוסף',
    'version': '1.0.0',
    'entrypoint': 'index.html',
    'contributes': {
      'toolTab': {'title': 'תוסף'},
    },
  }),
  installedAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

/// #7883 סבב 2 (פער 2): לכל חלון `PluginSystemBloc` ומאגר משלו. השבתה או
/// הסרה בחלון א׳ חייבת להגיע גם לרשימת התוספים של חלון ב׳, כי ממנה המאזין של
/// חלון ב׳ יודע לסגור את הכרטיסייה שפתוחה רק שם.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final database = PluginSystemDatabase.instance;
  late Directory tempDir;
  late PluginSystemBloc windowA;
  late PluginSystemBloc windowB;

  setUp(() async {
    PluginSafeMode.resetForTesting();
    PluginNewTabPageService.instance.resetQueueForTesting();
    tempDir = await Directory.systemTemp.createTemp('plugin_other_window_');
    await Settings.init(cacheProvider: MemoryCacheProvider());
    AppPaths.debugOverrideDataRootPath(tempDir.path);
    database.resetForTests();
    await PluginRegistryRepository(
      database: database,
    ).savePluginWithPermissions(_plugin(), const {});
    windowA = PluginSystemBloc(
      repository: PluginRegistryRepository(database: database),
    );
    windowB = PluginSystemBloc(
      repository: PluginRegistryRepository(database: database),
    );
    for (final bloc in [windowA, windowB]) {
      bloc.add(LoadPlugins());
      await bloc.stream
          .firstWhere((s) => s is PluginSystemLoaded)
          .timeout(const Duration(seconds: 10));
    }
  });

  tearDown(() async {
    await windowA.close();
    await windowB.close();
    PluginSafeMode.resetForTesting();
    await database.close();
    database.resetForTests();
    AppPaths.debugOverrideDataRootPath(null);
    await tempDir.delete(recursive: true);
  });

  Future<PluginSystemState> windowBAfter(PluginSystemEvent event) async {
    final reloaded = windowB.stream
        .firstWhere(
          (s) =>
              s is PluginSystemLoaded &&
              !s.plugins.any((p) => p.pluginId == _pluginId && p.savedEnabled),
        )
        .timeout(const Duration(seconds: 5), onTimeout: () => windowB.state);
    windowA.add(event);
    return reloaded;
  }

  final tabOnlyInWindowB = ToolTab(toolId: _pluginId, title: 'תוסף');

  test('השבתה בחלון א׳ מגיעה לחלון ב׳, והכרטיסייה שם נסגרת', () async {
    expect(
      orphanedPluginToolTabsForState([tabOnlyInWindowB], windowB.state),
      isEmpty,
    );

    final state = await windowBAfter(const DisablePluginRequested(_pluginId));

    expect(orphanedPluginToolTabsForState([tabOnlyInWindowB], state), [
      tabOnlyInWindowB,
    ]);
  });

  test('הסרה בחלון א׳ מגיעה לחלון ב׳, והכרטיסייה שם נסגרת', () async {
    final state = await windowBAfter(
      const UninstallPluginRequested(_pluginId),
    );

    expect(orphanedPluginToolTabsForState([tabOnlyInWindowB], state), [
      tabOnlyInWindowB,
    ]);
  });
}
