import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart' show SqliteException;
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
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/tools/open_tool_tab.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_event.dart';
import 'package:otzaria/workspaces/workspace.dart';
import 'package:otzaria/workspaces/workspace_repository.dart';

import '../test_helpers/memory_cache_provider.dart';

const _pluginId = 'test.saved-tab';
const _calendar = 'builtin.calendar';

InstalledPlugin _plugin({String id = _pluginId, String? devRootPath}) =>
    InstalledPlugin(
      pluginId: id,
      name: 'תוסף',
      version: '1.0.0',
      installPath: '/plugins/$id',
      entrypointPath: 'index.html',
      enabled: true,
      pinned: false,
      sourceType: devRootPath == null ? 'local_archive' : 'development',
      devRootPath: devRootPath,
      manifest: PluginManifest.fromJson({
        'schemaVersion': 1,
        'id': id,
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

class _WorkspaceRepository extends WorkspaceRepository {
  _WorkspaceRepository(List<Workspace> initial) : workspaces = List.of(initial);

  List<Workspace> workspaces;

  @override
  Future<(List<Workspace>, String?)> loadWorkspaces() async =>
      (List<Workspace>.of(workspaces), workspaces.first.id);

  @override
  Future<List<Workspace>> mutateWorkspaces(
    List<Workspace> Function(List<Workspace> current) apply,
  ) async {
    workspaces = List.of(apply(List.of(workspaces)));
    return List.of(workspaces);
  }

  @override
  Future<void> saveActiveWorkspaceId(String? id) async {}
}

/// הקריאה השנייה של הרשימה נכשלת כמו מסד בכונן שנותק (#7338).
class _FailingSecondRead extends PluginRegistryRepository {
  _FailingSecondRead({required super.database});

  int reads = 0;

  @override
  Future<List<InstalledPlugin>> getAllPlugins() async {
    if (++reads > 1) {
      throw SqliteException(extendedResultCode: 14, message: 'unable to open');
    }
    return super.getAllPlugins();
  }
}

List<String> _ids(Iterable<OpenedTab> tabs) => [
  for (final tab in tabs.expand(leafPanes))
    tab is ToolTab ? tab.toolId : tab.title,
];

String _snapshot({
  required List<String> saved,
  required List<String> live,
  required List<String> history,
}) => 'saved: $saved, live: $live, history: $history';

/// #7883 QA: הסגירה האוטומטית מוחקת כרטיסיות גם משולחנות העבודה השמורים,
/// ולכן אסור שרשימת תוספים חלקית תיחשב "התוסף הושבת". כל תרחיש כאן מריץ
/// `PluginSystemBloc` אמיתי על מסד אמיתי, ובודק שהשולחן השמור וההיסטוריה
/// נשארים שלמים כשהתוסף עדיין מותקן ולא הושבת.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final database = PluginSystemDatabase.instance;
  late Directory tempDir;

  setUp(() async {
    PluginSafeMode.resetForTesting();
    PluginNewTabPageService.instance.resetQueueForTesting();
    tempDir = await Directory.systemTemp.createTemp('plugin_partial_list_');
    await Settings.init(cacheProvider: MemoryCacheProvider());
    AppPaths.debugOverrideDataRootPath(tempDir.path);
    database.resetForTests();
  });

  tearDown(() async {
    PluginSafeMode.resetForTesting();
    await database.close();
    database.resetForTests();
    AppPaths.debugOverrideDataRootPath(null);
    await tempDir.delete(recursive: true);
  });

  /// חלון עם הכרטיסייה של התוסף, רשומה שלו בהיסטוריה ושולחן שמור שבו היא
  /// פתוחה. מחזיר את מצב השולחן השמור, הכרטיסיות וההיסטוריה אחרי שהמאזין של
  /// החלון רץ על כל מצב שהבלוק פלט.
  Future<String> runWindow(
    WidgetTester tester,
    PluginSystemBloc plugins, {
    Future<void> Function()? afterLoad,
  }) async {
    late TabsBloc tabs;
    late WorkspaceBloc workspaces;
    final repository = _WorkspaceRepository([
      Workspace(
        id: 'a',
        name: 'א',
        tabs: [ToolTab(toolId: _calendar, title: 'לוח שנה')],
      ),
      Workspace(
        id: 'b',
        name: 'ב',
        tabs: [ToolTab(toolId: _pluginId, title: 'תוסף')],
      ),
    ]);
    await tester.runAsync(() async {
      tabs = TabsBloc(repository: _TabsRepository());
      final closed = ToolTab(toolId: _pluginId, title: 'תוסף');
      tabs.add(
        ReplaceAllTabs([
          ToolTab(toolId: _calendar, title: 'לוח שנה'),
          closed,
          ToolTab(toolId: _pluginId, title: 'תוסף'),
        ], 0),
      );
      await tabs.stream.firstWhere((s) => s.tabs.length == 3);
      tabs.add(RemoveTab(closed));
      await tabs.stream.firstWhere((s) => s.tabs.length == 2);
      workspaces = WorkspaceBloc(
        repository: repository,
        onWorkspaceTabsChanged: (_, _, _) async {},
      )..add(LoadWorkspaces());
      await workspaces.stream.firstWhere((s) => !s.isLoading);
    });
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TabsBloc>.value(value: tabs),
          BlocProvider<PluginSystemBloc>.value(value: plugins),
          BlocProvider<WorkspaceBloc>.value(value: workspaces),
        ],
        // כמו המאזין בחלון הראשי: כל רשימה טעונה מפעילה את הסגירה.
        child: BlocListener<PluginSystemBloc, PluginSystemState>(
          listenWhen: (_, current) => current is PluginSystemLoaded,
          listener: (context, _) => closeUninstalledPluginTabs(context),
          child: const SizedBox(),
        ),
      ),
    );
    await tester.runAsync(() async {
      plugins.add(LoadPlugins());
      await plugins.stream
          .firstWhere((s) => s is PluginSystemLoaded || s is PluginSystemError)
          .timeout(const Duration(seconds: 10));
      await afterLoad?.call();
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    final result = _snapshot(
      saved: _ids(repository.workspaces.firstWhere((w) => w.id == 'b').tabs),
      live: _ids(tabs.state.tabs),
      history: _ids(tabs.recentlyClosedTabs),
    );
    await tester.runAsync(() async {
      await tabs.close();
      await workspaces.close();
    });
    return result;
  }

  Future<PluginSystemBloc> blocWith(
    InstalledPlugin plugin, {
    PluginRegistryRepository? repository,
  }) async {
    await PluginRegistryRepository(
      database: database,
    ).savePluginWithPermissions(plugin, const {});
    return PluginSystemBloc(
      repository: repository ?? PluginRegistryRepository(database: database),
    );
  }

  final intact = _snapshot(
    saved: [_pluginId],
    live: [_calendar, _pluginId],
    history: [_pluginId],
  );

  testWidgets('מצב בטוח: התוסף מושבת רק בסשן, והשולחן השמור וההיסטוריה '
      'נשארים', (tester) async {
    await PluginSafeMode.set(true);
    late PluginSystemBloc bloc;
    await tester.runAsync(() async => bloc = await blocWith(_plugin()));
    final result = await runWindow(tester, bloc);
    await tester.runAsync(bloc.close);

    expect(result, intact);
  });

  testWidgets('מסד שלא נקרא ברענון: הרשימה הקודמת נשארת, ושום כרטיסייה לא '
      'נמחקת', (tester) async {
    late PluginSystemBloc bloc;
    late _FailingSecondRead repository;
    await tester.runAsync(() async {
      repository = _FailingSecondRead(database: database);
      bloc = await blocWith(_plugin(), repository: repository);
    });
    final result = await runWindow(
      tester,
      bloc,
      afterLoad: () async {
        bloc.add(LoadPlugins());
        await Future<void>.delayed(const Duration(milliseconds: 300));
      },
    );
    await tester.runAsync(bloc.close);

    expect(repository.reads, greaterThan(1));
    expect(bloc.state, isA<PluginSystemLoaded>());
    expect(result, intact);
  });

  testWidgets('תוסף פיתוח שתיקייתו חסרה בעלייה (כונן שנותק) נשאר ברשימה, '
      'והכרטיסיות שלו נשארות', (tester) async {
    late PluginSystemBloc bloc;
    await tester.runAsync(() async {
      bloc = await blocWith(
        _plugin(devRootPath: '${tempDir.path}/unplugged/drive/plugin'),
      );
    });
    final result = await runWindow(tester, bloc);
    await tester.runAsync(bloc.close);

    expect(result, intact);
  });

  testWidgets('השבתה אמיתית (בקרה): השולחן השמור וההיסטוריה מתנקים', (
    tester,
  ) async {
    late PluginSystemBloc bloc;
    await tester.runAsync(() async => bloc = await blocWith(_plugin()));
    final result = await runWindow(
      tester,
      bloc,
      afterLoad: () async {
        bloc.add(const DisablePluginRequested(_pluginId));
        await bloc.stream.firstWhere(
          (s) =>
              s is PluginSystemLoaded &&
              !s.plugins.any((p) => p.pluginId == _pluginId && p.enabled),
        );
      },
    );
    await tester.runAsync(bloc.close);

    expect(result, _snapshot(saved: [], live: [_calendar], history: []));
  });

  testWidgets('פער 1: אחרי השבתה, Ctrl+Shift+T מחזיר את הכרטיסייה שנסגרה '
      'ידנית ולא את התוסף', (tester) async {
    late PluginSystemBloc bloc;
    late TabsBloc tabs;
    await tester.runAsync(() async {
      bloc = await blocWith(_plugin());
      tabs = TabsBloc(repository: _TabsRepository());
      final manual = ToolTab(toolId: _calendar, title: 'לוח שנה');
      tabs.add(
        ReplaceAllTabs([
          ToolTab(toolId: 'builtin.gematria', title: 'גימטריה'),
          manual,
          ToolTab(toolId: _pluginId, title: 'תוסף'),
        ], 0),
      );
      await tabs.stream.firstWhere((s) => s.tabs.length == 3);
      tabs.add(RemoveTab(manual));
      await tabs.stream.firstWhere((s) => s.tabs.length == 2);
    });
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TabsBloc>.value(value: tabs),
          BlocProvider<PluginSystemBloc>.value(value: bloc),
        ],
        child: BlocListener<PluginSystemBloc, PluginSystemState>(
          listenWhen: (_, current) => current is PluginSystemLoaded,
          listener: (context, _) => closeUninstalledPluginTabs(context),
          child: const SizedBox(),
        ),
      ),
    );
    Future<void> settle() async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pump();
    }

    await tester.runAsync(() async {
      bloc.add(LoadPlugins());
      await bloc.stream.firstWhere((s) => s is PluginSystemLoaded);
      bloc.add(const DisablePluginRequested(_pluginId));
      await bloc.stream.firstWhere(
        (s) =>
            s is PluginSystemLoaded &&
            !s.plugins.any((p) => p.pluginId == _pluginId && p.enabled),
      );
    });
    await settle();
    // שתי לחיצות, כמו בסקירה: אף אחת לא נתקעת על כרטיסיית התוסף.
    for (var i = 0; i < 2; i++) {
      tabs.add(const RestoreLastClosedTab());
      await settle();
    }
    final live = _ids(tabs.state.tabs);
    await tester.runAsync(() async {
      await tabs.close();
      await bloc.close();
    });

    expect(live, containsAll(['builtin.gematria', _calendar]));
    expect(live, isNot(contains(_pluginId)));
  });

  test('שני חלונות: השבתה בחלון א׳ טוענת את חלון ב׳ פעם אחת, בלי לולאה, '
      'ותוסף אחר בחלון ב׳ לא משתנה', () async {
    final repoA = PluginRegistryRepository(database: database);
    await repoA.savePluginWithPermissions(_plugin(), const {});
    await repoA.savePluginWithPermissions(_plugin(id: 'test.other'), const {});
    final windowA = PluginSystemBloc(repository: repoA);
    final windowB = PluginSystemBloc(
      repository: PluginRegistryRepository(database: database),
    );
    addTearDown(() async {
      await windowA.close();
      await windowB.close();
    });
    for (final bloc in [windowA, windowB]) {
      bloc.add(LoadPlugins());
      await bloc.stream
          .firstWhere((s) => s is PluginSystemLoaded)
          .timeout(const Duration(seconds: 10));
    }
    InstalledPlugin other(PluginSystemBloc bloc) =>
        (bloc.state as PluginSystemLoaded).plugins.firstWhere(
          (p) => p.pluginId == 'test.other',
        );
    final otherBefore = other(windowB);

    final loadsA = <PluginSystemState>[];
    final loadsB = <PluginSystemState>[];
    final subA = windowA.stream.listen(loadsA.add);
    final subB = windowB.stream.listen(loadsB.add);
    windowA.add(const DisablePluginRequested(_pluginId));
    await Future<void>.delayed(const Duration(seconds: 2));
    final afterFirstWave = (loadsA.length, loadsB.length);
    await Future<void>.delayed(const Duration(seconds: 2));
    await subA.cancel();
    await subB.cancel();

    // אין לולאה: אחרי הגל הראשון לא נוספו טעינות.
    expect((loadsA.length, loadsB.length), afterFirstWave);
    expect(loadsB.whereType<PluginSystemLoaded>(), hasLength(1));
    expect(loadsA.whereType<PluginSystemLoaded>().length, lessThanOrEqualTo(2));
    for (final bloc in [windowA, windowB]) {
      final plugins = (bloc.state as PluginSystemLoaded).plugins;
      expect(
        plugins.firstWhere((p) => p.pluginId == _pluginId).savedEnabled,
        isFalse,
      );
    }
    expect(other(windowB).toDbMap(), otherBefore.toDbMap());
    expect(other(windowB).enabled, isTrue);
  });
}
