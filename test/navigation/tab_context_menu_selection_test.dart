import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';
import 'package:otzaria/core/windowing/window_manager_app_window_controller.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/view/custom_title_bar.dart';
import 'package:otzaria/navigation/view/reading_tabs_side_panel.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/work_status/work_status_cubit.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_event.dart';
import 'package:otzaria/workspaces/workspace.dart';
import 'package:otzaria/workspaces/workspace_repository.dart';

import '../helpers/memory_settings_cache.dart';
import '../test_helpers/stub_settings_bloc.dart';

/// תפריט ההקשר על כרטיסיה שבתוך בחירה מרובה: הצמדה ו"סגור את האחרים" חלים
/// על כל הקבוצה, כמו "סגור" ו"העבר לשולחן עבודה" (issue #6739). דרך הרצועה,
/// התפריט וה-TabsBloc האמיתיים.
void main() {
  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  for (final onSide in [false, true]) {
    final strip = onSide ? 'עמודה בצד' : 'רצועה עליונה';

    testWidgets('$strip: "הצמד כרטיסייה" מצמיד את כל הנבחרות', (tester) async {
      final bloc = await _pumpStrip(tester, onSide: onSide);
      await _ctrlClick(tester, 'ספר ב');

      await _menuAction(tester, 'ספר ב', 'הצמד כרטיסייה');

      expect(_pinned(bloc), ['ספר א', 'ספר ב']);
      expect(bloc.state.selectedTabs.map((t) => t.title), ['ספר א', 'ספר ב']);
    });

    testWidgets('$strip: "בטל הצמדת כרטיסייה" משחרר את כל הנבחרות', (
      tester,
    ) async {
      final bloc = await _pumpStrip(
        tester,
        onSide: onSide,
        pinned: {'ספר א', 'ספר ב', 'ספר ג'},
      );
      await _ctrlClick(tester, 'ספר ב');

      await _menuAction(tester, 'ספר א', 'בטל הצמדת כרטיסייה');

      expect(_pinned(bloc), ['ספר ג']);
    });

    testWidgets(
      '$strip: קבוצה מעורבת מקבלת את מצב הכרטיסיה שנלחצה (כמו בדפדפן)',
      (tester) async {
        final bloc = await _pumpStrip(
          tester,
          onSide: onSide,
          pinned: {'ספר א'},
        );
        await _ctrlClick(tester, 'ספר ב');
        await _ctrlClick(tester, 'ספר ג');

        await _menuAction(tester, 'ספר ב', 'הצמד כרטיסייה');
        expect(_pinned(bloc), ['ספר א', 'ספר ב', 'ספר ג']);

        bloc.state.tabs[2].isPinned = false;
        await _menuAction(tester, 'ספר א', 'בטל הצמדת כרטיסייה');
        expect(_pinned(bloc), isEmpty);
      },
    );

    testWidgets(
      '$strip: "סגור את האחרים" שומר את כל הנבחרות, ושחזור מחזיר את הסגורות',
      (tester) async {
        final bloc = await _pumpStrip(tester, onSide: onSide);
        await _ctrlClick(tester, 'ספר ג');

        await _menuAction(tester, 'ספר ג', 'סגור את האחרים');

        expect(bloc.state.tabs.map((t) => t.title), ['ספר א', 'ספר ג']);
        expect(bloc.state.currentTab!.title, 'ספר ג');
        expect(bloc.state.selectedTabs.map((t) => t.title), ['ספר א', 'ספר ג']);

        for (var i = 0; i < 2; i++) {
          bloc.add(const RestoreLastClosedTab());
          await tester.pumpAndSettle();
        }
        expect(bloc.state.tabs.map((t) => t.title), [
          'ספר א',
          'ספר ב',
          'ספר ג',
          'ספר ד',
        ]);
      },
    );

    testWidgets('$strip: כרטיסיה מחוץ לבחירה — הפעולות חלות רק עליה', (
      tester,
    ) async {
      final bloc = await _pumpStrip(tester, onSide: onSide);
      await _ctrlClick(tester, 'ספר ב');

      await _menuAction(tester, 'ספר ד', 'הצמד כרטיסייה');
      expect(_pinned(bloc), ['ספר ד']);

      await _menuAction(tester, 'ספר ג', 'סגור את האחרים');
      expect(bloc.state.tabs.map((t) => t.title), ['ספר ג', 'ספר ד']);
      expect(bloc.state.selectedTabs, isEmpty);
    });
  }
}

List<String> _pinned(TabsBloc bloc) =>
    bloc.state.tabs.where((t) => t.isPinned).map((t) => t.title).toList();

Future<void> _ctrlClick(WidgetTester tester, String title) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.tap(find.text(title), warnIfMissed: false);
  await tester.pumpAndSettle();
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
}

