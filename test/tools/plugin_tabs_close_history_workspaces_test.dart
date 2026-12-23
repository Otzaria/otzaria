import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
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

import '../helpers/memory_settings_cache.dart';

const _pluginId = 'disabled.plugin';
const _calendar = 'builtin.calendar';
const _gematria = 'builtin.gematria';

class _PluginStateBloc extends Cubit<PluginSystemState>
    implements PluginSystemBloc {
  _PluginStateBloc(super.initialState);

  void set(PluginSystemState next) => emit(next);

  @override
  void add(PluginSystemEvent event) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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

class _WorkspaceRepository extends WorkspaceRepository {
  _WorkspaceRepository(List<Workspace> initial, this._activeId)
    : workspaces = List.of(initial);

  List<Workspace> workspaces;
  final String _activeId;

  @override
  Future<(List<Workspace>, String?)> loadWorkspaces() async =>
      (List<Workspace>.of(workspaces), _activeId);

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

InstalledPlugin _plugin({required bool enabled}) => InstalledPlugin(
  pluginId: _pluginId,
  name: 'תוסף',
  version: '1.0.0',
  installPath: '/plugins/$_pluginId',
  entrypointPath: 'index.html',
  enabled: enabled,
  showInTools: true,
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
  installedAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

ToolTab _pluginTab({bool pinned = false}) =>
    ToolTab(toolId: _pluginId, title: 'תוסף', isPinned: pinned);

List<String> _ids(Iterable<OpenedTab> tabs) => [
  for (final tab in tabs.expand(leafPanes))
    tab is ToolTab ? tab.toolId : tab.title,
];

/// #7883 סבב 2 (סקירת PR #8073): הסגירה האוטומטית של כרטיסיות תוסף שהושבת
/// שומרת על היסטוריית הסגירות הידניות ומוציאה אותן גם משולחנות העבודה.
void main() {
  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  Future<
    ({
      TabsBloc tabs,
      _PluginStateBloc plugins,
      WorkspaceBloc? workspaces,
      BuildContext Function() context,
    })
  >
  pump(
    WidgetTester tester,
    List<OpenedTab> initialTabs, {
    _WorkspaceRepository? workspaceRepository,
  }) async {
    late TabsBloc tabsBloc;
    WorkspaceBloc? workspaceBloc;
    await tester.runAsync(() async {
      tabsBloc = TabsBloc(repository: _TabsRepository());
      tabsBloc.add(ReplaceAllTabs(initialTabs, 0));
      await tabsBloc.stream.firstWhere(
        (s) => s.tabs.length == initialTabs.length,
      );
      if (workspaceRepository != null) {
        final bloc = WorkspaceBloc(
          repository: workspaceRepository,
          onWorkspaceTabsChanged: (tabs, index, activePane) async {
            tabsBloc.add(ReplaceAllTabs(tabs, index, activePane: activePane));
          },
        )..add(LoadWorkspaces());
        await bloc.stream.firstWhere((s) => !s.isLoading);
        workspaceBloc = bloc;
      }
    });
    final pluginBloc = _PluginStateBloc(
      PluginSystemLoaded([_plugin(enabled: true)]),
    );
    late BuildContext context;
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TabsBloc>.value(value: tabsBloc),
          BlocProvider<PluginSystemBloc>.value(value: pluginBloc),
          if (workspaceBloc != null)
            BlocProvider<WorkspaceBloc>.value(value: workspaceBloc!),
        ],
        child: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    addTearDown(() async {
      await tester.runAsync(() async {
        await tabsBloc.close();
        await workspaceBloc?.close();
        await pluginBloc.close();
      });
    });
    return (
      tabs: tabsBloc,
      plugins: pluginBloc,
      workspaces: workspaceBloc,
      context: () => context,
    );
  }

  Future<void> settle(WidgetTester tester) => tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 200)),
  );

  /// המשתמש משבית את התוסף, והמאזין של החלון סוגר את הכרטיסיות שלו.
  Future<void> disable(
    WidgetTester tester,
    ({
      TabsBloc tabs,
      _PluginStateBloc plugins,
      WorkspaceBloc? workspaces,
      BuildContext Function() context,
    })
    env,
  ) async {
    env.plugins.set(PluginSystemLoaded([_plugin(enabled: false)]));
    // כמו המאזין של החלון: התוסף יצא עכשיו מרשימת התוספים הפעילים.
    closeUninstalledPluginTabs(env.context(), pluginsRemoved: true);
    await settle(tester);
    // המאזין רץ שוב על כל שינוי ברשימת הכרטיסיות.
    closeUninstalledPluginTabs(env.context());
    await settle(tester);
  }

  Future<void> restoreLast(WidgetTester tester, TabsBloc tabs) async {
    tabs.add(const RestoreLastClosedTab());
    await settle(tester);
  }

  group('היסטוריית הסגירות (פער 1)', () {
    testWidgets(
      'סגירה אוטומטית לא נרשמת: Ctrl+Shift+T מחזיר את הכרטיסייה שנסגרה ידנית',
      (tester) async {
        final manual = ToolTab(toolId: _calendar, title: 'לוח שנה');
        final kept = ToolTab(toolId: _gematria, title: 'גימטריה');
        final env = await pump(tester, [kept, manual, _pluginTab()]);

        env.tabs.add(RemoveTab(manual));
        await settle(tester);
        await disable(tester, env);
        expect(_ids(env.tabs.state.tabs), [_gematria]);

        await restoreLast(tester, env.tabs);
        expect(_ids(env.tabs.state.tabs), containsAll([_gematria, _calendar]));
        expect(_ids(env.tabs.state.tabs), isNot(contains(_pluginId)));
        expect(_ids(env.tabs.recentlyClosedTabs), isNot(contains(_pluginId)));
      },
    );

    testWidgets(
      'רשומה ישנה של תוסף שהושבת אחרי שנסגר ידנית: השחזור מדלג עליה',
      (tester) async {
        final manual = ToolTab(toolId: _calendar, title: 'לוח שנה');
        final kept = ToolTab(toolId: _gematria, title: 'גימטריה');
        final plugin = _pluginTab();
        final env = await pump(tester, [kept, manual, plugin]);

        env.tabs.add(RemoveTab(manual));
        await settle(tester);
        env.tabs.add(RemoveTab(plugin));
        await settle(tester);
        await disable(tester, env);

        await restoreLast(tester, env.tabs);
        expect(_ids(env.tabs.state.tabs), [_gematria, _calendar]);
        expect(env.tabs.recentlyClosedTabs, isEmpty);
      },
    );

    testWidgets('חלונית בטאב מפוצל נסגרת בלי רישום, והאחות יורשת הצמדה', (
      tester,
    ) async {
      final manual = ToolTab(toolId: _calendar, title: 'לוח שנה');
      final sibling = ToolTab(toolId: _gematria, title: 'גימטריה');
      final combined = CombinedTab(rightTab: sibling, leftTab: _pluginTab())
        ..isPinned = true;
      final env = await pump(tester, [combined, manual]);

      env.tabs.add(RemoveTab(manual));
      await settle(tester);
      await disable(tester, env);

      expect(env.tabs.state.tabs.single, same(sibling));
      expect(sibling.isPinned, isTrue);
      expect(_ids(env.tabs.recentlyClosedTabs), [_calendar]);
    });
  });

  group('שולחנות עבודה שמורים (פער 3)', () {
    testWidgets(
      'השבתה מוציאה את הכרטיסיות משולחן אחר; הפעלה מחדש ומעבר לא מחזירים אותן',
      (tester) async {
        final book = ToolTab(toolId: _calendar, title: 'לוח שנה');
        final active = Workspace(
          id: 'a',
          name: 'א',
          tabs: [_pluginTab(pinned: true)],
        );
        final other = Workspace(
          id: 'b',
          name: 'ב',
          tabs: [
            _pluginTab(),
            book,
            CombinedTab(
              rightTab: ToolTab(toolId: _gematria, title: 'גימטריה'),
              leftTab: _pluginTab(),
            ),
          ],
          activeTabIndex: 1,
          isPinned: true,
        );
        final repository = _WorkspaceRepository([active, other], 'a');
        final env = await pump(
          tester,
          [_pluginTab(pinned: true)],
          workspaceRepository: repository,
        );

        await disable(tester, env);
        expect(env.tabs.state.tabs, isEmpty);

        // התוסף מופעל מחדש, ורק אז עוברים לשולחן ב׳.
        env.plugins.set(PluginSystemLoaded([_plugin(enabled: true)]));
        final saved = repository.workspaces.firstWhere((w) => w.id == 'b');
        expect(_ids(saved.tabs), [_calendar, _gematria]);
        expect(saved.activeTabIndex, 0);
        expect(saved.name, 'ב');
        expect(saved.isPinned, isTrue);

        await tester.runAsync(() async {
          env.workspaces!.add(
            SwitchToWorkspace(
              sourceWorkspaceId: 'a',
              targetWorkspaceId: 'b',
              readCurrentTabs: () => (
                tabs: env.tabs.state.tabs,
                activeTabIndex: env.tabs.state.currentTabIndex,
                activePane: null,
              ),
            ),
          );
          await env.workspaces!.stream.firstWhere(
            (s) => s.activeWorkspaceId == 'b' && !s.isChangingTabs,
          );
          await Future<void>.delayed(const Duration(milliseconds: 200));
        });
        expect(_ids(env.tabs.state.tabs), [_calendar, _gematria]);
      },
    );
  });
}
