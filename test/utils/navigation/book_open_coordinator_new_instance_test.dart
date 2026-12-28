import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/library/view/book_versions_dialog.dart';
import 'package:otzaria/models/book_version.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/resolving_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/text_book/utils/reading_position.dart';
import 'package:otzaria/utils/navigation/book_open_coordinator.dart';

import '../../test_helpers/memory_cache_provider.dart';

class _History extends MockBloc<HistoryEvent, HistoryState>
    implements HistoryBloc {}

class _Navigation extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {}

class _TabsRepository extends TabsRepository {
  List<Map<String, dynamic>> saved = [];
  int selected = 0;

  @override
  List<OpenedTab> loadTabs({bool newRuntime = false}) =>
      saved.map(OpenedTab.fromJson).toList();

  @override
  int loadCurrentTabIndex() => selected;

  @override
  Future<void> saveTabs(List<OpenedTab> tabs, int currentTabIndex) async {
    saved = tabs.map((tab) => tab.toJson()).toList();
    selected = currentTabIndex;
  }

  @override
  Future<void> saveCurrentTabIndex(
    List<OpenedTab> tabs,
    int currentTabIndex,
  ) async => selected = currentTabIndex;

  @override
  Future<void> flushPendingWrites() async {}
}

class _Tabs extends TabsBloc {
  final List<TabsEvent> requests = [];

  _Tabs(_TabsRepository repository)
    : super(
        repository: repository,
        disposeDelay: Duration.zero,
        withCompanion: (tab) async => tab,
      );

