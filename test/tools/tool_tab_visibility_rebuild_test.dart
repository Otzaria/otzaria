import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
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
  }) async {
    final shown = ValueNotifier<bool>(visible);
    addTearDown(shown.dispose);
    final screen = ToolTabScreen(
      tab: ToolTab(toolId: 'builtin.measurements', title: 'מידות ושיעורים'),
    );
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          BlocProvider<WindowFullscreenCubit>.value(value: fullscreen),
          BlocProvider<PluginSystemBloc>.value(value: plugins),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: shown,
              builder: (context, enabled, child) =>
                  TickerMode(enabled: enabled, child: child!),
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
}

class _TestPluginSystemBloc extends Cubit<PluginSystemState>
    implements PluginSystemBloc {
  _TestPluginSystemBloc() : super(const PluginSystemLoaded([]));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
