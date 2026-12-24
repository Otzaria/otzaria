import 'dart:async';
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
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/tools/open_tool_tab.dart';

import '../../test_helpers/memory_cache_provider.dart';

const _pluginId = 'test.other-window';
const _calendar = 'builtin.calendar';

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

/// המאגר של חלון ב׳: סופר קריאות של רשימת התוספים, ויכול לעכב אותן.
class _WindowBRepository extends PluginRegistryRepository {
  _WindowBRepository({required super.database});

  int reads = 0;
  Completer<void>? gate;

  @override
  Future<List<InstalledPlugin>> getAllPlugins() async {
    reads++;
    await gate?.future;
    return super.getAllPlugins();
  }
}

class _TabsRepository extends TabsRepository {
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

/// #7883 סבב 3: לכל חלון `PluginSystemBloc` ומאגר משלו. השבתה או הסרה בחלון
/// א׳ מגיעה לחלון ב׳ כאירוע מפורש שמזהה את התוסף
/// (`PluginRegistryRepository.closedByUser`), ולא דרך טעינה מחדש של הרשימה —
/// כך רצף מהיר של השבתה והפעלה לא מאבד את הסגירה, ושינוי קבוצות לא טוען את
/// כל התוספים בחלונות האחרים.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final database = PluginSystemDatabase.instance;
  late Directory tempDir;
  PluginSystemBloc? windowA;
  _WindowBRepository? repositoryB;
  PluginSystemBloc? windowB;

  setUp(() async {
    PluginSafeMode.resetForTesting();
    PluginNewTabPageService.instance.resetQueueForTesting();
    tempDir = await Directory.systemTemp.createTemp('plugin_other_window_');
    await Settings.init(cacheProvider: MemoryCacheProvider());
    AppPaths.debugOverrideDataRootPath(tempDir.path);
    database.resetForTests();
  });

  tearDown(() async {
    if (repositoryB?.gate?.isCompleted == false) repositoryB!.gate!.complete();
    await windowA?.close();
    await windowB?.close();
    windowA = windowB = repositoryB = null;
    PluginSafeMode.resetForTesting();
    await database.close();
    database.resetForTests();
    AppPaths.debugOverrideDataRootPath(null);
    await tempDir.delete(recursive: true);
  });

  /// שני החלונות, כל אחד עם בלוק ומאגר משלו על אותו מסד.
  Future<void> openWindows() async {
    await PluginRegistryRepository(
      database: database,
    ).savePluginWithPermissions(_plugin(), const {});
    windowA = PluginSystemBloc(
      repository: PluginRegistryRepository(database: database),
    );
    repositoryB = _WindowBRepository(database: database);
    windowB = PluginSystemBloc(repository: repositoryB!);
    for (final bloc in [windowA!, windowB!]) {
      bloc.add(LoadPlugins());
      await bloc.stream
          .firstWhere((s) => s is PluginSystemLoaded)
          .timeout(const Duration(seconds: 10));
    }
  }

  Future<PluginSystemState> stateOf(
    PluginSystemBloc bloc, {
    required bool enabled,
  }) => bloc.stream
      .firstWhere(
        (s) =>
            s is PluginSystemLoaded &&
            s.plugins.any(
              (p) => p.pluginId == _pluginId && p.savedEnabled == enabled,
            ),
      )
      .timeout(const Duration(seconds: 10));

  /// חלון ב׳ עם כרטיסיית התוסף (שפתוחה רק בו), שמאזין לאירוע כמו
  /// `MainWindowScreen`. מחזיר את הכרטיסיות של חלון ב׳ אחרי [act].
  Future<List<String>> windowBTabsAfter(Future<void> Function() act) async {
    await openWindows();
    final tabs = TabsBloc(repository: _TabsRepository());
    addTearDown(tabs.close);
    tabs.add(
      ReplaceAllTabs([
        ToolTab(toolId: _calendar, title: 'לוח שנה'),
        ToolTab(toolId: _pluginId, title: 'תוסף', isPinned: true),
      ], 0),
    );
    await tabs.stream.firstWhere((s) => s.tabs.length == 2);
    final subscription = PluginRegistryRepository.closedByUser.listen(
      (closed) =>
          closeTabsOfPluginClosedByUser(closed, tabs: tabs, plugins: windowB!),
    );
    addTearDown(subscription.cancel);
    await act();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return [
      for (final tab in tabs.state.tabs)
        if (tab is ToolTab) tab.toolId,
    ];
  }

  test('השבתה בחלון א׳ סוגרת את הכרטיסייה שפתוחה רק בחלון ב׳', () async {
    final tabs = await windowBTabsAfter(() async {
      windowA!.add(const DisablePluginRequested(_pluginId));
      await stateOf(windowA!, enabled: false);
    });

    expect(tabs, [_calendar]);
  });

  test('הסרה בחלון א׳ סוגרת את הכרטיסייה שפתוחה רק בחלון ב׳', () async {
    final tabs = await windowBTabsAfter(() async {
      windowA!.add(const UninstallPluginRequested(_pluginId));
      await windowA!.stream
          .firstWhere(
            (s) =>
                s is PluginSystemLoaded &&
                !s.plugins.any((p) => p.pluginId == _pluginId),
          )
          .timeout(const Duration(seconds: 10));
    });

    expect(tabs, [_calendar]);
  });

  test('השבתה והפעלה מהירה בחלון א׳ בזמן שהקריאה בחלון ב׳ מעוכבת: '
      'הכרטיסייה בחלון ב׳ נסגרה (סעיף 3)', () async {
    final tabs = await windowBTabsAfter(() async {
      repositoryB!.gate = Completer<void>();
      windowB!.add(LoadPlugins());
      windowA!.add(const DisablePluginRequested(_pluginId));
      await stateOf(windowA!, enabled: false);
      windowA!.add(const EnablePluginRequested(_pluginId));
      await stateOf(windowA!, enabled: true);
      repositoryB!.gate!.complete();
      await stateOf(windowB!, enabled: true);
    });

    expect(tabs, [_calendar]);
  });

  test(
    'יצירת קבוצה בחלון א׳ אינה טוענת את התוספים בחלון ב׳ (סעיף 4)',
    () async {
      await openWindows();
      final readsBefore = repositoryB!.reads;
      final done = Completer<void>();
      windowA!.add(
        CreatePluginGroupRequested(
          name: 'קבוצה',
          pluginIds: const [_pluginId],
          completion: done,
        ),
      );
      await done.future.timeout(const Duration(seconds: 10));
      await Future<void>.delayed(const Duration(milliseconds: 500));

      expect(repositoryB!.reads, readsBefore);
    },
  );

  test('QA 7883w: השבתה בחלון א׳ — חלון ב׳ טוען את הרשימה פעם אחת ורואה את '
      'התוסף מושבת, כדי שלא יציע לפתוח אותו שוב; בלי לולאה', () async {
    await openWindows();
    final tabs = TabsBloc(repository: _TabsRepository());
    addTearDown(tabs.close);
    final subscription = PluginRegistryRepository.closedByUser.listen(
      (closed) =>
          closeTabsOfPluginClosedByUser(closed, tabs: tabs, plugins: windowB!),
    );
    addTearDown(subscription.cancel);
    final readsBefore = repositoryB!.reads;

    windowA!.add(const DisablePluginRequested(_pluginId));
    await stateOf(windowA!, enabled: false);
    await stateOf(windowB!, enabled: false);
    await Future<void>.delayed(const Duration(milliseconds: 500));

    expect(repositoryB!.reads, readsBefore + 1);
  });
}
