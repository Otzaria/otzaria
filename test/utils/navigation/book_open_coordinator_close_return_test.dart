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

  Future<OpenedTab> closeTabOpenedFrom(Screen screen) async {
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
      initialState: NavigationState(currentScreen: screen),
    );
    final coordinator = BookOpenCoordinator(
      tabsBloc: tabsBloc,
      historyBloc: historyBloc,
      navigationBloc: navigationBloc,
    );
    try {
      for (final tab in [_tab('א', 1), _tab('ב', 2), _tab('ג', 3)]) {
        tabsBloc.add(AddTab(tab));
      }
      await tabsBloc.stream.firstWhere((s) => s.tabs.length == 3);
      tabsBloc.add(const SetCurrentTab(0));
      await tabsBloc.stream.firstWhere((s) => s.currentTabIndex == 0);

      final opened = _tab('חדש', 4);
      coordinator.openTab(opened);
      await tabsBloc.stream.firstWhere((s) => s.tabs.length == 4);
      expect(tabsBloc.state.currentTab, same(opened));

      tabsBloc.add(RemoveTab(opened));
      await tabsBloc.stream.firstWhere((s) => s.tabs.length == 3);
      return tabsBloc.state.currentTab!;
    } finally {
      await tabsBloc.close();
    }
  }

  test('טאב שנפתח מתוך טאב פתוח — הסגירה חוזרת לטאב שממנו הגיעו', () async {
    final current = await closeTabOpenedFrom(Screen.reading);
    expect(current.title, 'א');
  });

  test('טאב שנפתח מהספרייה — הסגירה ממשיכה לטאב השכן', () async {
    final current = await closeTabOpenedFrom(Screen.library);
    expect(current.title, 'ג');
  });
}
