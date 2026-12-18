import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/messages/window_messages.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/core/windowing/external_tab_drag.dart';
import 'package:otzaria/core/windowing/multiview/in_process_tab_drop.dart';
import 'package:otzaria/core/windowing/multiview/multiview_flag.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';
import 'package:otzaria/core/windowing/window_manager_app_window_controller.dart';
import 'package:otzaria/core/windowing/window_opener.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/view/custom_title_bar.dart';
import 'package:otzaria/navigation/view/reading_tabs_side_panel.dart';
import 'package:otzaria/navigation/view/tab_context_menu.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/work_status/work_status_cubit.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_event.dart';
import 'package:otzaria/workspaces/workspace.dart';
import 'package:otzaria/workspaces/workspace_repository.dart';

import '../helpers/memory_settings_cache.dart';
import '../test_helpers/fake_view_window.dart';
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

    testWidgets('$strip: "שיכפול" משכפל כל נבחרת מיד אחריה', (tester) async {
      final bloc = await _pumpStrip(tester, onSide: onSide, pinned: {'ספר א'});
      final originals = List.of(bloc.state.tabs);
      await _ctrlClick(tester, 'ספר ב');
      await _ctrlClick(tester, 'ספר ד');

      await _menuAction(tester, 'ספר ב', 'שיכפול');

      final tabs = bloc.state.tabs;
      expect(tabs.map((t) => t.title), [
        'ספר א',
        'ספר א',
        'ספר ב',
        'ספר ב',
        'ספר ג',
        'ספר ד',
        'ספר ד',
      ]);
      expect(tabs[0], same(originals[0]));
      expect(tabs[2], same(originals[1]));
      expect(tabs[5], same(originals[3]));
      for (final copy in [tabs[1], tabs[3], tabs[6]]) {
        expect(originals, isNot(contains(copy)));
        expect(copy.isPinned, isFalse);
      }
      // העותק של הכרטיסיה שנלחצה הוא הפעיל.
      expect(bloc.state.currentTab, same(tabs[3]));
    });

    testWidgets('$strip: "שיכפול" מדלג על תוסף שאינו ניתן לשכפול', (
      tester,
    ) async {
      final plugin = ToolTab(toolId: 'plugin.single', title: 'תוסף');
      final bloc = await _pumpStrip(
        tester,
        onSide: onSide,
        tabs: [_StubTab('ספר א'), plugin, _StubTab('ספר ג')],
      );
      await _ctrlClick(tester, 'ספר ג');
      bloc.add(ToggleTabSelection(plugin));
      await tester.pumpAndSettle();
      expect(bloc.state.selectedTabs, hasLength(3));

      await _menuAction(tester, 'ספר ג', 'שיכפול');

      expect(bloc.state.tabs.map((t) => t.title), [
        'ספר א',
        'ספר א',
        'תוסף',
        'ספר ג',
        'ספר ג',
      ]);
      expect(bloc.state.currentTabIndex, 4);
    });

    testWidgets('$strip: "שיכפול" בלי בחירה מרובה — כמו קודם', (tester) async {
      final bloc = await _pumpStrip(tester, onSide: onSide);

      await _menuAction(tester, 'ספר ג', 'שיכפול');

      // העותק נכנס אחרי הכרטיסיה הפעילה, כמו לפני התיקון.
      expect(bloc.state.tabs.map((t) => t.title), [
        'ספר א',
        'ספר ג',
        'ספר ב',
        'ספר ג',
        'ספר ד',
      ]);
      expect(bloc.state.currentTabIndex, 1);
    });
  }

  testWidgets('שיכפול בחירה מוצא את המקור אחרי שפתיחה מושהית הזיזה אותו', (
    tester,
  ) async {
    final pending = _StubTab('פתיחה מושהית');
    final release = Completer<OpenedTab>();
    final bloc = await _pumpStrip(
      tester,
      onSide: false,
      withCompanion: (tab) async =>
          identical(tab, pending) ? await release.future : tab,
    );
    final originals = List.of(bloc.state.tabs);
    await _ctrlClick(tester, 'ספר ב');

    bloc.add(AddTab(pending, index: 0, inBackground: true));
    try {
      await tester.pump();
      await _menuAction(tester, 'ספר ב', 'שיכפול');
    } finally {
      release.complete(pending);
    }
    await tester.pumpAndSettle();

    final tabs = bloc.state.tabs;
    expect(tabs.map((tab) => tab.title), [
      'פתיחה מושהית',
      'ספר א',
      'ספר א',
      'ספר ב',
      'ספר ב',
      'ספר ג',
      'ספר ד',
    ]);
    expect(tabs[1], same(originals[0]));
    expect(tabs[3], same(originals[1]));
    expect(bloc.state.currentTab, same(tabs[4]));
  });

  testWidgets('שיכפול בחירה מדלג על מקור שהפך לחלונית לפני ההכנסה', (
    tester,
  ) async {
    final pending = _StubTab('פתיחה מושהית');
    final release = Completer<OpenedTab>();
    final bloc = await _pumpStrip(
      tester,
      onSide: false,
      withCompanion: (tab) async =>
          identical(tab, pending) ? await release.future : tab,
    );
    final originals = List.of(bloc.state.tabs);
    await _ctrlClick(tester, 'ספר ב');

    bloc.add(AddTab(pending, index: 0, inBackground: true));
    try {
      await tester.pump();
      await _menuAction(tester, 'ספר ב', 'שיכפול');
      bloc.add(
        CreateCombinedTab(rightTab: originals[1], leftTab: originals[2]),
      );
      await tester.pump();
    } finally {
      release.complete(pending);
    }
    await tester.pumpAndSettle();

    final tabs = bloc.state.tabs;
    expect(tabs.map((tab) => tab.title), [
      'פתיחה מושהית',
      'ספר א',
      'ספר א',
      'משולב: ספר ב | ספר ג',
      'ספר ד',
    ]);
    expect((tabs[3] as CombinedTab).rightTab, same(originals[1]));
    expect(bloc.state.currentTab, same(tabs[3]));
  });

  group('העברת בחירה מרובה לחלון', () {
    late _GroupWindowOpener opener;

    setUp(() {
      RunnerWindowChannel.debugSupportedOverride = true;
      MultiViewMode.debugOverride = true;
      opener = _GroupWindowOpener();
      WindowOpener.debugOverride = opener;
    });

    tearDown(() {
      WindowOpener.debugOverride = null;
      InProcessTabDrops.debugOverride = null;
      MultiViewMode.debugOverride = false;
      RunnerWindowChannel.debugSupportedOverride = null;
    });

    testWidgets('חריגה בהעברה לחלון קיים משאירה רק כרטיסיות שלא אושרו', (
      tester,
    ) async {
      final windows = FakeViewWindows(tester);
      final target = windows.registry.open(size: const Size(800, 600))!;
      final drops = InProcessTabDrops(registry: windows.registry);
      InProcessTabDrops.debugOverride = drops;
      final accepted = <OpenedTab>[];
      final failure = StateError('העברת כרטיסיה שנייה נכשלה');
      final dragState = ExternalTabDragState();
      drops.register(
        target.id,
        InProcessTabDropTarget(
          dragState: dragState,
          devicePixelRatio: () => 1,
          receive: (tab, _) {
            if (accepted.isNotEmpty) {
              tab.dispose();
              throw failure;
            }
            accepted.add(tab);
            return true;
          },
        ),
      );
      addTearDown(() {
        for (final tab in accepted) {
          tab.dispose();
        }
        dragState.drag.dispose();
        dragState.dropIndex.dispose();
      });

      final bloc = await _pumpStrip(tester, onSide: false);
      await _ctrlClick(tester, 'ספר ב');
      final context = tester.element(find.text('ספר ב'));
      final state = bloc.state;
      final menu = buildTabContextMenuEntries(
        context,
        state.tabs[1],
        state,
        onCloseTab: (_) {},
        onCloseSelectedTabs: () {},
      );
      final send = menu
          .singleWhere((entry) => entry.label == 'העבר לחלון קיים')
          .children!
          .single
          .onTap!;
      final reported = <Object>[];
      runZonedGuarded(send, (error, _) => reported.add(error));
      await tester.pumpAndSettle();

      expect(reported, [same(failure)]);
      expect(accepted.map((tab) => tab.title), ['ספר א']);
      expect(bloc.state.tabs.map((tab) => tab.title), [
        'ספר ב',
        'ספר ג',
        'ספר ד',
      ]);
    });

    for (final onSide in [false, true]) {
      final strip = onSide ? 'עמודה בצד' : 'רצועה עליונה';

      for (final accepted in [true, false]) {
        testWidgets(
          '$strip: "העבר לחלון חדש" פותח חלון אחד לכל הקבוצה ($accepted)',
          (tester) async {
            opener.openResult = Completer<bool>();
            final bloc = await _pumpStrip(tester, onSide: onSide);
            final originals = List.of(bloc.state.tabs);
            await _ctrlClick(tester, 'ספר ב');
            await _ctrlClick(tester, 'ספר ד');

            await _menuAction(tester, 'ספר ב', 'העבר לחלון חדש');

            expect(opener.calls, ['canOpenAnotherWindow', 'openWindow']);
            expect(opener.activeTabs.single, same(originals[1]));
            expect(opener.groups.single, [
              originals[0],
              originals[1],
              originals[3],
            ]);
            // הכרטיסיות נשארות כאן עד שהחלון החדש נפתח.
            expect(bloc.state.tabs, originals);

            opener.openResult!.complete(accepted);
            await tester.pumpAndSettle();

            if (accepted) {
              expect(bloc.state.tabs.map((t) => t.title), ['ספר ג']);
            } else {
              expect(bloc.state.tabs, originals);
              expect(opener.calls.last, 'reportOpenWindowFailure');
            }
          },
        );
      }

      testWidgets(
        '$strip: "העבר לחלון חדש" משאיר כרטיסיה שאינה ניתנת להעברה, עם הודעה אחת',
        (tester) async {
          final bloc = await _pumpStrip(
            tester,
            onSide: onSide,
            tabs: [
              _StubTab('ספר א'),
              _StubTab('ספר ב', transferable: false),
              _StubTab('ספר ג', transferable: false),
              _StubTab('ספר ד'),
            ],
          );
          final originals = List.of(bloc.state.tabs);
          await _ctrlClick(tester, 'ספר ב');
          await _ctrlClick(tester, 'ספר ג');

          await _menuAction(tester, 'ספר ג', 'העבר לחלון חדש');

          expect(opener.groups.single, [originals[0]]);
          expect(
            find.text(
              UiSnack.normalizeFinalPeriod(WindowMessages.cannotTransferTab),
            ),
            findsOneWidget,
          );
          expect(bloc.state.tabs.map((t) => t.title), [
            'ספר ב',
            'ספר ג',
            'ספר ד',
          ]);
          await _dismissSnack(tester);
        },
      );

      testWidgets(
        '$strip: "העבר לחלון חדש" בלי כרטיסיה ניתנת להעברה — הודעה בלבד',
        (tester) async {
          final bloc = await _pumpStrip(
            tester,
            onSide: onSide,
            tabs: [
              _StubTab('ספר א', transferable: false),
              _StubTab('ספר ב', transferable: false),
              _StubTab('ספר ג'),
            ],
          );
          await _ctrlClick(tester, 'ספר ב');

          await _menuAction(tester, 'ספר א', 'העבר לחלון חדש');

          expect(opener.calls, isNot(contains('openWindow')));
          expect(
            find.text(
              UiSnack.normalizeFinalPeriod(WindowMessages.cannotTransferTab),
            ),
            findsOneWidget,
          );
          expect(bloc.state.tabs, hasLength(3));
          await _dismissSnack(tester);
        },
      );

      testWidgets(
        '$strip: "העבר לחלון קיים" מעביר את הקבוצה לפי הסדר, הנלחצת פעילה',
        (tester) async {
          final windows = FakeViewWindows(tester);
          final a = windows.registry.open(size: const Size(800, 600))!;
          final drops = InProcessTabDrops(registry: windows.registry);
          InProcessTabDrops.debugOverride = drops;
          final received = <(String, int?)>[];
          drops.register(
            a.id,
            InProcessTabDropTarget(
              dragState: ExternalTabDragState(),
              devicePixelRatio: () => 1,
              receive: (tab, index) {
                received.add((tab.title, index));
                return tab.title != 'ספר ד';
              },
              describe: () =>
                  (title: 'חלון א', tabCount: 2, activeWorkspaceId: null),
            ),
          );
          final bloc = await _pumpStrip(tester, onSide: onSide);
          await _ctrlClick(tester, 'ספר ב');
          await _ctrlClick(tester, 'ספר ד');

          await _menuAction(tester, 'ספר ב', 'העבר לחלון קיים');
          await tester.tap(find.text(WindowMessages.peerWithTabs('חלון א', 2)));
          await tester.pumpAndSettle();

          // הנלחצת נשלחת אחרונה (ולכן פעילה ביעד) אל מקומה בין חברותיה.
          expect(received, [('ספר א', null), ('ספר ד', null), ('ספר ב', 3)]);
          // רק מה שהיעד אישר יוצא מכאן; השאר נשאר, עם הודעה אחת.
          expect(bloc.state.tabs.map((t) => t.title), ['ספר ג', 'ספר ד']);
          expect(
            find.text(
              UiSnack.normalizeFinalPeriod(WindowMessages.transferFailed),
            ),
            findsOneWidget,
          );
          await _dismissSnack(tester);
        },
      );
    }
  });
}

