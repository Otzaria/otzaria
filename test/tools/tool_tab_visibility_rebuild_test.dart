import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_updates_cubit.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tools/measurement_converter/measurement_converter_screen.dart';
import 'package:otzaria/tools/view/tool_tab_screen.dart';

import '../test_helpers/memory_cache_provider.dart';

/// מעבר בין כרטיסיות: כלי שכבר הוצג אינו נבנה מחדש כשהכרטיסיה שלו
/// מוסתרת או מוצגת שוב. TickerMode שימש רק לזיהוי ההצגה הראשונה.
void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  late SettingsBloc settingsBloc;
  late WindowFullscreenCubit fullscreen;
  late _TestPluginSystemBloc plugins;

  setUp(() {
    settingsBloc = SettingsBloc(repository: SettingsRepository())
      ..add(LoadSettings());
    fullscreen = WindowFullscreenCubit(initial: false, persist: (_) async {});
    plugins = _TestPluginSystemBloc();
  });

  tearDown(() async {
    debugOnRebuildDirtyWidget = null;
    await settingsBloc.close();
    await fullscreen.close();
    await plugins.close();
  });

  Future<ValueNotifier<bool>> pumpTool(
    WidgetTester tester, {
    required bool visible,
    String toolId = 'builtin.measurements',
    PluginUpdatesCubit? updates,
    bool reparent = false,
  }) async {
    final shown = ValueNotifier<bool>(visible);
    addTearDown(shown.dispose);
    final screen = ToolTabScreen(
      key: reparent ? GlobalKey<ToolTabScreenState>() : null,
      tab: ToolTab(toolId: toolId, title: 'מידות ושיעורים'),
    );
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          BlocProvider<WindowFullscreenCubit>.value(value: fullscreen),
          BlocProvider<PluginSystemBloc>.value(value: plugins),
          if (updates != null)
            BlocProvider<PluginUpdatesCubit>.value(value: updates),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: shown,
              builder: (context, enabled, child) => TickerMode(
                key: reparent ? ValueKey(enabled) : null,
                enabled: enabled,
                child: child!,
              ),
              child: screen,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return shown;
  }

  testWidgets('a shown tool is not rebuilt when its tab is hidden and shown', (
    tester,
  ) async {
    final shown = await pumpTool(tester, visible: true);
    expect(find.byType(MeasurementConverterScreen), findsOneWidget);

    var builds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is MeasurementConverterScreen) builds++;
    };
    shown.value = false;
    await tester.pump();
    shown.value = true;
    await tester.pump();
    shown.value = false;
    await tester.pump();
    debugOnRebuildDirtyWidget = null;

    expect(builds, 0);
    expect(find.byType(MeasurementConverterScreen), findsOneWidget);
  });

  testWidgets('a hidden tool activates when moved to a visible ancestor', (
    tester,
  ) async {
    final shown = await pumpTool(tester, visible: false, reparent: true);
    final screen = find.byType(ToolTabScreen);
    final originalState = tester.state(screen);
    expect(find.byType(MeasurementConverterScreen), findsNothing);

    shown.value = true;
    await tester.pump();
    await tester.pump();

    expect(tester.state(screen), same(originalState));
    expect(find.byType(MeasurementConverterScreen), findsOneWidget);
  });

  testWidgets('a tool restored in the background is built only when shown', (
    tester,
  ) async {
    final shown = await pumpTool(tester, visible: false);
    expect(find.byType(MeasurementConverterScreen), findsNothing);

    shown.value = true;
    await tester.pump();
    await tester.pump();
    expect(find.byType(MeasurementConverterScreen), findsOneWidget);

    // נשאר בנוי גם כשהכרטיסיה חוזרת לרקע.
    shown.value = false;
    await tester.pump();
    await tester.pump();
    expect(
      find.byType(MeasurementConverterScreen, skipOffstage: false),
      findsOneWidget,
    );
  });

  testWidgets(
    'showing a plugin tab again still asks for the lazy update check',
    (tester) async {
      // The plugin page itself needs the window blocs; only the tab around it
      // is under test, so its missing-provider error is expected here.
      final reportError = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.exception is! ProviderNotFoundException) {
          reportError?.call(details);
        }
      };
      plugins.emit(PluginSystemLoaded([_plugin('qa.updates.plugin')]));
      final updates = _CountingUpdatesCubit();
      addTearDown(updates.close);
      final shown = await pumpTool(
        tester,
        visible: true,
        toolId: 'qa.updates.plugin',
        updates: updates,
      );
      await tester.pump();
      expect(updates.calls, 1);

      shown.value = false;
      await tester.pump();
      final beforeShown = updates.calls;
      shown.value = true;
      await tester.pump();
      await tester.pump();

      // The cubit decides by its TTL / retry time; the tab must still ask, as
      // it did on every return to the tab before (retry after a failed check).
      FlutterError.onError = reportError;
      expect(updates.calls, beforeShown + 1);
    },
  );
}

InstalledPlugin _plugin(String id) => InstalledPlugin(
  pluginId: id,
  name: id,
  version: '1.0.0',
  installPath: '/no/such/plugins/$id',
  entrypointPath: 'index.html',
  enabled: true,
  pinned: false,
  manifest: PluginManifest(
    schemaVersion: 1,
    id: id,
    name: id,
    version: '1.0.0',
    description: 'test',
    author: 'tester',
    homepage: '',
    entrypoint: 'index.html',
    minAppVersion: '1.0.0',
    sdkVersion: '1.x',
    permissions: const [],
    networkEnabled: false,
    networkAllowlist: const [],
    toolTabTitle: id,
    toolTabOrder: 900,
    defaultPinned: false,
    publishedDataTypes: const [],
  ),
  installedAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

class _CountingUpdatesCubit extends Cubit<PluginUpdatesState>
    implements PluginUpdatesCubit {
  _CountingUpdatesCubit() : super(const PluginUpdatesState({}));

  int calls = 0;

  @override
  Future<void> ensureChecked(List<InstalledPlugin> plugins) async => calls++;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestPluginSystemBloc extends Cubit<PluginSystemState>
    implements PluginSystemBloc {
  _TestPluginSystemBloc() : super(const PluginSystemLoaded([]));

  @override
  void add(PluginSystemEvent event) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
