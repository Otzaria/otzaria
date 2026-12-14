import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_event.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/plugins/services/plugin_search_dialog_registry.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/bloc/search_results_export_cubit.dart';
import 'package:otzaria/search/bloc/search_state.dart';
import 'package:otzaria/search/models/external_search_status.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_query_snapshot.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/view/full_text_settings_widgets.dart';
import 'package:otzaria/search/view/search_navigation_tree.dart';
import 'package:otzaria/search/view/search_results_layout.dart';
import 'package:otzaria/search/view/search_results_export.dart';
import 'package:otzaria/search/view/tantivy_search_results.dart';
import 'package:otzaria/search/view/plugin_search_results_actions.dart';
import 'package:otzaria/search/view/tantivy_full_text_search.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/tabs/view/split_pane_view.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/controls/bar_button.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/layout/result_card_frame.dart';
import 'package:otzaria/widgets/navigation/app_top_bar.dart';
import 'package:otzaria/widgets/misc/app_dropdown_field.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart'
    show ResultsOrder, SearchResult, TextStatus;
import 'package:positioned_sliver_list/positioned_sliver_list.dart'
    show SuperSliverList;

import '../test_helpers/memory_cache_provider.dart';
import '../support/search_engine_test_init.dart';
import '../support/golden_fonts.dart';
import 'search_results_export_test_support.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _MockTabsBloc extends MockBloc<TabsEvent, TabsState>
    implements TabsBloc {}

class _MockNavigationBloc extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {}

class _MockIndexingBloc extends MockBloc<IndexingEvent, IndexingState>
    implements IndexingBloc {}

class _MockLibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

class _SearchBloc extends SearchBloc {
  _SearchBloc(SearchState state, {this.export}) {
    emit(state);
  }

  final SearchResultsExportCubit? export;

  @override
  bool get canExportResults => export != null;

  @override
  SearchResultsExportCubit? createResultsExport({
    required Future<String?> Function(SearchResult) formatResult,
  }) => export;

  void publish(SearchState state) => emit(state);

  @override
  void add(SearchEvent event) {
    if (event is! LoadMoreResults) super.add(event);
  }
}

/// כפתורי הסרגל בלבד: גוף המסך (מצב ריק, אחרי התוצאות) מציג את אותו ווידג'ט
/// בתצוגה inline, גם הוא מופיע בעץ כשהוא ריק.
final _barActions = find.byWidgetPredicate(
  (widget) =>
      widget is PluginSearchResultsActions &&
      widget.layout == PluginSearchResultsActionsLayout.bar,
);
final _barButton = find.descendant(
  of: _barActions,
  matching: find.byWidgetPredicate(
    (widget) =>
        (widget is ActionButton && widget.text == 'המשך בתוסף') ||
        (widget is IconButton && widget.tooltip == 'המשך בתוסף'),
  ),
);

void _expectNotesAndQueryFit(WidgetTester tester) {
  final query = find.byType(OtzariaSearchDisplayBar);
  final notes = find.byKey(const ValueKey('personal-notes-search-toggle'));
  final external = find.byType(ExternalResultsPositionControl);
  expect(tester.getSize(query).width, greaterThanOrEqualTo(80));
  expect(notes.hitTestable(), findsOneWidget);
  final context = tester.element(notes);
  expect(
    tester.getSize(notes).width,
    greaterThanOrEqualTo(
      BarButton.toolbarWidth(
        AppDensity.of(context).isCompact,
        touch: BarButton.isTouch(context),
      ),
    ),
  );
  expect(
    external.hitTestable(),
    findsOneWidget,
  );
  expect(tester.getRect(query).overlaps(tester.getRect(notes)), isFalse);
  expect(tester.getRect(notes).overlaps(tester.getRect(external)), isFalse);
  final bounds = tester.getRect(find.byType(SearchResultsLayout));
  for (final control in [query, notes, external]) {
    final rect = tester.getRect(control);
    expect(rect.left, greaterThanOrEqualTo(bounds.left));
    expect(rect.right, lessThanOrEqualTo(bounds.right));
  }
  expect(tester.takeException(), isNull);
}