/// ההודעה נעלמת מעצמה; בלעדיה הטיימר שלה נשאר פתוח בסוף הבדיקה.
Future<void> _dismissSnack(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 10));
  await tester.pumpAndSettle();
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
  List<OpenedTab>? tabs,
  Future<OpenedTab> Function(OpenedTab)? withCompanion,
}) async {
  tester.view.physicalSize = const Size(1200, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final initialTabs =
      tabs ??
      [
        for (final letter in ['א', 'ב', 'ג', 'ד'])
          _StubTab('ספר $letter')..isPinned = pinned.contains('ספר $letter'),
      ];
  final tabsBloc = TabsBloc(
    repository: _MemoryTabsRepository(initialTabs),
    disposeDelay: Duration.zero,
    withCompanion: withCompanion ?? ((tab) async => tab),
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
  _StubTab(super.title, {this.transferable = true});

  /// כרטיסיה שאינה שורדת העברה לחלון אחר (`RunnerWindowChannel.canTransfer`).
  final bool transferable;

  @override
  OpenedTab clone() =>
      _StubTab(title, transferable: transferable)..isPinned = isPinned;

  @override
  Map<String, dynamic> toTransferJson() => transferable
      ? {'type': 'ToolTab', 'toolId': 'builtin.calendar', 'title': title}
      : {'type': 'NoSuchTab'};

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

/// [WindowOpener] מדומה שזוכר עם אילו כרטיסיות נפתח כל חלון.
class _GroupWindowOpener implements WindowOpener {
  final List<String> calls = [];
  final List<OpenedTab?> activeTabs = [];
  final List<List<OpenedTab>> groups = [];
  Completer<bool>? openResult;

  @override
  Future<bool> openWindow({
    OpenedTab? tab,
    List<OpenedTab> tabs = const [],
    ({int x, int y})? origin,
    ({int left, int top, int width, int height})? bounds,
    bool inheritPlacement = true,
  }) async {
    calls.add('openWindow');
    activeTabs.add(tab);
    groups.add(tabs.isEmpty ? [?tab] : List.of(tabs));
    return openResult?.future ?? true;
  }

  @override
  Future<bool> openEmptyWindow() async => true;

  @override
  Future<bool> restoreLastClosedWindow() async => true;

  @override
  Future<bool> canOpenAnotherWindow() async {
    calls.add('canOpenAnotherWindow');
    return true;
  }

  @override
  Future<({int count, int max})?> windowCount() async => (count: 1, max: 4);

  @override
  Future<void> reportOpenWindowFailure() async {
    calls.add('reportOpenWindowFailure');
  }
}
