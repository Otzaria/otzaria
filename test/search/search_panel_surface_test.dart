import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_event.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/side_panels/side_panels_controller.dart';
import 'package:otzaria/search/active_lexical_searches.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_scope_preferences.dart';
import 'package:otzaria/search/view/search_dialog.dart';
import 'package:otzaria/search/view/search_panel_rows.dart';
import 'package:otzaria/search/view/search_scope_menu.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';

import '../support/search_engine_test_init.dart';
import '../test_helpers/memory_cache_provider.dart';
import 'scope_menu_harness.dart';

class _MockHistoryBloc extends MockBloc<HistoryEvent, HistoryState>
    implements HistoryBloc {}

class _MockIndexingBloc extends MockBloc<IndexingEvent, IndexingState>
    implements IndexingBloc {}

class _MockNavigationBloc extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {}

class _MockTabsBloc extends MockBloc<TabsEvent, TabsState>
    implements TabsBloc {}

final _submit = find.byKey(const ValueKey('search-dialog-submit'));
final _query = find.byType(TextField).first;

/// החלונית בתוך [SidePanelScope], והתוכן נשאר בעץ גם אחרי הסגירה — כמו
/// בזמן שהיא מחליקה החוצה.
class _Surface {
  final controller = SidePanelsController.current;
  final tabs = _MockTabsBloc();
  final navigation = _MockNavigationBloc();
  final outsideFocus = FocusNode();
  final events = <TabsEvent>[];

