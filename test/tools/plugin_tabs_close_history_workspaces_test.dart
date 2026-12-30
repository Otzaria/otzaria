import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_tab_closures.dart';
import 'package:otzaria/plugins/view/plugin_actions.dart';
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

  @override
  final repository = PluginRegistryRepository();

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

/// היומן של התהליך בבדיקה (#7883) — בזיכרון.
late PluginTabClosures _closures;

/// המאגר האמיתי (הגיזום לפי היומן), על רשימה בזיכרון במקום המסד.
class _WorkspaceRepository extends WorkspaceRepository {
  _WorkspaceRepository(List<Workspace> initial, this._activeId)
    : workspaces = List.of(initial),
      super(closures: _closures);

  List<Workspace> workspaces;
  final String _activeId;
  int writes = 0;

  @override
  Future<List<Workspace>> readStoredWorkspaces() async =>
      List<Workspace>.of(workspaces);

  @override
  Future<String?> readActiveWorkspaceId() async => _activeId;

  @override
  Future<List<Workspace>> writeStoredWorkspaces(
    List<Workspace> Function(List<Workspace> current) apply,
  ) async {
    writes++;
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
    _closures = PluginTabClosures.memory();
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
    bool loadWorkspaces = true,
    bool Function(String workspaceId)? isOpenInOtherWindow,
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
          isOpenInOtherWindow: isOpenInOtherWindow,
          onWorkspaceTabsChanged: (tabs, index, activePane) async {
            tabsBloc.add(ReplaceAllTabs(tabs, index, activePane: activePane));
          },
        );
        if (loadWorkspaces) {
          bloc.add(LoadWorkspaces());
          await bloc.stream.firstWhere((s) => !s.isLoading);
        }
        workspaceBloc = bloc;
      }
    });
    final pluginBloc = _PluginStateBloc(
      PluginSystemLoaded([_plugin(enabled: true)]),
    );
    final watcher = PluginTabClosureWatcher(
      tabs: tabsBloc,
      plugins: pluginBloc,
      workspaces: workspaceBloc,
      closures: _closures,
    )..start();
    addTearDown(watcher.dispose);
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

  Future<void> record(
    WidgetTester tester,
    String pluginId, {
    required Object origin,
  }) => tester.runAsync(
    () => _closures.record(
      pluginId,
      PluginTabClosureKind.disable,
      origin: origin,
    ),
  );

  Future<void> settle(WidgetTester tester) => tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 200)),
  );

  /// המשתמש משבית את התוסף בחלון הזה: הרשימה מתעדכנת, וההשבתה נרשמת ביומן
  /// (`PluginTabClosures`) שהמאזין של החלון צורך.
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
    await record(tester, _pluginId, origin: env.plugins.repository);
    await settle(tester);
    // המאזין של רשימת הכרטיסיות רץ על כל שינוי בה, ואינו משנה דבר.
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

  testWidgets('QA 7883w: רשימה חלקית (התוסף חסר בה בלי הסרה של המשתמש) — '
      'הכרטיסייה נסגרת כמו ב-dev, ו-Ctrl+Shift+T מחזיר אותה', (tester) async {
    final calendar = ToolTab(toolId: _calendar, title: 'לוח שנה');
    final env = await pump(tester, [calendar, _pluginTab()]);

    env.plugins.set(const PluginSystemLoaded([]));
    closeUninstalledPluginTabs(env.context());
    await settle(tester);
    expect(_ids(env.tabs.state.tabs), [_calendar]);

    await restoreLast(tester, env.tabs);
    expect(_ids(env.tabs.state.tabs), [_calendar, _pluginId]);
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

  group('סבב 3: מחיקה רק באירוע של המשתמש', () {
    Workspace pinnedActive() => Workspace(
      id: 'a',
      name: 'א',
      tabs: [_pluginTab()],
      isPinned: true,
    );

    testWidgets(
      'סעיף 1: שולחן מקובע פעיל ששומר כרטיסיית תוסף שנסגרה ידנית — האזהרה '
      'רואה אותה, וההשבתה מוחקת אותה',
      (tester) async {
        final calendar = ToolTab(toolId: _calendar, title: 'לוח שנה');
        final repository = _WorkspaceRepository([pinnedActive()], 'a');
        final env = await pump(
          tester,
          [calendar, _pluginTab()],
          workspaceRepository: repository,
        );
        env.tabs.add(RemoveTab(env.tabs.state.tabs.last));
        await settle(tester);
        expect(_ids(env.tabs.state.tabs), [_calendar]);

        late bool warns;
        await tester.runAsync(() async {
          warns = await hasOpenPluginTabs(env.context(), [
            _plugin(enabled: true),
          ]);
        });
        expect(warns, isTrue);
        // בלי אישור לא נשלח אירוע, ולכן כלום לא נמחק.
        expect(_ids(repository.workspaces.single.tabs), [_pluginId]);
        expect(repository.writes, 0);

        await disable(tester, env);
        expect(repository.workspaces.single.tabs, isEmpty);
        expect(repository.workspaces.single.isPinned, isTrue);
      },
    );

    testWidgets('סעיף 2: התוסף הושבת לפני ש-WorkspaceBloc נטען — אחרי טעינה, '
        'הפעלה מחדש ומעבר הכרטיסייה לא חוזרת', (tester) async {
      final other = Workspace(
        id: 'b',
        name: 'ב',
        tabs: [
          _pluginTab(),
          ToolTab(toolId: _calendar, title: 'לוח שנה'),
        ],
      );
      final repository = _WorkspaceRepository([
        Workspace(id: 'a', name: 'א', tabs: const []),
        other,
      ], 'a');
      final env = await pump(
        tester,
        const [],
        workspaceRepository: repository,
        loadWorkspaces: false,
      );
      expect(env.workspaces!.state.isLoading, isTrue);

      await disable(tester, env);
      await tester.runAsync(() async {
        env.workspaces!.add(LoadWorkspaces());
        await env.workspaces!.stream.firstWhere((s) => !s.isLoading);
      });
      env.plugins.set(PluginSystemLoaded([_plugin(enabled: true)]));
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

      expect(_ids(env.tabs.state.tabs), [_calendar]);
    });

    testWidgets('סעיף 2 (חלון אחר): רק החלון שבו הושבת התוסף כותב לשולחנות', (
      tester,
    ) async {
      final repository = _WorkspaceRepository([pinnedActive()], 'a');
      final env = await pump(
        tester,
        [_pluginTab()],
        workspaceRepository: repository,
      );

      // האירוע הגיע מחלון אחר (מאגר אחר): נסגרת רק הכרטיסייה החיה.
      await record(tester, _pluginId, origin: PluginRegistryRepository());
      await settle(tester);

      expect(env.tabs.state.tabs, isEmpty);
      expect(repository.writes, 0);
    });

    testWidgets('סעיף 3 (בסקירה ו): בלי השבתה אין כתיבה לשולחנות — בעלייה, '
        'במעבר טאבים, בשינוי הרשימה ובאירוע של תוסף בלי כרטיסיות', (
      tester,
    ) async {
      final repository = _WorkspaceRepository([
        pinnedActive(),
        Workspace(id: 'b', name: 'ב', tabs: [_pluginTab()]),
      ], 'a');
      final calendar = ToolTab(toolId: _calendar, title: 'לוח שנה');
      final env = await pump(
        tester,
        [calendar, _pluginTab()],
        workspaceRepository: repository,
      );

      env.tabs.add(const SetCurrentTab(1));
      await settle(tester);
      env.tabs.add(RemoveTab(calendar));
      await settle(tester);
      env.plugins.set(PluginSystemLoaded([_plugin(enabled: false)]));
      closeUninstalledPluginTabs(env.context());
      env.plugins.set(const PluginSystemLoaded([]));
      closeUninstalledPluginTabs(env.context());
      await settle(tester);
      await record(tester, 'no.tabs.plugin', origin: env.plugins.repository);
      await settle(tester);

      expect(repository.writes, 0);
      expect(_ids(repository.workspaces.expand((w) => w.tabs)), [
        _pluginId,
        _pluginId,
      ]);
    });

    for (final loaded in [true, false]) {
      testWidgets(
        'QA 7883w: שולחן פעיל לא מקובע — העותק השמור מתיישן עד היציאה ממנו, '
        'ולכן כרטיסייה שנסגרה ידנית אינה מקפיצה אזהרה '
        '(${loaded ? 'אחרי' : 'לפני'} טעינת השולחנות)',
        (tester) async {
          final calendar = ToolTab(toolId: _calendar, title: 'לוח שנה');
          final repository = _WorkspaceRepository([
            Workspace(id: 'a', name: 'א', tabs: [_pluginTab()]),
          ], 'a');
          final env = await pump(
            tester,
            [calendar, _pluginTab()],
            workspaceRepository: repository,
            loadWorkspaces: loaded,
          );
          env.tabs.add(RemoveTab(env.tabs.state.tabs.last));
          await settle(tester);

          late bool warns;
          await tester.runAsync(() async {
            warns = await hasOpenPluginTabs(env.context(), [
              _plugin(enabled: true),
            ]);
          });
          expect(warns, isFalse);
        },
      );
    }

    testWidgets('QA 7883w: השולחן הפעיל של חלון מוצג אחר — שם קובעות '
        'הכרטיסיות החיות של אותו חלון, ולא העותק השמור', (tester) async {
      final repository = _WorkspaceRepository([
        Workspace(id: 'a', name: 'א', tabs: const []),
        Workspace(id: 'b', name: 'ב', tabs: [_pluginTab()]),
        Workspace(id: 'c', name: 'ג', tabs: [_pluginTab()], isPinned: true),
      ], 'a');
      Future<bool> warns(WidgetTester tester, String openElsewhere) async {
        final env = await pump(
          tester,
          const [],
          workspaceRepository: repository,
          isOpenInOtherWindow: (id) => id == openElsewhere,
        );
        late bool result;
        await tester.runAsync(() async {
          result = await hasOpenPluginTabs(env.context(), [
            _plugin(enabled: true),
          ]);
        });
        return result;
      }

      // ב׳ פתוח בחלון אחר ואינו מקובע; ג׳ מקובע, ולכן העותק השמור שלו קובע.
      expect(await warns(tester, 'b'), isTrue);
      repository.workspaces.removeLast();
      expect(await warns(tester, 'b'), isFalse);
      expect(await warns(tester, 'none'), isTrue);
    });
  });
}
