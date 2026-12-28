import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/empty_library/empty_library_screen.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/side_panels/side_panels_controller.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_controller.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/view/recent_books_empty_state.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_event.dart';
import 'package:otzaria/workspaces/bloc/workspace_state.dart';
import 'package:otzaria/workspaces/workspace.dart';

import '../helpers/memory_settings_cache.dart';
import '../support/side_panel_harness.dart';
import '../test_helpers/stub_navigation_bloc.dart';

class _HistoryBloc extends MockBloc<HistoryEvent, HistoryState>
    implements HistoryBloc {}

class _WorkspaceBloc extends MockBloc<WorkspaceEvent, WorkspaceState>
    implements WorkspaceBloc {}

class _RecordingTabsBloc extends MockBloc<TabsEvent, TabsState>
    implements TabsBloc {
  final sent = <TabsEvent>[];

  @override
  void add(TabsEvent event) => sent.add(event);
}

class _RecordingNavigationBloc
    extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {
  final sent = <NavigationEvent>[];

  @override
  void add(NavigationEvent event) => sent.add(event);
}

Bookmark _book(
  String title, {
  String? path,
  int index = 4,
  String? workspaceId,
}) => Bookmark(
  ref: '$title דף ב',
  book: PdfBook(title: title, path: path ?? '/tmp/$title.pdf'),
  index: index,
  workspaceId: workspaceId,
);

_HistoryBloc _historyOf(List<Bookmark> items) {
  final history = _HistoryBloc();
  addTearDown(history.close);
  whenListen(
    history,
    const Stream<HistoryState>.empty(),
    initialState: HistoryLoaded(items),
  );
  return history;
}

