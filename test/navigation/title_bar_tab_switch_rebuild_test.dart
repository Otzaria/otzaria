// החלפת כרטיסיה בונה מחדש רק את הכרטיסיות שהשתנו בה ברצועה (הישנה, החדשה
// והשכנה שהמפריד שלה תלוי בהן), וכל קלט של כרטיסיה עדיין מגיע אליה.
import 'package:bloc_test/bloc_test.dart';
import 'package:otzaria/work_status/work_status_cubit.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/navigation/view/tab_background_painter.dart';
import 'package:otzaria/navigation/view/tab_visuals.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';
import 'package:otzaria/core/windowing/window_manager_app_window_controller.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/view/custom_title_bar.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/l10n/settings_language.dart';
import 'package:otzaria/settings/l10n/settings_text_scope.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_event.dart';
import 'package:otzaria/workspaces/bloc/workspace_state.dart';

import '../helpers/memory_settings_cache.dart';
import '../test_helpers/stub_settings_bloc.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  Future<_TestTabsBloc> pumpBar(
    WidgetTester tester,
    List<OpenedTab> tabs, {
    int current = 0,
    double width = 1400,
    ValueNotifier<ThemeData>? theme,
    ValueNotifier<SettingsLanguage>? language,
    ValueNotifier<double>? textScale,
    TabsState? initialState,
  }) async {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final tabsBloc = _TestTabsBloc(
      initialState ?? TabsState(tabs: tabs, currentTabIndex: current),
    );
    final navigationBloc = _TestNavigationBloc(
      const NavigationState(currentScreen: Screen.reading),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final workspaceBloc = _MockWorkspaceBloc();
    whenListen(
      workspaceBloc,
      const Stream<WorkspaceState>.empty(),
      initialState: const WorkspaceState(workspaces: []),
    );
    final pluginBloc = _MockPluginSystemBloc();
    whenListen(
      pluginBloc,
      const Stream<PluginSystemState>.empty(),
      initialState: PluginSystemInitial(),
    );
    addTearDown(() async {
      debugOnRebuildDirtyWidget = null;
      for (final tab in tabs) {
        tab.dispose();
      }
      await tabsBloc.close();
      await navigationBloc.close();
      await settingsBloc.close();
    });
    final themes = theme ?? ValueNotifier(ThemeData());
    final languages = language ?? ValueNotifier(SettingsLanguage.hebrew);
    final scales = textScale ?? ValueNotifier(1.0);
    Widget app() => AppWindowScope(
      controller: const WindowManagerAppWindowController(),
      geometry: const WindowManagerAppWindowController(),
      child: MultiBlocProvider(
        providers: [
          BlocProvider<WorkStatusCubit>(create: (_) => WorkStatusCubit()),
          BlocProvider<TabsBloc>.value(value: tabsBloc),
          BlocProvider<HistoryBloc>.value(value: _TestHistoryBloc()),
          BlocProvider<WorkspaceBloc>.value(value: workspaceBloc),
          BlocProvider<NavigationBloc>.value(value: navigationBloc),
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          BlocProvider<PluginSystemBloc>.value(value: pluginBloc),
          BlocProvider<WindowFullscreenCubit>(
            create: (_) =>
                WindowFullscreenCubit(initial: false, persist: (_) async {}),
          ),
        ],
        child: ListenableBuilder(
          listenable: Listenable.merge([themes, languages, scales]),
          builder: (_, _) => MaterialApp(
            theme: themes.value,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scales.value)),
              child: SettingsTextScope(
                language: languages.value,
                child: child!,
              ),
            ),
            home: Scaffold(
              body: CustomTitleBar(onReadingSettingsPressed: () {}),
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    return tabsBloc;
  }

  /// מספר הכרטיסיות שתוכנן נבנה מחדש עד שהשורה נרגעת.
  Future<int> rebuiltItems(
    WidgetTester tester,
    void Function() change,
  ) async {
    var count = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is TabTitleTooltip) count++;
    };
    change();
    await tester.pumpAndSettle();
    debugOnRebuildDirtyWidget = null;
    return count;
  }

  Finder itemOf(String title) => find.ancestor(
    of: find.text(title),
    matching: find.byType(TabActivationRegion),
  );

  testWidgets('החלפת כרטיסיה בונה מחדש 3 כרטיסיות ולא את כל ה-15', (
    tester,
  ) async {
    final tabs = <OpenedTab>[
      for (var i = 0; i < 15; i++) _makeTextTab('ספר $i'),
    ];
    final bloc = await pumpBar(tester, tabs, current: 5);
    final rebuilt = await rebuiltItems(
      tester,
      () => bloc.emit(bloc.state.copyWith(currentTabIndex: 6)),
    );
    // 5 (יצאה), 6 (נבחרה), 7 (המפריד שלפניה תלוי בבחירה של 6).
    expect(rebuilt, 3);
    final selected = tester
        .widgetList<TabActivationRegion>(find.byType(TabActivationRegion))
        .where((r) => r.selected);
    expect(selected, hasLength(1));
    expect(
      tester.widget<TabActivationRegion>(itemOf('ספר 6')).selected,
      isTrue,
    );
  });

  testWidgets('עדכון כותרת חיה אינו קורא מצב כרטיסיות שנשמר קודם', (
    tester,
  ) async {
    final tabs = <OpenedTab>[
      for (var i = 0; i < 5; i++) _makeTextTab('ספר $i'),
    ];
    var oldReads = 0;
    final old = _TrackedTabsState(tabs, () => oldReads++);
    final bloc = await pumpBar(tester, tabs, initialState: old);
    bloc.emit(bloc.state.copyWith(currentTabIndex: 1));
    await tester.pumpAndSettle();
    oldReads = 0;

    (tabs[4] as TextBookTab).currentTitle.value = 'ספר 4, פרק ב';
    await tester.pumpAndSettle();

    expect(oldReads, 0);
    expect(
      tester
          .widgetList<TabTitleTooltip>(find.byType(TabTitleTooltip))
          .last
          .message,
      'ספר 4, פרק ב',
    );
  });

  testWidgets('שינוי כותרת, הצמדה, בחירה מרובה וקיצור מגיעים לכרטיסיה', (
    tester,
  ) async {
    final tabs = <OpenedTab>[
      for (var i = 0; i < 5; i++) _makeTextTab('ספר $i'),
    ];
    final bloc = await pumpBar(tester, tabs);

    // כותרת שהשתנתה במקום (כמו בשינוי שם), עם forceUpdate.
    tabs[3].title = 'שם חדש';
    bloc.emit(bloc.state.copyWith(forceUpdate: true));
    await tester.pumpAndSettle();
    expect(find.text('שם חדש'), findsOneWidget);
    expect(find.text('ספר 3'), findsNothing);

    // הצמדה במקום.
    expect(find.byType(TabPinButton), findsNothing);
    tabs[2].isPinned = true;
    bloc.emit(bloc.state.copyWith(forceUpdate: true));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: itemOf('ספר 2'), matching: find.byType(TabPinButton)),
      findsOneWidget,
    );

    // בחירה מרובה צובעת את הכרטיסיה.
    TabBackgroundPainter? painterOf(String title) => tester
        .widgetList<CustomPaint>(
          find.descendant(
            of: itemOf(title),
            matching: find.byType(CustomPaint),
          ),
        )
        .map((p) => p.painter)
        .whereType<TabBackgroundPainter>()
        .firstOrNull;
    expect(painterOf('ספר 4'), isNull);
    bloc.emit(bloc.state.copyWith(selectedTabs: [tabs[4]]));
    await tester.pumpAndSettle();
    expect(painterOf('ספר 4'), isNotNull);

    // קיצור הסגירה (הגדרה) בטקסט הריחוף של הכרטיסיה הפעילה.
    await Settings.setValue<String>('key-shortcut-close-tab', 'ctrl+q');
    bloc.emit(bloc.state.copyWith(forceUpdate: true));
    await tester.pumpAndSettle();
    expect(find.byTooltip(RegExp(r'^סגור כרטיסייה \(.*Q')), findsOneWidget);
  });

  testWidgets('סידור מחדש, סגירה ורוחב החלון מגיעים לכרטיסיות', (
    tester,
  ) async {
    final tabs = <OpenedTab>[
      for (var i = 0; i < 5; i++) _makeTextTab('ספר $i'),
    ];
    final bloc = await pumpBar(tester, tabs);
    double widthOf(String title) => tester.getSize(itemOf(title)).width;
    double xOf(String title) => tester.getCenter(itemOf(title)).dx;

    final before = widthOf('ספר 4');
    bloc.emit(
      bloc.state.copyWith(tabs: [tabs[0], tabs[4], tabs[1], tabs[2], tabs[3]]),
    );
    await tester.pumpAndSettle();
    // הכרטיסיה שהועברה לאינדקס 1 נמצאת בין ספר 0 לספר 1.
    expect(
      (xOf('ספר 4') - xOf('ספר 0')) * (xOf('ספר 1') - xOf('ספר 4')),
      greaterThan(0),
    );

    bloc.emit(
      bloc.state.copyWith(tabs: [tabs[0], tabs[4], tabs[1], tabs[3]]),
    );
    await tester.pumpAndSettle();
    expect(find.text('ספר 2'), findsNothing);

    tester.view.physicalSize = const Size(700, 800);
    await tester.pumpAndSettle();
    expect(widthOf('ספר 4'), lessThan(before));
  });

  testWidgets('ערכת נושא חדשה מגיעה לכרטיסיות שלא השתנו', (tester) async {
    final tabs = <OpenedTab>[
      for (var i = 0; i < 4; i++) _makeTextTab('ספר $i'),
    ];
    final theme = ValueNotifier(ThemeData(brightness: Brightness.light));
    addTearDown(theme.dispose);
    await pumpBar(tester, tabs, theme: theme);
    Color? colorOf(String title) =>
        DefaultTextStyle.of(tester.element(find.text(title))).style.color;
    final light = colorOf('ספר 3');
    theme.value = ThemeData(brightness: Brightness.dark);
    await tester.pumpAndSettle();
    expect(colorOf('ספר 3'), isNot(light));
  });

  testWidgets(
    'לחיצה על כרטיסיה שלא נבנתה מחדש קוראת את הבחירה המרובה הנוכחית',
    (
      tester,
    ) async {
      final tabs = <OpenedTab>[
        for (var i = 0; i < 5; i++) _makeTextTab('ספר $i'),
      ];
      final bloc = await pumpBar(tester, tabs);
      bloc.emit(bloc.state.copyWith(selectedTabs: [tabs[1], tabs[2]]));
      await tester.pumpAndSettle();
      bloc.events.clear();
      // ספר 4 אינו בבחירה ולא השתנה: התוכן שלו לא נבנה מחדש, אבל הלחיצה עליו
      // מנקה את הבחירה שנוצרה אחרי שנבנה.
      await tester.tap(find.text('ספר 4'));
      await tester.pumpAndSettle();
      expect(bloc.events.whereType<ClearTabSelection>(), hasLength(1));
    },
  );

  testWidgets('שפת הממשק מגיעה לכרטיסיות שלא השתנו', (tester) async {
    final tabs = <OpenedTab>[
      for (var i = 0; i < 4; i++) _makeTextTab('ספר $i'),
    ];
    final language = ValueNotifier(SettingsLanguage.hebrew);
    addTearDown(language.dispose);
    await pumpBar(tester, tabs, language: language);
    expect(find.byTooltip(RegExp('^Close tab')), findsNothing);
    language.value = SettingsLanguage.english;
    await tester.pumpAndSettle();
    expect(find.byTooltip(RegExp('^Close tab')), findsWidgets);
  });

  testWidgets('צפיפות וגודל הטקסט מגיעים לכרטיסיות שלא השתנו', (
    tester,
  ) async {
    final tabs = <OpenedTab>[
      for (var i = 0; i < 4; i++) _makeTextTab('ספר $i'),
    ];
    final theme = ValueNotifier(
      ThemeData(extensions: const [AppDensity.regular]),
    );
    final scale = ValueNotifier(1.0);
    addTearDown(theme.dispose);
    addTearDown(scale.dispose);
    await pumpBar(tester, tabs, theme: theme, textScale: scale);
    double heightOf(String title) => tester
        .getSize(
          find
              .ancestor(of: find.text(title), matching: find.byType(SizedBox))
              .first,
        )
        .height;
    final regular = heightOf('ספר 3');
    theme.value = ThemeData(extensions: const [AppDensity.compact]);
    await tester.pumpAndSettle();
    expect(heightOf('ספר 3'), isNot(regular));

    TextScaler scalerOf(String title) =>
        tester.renderObject<RenderParagraph>(find.text(title)).textScaler;
    expect(scalerOf('ספר 3'), TextScaler.noScaling);
    scale.value = 1.5;
    await tester.pumpAndSettle();
    expect(scalerOf('ספר 3'), const TextScaler.linear(1.5));
  });

  testWidgets('מיקום חי ותאום חדש מגיעים לכרטיסיה שאינה פעילה', (
    tester,
  ) async {
    final tabs = <OpenedTab>[
      for (var i = 0; i < 4; i++) _makeTextTab('ספר $i'),
    ];
    final bloc = await pumpBar(tester, tabs);
    String messageOf(int index) => tester
        .widgetList<TabTitleTooltip>(find.byType(TabTitleTooltip))
        .elementAt(index)
        .message;

    // המיקום מתעדכן במקום (ValueNotifier) בלי שה-bloc של הכרטיסיות פולט.
    (tabs[2] as TextBookTab).currentTitle.value = 'ספר 2, פרק ב';
    await tester.pumpAndSettle();
    expect(messageOf(2), 'ספר 2, פרק ב');

    // כרטיסיה חדשה באותו שם הופכת את ספר 1 לתאום: הכרטיסיה שלו נבנית מחדש.
    var rebuiltTwin = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      final widget = element.widget;
      if (widget is TabTitleTooltip &&
          identical(widget.message, tabs[1].title)) {
        rebuiltTwin++;
      }
    };
    final twin = _makeTextTab('ספר 1');
    addTearDown(twin.dispose);
    bloc.emit(bloc.state.copyWith(tabs: [...tabs, twin]));
    await tester.pumpAndSettle();
    debugOnRebuildDirtyWidget = null;
    expect(rebuiltTwin, greaterThan(0));
  });

  testWidgets('כותרת חלונית וטולטיפ של תוסף שהשתנו במקום מגיעים לכרטיסיה', (
    tester,
  ) async {
    final right = _makeTextTab('ימין');
    final left = _makeTextTab('שמאל');
    final combined = CombinedTab(rightTab: right, leftTab: left);
    final tool = ToolTab(toolId: 'builtin.calendar', title: 'לוח שנה');
    final tabs = <OpenedTab>[_makeTextTab('ספר 0'), combined, tool];
    final bloc = await pumpBar(tester, tabs);

    right.title = 'ימין חדש';
    bloc.emit(bloc.state.copyWith(forceUpdate: true));
    await tester.pumpAndSettle();
    expect(find.text('ימין חדש'), findsOneWidget);

    tool.tooltipOverride = 'טולטיפ של תוסף';
    bloc.emit(bloc.state.copyWith(forceUpdate: true));
    await tester.pumpAndSettle();
    expect(
      tester
          .widgetList<TabTitleTooltip>(find.byType(TabTitleTooltip))
          .map((t) => t.message),
      contains('טולטיפ של תוסף'),
    );
  });

  testWidgets(
    'תפריט ההקשר, לחיצת גלגלת ולחיצה על כרטיסיה שלא נבנתה מחדש פועלים על הרצועה הנוכחית',
    (tester) async {
      final tabs = <OpenedTab>[
        for (var i = 0; i < 6; i++) _makeTextTab('ספר $i'),
      ];
      final bloc = await pumpBar(tester, tabs);
      // סגירה באמצע ואז מעבר: 'ספר 5' (עכשיו באינדקס 4) אינו נבנה מחדש.
      bloc.emit(
        bloc.state.copyWith(
          tabs: [tabs[0], tabs[1], tabs[3], tabs[4], tabs[5]],
        ),
      );
      await tester.pumpAndSettle();
      var rebuilt = 0;
      debugOnRebuildDirtyWidget = (element, _) {
        final widget = element.widget;
        if (widget is TabTitleTooltip && widget.title == 'ספר 5') rebuilt++;
      };
      bloc.emit(bloc.state.copyWith(currentTabIndex: 1));
      await tester.pumpAndSettle();
      debugOnRebuildDirtyWidget = null;
      expect(rebuilt, 0);
      bloc.events.clear();

      // "סגור כרטיסיות מימין/משמאל" של 'ספר 3' סוגר את 4 ו-5.
      await tester.tap(find.text('ספר 3'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('סגור כרטיסיות מ'));
      await tester.pumpAndSettle();
      expect(bloc.events.whereType<RemoveTabs>().single.tabs, [
        tabs[4],
        tabs[5],
      ]);
      bloc.events.clear();

      await tester.tap(find.text('ספר 5'), buttons: kMiddleMouseButton);
      await tester.pumpAndSettle();
      expect(bloc.events.whereType<RemoveTab>().single.tab, same(tabs[5]));
      bloc.events.clear();

      await tester.tap(find.text('ספר 5'));
      await tester.pumpAndSettle();
      expect(bloc.events.whereType<SetCurrentTab>().single.index, 4);
    },
  );

  testWidgets('Ctrl+לחיצה על כרטיסיה שלא נבנתה מחדש מוסיפה אותה לבחירה', (
    tester,
  ) async {
    final tabs = <OpenedTab>[
      for (var i = 0; i < 5; i++) _makeTextTab('ספר $i'),
    ];
    final bloc = await pumpBar(tester, tabs);
    bloc.emit(bloc.state.copyWith(selectedTabs: [tabs[1]]));
    await tester.pumpAndSettle();
    bloc.events.clear();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.tap(find.text('ספר 4'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(
      bloc.events.whereType<ToggleTabSelection>().single.tab,
      same(tabs[4]),
    );
    expect(bloc.events.whereType<SetCurrentTab>(), isEmpty);
  });
}

TextBookTab _makeTextTab(String title, {String currentTitle = ''}) {
  final book = TextBook(title: title);
  final bloc = _TestTextBookBloc(
    TextBookLoaded(
      book: book,
      showLeftPane: false,
      content: const ['שורה א'],
      fontSize: 18,
      showSplitView: false,
      activeCommentators: const [],
      commentatorGroups: const [],
      availableCommentators: const [],
      links: const [],
      visibleLinks: const [],
      linksByLine: const {},
      tableOfContents: const [],
      removeNikud: false,
      removePunctuation: false,
      visibleIndices: const [0],
      selectedIndex: 0,
      searchText: '',
      currentTitle: currentTitle,
    ),
  );
  final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
  tab.currentTitle.value = currentTitle;
  return tab;
}

class _TrackedTabsState extends TabsState {
  const _TrackedTabsState(List<OpenedTab> tabs, this.onRead)
    : super(tabs: tabs, currentTabIndex: 0);

  final VoidCallback onRead;

  @override
  List<OpenedTab> get tabs {
    onRead();
    return super.tabs;
  }
}

class _TestTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _TestTextBookBloc(super.initialState) {
    on<TextBookEvent>((event, emit) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestTabsBloc extends Cubit<TabsState> implements TabsBloc {
  _TestTabsBloc(super.initialState);

  final events = <TabsEvent>[];

  @override
  void add(TabsEvent event) => events.add(event);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestNavigationBloc extends Cubit<NavigationState>
    implements NavigationBloc {
  _TestNavigationBloc(super.initialState);

  @override
  void add(NavigationEvent event) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockPluginSystemBloc
    extends MockBloc<PluginSystemEvent, PluginSystemState>
    implements PluginSystemBloc {}

class _TestHistoryBloc extends Cubit<HistoryState> implements HistoryBloc {
  _TestHistoryBloc() : super(HistoryInitial());

  @override
  void add(Object? event) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockWorkspaceBloc extends MockBloc<WorkspaceEvent, WorkspaceState>
    implements WorkspaceBloc {}