Future<void> main() async {
  final engineReady = await tryInitSearchEngine();
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await loadGoldenFonts();
    final roboto = FontLoader('Roboto')
      ..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'));
    await roboto.load();
  });

  Future<_SearchBloc> pumpSearch(
    WidgetTester tester, {
    required double width,
    double textScale = 1,
    SearchState state = const SearchState(
      searchQuery: 'בדיקה',
      totalResults: 12,
    ),
    bool externalProvider = true,
    LibraryState libraryState = const LibraryState(),
    bool showFacetPane = false,
    bool? compactMenuMode,
    SearchResultsExportCubit? export,
    Stream<TabsState> tabsChanges = const Stream.empty(),
    bool showNotes = true,
    Widget Function(SearchingTab)? bodyBuilder,
  }) async {
    final searchBloc = _SearchBloc(state, export: export);
    final settingsBloc = _MockSettingsBloc();
    final tabsBloc = _MockTabsBloc();
    final navigationBloc = _MockNavigationBloc();
    final indexingBloc = _MockIndexingBloc();
    final libraryBloc = _MockLibraryBloc();
    final tab = SearchingTab('חיפוש', '', searchBloc: searchBloc);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 700);
    tab.isLeftPaneOpen.value = showFacetPane;
    tab.externalSearchStatus.value = externalProvider
        ? const ExternalSearchStatus(
            sourceTitle: 'היברובוקס',
            loading: false,
            books: 3,
            hits: 7,
          )
        : null;

    whenListen(
      settingsBloc,
      const Stream<SettingsState>.empty(),
      initialState:
          (compactMenuMode == null
                  ? SettingsState.initial()
                  : SettingsState.initial().copyWith(
                      compactMenuMode: compactMenuMode,
                      compactMenuModeIsSet: true,
                    ))
              .copyWith(showPersonalNotesInSearch: showNotes),
    );
    whenListen(
      tabsBloc,
      tabsChanges,
      initialState: TabsState(
        tabs: [tab],
        currentTabIndex: 0,
        rawActivePane: tab,
      ),
    );
    when(() => tabsBloc.isClosed).thenReturn(false);
    whenListen(
      navigationBloc,
      const Stream<NavigationState>.empty(),
      initialState: const NavigationState(currentScreen: Screen.search),
    );
    whenListen(
      indexingBloc,
      const Stream<IndexingState>.empty(),
      initialState: IndexingInitial(),
    );
    whenListen(
      libraryBloc,
      const Stream<LibraryState>.empty(),
      initialState: libraryState,
    );

    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tab.dispose();
      await searchBloc.close();
      await settingsBloc.close();
      await tabsBloc.close();
      await navigationBloc.close();
      await indexingBloc.close();
      await libraryBloc.close();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: compactMenuMode == null
            ? null
            : AppThemeData.light(
                AppThemeData.createColorScheme(
                  AppSeedColors.defaultLight,
                  Brightness.light,
                ),
                compactMenuMode: compactMenuMode,
              ).copyWith(
                platform: TargetPlatform.android,
                materialTapTargetSize: MaterialTapTargetSize.padded,
              ),
        builder: compactMenuMode == null && textScale == 1
            ? null
            : (context, child) => Directionality(
                textDirection: TextDirection.rtl,
                child: MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(
                      compactMenuMode == null ? textScale : 1.3,
                    ),
                  ),
                  child: child!,
                ),
              ),
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SearchBloc>.value(value: searchBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<NavigationBloc>.value(value: navigationBloc),
            BlocProvider<IndexingBloc>.value(value: indexingBloc),
            BlocProvider<LibraryBloc>.value(value: libraryBloc),
          ],
          child: Scaffold(
            body: bodyBuilder?.call(tab) ?? TantivyFullTextSearch(tab: tab),
          ),
        ),
      ),
    );
    await tester.pump();
    return searchBloc;
  }

  testWidgets('הרכבה כשהערות כבויות אינה מודיעה למאזין קיים', (tester) async {
    final split = ValueNotifier(false);
    final companion = SearchingTab('חלונית נוספת', null);
    addTearDown(split.dispose);
    addTearDown(companion.dispose);
    var notifications = 0;
    await pumpSearch(
      tester,
      width: 1400,
      externalProvider: false,
      showNotes: false,
      bodyBuilder: (tab) {
        tab.publishPersonalNotesCount((
          snapshot: SearchQuerySnapshot(
            query: 'בדיקה',
            configuration: const SearchConfiguration(),
          ),
          total: 3,
        ));
        tab.personalNotesCount.addListener(() => notifications++);
        final combined = CombinedTab(rightTab: tab, leftTab: companion);
        return ValueListenableBuilder<bool>(
          valueListenable: split,
          builder: (_, isSplit, _) => SplitPaneView(
            root: isSplit ? combined : tab,
            paneBuilder: (pane) => identical(pane, tab)
                ? TantivyFullTextSearch(tab: tab)
                : const SizedBox.shrink(),
            onRatioChanged: (_) {},
          ),
        );
      },
    );
    final screen = find.byType(TantivyFullTextSearch);
    expect(notifications, 0);
    final original = tester.state(screen);

    split.value = true;
    await tester.pump();
    expect(tester.state(screen), same(original));
    split.value = false;
    await tester.pump();
    expect(tester.state(screen), same(original));
    expect(notifications, 0);
    expect(tester.takeException(), isNull);
  });

  for (final width in [360.0, 1400.0]) {
    testWidgets('פעולת ייצוא זמינה בסרגל גם ברוחב $width', (tester) async {
      await pumpSearch(tester, width: width, externalProvider: false);
      expect(find.byTooltip('העתקה וייצוא תוצאות אוצריא'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('העיגון נשמר בשינוי רוחב ובסגירה בעין אחרי ניווט בחץ', (
    tester,
  ) async {
    final data = DataRepository.instance;
    final previousLibrary = data.cachedLibraryFutureForTesting;
    final library = Library(categories: const []);
    library.books.add(TextBook(id: 1, title: 'בראשית'));
    data.library = Future.value(library);
    addTearDown(() {
      if (previousLibrary == null) {
        data.invalidateLibraryCache();
      } else {
        data.library = previousLibrary;
      }
    });
    final text = List.filled(
      3,
      'ידע תדע כי גר יהיה זרעך בארץ לא להם ועבדום וענו אותם ארבע מאות שנה',
    ).join(' ');
    await pumpSearch(
      tester,
      width: 1280,
      externalProvider: false,
      state: SearchState(
        searchQuery: 'תדע',
        totalResults: 20,
        results: [
          for (var i = 1; i <= 20; i++)
            SearchResult(
              id: BigInt.from(i),
              title: 'בראשית',
              reference: 'בראשית, קטע $i',
              text: i == 8 ? 'ידע תדע כי גר יהיה זרעך' : text,
              segment: BigInt.from(i),
              isPdf: false,
              filePath: 'id:1',
              mergedCount: 1,
              merged: const [],
              textStatus: TextStatus.ok,
              continuesToNextLine: false,
            ),
        ],
      ),
    );
    final tab = tester
        .widget<TantivyFullTextSearch>(
          find.byType(TantivyFullTextSearch),
        )
        .tab;
    Finder titleOf(int segment) => find.text('בראשית, קטע $segment');
    Finder cardOf(int segment) => find.ancestor(
      of: titleOf(segment),
      matching: find.byType(ResultCardFrame),
    );

    final list = tester.widget<SuperSliverList>(find.byType(SuperSliverList));
    unawaited(list.listController!.jumpToIndex(6, offset: 220));
    await tester.pumpAndSettle();
    final before = tester.getRect(cardOf(7));

    await tester.tap(titleOf(7).hitTestable());
    await tester.pumpAndSettle(kDoubleTapTimeout);
    expect(tab.previewTarget.value?.segment, 7);
    final opened = tester.getRect(cardOf(7));
    expect(opened.top, closeTo(before.top, 2));
    expect(opened.width, lessThan(before.width));

    tester.view.physicalSize = const Size(1050, 700);
    await tester.pumpAndSettle();
    final resized = tester.getRect(cardOf(7));
    expect(tab.previewTarget.value?.segment, 7);
    expect(resized.width, lessThan(opened.width));
    expect(resized.height, greaterThan(opened.height));
    expect(resized.top, closeTo(before.top, 2));
    expect(titleOf(7).hitTestable(), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(tab.previewTarget.value?.segment, 8);
    expect(titleOf(8).hitTestable(), findsOneWidget);
    expect(tester.widget<ResultCardFrame>(cardOf(8)).isPreviewed, isTrue);
    final navigated = tester.getRect(cardOf(8));

    final eye = find.byTooltip('הסתר תצוגה מקדימה');
    final settings = tester.element(eye).read<SettingsBloc>();
    await tester.tap(eye);
    await tester.pumpAndSettle();
    expect(tab.previewTarget.value, isNull);
    verify(() => settings.add(const UpdateSearchShowPreview(false))).called(1);
    expect(tester.getTopLeft(cardOf(8)).dy, closeTo(navigated.top, 2));
    expect(tester.getSize(cardOf(8)).width, greaterThan(navigated.width));
    expect(titleOf(8).hitTestable(), findsOneWidget);
  });

  testWidgets('ייצוא נשאר בבעלות הטאב בשינוי רוחב ונעצר בסגירתו', (
    tester,
  ) async {
    final tabsChanges = StreamController<TabsState>.broadcast();
    addTearDown(tabsChanges.close);
    final page = Completer<List<SearchResult>>();
    final repository = ExportTestRepository((_) => page.future);
    final export = SearchResultsExportCubit(
      query: 'בדיקה',
      total: 1,
      request: const SearchEngineRequest(query: 'בדיקה', facets: ['/']),
      repository: repository,
      formatResult: (result) async => result.text,
    );
    await pumpSearch(
      tester,
      width: 1400,
      externalProvider: false,
      export: export,
      tabsChanges: tabsChanges.stream,
    );
    final action = find.byTooltip('העתקה וייצוא תוצאות אוצריא');
    await tester.tap(action);
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(360, 700);
    await tester.pumpAndSettle();

    await tester.tap(find.text('אסוף תוצאות'));
    await tester.pump();
    expect(repository.pages, hasLength(1));

    tabsChanges.add(TabsState.initial());
    await tester.pumpAndSettle();
    page.complete([exportResult(1)]);
    await tester.pumpAndSettle();
    expect(repository.cancelled, hasLength(1));
    expect(export.state.collected, 0);
    expect(export.state.warnings, {SearchResultsExportWarning.cancelled});
  });

  for (final width in [320.0, 360.0, 599.0, 600.0]) {
    testWidgets('יעדי מגע ופעולות נגישים ב־RTL וברוחב $width', (tester) async {
      final registry = PluginSearchDialogRegistry.instance;
      addTearDown(() => registry.removeAll('export.touch'));
      registry.registerPayload('export.touch', {
        'id': 'continue',
        'type': 'checkbox',
        'title': 'המשך',
        'openPluginOnSubmit': true,
        'resultsAction': 'המשך בתוסף',
      });
      await pumpSearch(
        tester,
        width: width,
        compactMenuMode: false,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final query = tester.getRect(find.byType(OtzariaSearchDisplayBar));
      expect(query.width, greaterThanOrEqualTo(80));
      final actions = [
        find.byType(SearchResultsExportAction),
        find.byType(OrderOfResults),
        find.byType(GroupingOfResults),
        find.byType(ExternalResultsPositionControl),
        _barActions,
      ];
      for (final action in actions) {
        expect(action, findsOneWidget);
        final rect = tester.getRect(action);
        if (action == actions.first) {
          expect(rect.width, greaterThanOrEqualTo(48));
        }
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(width));
        if (width < 600) expect(rect.top, greaterThanOrEqualTo(query.bottom));
      }
      final topBar = tester.widget<AppTopBar>(find.byType(AppTopBar));
      expect(topBar.secondaryRow != null, width < 600);
      await tester.tap(find.byType(OrderOfResults));
      await tester.pumpAndSettle();
      expect(find.text('לפי סדר הדורות'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final width in [999.0, 1000.0]) {
    testWidgets('ייצוא ופעולת תוסף שומרים מקום לשאילתה ברוחב $width', (
      tester,
    ) async {
      final registry = PluginSearchDialogRegistry.instance;
      addTearDown(() => registry.removeAll('export.topbar'));
      registry.registerPayload('export.topbar', {
        'id': 'continue',
        'type': 'checkbox',
        'title': 'המשך',
        'openPluginOnSubmit': true,
        'resultsAction': 'המשך בתוסף',
      });
      await pumpSearch(tester, width: width, textScale: 1.3);
      await tester.pumpAndSettle();
      expect(find.byTooltip('העתקה וייצוא תוצאות אוצריא'), findsOneWidget);
      expect(_barActions, findsOneWidget);
      final query = tester.getRect(find.byType(OtzariaSearchDisplayBar));
      expect(query.width, greaterThanOrEqualTo(80));
      expect(query.left, greaterThanOrEqualTo(0));
      expect(query.right, lessThanOrEqualTo(width));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('ספירה שטרם הושלמה אינה מציגה אפס כספירה סופית', (
    tester,
  ) async {
    await pumpSearch(
      tester,
      width: 1400,
      externalProvider: false,
      state: const SearchState(
        searchQuery: 'בדיקה',
        isLoading: true,
        isCounting: true,
      ),
    );
    expect(find.text('0 תוצאות (הספירה מתעדכנת)'), findsOneWidget);
    expect(find.text('0/0 תוצאות'), findsNothing);
  });

  for (final width in [1400.0, 700.0]) {
    testWidgets('התוצאות מונחות על רקע הלוח של הכלים (רוחב $width)', (
      tester,
    ) async {
      await pumpSearch(tester, width: width, externalProvider: false);

      final layout = find.byType(SearchResultsLayout);
      final backdrop = AppSurfaces.panelBackground(tester.element(layout));
      expect(
        find.descendant(
          of: layout,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Container &&
                (widget.decoration as BoxDecoration?)?.color == backdrop,
          ),
        ),
        findsOneWidget,
      );
    });
  }

  testWidgets('הרקע מאחורי התוצאות נבדל מכרטיס התוצאה בבהיר ובכהה', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: Colors.blue,
              brightness: brightness,
            ),
          ),
          home: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      );
      expect(
        AppSurfaces.panelBackground(context),
        isNot(AppSurfaces.card(context)),
        reason: '$brightness',
      );
    }
  });

  testWidgets('פעימות מונים במסך האמיתי אינן בונות שוב את עץ הסינון', (
    tester,
  ) async {
    if (!engineReady) {
      markTestSkipped(searchEngineSkipReason);
      return;
    }
    final category = Category(
      title: 'תנ"ך',
      description: '',
      shortDescription: '',
      order: 1,
      subCategories: const [],
      books: [TextBook(id: 7, title: 'תהילים', categoryPath: '/תנ"ך')],
      parent: null,
    );
    final library = Library(categories: [category]);
    category.parent = library;
    final searchBloc = await pumpSearch(
      tester,
      width: 1200,
      externalProvider: false,
      showFacetPane: true,
      libraryState: LibraryState(library: library, isLoading: false),
      state: const SearchState(
        searchQuery: 'בדיקה',
        facetCounts: {'/': 5, '/תנ"ך': 5, '/תנ"ך/id:7': 5},
      ),
    );
    final treeFinder = find.byType(SearchNavigationTree);
    final tree = tester.widget<SearchNavigationTree>(treeFinder);

    searchBloc.publish(searchBloc.state.copyWith(totalResults: 123));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('0/123'), findsOneWidget);
    expect(identical(tester.widget(treeFinder), tree), isTrue);

    final counts = {'/': 2, '/תנ"ך': 2, '/תנ"ך/id:7': 2};
    searchBloc.publish(searchBloc.state.copyWith(facetCounts: counts));
    await tester.pump();
    await tester.pump();
    expect(tester.widget<SearchNavigationTree>(treeFinder).facetCounts, counts);
    expect(identical(tester.widget(treeFinder), tree), isFalse);
  });

  for (final width in [1200.0, 700.0]) {
    testWidgets('"איתור ספר" וספירות העץ אינם בונים את המסך (רוחב $width)', (
      tester,
    ) async {
      if (!engineReady) {
        markTestSkipped(searchEngineSkipReason);
        return;
      }
      SearchResult result(int i) => SearchResult(
        id: BigInt.from(i),
        title: 'ספר $i',
        reference: 'ספר $i, א',
        text: 'טקסט <b>בדיקה</b> $i',
        segment: BigInt.from(i),
        isPdf: false,
        filePath: 'book_$i.txt',
        mergedCount: 1,
        merged: const [],
        textStatus: TextStatus.ok,
        continuesToNextLine: false,
      );
      final searchBloc = await pumpSearch(
        tester,
        width: width,
        externalProvider: false,
        state: SearchState(
          searchQuery: 'בדיקה',
          results: [result(1), result(2)],
          totalResults: 3,
        ),
      );
      final parts = {
        'layout': find.byType(SearchResultsLayout),
        'counts': find.textContaining('2/3'),
        'card': find.byType(SearchResultOpenInNewTabRegion).first,
        'terms': find
            .descendant(
              of: find.byType(SearchTermsDisplay),
              matching: find.byType(RichText),
            )
            .first,
        'order': find.descendant(
          of: find.byType(OrderOfResults),
          matching: find.byWidgetPredicate(
            (w) =>
                w is AppDropdownField<ResultsOrder> ||
                w is AppPopupMenuButton<ResultsOrder>,
          ),
        ),
        'grouping': find.descendant(
          of: find.byType(GroupingOfResults),
          matching: find.byWidgetPredicate(
            (w) =>
                w is AppDropdownField<ResultGroupingMode> ||
                w is AppPopupMenuButton<ResultGroupingMode>,
          ),
        ),
      };
      final before = {
        for (final e in parts.entries) e.key: tester.widget(e.value),
      };
      void expectNotRebuilt(Iterable<String> names) {
        for (final name in names) {
          expect(
            identical(tester.widget(parts[name]!), before[name]),
            isTrue,
            reason: '$name נבנה מחדש',
          );
        }
      }

      searchBloc.add(UpdateFilterQuery('תה'));
      await tester.pump();
      await tester.pump();
      searchBloc.publish(searchBloc.state.copyWith(facetCounts: {'/': 3}));
      await tester.pump();
      await tester.pump();
      expectNotRebuilt(parts.keys);

      // אצוות תוצאות: הרשימה והמונים מתעדכנים, הסרגל נשאר.
      searchBloc.publish(
        searchBloc.state.copyWith(results: [result(1), result(2), result(3)]),
      );
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('3/3'), findsOneWidget);
      expect(find.byType(SearchResultOpenInNewTabRegion), findsNWidgets(3));
      expectNotRebuilt(['layout', 'terms', 'order', 'grouping']);
    });
  }

  testWidgets('הסרגל הרחב שומר ספירות ומיקום של תוצאות חיצוניות', (
    tester,
  ) async {
    if (!engineReady) {
      markTestSkipped(searchEngineSkipReason);
      return;
    }
    await pumpSearch(tester, width: 1200);

    expect(find.textContaining('אוצריא: 0/12'), findsOneWidget);
    expect(find.textContaining('היברובוקס: 3 ספרים'), findsOneWidget);
    expect(find.byType(ExternalResultsPositionControl), findsOneWidget);
    expect(
      tester
          .widget<ExternalResultsPositionControl>(
            find.byType(ExternalResultsPositionControl),
          )
          .compact,
      isFalse,
    );
    expect(find.text('תוצאות מהיברובוקס מאוחרות'), findsOneWidget);
    _expectNotesAndQueryFit(tester);
  });

  for (final width in [320.0, 360.0]) {
    for (final compact in [false, true]) {
      testWidgets(
        'סרגל מגע $width קומפקטי=$compact שומר את כל הפעולות RTL1.3',
        (
          tester,
        ) async {
          final registry = PluginSearchDialogRegistry.instance;
          addTearDown(() => registry.removeAll('topbar.narrow'));
          registry.registerPayload('topbar.narrow', {
            'id': 'continue',
            'type': 'checkbox',
            'title': 'המשך',
            'openPluginOnSubmit': true,
            'resultsAction': 'המשך בתוסף',
          });
          await pumpSearch(tester, width: width, compactMenuMode: compact);
          await tester.pump(const Duration(milliseconds: 300));
          _expectNotesAndQueryFit(tester);
          final notes = find.byKey(
            const ValueKey('personal-notes-search-toggle'),
          );
          final query = find.byType(OtzariaSearchDisplayBar);
          final controls = [
            find.byType(OrderOfResults),
            find.byType(GroupingOfResults),
            notes,
            find.byType(ExternalResultsPositionControl),
            _barButton,
          ];
          final bounds = tester.getRect(find.byType(SearchResultsLayout));
          for (final control in controls) {
            expect(control.hitTestable(), findsOneWidget);
            final rect = tester.getRect(control);
            expect(rect.left, greaterThanOrEqualTo(bounds.left));
            expect(rect.right, lessThanOrEqualTo(bounds.right));
            expect(rect.overlaps(tester.getRect(query)), isFalse);
            for (final other in controls.where((other) => other != control)) {
              expect(rect.overlaps(tester.getRect(other)), isFalse);
            }
          }
          expect(tester.getSize(notes).height, greaterThanOrEqualTo(48));
          final settings = tester.element(notes).read<SettingsBloc>();
          await tester.tap(
            find.descendant(of: notes, matching: find.byType(IconButton)),
          );
          verify(
            () => settings.add(const UpdateShowPersonalNotesInSearch(false)),
          ).called(1);
          expect(find.text('תוצאות מהיברובוקס קודמות'), findsNothing);
          await tester.tap(find.byType(ExternalResultsPositionControl));
          await tester.pumpAndSettle();
          expect(
            find.text('תוצאות מהיברובוקס קודמות').hitTestable(),
            findsOneWidget,
          );
          await tester.tap(find.text('תוצאות מהיברובוקס קודמות'));
          await tester.pumpAndSettle();
          verify(() => settings.add(const UpdateExternalResultsFirst(true)))
              .called(1);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('הסרגל המכווץ שומר על הפקד החיצוני במצב קומפקטי', (tester) async {
    if (!engineReady) {
      markTestSkipped(searchEngineSkipReason);
      return;
    }
    await pumpSearch(tester, width: 850);

    final control = tester.widget<ExternalResultsPositionControl>(
      find.byType(ExternalResultsPositionControl),
    );
    expect(control.compact, isTrue);
    expect(find.textContaining('אוצריא: 0/12'), findsOneWidget);
    expect(find.textContaining('היברובוקס: 3 ספרים'), findsOneWidget);
    final menu = tester.widget<AppPopupMenuButton<bool>>(
      find.descendant(
        of: find.byType(ExternalResultsPositionControl),
        matching: find.byType(AppPopupMenuButton<bool>),
      ),
    );
    expect(menu.tooltip, 'מיקום תוצאות היברובוקס');
    _expectNotesAndQueryFit(tester);
  });

  testWidgets('סרגל ברוחב 909 עם ספק חיצוני אינו חורג (Pixel XL landscape)', (
    tester,
  ) async {
    if (!engineReady) {
      markTestSkipped(searchEngineSkipReason);
      return;
    }
    final semantics = tester.ensureSemantics();
    try {
      await pumpSearch(tester, width: 909);
      expect(tester.takeException(), isNull);
      _expectNotesAndQueryFit(tester);
      final button = find.descendant(
        of: find.byKey(const ValueKey('personal-notes-search-toggle')),
        matching: find.byType(IconButton),
      );
      final node = tester.getSemantics(button);
      expect(node, isSemantics(isButton: true));
      final data = node.getSemanticsData();
      expect(
        '${data.label} ${data.tooltip}',
        contains('הסתר הערות אישיות בתוצאות'),
      );
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('פעולת תוסף נוספת ומוסרת מהסרגל הפתוח בלי פריט ריק', (
    tester,
  ) async {
    final registry = PluginSearchDialogRegistry.instance;
    addTearDown(() => registry.removeAll('topbar.test'));
    final searchBloc = await pumpSearch(tester, width: 909);
    expect(_barActions, findsNothing);
    registry.registerPayload('topbar.test', {
      'id': 'continue',
      'type': 'checkbox',
      'title': 'המשך',
      'openPluginOnSubmit': true,
      'resultsAction': 'המשך בתוסף',
      'visibleInModes': ['advanced'],
    });
    await tester.pump();
    expect(_barButton.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    final completed = searchBloc.state;
    for (final hidden in [
      completed.copyWith(isLoading: true),
      completed.copyWith(
        configuration: completed.configuration.copyWith(
          searchMode: SearchMode.exact,
        ),
      ),
      completed.copyWith(errorMessage: 'נכשל'),
    ]) {
      searchBloc.publish(hidden);
      await tester.pump();
      await tester.pump();
      expect(_barActions, findsNothing);
      expect(tester.takeException(), isNull);
      searchBloc.publish(completed);
      await tester.pump();
      await tester.pump();
      expect(
        _barButton.hitTestable(),
        findsOneWidget,
        reason:
            'return from loading=${hidden.isLoading}, mode=${hidden.configuration.searchMode}, error=${hidden.errorMessage}',
      );
      expect(tester.takeException(), isNull);
    }
    registry.removeAll('topbar.test');
    await tester.pump();
    expect(_barActions, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'טעינת המשך שומרת את פריט הסרגל, וספירה בעיצומה מסירה אותו',
    (tester) async {
      final registry = PluginSearchDialogRegistry.instance;
      addTearDown(() => registry.removeAll('topbar.loadmore'));
      registry.registerPayload('topbar.loadmore', {
        'id': 'continue',
        'type': 'checkbox',
        'title': 'המשך',
        'openPluginOnSubmit': true,
        'resultsAction': 'המשך בתוסף',
      });
      final searchBloc = await pumpSearch(tester, width: 909);
      final withResults = searchBloc.state.copyWith(
        results: [
          SearchResult(
            id: BigInt.one,
            title: 'ספר',
            reference: 'סימן',
            text: 'טקסט',
            segment: BigInt.zero,
            isPdf: false,
            filePath: 'book.txt',
            mergedCount: 1,
            merged: const [],
            textStatus: TextStatus.ok,
            continuesToNextLine: false,
          ),
        ],
      );
      Future<void> publish(SearchState state) async {
        searchBloc.publish(state);
        await tester.pump();
        await tester.pump();
      }

      await publish(withResults);
      expect(_barButton.hitTestable(), findsOneWidget);

      // עמוד נוסף נטען: תוצאות כבר מוצגות, בלי ספירה. הפריט נשאר במקומו.
      await publish(withResults.copyWith(isLoading: true));
      expect(_barButton.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);

      // חיפוש ראשוני שהספירה שלו בעיצומה: עדיין אין מה להציג.
      await publish(withResults.copyWith(isLoading: true, isCounting: true));
      expect(_barActions, findsNothing);
      expect(tester.takeException(), isNull);

      await publish(withResults);
      expect(_barButton.hitTestable(), findsOneWidget);
    },
  );

  testWidgets('סרגל ברוחב 909 בלי ספק חיצוני — שורת מונים אחת ובלי חריגה', (
    tester,
  ) async {
    if (!engineReady) {
      markTestSkipped(searchEngineSkipReason);
      return;
    }
    await pumpSearch(
      tester,
      width: 909,
      externalProvider: false,
      state: const SearchState(
        searchQuery: 'בדיקה',
        totalResults: 12345,
        totalGroups: 4711,
      ),
    );

    expect(tester.takeException(), isNull);
    // בלי maxLines הטקסט נכרך לשתי שורות בתוך סרגל בגובה שורה אחת.
    final engineText = find.text('0/4711');
    expect(engineText, findsOneWidget);
    final textWidget = tester.widget<Text>(engineText);
    expect(textWidget.maxLines, 1);
    expect(textWidget.overflow, TextOverflow.ellipsis);
    expect(tester.getSize(engineText).height, lessThan(24));
    expect(
      find.ancestor(
        of: engineText,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Tooltip &&
              widget.message == '0/4711 תוצאות מאוחדות (מתוך 12345)',
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('בלוק המונים תחום ברוחב כשספק חיצוני פעיל (issue #1051)', (
    tester,
  ) async {
    if (!engineReady) {
      markTestSkipped(searchEngineSkipReason);
      return;
    }
    await pumpSearch(
      tester,
      width: 1200,
      state: const SearchState(
        searchQuery: 'בדיקה',
        totalResults: 58,
        totalGroups: 47,
      ),
    );

    final engineText = find.textContaining('אוצריא: 0/47');
    expect(engineText, findsOneWidget);
    final textWidget = tester.widget<Text>(engineText);
    expect(textWidget.maxLines, 1);
    expect(textWidget.overflow, TextOverflow.ellipsis);
    expect(tester.getSize(engineText).width, lessThanOrEqualTo(240));
    expect(
      tester.getSize(find.textContaining('היברובוקס: 3 ספרים')).width,
      lessThanOrEqualTo(240),
    );
  });

  testWidgets('הטאב ממקד את התוכן שלו כששדה החיפוש אינו מוצג (issue #1349)', (
    tester,
  ) async {
    if (!engineReady) {
      markTestSkipped(searchEngineSkipReason);
      return;
    }
    // אחרי תוסף הפוקוס "חונה" בשורש — כך מדמים את המצב שב-WebView.
    FocusManager.instance.rootScope.requestScopeFocus();
    await pumpSearch(tester, width: 1200);
    await tester.pump();

    final primary = FocusManager.instance.primaryFocus;
    expect(primary?.debugLabel, 'search_tab_content');
  });

  testWidgets('סרגל ברוחב 411 שומר רוחב מזערי למילות החיפוש', (tester) async {
    if (!engineReady) {
      markTestSkipped(searchEngineSkipReason);
      return;
    }
    await pumpSearch(
      tester,
      width: 411,
      externalProvider: false,
      state: const SearchState(searchQuery: 'ברכת המזון', totalResults: 5957),
    );

    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(find.byType(OtzariaSearchDisplayBar)).width,
      greaterThanOrEqualTo(80),
    );
  });

  // issue #6080: התצוגה המקדימה זמינה לפי רוחב המסך (כמו בספרייה) ולא לפי
  // הפריסה הצרה; בטלפון לחיצה אחת ממשיכה לפתוח את הספר.
  for (final (width, available) in [
    (360.0, false),
    (599.0, false),
    (600.0, true),
    (700.0, true),
    (1400.0, true),
  ]) {
    testWidgets('תצוגה מקדימה זמינה במסך החיפוש האמיתי ברוחב $width: '
        '$available (issue #6080)', (tester) async {
      await pumpSearch(tester, width: width, externalProvider: false);

      expect(
        tester
            .widget<TantivySearchResults>(find.byType(TantivySearchResults))
            .showPreviewPane,
        available,
      );
    });
  }
}
