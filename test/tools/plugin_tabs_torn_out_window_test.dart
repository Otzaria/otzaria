import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/app_scope/app_scope_providers.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/last_active_window.dart';
import 'package:otzaria/core/windowing/multiview/multi_view_host.dart';
import 'package:otzaria/core/windowing/multiview/multiview_flag.dart';
import 'package:otzaria/core/windowing/multiview/view_window_opener.dart';
import 'package:otzaria/core/windowing/multiview/view_window_registry.dart';
import 'package:otzaria/core/windowing/multiview/view_window_scope.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/services/plugin_tab_closures.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tools/open_tool_tab.dart';

import '../helpers/memory_settings_cache.dart';
import '../test_helpers/fake_view_window.dart';

const _plugin = 'torn.out.plugin';
const _other = 'other.plugin';
const _calendar = 'builtin.calendar';

List<String> _ids(Iterable<OpenedTab> tabs) => [
  for (final tab in tabs.expand(leafPanes))
    tab is ToolTab ? tab.toolId : tab.title,
];

/// #7883, דרך חמישית שלא נסגרה ב-PR #8446: כרטיסיה שנגררת החוצה לחלון חדש
/// עוברת כעותק שאינו בשום חלון עד שה-`TabsBloc` של החלון החדש נבנה. השבתה
/// שנרשמה בדיוק אז לא נגעה בעותק, והצופה של החלון החדש התחיל מהרשומה
/// האחרונה — כרטיסיית התוסף נשארה פתוחה.
void main() {
  late Directory tmp;
  late PluginTabClosures closures;

  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    await Settings.setValue('settings_initialized', true);
  });

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('torn_out_plugin_tab_');
    UserStateDatabase.instance.overridePath('${tmp.path}/user_state.db');
    UserStateDatabase.debugWriteInline = true;
    MultiViewMode.debugOverride = true;
    closures = PluginTabClosures.memory();
    PluginTabClosures.instanceForTesting = closures;
  });

  tearDown(() {
    PluginTabClosures.instanceForTesting = null;
    MultiViewMode.debugOverride = false;
    AppWindowKeys.resetForTest();
    LastActiveWindow.resetForTest();
    UserStateDatabase.instance.close();
    UserStateDatabase.debugWriteInline = false;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  /// החלונות עם ההיקף האמיתי שלהם (`ViewWindowScope` ו-`WindowScopeProviders`).
  Future<Map<int, BuildContext>> pumpHost(
    WidgetTester tester,
    ViewWindowRegistry registry,
  ) async {
    final contexts = <int, BuildContext>{};
    await tester.pumpWidget(
      AppScopeProviders(
        settingsRepository: SettingsRepository(),
        child: MultiViewHost(
          registry: registry,
          contentBuilder: (context, entry) => ViewWindowScope(
            entry: entry,
            child: Builder(
              builder: (context) => MaterialApp(
                navigatorKey: AppWindowKeys.of(context).navigator,
                home: Builder(
                  builder: (context) {
                    contexts[entry.slot] = context;
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ),
          ),
          child: const SizedBox.shrink(),
        ),
      ),
    );
    return contexts;
  }

  /// פותח חלון חדש עם [tab] (ועם [group]), ורושם את [during] אחרי ההעתקה
  /// ולפני שהחלון נבנה. מחזיר את הכרטיסיות בחלון החדש אחרי שהצופה שלו —
  /// כמו ב-`MainWindowScreen` — התחיל.
  Future<List<String>> tearOut(
    WidgetTester tester, {
    required OpenedTab tab,
    List<OpenedTab> group = const [],
    Future<void> Function()? during,
  }) async {
    final windows = FakeViewWindows(tester);
    final contexts = await pumpHost(tester, windows.registry);
    final opener = ViewWindowOpener(
      registry: windows.registry,
      native: windows.native,
      isMainWindowVisible: () async => true,
      mainWindowHwnd: () async => null,
      isMainWindowFullscreen: () async => false,
      defaultSize: () => const Size(1000, 700),
    );

    final opened = opener.openWindow(tab: tab, tabs: group);
    await during?.call();
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
    final entry = windows.registry.windows.single;
    final context = contexts[entry.slot]!;
    final tabs = context.read<TabsBloc>();
    final watcher = PluginTabClosureWatcher(
      tabs: tabs,
      plugins: context.read<PluginSystemBloc>(),
      closures: closures,
    )..start();
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
    expect(await opened, isTrue);
    final ids = _ids(tabs.state.tabs);
    watcher.dispose();
    for (final source in group.isEmpty ? [tab] : group) {
      source.dispose();
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    return ids;
  }

  testWidgets('a disable recorded while the torn-out tab is on its way closes '
      'it in the new window (fails without the watermark: the tab stayed)', (
    tester,
  ) async {
    await closures.record(_other, PluginTabClosureKind.disable);

    final ids = await tearOut(
      tester,
      tab: ToolTab(toolId: _plugin, title: 'תוסף'),
      during: () => closures.record(_plugin, PluginTabClosureKind.disable),
    );

    expect(ids, isEmpty);
  });

  testWidgets('a group torn out together: only the panes of the disabled '
      'plugin close', (tester) async {
    final plugin = ToolTab(toolId: _plugin, title: 'תוסף');
    final calendar = ToolTab(toolId: _calendar, title: 'לוח');

    final ids = await tearOut(
      tester,
      tab: calendar,
      group: [plugin, calendar],
      during: () => closures.record(_plugin, PluginTabClosureKind.disable),
    );

    expect(ids, [_calendar]);
  });

  testWidgets('a tab of a plugin disabled BEFORE the move (kept with "the '
      'plugin is disabled") moves as it is', (tester) async {
    await closures.record(_plugin, PluginTabClosureKind.disable);

    final ids = await tearOut(
      tester,
      tab: ToolTab(toolId: _plugin, title: 'תוסף'),
    );

    expect(ids, [_plugin]);
  });

  testWidgets('disable and enable again while on the way: the tab is closed '
      'like in every other window', (tester) async {
    final ids = await tearOut(
      tester,
      tab: ToolTab(toolId: _plugin, title: 'תוסף'),
      during: () async {
        await closures.record(_plugin, PluginTabClosureKind.disable);
        await closures.record(_plugin, PluginTabClosureKind.enable);
      },
    );

    expect(ids, isEmpty);
  });
}
