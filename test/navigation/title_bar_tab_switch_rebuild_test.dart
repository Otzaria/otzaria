// החלפת כרטיסיה בונה מחדש רק את הכרטיסיות שהשתנו בה ברצועה (הישנה, החדשה
// והשכנה שהמפריד שלה תלוי בהן), וכל קלט של כרטיסיה עדיין מגיע אליה.
import 'package:otzaria/work_status/work_status_cubit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/navigation/view/tab_background_painter.dart';
import 'package:otzaria/navigation/view/tab_visuals.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';
import 'package:otzaria/core/windowing/window_manager_app_window_controller.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/view/custom_title_bar.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';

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
  }) async {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final tabsBloc = _TestTabsBloc(
      TabsState(tabs: tabs, currentTabIndex: current),
    );
    final navigationBloc = _TestNavigationBloc(
      const NavigationState(currentScreen: Screen.reading),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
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
    Widget app() => AppWindowScope(
      controller: const WindowManagerAppWindowController(),
      geometry: const WindowManagerAppWindowController(),
      child: MultiBlocProvider(
        providers: [
          BlocProvider<WorkStatusCubit>(create: (_) => WorkStatusCubit()),
          BlocProvider<TabsBloc>.value(value: tabsBloc),
          BlocProvider<NavigationBloc>.value(value: navigationBloc),
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          BlocProvider<WindowFullscreenCubit>(
            create: (_) =>
                WindowFullscreenCubit(initial: false, persist: (_) async {}),
          ),
        ],
        child: ValueListenableBuilder<ThemeData>(
          valueListenable: themes,
          builder: (_, theme, _) => MaterialApp(
            theme: theme,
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
