import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/utils/navigation/book_open_coordinator.dart';

import '../../test_helpers/memory_cache_provider.dart';

class _MockHistoryBloc extends MockBloc<HistoryEvent, HistoryState>
    implements HistoryBloc {}

class _MockNavigationBloc extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {}

class _MemoryTabsRepository extends TabsRepository {
  @override
  List<OpenedTab> loadTabs({bool newRuntime = false}) => const [];

  @override
  int loadCurrentTabIndex() => 0;

  @override
  Future<void> saveTabs(List<OpenedTab> tabs, int currentTabIndex) async {}

  @override
  Future<void> saveCurrentTabIndex(
    List<OpenedTab> tabs,
    int currentTabIndex,
  ) async {}
}

TextBookTab _tab(String title, int categoryId) => TextBookTab(
  book: TextBook(title: title, categoryId: categoryId),
  index: 0,
);

/// issue #6578: סגירת טאב חוזרת לטאב שממנו הגיעו אליו, כמו בדפדפן; טאב
/// שנפתח מהספרייה ממשיך לשכן ברצועה.
void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  Future<BookOpenCoordinator> setUpTabs({bool fromLibrary = false}) async {
    final tabsBloc = TabsBloc(
      repository: _MemoryTabsRepository(),
      disposeDelay: Duration.zero,
    );
    final historyBloc = _MockHistoryBloc();
    final navigationBloc = _MockNavigationBloc();
    whenListen(
      historyBloc,
      const Stream<HistoryState>.empty(),
      initialState: HistoryInitial(),
    );
    whenListen(
      navigationBloc,
      const Stream<NavigationState>.empty(),
      initialState: const NavigationState(currentScreen: Screen.reading),
    );
    final coordinator = BookOpenCoordinator(
      tabsBloc: tabsBloc,
      historyBloc: historyBloc,
      navigationBloc: navigationBloc,
      fromLibrary: fromLibrary,
    );
    addTearDown(tabsBloc.close);
    addTearDown(historyBloc.close);
    addTearDown(navigationBloc.close);
    for (final tab in [_tab('א', 1), _tab('ב', 2), _tab('ג', 3)]) {
      tabsBloc.add(AddTab(tab));
    }
    await tabsBloc.stream.firstWhere((s) => s.tabs.length == 3);
    tabsBloc.add(const SetCurrentTab(0));
    await tabsBloc.stream.firstWhere((s) => s.currentTabIndex == 0);
    return coordinator;
  }

  Future<void> closeTab(TabsBloc tabs, OpenedTab tab) async {
    tabs.add(RemoveTab(tab));
    await tabs.stream.firstWhere((s) => !s.tabs.contains(tab));
  }

  for (final (fromLibrary, expected) in [(false, 'א'), (true, 'ג')]) {
    test('סגירת טאב שנפתח ${fromLibrary ? 'מהספרייה' : 'מהקורא'} עוברת '
        'ל־$expected', () async {
      final coordinator = await setUpTabs(fromLibrary: fromLibrary);
      final tabs = coordinator.tabsBloc;
      final opened = _tab('חדש', 4);
      coordinator.openTab(opened);
      await tabs.stream.firstWhere((s) => s.currentTab == opened);

      await closeTab(tabs, opened);
      expect(tabs.state.currentTab?.title, expected);
    });
  }

  test('פתיחה מהספרייה ממקדת טאב קיים וסגירתו עוברת לשכן', () async {
    final coordinator = await setUpTabs(fromLibrary: true);
    final tabs = coordinator.tabsBloc;
    final existing = tabs.state.tabs[1] as TextBookTab;
    coordinator.openBook(existing.book, null, '');
    await tabs.stream.firstWhere((s) => s.currentTab == existing);

    expect(tabs.activeIndexAfterRemoving({existing}), 1);
    await closeTab(tabs, existing);
    expect(tabs.state.currentTab?.title, 'ג');
  });

  test('פירוק טאב ספרייה שומר את כלל הסגירה בחלונית הפעילה', () async {
    final coordinator = await setUpTabs(fromLibrary: true);
    final tabs = coordinator.tabsBloc;
    final other = _tab('ד', 4);
    final active = _tab('ה', 5);
    final split = CombinedTab(rightTab: other, leftTab: active);
    coordinator.openTab(split);
    await tabs.stream.firstWhere((s) => s.currentTab == split);
    tabs.add(SetActivePane(active));
    await tabs.stream.firstWhere((s) => s.activePane == active);
    tabs.add(const ExpandCombinedTab(3));
    await tabs.stream.firstWhere((s) => s.currentTab == active);

    await closeTab(tabs, other);
    expect(tabs.state.currentTab, same(active));
    await closeTab(tabs, active);
    expect(tabs.state.currentTab?.title, 'ג');
  });

  test('מיזוג טאב ספרייה פעיל שומר את כלל הסגירה', () async {
    final coordinator = await setUpTabs(fromLibrary: true);
    final tabs = coordinator.tabsBloc;
    final opened = _tab('ד', 4);
    coordinator.openTab(opened);
    await tabs.stream.firstWhere((s) => s.currentTab == opened);
    tabs.add(CreateCombinedTab(rightTab: tabs.state.tabs[2], leftTab: opened));
    final split = await tabs.stream.firstWhere(
      (s) => s.currentTab is CombinedTab,
    );

    await closeTab(tabs, split.currentTab!);
    expect(tabs.state.currentTab?.title, 'ב');
  });

  test('קיצור הטאב האחרון ממשיך לנהל את סדר הצפייה', () async {
    final coordinator = await setUpTabs(fromLibrary: true);
    final tabs = coordinator.tabsBloc;
    final opened = _tab('ד', 4);
    coordinator.openTab(opened);
    await tabs.stream.firstWhere((s) => s.currentTab == opened);
    tabs.add(NavigateToLastViewedTab());
    await tabs.stream.firstWhere((s) => s.currentTabIndex == 0);
    tabs.add(NavigateToLastViewedTab());
    await tabs.stream.firstWhere((s) => s.currentTab == opened);

    await closeTab(tabs, opened);
    expect(tabs.state.currentTab?.title, 'א');
  });
}
