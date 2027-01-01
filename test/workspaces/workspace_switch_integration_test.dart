import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/lists/compact_list_row.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/core/user_state/user_state_list_store.dart';
import 'package:otzaria/core/user_state/window_session_store.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_controller.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_dock.dart';
import 'package:otzaria/navigation/navigation_repository.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/text_book/utils/reading_position.dart';
import 'package:otzaria/plugins/services/plugin_restore_state_store.dart';
import 'package:otzaria/plugins/services/plugin_unsaved_changes_registry.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_event.dart';
import 'package:otzaria/workspaces/view/workspaces_view.dart';
import 'package:otzaria/workspaces/workspace.dart';
import 'package:otzaria/workspaces/workspace_repository.dart';

import '../helpers/memory_settings_cache.dart';

PdfBookTab leaf(String title) => PdfBookTab(
  book: PdfBook(title: title, path: '/nonexistent/$title.pdf'),
  pageNumber: 1,
);

/// מפרק את המסך, וממתין לשחרור המושהה של הכרטיסיות שהוחלפו.
Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late UserStateDatabase database;
  late UserStateListStore store;
  late _ControlledWorkspaceRepository repository;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    dir = Directory.systemTemp.createTempSync('workspace_integration_');
    database = UserStateDatabase.openAt('${dir.path}/state.db');
    UserStateDatabase.debugWriteInline = true;
    store = UserStateListStore(database: database);
    repository = _ControlledWorkspaceRepository(
      store: store,
      sessions: WindowSessionStore(database: database),
      slot: () => 1,
    );
  });

  tearDown(() {
    store.dispose();
    database.close();
    UserStateDatabase.debugWriteInline = false;
    dir.deleteSync(recursive: true);
  });

  Future<WorkspaceBloc> load(List<Workspace> workspaces) async {
    await repository.replaceWorkspaces(workspaces, workspaces.first.id);
    final bloc = WorkspaceBloc(repository: repository)..add(LoadWorkspaces());
    await bloc.stream.firstWhere((s) => !s.isLoading);
    addTearDown(bloc.close);
    return bloc;
  }

  test(
    'SQLite: pinned snapshot keeps split pane, index, zoom and independent copies',
    () async {
      final right = leaf('ימין')..savedZoom = 1.4;
      final left = leaf('שמאל')..savedZoom = 2.3;
      final split = CombinedTab(
        rightTab: right,
        leftTab: left,
        splitRatio: 0.3,
      );
      final fixed = Workspace(name: 'קבוע', tabs: [], isPinned: false);
      final other = Workspace(name: 'אחר', tabs: []);
      final bloc = await load([fixed, other]);
      final done = bloc.stream.firstWhere((s) => s.workspaces.first.isPinned);
      bloc.add(
        SetWorkspacePinned(
          workspaceId: fixed.id,
          isPinned: true,
          tabsToSave: [leaf('קודם'), split],
          tabIndexToSave: 1,
          activePaneToSave: kLeftPaneSide,
        ),
      );
      await done;
      right.savedZoom = 8.8;
      left.pageNumber = 9;
      final switched = bloc.stream.firstWhere(
        (s) => s.activeWorkspaceId == other.id,
      );
      bloc.add(
        SwitchToWorkspace(
          sourceWorkspaceId: bloc.state.activeWorkspaceId,
          targetWorkspaceId: other.id,
          readCurrentTabs: () => (
            tabs: [leaf('זמני')],
            activeTabIndex: 0,
            activePane: null,
          ),
        ),
      );
      await switched;
      final saved = (await repository.loadWorkspaces()).$1.first;
      expect(saved.tabs.map((t) => t.title), ['קודם', split.title]);
      final restored = saved.tabs.last as CombinedTab;
      expect(saved.activeTabIndex, 1);
      expect(saved.activePane, kLeftPaneSide);
      expect(restored.splitRatio, 0.3);
      expect((restored.rightTab as PdfBookTab).savedZoom, 1.4);
      expect((restored.leftTab as PdfBookTab).pageNumber, 1);
    },
  );

  test(
    'SQLite: אותו ספר בשני שולחנות שומר מיקום נפרד בכל מעבר (issue #2818)',
    () async {
      TextBookTab beitza(int line) => TextBookTab(
        book: TextBook(title: 'ביצה'),
        index: line,
        initialReadingAnchor: ReadingAnchor(line: line),
      );
      final first = Workspace(name: 'סדר א', tabs: [beitza(25)]);
      final second = Workspace(name: 'סדר ב', tabs: [beitza(3)]);
      await repository.replaceWorkspaces([first, second], first.id);
      var open = <OpenedTab>[beitza(25)];
      final bloc = WorkspaceBloc(
        repository: repository,
        onWorkspaceTabsChanged: (tabs, _, _) async => open = tabs,
      )..add(LoadWorkspaces());
      addTearDown(bloc.close);
      await bloc.stream.firstWhere((s) => !s.isLoading);

      Future<int> switchTo(Workspace target, {required int navigateTo}) async {
        await (open.single as TextBookTab).lines.jumpToLine(navigateTo);
        final switched = bloc.stream.firstWhere(
          (s) => s.activeWorkspaceId == target.id,
        );
        bloc.add(
          SwitchToWorkspace(
            sourceWorkspaceId: bloc.state.activeWorkspaceId,
            targetWorkspaceId: target.id,
            readCurrentTabs: () => (
              tabs: open,
              activeTabIndex: 0,
              activePane: null,
            ),
          ),
        );
        await switched;
        return (open.single as TextBookTab).lines.captureAnchor()!.line;
      }

      expect(await switchTo(second, navigateTo: 26), 3);
      expect(await switchTo(first, navigateTo: 4), 26);
      expect(await switchTo(second, navigateTo: 27), 4);
      expect(await switchTo(first, navigateTo: 5), 27);
    },
  );

  test(
    'SQLite: explicit snapshot save survives later departure; unpin restores normal stash',
    () async {
      final fixed = Workspace(
        name: 'קבוע',
        tabs: [leaf('ישן')],
        isPinned: true,
      );
      final other = Workspace(name: 'אחר', tabs: []);
      final bloc = await load([fixed, other]);
      var done = bloc.stream.firstWhere(
        (s) => s.workspaces.first.tabs.single.title == 'חדש',
      );
      bloc.add(
        UpdateCurrentWorkspaceTabs(
          sourceWorkspaceId: fixed.id,
          tabs: [leaf('חדש')],
          activeTabIndex: 0,
        ),
      );
      await done;
      done = bloc.stream.firstWhere((s) => !s.workspaces.first.isPinned);
      bloc.add(SetWorkspacePinned(workspaceId: fixed.id, isPinned: false));
      await done;
      done = bloc.stream.firstWhere((s) => s.activeWorkspaceId == other.id);
      bloc.add(
        SwitchToWorkspace(
          sourceWorkspaceId: bloc.state.activeWorkspaceId,
          targetWorkspaceId: other.id,
          readCurrentTabs: () => (
            tabs: [leaf('אחרי ביטול')],
            activeTabIndex: 0,
            activePane: null,
          ),
        ),
      );
      await done;
      expect(
        (await repository.loadWorkspaces()).$1.first.tabs.single.title,
        'אחרי ביטול',
      );
    },
  );

  test(
    'SQLite: מצב השחזור של תוסף עובר הלוך-חזור בין שולחנות, גם אחרי שחרור הטאב שעזב',
    () async {
      final store = PluginRestoreStateStore.instance;
      final first = Workspace(name: 'א', tabs: []);
      final second = Workspace(name: 'ב', tabs: []);
      await repository.replaceWorkspaces([first, second], first.id);
      List<OpenedTab>? opened;
      final bloc = WorkspaceBloc(
        repository: repository,
        onWorkspaceTabsChanged: (tabs, _, _) async => opened = tabs,
      )..add(LoadWorkspaces());
      addTearDown(bloc.close);
      await bloc.stream.firstWhere((s) => !s.isLoading);

      final live = ToolTab(toolId: 'com.example.plugin', title: 'תוסף');
      store.set(
        (pluginId: live.toolId, instanceId: live.instanceId),
        {
          'screen': 'list',
        },
      );
      addTearDown(() => store.removeInstanceId(live.instanceId));

      var switched = bloc.stream.firstWhere(
        (s) => s.activeWorkspaceId == second.id,
      );
      bloc.add(
        SwitchToWorkspace(
          sourceWorkspaceId: bloc.state.activeWorkspaceId,
          targetWorkspaceId: second.id,
          readCurrentTabs: () => (
            tabs: [live],
            activeTabIndex: 0,
            activePane: null,
          ),
        ),
      );
      await switched;
      switched = bloc.stream.firstWhere((s) => s.activeWorkspaceId == first.id);
      bloc.add(
        SwitchToWorkspace(
          sourceWorkspaceId: bloc.state.activeWorkspaceId,
          targetWorkspaceId: first.id,
          readCurrentTabs: () => (
            tabs: const [],
            activeTabIndex: 0,
            activePane: null,
          ),
        ),
      );
      await switched;
      // ה-dispose המושהה (350ms) של הטאב שעזב מגיע אחרי שהעותק כבר נפתח.
      live.dispose();

      final back = opened!.single as ToolTab;
      final backKey = (pluginId: back.toolId, instanceId: back.instanceId);
      addTearDown(() => store.remove(backKey));
      expect(store.stateOf(backKey), {'screen': 'list'});
    },
  );

  test(
    'SQLite: moving out preserves source snapshot and moving into pinned appends',
    () async {
      final fixed = Workspace(
        name: 'קבוע',
        tabs: [leaf('מקור')],
        isPinned: true,
      );
      final other = Workspace(name: 'אחר', tabs: [leaf('יעד')], isPinned: true);
      final bloc = await load([fixed, other]);
      final moved = bloc.stream.firstWhere(
        (s) => s.workspaces.last.tabs.length == 2,
      );
      final moving = leaf('מועבר');
      bloc.add(
        MoveTabsToWorkspace(
          sourceWorkspaceId: fixed.id,
          tabs: [moving],
          targetWorkspaceId: other.id,
          readCurrentTabs: () => (
            tabs: [moving],
            activeTabIndex: 0,
            activePane: null,
          ),
        ),
      );
      await moved;
      final saved = (await repository.loadWorkspaces()).$1;
      expect(saved.first.tabs.single.title, 'מקור');
      expect(saved.last.tabs.map((t) => t.title), ['יעד', 'מועבר']);
    },
  );

  test(
    'SQLite: pin from a second connection is authoritative when the first leaves',
    () async {
      final fixed = Workspace(name: 'קבוע', tabs: [leaf('שמירה')]);
      final other = Workspace(name: 'אחר', tabs: []);
      final bloc = await load([fixed, other]);
      final db2 = UserStateDatabase.openAt('${dir.path}/state.db');
      final store2 = UserStateListStore(database: db2);
      final repo2 = WorkspaceRepository(
        store: store2,
        slot: () => 2,
        sessions: WindowSessionStore(database: db2),
      );
      await repo2.mutateWorkspaces(
        (ws) => ws
            .map((w) => w.id == fixed.id ? w.copyWith(isPinned: true) : w)
            .toList(),
      );
      final switched = bloc.stream.firstWhere(
        (s) => s.activeWorkspaceId == other.id,
      );
      bloc.add(
        SwitchToWorkspace(
          sourceWorkspaceId: bloc.state.activeWorkspaceId,
          targetWorkspaceId: other.id,
          readCurrentTabs: () => (
            tabs: [leaf('זמני')],
            activeTabIndex: 0,
            activePane: null,
          ),
        ),
      );
      await switched;
      final saved = (await repo2.loadWorkspaces()).$1.first;
      expect(saved.isPinned, isTrue);
      expect(saved.tabs.single.title, 'שמירה');
      store2.dispose();
      db2.close();
    },
  );

  Future<_FlyoutHarness> openFlyout(
    WidgetTester tester, {
    required List<Workspace> workspaces,
    List<OpenedTab> liveTabs = const [],
    Screen screen = Screen.settings,
    Completer<void>? replaceGate,
    Completer<void>? afterReplaceGate,
  }) async {
    await repository.replaceWorkspaces(workspaces, workspaces.first.id);
    final harness = _FlyoutHarness(repository, replaceGate, afterReplaceGate);
    addTearDown(() async {
      // בדיקה שנכשלה לפני שחרור השער לא תיתקע בסגירת ה-bloc.
      for (final gate in [?replaceGate, ?afterReplaceGate]) {
        if (!gate.isCompleted) gate.complete();
      }
      await harness.close();
    });
    if (liveTabs.isNotEmpty) {
      final loaded = harness.tabs.stream.firstWhere((s) => s.tabs.isNotEmpty);
      harness.tabs.add(ReplaceAllTabs(liveTabs, 0));
      await loaded;
    }
    if (harness.navigation.state.currentScreen != screen) {
      final navigated = harness.navigation.stream.firstWhere(
        (s) => s.currentScreen == screen,
      );
      harness.navigation.add(NavigateToScreen(screen));
      await navigated;
    }
    final loaded = harness.workspace.stream.firstWhere((s) => !s.isLoading);
    harness.workspace.add(LoadWorkspaces());
    await loaded;
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(harness.widget);
    final flyouts = TitleBarFlyoutController.current
      ..open(TitleBarFlyout.workspaces);
    addTearDown(flyouts.close);
    await tester.pumpAndSettle();
    return harness;
  }

  for (final pinned in [false, true]) {
    for (final snapshotHasBooks in [true, false]) {
      testWidgets(
        'active workspace reload uses restored tabs: pinned=$pinned, savedBooks=$snapshotHasBooks',
        (tester) async {
          final liveTabs = snapshotHasBooks
              ? <OpenedTab>[]
              : [leaf('ספר זמני')];
          final harness = await openFlyout(
            tester,
            workspaces: [
              Workspace(
                name: 'קבוע',
                tabs: snapshotHasBooks ? [leaf('ספר שמור')] : [],
                isPinned: pinned,
              ),
            ],
            liveTabs: liveTabs,
          );
          await tester.tap(_tile('קבוע'));
          await tester.pumpAndSettle();
          final hasBooks = pinned ? snapshotHasBooks : liveTabs.isNotEmpty;
          expect(harness.tabs.state.tabs.isNotEmpty, hasBooks);
          // גם בלי ספרים: המצב הריק של הקריאה הוא דף הפתיחה.
          expect(harness.navigation.state.currentScreen, Screen.reading);
          expect(find.byType(WorkspacesView), findsNothing);
          await _unmount(tester);
        },
      );
    }
  }

  testWidgets(
    'navigation waits for replacement and uses fresh remote snapshot',
    (tester) async {
      final gate = Completer<void>();
      final target = Workspace(name: 'יעד', tabs: []);
      final harness = await openFlyout(
        tester,
        workspaces: [
          Workspace(name: 'מקור', tabs: []),
          target,
        ],
        replaceGate: gate,
      );
      await repository.mutateWorkspaces(
        (ws) => ws
            .map(
              (w) => w.id == target.id
                  ? w.copyWith(tabs: [leaf('נוסף בחלון אחר')], isPinned: true)
                  : w,
            )
            .toList(),
      );
      await tester.tap(_tile('יעד'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(harness.navigation.state.currentScreen, Screen.settings);
      expect(find.byType(WorkspacesView), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
      expect(harness.workspace.state.activeWorkspaceId, target.id);
      expect(harness.tabs.state.tabs.single.title, 'נוסף בחלון אחר');
      expect(harness.navigation.state.currentScreen, Screen.reading);
      await _unmount(tester);
    },
  );

  testWidgets('save failure preserves live tabs, screen and flyout', (
    tester,
  ) async {
    final source = Workspace(name: 'מקור', tabs: []);
    final harness = await openFlyout(
      tester,
      workspaces: [
        source,
        Workspace(name: 'יעד', tabs: []),
      ],
      liveTabs: [leaf('חי')],
      screen: Screen.reading,
    );
    repository.failWrite = true;
    await tester.tap(_tile('יעד'));
    await tester.pumpAndSettle();
    expect(harness.workspace.state.error, isNotNull);
    expect(harness.workspace.state.activeWorkspaceId, source.id);
    expect(harness.tabs.state.tabs.single.title, 'חי');
    expect(harness.navigation.state.currentScreen, Screen.reading);
    expect(find.byType(WorkspacesView), findsOneWidget);
    await _unmount(tester);
  });

  testWidgets('target removed remotely does not navigate or close the flyout', (
    tester,
  ) async {
    final source = Workspace(name: 'מקור', tabs: []);
    final target = Workspace(name: 'יעד', tabs: [leaf('יעד')]);
    final harness = await openFlyout(tester, workspaces: [source, target]);
    await repository.mutateWorkspaces(
      (ws) => ws.where((w) => w.id != target.id).toList(),
    );
    await tester.tap(_tile('יעד'));
    await tester.pumpAndSettle();
    expect(harness.workspace.state.activeWorkspaceId, source.id);
    expect(harness.tabs.state.tabs, isEmpty);
    expect(harness.navigation.state.currentScreen, Screen.settings);
    expect(find.byType(WorkspacesView), findsOneWidget);
    await _unmount(tester);
  });

  testWidgets(
    'cancel unsaved changes leaves pinned snapshot and screen intact',
    (tester) async {
      final plugin = ToolTab(toolId: 'example.plugin', title: 'שינויים');
      final key = (pluginId: plugin.toolId, instanceId: plugin.instanceId);
      PluginUnsavedChangesRegistry.instance.set(key, hasChanges: true);
      addTearDown(
        () => PluginUnsavedChangesRegistry.instance.removeInstance(key),
      );
      final pinned = Workspace(name: 'קבוע', tabs: [], isPinned: true);
      final harness = await openFlyout(
        tester,
        workspaces: [pinned],
        liveTabs: [plugin],
        screen: Screen.reading,
      );
      await tester.tap(_tile('קבוע'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ביטול'));
      await tester.pumpAndSettle();
      expect(harness.tabs.state.tabs.single, same(plugin));
      expect(harness.navigation.state.currentScreen, Screen.reading);
      expect(harness.workspace.state.activeWorkspaceId, pinned.id);
      expect((await repository.loadWorkspaces()).$1.single.tabs, isEmpty);
      expect(find.byType(WorkspacesView), findsOneWidget);
      PluginUnsavedChangesRegistry.instance.removeInstance(key);
      await tester.tap(_tile('קבוע'));
      await tester.pumpAndSettle();
      expect(harness.tabs.state.tabs, isEmpty);
      expect(harness.navigation.state.currentScreen, Screen.reading);
      expect(find.byType(WorkspacesView), findsNothing);
      await _unmount(tester);
    },
  );

  testWidgets('confirmation saves fresh live tabs and pin state', (
    tester,
  ) async {
    final plugin = ToolTab(toolId: 'example.plugin', title: 'שינויים');
    final key = (pluginId: plugin.toolId, instanceId: plugin.instanceId);
    PluginUnsavedChangesRegistry.instance.set(key, hasChanges: true);
    addTearDown(
      () => PluginUnsavedChangesRegistry.instance.removeInstance(key),
    );
    final source = Workspace(name: 'מקור', tabs: [], isPinned: true);
    final target = Workspace(name: 'יעד', tabs: []);
    final harness = await openFlyout(
      tester,
      workspaces: [source, target],
      liveTabs: [plugin],
      screen: Screen.reading,
    );
    await tester.tap(_tile('יעד'));
    await tester.pumpAndSettle();
    final live = leaf('נוסף בזמן האישור');
    harness.tabs.add(AddTab(live));
    await tester.pumpAndSettle();
    await repository.mutateWorkspaces(
      (ws) => ws
          .map((w) => w.id == source.id ? w.copyWith(isPinned: false) : w)
          .toList(),
    );
    await tester.tap(find.text('סגור בכל זאת'));
    await tester.pumpAndSettle();
    final saved = (await repository.loadWorkspaces()).$1.first;
    expect(saved.isPinned, isFalse);
    expect(saved.tabs.map((t) => t.title), ['שינויים', 'נוסף בזמן האישור']);
    expect(saved.activeTabIndex, 1);
    expect(harness.workspace.state.activeWorkspaceId, target.id);
    expect(harness.navigation.state.currentScreen, Screen.reading);
    await _unmount(tester);
  });

  testWidgets(
    'closing the flyout during replacement still navigates to the tabs',
    (
      tester,
    ) async {
      final gate = Completer<void>();
      final harness = await openFlyout(
        tester,
        workspaces: [
          Workspace(name: 'קבוע', tabs: [leaf('קבוע')], isPinned: true),
        ],
        replaceGate: gate,
      );
      await tester.tap(_tile('קבוע'));
      await tester.pump();
      TitleBarFlyoutController.current.close();
      await tester.pump();
      gate.complete();
      await tester.pumpAndSettle();
      expect(harness.navigation.state.currentScreen, Screen.reading);
      expect(find.byType(WorkspacesView), findsNothing);
      await _unmount(tester);
    },
  );

  testWidgets('multiple taps during replacement perform a single switch', (
    tester,
  ) async {
    final gate = Completer<void>();
    final harness = await openFlyout(
      tester,
      workspaces: [
        Workspace(name: 'מקור', tabs: []),
        Workspace(name: 'יעד', tabs: [leaf('יעד')]),
        Workspace(name: 'אחר', tabs: []),
      ],
      replaceGate: gate,
    );
    await tester.tap(_tile('יעד'));
    await tester.pump();
    await tester.tap(_tile('אחר'));
    await tester.pump();
    gate.complete();
    await tester.pumpAndSettle();
    expect(harness.replacements, 1);
    expect(harness.navigation.state.currentScreen, Screen.reading);
    expect(harness.workspace.state.activeWorkspace!.name, 'יעד');
    expect(find.byType(WorkspacesView), findsNothing);
    await _unmount(tester);
  });

  for (final pinned in [false, true]) {
    testWidgets(
      'snapshot capture is disabled while a move waits behind another write: pinned=$pinned',
      (tester) async {
        final source = Workspace(
          name: 'מקור',
          tabs: [leaf('תמונה קבועה')],
          isPinned: pinned,
        );
        final target = Workspace(name: 'יעד', tabs: []);
        final moving = leaf('מועבר');
        final remaining = leaf('נשאר');
        final harness = await openFlyout(
          tester,
          workspaces: [source, target],
          liveTabs: [moving, remaining],
        );
        final gate = Completer<void>();
        addTearDown(() {
          if (!gate.isCompleted) gate.complete();
        });
        repository.nextWriteGate = gate;
        harness.workspace.add(
          RenameWorkspace(workspaceId: target.id, newName: 'יעד חדש'),
        );
        await tester.pump();
        expect(harness.workspace.state.isChangingTabs, isFalse);
        final moved = Completer<bool>();
        harness.workspace.add(
          MoveTabsToWorkspace(
            sourceWorkspaceId: source.id,
            tabs: [moving],
            targetWorkspaceId: target.id,
            readCurrentTabs: () => (
              tabs: harness.tabs.state.tabs,
              activeTabIndex: harness.tabs.state.currentTabIndex,
              activePane: harness.tabs.state.activePaneSide,
            ),
            onTabsMoved: () async {
              final removed = harness.tabs.stream.firstWhere(
                (state) => !state.tabs.contains(moving),
              );
              harness.tabs.add(RemoveTab(moving));
              await removed;
            },
            onCompleted: moved.complete,
          ),
        );
        expect(harness.workspace.state.isChangingTabs, isTrue);
        await tester.pumpAndSettle();
        final captureButton = find
            .byWidgetPredicate(
              (widget) =>
                  widget is IconButton &&
                  widget.tooltip ==
                      (pinned
                          ? 'שמור את הספרים הפתוחים כעת בשולחן המקובע'
                          : 'קבע: בכל כניסה ייפתחו רק הספרים שנשמרו'),
            )
            .first;
        expect(tester.widget<IconButton>(captureButton).onPressed, isNull);
        await tester.tap(captureButton);
        gate.complete();
        await tester.pumpAndSettle();
        expect(await moved.future, isTrue);
        expect(harness.workspace.state.isChangingTabs, isFalse);
        final saved = (await repository.loadWorkspaces()).$1;
        expect(saved.first.isPinned, pinned);
        expect(
          saved.first.tabs.map((tab) => tab.title),
          pinned ? ['תמונה קבועה'] : ['נשאר'],
        );
        expect(saved.last.tabs.map((tab) => tab.title), ['מועבר']);
        expect(harness.tabs.state.tabs, [remaining]);
        await _unmount(tester);
      },
    );
  }

  testWidgets(
    'an external switch disables capture while live tabs and workspace id differ',
    (tester) async {
      final source = Workspace(
        name: 'מקור',
        tabs: [leaf('קבוע')],
        isPinned: true,
      );
      final target = Workspace(name: 'יעד', tabs: [leaf('טאבי יעד')]);
      final gate = Completer<void>();
      final harness = await openFlyout(
        tester,
        workspaces: [source, target],
        liveTabs: [leaf('חי')],
        afterReplaceGate: gate,
      );
      addTearDown(() {
        if (!gate.isCompleted) gate.complete();
      });
      final completed = Completer<bool?>();
      harness.workspace.add(
        SwitchToWorkspace(
          sourceWorkspaceId: source.id,
          targetWorkspaceId: target.id,
          readCurrentTabs: () => (
            tabs: harness.tabs.state.tabs,
            activeTabIndex: 0,
            activePane: null,
          ),
          onCompleted: completed.complete,
        ),
      );
      await tester.pumpAndSettle();
      expect(harness.workspace.state.activeWorkspaceId, source.id);
      expect(harness.tabs.state.tabs.single.title, 'טאבי יעד');
      final capture = find.byWidgetPredicate(
        (widget) =>
            widget is IconButton &&
            widget.tooltip == 'שמור את הספרים הפתוחים כעת בשולחן המקובע',
      );
      expect(tester.widget<IconButton>(capture).onPressed, isNull);
      await tester.tap(capture);
      gate.complete();
      await tester.pumpAndSettle();
      expect(await completed.future, isTrue);
      expect(harness.workspace.state.isChangingTabs, isFalse);
      final saved = (await repository.loadWorkspaces()).$1;
      expect(saved.first.tabs.single.title, 'קבוע');
      expect(saved.last.tabs.single.title, 'טאבי יעד');
      await _unmount(tester);
    },
  );
}

Finder _tile(String name) => find
    .descendant(
      of: find.ancestor(
        of: find.text(name),
        matching: find.byType(CompactListRow),
      ),
      matching: find.byType(InkWell),
    )
    .first;

class _FlyoutHarness {
  _FlyoutHarness(
    WorkspaceRepository repository,
    Completer<void>? replaceGate,
    Completer<void>? afterReplaceGate,
  ) {
    final tabsRepository = _TabsRepository();
    tabs = TabsBloc(repository: tabsRepository);
    navigation = NavigationBloc(
      repository: NavigationRepository(),
      tabsRepository: tabsRepository,
      activePaneStream: tabs.stream.map((s) => s.activePane).distinct(),
    );
    workspace = WorkspaceBloc(
      repository: repository,
      onWorkspaceTabsChanged: (restored, index, pane) async {
        replacements++;
        if (replaceGate != null) await replaceGate.future;
        final done = tabs.stream.firstWhere((s) => identical(s.tabs, restored));
        tabs.add(ReplaceAllTabs(restored, index, activePane: pane));
        await done;
        if (afterReplaceGate != null) await afterReplaceGate.future;
      },
    );
  }

  late final TabsBloc tabs;
  late final NavigationBloc navigation;
  late final WorkspaceBloc workspace;
  int replacements = 0;

  Widget get widget => MultiBlocProvider(
    providers: [
      BlocProvider<WorkspaceBloc>.value(value: workspace),
      BlocProvider<TabsBloc>.value(value: tabs),
      BlocProvider<NavigationBloc>.value(value: navigation),
    ],
    child: MaterialApp(
      home: const Scaffold(
        body: Row(
          children: [
            TitleBarFlyoutDock(),
            Expanded(child: SizedBox()),
          ],
        ),
      ),
    ),
  );

  Future<void> close() async {
    await workspace.close();
    await navigation.close();
    await tabs.close();
  }
}

class _ControlledWorkspaceRepository extends WorkspaceRepository {
  _ControlledWorkspaceRepository({super.store, super.sessions, super.slot});
  bool failWrite = false;
  Completer<void>? nextWriteGate;

  @override
  Future<List<Workspace>> mutateWorkspaces(
    List<Workspace> Function(List<Workspace> current) apply,
  ) async {
    final gate = nextWriteGate;
    nextWriteGate = null;
    if (gate != null) await gate.future;
    if (failWrite) throw StateError('write failed');
    return super.mutateWorkspaces(apply);
  }
}

class _TabsRepository extends TabsRepository {
  @override
  List<OpenedTab> loadTabs({bool newRuntime = false}) => [];
  @override
  int loadCurrentTabIndex() => 0;
  @override
  Future<void> saveTabs(List<OpenedTab> tabs, int currentTabIndex) async {}
  @override
  Future<void> saveCurrentTabIndex(
    List<OpenedTab> tabs,
    int currentTabIndex,
  ) async {}
  @override
  Future<void> flushPendingWrites() async {}
}
