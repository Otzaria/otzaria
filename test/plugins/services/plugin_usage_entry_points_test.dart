// כל נקודת כניסה שבה המשתמש פונה להרחבה נרשמת כשימוש, ופעולה של ההרחבה
// בעצמה (טעינה, רישום, פתיחת הדף שלה) אינה נרשמת.
import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_context_menu_item.dart';
import 'package:otzaria/plugins/models/plugin_search_field_action.dart';
import 'package:otzaria/plugins/models/plugin_toolbar_item.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_external_search_service.dart';
import 'package:otzaria/plugins/services/plugin_in_book_search_service.dart';
import 'package:otzaria/plugins/services/plugin_new_tab_page_registry.dart';
import 'package:otzaria/plugins/services/plugin_page_launcher.dart';
import 'package:otzaria/plugins/services/plugin_runtime_dispatcher.dart';
import 'package:otzaria/plugins/services/plugin_search_field_session_service.dart';
import 'package:otzaria/plugins/services/plugin_usage_tracker.dart';
import 'package:otzaria/plugins/utils/plugin_context_menu_entries.dart';
import 'package:otzaria/plugins/utils/plugin_toolbar_actions.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tools/open_tool_tab.dart';

import '../../test_helpers/plugin_usage_harness.dart';

class _MockTabsBloc extends MockBloc<TabsEvent, TabsState>
    implements TabsBloc {}

class _MockNavigationBloc extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {}

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _MockPluginBloc extends MockBloc<PluginSystemEvent, PluginSystemState>
    implements PluginSystemBloc {}

class _OwnerRepository extends Fake implements PluginRegistryRepository {
  @override
  Future<String?> getNewTabPageOwner() async => 'ext';

  @override
  Future<InstalledPlugin?> getPlugin(String id) async => null;
}

class _Field implements PluginSearchFieldBinding {
  @override
  PluginSearchField get field => PluginSearchField.library;
  @override
  TextEditingValue get currentValue => TextEditingValue.empty;
  @override
  void applyPluginText(TextEditingValue value) {}
  @override
  void submit() {}
}