/// קליק ימני על [title] ובחירת [action] מתפריט ההקשר.
Future<void> _menuAction(
  WidgetTester tester,
  String title,
  String action,
) async {
  await tester.tapAt(
    tester.getCenter(find.text(title)),
    buttons: kSecondaryMouseButton,
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(action));
  await tester.pumpAndSettle();
}

Future<TabsBloc> _pumpStrip(
  WidgetTester tester, {
  required bool onSide,
  Set<String> pinned = const {},
}) async {
  tester.view.physicalSize = const Size(1200, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final initialTabs = [
    for (final letter in ['א', 'ב', 'ג', 'ד'])
      _StubTab('ספר $letter')..isPinned = pinned.contains('ספר $letter'),
  ];
  final tabsBloc = TabsBloc(
    repository: _MemoryTabsRepository(initialTabs),
    disposeDelay: Duration.zero,
  )..add(LoadTabs());
  await tabsBloc.stream.firstWhere((s) => s.tabs.length == initialTabs.length);

  final workspaceBloc = WorkspaceBloc(repository: _MemoryWorkspaceRepository())
    ..add(LoadWorkspaces());
  await workspaceBloc.stream.firstWhere((s) => !s.isLoading);

  final settingsBloc = StubSettingsBloc(
    SettingsState.initial().copyWith(
      readingTabsPlacement: onSide
          ? SettingsRepository.readingTabsPlacementSide
          : SettingsRepository.readingTabsPlacementTop,
    ),
  );
  final historyBloc = _StubHistoryBloc();
  final navigationBloc = _StubNavigationBloc(
    const NavigationState(currentScreen: Screen.reading),
  );
  final pluginSystemBloc = _StubPluginSystemBloc();
  addTearDown(() async {
    await tabsBloc.close();
    await workspaceBloc.close();
    await settingsBloc.close();
    await historyBloc.close();
    await navigationBloc.close();
    await pluginSystemBloc.close();
  });

  await tester.pumpWidget(
    AppWindowScope(
      controller: const WindowManagerAppWindowController(),
      geometry: const WindowManagerAppWindowController(),
      child: MultiBlocProvider(
        providers: [
          BlocProvider<WorkStatusCubit>(create: (_) => WorkStatusCubit()),
          BlocProvider<TabsBloc>.value(value: tabsBloc),
          BlocProvider<WorkspaceBloc>.value(value: workspaceBloc),
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          BlocProvider<HistoryBloc>.value(value: historyBloc),
          BlocProvider<NavigationBloc>.value(value: navigationBloc),
          BlocProvider<PluginSystemBloc>.value(value: pluginSystemBloc),
          BlocProvider<WindowFullscreenCubit>(
            create: (_) =>
                WindowFullscreenCubit(initial: false, persist: (_) async {}),
          ),
        ],
        child: MaterialApp(
          navigatorKey: AppWindowKeys.current.navigator,
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: onSide
                  ? const ReadingTabsSidePanel(
                      show: true,
                      child: SizedBox.expand(),
                    )
                  : SizedBox(
                      width: 900,
                      child: CustomTitleBar(onReadingSettingsPressed: () {}),
                    ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return tabsBloc;
}

class _MemoryWorkspaceRepository extends WorkspaceRepository {
  final _workspaces = [Workspace(name: 'ראשי', tabs: const [])];

  @override
  Future<(List<Workspace>, String?)> loadWorkspaces() async =>
      (List<Workspace>.of(_workspaces), _workspaces.first.id);

  @override
  Future<void> saveActiveWorkspaceId(String? id) async {}
}

class _StubTab extends OpenedTab {
  _StubTab(super.title);

  @override
  OpenedTab clone() => _StubTab(title)..isPinned = isPinned;

  @override
  Map<String, dynamic> toJson() => {
    'type': 'TextBookTab',
    'title': title,
    'initalIndex': 0,
    'commentators': <String>[],
  };
}

class _MemoryTabsRepository extends TabsRepository {
  _MemoryTabsRepository(this._tabs);

  final List<OpenedTab> _tabs;

  @override
  List<OpenedTab> loadTabs({bool newRuntime = false}) => _tabs;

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

class _StubHistoryBloc extends Cubit<HistoryState> implements HistoryBloc {
  _StubHistoryBloc() : super(HistoryInitial());

  @override
  void add(HistoryEvent event) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubNavigationBloc extends Cubit<NavigationState>
    implements NavigationBloc {
  _StubNavigationBloc(super.initialState);

  @override
  void add(NavigationEvent event) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubPluginSystemBloc extends Cubit<PluginSystemState>
    implements PluginSystemBloc {
  _StubPluginSystemBloc() : super(PluginSystemInitial());

  @override
  void add(PluginSystemEvent event) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
