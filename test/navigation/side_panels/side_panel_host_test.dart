import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';
import 'package:otzaria/find_ref/bloc/find_ref_bloc.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/find_ref/view/find_ref_panel.dart';
import 'package:otzaria/library/view/library_panel.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/side_panels/side_panel_host.dart';
import 'package:otzaria/navigation/side_panels/side_panels_controller.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_controller.dart';
import 'package:otzaria/navigation/view/custom_title_bar.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/search/view/search_dialog.dart';
import 'package:otzaria/search/view/search_scope_menu.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/widgets/back_to_reading_item.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tools/view/tools_launcher_panel.dart';
import 'package:otzaria/widgets/layout/context_overlay_panel.dart';
import 'package:otzaria/widgets/layout/floating_panel.dart';
import 'package:otzaria/widgets/layout/resizable_drag_handle.dart';
import 'package:otzaria/widgets/navigation/nav_rail_item.dart';
import 'package:otzaria/widgets/navigation/sidebar_nav_item.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../support/side_panel_harness.dart';
import '../small_screens/small_screens_fixture.dart';

/// החלוניות בחלון הראשי האמיתי: המארח, סרגל הניווט ומקש החזרה.
void main() {
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pumpWindow(
    WidgetTester tester, {
    SmallScreen screen = SmallScreen.home,
  }) async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    const size = Size(1280, 800);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(resetTestSidePanels);
    addTearDown(TitleBarFlyoutController.current.close);
    final wrap = smallScreenProviders(tester, screen: screen, size: size);
    final findRef = FindRefBloc(findRefRepository: FindRefRepository());
    addTearDown(findRef.close);
    await tester.pumpWidget(
      wrap(
        BlocProvider<FindRefBloc>.value(
          value: findRef,
          child: MaterialApp(
            navigatorKey: navigatorKey,
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            supportedLocales: const [Locale('he', 'IL')],
            locale: const Locale('he', 'IL'),
            theme: AppThemeData.light(
              AppThemeData.createColorScheme(
                AppSeedColors.defaultLight,
                Brightness.light,
              ),
              compactMenuMode: false,
            ).copyWith(platform: TargetPlatform.windows),
            home: const MainWindowScreen(),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  final contents = find.byType(SidePanelScope, skipOffstage: false);
  final overlay = find.descendant(
    of: find.byType(SidePanelHost),
    matching: find.byType(ContextOverlayPanel),
  );

  NavRailItem navItem(WidgetTester tester, String label) => tester
      .widgetList<NavRailItem>(find.byType(NavRailItem))
      .singleWhere((item) => item.label == label);

  Set<String> selectedItems(WidgetTester tester) => {
    for (final item in tester.widgetList<NavRailItem>(find.byType(NavRailItem)))
      if (item.isSelected) item.label,
  };

  Screen currentScreen(WidgetTester tester) => tester
      .element(find.byType(MainWindowScreen))
      .read<NavigationBloc>()
      .state
      .currentScreen;

  // בבדיקה הפלטפורמה אינה אנדרואיד, ולכן החזרה מופעלת דרך ה-PopScope עצמו.
  Future<void> pressBack(WidgetTester tester) async {
    final popScope = find
        .descendant(
          of: find.byType(MainWindowScreen),
          matching: find.byWidgetPredicate((w) => w is PopScope),
        )
        .first;
    (tester.widget(popScope) as PopScope).onPopInvokedWithResult!(false, null);
    await settle(tester);
  }

  final windows = TargetPlatformVariant.only(TargetPlatform.windows);

  testWidgets('לחיצות בסרגל מחליפות חלונית, ולחיצה חוזרת סוגרת', (
    tester,
  ) async {
    await pumpWindow(tester);
    expect(contents, findsNothing);
    expect(selectedItems(tester), isEmpty);

    navItem(tester, 'ספרייה').onTap();
    await settle(tester);
    expect(find.byType(LibraryPanel), findsOneWidget);
    expect(selectedItems(tester), {'ספרייה'});

    navItem(tester, 'איתור').onTap();
    await settle(tester);
    expect(contents, findsOneWidget, reason: 'חלונית אחת בלבד');
    expect(find.byType(FindRefPanel), findsOneWidget);
    expect(find.byType(LibraryPanel, skipOffstage: false), findsNothing);
    expect(selectedItems(tester), {'איתור'});

    navItem(tester, 'איתור').onTap();
    await settle(tester);
    expect(contents, findsNothing);
    expect(selectedItems(tester), isEmpty);
    expect(tester.takeException(), isNull);
  }, variant: windows);

  testWidgets('פריט של מסך סוגר את החלונית, גם כשהמסך כבר מוצג', (
    tester,
  ) async {
    await pumpWindow(tester);
    for (final reason in ['מעבר למסך', 'המסך כבר מוצג']) {
      testSidePanels.open(SidePanel.tools);
      await settle(tester);
      navItem(tester, 'הגדרות').onTap();
      await settle(tester);
      expect(testSidePanels.isOpen, isFalse, reason: reason);
      expect(currentScreen(tester), Screen.settings);
      expect(selectedItems(tester), {'הגדרות'});
    }
  }, variant: windows);

  testWidgets('לחיצה שנייה על "הגדרות" סוגרת אותן', (tester) async {
    await pumpWindow(tester);
    for (var round = 0; round < 2; round++) {
      navItem(tester, 'הגדרות').onTap();
      await settle(tester);
      expect(currentScreen(tester), Screen.settings);

      navItem(tester, 'הגדרות').onTap();
      await settle(tester);
      expect(currentScreen(tester), Screen.reading);
      expect(selectedItems(tester), isEmpty);
    }
    expect(tester.takeException(), isNull);
  }, variant: windows);

  testWidgets('לחיצה שנייה על "הגדרות" מחזירה לתוצאות החיפוש הפתוחות', (
    tester,
  ) async {
    await pumpWindow(tester, screen: SmallScreen.search);
    navItem(tester, 'הגדרות').onTap();
    await settle(tester);
    navItem(tester, 'הגדרות').onTap();
    await settle(tester);
    expect(currentScreen(tester), Screen.search);
    expect(selectedItems(tester), {'חיפוש'});
  }, variant: windows);

  testWidgets('הקיצור שעל "חזרה לקריאה" מגיע לאותו מקום כמו הכפתור', (
    tester,
  ) async {
    final originalIsMac = ShortcutHelper.isMacForTesting;
    ShortcutHelper.isMacForTesting = false;
    addTearDown(() => ShortcutHelper.isMacForTesting = originalIsMac);
    await pumpWindow(tester, screen: SmallScreen.search);
    for (final leave in <Future<void> Function()>[
      () => tester.tap(find.byType(BackToReadingItem)),
      () async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
      },
    ]) {
      navItem(tester, 'הגדרות').onTap();
      await settle(tester);
      expect(currentScreen(tester), Screen.settings);
      await leave();
      await settle(tester);
      expect(currentScreen(tester), Screen.search);
    }
  }, variant: windows);

  testWidgets('"חזרה לקריאה" בראש ההגדרות מחזירה לקריאה, ו"עיון" אינו בסרגל', (
    tester,
  ) async {
    await pumpWindow(tester);
    final back = find.widgetWithText(BackToReadingItem, 'חזרה לקריאה');
    expect(back.hitTestable(), findsNothing);
    expect(
      tester
          .widgetList<NavRailItem>(find.byType(NavRailItem))
          .map((item) => item.label),
      isNot(contains('עיון')),
    );

    navItem(tester, 'הגדרות').onTap();
    await settle(tester);
    // מעל הלשוניות, ולכן לא נגלל איתן.
    expect(
      tester.getRect(back.hitTestable()).bottom,
      lessThan(
        tester.getRect(find.widgetWithText(SidebarNavItem, 'מראה')).top,
      ),
    );
    await tester.tap(back);
    await settle(tester);
    expect(currentScreen(tester), Screen.reading);
    expect(back.hitTestable(), findsNothing);
  }, variant: windows);

  testWidgets('מעבר מסך שלא מהסרגל סוגר את החלונית', (tester) async {
    await pumpWindow(tester);
    testSidePanels.open(SidePanel.library);
    await settle(tester);

    tester
        .element(find.byType(MainWindowScreen))
        .read<NavigationBloc>()
        .add(const NavigateToScreen(Screen.settings));
    await settle(tester);
    expect(testSidePanels.isOpen, isFalse);
    expect(contents, findsNothing);
  }, variant: windows);

  testWidgets('התוכן נשאר בזמן ההחלקה החוצה ונעלם אחריה', (tester) async {
    await pumpWindow(tester);
    testSidePanels.open(SidePanel.library);
    await settle(tester);
    final state = tester.state(find.byType(LibraryPanel));

    testSidePanels.close();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(tester.state(find.byType(LibraryPanel)), same(state));
    expect(find.byType(LibraryPanel).hitTestable(), findsNothing);

    await settle(tester);
    expect(contents, findsNothing);
  }, variant: windows);

  testWidgets('"כלים" מסתיימת עם הכלים, ושאר החלוניות בגובה מלא', (
    tester,
  ) async {
    await pumpWindow(tester);
    final panel = find.descendant(
      of: overlay,
      matching: find.byType(FloatingPanel),
    );
    final available = tester.getSize(overlay).height - 10 - 12;
    for (final (name, fits) in [
      (SidePanel.tools, true),
      (SidePanel.extensions, false),
      (SidePanel.library, false),
      (SidePanel.tools, true),
      (SidePanel.findRef, false),
    ]) {
      testSidePanels.open(name);
      await settle(tester);
      final height = tester.getSize(panel).height;
      expect(
        height,
        fits ? lessThan(available * 0.75) : moreOrLessEquals(available),
        reason: '$name',
      );
      if (fits) {
        expect(
          tester.getRect(find.byType(ToolTile).last).bottom,
          moreOrLessEquals(tester.getRect(panel).bottom - AppTokens.spaceMD),
        );
      }
    }
  }, variant: windows);

  testWidgets('רוחב שנגרר נשמר במעבר בין החלוניות ואחרי סגירה', (
    tester,
  ) async {
    await pumpWindow(tester);
    testSidePanels.open(SidePanel.library);
    await settle(tester);
    expect(tester.getSize(contents).width, SidePanelHost.width);

    await tester.drag(
      find.descendant(
        of: overlay,
        matching: find.byType(ResizableDragHandle),
      ),
      const Offset(-80, 0),
      touchSlopX: 0,
    );
    await settle(tester);
    final width = tester.getSize(contents).width;
    expect(width, greaterThan(SidePanelHost.width));

    testSidePanels.open(SidePanel.findRef);
    await settle(tester);
    expect(tester.getSize(contents).width, width);

    testSidePanels.close();
    await settle(tester);
    testSidePanels.open(SidePanel.tools);
    await settle(tester);
    expect(tester.getSize(contents).width, width);
  }, variant: windows);

  testWidgets('Esc, לחיצה לצד החלונית ולחיצה בפס הכותרת סוגרים', (
    tester,
  ) async {
    await pumpWindow(tester);
    final closers = <String, Future<void> Function()>{
      'Esc': () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
      'לצד החלונית': () {
        final area = tester.getRect(overlay);
        final panel = tester.getRect(contents);
        return tester.tapAt(
          Offset((area.left + panel.left) / 2, area.center.dy),
        );
      },
      'פס הכותרת': () =>
          tester.tapAt(tester.getCenter(find.byType(CustomTitleBar))),
    };
    for (final MapEntry(key: name, value: close) in closers.entries) {
      testSidePanels.open(SidePanel.findRef);
      await settle(tester);
      expect(contents, findsOneWidget, reason: name);
      await close();
      await settle(tester);
      expect(testSidePanels.isOpen, isFalse, reason: name);
      expect(contents, findsNothing, reason: name);
    }
  }, variant: windows);

  testWidgets('דיאלוג פתוח נסגר לפני החלונית, ודיאלוג עסוק מונע אותה', (
    tester,
  ) async {
    await pumpWindow(tester);
    final context = tester.element(find.byType(MainWindowScreen));
    showDialog<void>(
      context: context,
      builder: (_) => const AlertDialog(title: Text('דיאלוג')),
    );
    await settle(tester);
    testSidePanels.open(SidePanel.library);
    await settle(tester);
    expect(find.text('דיאלוג'), findsNothing);
    expect(testSidePanels.panel, SidePanel.library);

    testSidePanels.close();
    showDialog<void>(
      context: context,
      builder: (_) => const PopScope(
        canPop: false,
        child: AlertDialog(title: Text('התקנה פעילה')),
      ),
    );
    await settle(tester);
    testSidePanels.open(SidePanel.library);
    await settle(tester);
    expect(find.text('התקנה פעילה'), findsOneWidget);
    expect(testSidePanels.isOpen, isFalse);
    Navigator.of(context).pop();
    await settle(tester);
  }, variant: windows);

  testWidgets('חלונית צד וחלונית צפה של פס הכותרת מחליפות זו את זו', (
    tester,
  ) async {
    await pumpWindow(tester);
    final flyouts = TitleBarFlyoutController.current;
    testSidePanels.open(SidePanel.library);
    await settle(tester);

    flyouts.open(TitleBarFlyout.history);
    await settle(tester);
    expect(testSidePanels.isOpen, isFalse);
    expect(flyouts.flyout, TitleBarFlyout.history);

    testSidePanels.open(SidePanel.findRef);
    await settle(tester);
    expect(testSidePanels.panel, SidePanel.findRef);
    expect(flyouts.flyout, isNull);
  }, variant: windows);

  testWidgets('חלונית פתוחה היא המודגשת גם כשכלי מוצמד פעיל', (tester) async {
    await pumpWindow(tester);
    final context = tester.element(find.byType(MainWindowScreen));
    final settings = context.read<SettingsBloc>();
    final tabs = context.read<TabsBloc>();
    final tool = ToolTab(toolId: 'builtin.gematria', title: 'גימטריה');
    addTearDown(tool.dispose);
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    settings.emit(
      settings.state.copyWith(
        builtInToolsPinnedToNavRail: {'builtin.gematria'},
      ),
    );
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    tabs.emit(tabs.state.copyWith(tabs: [tool], currentTabIndex: 0));
    await settle(tester);
    expect(selectedItems(tester), contains('גימטריה'));

    testSidePanels.open(SidePanel.tools);
    await settle(tester);
    expect(selectedItems(tester), {'כלים'});

    testSidePanels.close();
    await settle(tester);
    expect(selectedItems(tester), contains('גימטריה'));
  }, variant: windows);

  testWidgets('מקש החזרה: מסך מלא, חלונית צד, חלונית צפה, הגדרות תצוגה, '
      'חזרה לקריאה ויציאה בלחיצה כפולה', (tester) async {
    await pumpWindow(tester);
    var exits = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemNavigator.pop') exits++;
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final context = tester.element(find.byType(MainWindowScreen));
    final fullscreen = context.read<WindowFullscreenCubit>();
    final flyouts = TitleBarFlyoutController.current;
    Future<void> back() => pressBack(tester);

    context.read<NavigationBloc>().add(const NavigateToScreen(Screen.settings));
    await settle(tester);
    testSidePanels.open(SidePanel.findRef);
    await fullscreen.set(true);
    await settle(tester);

    await back();
    expect(fullscreen.state, isFalse);
    expect(testSidePanels.isOpen, isTrue);

    await back();
    expect(testSidePanels.isOpen, isFalse);
    expect(currentScreen(tester), Screen.settings);

    await back();
    expect(currentScreen(tester), Screen.reading);

    CustomTitleBar titleBar() => tester.widget(find.byType(CustomTitleBar));
    titleBar().onReadingSettingsPressed!();
    flyouts.open(TitleBarFlyout.history);
    await settle(tester);
    expect(titleBar().isReadingSettingsPanelOpen, isTrue);

    await back();
    expect(flyouts.flyout, isNull);
    expect(titleBar().isReadingSettingsPanelOpen, isTrue);

    await back();
    expect(titleBar().isReadingSettingsPanelOpen, isFalse);

    await back();
    expect(exits, 0);
    expect(find.text(CommonMessages.pressBackAgainToExit), findsOneWidget);

    await back();
    expect(exits, 1);
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
  }, variant: windows);

  testWidgets('מקש החזרה סוגר את רשימת הספרים של החיפוש לפני החלונית', (
    tester,
  ) async {
    await pumpWindow(tester);
    testSidePanels.open(SidePanel.search);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('search-scope-row')));
    await settle(tester);
    expect(find.byType(SearchScopeMenu), findsOneWidget);

    await pressBack(tester);
    expect(find.byType(SearchScopeMenu), findsNothing);
    expect(testSidePanels.panel, SidePanel.search);

    await pressBack(tester);
    expect(testSidePanels.isOpen, isFalse);
  }, variant: windows);

  for (final editing in [true, false]) {
    for (final split in [false, true]) {
      testWidgets('סגירת הכרטיסייה של החיפוש סוגרת את החלונית, '
          'עריכה: $editing, מפוצלת: $split', (tester) async {
        await pumpWindow(tester);
        final tabs = tester
            .element(find.byType(MainWindowScreen))
            .read<TabsBloc>();
        void show(List<OpenedTab> open) {
          // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
          tabs.emit(tabs.state.copyWith(tabs: open, currentTabIndex: 0));
        }

        final target = SearchingTab.newSearch('חיפוש', '');
        final other = ToolTab(toolId: 'builtin.gematria', title: 'גימטריה');
        final last = ToolTab(toolId: 'builtin.notes', title: 'הערות');
        addTearDown(target.dispose);
        addTearDown(other.dispose);
        addTearDown(last.dispose);
        show([last, target, other]);
        await settle(tester);
        testSidePanels.openSearch(
          editing
              ? SearchPanelRequest(editTab: target)
              : SearchPanelRequest(existingTab: target),
        );
        await settle(tester);
        expect(find.byType(SearchDialog), findsOneWidget);

        show([
          last,
          if (split) CombinedTab(rightTab: other, leftTab: target) else target,
        ]);
        await settle(tester);
        expect(
          testSidePanels.panel,
          SidePanel.search,
          reason: 'הכרטיסייה עדיין פתוחה',
        );

        show([last]);
        await settle(tester);
        expect(testSidePanels.isOpen, isFalse);
        expect(find.byType(SearchDialog), findsNothing);
        expect(tester.takeException(), isNull);
      }, variant: windows);
    }
  }
}