void main() {
  late PluginUsageHarness h;
  late PluginUsageTracker original;

  setUp(() {
    original = PluginUsageTracker.instance;
    h = PluginUsageHarness()..sync();
    PluginUsageTracker.instance = h.tracker;
  });
  tearDown(() => PluginUsageTracker.instance = original);

  void expectUsed() => expect(h.tracker.lastUsedOf('ext'), isNotNull);
  void expectNotUsed() => expect(h.tracker.lastUsedOf('ext'), isNull);

  test('חיפוש ספרים אצל הרחבה', () async {
    final service = PluginExternalSearchService.forTesting(
      (pluginId, topic, payload, {preferBackground = false}) async {},
    )..register('hebrewbooks', 'ext');
    expectNotUsed();
    final search = service.search(provider: 'hebrewbooks', query: 'שלום');
    unawaited(expectLater(search, throwsStateError));
    await pumpEventQueue();
    expectUsed();
    service.removePlugin('ext');
    await pumpEventQueue();
  });

  test('חיפוש בתוך ספר אצל הרחבה', () async {
    final service = PluginInBookSearchService.forTesting(
      (pluginId, topic, payload, {preferBackground = false}) async {},
    )..register('hebrewbooks', 'ext');
    expectNotUsed();
    final search = service.search(
      provider: 'hebrewbooks',
      externalId: 1,
      query: 'שלום',
    );
    unawaited(expectLater(search, throwsStateError));
    await pumpEventQueue();
    expectUsed();
    service.removePlugin('ext');
    await pumpEventQueue();
  });

  test('לחצן של הרחבה בשדה חיפוש', () async {
    final service = PluginSearchFieldSessionService.forTesting(
      (
        pluginId,
        topic,
        payload, {
        preferBackground = false,
        instanceId,
        viewId,
        windowKeys,
      }) async {},
    );
    expectNotUsed();
    await service.press(binding: _Field(), pluginId: 'ext', actionId: 'a');
    expectUsed();
  });

  test('כפתור לשונית חדשה (+)', () async {
    final registry = PluginNewTabPageRegistry.forTesting(_OwnerRepository())
      ..register('ext');
    final launcher = PluginPageLauncher.instance;
    void navigator(String _) {}
    launcher.register(AppWindowKeys.current, navigator);
    addTearDown(() {
      registry.dispose();
      launcher
        ..unregister(AppWindowKeys.current, navigator)
        ..markPageClosed('ext');
      AppWindowKeys.resetForTest();
    });
    expectNotUsed();
    await registry.open();
    expectUsed();
  });

  test('פריט בתפריט הקשר, גם כשהוא מפעיל פעולה מוצהרת', () async {
    final entry = buildPluginContextMenuEntries(
      records: const [
        (
          'ext',
          PluginContextMenuItem(
            id: 'save',
            label: 'שמור',
            action: {'type': 'storage.set', 'args': {}},
          ),
        ),
      ],
      selection: const {'text': 'טקסט'},
      selectionActionDispatcher: (_, _, _) async {},
    ).single;
    expectNotUsed();
    entry.onTap!();
    expectUsed();
  });

  test('לחיצה על פריט תפריט דרך קיצור מקלדת', () async {
    final dispatcher = PluginRuntimeDispatcher.instance;
    final launcher = PluginPageLauncher.instance;
    void navigator(String _) {}
    launcher.register(AppWindowKeys.current, navigator);
    addTearDown(() {
      launcher
        ..unregister(AppWindowKeys.current, navigator)
        ..markPageClosed('ext');
      AppWindowKeys.resetForTest();
    });
    await dispatchPluginContextMenuItemClick(
      dispatcher: dispatcher,
      pluginId: 'ext',
      item: const PluginContextMenuItem(
        id: 'go',
        label: 'go',
        openPlugin: true,
      ),
      selection: const {'text': 'טקסט'},
    );
    expectUsed();
  });

  test('כפתור בסרגל הכלים: ההצגה אינה שימוש, הלחיצה כן', () async {
    final launcher = PluginPageLauncher.instance;
    void navigator(String _) {}
    launcher.register(AppWindowKeys.current, navigator);
    addTearDown(() {
      launcher
        ..unregister(AppWindowKeys.current, navigator)
        ..markPageClosed('ext');
      AppWindowKeys.resetForTest();
    });
    final action = buildPluginToolbarActions(
      records: const [
        ('ext', PluginToolbarItem(id: 'go', title: 'go', openPlugin: true)),
      ],
      context: 'reader-text',
      compact: false,
      locationPayload: () async => const {},
      dispatcher: PluginRuntimeDispatcher.instance,
    ).single;
    expectNotUsed();
    action.onPressed!();
    await pumpEventQueue();
    expectUsed();
  });

  test('דף מוצג נספר אחרי שהייה; מופע רקע אינו נספר', () async {
    final dispatcher = PluginRuntimeDispatcher.instance;
    addTearDown(dispatcher.resetVisibilityForTesting);
    dispatcher.setVisiblePluginInstances({
      (pluginId: 'ext', instanceId: 'main'),
    });
    h.now = h.now.add(PluginUsageTracker.viewDwell);
    expectNotUsed();
    dispatcher.setVisiblePluginInstances(const {});
    expectUsed();
  });

  group('פתיחת כרטיסייה', () {
    Future<BuildContext> pumpContext(
      WidgetTester tester, {
      PluginSystemState? state,
    }) async {
      final tabs = _MockTabsBloc();
      final navigation = _MockNavigationBloc();
      final settings = _MockSettingsBloc();
      final plugins = _MockPluginBloc();
      whenListen(
        tabs,
        const Stream<TabsState>.empty(),
        initialState: TabsState(tabs: const [], currentTabIndex: 0),
      );
      whenListen(
        navigation,
        const Stream<NavigationState>.empty(),
        initialState: const NavigationState(currentScreen: Screen.reading),
      );
      whenListen(
        settings,
        const Stream<SettingsState>.empty(),
        initialState: SettingsState.initial(),
      );
      whenListen(
        plugins,
        const Stream<PluginSystemState>.empty(),
        initialState: state ?? PluginSystemLoaded(h.plugins),
      );
      late BuildContext context;
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<TabsBloc>.value(value: tabs),
            BlocProvider<NavigationBloc>.value(value: navigation),
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<PluginSystemBloc>.value(value: plugins),
          ],
          child: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      );
      return context;
    }

    testWidgets('מהמשגר, מסרגל הניווט או מקיצור', (tester) async {
      final context = await pumpContext(tester);
      expectNotUsed();
      openToolTabById(context, 'ext');
      expectUsed();
    });

    testWidgets('לפני שמערכת התוספים נטענה', (tester) async {
      final context = await pumpContext(tester, state: PluginSystemInitial());
      openToolTabById(context, 'ext');
      expectUsed();
    });

    testWidgets('הרחבה שפותחת את הדף של עצמה אינה נרשמת', (tester) async {
      final context = await pumpContext(tester);
      openToolTabById(context, 'ext', userInitiated: false);
      expectNotUsed();
    });

    testWidgets('כלי מובנה אינו נרשם', (tester) async {
      final context = await pumpContext(tester);
      openToolTabById(context, 'builtin.gematria');
      expect(h.stored['plugins'], hasLength(1));
      expect(h.tracker.lastUsedOf('builtin.gematria'), isNull);
    });
  });
}
