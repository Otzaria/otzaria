import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/pdf_headings.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_event.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_commentators_tab.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/reading_screen.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_event.dart';
import 'package:otzaria/workspaces/bloc/workspace_state.dart';
import 'package:otzaria/workspaces/workspace.dart';
import 'package:otzaria/workspaces/workspace_repository.dart';
import 'package:provider/provider.dart';

import '../helpers/memory_settings_cache.dart';
import '../test_helpers/stub_navigation_bloc.dart';
import '../test_helpers/stub_settings_bloc.dart';

/// מעבר שולחן מחליף את הטאבים לפני שהשולחן החדש נפלט. ה-`ReadingScreen`
/// האמיתי לוכד את הטאב הפעיל החדש, וההיסטוריה עוד מחזיקה את שם השולחן
/// הקודם — הרשומה נרשמה בשולחן שבו המקום הזה לא נקרא.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  late Workspace workspaceA;
  late Workspace workspaceB;
  late TabsBloc tabsBloc;
  late WorkspaceBloc workspaceBloc;
  late _RecordingHistoryBloc historyBloc;

  Future<void> pumpWindow(
    WidgetTester tester, {
    required List<OpenedTab> sourceTabs,
    int sourceActive = 0,
    required List<OpenedTab> targetTabs,
    int targetActive = 0,
  }) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    workspaceA = Workspace(name: 'שולחן א', tabs: const []);
    workspaceB = Workspace(
      name: 'שולחן ב',
      tabs: targetTabs,
      activeTabIndex: targetActive,
    );
    tabsBloc = TabsBloc(repository: _FakeTabsRepository());
    historyBloc = _RecordingHistoryBloc();
    workspaceBloc = WorkspaceBloc(
      repository: _FakeWorkspaceRepository(
        workspaces: [workspaceA, workspaceB],
        activeWorkspaceId: workspaceA.id,
      ),
      // כמו _replaceWindowTabs ב-window_scope_providers.dart.
      onWorkspaceTabsChanged: (tabs, activeIndex, activePane) async {
        final applied = tabsBloc.stream.firstWhere(
          (state) =>
              identical(state.tabs, tabs) &&
              state.currentTabIndex == activeIndex,
        );
        tabsBloc.add(ReplaceAllTabs(tabs, activeIndex, activePane: activePane));
        await applied;
      },
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await workspaceBloc.close();
      await tabsBloc.close();
      await historyBloc.close();
    });

    workspaceBloc.add(LoadWorkspaces());
    await tester.pump();
    tabsBloc.emit(TabsState(tabs: sourceTabs, currentTabIndex: sourceActive));

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<NavigationBloc>(create: (_) => StubNavigationBloc()),
            BlocProvider<SettingsBloc>.value(value: StubSettingsBloc()),
            BlocProvider<PersonalNotesBloc>.value(
              value: _FakePersonalNotesBloc(),
            ),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<HistoryBloc>.value(value: historyBloc),
            BlocProvider<WorkspaceBloc>.value(value: workspaceBloc),
            Provider<FocusRepository>.value(value: FocusRepository()),
          ],
          // כמו המאזין של main_window_screen.dart.
          child: BlocListener<WorkspaceBloc, WorkspaceState>(
            listenWhen: (previous, current) =>
                previous.activeWorkspaceId != current.activeWorkspaceId ||
                previous.activeWorkspace?.name !=
                    current.activeWorkspace?.name ||
                (previous.isLoading && !current.isLoading),
            listener: (context, state) {
              final workspace = state.activeWorkspace;
              historyBloc.add(
                SetCurrentWorkspaceName(
                  workspace?.name,
                  workspaceId: workspace?.id,
                ),
              );
            },
            child: const Directionality(
              textDirection: TextDirection.rtl,
              child: ReadingScreen(),
            ),
          ),
        ),
      ),
    );
    await _settle(tester);
    historyBloc.add(
      SetCurrentWorkspaceName(workspaceA.name, workspaceId: workspaceA.id),
    );
    await _settle(tester);
    historyBloc.captures.clear();
  }

  testWidgets('מעבר שולחן: הטאב הפעיל של היעד לא נרשם בשולחן הקודם', (
    tester,
  ) async {
    await pumpWindow(
      tester,
      sourceTabs: [_tab('ביצה')],
      targetTabs: [_tab('שבת'), _tab('עירובין')],
      targetActive: 1,
    );

    workspaceBloc.add(
      SwitchToWorkspace(
        sourceWorkspaceId: workspaceA.id,
        targetWorkspaceId: workspaceB.id,
        readCurrentTabs: () => (
          tabs: tabsBloc.state.tabs,
          activeTabIndex: tabsBloc.state.currentTabIndex,
          activePane: tabsBloc.state.activePaneSide,
        ),
      ),
    );
    await _settle(tester);

    expect(workspaceBloc.state.activeWorkspaceId, workspaceB.id);
    expect(tabsBloc.state.currentTab?.title, contains('עירובין'));
    final wrong = historyBloc.captures
        .where((c) => c.workspaceId == workspaceA.id)
        .map((c) => c.title)
        .toList();
    expect(
      wrong,
      isEmpty,
      reason: 'טאב של "שולחן ב" נלכד בשם "שולחן א"',
    );
  });

  testWidgets('העברת הטאב הפעיל לשולחן אחר: הטאב שנשאר עדיין נלכד', (
    tester,
  ) async {
    final stays = _tab('ביצה');
    final moves = _tab('סוכה');
    await pumpWindow(
      tester,
      sourceTabs: [stays, moves],
      sourceActive: 1,
      targetTabs: [_tab('שבת')],
    );

    workspaceBloc.add(
      MoveTabsToWorkspace(
        sourceWorkspaceId: workspaceA.id,
        tabs: [moves],
        targetWorkspaceId: workspaceB.id,
        readCurrentTabs: () => (
          tabs: tabsBloc.state.tabs,
          activeTabIndex: tabsBloc.state.currentTabIndex,
          activePane: tabsBloc.state.activePaneSide,
        ),
        activeIndexAfterRemoving: tabsBloc.activeIndexAfterRemoving,
        // כמו _moveTabsToWorkspace ב-tab_context_menu.dart.
        onTabsMoved: () async {
          final removed = tabsBloc.stream.firstWhere(
            (state) => !state.tabs.contains(moves),
          );
          tabsBloc.add(RemoveTab(moves));
          await removed;
        },
      ),
    );
    await _settle(tester);

    expect(workspaceBloc.state.activeWorkspaceId, workspaceA.id);
    expect(tabsBloc.state.tabs, [stays]);
    expect(
      historyBloc.captures.map((c) => (c.title, c.workspaceId)),
      [(stays.title, workspaceA.id)],
    );
  });

  testWidgets('טאב שנפתח בשולחן הנוכחי בזמן שהמעבר ממתין לכתיבה עדיין נלכד', (
    tester,
  ) async {
    await pumpWindow(
      tester,
      sourceTabs: [_tab('ביצה')],
      targetTabs: [_tab('שבת')],
    );
    final gate = _FakeWorkspaceRepository.ioGate = Completer<void>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
      _FakeWorkspaceRepository.ioGate = null;
    });

    workspaceBloc.add(
      SwitchToWorkspace(
        sourceWorkspaceId: workspaceA.id,
        targetWorkspaceId: workspaceB.id,
        readCurrentTabs: () => (
          tabs: tabsBloc.state.tabs,
          activeTabIndex: tabsBloc.state.currentTabIndex,
          activePane: tabsBloc.state.activePaneSide,
        ),
      ),
    );
    await tester.pump();
    expect(workspaceBloc.state.isChangingTabs, isTrue);
    final opened = _tab('ראש השנה');
    tabsBloc.add(AddTab(opened));
    await _settle(tester);

    expect(
      historyBloc.captures.map((c) => (c.title, c.workspaceId)),
      [(opened.title, workspaceA.id)],
      reason: 'טאב חדש בשולחן הנוכחי אינו טאב משוכפל של מעבר שולחן',
    );

    gate.complete();
    await _settle(tester);
    expect(workspaceBloc.state.activeWorkspaceId, workspaceB.id);
    expect(
      historyBloc.captures
          .where((c) => c.workspaceId == workspaceA.id)
          .map(
            (c) => c.title,
          ),
      [opened.title],
    );
  });
}