  Future<void> pump(
    WidgetTester tester, {
    SearchPanelRequest request = const SearchPanelRequest(
      initialSearchMode: SearchMode.exact,
    ),
  }) async {
    final history = _MockHistoryBloc();
    final indexing = _MockIndexingBloc();
    final library = ScopeLibraryBloc();
    whenListen(
      history,
      const Stream<HistoryState>.empty(),
      initialState: HistoryLoaded(const []),
    );
    whenListen(
      indexing,
      const Stream<IndexingState>.empty(),
      initialState: IndexingInitial(),
    );
    whenListen(
      navigation,
      const Stream<NavigationState>.empty(),
      initialState: const NavigationState(currentScreen: Screen.reading),
    );
    whenListen(
      library,
      const Stream<LibraryState>.empty(),
      initialState: LibraryState(
        library: scopeLibrary([
          scopeCategory(
            'הלכה',
            books: [
              TextBook(title: 'טור', categoryPath: '/הלכה'),
              TextBook(title: 'לבוש', categoryPath: '/הלכה'),
            ],
          ),
          scopeCategory('תנ״ך'),
        ]),
      ),
    );
    whenListen(
      tabs,
      const Stream<TabsState>.empty(),
      initialState: const TabsState(tabs: [], currentTabIndex: 0),
    );
    when(() => tabs.add(any())).thenAnswer((invocation) {
      events.add(invocation.positionalArguments.single as TabsEvent);
    });
    addTearDown(() async {
      controller.close();
      await tester.pumpWidget(const SizedBox.shrink());
      for (final event in events.whereType<AddTab>()) {
        event.tab.dispose();
      }
      outsideFocus.dispose();
      await history.close();
      await indexing.close();
      await library.close();
      await navigation.close();
      await tabs.close();
    });
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    controller.openSearch(request);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<HistoryBloc>.value(value: history),
          BlocProvider<IndexingBloc>.value(value: indexing),
          BlocProvider<NavigationBloc>.value(value: navigation),
          BlocProvider<LibraryBloc>.value(value: library),
          BlocProvider<TabsBloc>.value(value: tabs),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                SizedBox(
                  width: 440,
                  child: SidePanelScope(
                    controller: controller,
                    session: controller.session,
                    child: SearchDialog(
                      existingTab: request.existingTab,
                      editTab: request.editTab,
                      initialSearchMode: request.initialSearchMode,
                    ),
                  ),
                ),
                Expanded(
                  child: Focus(
                    focusNode: outsideFocus,
                    child: const SizedBox.expand(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

Future<void> main() async {
  final engineReady = await tryInitSearchEngine();

  setUpAll(() {
    registerFallbackValue(const NavigateToScreen(Screen.search));
    registerFallbackValue(const SetCurrentTab(0));
  });

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    final previous = ActiveLexicalSearches.instance;
    ActiveLexicalSearches.instance = ActiveLexicalSearches(
      stallThreshold: null,
    );
    addTearDown(() => ActiveLexicalSearches.instance = previous);
  });

  testWidgets('שליחה פותחת כרטיסייה, עוברת לתוצאות וסוגרת את החלונית', (
    tester,
  ) async {
    final surface = _Surface();
    await surface.pump(tester);
    await tester.enterText(_query, 'אור עולם');
    await tester.pump();
    await tester.tap(_submit);
    await tester.pumpAndSettle();

    expect(surface.events.whereType<AddTab>(), hasLength(1));
    verify(
      () => surface.navigation.add(const NavigateToScreen(Screen.search)),
    ).called(1);
    expect(surface.controller.isOpen, isFalse);
    // רק החלונית נסגרת; המסך שמתחתיה נשאר.
    expect(find.byType(Scaffold), findsOneWidget);
  }, skip: !engineReady);

  testWidgets('Enter בשדה שולח', (tester) async {
    final surface = _Surface();
    await surface.pump(tester);
    await tester.enterText(_query, 'אור עולם');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(surface.events.whereType<AddTab>(), hasLength(1));
    expect(surface.controller.isOpen, isFalse);
  }, skip: !engineReady);

  testWidgets('חלונית סגורה אינה שולחת ואינה מחזירה אליה פוקוס', (
    tester,
  ) async {
    final surface = _Surface();
    await surface.pump(tester);
    await tester.enterText(_query, 'אור עולם');
    await tester.pump();

    surface.controller.close();
    surface.outsideFocus.requestFocus();
    await tester.pump();
    // חזרה לחלון מפעילה את שחזור הפוקוס של החלונית.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(surface.outsideFocus.hasPrimaryFocus, isTrue);

    await tester.tap(_submit);
    await tester.pumpAndSettle();
    expect(surface.events, isEmpty);
    verifyNever(() => surface.navigation.add(any()));
  }, skip: !engineReady);

  group('עריכת חיפוש קיים', () {
    late SearchingTab tab;

    setUp(() {
      tab = SearchingTab(
        'חיפוש: אור',
        'אור',
        initialConfiguration: const SearchConfiguration(
          searchMode: SearchMode.exact,
          currentFacets: ['/הלכה'],
          searchScopeFacets: ['/הלכה'],
        ),
      );
    });
    tearDown(() => tab.dispose());

    testWidgets('השליחה מעדכנת את אותה כרטיסייה וסוגרת', (tester) async {
      final surface = _Surface();
      await surface.pump(tester, request: SearchPanelRequest(editTab: tab));
      expect(find.text('עדכון החיפוש'), findsOneWidget);
      expect((await readScopeMenu(tester)).selected, {'/הלכה'});

      await tester.enterText(_query, 'אור עולם');
      await tester.pump();
      await tester.tap(_submit);
      await tester.pumpAndSettle();
      expect(surface.events.whereType<AddTab>(), isEmpty);
      expect(tab.queryController.text, 'אור עולם');
      expect(tab.searchBloc.state.searchScopeFacets, ['/הלכה']);
      expect(surface.controller.isOpen, isFalse);
    }, skip: !engineReady);

    testWidgets('"חיפוש חדש" פותח חיפוש שאינו עריכה, והכרטיסייה לא משתנה', (
      tester,
    ) async {
      final surface = _Surface();
      await surface.pump(tester, request: SearchPanelRequest(editTab: tab));
      await tester.enterText(_query, 'אור עולם');
      await tester.pump();
      final session = surface.controller.session;
      await tester.tap(find.byKey(const ValueKey('search-dialog-new-search')));
      await tester.pumpAndSettle();
      expect(surface.controller.shows(SidePanel.search), isTrue);
      expect(surface.controller.session, isNot(session));
      expect(surface.controller.searchRequest.editTab, isNull);
      expect(tab.queryController.text, 'אור');
    }, skip: !engineReady);

    testWidgets('בחיפוש חדש אין "חיפוש חדש" ואין "עדכון"', (tester) async {
      await _Surface().pump(tester);
      expect(
        find.byKey(const ValueKey('search-dialog-new-search')),
        findsNothing,
      );
      expect(find.text('עדכון החיפוש'), findsNothing);
      expect(find.text('חפש'), findsOneWidget);
    });
  });

  group('רשימת בחירת הספרים', () {
    testWidgets('הבחירה מוצגת בשורה, נשמרת ונשלחת עם החיפוש', (tester) async {
      final surface = _Surface();
      await surface.pump(tester);
      await tester.enterText(_query, 'אור עולם');
      await openScopeMenu(tester);
      await openScope(tester, 'כל הספרים');
      await tapScope(tester, 'הלכה');
      // רשימה מתחת לשורה, ושאר החלונית נראית סביבה.
      final menu = tester.getRect(find.byType(SearchScopeMenu));
      expect(menu.top, greaterThan(tester.getRect(searchScopeRow).bottom));
      expect(menu.width, lessThan(tester.getSize(searchScopeRow).width));
      await closeScopeMenu(tester);
      await tester.pumpAndSettle();

      expect(find.byType(SearchScopeMenu), findsNothing);
      expect(
        find.descendant(of: searchScopeRow, matching: find.text('הלכה')),
        findsOneWidget,
      );
      expect(SearchScopePreferences.load().manualFacets, {'/הלכה'});

      await tester.tap(_submit);
      await tester.pumpAndSettle();
      final tab = surface.events.whereType<AddTab>().single.tab as SearchingTab;
      expect(tab.searchBloc.state.searchScopeFacets, ['/הלכה']);
    }, skip: !engineReady);

    testWidgets('"חזור" סוגר קודם את הרשימה ורק אחר כך את החלונית', (
      tester,
    ) async {
      final surface = _Surface();
      await surface.pump(tester);
      await openScopeMenu(tester);
      surface.controller.back();
      await tester.pumpAndSettle();
      expect(find.byType(SearchScopeMenu), findsNothing);
      expect(surface.controller.isOpen, isTrue);
      surface.controller.back();
      expect(surface.controller.isOpen, isFalse);
    });

    testWidgets('Escape סוגר רק את הרשימה, ו-Enter בה אינו שולח', (
      tester,
    ) async {
      final surface = _Surface();
      await surface.pump(tester);
      await tester.enterText(_query, 'אור עולם');
      await openScopeMenu(tester);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(SearchScopeMenu), findsNothing);
      expect(surface.controller.isOpen, isTrue);

      await openScopeMenu(tester);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(SearchScopeMenu), findsNothing);
      expect(surface.events, isEmpty);
    });
  });

  testWidgets('צורות המילה: "כל המילים" ומילה אחת, עם נקודה והחלה על כולן', (
    tester,
  ) async {
    final surface = _Surface();
    await surface.pump(
      tester,
      request: const SearchPanelRequest(initialSearchMode: SearchMode.advanced),
    );
    await tester.enterText(_query, 'אור עולם');
    await tester.pumpAndSettle();
    final second = find.byKey(const ValueKey('search-word-target-1'));
    final dot = find.byKey(const ValueKey('search-word-dot-1'));
    expect(dot, findsNothing);
    await tester.ensureVisible(second);
    await tester.tap(second);
    await tester.pumpAndSettle();
    final chip = find.widgetWithText(FilterChip, 'קידומות דקדוקיות').first;
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(dot, findsOneWidget);

    await tester.tap(_submit);
    await tester.pumpAndSettle();
    final tab = surface.events.whereType<AddTab>().single.tab as SearchingTab;
    expect(tab.searchOptions['עולם_1']?['קידומות דקדוקיות'], isTrue);
    expect(tab.searchOptions['אור_0']?['קידומות דקדוקיות'] ?? false, isFalse);
  }, skip: !engineReady);

  group('חלופה של כמה מילים (#6351)', () {
    final alternativeField = find.byKey(
      const ValueKey('search-alternative-field'),
    );
    const settingsMessage =
        'חלופה של כמה מילים נמצאת רק כשכל המילים נדרשות, לפי הסדר שהוקלד ובמרווח מוגדר';

    Future<void> addAlternative(
      WidgetTester tester,
      int word,
      String text,
    ) async {
      final target = find.byKey(ValueKey('search-word-target-$word'));
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
      await tester.ensureVisible(alternativeField);
      await tester.enterText(alternativeField, text);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    Future<void> tapRow(WidgetTester tester, String key) async {
      final row = find.byKey(ValueKey(key));
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
    }

    Future<void> setOrdered(WidgetTester tester, bool ordered) async {
      final row = find.byKey(const ValueKey('search-word-order'));
      await tester.ensureVisible(row);
      if (tester.widget<SearchSwitchRow>(row).value != ordered) {
        await tapRow(tester, 'search-word-order');
      }
      expect(tester.widget<SearchSwitchRow>(row).value, ordered);
    }

    String fieldText(WidgetTester tester) => tester
        .widget<TextField>(
          find.descendant(
            of: alternativeField,
            matching: find.byType(TextField),
          ),
        )
        .controller!
        .text;

    testWidgets('"אחד עשר" במקום י"א נוסף ונשלח עם החיפוש', (tester) async {
      final surface = _Surface();
      await surface.pump(
        tester,
        request: const SearchPanelRequest(
          initialSearchMode: SearchMode.advanced,
        ),
      );
      await tester.enterText(_query, 'י"א');
      await tester.pumpAndSettle();

      await addAlternative(tester, 0, 'אחד עשר');
      expect(find.text(settingsMessage), findsNothing);
      expect(find.widgetWithText(InputChip, 'אחד עשר'), findsOneWidget);
      expect(fieldText(tester), isEmpty);

      await tester.tap(_submit);
      await tester.pumpAndSettle();
      final tab = surface.events.whereType<AddTab>().single.tab as SearchingTab;
      expect(tab.alternativeWords, {
        0: ['אחד עשר'],
      });
    }, skip: !engineReady);

    testWidgets('בכמה מילים: רק לפי הסדר ובמרווח מוגדר, ואחרת הודעה', (
      tester,
    ) async {
      final surface = _Surface();
      await surface.pump(
        tester,
        request: const SearchPanelRequest(
          initialSearchMode: SearchMode.advanced,
        ),
      );
      await tester.enterText(_query, 'פרק י"א');
      await tester.pumpAndSettle();

      // בכל סדר המנוע אינו מציב ביטוי במקום המילה.
      await setOrdered(tester, false);
      await addAlternative(tester, 1, 'אחד עשר');
      expect(find.text(settingsMessage), findsOneWidget);
      expect(find.widgetWithText(InputChip, 'אחד עשר'), findsNothing);
      expect(fieldText(tester), 'אחד עשר');

      await setOrdered(tester, true);
      await addAlternative(tester, 1, 'אחד עשר');
      expect(find.text(settingsMessage), findsNothing);
      expect(find.widgetWithText(InputChip, 'אחד עשר'), findsOneWidget);

      // הטווח משתנה אחרי שהחלופה נוספה: היא לא תימצא, ונאמר על כך.
      await tapRow(tester, 'search-proximity-scope');
      await tester.tap(find.text('תחת אותה כותרת').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(alternativeField);
      expect(find.text(settingsMessage), findsOneWidget);
    }, skip: !engineReady);
  });
}
