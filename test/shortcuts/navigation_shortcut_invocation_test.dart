import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/shortcuts/keyboard_shortcuts.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_invocation_source.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/tour/models/live_tip.dart';
import 'package:provider/provider.dart';

import '../helpers/memory_settings_cache.dart';
import '../test_helpers/stub_navigation_bloc.dart';
import '../test_helpers/stub_settings_bloc.dart';

class _Tabs extends Cubit<TabsState> implements TabsBloc {
  _Tabs() : super(TabsState(tabs: const [], currentTabIndex: 0));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const libraryKey = 'key-shortcut-open-library-browser';
  late TourCubit tips;
  late GlobalKey<NavigatorState> navigator;
  final invocations = <String>[];

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    ShortcutHelper.isMacForTesting = false;
    ShortcutHelper.isWindowsForTesting = false;
    tips = TourCubit(delayedTipSchedules: const []);
    navigator = GlobalKey<NavigatorState>();
    invocations.clear();
  });

  tearDown(() async {
    await tips.close();
    ShortcutHelper.isMacForTesting = null;
    ShortcutHelper.isWindowsForTesting = null;
  });

  Future<void> pumpShortcuts(
    WidgetTester tester, {
    required Map<String, String> shortcuts,
  }) async {
    for (final entry in shortcuts.entries) {
      await Settings.setValue(entry.key, entry.value);
    }
    final settings = StubSettingsBloc(
      SettingsState.initial().copyWith(shortcuts: shortcuts),
    );
    final navigation = StubNavigationBloc(
      NavigationState(currentScreen: Screen.library),
    );
    final tabs = _Tabs();
    final focus = FocusRepository()..resetForTesting();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await settings.close();
      await navigation.close();
      await tabs.close();
      focus.resetForTesting();
    });
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<NavigationBloc>.value(value: navigation),
          BlocProvider<TabsBloc>.value(value: tabs),
          Provider<FocusRepository>.value(value: focus),
        ],
        child: MaterialApp(
          navigatorKey: navigator,
          home: Scaffold(
            body: KeyboardShortcuts(
              onFindRefRequested: () {},
              onNewSearchRequested: () {},
              onNavigationShortcutInvoked: (key) {
                invocations.add(key);
                tips.recordShortcutInvocation(
                  settingKey: key,
                  source: ShortcutInvocationSource.shortcut,
                );
              },
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  void mouse(String key, int count) {
    for (var i = 0; i < count; i++) {
      tips.recordShortcutInvocation(
        settingKey: key,
        source: ShortcutInvocationSource.mouse,
      );
    }
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
  }

  for (final key in [
    libraryKey,
    'key-shortcut-open-find-ref',
    'key-shortcut-open-reading-screen',
    'key-shortcut-open-new-search',
    'key-shortcut-open-more',
    'key-shortcut-open-settings',
  ]) {
    testWidgets('קיצור מותאם אמיתי מאפס רק את המונה של $key', (tester) async {
      await pumpShortcuts(tester, shortcuts: {key: 'ctrl+alt+q'});
      mouse(key, 2);
      await press(tester, LogicalKeyboardKey.keyQ);
      expect(invocations, [key]);
      mouse(key, 2);
      expect(tips.state.hasActiveLiveTip, isFalse);
      mouse(key, 1);
      expect(tips.state.activeLiveTipId, liveTipSpecForShortcut(key)!.id);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }

  testWidgets('קיצור אחר אינו מדווח כשימוש בקיצור הניווט', (tester) async {
    await pumpShortcuts(
      tester,
      shortcuts: {
        libraryKey: 'ctrl+alt+q',
        ShortcutValidator.openShortcutsListKey: 'ctrl+alt+w',
      },
    );
    mouse(libraryKey, 2);
    await press(tester, LogicalKeyboardKey.keyW);
    expect(invocations, isEmpty);
    mouse(libraryKey, 1);
    expect(tips.state.activeLiveTipId, LiveTipId.libraryShortcutHint);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('route שחוסם ניווט אינו מאפס את המונה', (tester) async {
    await pumpShortcuts(tester, shortcuts: {libraryKey: 'ctrl+alt+q'});
    mouse(libraryKey, 2);
    final dialog = navigator.currentState!.push<void>(
      DialogRoute<void>(
        context: navigator.currentContext!,
        builder: (context) => const PopScope(
          canPop: false,
          child: Dialog(child: TextField(autofocus: true)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.keyQ);
    expect(invocations, isEmpty);
    mouse(libraryKey, 1);
    expect(tips.state.activeLiveTipId, LiveTipId.libraryShortcutHint);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    await dialog;
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
