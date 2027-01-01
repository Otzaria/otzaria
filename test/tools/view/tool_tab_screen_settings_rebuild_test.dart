import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tools/measurement_converter/measurement_converter_screen.dart';
import 'package:otzaria/tools/view/tool_tab_screen.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _MockPluginSystemBloc
    extends MockBloc<PluginSystemEvent, PluginSystemState>
    implements PluginSystemBloc {}

/// טאב כלי פתוח (גם ברקע) נבנה מחדש רק כשמשתנה מה שהוא קורא מההגדרות:
/// הכלים המוסתרים ומצב לא מקוון. שינוי רוחב עמודה או חלונית אינו נוגע בו.
void main() {
  testWidgets('שינוי הגדרה שהכלי אינו קורא אינו בונה את הכלי מחדש', (
    tester,
  ) async {
    final settings = _MockSettingsBloc();
    final plugins = _MockPluginSystemBloc();
    final initial = SettingsState.initial();
    final settingsStates = StreamController<SettingsState>();
    addTearDown(settingsStates.close);
    whenListen(settings, settingsStates.stream, initialState: initial);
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
            body: ToolTabScreen(
              tab: ToolTab(toolId: 'builtin.measurements', title: 'מידות'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    MeasurementConverterScreen page() =>
        tester.widget(find.byType(MeasurementConverterScreen));
    final before = page();

    // אותן פעולות קריאה יום-יומיות ששומרות רוחב בהגדרות.
    final widths = initial.copyWith(
      readingTabsColumnWidth: initial.readingTabsColumnWidth + 40,
      commentaryPaneWidth: initial.commentaryPaneWidth + 40,
      sidebarWidth: initial.sidebarWidth + 40,
    );
    settingsStates.add(widths);
    await tester.pump();
    await tester.pump();

    expect(identical(page(), before), isTrue);

    // מצב לא מקוון כן נקרא (תוספים שחסומים בו): הטאב נבנה מחדש.
    settingsStates.add(widths.copyWith(isOfflineMode: !widths.isOfflineMode));
    await tester.pump();
    await tester.pump();

    expect(identical(page(), before), isFalse);

    // מה שהכלי כן קורא: הסתרתו מציגה את ההודעה.
    final hidden = widths.copyWith(
      hiddenBuiltInToolIds: {'builtin.measurements'},
    );
    settingsStates.add(hidden);
    await tester.pump();
    await tester.pump();

    expect(find.byType(MeasurementConverterScreen), findsNothing);
    expect(find.textContaining('מוסתר'), findsOneWidget);
  });
}
