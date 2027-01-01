// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
import 'dart:ui'
    show
        Scene,
        SemanticsUpdate,
        ViewFocusDirection,
        ViewFocusEvent,
        ViewFocusState;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/tabs/view/active_pane_marker.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_state.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/core/windowing/app_window_controller.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/personal_notes/personal_notes_system.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/reading_screen.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/text_book/view/text_book_screen.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_data_provider.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_progress_provider.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/text_book/view/text_book_search_screen.dart';
import 'package:otzaria/text_book/view/selection/selected_text_copy.dart';
import 'package:provider/provider.dart';

import '../test_helpers/memory_cache_provider.dart';
import '../test_helpers/stub_navigation_bloc.dart';
import '../test_helpers/stub_settings_bloc.dart';

/// issue #5127: חזרה לטאב שבו הקלידו בשדה החיפוש בספר מיקדה את אזור הקריאה,
/// והיה צריך ללחוץ שוב על השדה כדי להמשיך להקליד.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final themeMode = ValueNotifier(ThemeMode.light);

  late List<TextBookTab> tabs;
  late _TestTabsBloc tabsBloc;

  Future<void> pumpReadingScreen(
    WidgetTester tester, {
    int tabCount = 3,
    bool splitFirstTab = false,
    bool openSearch = true,
    bool pageShape = false,
    Set<int> pageShapeTabs = const {},
    TextDirection direction = TextDirection.rtl,
    Widget Function(Widget)? wrap,
    bool sameBook = false,
  }) async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    DataRepository.instance.library = Future.value(
      Library(categories: const []),
    );
    final focusRepository = FocusRepository()..resetForTesting();
    final bookmarkBloc = _TestBookmarkBloc();
    final personalNotesBloc = PersonalNotesBloc();
    final tourCubit = TourCubit();
    final historyBloc = _FakeHistoryBloc();
    final navigationBloc = StubNavigationBloc();
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final sharedBook = sameBook ? TextBook(title: 'ספר משותף') : null;
    tabs = [
      for (var i = 0; i < tabCount; i++)
        () {
          final book = sharedBook ?? TextBook(title: 'ספר $i');
          return TextBookTab(
            book: book,
            index: 0,
            // טקסט חיפוש פותח את הטאב על לשונית החיפוש בספר.
            searchText: openSearch ? 'שלום' : '',
            blocOverride:
                TextBookBloc(
                  repository: _FakeTextBookRepository(),
                  initialState: TextBookInitial.named(book, 0, true, const []),
                )..emit(
                  _loadedState(
                    book,
                    showSearch: openSearch,
                    pageShape: pageShape || pageShapeTabs.contains(i),
                  ),
                ),
          );
        }(),
    ];
    final List<OpenedTab> visibleTabs = splitFirstTab
        ? [CombinedTab(rightTab: tabs[0], leftTab: tabs[1]), ...tabs.skip(2)]
        : tabs;
    tabsBloc = _TestTabsBloc(TabsState(tabs: visibleTabs, currentTabIndex: 0));

    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    addTearDown(() => themeMode.value = ThemeMode.light);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      for (final tab in tabs) {
        await tab.bloc.close();
        tab.dispose();
      }
      await tabsBloc.close();
      await settingsBloc.close();
      await historyBloc.close();
      await navigationBloc.close();
      await bookmarkBloc.close();
      await personalNotesBloc.close();
      await tourCubit.close();
      focusRepository.resetForTesting();
    });

    final screen = MultiProvider(
      providers: [
        Provider<FocusRepository>.value(value: focusRepository),
        ChangeNotifierProvider<ShamorZachorDataProvider>.value(
          value: _FakeShamorZachorDataProvider(),
        ),
        ChangeNotifierProvider<ShamorZachorProgressProvider>.value(
          value: _FakeShamorZachorProgressProvider(),
        ),
      ],
      child: MultiBlocProvider(
        providers: [
          BlocProvider<TabsBloc>.value(value: tabsBloc),
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          BlocProvider<BookmarkBloc>.value(value: bookmarkBloc),
          BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
          BlocProvider<TourCubit>.value(value: tourCubit),
          BlocProvider<HistoryBloc>.value(value: historyBloc),
          BlocProvider<NavigationBloc>.value(value: navigationBloc),
        ],
        child: ValueListenableBuilder<ThemeMode>(
          valueListenable: themeMode,
          builder: (context, mode, _) => MaterialApp(
            theme: ThemeData(),
            darkTheme: ThemeData.dark(),
            themeMode: mode,
            home: Directionality(
              textDirection: direction,
              child: const ReadingScreen(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(wrap?.call(screen) ?? screen);
    await tester.pump(const Duration(milliseconds: 500));
    // טווח שהוחל מוכיח שהספר נטען בטווחים, תנאי לשחרור התוכן בטאב רקע. כל
    // הספר עובר דרך ה-bloc, כמו באפליקציה: כך כל שורה שבתוכן מסומנת כטעונה,
    // ושורה טעונה שנשארה בחלון לא מוצגת כריקה אחרי השחרור.
    for (final tab in tabs) {
      tab.bloc.add(
        ApplyBookContentRanges(
          bookTitle: tab.book.title,
          ranges: [
            (
              startLine: 0,
              totalLines: _lineCount,
              lines: [for (var i = 0; i < _lineCount; i++) _line(i)],
            ),
          ],
        ),
      );
    }
    await tester.pump();
    // ביקור בכל טאב כדי שייבנה ויישמר חי ברקע.
    for (var i = visibleTabs.length - 1; i >= 0; i--) {
      await showTab(tester, i);
    }
  }

  group('שמירת בחירת טקסט במעבר כרטיסייה (issue #6160)', () {
    Finder bookOf(TextBookTab tab) => find.byWidgetPredicate(
      (widget) => widget is TextBookViewerBloc && identical(widget.tab, tab),
      skipOffstage: false,
    );

    Finder lineOf(TextBookTab tab) => find
        .descendant(
          of: bookOf(tab),
          matching: find.textContaining(
            'שורה 0',
            findRichText: true,
            skipOffstage: false,
          ),
          skipOffstage: false,
        )
        .first;

    Finder regionOf(TextBookTab tab) => find
        .ancestor(
          of: lineOf(tab),
          matching: find.bySubtype<SelectableRegion>(skipOffstage: false),
        )
        .first;

    String selectedIn(WidgetTester tester, TextBookTab tab) => [
      for (final paragraph in tester.renderObjectList<RenderParagraph>(
        find.descendant(
          of: regionOf(tab),
          matching: find.byWidgetPredicate(
            (widget) => widget is RichText,
            skipOffstage: false,
          ),
          skipOffstage: false,
        ),
      ))
        for (final selection in paragraph.selections)
          selection.textInside(
            paragraph.text.toPlainText(includeSemanticsLabels: false),
          ),
    ].join();

    Future<void> select(
      WidgetTester tester,
      TextBookTab tab, {
      bool all = true,
    }) async {
      final rect = tester.getRect(lineOf(tab));
      final gesture = await tester.startGesture(
        Offset(rect.right - 20, rect.center.dy),
        kind: PointerDeviceKind.mouse,
      );
      for (var i = 0; i < 4; i++) {
        await gesture.moveBy(const Offset(-15, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pump(kDoubleTapTimeout);
      if (all) {
        tester
            .state<SelectableRegionState>(regionOf(tab))
            .selectAll(SelectionChangedCause.keyboard);
      }
      await tester.pump();
      expect(selectedIn(tester, tab), isNotEmpty);
    }

    void resume(WidgetTester tester) {
      final previous = tester.binding.lifecycleState;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      addTearDown(() {
        tester.binding.handleAppLifecycleStateChanged(
          previous ?? AppLifecycleState.detached,
        );
      });
    }

    Future<void> copy(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    FocusNode searchFieldOf(WidgetTester tester, TextBookTab tab) => tester
        .widget<TextBookSearchView>(
          find.descendant(
            of: bookOf(tab),
            matching: find.byType(TextBookSearchView),
          ),
        )
        .focusNode;

    for (final pageShape in [false, true]) {
      testWidgets(
        'הבחירה וההעתקה נשמרות בכרטיסיית רקע ובחזרה: צורת הדף=$pageShape',
        (tester) async {
          resume(tester);
          final copied = <({String plainText, String htmlText})>[];
          debugSelectedTextCopyHandler = copied.add;
          addTearDown(() => debugSelectedTextCopyHandler = null);
          await pumpReadingScreen(
            tester,
            tabCount: 2,
            openSearch: false,
            pageShape: pageShape,
          );
          await select(tester, tabs[0]);
          final selected = selectedIn(tester, tabs[0]);
          final keyboardTarget = FocusManager.instance.primaryFocus!;
          await copy(tester);
          expect(copied, hasLength(1));
          expect(copied.single.plainText, contains('שורה 0'));

          await showTab(tester, 1);

          expect(keyboardTarget.hasFocus, isFalse);
          expect(keyboardTarget.canRequestFocus, isFalse);
          expect(selectedIn(tester, tabs[0]), selected);
          await showTab(tester, 0);

          expect(selectedIn(tester, tabs[0]), selected);
          expect(FocusManager.instance.primaryFocus, same(keyboardTarget));
          await copy(tester);
          expect(copied, hasLength(2));
          expect(copied.last, copied.first);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.windows),
      );
    }

    testWidgets('פוקוס לשדה באותה כרטיסייה עדיין מבטל בחירה', (tester) async {
      resume(tester);
      await pumpReadingScreen(tester, tabCount: 2);
      await select(tester, tabs[0]);
      final field = searchFieldOf(tester, tabs[0]);

      field.requestFocus();
      await tester.pump();

      expect(field.hasFocus, isTrue);
      expect(selectedIn(tester, tabs[0]), isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets(
      'בחירות בשתי כרטיסיות של אותו ספר נשמרות בנפרד ומשתחררות בחזרה',
      (
        tester,
      ) async {
        resume(tester);
        await pumpReadingScreen(
          tester,
          tabCount: 2,
          sameBook: true,
          pageShapeTabs: const {1},
        );
        await select(tester, tabs[0]);
        final firstSelection = selectedIn(tester, tabs[0]);
        await showTab(tester, 1);
        await select(tester, tabs[1]);
        final secondSelection = selectedIn(tester, tabs[1]);
        final secondFocus = FocusManager.instance.primaryFocus;

        await showTab(tester, 0);
        expect(selectedIn(tester, tabs[0]), firstSelection);
        expect(selectedIn(tester, tabs[1]), secondSelection);
        searchFieldOf(tester, tabs[0]).requestFocus();
        await tester.pump();
        expect(selectedIn(tester, tabs[0]), isEmpty);
        expect(selectedIn(tester, tabs[1]), secondSelection);

        await showTab(tester, 1);
        expect(FocusManager.instance.primaryFocus, same(secondFocus));
        expect(selectedIn(tester, tabs[1]), secondSelection);
        searchFieldOf(tester, tabs[1]).requestFocus();
        await tester.pump();
        expect(selectedIn(tester, tabs[1]), isEmpty);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets('חזרה לחלונית אחות משחררת בחירה שהייתה ברקע', (tester) async {
      resume(tester);
      await pumpReadingScreen(tester, splitFirstTab: true, openSearch: false);
      await showTab(tester, 0, pane: tabs[1]);
      await select(tester, tabs[1]);
      final selected = selectedIn(tester, tabs[1]);
      await showTab(tester, 1);
      expect(selectedIn(tester, tabs[1]), selected);

      await showTab(tester, 0, pane: tabs[0]);

      expect(selectedIn(tester, tabs[1]), isEmpty);
      expect(tabsBloc.state.activePane, same(tabs[0]));
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    for (final (changeActivePane, focusInput) in [
      (true, true),
      (false, true),
      (true, false),
    ]) {
      testWidgets(
        'פוקוס לאחות בזמן חזרה לטאב משחרר את הבחירה (החלפת חלונית=$changeActivePane, שדה קלט=$focusInput)',
        (tester) async {
          resume(tester);
          await pumpReadingScreen(tester, splitFirstTab: true);
          await showTab(tester, 0, pane: tabs[1]);
          await select(tester, tabs[1]);
          final selected = selectedIn(tester, tabs[1]);
          final siblingTarget = focusInput
              ? searchFieldOf(tester, tabs[0])
              : tester.widget<SelectableRegion>(regionOf(tabs[0])).focusNode!;
          await showTab(tester, 1);
          expect(selectedIn(tester, tabs[1]), selected);

          tabsBloc.emit(
            tabsBloc.state.copyWith(
              currentTabIndex: 0,
              activePane: ActivePaneUpdate.set(tabs[1]),
            ),
          );
          if (changeActivePane) {
            tabsBloc.emit(
              tabsBloc.state.copyWith(
                activePane: ActivePaneUpdate.set(tabs[0]),
              ),
            );
          }
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => siblingTarget.requestFocus(),
          );
          await tester.pump();
          await tester.pump();

          expect(
            focusInput ? siblingTarget.hasPrimaryFocus : siblingTarget.hasFocus,
            isTrue,
          );
          expect(selectedIn(tester, tabs[1]), isEmpty);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.windows),
      );
    }

    testWidgets('החזרת בחירה ממתינה להפעלה של החלון שלה', (tester) async {
      resume(tester);
      final readerWindow = AppWindowKeys();
      final otherWindow = AppWindowKeys(id: const AppWindowId('other-view'));
      final otherView = _OtherView(tester.view);
      final otherInput = FocusNode();
      final dispatcher = tester.binding.platformDispatcher;
      addTearDown(AppWindowKeys.resetForTest);
      addTearDown(otherInput.dispose);
      addTearDown(dispatcher.resetFocusedViewTestValues);
      AppWindowKeys.activate(readerWindow);
      final window = _Window();
      await pumpReadingScreen(
        tester,
        tabCount: 2,
        openSearch: false,
        wrap: (screen) => ViewAnchor(
          view: View(
            view: otherView,
            child: AppWindowScope(
              controller: window,
              geometry: window,
              keys: otherWindow,
              child: MaterialApp(
                home: Scaffold(body: TextField(focusNode: otherInput)),
              ),
            ),
          ),
          child: AppWindowScope(
            controller: window,
            geometry: window,
            keys: readerWindow,
            child: screen,
          ),
        ),
      );
      await select(tester, tabs[0]);
      final selected = selectedIn(tester, tabs[0]);
      final keyboardTarget = FocusManager.instance.primaryFocus!;
      await showTab(tester, 1);

      void reportViewFocus(int viewId, ViewFocusState state) {
        tester.binding.handleViewFocusChanged(
          ViewFocusEvent(
            viewId: viewId,
            state: state,
            direction: ViewFocusDirection.undefined,
          ),
        );
      }

      reportViewFocus(tester.view.viewId, ViewFocusState.unfocused);
      AppWindowKeys.activate(otherWindow);
      reportViewFocus(otherView.viewId, ViewFocusState.focused);
      otherInput.requestFocus();
      await tester.pump();
      expect(otherInput.hasPrimaryFocus, isTrue);
      dispatcher.resetFocusedViewTestValues();

      await showTab(tester, 0);

      expect(otherInput.hasPrimaryFocus, isTrue);
      expect(dispatcher.testFocusEvents, isEmpty);
      expect(selectedIn(tester, tabs[0]), selected);

      AppWindowKeys.activate(readerWindow);
      reportViewFocus(tester.view.viewId, ViewFocusState.focused);
      await tester.pump();
      expect(keyboardTarget.hasPrimaryFocus, isTrue);
      expect(selectedIn(tester, tabs[0]), selected);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('צורת הדף אינה מחזירה פוקוס מכפתור בחלון אחר', (tester) async {
      resume(tester);
      final readerWindow = AppWindowKeys();
      final otherWindow = AppWindowKeys(id: const AppWindowId('other-view'));
      final otherView = _OtherView(tester.view);
      final buttonFocus = FocusNode();
      addTearDown(AppWindowKeys.resetForTest);
      addTearDown(buttonFocus.dispose);
      AppWindowKeys.activate(readerWindow);
      final window = _Window();
      await pumpReadingScreen(
        tester,
        tabCount: 1,
        openSearch: false,
        pageShape: true,
        wrap: (screen) => ViewAnchor(
          view: View(
            view: otherView,
            child: AppWindowScope(
              controller: window,
              geometry: window,
              keys: otherWindow,
              child: MaterialApp(
                home: Scaffold(
                  body: ActionButton.neutral(
                    focusNode: buttonFocus,
                    onPressed: () {},
                    text: 'כפתור בחלון האחר',
                  ),
                ),
              ),
            ),
          ),
          child: AppWindowScope(
            controller: window,
            geometry: window,
            keys: readerWindow,
            child: screen,
          ),
        ),
      );
      final readerFocus = tester
          .widget<Focus>(
            find.byWidgetPredicate(
              (widget) =>
                  widget is Focus &&
                  widget.focusNode?.debugLabel == 'PageShapeContentFocus',
            ),
          )
          .focusNode!;
      readerFocus.requestFocus();
      await tester.pump();
      FocusRepository.of(readerFocus.context!).requestTabContentFocus(tabs[0]);
      await tester.pump();
      expect(readerFocus.hasPrimaryFocus, isTrue);
      AppWindowKeys.activate(otherWindow);
      buttonFocus.requestFocus();
      await tester.pumpAndSettle();
      expect(buttonFocus.hasPrimaryFocus, isTrue);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('מעבר הלוך וחזור באותו פריים ממשיך לשמור בחירה', (
      tester,
    ) async {
      resume(tester);
      await pumpReadingScreen(tester, tabCount: 2, openSearch: false);
      await select(tester, tabs[0]);
      final selected = selectedIn(tester, tabs[0]);
      final keyboardTarget = FocusManager.instance.primaryFocus;

      tabsBloc.emit(tabsBloc.state.copyWith(currentTabIndex: 1));
      tabsBloc.emit(tabsBloc.state.copyWith(currentTabIndex: 0));
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, same(keyboardTarget));
      expect(selectedIn(tester, tabs[0]), selected);

      await showTab(tester, 1);
      expect(selectedIn(tester, tabs[0]), selected);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('סגירת דיאלוג משחררת גם בחירת חלונית שהצטרפה לצידו', (
      tester,
    ) async {
      resume(tester);
      await pumpReadingScreen(tester, tabCount: 2);
      await select(tester, tabs[0], all: false);
      final selected = selectedIn(tester, tabs[0]);
      final owner = tester
          .widget<SelectableRegion>(regionOf(tabs[0]))
          .focusNode;
      await showTab(tester, 1);
      final field = searchFieldOf(tester, tabs[1]);
      field.requestFocus();
      await tester.pump();
      final readingContext = tester.element(find.byType(ReadingScreen));
      final dialog = showDialog<void>(
        context: readingContext,
        builder: (_) => const AlertDialog(content: Text('חלונית בדיקה')),
      );
      await tester.pumpAndSettle();

      final combined = CombinedTab(rightTab: tabs[1], leftTab: tabs[0]);
      tabsBloc.emit(
        TabsState(tabs: [combined], currentTabIndex: 0, rawActivePane: tabs[1]),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        tester.widget<SelectableRegion>(regionOf(tabs[0])).focusNode,
        same(owner),
      );
      expect(selectedIn(tester, tabs[0]), selected);
      Navigator.of(readingContext).pop();
      await tester.pumpAndSettle();
      await dialog;

      expect(tabsBloc.state.activePane, same(tabs[1]));
      expect(field.hasFocus, isTrue);
      expect(selectedIn(tester, tabs[0]), isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('החלפת תצוגת כרטיסיית רקע אינה משחזרת צומת שפורק', (
      tester,
    ) async {
      resume(tester);
      await pumpReadingScreen(tester, tabCount: 2);
      await select(tester, tabs[0]);
      final previousTarget = FocusManager.instance.primaryFocus!;
      await showTab(tester, 1);
      final state = tabs[0].bloc.state as TextBookLoaded;
      tabs[0].bloc.emit(state.copyWith(showPageShapeView: true));
      await tester.pump();

      await showTab(tester, 0);

      expect(previousTarget.parent, isNull);
      expect(FocusManager.instance.primaryFocus, isNot(same(previousTarget)));
      await select(tester, tabs[0]);
      searchFieldOf(tester, tabs[0]).requestFocus();
      await tester.pump();
      expect(selectedIn(tester, tabs[0]), isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  });

  group('החזרת הפוקוס לשדה קלט בחזרה לטאב (issue #5127)', () {
    FocusNode searchFieldOf(WidgetTester tester, TextBookTab tab) => tester
        .widget<TextBookSearchView>(
          find.descendant(
            of: find.byWidgetPredicate(
              (w) => w is TextBookViewerBloc && identical(w.tab, tab),
              skipOffstage: false,
            ),
            matching: find.byType(TextBookSearchView, skipOffstage: false),
          ),
        )
        .focusNode;

    TextEditingController controllerOf(FocusNode node) =>
        node.context!.findAncestorWidgetOfExactType<EditableText>()!.controller;

    testWidgets('לחיצה על טאב אחר וחזרה — השדה ממוקד והסמן במקומו', (
      tester,
    ) async {
      await pumpReadingScreen(tester, tabCount: 2);
      final field = searchFieldOf(tester, tabs[0]);
      field.requestFocus();
      await tester.pump();
      final controller = controllerOf(field);
      controller.value = const TextEditingValue(
        text: 'שלום עולם',
        selection: TextSelection.collapsed(offset: 4),
      );
      await tester.pump();

      // בדסקטופ לחיצת העכבר על הלשונית מסירה את הפוקוס מהשדה לפני המעבר.
      field.unfocus();
      await tester.pump();
      await showTab(tester, 1);
      expect(field.hasFocus, isFalse);
      await showTab(tester, 0);

      expect(field.hasFocus, isTrue);
      expect(controller.selection, const TextSelection.collapsed(offset: 4));
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('בלי שדה ממוקד — החזרה ממקדת את אזור הקריאה כמקודם', (
      tester,
    ) async {
      await pumpReadingScreen(tester, tabCount: 2);
      final field = searchFieldOf(tester, tabs[0]);
      field.requestFocus();
      await tester.pump();
      // לחיצה בתוך הספר אחרי ההקלדה: הכוונה עברה לקריאה.
      FocusManager.instance.primaryFocus!.unfocus();
      tester
          .element(find.byType(ReadingScreen))
          .read<FocusRepository>()
          .requestTabContentFocus(tabs[0]);
      await tester.pump();
      expect(field.hasFocus, isFalse);

      await showTab(tester, 1);
      await showTab(tester, 0);

      expect(field.hasFocus, isFalse);
      expect(FocusManager.instance.primaryFocus, isNot(isA<FocusScopeNode>()));
    });

    testWidgets('השדה נזכר רק לטאב שלו', (tester) async {
      await pumpReadingScreen(tester, tabCount: 3);
      final field = searchFieldOf(tester, tabs[0]);
      field.requestFocus();
      await tester.pump();

      await showTab(tester, 1);
      await showTab(tester, 2);
      expect(field.hasFocus, isFalse);
      await showTab(tester, 0);
      expect(field.hasFocus, isTrue);
    });
    testWidgets('סגירת טאב רקע משאירה את השדה הפעיל ממוקד', (tester) async {
      await pumpReadingScreen(tester, tabCount: 2);
      final field = searchFieldOf(tester, tabs[0]);
      field.requestFocus();
      await tester.pump();

      tabsBloc.emit(tabsBloc.state.copyWith(tabs: [tabs[0]]));
      await tester.pump();
      await tester.pump();

      expect(field.hasFocus, isTrue);
    });

    testWidgets('חזרה לטאב מפוצל מכבדת את החלונית שנבחרה', (tester) async {
      await pumpReadingScreen(tester, splitFirstTab: true);
      await showTab(tester, 0, pane: tabs[1]);
      final field = searchFieldOf(tester, tabs[1]);
      field.requestFocus();
      await tester.pump();

      await showTab(tester, 1);
      await showTab(tester, 0, pane: tabs[0]);

      expect(tabsBloc.state.activePane, same(tabs[0]));
      expect(field.hasFocus, isFalse);
    });

    // מעבר לחלון אחר (Alt+Tab) וחזרה: המנוע שולח איבוד פוקוס של התצוגה ומצב
    // inactive, ובחזרה את ההפך — בסדר שאינו מובטח, ולכן נבדקים שני הסדרים.
    for (final resumeFirst in [false, true]) {
      testWidgets(
        'מעבר לחלון אחר וחזרה — השדה ממוקד והסמן במקומו'
        '${resumeFirst ? ' (resumed לפני הפוקוס)' : ''}',
        (tester) async {
          await pumpReadingScreen(tester, tabCount: 2);
          final previous = tester.binding.lifecycleState;
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          addTearDown(
            () => tester.binding.handleAppLifecycleStateChanged(
              previous ?? AppLifecycleState.detached,
            ),
          );
          final field = searchFieldOf(tester, tabs[0]);
          field.requestFocus();
          await tester.pump();
          final controller = controllerOf(field);
          controller.value = const TextEditingValue(
            text: 'שלום עולם',
            selection: TextSelection.collapsed(offset: 4),
          );
          await tester.pump();

          void reportViewFocus(ViewFocusState state) =>
              tester.binding.handleViewFocusChanged(
                ViewFocusEvent(
                  viewId: tester.view.viewId,
                  state: state,
                  direction: ViewFocusDirection.undefined,
                ),
              );

          reportViewFocus(ViewFocusState.unfocused);
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          await tester.pump();
          expect(field.hasFocus, isFalse);

          if (resumeFirst) {
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.resumed,
            );
            reportViewFocus(ViewFocusState.focused);
          } else {
            reportViewFocus(ViewFocusState.focused);
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.resumed,
            );
          }
          await tester.pump();
          await tester.pump();

          expect(field.hasFocus, isTrue);
          expect(
            controller.selection,
            const TextSelection.collapsed(offset: 4),
          );
        },
        variant: TargetPlatformVariant.only(TargetPlatform.windows),
      );
    }

    testWidgets('חלונית החיפוש נסגרה — החזרה לא ממקדת שדה מוסתר', (
      tester,
    ) async {
      await pumpReadingScreen(tester, tabCount: 2);
      final field = searchFieldOf(tester, tabs[0]);
      field.requestFocus();
      await tester.pump();
      // לחיצה על כפתור הסגירה מסירה את הפוקוס מהשדה, והחלונית נשארת בעץ.
      field.unfocus();
      final state = tabs[0].bloc.state as TextBookLoaded;
      tabs[0].bloc.emit(state.copyWith(showLeftPane: false));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      await showTab(tester, 1);
      await showTab(tester, 0);

      expect(field.hasFocus, isFalse);
      expect(
        FocusManager.instance.primaryFocus,
        isNot(isA<FocusScopeNode>()),
      );
    });
  });

  // issue #7323: ב-Windows, טאב תוסף שמוסתר משאיר את הפוקוס הנייטיבי על חלון
  // ה-WebView המוסתר; התצוגה מדווחת על איבוד פוקוס והפוקוס של Flutter חונה
  // בשורש. רק בקשת פוקוס מתוך תוכן הטאב מחזירה את הפוקוס לחלון Flutter (דרך
  // requestViewFocusChange). בתצוגה רגילה זה קורה, בצורת הדף לא — והמקשים
  // (Ctrl+Shift+Tab) הולכים לאיבוד עד לחיצה.
  group('טאב שמופעל אחרי שהתצוגה איבדה פוקוס (issue #7323)', () {
    for (final pageShape in [false, true]) {
      testWidgets(
        '${pageShape ? 'צורת הדף' : 'תצוגה רגילה'}: '
        'התוכן ממוקד בלי לחיצה',
        (tester) async {
          await pumpReadingScreen(
            tester,
            tabCount: 2,
            openSearch: false,
            pageShapeTabs: {if (pageShape) 1},
          );
          tester.binding.handleViewFocusChanged(
            ViewFocusEvent(
              viewId: tester.view.viewId,
              state: ViewFocusState.unfocused,
              direction: ViewFocusDirection.undefined,
            ),
          );
          await tester.pump();
          expect(FocusManager.instance.primaryFocus, isA<FocusScopeNode>());

          await showTab(tester, 1);
          await tester.pump();

          final primary = FocusManager.instance.primaryFocus;
          expect(primary, isNot(isA<FocusScopeNode>()), reason: '$primary');
          final marker = primary?.context
              ?.findAncestorWidgetOfExactType<ActivePaneMarker>();
          expect(marker?.pane, same(tabs[1]), reason: '$primary');
          if (pageShape) {
            expect(primary?.debugLabel, 'PageShapeContentFocus');
          }
        },
        variant: TargetPlatformVariant.only(TargetPlatform.windows),
      );
    }
  });
}

Future<void> showTab(WidgetTester tester, int index, {OpenedTab? pane}) async {
  final controller = tester
      .widget<PageView>(find.byKey(const ValueKey('normal_tab_view')))
      .controller!;
  final bloc =
      tester.element(find.byType(ReadingScreen)).read<TabsBloc>()
          as _TestTabsBloc;
  bloc.emit(
    TabsState(
      tabs: bloc.state.tabs,
      currentTabIndex: index,
      rawActivePane: pane,
    ),
  );
  await tester.pump();
  controller.jumpToPage(index);
  await tester.pump();
  // גם חימום התוכן של הטאב שהוסתר (160ms) מסתיים.
  await tester.pump(const Duration(milliseconds: 200));
}

class _FakeHistoryBloc extends Bloc<HistoryEvent, HistoryState>
    implements HistoryBloc {
  _FakeHistoryBloc() : super(HistoryInitial()) {
    on<HistoryEvent>((event, emit) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

TextBookLoaded _loadedState(
  TextBook book, {
  bool showSearch = true,
  bool pageShape = false,
}) {
  return TextBookLoaded(
    book: book,
    showLeftPane: showSearch,
    content: [for (var i = 0; i < _lineCount; i++) _line(i)],
    fontSize: 18,
    showSplitView: false,
    showPageShapeView: pageShape,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: const <Link>[],
    visibleLinks: const <Link>[],
    linksByLine: const {},
    tableOfContents: const [],
    removeNikud: false,
    removePunctuation: false,
    visibleIndices: const [0],
    selectedIndex: 0,
    searchText: '',
    currentTitle: 'סימן א',
    searchMode: SearchMode.exact,
  );
}

class _FakeTextBookRepository extends TextBookRepository {
  _FakeTextBookRepository() : super(fileSystem: FileSystemData.instance);

  @override
  Future<BookContentRange?> getBookContentRange(
    TextBook book, {
    required int startLine,
    required int endLine,
    int? maxChars,
    bool budgetFromEnd = false,
  }) async {
    final start = startLine.clamp(0, _lineCount - 1);
    final end = endLine.clamp(start, _lineCount - 1);
    return BookContentRange(
      startLine: start,
      endLine: end,
      totalLines: _lineCount,
      lines: [for (var i = start; i <= end; i++) _line(i)],
    );
  }

  @override
  Future<String> getBookContent(TextBook book) async =>
      [for (var i = 0; i < _lineCount; i++) _line(i)].join('\n');
}

const _lineCount = 3000;

/// שורות באורכים שונים, כמו בספר אמיתי.
String _line(int i) => 'שורה $i ' * (1 + i % 7 * 9);

class _TestTabsBloc extends Cubit<TabsState> implements TabsBloc {
  _TestTabsBloc(super.initialState);

  @override
  void add(TabsEvent event) {
    if (event is SetCurrentTab) {
      emit(state.copyWith(currentTabIndex: event.index));
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestBookmarkBloc extends Cubit<BookmarkState> implements BookmarkBloc {
  _TestBookmarkBloc() : super(BookmarkState.initial());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeShamorZachorDataProvider extends ShamorZachorDataProvider {
  @override
  bool get hasData => false;

  @override
  Future<void> ensureLoaded() async {}
}

class _FakeShamorZachorProgressProvider extends ShamorZachorProgressProvider {
  @override
  Future<void> ensureLoaded() async {}
}

class _Window extends Fake implements AppWindowController, AppWindowGeometry {}

class _OtherView extends TestFlutterView {
  _OtherView(TestFlutterView view)
    : super(
        view: view,
        platformDispatcher: view.platformDispatcher,
        display: view.display,
      );

  @override
  int get viewId => 100;

  @override
  void render(Scene scene, {Size? size}) {}

  @override
  void updateSemantics(SemanticsUpdate update) {}
}
