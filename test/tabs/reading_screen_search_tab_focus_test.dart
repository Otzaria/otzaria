import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_event.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/side_panels/side_panels_controller.dart';
import 'package:otzaria/semantic_search/bloc/semantic_results_bloc.dart';
import 'package:otzaria/semantic_search/models/semantic_result_item.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/shortcuts/keyboard_shortcuts.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/tabs/models/semantic_search_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/reading_screen.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/tabs/view/active_pane_marker.dart';

import '../semantic_search/semantic_ui_test_support.dart';
import '../support/side_panel_harness.dart';
import '../test_helpers/memory_cache_provider.dart';
import '../test_helpers/stub_navigation_bloc.dart';
import '../test_helpers/stub_settings_bloc.dart';

/// issue #8257, #8442: בכרטיסיית תוצאות שהוצגה בלי לחיצה לא היה יעד פוקוס,
/// והמקלדת נשארה אצל מי שהחזיק אותה קודם.
void main() {
  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    FocusRepository().resetForTesting();
    resetTestSidePanels();
    ShortcutHelper.isMacForTesting = false;
  });
  tearDown(() {
    ShortcutHelper.isMacForTesting = null;
    FocusRepository().resetForTesting();
    resetTestSidePanels();
  });

  late TabsBloc tabsBloc;

  SemanticSearchTab semanticTab(
    String query, {
    FakeResultsSource? source,
    bool runOnFirstShow = true,
  }) => SemanticSearchTab(
    runOnFirstShow: runOnFirstShow,
    options: SemanticQueryOptions(query: query),
    createResultsBloc: (_) => buildResultsBloc(
      source: source ?? FakeResultsSource(total: 3),
      recorder: RecordingRecorder(),
    ),
  );

  Future<void> pumpTabs(
    WidgetTester tester,
    List<OpenedTab> tabs, {
    int current = 0,
    Widget? sibling,
  }) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tabsBloc = TabsBloc(repository: _FakeTabsRepository())
      ..emit(TabsState(tabs: tabs, currentTabIndex: current));
    final libraryBloc = _MockLibraryBloc();
    whenListen(
      libraryBloc,
      const Stream<LibraryState>.empty(),
      initialState: const LibraryState(),
    );
    final indexingBloc = _MockIndexingBloc();
    whenListen(
      indexingBloc,
      const Stream<IndexingState>.empty(),
      initialState: IndexingInitial(),
    );
    final settingsBloc = StubSettingsBloc();
    final navigationBloc = StubNavigationBloc();
    final historyBloc = _FakeHistoryBloc();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tabsBloc.close();
      await settingsBloc.close();
      await navigationBloc.close();
      await historyBloc.close();
      await libraryBloc.close();
      await indexingBloc.close();
    });

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TabsBloc>.value(value: tabsBloc),
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          BlocProvider<NavigationBloc>.value(value: navigationBloc),
          BlocProvider<HistoryBloc>.value(value: historyBloc),
          BlocProvider<LibraryBloc>.value(value: libraryBloc),
          BlocProvider<IndexingBloc>.value(value: indexingBloc),
          RepositoryProvider<FocusRepository>.value(value: FocusRepository()),
        ],
        child: MaterialApp(
          home: KeyboardShortcuts(
            onFindRefRequested: () {},
            child: _ReaderWithPanel(
              panel: sibling,
              child: const ReadingScreen(),
            ),
          ),
        ),
      ),
    );
    await _settle(tester);
  }

  OpenedTab? focusedPane() => FocusManager.instance.primaryFocus?.context
      ?.findAncestorWidgetOfExactType<ActivePaneMarker>()
      ?.pane;

  Future<void> ctrl(
    WidgetTester tester,
    LogicalKeyboardKey key, {
    bool shift = false,
  }) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(key);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await _settle(tester);
  }

  final desktop = TargetPlatformVariant.only(TargetPlatform.windows);

  group('חיפוש חכם ממוקד בלי לחיצה (issue #8257)', () {
    final states =
        <String, (SemanticSearchTab Function(), SemanticResultsStatus)>{
          'משוחזר שלא הורץ': (
            () => semanticTab('כבוד אב', runOnFirstShow: false),
            SemanticResultsStatus.initial,
          ),
          'בלי שאילתה': (() => semanticTab(''), SemanticResultsStatus.initial),
          'טעינה': (
            () => semanticTab(
              'כבוד אב',
              source: FakeResultsSource()..gate = Completer<void>(),
            ),
            SemanticResultsStatus.loading,
          ),
          'שגיאה': (
            () => semanticTab(
              'כבוד אב',
              source: FakeResultsSource(error: StateError('תקלה')),
            ),
            SemanticResultsStatus.failed,
          ),
          'בלי תוצאות': (
            () => semanticTab('כבוד אב', source: FakeResultsSource(total: 0)),
            SemanticResultsStatus.loaded,
          ),
          'תוצאות': (
            () => semanticTab('כבוד אב'),
            SemanticResultsStatus.loaded,
          ),
        };
    for (final MapEntry(key: name, value: (create, status)) in states.entries) {
      testWidgets('$name: הפעלה קרה, ואז קיצורי הכרטיסיות', (tester) async {
        final tab = create();
        final other = _StubTab('אחר');
        await pumpTabs(tester, [tab, other]);

        expect(tab.resultsBloc.state.status, status);
        expect(focusedPane(), same(tab));

        await ctrl(tester, LogicalKeyboardKey.tab);
        expect(tabsBloc.state.currentTab, same(other));
        await ctrl(tester, LogicalKeyboardKey.tab, shift: true);
        expect(tabsBloc.state.currentTab, same(tab));
        expect(focusedPane(), same(tab), reason: 'חזרה לכרטיסייה');
        await ctrl(tester, LogicalKeyboardKey.keyW);
        expect(tabsBloc.state.tabs, [other]);
        await ctrl(tester, LogicalKeyboardKey.keyT, shift: true);
        expect(tabsBloc.state.tabs, hasLength(2));
      }, variant: desktop);
    }

    testWidgets('מעבר ראשון לכרטיסייה שנבנתה ברקע ממקד אותה', (tester) async {
      final tab = semanticTab('כבוד אב', runOnFirstShow: false);
      await pumpTabs(tester, [_StubTab('תוסף'), tab]);
      expect(focusedPane(), isNot(same(tab)));

      await ctrl(tester, LogicalKeyboardKey.tab);

      expect(tabsBloc.state.currentTab, same(tab));
      expect(focusedPane(), same(tab));
    }, variant: desktop);

    testWidgets('סגירת דיאלוג מחזירה את הפוקוס לתוצאות', (tester) async {
      final tab = semanticTab('כבוד אב');
      await pumpTabs(tester, [tab]);
      final context = tester.element(find.byType(ReadingScreen));
      unawaited(
        showDialog<void>(
          context: context,
          builder: (_) => const Material(child: TextField(autofocus: true)),
        ),
      );
      await _settle(tester);
      expect(focusedPane(), isNull);

      Navigator.of(context, rootNavigator: true).pop();
      await _settle(tester);

      expect(focusedPane(), same(tab));
    }, variant: desktop);

    testWidgets('אינו חוטף פוקוס מחלונית פתוחה ומחלונית שאינה פעילה', (
      tester,
    ) async {
      final node = FocusNode();
      addTearDown(node.dispose);
      testSidePanels.openSearch(const SearchPanelRequest());
      final tab = semanticTab('כבוד אב', runOnFirstShow: false);
      final active = _StubTab('פעיל');
      await pumpTabs(tester, [
        CombinedTab(rightTab: active, leftTab: tab),
        tab.clone(),
      ], sibling: TextField(focusNode: node, autofocus: true));
      expect(node.hasPrimaryFocus, isTrue);

      testSidePanels.close();
      await _settle(tester);
      FocusRepository().requestTabContentFocus(active);
      await _settle(tester);
      expect(focusedPane(), isNot(same(tab)));
    }, variant: desktop);

    testWidgets('הרצה מחדש מהמקלדת משאירה את הפוקוס בתוצאות', (tester) async {
      final tab = semanticTab('כבוד אב', runOnFirstShow: false);
      await pumpTabs(tester, [tab]);
      Focus.of(tester.element(find.text('לחץ לחיפוש מחדש'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _settle(tester);

      expect(tab.resultsBloc.state.status, SemanticResultsStatus.loaded);
      expect(focusedPane(), same(tab));
    }, variant: desktop);
  });

  testWidgets('חזרה לחיפוש רגיל ממקדת את תוכנו', (tester) async {
    final tab = SearchingTab('חיפוש', null);
    await pumpTabs(tester, [tab, _StubTab('תוסף')]);
    expect(focusedPane(), same(tab));

    await ctrl(tester, LogicalKeyboardKey.tab);
    await ctrl(tester, LogicalKeyboardKey.tab);

    expect(tabsBloc.state.currentTab, same(tab));
    expect(focusedPane(), same(tab));
  }, variant: desktop);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// מסך הקריאה ולצידו חלונית שמוצגת כל עוד הבקר פתוח.
class _ReaderWithPanel extends StatelessWidget {
  const _ReaderWithPanel({required this.child, this.panel});

  final Widget child;
  final Widget? panel;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: child),
      if (panel case final panel?)
        SizedBox(width: 300, child: SidePanelTestSurface(child: panel)),
    ],
  );
}

class _StubTab extends OpenedTab {
  _StubTab(super.title);

  @override
  OpenedTab clone() => this;

  @override
  Map<String, dynamic> toJson() => {'type': '_StubTab', 'title': title};
}

class _MockLibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

class _MockIndexingBloc extends MockBloc<IndexingEvent, IndexingState>
    implements IndexingBloc {}

class _FakeHistoryBloc extends Bloc<HistoryEvent, HistoryState>
    implements HistoryBloc {
  _FakeHistoryBloc() : super(HistoryInitial()) {
    on<HistoryEvent>((_, _) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeTabsRepository extends TabsRepository {
  @override
  List<OpenedTab> loadTabs({bool newRuntime = false}) => const [];

  @override
  int loadCurrentTabIndex() => 0;

  @override
  Future<void> saveCurrentTabIndex(
    List<OpenedTab> tabs,
    int currentTabIndex,
  ) async {}

  @override
  Future<void> saveTabs(List<OpenedTab> tabs, int currentTabIndex) async {}
}
