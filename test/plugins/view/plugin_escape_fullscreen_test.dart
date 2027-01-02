import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/core/windowing/app_window_controller.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/plugins/view/widgets/plugin_webview_focus_restorer.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/shortcuts/keyboard_shortcuts.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:provider/provider.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../test_helpers/stub_navigation_bloc.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _MockTabsBloc extends MockBloc<TabsEvent, TabsState>
    implements TabsBloc {}

class _MockHistoryBloc extends MockBloc<HistoryEvent, HistoryState>
    implements HistoryBloc {}

class _FakeWindow extends Fake
    implements AppWindowController, AppWindowGeometry {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// ה-WebView של לינוקס מוסר את Escape גם לדף וגם לעץ של Flutter.
void main() {
  setUpAll(() => Settings.init(cacheProvider: MemorySettingsCache()));

  for (final (platform, inPage, stays) in const [
    (TargetPlatform.linux, true, true),
    (TargetPlatform.linux, false, false),
    // שם מקש שהגיע ל-Flutter לא הגיע לדף, ואין מי שיחזיר אותו.
    (TargetPlatform.windows, true, false),
  ]) {
    testWidgets(
      '${platform.name}: Escape ${inPage ? 'כשהפוקוס בדף התוסף' : 'מחוץ לדף'} '
      '${stays ? 'אינו יוצא ממסך מלא לפני הדף' : 'יוצא ממסך מלא'}',
      (tester) async {
        final settings = _MockSettingsBloc();
        whenListen(
          settings,
          const Stream<SettingsState>.empty(),
          initialState: SettingsState.initial(),
        );
        final tabs = _MockTabsBloc();
        whenListen(
          tabs,
          const Stream<TabsState>.empty(),
          initialState: TabsState.initial(),
        );
        final navigation = StubNavigationBloc();
        final fullscreen = WindowFullscreenCubit(
          initial: true,
          persist: (_) async {},
        );
        final focus = FocusNode();
        addTearDown(() async {
          await navigation.close();
          await fullscreen.close();
          focus.dispose();
        });
        final window = _FakeWindow();
        final page = Focus(focusNode: focus, child: const SizedBox.expand());
        await tester.pumpWidget(
          AppWindowScope(
            controller: window,
            geometry: window,
            child: MultiBlocProvider(
              providers: [
                BlocProvider<SettingsBloc>.value(value: settings),
                BlocProvider<TabsBloc>.value(value: tabs),
                BlocProvider<HistoryBloc>.value(value: _MockHistoryBloc()),
                BlocProvider<NavigationBloc>.value(value: navigation),
                BlocProvider<WindowFullscreenCubit>.value(value: fullscreen),
                Provider<FocusRepository>.value(value: FocusRepository()),
              ],
              child: MaterialApp(
                home: KeyboardShortcuts(
                  onFindRefRequested: () {},
                  child: inPage
                      ? PluginWebViewFocusRestorer(
                          onRestore: () {},
                          child: page,
                        )
                      : page,
                ),
              ),
            ),
          ),
        );
        focus.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(fullscreen.state, stays);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }
}
