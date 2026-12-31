import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/bloc/plugin_updates_cubit.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/services/plugin_unsaved_changes_registry.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/panels/tools_management_panel.dart';
import 'package:otzaria/settings/widgets/settings_tab_scroll_view.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/tabs/utils/confirm_close_tabs.dart';

import '../../test_helpers/memory_cache_provider.dart';

/// #7883 (QA): "השבת" של כמה תוספים מסרגל הבחירה בניהול הכלים עובר באותה
/// בדיקה כמו השבתה של תוסף אחד — הכרטיסיות של כל הנבחרים בחלון נסגרות, ועריכה
/// שלא נשמרה מציגה קודם את הדיאלוג.

class _SettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _SettingsBloc() : super(SettingsState.initial()) {
    on<SettingsEvent>((_, _) {});
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _PluginBloc extends Bloc<PluginSystemEvent, PluginSystemState>
    implements PluginSystemBloc {
  final recorded = <PluginSystemEvent>[];
  _PluginBloc(List<InstalledPlugin> plugins)
    : super(PluginSystemLoaded(plugins)) {
    on<PluginSystemEvent>((event, _) => recorded.add(event));
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _TabsRepository implements TabsRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName.toString();
    if (name.contains('save') ||
        name.contains('remap') ||
        name.contains('flush')) {
      return Future<void>.value();
    }
    if (name.contains('loadTabs')) return <OpenedTab>[];
    if (name.contains('loadCurrentTabIndex')) return 0;
    return null;
  }
}

InstalledPlugin _plugin(String id, String name) => InstalledPlugin(
  pluginId: id,
  name: name,
  version: '1.0.0',
  installPath: '/x/$id',
  entrypointPath: 'index.html',
  enabled: true,
  pinned: true,
  manifest: PluginManifest.fromJson({
    'schemaVersion': 1,
    'id': id,
    'name': name,
    'version': '1.0.0',
    'entrypoint': 'index.html',
    'contributes': {
      'toolTab': {'title': name},
    },
  }),
  installedAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

void main() {
  setUpAll(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  for (final confirm in [false, true]) {
    testWidgets('השבת לשני תוספים נבחרים, עריכה ב-B, '
        '${confirm ? 'סגור בכל זאת' : 'ביטול'}', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final tabA = ToolTab(toolId: 'p.a', title: 'תוסף-A', instanceId: 'a1');
      final tabB = ToolTab(toolId: 'p.b', title: 'תוסף-B', instanceId: 'b1');
      final other = ToolTab(toolId: 'builtin.calendar', title: 'לוח שנה');
      final registry = PluginUnsavedChangesRegistry.instance;
      const keyB = (pluginId: 'p.b', instanceId: 'b1');
      registry.set(keyB, hasChanges: true, message: 'הטיוטה תאבד');
      addTearDown(() => registry.removeInstance(keyB));

      final plugins = _PluginBloc([
        _plugin('p.a', 'תוסף-A'),
        _plugin('p.b', 'תוסף-B'),
      ]);
      addTearDown(plugins.close);
      final tabsBloc = TabsBloc(
        repository: _TabsRepository(),
        disposeDelay: Duration.zero,
      );
      addTearDown(tabsBloc.close);
      tabsBloc.add(ReplaceAllTabs([tabA, other, tabB], 1));

      final selection = PluginSelection();
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: _SettingsBloc()),
            BlocProvider<PluginSystemBloc>.value(value: plugins),
            BlocProvider<PluginUpdatesCubit>(
              create: (_) => PluginUpdatesCubit(),
            ),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
          ],
          child: MaterialApp(
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(
                body: Column(
                  children: [
                    PluginSelectionBar(selection: selection),
                    Expanded(
                      child: SettingsTabScrollView(
                        child: ToolsManagementPanel(selection: selection),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('בחירה'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('תוסף-A'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('תוסף-B'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('השבת'));
      await tester.pumpAndSettle();

      expect(find.text(unsavedChangesDialogTitle), findsOneWidget);
      expect(find.textContaining('הטיוטה תאבד'), findsOneWidget);
      expect(plugins.recorded, isEmpty);
      await tester.tap(
        find.text(confirm ? unsavedChangesCloseAnyway : 'ביטול'),
      );
      await tester.pumpAndSettle();

      if (!confirm) {
        expect(plugins.recorded, isEmpty);
        expect(tabsBloc.state.tabs, [tabA, other, tabB]);
        expect(registry.hasUnsavedChanges(keyB), isTrue);
        return;
      }
      expect(
        plugins.recorded.whereType<DisablePluginRequested>().map(
          (e) => e.pluginId,
        ),
        unorderedEquals(['p.a', 'p.b']),
      );
      expect(tabsBloc.state.tabs, [same(other)]);
    });
  }
}
