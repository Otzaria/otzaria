import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tools/measurement_converter/measurement_converter_screen.dart';
import 'package:otzaria/tools/view/tool_tab_screen.dart';
import 'package:otzaria/utils/ui/editable_focus.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _MockPluginSystemBloc
    extends MockBloc<PluginSystemEvent, PluginSystemState>
    implements PluginSystemBloc {}

/// חזרה לכרטיסיית כלי: קיצורי הכלי ומקשי הגלילה פועלים בלי לחיצה בעכבר.
void main() {
  final tab = ToolTab(toolId: 'builtin.measurements', title: 'מידות');
  final elsewhere = FocusNode(debugLabel: 'elsewhere');

  Future<void> pumpTool(WidgetTester tester, {Size? size}) async {
    tester.view.physicalSize = size ?? const Size(1200, 500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    ShortcutHelper.isMacForTesting = false;
    addTearDown(() => ShortcutHelper.isMacForTesting = null);
    final settings = _MockSettingsBloc();
    final plugins = _MockPluginSystemBloc();
    whenListen(
      settings,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial(),
    );
    whenListen(
      plugins,
      const Stream<PluginSystemState>.empty(),
      initialState: PluginSystemInitial(),
    );
    final fullscreen = WindowFullscreenCubit(
      initial: false,
      persist: (_) async {},
    );
    addTearDown(fullscreen.close);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<PluginSystemBloc>.value(value: plugins),
          BlocProvider<WindowFullscreenCubit>.value(value: fullscreen),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                Focus(focusNode: elsewhere, child: const SizedBox(height: 1)),
                Expanded(child: ToolTabScreen(tab: tab)),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> leaveAndReturn(WidgetTester tester) async {
    elsewhere.requestFocus();
    await tester.pump();
    FocusRepository.of(
      tester.element(find.byType(ToolTabScreen)),
    ).requestTabContentFocus(tab);
    await tester.pump();
  }

  tearDownAll(elsewhere.dispose);

  testWidgets('מחשב: הרכיב שהיה ממוקד בכלי חוזר להיות ממוקד', (tester) async {
    DeviceChrome.debugMobileOverride = false;
    addTearDown(() => DeviceChrome.debugMobileOverride = null);
    await pumpTool(tester);
    final inside = FocusManager.instance.primaryFocus;
    expect(
      inside?.context?.findAncestorWidgetOfExactType<ToolTabScreen>(),
      isNotNull,
      reason: 'הכלי ממקד את עצמו בפתיחה',
    );

    await leaveAndReturn(tester);
    expect(FocusManager.instance.primaryFocus, same(inside));
  });

  testWidgets('טלפון: לא אל שדה טקסט, ומקשי הדפדוף עדיין גוללים', (
    tester,
  ) async {
    DeviceChrome.debugMobileOverride = true;
    addTearDown(() => DeviceChrome.debugMobileOverride = null);
    await pumpTool(tester, size: const Size(800, 380));
    await tester.tap(find.byType(EditableText).first);
    await tester.pumpAndSettle();
    expect(isEditableTextFocusTarget(), isTrue);

    await leaveAndReturn(tester);
    expect(isEditableTextFocusTarget(), isFalse);

    final position = tester
        .stateList<ScrollableState>(
          find.descendant(
            of: find.byType(MeasurementConverterScreen),
            matching: find.byType(Scrollable),
          ),
        )
        .map((state) => state.position)
        .firstWhere(
          (position) =>
              position.axis == Axis.vertical && position.maxScrollExtent > 0,
        );
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));
  });
}
