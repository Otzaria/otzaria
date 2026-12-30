import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/plugins/services/plugin_tab_closures.dart';
import 'package:otzaria/tools/open_tool_tab.dart';

import '../helpers/memory_settings_cache.dart';

class _MockPluginSystemBloc extends Mock implements PluginSystemBloc {}

class _FakeTabsRepository extends TabsRepository {
  @override
  List<OpenedTab> loadTabs({bool newRuntime = false}) => const [];

  @override
  int loadCurrentTabIndex() => 0;

  @override
  Future<void> saveTabs(List<OpenedTab> tabs, int currentTabIndex) async {}

  @override
  Future<void> saveCurrentTabIndex(
    List<OpenedTab> tabs,
    int currentTabIndex,
  ) async {}
}

InstalledPlugin _plugin(String id, {bool enabled = true}) => InstalledPlugin(
  pluginId: id,
  name: id,
  version: '1.0.0',
  installPath: '/plugins/$id',
  entrypointPath: 'index.html',
  enabled: enabled,
  showInTools: true,
  pinned: false,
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
  installedAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

/// השבתת תוסף סוגרת גם חלונית שלו בתוך טאב מפוצל, ואחותה נשארת (#7883).
void main() {
  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  testWidgets('חלונית של תוסף מושבת בטאב מפוצל נסגרת, האחות נשארת', (
    tester,
  ) async {
    final disabled = ToolTab(toolId: 'disabled.plugin', title: 'מושבת');
    final kept = ToolTab(toolId: 'kept.plugin', title: 'שנשאר');
    final single = ToolTab(toolId: 'disabled.plugin', title: 'מושבת');
    final combined = CombinedTab(rightTab: kept, leftTab: disabled)
      ..isPinned = true;

    late TabsBloc tabsBloc;
    final pluginBloc = _MockPluginSystemBloc();
    final repository = PluginRegistryRepository();
    when(() => pluginBloc.repository).thenReturn(repository);
    when(() => pluginBloc.stream).thenAnswer((_) => const Stream.empty());
    when(() => pluginBloc.state).thenReturn(
      PluginSystemLoaded([
        _plugin('disabled.plugin', enabled: false),
        _plugin('kept.plugin'),
      ]),
    );

    await tester.runAsync(() async {
      tabsBloc = TabsBloc(repository: _FakeTabsRepository());
      tabsBloc.add(ReplaceAllTabs([combined, single], 0));
      await tabsBloc.stream.firstWhere((s) => s.tabs.length == 2);
    });

    await tester.runAsync(() async {
      final closures = PluginTabClosures.memory();
      final watcher = PluginTabClosureWatcher(
        tabs: tabsBloc,
        plugins: pluginBloc,
        closures: closures,
      )..start();
      addTearDown(watcher.dispose);
      await closures.record(
        'disabled.plugin',
        PluginTabClosureKind.disable,
        origin: repository,
      );
      await tabsBloc.stream
          .firstWhere((s) => s.tabs.length == 1)
          .timeout(const Duration(seconds: 5), onTimeout: () => tabsBloc.state);
    });

    expect(tabsBloc.state.tabs.single, same(kept));
    expect(kept.isPinned, isTrue);

    await tester.runAsync(tabsBloc.close);
  });
}