Future<void> _pumpEmptyState(
  WidgetTester tester,
  HistoryBloc history, {
  NavigationState? navigationState,
}) async {
  addTearDown(resetTestSidePanels);
  addTearDown(TitleBarFlyoutController.current.close);
  final navigation = StubNavigationBloc(navigationState);
  addTearDown(navigation.close);
  await tester.pumpWidget(
    MaterialApp(
      home: MultiBlocProvider(
        providers: [
          BlocProvider<HistoryBloc>.value(value: history),
          BlocProvider<NavigationBloc>.value(value: navigation),
        ],
        child: const Scaffold(body: RecentBooksEmptyState()),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => Settings.init(cacheProvider: MemorySettingsCache()));

  test('ללא חיפושים, ללא כפילויות, שומר על סדר ועל מהדורות שונות', () {
    final a = _book('שבת');
    final aSecondPlace = _book('שבת', index: 12);
    final b = _book('ברכות');
    final anotherEdition = _book('שבת', path: '/tmp/other.pdf');
    final search = Bookmark(
      ref: 'שבת',
      book: TextBook(title: 'שבת'),
      index: 0,
      isSearch: true,
    );
    final history = [search, a, aSecondPlace, b, anotherEdition];

    expect(recentReadingBooks(history, limit: 2), [a, b]);
    expect(recentReadingBooks(history), [a, b, anotherEdition]);
    expect(recentReadingBooks(history, limit: 0), isEmpty);
  });

  for (final (width, count) in [(360.0, 2), (800.0, 3), (1400.0, 4)]) {
    testWidgets('מסך ברוחב $width מציג רק $count ספרים אחרונים', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await _pumpEmptyState(
        tester,
        _historyOf([for (var i = 0; i < 5; i++) _book('ספר $i')]),
      );

      for (var i = 0; i < 5; i++) {
        expect(
          find.text('ספר $i דף ב'),
          i < count ? findsOneWidget : findsNothing,
        );
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('ספר מההיסטוריה פותח את המיקום השמור באמצעות המסלול הרגיל', (
    tester,
  ) async {
    final history = _HistoryBloc();
    final tabs = _RecordingTabsBloc();
    final navigation = _RecordingNavigationBloc();
    final workspaces = _WorkspaceBloc();
    addTearDown(history.close);
    addTearDown(tabs.close);
    addTearDown(navigation.close);
    addTearDown(workspaces.close);
    whenListen(
      navigation,
      const Stream<NavigationState>.empty(),
      initialState: const NavigationState(currentScreen: Screen.reading),
    );
    whenListen(
      workspaces,
      const Stream<WorkspaceState>.empty(),
      initialState: WorkspaceState(
        activeWorkspaceId: 'a',
        workspaces: [
          Workspace(id: 'a', name: 'פעיל', tabs: []),
          Workspace(id: 'b', name: 'אחר', tabs: []),
        ],
      ),
    );
    whenListen(
      history,
      const Stream<HistoryState>.empty(),
      initialState: HistoryLoaded([
        _book('ברכות', index: 41, workspaceId: 'b'),
        _book('תענית', workspaceId: 'b'),
        _book('ברכות', index: 23, workspaceId: 'a'),
      ]),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<HistoryBloc>.value(value: history),
            BlocProvider<TabsBloc>.value(value: tabs),
            BlocProvider<NavigationBloc>.value(value: navigation),
            BlocProvider<WorkspaceBloc>.value(value: workspaces),
          ],
          child: const RecentBooksEmptyState(),
        ),
      ),
    );
    expect(find.text('תענית דף ב'), findsNothing);
    await tester.tap(find.text('ברכות דף ב'));
    expect(tabs.sent, hasLength(1));
    final event = tabs.sent.single as OpenOrFocusTab;
    expect(event.matchHistorySlot, isTrue);
    expect((event.tab as PdfBookTab).pageNumber, 23);
    expect(navigation.sent.single, isA<NavigateToScreen>());
  });

  testWidgets('אין הצעות כאשר ההיסטוריה ריקה', (tester) async {
    await _pumpEmptyState(tester, _historyOf(const []));
    expect(find.text('נפתחו לאחרונה'), findsNothing);
    expect(find.text('דפדף בספרייה'), findsOneWidget);
  });

  testWidgets('הלוגו מוצג והכפתורים פותחים את חלוניות הצד', (tester) async {
    await _pumpEmptyState(tester, _historyOf(const []));

    final logo = tester.widget<Image>(find.byType(Image)).image;
    expect((logo as AssetImage).assetName, 'assets/icon/icon_256.png');
    expect(testSidePanels.isOpen, isFalse);

    await tester.tap(find.text('דפדף בספרייה'));
    expect(testSidePanels.panel, SidePanel.library);

    await tester.tap(find.text('איתור מקור'));
    expect(testSidePanels.panel, SidePanel.findRef);
  });

  testWidgets('"היסטוריה מלאה" פותחת את חלונית ההיסטוריה', (tester) async {
    await _pumpEmptyState(tester, _historyOf([_book('ברכות')]));

    await tester.tap(find.text('היסטוריה מלאה'));
    expect(TitleBarFlyoutController.current.flyout, TitleBarFlyout.history);
  });

  testWidgets('בלי ספרייה מוצגת הגדרת הספרייה במקום הלוגו והכפתורים', (
    tester,
  ) async {
    await _pumpEmptyState(
      tester,
      _historyOf([_book('ברכות')]),
      navigationState: const NavigationState(
        currentScreen: Screen.reading,
        isLibraryEmpty: true,
      ),
    );

    expect(find.byType(LibrarySetupView), findsOneWidget);
    expect(find.text('דפדף בספרייה'), findsNothing);
    expect(find.text('נפתחו לאחרונה'), findsNothing);
  });

  testWidgets('בחלון נמוך הכפתורים נגישים בגלילה, בלי גלישה', (tester) async {
    tester.view.physicalSize = const Size(640, 260);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pumpEmptyState(tester, _historyOf([_book('ברכות')]));

    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('היסטוריה מלאה'));
    await tester.pumpAndSettle();
    expect(find.text('היסטוריה מלאה').hitTestable(), findsOneWidget);
  });
}