  @override
  void add(TabsEvent event) {
    requests.add(event);
    super.add(event);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _TabsRepository repository;
  late _Tabs tabs;
  late _History history;
  late _Navigation navigation;
  late BookOpenCoordinator coordinator;

  setUpAll(() {
    registerFallbackValue(ClearHistory());
    registerFallbackValue(const NavigateToScreen(Screen.reading));
  });

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    repository = _TabsRepository();
    tabs = _Tabs(repository);
    history = _History();
    navigation = _Navigation();
    when(() => history.state).thenReturn(HistoryInitial());
    when(() => navigation.state).thenReturn(
      const NavigationState(currentScreen: Screen.settings),
    );
    coordinator = BookOpenCoordinator(
      tabsBloc: tabs,
      historyBloc: history,
      navigationBloc: navigation,
    );
  });

  tearDown(() async {
    await tabs.close();
    await history.close();
    await navigation.close();
    await Future<void>.delayed(Duration.zero);
  });

  Future<void> preferNew(bool enabled) =>
      Settings.setValue('key-open-books-in-new-tab', enabled);

  Future<void> waitFor(bool Function(TabsState) predicate) async {
    if (predicate(tabs.state)) return;
    await tabs.stream.firstWhere(predicate).timeout(const Duration(seconds: 3));
  }

  TextBook book() => TextBook(title: 'בראשית', categoryId: 1, fileType: 'txt');

  for (final savedIndex in [null, 0, 2450]) {
    testWidgets('מהדורה חלקית נפתחת במיקום הקריאה השמור ($savedIndex)', (
      tester,
    ) async {
      const version = BookVersionInfo(
        versionTitle: 'Amsterdam 1768',
        hasContent: true,
        startLine: 2432,
      );
      final base = book();
      final anchor = savedIndex == null
          ? null
          : ReadingAnchor(line: savedIndex, intraLineFraction: 0.4);
      if (savedIndex != null) {
        when(() => history.state).thenReturn(
          HistoryLoaded([
            Bookmark(
              ref: '',
              book: base.copyWith(versionTitle: version.versionTitle),
              index: savedIndex,
              readingAnchor: anchor,
            ),
          ]),
        );
      }
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<TabsBloc>.value(value: tabs),
            BlocProvider<HistoryBloc>.value(value: history),
            BlocProvider<NavigationBloc>.value(value: navigation),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => Dialog(
                      child: BookVersionTile(
                        book: base,
                        version: version,
                        isOnlyVersion: false,
                      ),
                    ),
                  ),
                  child: const Text('פתח'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('פתח'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(version.displayTitle));
      await tester.pumpAndSettle();

      final request = tabs.requests.last;
      final tab = switch (request) {
        OpenOrFocusTab(:final tab) => tab,
        AddTab(:final tab) => tab,
        _ => fail('Expected an open-book request, got ${request.runtimeType}'),
      } as TextBookTab;
      expect(tab.index, savedIndex ?? version.startLine);
      if (anchor != null) expect(tab.readingAnchor, anchor);
    });
  }

  test('שני מקומות בטקסט נשמרים ומשתחזרים כמופעים עצמאיים (#6182)', () async {
    await preferNew(true);
    coordinator.openBook(book(), 100, '', explicitIndex: true);
    await waitFor((state) => state.tabs.length == 1);
    final first = tabs.state.tabs.single as TextBookTab;
    coordinator.openBook(
      book(),
      200,
      '',
      explicitIndex: true,
      navigateToPositionIfReused: true,
    );
    expect(tabs.requests.last, isA<AddTab>());
    await waitFor((state) => state.tabs.length == 2);
    final second = tabs.state.tabs.last as TextBookTab;
    expect(first.index, 100);
    expect(second.index, 200);
    expect(second.lines, isNot(same(first.lines)));
    expect(second.historySlot, isNot(first.historySlot));
    expect(tabs.state.currentTab, same(second));
    final slots = [first.historySlot, second.historySlot];

    await tabs.close();
    tabs = _Tabs(repository);
    tabs.add(LoadTabs());
    await waitFor((state) => state.tabs.length == 2);
    final restored = tabs.state.tabs.cast<TextBookTab>();
    expect(restored.map((tab) => tab.index), [100, 200]);
    expect(restored.map((tab) => tab.historySlot), slots);
    expect(restored[0].lines, isNot(same(restored[1].lines)));
    expect(tabs.state.currentTabIndex, 1);

    tabs.add(RemoveTab(restored.first));
    await waitFor((state) => state.tabs.length == 1);
    await Future<void>.delayed(Duration.zero);
    expect(tabs.state.currentTab, same(restored[1]));
    expect(restored[1].index, 200);
    expect(restored[1].bloc.isClosed, isFalse);
  });

  test('אותו PDF נפתח בשני עמודים בלי לשנות את המופע הראשון (#6182)', () async {
    await preferNew(true);
    final book = PdfBook(title: 'ספר סרוק', path: '/books/sample.pdf');
    coordinator.openBook(book, 7, '', explicitIndex: true);
    await waitFor((state) => state.tabs.length == 1);
    final first = tabs.state.tabs.single as PdfBookTab;
    coordinator.openBook(
      book,
      19,
      '',
      explicitIndex: true,
      navigateToPositionIfReused: true,
    );
    expect(tabs.requests.last, isA<AddTab>());
    await waitFor((state) => state.tabs.length == 2);
    final second = tabs.state.tabs.last as PdfBookTab;
    expect(first.pageNumber, 7);
    expect(second.pageNumber, 19);
    expect(first.pdfViewerController, isNot(same(second.pdfViewerController)));
    expect(first.historySlot, isNot(second.historySlot));
  });

  test('העדפה כבויה או חסרה שומרת את מדיניות המחזור (#6182)', () async {
    coordinator.openBook(book(), 100, '', explicitIndex: true);
    expect(tabs.requests.last, isA<OpenOrFocusTab>());
    await waitFor((state) => state.tabs.length == 1);
    final first = tabs.state.tabs.single;
    coordinator.openBook(book(), null, '');
    expect(tabs.requests.last, isA<OpenOrFocusTab>());
    await tabs.close();
    expect(tabs.state.tabs, [same(first)]);
  });

  test('כיבוי ההעדפה משפיע על הפתיחה הבאה באותו מתאם (#6182)', () async {
    await preferNew(true);
    coordinator.openBook(book(), 100, '', explicitIndex: true);
    await waitFor((state) => state.tabs.length == 1);
    await preferNew(false);
    coordinator.openBook(book(), null, '');
    expect(tabs.requests.last, isA<OpenOrFocusTab>());
    await tabs.close();
    expect(tabs.state.tabs, hasLength(1));
  });

  test('טאב מיפוי יוצר מופע נפרד וההחלפה משמרת אותו (#6182)', () async {
    await preferNew(true);
    ResolvingTab pending() => ResolvingTab(
      fallbackTab: TextBookTab(book: book(), index: 100),
      resolve: () async => PdfBookTab(
        book: PdfBook(title: 'בראשית', path: '/books/genesis.pdf'),
        pageNumber: 20,
      ),
      dedupeKey: 'same-mapping',
    );
    final first = pending();
    coordinator.openTab(first);
    await waitFor((state) => state.tabs.length == 1);
    final second = pending();
    coordinator.openTab(second);
    expect(tabs.requests.last, isA<AddTab>());
    await waitFor((state) => state.tabs.length == 2);
    final resolved = await second.ensureResolved();
    tabs.add(ReplaceTab(oldTab: second, newTab: resolved));
    await waitFor((state) => identical(state.tabs.last, resolved));
    expect(tabs.state.tabs.first, same(first));
    expect(tabs.state.tabs, hasLength(2));
  });

  test('פתיחה מפורשת בצד נשארת פיצול גם כשההעדפה פעילה (#6182)', () async {
    await preferNew(true);
    coordinator.openBook(book(), 100, '', explicitIndex: true);
    await waitFor((state) => state.tabs.length == 1);
    coordinator.openBook(
      TextBook(title: 'שמות', categoryId: 2),
      200,
      '',
      explicitIndex: true,
      inSidePane: true,
    );
    expect(tabs.requests.last, isA<OpenTabInSidePane>());
    await waitFor((state) => state.currentTab is CombinedTab);
    expect(tabs.state.tabs, hasLength(1));
    final combined = tabs.state.currentTab as CombinedTab;
    expect(combined.panes.cast<TextBookTab>().map((tab) => tab.index), [
      100,
      200,
    ]);
    coordinator.openBook(book(), null, '', inSidePane: true);
    expect(tabs.requests.last, isA<OpenOrFocusTab>());
  });

  test('אצווה שומרת adjacent ואת הדגלים של מסך והיסטוריה (#6182)', () async {
    await preferNew(true);
    coordinator.openBook(book(), 100, '', explicitIndex: true);
    await waitFor((state) => state.tabs.length == 1);
    clearInteractions(history);
    clearInteractions(navigation);
    coordinator.openBook(
      book(),
      200,
      '',
      explicitIndex: true,
      insertAdjacent: true,
      captureHistory: false,
      navigate: false,
    );
    final request = tabs.requests.last;
    expect(request, isA<AddTab>());
    expect((request as AddTab).insertAdjacent, isTrue);
    await waitFor((state) => state.tabs.length == 2);
    verifyNever(() => history.add(any()));
    verifyNever(() => navigation.add(any()));
  });
}