PdfCommentatorsTab _tab(String title) {
  final sourceTab = PdfBookTab(
    book: PdfBook(title: title, path: '/tmp/$title.pdf'),
    pageNumber: 1,
  );
  sourceTab.pdfHeadings = PdfHeadings(
    bookTitle: title,
    headingsMap: {'פרק א': 1},
  );
  sourceTab.currentTitle.value = 'פרק א';
  sourceTab.currentTextLineNumber = 1;
  sourceTab.currentTextLineNumberEnd = 9;
  return PdfCommentatorsTab(sourceTab: sourceTab);
}

/// רושם כל לכידה עם השולחן שההיסטוריה מחזיקה ברגע שהיא מטופלת — בדיוק
/// מה ש-HistoryBloc.\_capture מעביר ל-\_bookmarksFromTab.
class _RecordingHistoryBloc extends Bloc<HistoryEvent, HistoryState>
    implements HistoryBloc {
  _RecordingHistoryBloc() : super(HistoryInitial()) {
    on<HistoryEvent>((event, _) {
      if (event is SetCurrentWorkspaceName) {
        _workspaceId = event.workspaceId;
      } else if (event is CaptureStateForHistory) {
        captures.add((title: event.tab.title, workspaceId: _workspaceId));
      }
    });
  }

  String? _workspaceId;
  final captures = <({String title, String? workspaceId})>[];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeTabsRepository implements TabsRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isMethod) {
      final name = invocation.memberName.toString();
      if (name.contains('save') ||
          name.contains('remap') ||
          name.contains('flush')) {
        return Future<void>.value();
      }
      if (name.contains('loadTabs')) return <OpenedTab>[];
      if (name.contains('loadCurrentTabIndex')) return 0;
    }
    return null;
  }
}

