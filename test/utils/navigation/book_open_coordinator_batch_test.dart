import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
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
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/utils/navigation/book_open_coordinator.dart';

import '../../test_helpers/memory_cache_provider.dart';

class _MockTabsBloc extends MockBloc<TabsEvent, TabsState>
    implements TabsBloc {}

class _MockHistoryBloc extends MockBloc<HistoryEvent, HistoryState>
    implements HistoryBloc {}

class _MockNavigationBloc extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {}

class _MemoryTabsRepository extends TabsRepository {
  @override
  Future<void> saveTabs(List<OpenedTab> tabs, int currentTabIndex) async {}

  @override
  Future<void> saveCurrentTabIndex(
    List<OpenedTab> tabs,
    int currentTabIndex,
  ) async {}
}

void main() {
  late _MockTabsBloc tabsBloc;
  late _MockHistoryBloc historyBloc;
  late _MockNavigationBloc navigationBloc;
  late BookOpenCoordinator coordinator;
  late OpenedTab openTab;

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    registerFallbackValue(CloseAllTabs());
    registerFallbackValue(CaptureStateForHistory(openTabFallback()));
    registerFallbackValue(const NavigateToScreen(Screen.reading));
  });

  setUp(() {
    openTab = TextBookTab(book: TextBook(title: 'פתוח'), index: 0);
    tabsBloc = _MockTabsBloc();
    historyBloc = _MockHistoryBloc();
    navigationBloc = _MockNavigationBloc();
    whenListen(
      tabsBloc,
      const Stream<TabsState>.empty(),
      initialState: TabsState(tabs: [openTab], currentTabIndex: 0),
    );
    whenListen(
      historyBloc,
      const Stream<HistoryState>.empty(),
      initialState: HistoryInitial(),
    );
    whenListen(
      navigationBloc,
      const Stream<NavigationState>.empty(),
      initialState: const NavigationState(currentScreen: Screen.library),
    );
    coordinator = BookOpenCoordinator(
      tabsBloc: tabsBloc,
      historyBloc: historyBloc,
      navigationBloc: navigationBloc,
    );
  });

  test('פתיחה רגילה שומרת היסטוריה לטאב הנוכחי ועוברת למסך הקריאה', () {
    coordinator.openBook(TextBook(title: 'חדש'), 0, '');

    verify(
      () => historyBloc.add(any(that: isA<CaptureStateForHistory>())),
    ).called(1);
    verify(() => tabsBloc.add(any(that: isA<OpenOrFocusTab>()))).called(1);
    verify(
      () => navigationBloc.add(const NavigateToScreen(Screen.reading)),
    ).called(1);
  });

  test('פתיחה בתוך אצווה (navigate ו-captureHistory כבויים) רק פותחת טאב', () {
    coordinator.openBook(
      TextBook(title: 'חדש'),
      0,
      '',
      navigate: false,
      captureHistory: false,
    );

    verifyNever(() => historyBloc.add(any()));
    verifyNever(() => navigationBloc.add(any()));
    verify(() => tabsBloc.add(any(that: isA<OpenOrFocusTab>()))).called(1);
  });

  for (final initiallyOpen in [false, true]) {
    test(
      'פתיחה ברקע משמרת מיקוד ומיקום שמור, כרטיסייה קיימת=$initiallyOpen',
      () async {
        final realTabs = TabsBloc(
          repository: _MemoryTabsRepository(),
          disposeDelay: Duration.zero,
          withCompanion: (tab) async => tab,
        );
        addTearDown(realTabs.close);
        final text = (openTab as TextBookTab).book;
        final pdf = PdfBook(title: 'PDF', path: 'background.pdf');
        when(() => historyBloc.state).thenReturn(
          HistoryLoaded([
            Bookmark(book: text, index: 8, ref: 'פרק ב'),
            Bookmark(book: pdf, index: 9, ref: 'עמוד ט'),
          ]),
        );
        if (initiallyOpen) {
          realTabs.add(AddTab(openTab));
          await realTabs.stream.firstWhere((state) => state.tabs.length == 1);
        }
        final background = BookOpenCoordinator(
          tabsBloc: realTabs,
          historyBloc: historyBloc,
          navigationBloc: navigationBloc,
        );
        background.openBook(text, 0, '', inBackground: true, inSidePane: true);
        await realTabs.stream.firstWhere(
          (state) => state.tabs.length == (initiallyOpen ? 2 : 1),
        );
        final openedText = realTabs.state.tabs.last as TextBookTab;
        expect(openedText.index, 8);
        if (initiallyOpen) {
          expect(openedText, isNot(same(openTab)));
          expect(realTabs.state.currentTab, same(openTab));
          expect((openTab as TextBookTab).index, 0);
        }
        final current = realTabs.state.currentTab;
        background.openBook(pdf, 1, '', inBackground: true);
        await realTabs.stream.firstWhere(
          (state) => state.tabs.length == (initiallyOpen ? 3 : 2),
        );
        expect(realTabs.state.currentTab, same(current));
        expect((realTabs.state.tabs.last as PdfBookTab).pageNumber, 9);
        verifyNever(() => navigationBloc.add(any()));
        verifyNever(() => historyBloc.add(any()));
      },
    );
  }

  test('טאב מוכן ברקע אינו מפצל את הכרטיסייה הפעילה או עובר למסך הקריאה', () {
    coordinator.openBackgroundTab(openTabFallback(), insertAdjacent: true);
    final event =
        verify(
              () => tabsBloc.add(captureAny()),
            ).captured.single
            as OpenOrFocusTab;
    expect(event.inBackground, isTrue);
    expect(event.insertAdjacent, isTrue);
    event.tab.dispose();
    verifyNever(() => historyBloc.add(any()));
    verifyNever(() => navigationBloc.add(any()));
  });

  test('showReadingScreen מנווט פעם אחת', () {
    coordinator.showReadingScreen();

    verify(
      () => navigationBloc.add(const NavigateToScreen(Screen.reading)),
    ).called(1);
  });
}

OpenedTab openTabFallback() =>
    TextBookTab(book: TextBook(title: 'fallback'), index: 0);
