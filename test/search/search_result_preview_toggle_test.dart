import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/view/book_preview_panel.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/bloc/search_state.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/view/tantivy_search_results.dart';
import 'package:otzaria/search/view/search_results_layout.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/widgets/layout/adaptive_side_pane.dart';
import 'package:otzaria/widgets/controls/bar_button.dart';
import 'package:otzaria/widgets/navigation/app_top_bar.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import '../test_helpers/memory_cache_provider.dart';

/// תצוגה מקדימה של תוצאת חיפוש: לחיצה אחת פותחת/סוגרת תצוגה מקדימה
/// (previewTarget בטאב), לחיצה כפולה פותחת בעיון, וכשהתצוגה כבויה
/// (לחצן העין) או כשהרכיב אינו מבקש preview — לחיצה אחת פותחת בעיון.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() {
    final library = Library(categories: const []);
    library.books
      ..add(TextBook(id: 1, title: 'בראשית'))
      ..add(TextBook(id: 2, title: 'יהושע'));
    DataRepository.instance.library = Future.value(library);
  });

  Future<({SearchingTab tab, _RecordingTabsBloc tabsBloc, Finder resultFinder})>
  pumpResults(
    WidgetTester tester, {
    required bool showPreviewPane,
    bool searchShowPreview = true,
    SearchBloc? providedSearchBloc,
    ValueListenable<double>? layoutWidth,
    ThemeData? theme,
    TextScaler? textScaler,
    List<AppTopBarItem> Function(bool)? extraTrailingItems,
  }) async {
    final searchBloc = providedSearchBloc ?? _StaticSearchBloc(_searchState());
    final settingsBloc = _MockSettingsBloc();
    whenListen(
      settingsBloc,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial().copyWith(
        searchShowPreview: searchShowPreview,
      ),
    );
    final tabsBloc = _RecordingTabsBloc();
    final searchingTab = SearchingTab(
      'חיפוש',
      'תדע זרעך',
      searchBloc: searchBloc,
    );

    addTearDown(() async {
      try {
        await tester.pumpWidget(const SizedBox.shrink());
      } finally {
        searchingTab.dispose();
        await Future.wait([
          searchBloc.close(),
          settingsBloc.close(),
          tabsBloc.close(),
        ]);
      }
    });

    Widget buildResults(bool previewAvailable) => TantivySearchResults(
      tab: searchingTab,
      showPreviewPane: showPreviewPane && previewAvailable,
    );
    final Widget body;
    if (layoutWidth == null) {
      body = buildResults(true);
    } else {
      searchingTab.isLeftPaneOpen.value = false;
      body = ValueListenableBuilder<double>(
        valueListenable: layoutWidth,
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: SearchResultsLayout(
            tab: searchingTab,
            hasQuery: true,
            onEditSearch: () {},
            countsBuilder: (_, _) => const Text('תוצאה אחת'),
            extraTrailingItems: extraTrailingItems,
            resultsBuilder: buildResults,
            facetPane: const SizedBox.expand(),
          ),
        ),
        builder: (context, width, child) => Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: width, child: child),
        ),
      );
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        builder: textScaler == null
            ? null
            : (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: textScaler),
                child: child!,
              ),
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SearchBloc>.value(value: searchBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
          ],
          child: Scaffold(body: body),
        ),
      ),
    );
    await tester.pump();

    return (
      tab: searchingTab,
      tabsBloc: tabsBloc,
      resultFinder: find.text('בראשית, פרק טו').first,
    );
  }

  AdaptiveSidePane previewPane(WidgetTester tester) => tester
      .widgetList<AdaptiveSidePane>(find.byType(AdaptiveSidePane))
      .singleWhere((pane) => pane.paneContent is BookPreviewPanel);

  BookPreviewPanel previewPanel(WidgetTester tester) =>
      tester.widget(find.byType(BookPreviewPanel));

  void expectChoosePrompt(WidgetTester tester) {
    expect(previewPane(tester).isOpen, isTrue);
    expect(previewPanel(tester).book, isNull);
    expect(find.text('בחר תוצאה לתצוגה מקדימה'), findsOneWidget);
  }

  Future<void> finishPreview(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// לחיצה אחת + המתנה לחלוף חלון הלחיצה הכפולה (אחרת ה-onTap לא יורה)
  /// ולפתרון האסינכרוני של זיהוי הספר.
  Future<void> singleTap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder, warnIfMissed: false);
    await finishPreview(tester);
  }

  testWidgets('לחיצה אחת פותחת תצוגה מקדימה בלי לפתוח טאב', (tester) async {
    final harness = await pumpResults(tester, showPreviewPane: true);

    await singleTap(tester, harness.resultFinder);

    final target = harness.tab.previewTarget.value;
    expect(target, isNotNull);
    expect(target!.segment, 389);
    expect(target.filePath, 'id:1');
    expect(target.book.title, 'בראשית');
    expect(harness.tabsBloc.openedTabs, isEmpty);
  });

  testWidgets('לחיצה חוזרת על אותה תוצאה סוגרת את התצוגה המקדימה', (
    tester,
  ) async {
    final harness = await pumpResults(tester, showPreviewPane: true);

    await singleTap(tester, harness.resultFinder);
    expect(harness.tab.previewTarget.value, isNotNull);

    await singleTap(tester, harness.resultFinder);
    expect(harness.tab.previewTarget.value, isNull);
    expect(harness.tabsBloc.openedTabs, isEmpty);
  });

  testWidgets('חיפוש חדש אינו מאפשר לפענוח קודם לפתוח תצוגה מקדימה', (
    tester,
  ) async {
    final searchBloc = _DeferredResolutionSearchBloc(_searchState());
    final harness = await pumpResults(
      tester,
      showPreviewPane: true,
      providedSearchBloc: searchBloc,
    );

    final displayResolutionRequests = searchBloc.resolutionRequests;
    await singleTap(tester, harness.resultFinder);
    expect(searchBloc.resolutionRequests, displayResolutionRequests + 1);

    searchBloc.updateState(_searchState(query: 'חיפוש חדש'));
    await tester.pump();
    searchBloc.completeResolution();
    await tester.pump();

    expect(harness.tab.previewTarget.value, isNull);
  });

  testWidgets('סינון בעץ שבצד משאיר את חלונית התצוגה המקדימה (issue #3257)', (
    tester,
  ) async {
    final searchBloc = _StaticSearchBloc(_searchState());
    final harness = await pumpResults(
      tester,
      showPreviewPane: true,
      providedSearchBloc: searchBloc,
    );
    await singleTap(tester, harness.resultFinder);
    final target = harness.tab.previewTarget.value;
    expect(target, isNotNull);

    // צמצום לספר של התוצאה: החיפוש רץ שוב עם הסינון, והתוצאה נשארת מוצגת.
    const genesis = ['/תנ"ך/תורה/בראשית'];
    searchBloc.updateState(
      _searchState(facets: genesis).copyWith(results: [], isLoading: true),
    );
    await tester.pump();
    searchBloc.updateState(_searchState(facets: genesis));
    await tester.pump();
    expect(harness.tab.previewTarget.value, same(target));
    expect(previewPane(tester).isOpen, isTrue);
    expect(previewPanel(tester).book?.title, 'בראשית');

    // מעבר לספר אחר: התוצאה סוננה, והחלונית מבקשת לבחור תוצאה.
    searchBloc.updateState(
      _searchState(facets: const ['/תנ"ך/נביאים/יהושע'], results: [_joshua]),
    );
    await tester.pump();
    expectChoosePrompt(tester);

    // בחירת תוצאה מהספר החדש מציגה אותה.
    await singleTap(tester, find.text('יהושע, פרק כד').first);
    expect(harness.tab.previewTarget.value?.filePath, 'id:2');
    expect(previewPanel(tester).book?.title, 'יהושע');

    // סינון בלי תוצאות כלל.
    searchBloc.updateState(
      _searchState(
        facets: const ['/תנ"ך/כתובים/רות'],
        results: [],
      ).copyWith(totalResults: 0),
    );
    await tester.pump();
    expectChoosePrompt(tester);

    // שאילתה חדשה עדיין סוגרת את התצוגה המקדימה.
    searchBloc.updateState(_searchState(query: 'חיפוש חדש'));
    await tester.pump();
    expect(harness.tab.previewTarget.value, isNull);
    expect(previewPane(tester).isOpen, isFalse);
  });

  testWidgets('סינון בעץ אינו מבטל תצוגה מקדימה שבפתיחה (issue #3257)', (
    tester,
  ) async {
    final searchBloc = _DeferredResolutionSearchBloc(_searchState());
    final harness = await pumpResults(
      tester,
      showPreviewPane: true,
      providedSearchBloc: searchBloc,
    );
    await singleTap(tester, harness.resultFinder);

    searchBloc.updateState(_searchState(facets: const ['/תנ"ך/תורה/בראשית']));
    await tester.pump();
    searchBloc.completeResolution();
    await tester.pump();

    expect(harness.tab.previewTarget.value?.filePath, 'id:1');
    expect(previewPanel(tester).book?.title, 'בראשית');
  });

  testWidgets('לחיצה כפולה פותחת את התוצאה בעיון', (tester) async {
    final harness = await pumpResults(tester, showPreviewPane: true);

    await tester.tap(harness.resultFinder, warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(harness.resultFinder, warnIfMissed: false);
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(harness.tabsBloc.openedTabs, hasLength(1));
  });

  testWidgets('תצוגה שבפתיחה נבדקת מול הסינון שהסתיים בזמן הפענוח', (
    tester,
  ) async {
    final searchBloc = _DeferredResolutionSearchBloc(_searchState());
    await pumpResults(
      tester,
      showPreviewPane: true,
      providedSearchBloc: searchBloc,
    );
    await singleTap(tester, find.text('בראשית, פרק טו').first);
    searchBloc.updateState(
      _searchState(facets: const ['/יהושע'], results: [_joshua]),
    );
    await tester.pump();
    searchBloc.completeResolution();
    await tester.pump();
    expectChoosePrompt(tester);
  });

  for (final dimension in const ['/author/אחר', '/era/אחר', '/base']) {
    testWidgets('ממד חדש $dimension מסתיר תוצאה שטרם נטענה ושומר אותה לחזרה', (
      tester,
    ) async {
      final searchBloc = _StaticSearchBloc(_searchState());
      final harness = await pumpResults(
        tester,
        showPreviewPane: true,
        providedSearchBloc: searchBloc,
      );
      await singleTap(tester, harness.resultFinder);
      final target = harness.tab.previewTarget.value;
      searchBloc.updateState(
        _searchState(
          facets: ['/', dimension],
          results: [_joshua],
        ).copyWith(totalResults: 2),
      );
      await tester.pump();
      expectChoosePrompt(tester);
      expect(harness.tab.previewTarget.value, same(target));
      searchBloc.updateState(
        _searchState(results: [_joshua]).copyWith(totalResults: 2),
      );
      await tester.pump();
      expect(previewPanel(tester).book?.title, 'בראשית');
    });
  }

  testWidgets('הרחבת OR שומרת התאמה, צמצום OR והוספת ממד דורשים הוכחה', (
    tester,
  ) async {
    const original = ['/', '/author/א', '/author/ב', '/era/תקופה', '/base'];
    final searchBloc = _StaticSearchBloc(_searchState(facets: original));
    final harness = await pumpResults(
      tester,
      showPreviewPane: true,
      providedSearchBloc: searchBloc,
    );
    await singleTap(tester, harness.resultFinder);
    searchBloc.updateState(
      _searchState(
        facets: const [...original, '/author/ג'],
        results: [_joshua],
      ).copyWith(totalResults: 2),
    );
    await tester.pump();
    expect(previewPanel(tester).book?.title, 'בראשית');
    searchBloc.updateState(
      _searchState(
        facets: const ['/', '/author/א'],
        results: [_joshua],
      ).copyWith(totalResults: 2),
    );
    await tester.pump();
    expectChoosePrompt(tester);
    searchBloc.updateState(
      _searchState(
        facets: original,
        results: [_joshua],
      ).copyWith(totalResults: 2),
    );
    await tester.pump();
    expect(previewPanel(tester).book?.title, 'בראשית');
  });

  testWidgets('הגדרות חדשות עם אותה רשימת תוצאות אינן תעודת התאמה לממד', (
    tester,
  ) async {
    final original = _searchState();
    final searchBloc = _DeferredResolutionSearchBloc(original);
    final harness = await pumpResults(
      tester,
      showPreviewPane: true,
      providedSearchBloc: searchBloc,
    );
    searchBloc.updateState(
      original.copyWith(
        configuration: original.configuration.copyWith(
          currentFacets: const ['/', '/author/חדש'],
        ),
      ),
    );
    await tester.pump();
    await singleTap(tester, harness.resultFinder);
    searchBloc.updateState(
      _searchState(
        facets: const ['/', '/author/חדש'],
        results: [_joshua],
      ).copyWith(totalResults: 2),
    );
    await tester.pump();
    searchBloc.completeResolution();
    await tester.pump();
    expectChoosePrompt(tester);
    expect(harness.tab.previewTarget.value!.matchedDimensionFacets, isEmpty);
  });

  testWidgets('החלפת תוצאות באותו אורך ומונה מסנכרנת את התצוגה', (
    tester,
  ) async {
    final searchBloc = _StaticSearchBloc(_searchState());
    final harness = await pumpResults(
      tester,
      showPreviewPane: true,
      providedSearchBloc: searchBloc,
    );
    await singleTap(tester, harness.resultFinder);
    searchBloc.updateState(_searchState(results: [_joshua]));
    await tester.pump();
    expectChoosePrompt(tester);
    searchBloc.updateState(_searchState());
    await tester.pump();
    expect(previewPanel(tester).book?.title, 'בראשית');
  });

  testWidgets('לחיצה מכרטיס קודם אינה מקבלת את ממדי רשימת התוצאות החדשה', (
    tester,
  ) async {
    final searchBloc = _DeferredResolutionSearchBloc(_searchState());
    final harness = await pumpResults(
      tester,
      showPreviewPane: true,
      providedSearchBloc: searchBloc,
    );
    final oldTap = tester
        .widget<InkWell>(
          find
              .ancestor(
                of: harness.resultFinder,
                matching: find.byType(InkWell),
              )
              .first,
        )
        .onTap!;
    searchBloc.updateState(
      _searchState(
        facets: const ['/', '/author/חדש'],
        results: [_joshua],
      ).copyWith(totalResults: 2),
    );
    await tester.pump();
    oldTap();
    searchBloc.completeResolution();
    await tester.pump();
    expectChoosePrompt(tester);
    expect(harness.tab.previewTarget.value!.matchedDimensionFacets, isEmpty);
  });

  testWidgets('ספירה לא סופית אינה הוכחה שהתוצאה אינה בעמודים הבאים', (
    tester,
  ) async {
    final searchBloc = _StaticSearchBloc(_searchState());
    final harness = await pumpResults(
      tester,
      showPreviewPane: true,
      providedSearchBloc: searchBloc,
    );
    await singleTap(tester, harness.resultFinder);
    final counting = _searchState(
      results: [_joshua],
    ).copyWith(isCounting: true);
    searchBloc.updateState(counting);
    await tester.pump();
    expect(previewPanel(tester).book?.title, 'בראשית');
    searchBloc.updateState(counting.copyWith(isCounting: false));
    await tester.pump();
    expectChoosePrompt(tester);
  });

  testWidgets('עדכון מספר הקבוצות בלבד מסנכרן תצוגה מאוחדת', (tester) async {
    final searchBloc = _StaticSearchBloc(_searchState());
    final harness = await pumpResults(
      tester,
      showPreviewPane: true,
      providedSearchBloc: searchBloc,
    );
    await singleTap(tester, harness.resultFinder);
    final grouped = _searchState(results: [_joshua]).copyWith(
      totalResults: 10,
      totalGroups: 2,
    );
    searchBloc.updateState(grouped);
    await tester.pump();
    expect(previewPanel(tester).book?.title, 'בראשית');
    searchBloc.updateState(grouped.copyWith(totalGroups: 1));
    await tester.pump();
    expectChoosePrompt(tester);
  });

  testWidgets('הרכבת המסך מחדש שומרת את הראיה מהממדים המקוריים', (
    tester,
  ) async {
    final searchBloc = _StaticSearchBloc(
      _searchState(facets: const ['/', '/author/א']),
    );
    final harness = await pumpResults(
      tester,
      showPreviewPane: true,
      providedSearchBloc: searchBloc,
    );
    await singleTap(tester, harness.resultFinder);
    final target = harness.tab.previewTarget.value;
    searchBloc.updateState(
      _searchState(
        facets: const ['/', '/author/ב'],
        results: [_joshua],
      ).copyWith(totalResults: 2),
    );
    await tester.pump();
    expectChoosePrompt(tester);
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(app);
    await tester.pump();
    expectChoosePrompt(tester);
    expect(harness.tab.previewTarget.value, same(target));
    searchBloc.updateState(
      _searchState(
        facets: const ['/', '/author/א'],
        results: [_joshua],
      ).copyWith(totalResults: 2),
    );
    await tester.pump();
    expect(harness.tab.previewTarget.value, same(target));
    expect(target!.matchedDimensionFacets, ['/author/א']);
    expect(harness.tab.filteredOutPreview.value, isNull);
    await tester.pump();
    expect(previewPanel(tester).book?.title, 'בראשית');
  });

  testWidgets('כשהתצוגה המקדימה כבויה בהגדרה — לחיצה אחת פותחת בעיון', (
    tester,
  ) async {
    final harness = await pumpResults(
      tester,
      showPreviewPane: true,
      searchShowPreview: false,
    );

    await singleTap(tester, harness.resultFinder);

    expect(harness.tab.previewTarget.value, isNull);
    expect(harness.tabsBloc.openedTabs, hasLength(1));
  });

  testWidgets('כשהרכיב מבקש ללא תצוגה מקדימה — לחיצה אחת פותחת בעיון', (
    tester,
  ) async {
    final harness = await pumpResults(tester, showPreviewPane: false);

    await singleTap(tester, harness.resultFinder);

    expect(harness.tab.previewTarget.value, isNull);
    expect(harness.tabsBloc.openedTabs, hasLength(1));
  });

  ValueNotifier<double> layoutWidth(WidgetTester tester, double width) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 900);
    final value = ValueNotifier<double>(width);
    addTearDown(tester.view.reset);
    addTearDown(value.dispose);
    return value;
  }

  for (final appearance in ['light', 'dark', 'white']) {
    for (final width in [320.0, 360.0, 800.0]) {
      testWidgets(
        '6080 כל פעולות הסרגל נגישות ב-$appearance ברוחב $width',
        (tester) async {
          final available = layoutWidth(tester, width);
          final calls = <int>[];
          final seed = appearance == 'white'
              ? AppSeedColors.white
              : AppSeedColors.defaultLight;
          final brightness = appearance == 'dark'
              ? Brightness.dark
              : Brightness.light;
          await pumpResults(
            tester,
            showPreviewPane: true,
            layoutWidth: available,
            theme: AppThemeData.light(
              AppThemeData.createColorScheme(seed, brightness),
              variant: AppThemeVariant.ofSeed(seed),
              compactMenuMode: false,
            ),
            textScaler: const TextScaler.linear(1.3),
            extraTrailingItems: (_) => [
              for (var i = 0; i < 3; i++)
                AppTopBarItem(
                  widget: BarButton.icon(
                    tooltip: 'פעולה $i',
                    icon: Icons.sort,
                    onPressed: () => calls.add(i),
                  ),
                ),
            ],
          );
          await tester.pump(AppTokens.animPanelSlide);
          final layoutBounds = tester.getRect(
            find.byType(SearchResultsLayout),
          );
          final topBar = tester.widget<AppTopBar>(find.byType(AppTopBar));
          expect(topBar.secondaryRow != null, width < 600);
          for (final tooltip in [
            'הסתר תצוגה מקדימה',
            'פעולה 0',
            'פעולה 1',
            'פעולה 2',
          ]) {
            final button = find.byTooltip(tooltip);
            expect(button.hitTestable(), findsOneWidget);
            final bounds = tester.getRect(button);
            expect(bounds.left, greaterThanOrEqualTo(layoutBounds.left));
            expect(bounds.right, lessThanOrEqualTo(layoutBounds.right));
          }
          for (var i = 0; i < 3; i++) {
            await tester.tap(find.byTooltip('פעולה $i'));
            await tester.pump();
          }
          expect(calls, [0, 1, 2]);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final width in [320.0, 360.0, 799.0, 800.0, 1000.0]) {
    testWidgets('6080 לחיצה מציגה preview לפי ההעדפה ברוחב $width', (
      tester,
    ) async {
      final available = layoutWidth(tester, width);
      final harness = await pumpResults(
        tester,
        showPreviewPane: true,
        layoutWidth: available,
      );
      await singleTap(tester, harness.resultFinder);
      expect(harness.tab.previewTarget.value?.filePath, 'id:1');
      expect(previewPane(tester).isOpen, isTrue);
      expect(harness.tabsBloc.openedTabs, isEmpty);
      expect(find.byTooltip('הסתר תצוגה מקדימה'), findsOneWidget);
      // זיהוי הספר יכול להסתיים בפריים האחרון של הניקוז; מודדים לאחר ההחלקה.
      await tester.pump(AppTokens.animPanelSlide);
      final slide = find.ancestor(
        of: find.byType(BookPreviewPanel),
        matching: find.byType(SlideTransition),
      );
      if (slide.evaluate().isNotEmpty) {
        final position = tester.widget<SlideTransition>(slide.first).position;
        expect(position.value, Offset.zero);
        expect(
          position.status,
          isIn([
            AnimationStatus.completed,
            AnimationStatus.dismissed,
          ]),
        );
      }
      final bounds = tester.getRect(find.byType(BookPreviewPanel));
      final region = tester.getRect(find.byType(SearchResultsLayout));
      expect(bounds.left, greaterThanOrEqualTo(region.left - 0.01));
      expect(bounds.right, lessThanOrEqualTo(region.right + 0.01));
      expect(tester.takeException(), isNull);
    });
  }

  for (final width in [360.0, 800.0]) {
    testWidgets('6080 ההעדפה הכבויה פותחת ספר גם ברוחב $width', (
      tester,
    ) async {
      final available = layoutWidth(tester, width);
      final harness = await pumpResults(
        tester,
        showPreviewPane: true,
        searchShowPreview: false,
        layoutWidth: available,
      );
      await singleTap(tester, harness.resultFinder);
      expect(harness.tab.previewTarget.value, isNull);
      expect(harness.tabsBloc.openedTabs, hasLength(1));
      expect(find.byTooltip('הצג תצוגה מקדימה'), findsOneWidget);
    });
  }

  testWidgets('6080 שינוי רוחב וסינון משמרים את יעד התצוגה', (tester) async {
    final available = layoutWidth(tester, 1000);
    final harness = await pumpResults(
      tester,
      showPreviewPane: true,
      layoutWidth: available,
    );
    await singleTap(tester, harness.resultFinder);
    final target = harness.tab.previewTarget.value;
    expect(target, isNotNull);
    // הרוחב הפנימי משתנה גם כשסרגל ניווט ורשימת כרטיסיות תופסים מקום.
    for (final width in [799.0, 360.0, 800.0, 1000.0]) {
      available.value = width;
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(harness.tab.previewTarget.value, same(target));
      expect(previewPane(tester).isOpen, isTrue);
      expect(harness.tabsBloc.openedTabs, isEmpty);
    }
    for (final open in [true, false]) {
      harness.tab.isLeftPaneOpen.value = open;
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(harness.tab.previewTarget.value, same(target));
      expect(previewPane(tester).isOpen, isTrue);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('6080 Escape סוגר שכבה צרה והפתיחה המפורשת פותחת ספר', (
    tester,
  ) async {
    final available = layoutWidth(tester, 360);
    final harness = await pumpResults(
      tester,
      showPreviewPane: true,
      layoutWidth: available,
    );
    await singleTap(tester, harness.resultFinder);
    expect(previewPane(tester).isOpen, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 400));
    expect(harness.tab.previewTarget.value, isNull);
    expect(harness.tabsBloc.openedTabs, isEmpty);

    await singleTap(tester, harness.resultFinder);
    previewPanel(tester).onOpenInReader!(0);
    await finishPreview(tester);
    expect(harness.tabsBloc.openedTabs, hasLength(1));
  });

  for (final appearance in ['light', 'dark', 'white']) {
    testWidgets('6080 תצוגה צרה ב־$appearance עם RTL וטקסט מוגדל', (
      tester,
    ) async {
      final available = layoutWidth(tester, 360);
      final scheme = AppThemeData.createColorScheme(
        appearance == 'white'
            ? AppSeedColors.white
            : AppSeedColors.defaultLight,
        appearance == 'dark' ? Brightness.dark : Brightness.light,
      );
      final harness = await pumpResults(
        tester,
        showPreviewPane: true,
        layoutWidth: available,
        theme: AppThemeData.light(
          scheme,
          compactMenuMode: false,
          variant: appearance == 'white'
              ? AppThemeVariant.white
              : AppThemeVariant.standard,
        ),
        textScaler: const TextScaler.linear(1.3),
      );
      await singleTap(tester, harness.resultFinder);
      expect(previewPane(tester).isOpen, isTrue);
      expect(harness.tabsBloc.openedTabs, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }
}

SearchState _searchState({
  String query = 'תדע זרעך',
  List<String> facets = const ['/'],
  List<SearchResult>? results,
}) => SearchState(
  searchQuery: query,
  configuration: SearchConfiguration(currentFacets: facets),
  totalResults: 1,
  results:
      results ??
      [
        SearchResult(
          id: BigInt.one,
          title: 'בראשית',
          reference: 'בראשית, פרק טו',
          text: 'ידע תדע כי־גר יהיה זרעך',
          segment: BigInt.from(389),
          isPdf: false,
          filePath: 'id:1',
          mergedCount: 1,
          merged: const [],
          textStatus: TextStatus.ok,
          continuesToNextLine: false,
        ),
      ],
);

final _joshua = SearchResult(
  id: BigInt.two,
  title: 'יהושע',
  reference: 'יהושע, פרק כד',
  text: 'ויתן לו את הזרע',
  segment: BigInt.from(650),
  isPdf: false,
  filePath: 'id:2',
  mergedCount: 1,
  merged: const [],
  textStatus: TextStatus.ok,
  continuesToNextLine: false,
);

class _StaticSearchBloc extends SearchBloc {
  _StaticSearchBloc(SearchState initialSearchState) {
    emit(initialSearchState);
  }

  void updateState(SearchState state) => emit(state);

  @override
  void add(SearchEvent event) {}
}

class _DeferredResolutionSearchBloc extends _StaticSearchBloc {
  _DeferredResolutionSearchBloc(super.initialSearchState);

  final Completer<IndexedBookResolution> _resolution = Completer();

  int resolutionRequests = 0;

  void completeResolution() => _resolution.complete(
    (book: TextBook(id: 1, title: 'בראשית'), isStale: false),
  );

  @override
  Future<IndexedBookResolution> resolveBookForIndexedPath(
    String indexedFilePath, {
    required String indexedTitle,
  }) {
    resolutionRequests++;
    return _resolution.future;
  }
}

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _RecordingTabsBloc extends Bloc<TabsEvent, TabsState>
    implements TabsBloc {
  _RecordingTabsBloc() : super(TabsState.initial()) {
    on<TabsEvent>((event, emit) {
      if (event is OpenOrFocusTab) {
        openedTabs.add(event.tab);
      }
    });
  }

  final List<Object> openedTabs = [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