class _FakeWorkspaceRepository extends WorkspaceRepository {
  _FakeWorkspaceRepository({
    required List<Workspace> workspaces,
    required String this._activeWorkspaceId,
  }) : _workspaces = List<Workspace>.from(workspaces);

  List<Workspace> _workspaces;

  /// כשהוא מוגדר, הכתיבה ממתינה לו — כמו קובץ איטי.
  static Completer<void>? ioGate;
  String? _activeWorkspaceId;

  @override
  Future<(List<Workspace>, String?)> loadWorkspaces() async =>
      (List<Workspace>.from(_workspaces), _activeWorkspaceId);

  @override
  Future<List<Workspace>> mutateWorkspaces(
    List<Workspace> Function(List<Workspace> current) apply,
  ) async {
    await ioGate?.future;
    _workspaces = List<Workspace>.from(
      apply(List<Workspace>.from(_workspaces)),
    );
    return List<Workspace>.from(_workspaces);
  }

  @override
  Future<void> saveActiveWorkspaceId(String? id) async {
    _activeWorkspaceId = id;
  }
}

class _FakePersonalNotesBloc
    extends Bloc<PersonalNotesEvent, PersonalNotesState>
    implements PersonalNotesBloc {
  _FakePersonalNotesBloc()
    : super(
        const PersonalNotesState(
          isLoading: false,
          bookId: '',
          locatedNotes: [],
          missingNotes: [],
          errorMessage: null,
          filteredLocatedNotes: [],
          filteredMissingNotes: [],
        ),
      ) {
    on<PersonalNotesEvent>((_, _) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
