import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/view/book_preview_panel.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/bloc/search_state.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/view/search_results_layout.dart';
import 'package:otzaria/search/view/tantivy_search_results.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/widgets/layout/adaptive_side_pane.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import '../test_helpers/memory_cache_provider.dart';

/// issue #6080: כשאזור התוצאות צר מ-800 (למשל רשימת כרטיסיות וחלונית ניווט
/// פתוחות במסך רחב) והתצוגה המקדימה מופעלת, לחיצה על תוצאה פותחת תצוגה
/// מקדימה — כשכבה כשאין מקום לצד התוצאות — ולא את הספר כולו.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() {
    final library = Library(categories: const []);
    library.books.add(TextBook(id: 1, title: 'בראשית'));
    DataRepository.instance.library = Future.value(library);
  });

  Future<({SearchingTab tab, _RecordingTabsBloc tabsBloc})> pumpLayout(
    WidgetTester tester, {
    required double width,
    bool searchShowPreview = true,
    double textScale = 1,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 700);
    final searchBloc = _StaticSearchBloc(_searchState());
    final settingsBloc = _MockSettingsBloc();
    whenListen(
      settingsBloc,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial().copyWith(
        searchShowPreview: searchShowPreview,
      ),
    );
    final tabsBloc = _RecordingTabsBloc();
    final tab = SearchingTab('חיפוש', 'תדע זרעך', searchBloc: searchBloc);
    tab.isLeftPaneOpen.value = false;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tab.dispose();
      await searchBloc.close();
      await settingsBloc.close();
      await tabsBloc.close();
    });

    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => Directionality(
          textDirection: TextDirection.rtl,
          child: MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
        ),
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SearchBloc>.value(value: searchBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
          ],
          child: Scaffold(
            body: SearchResultsLayout(
              tab: tab,
              hasQuery: true,
              onEditSearch: () {},
              countsBuilder: (context, collapsed) => const Text('1 תוצאות'),
              // כמו במסך החיפוש האמיתי (tantivy_full_text_search.dart).
              resultsBuilder: (showPreviewPane) => TantivySearchResults(
                tab: tab,
                showPreviewPane: showPreviewPane,
              ),
              facetPane: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return (tab: tab, tabsBloc: tabsBloc);
  }

  final resultFinder = find.text('בראשית, פרק טו').first;

  /// לחיצה אחת + המתנה לחלוף חלון הלחיצה הכפולה ולפתרון הספר.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> singleTap(WidgetTester tester) async {
    await tester.tap(resultFinder, warnIfMissed: false);
    await settle(tester);
  }

  AdaptiveSidePane previewPane(WidgetTester tester) => tester.widget(
    find.descendant(
      of: find.byType(TantivySearchResults),
      matching: find.byType(AdaptiveSidePane),
    ),
  );

  for (final width in const [220.0, 320.0, 360.0, 799.0, 800.0, 1200.0]) {
    testWidgets('ברוחב $width לחיצה מציגה תצוגה מקדימה ולא פותחת ספר', (
      tester,
    ) async {
      final harness = await pumpLayout(tester, width: width);

      await singleTap(tester);

      expect(harness.tab.previewTarget.value?.segment, 389);
      expect(harness.tabsBloc.openedTabs, isEmpty);
      expect(previewPane(tester).isOpen, isTrue);
      expect(find.byType(BookPreviewPanel), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final width in const [360.0, 799.0, 1200.0]) {
    testWidgets('ברוחב $width כשהתצוגה המקדימה כבויה לחיצה פותחת את הספר', (
      tester,
    ) async {
      final harness = await pumpLayout(
        tester,
        width: width,
        searchShowPreview: false,
      );

      await singleTap(tester);

      expect(harness.tab.previewTarget.value, isNull);
      expect(harness.tabsBloc.openedTabs, hasLength(1));
    });
  }

  for (final width in const [220.0, 360.0]) {
    testWidgets('ברוחב $width התצוגה צפה מעל התוצאות ו-Escape חוזר אליהן', (
      tester,
    ) async {
      final harness = await pumpLayout(tester, width: width, textScale: 1.3);

      await singleTap(tester);
      expect(previewPane(tester).isOpen, isTrue);
      // אין מקום לצד התוצאות — החלונית צפה מעליהן עם הצללה.
      expect(
        tester.getSize(find.byType(BookPreviewPanel)).width,
        lessThanOrEqualTo(width),
      );
      expect(tester.takeException(), isNull);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);

      expect(harness.tab.previewTarget.value, isNull);
      expect(harness.tabsBloc.openedTabs, isEmpty);
      final focused = FocusManager.instance.primaryFocus?.context;
      expect(focused, isNotNull);
      expect(
        find.descendant(
          of: find.byType(TantivySearchResults),
          matching: find.byWidget(focused!.widget),
        ),
        findsWidgets,
        reason: 'הפוקוס חוזר לרשימת התוצאות',
      );
    });
  }

  testWidgets('שינוי רוחב אחרי בחירת תוצאה שומר את התצוגה ואת ההעדפה', (
    tester,
  ) async {
    final harness = await pumpLayout(tester, width: 1200);
    await singleTap(tester);
    expect(previewPane(tester).isOpen, isTrue);

    for (final width in const [799.0, 360.0, 1200.0]) {
      tester.view.physicalSize = Size(width, 700);
      await settle(tester);
      expect(harness.tab.previewTarget.value?.segment, 389);
      expect(previewPane(tester).isOpen, isTrue, reason: 'רוחב $width');
      expect(tester.takeException(), isNull);
    }
    expect(harness.tabsBloc.openedTabs, isEmpty);
  });
}

SearchState _searchState() => SearchState(
  searchQuery: 'תדע זרעך',
  configuration: const SearchConfiguration(currentFacets: ['/']),
  totalResults: 1,
  results: [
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

class _StaticSearchBloc extends SearchBloc {
  _StaticSearchBloc(SearchState initialSearchState) {
    emit(initialSearchState);
  }

  @override
  void add(SearchEvent event) {}
}

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  @override
  void add(SettingsEvent event) {}
}

class _RecordingTabsBloc extends Bloc<TabsEvent, TabsState>
    implements TabsBloc {
  _RecordingTabsBloc() : super(TabsState.initial()) {
    on<TabsEvent>((event, emit) {
      if (event is OpenOrFocusTab) openedTabs.add(event.tab);
    });
  }

  final List<Object> openedTabs = [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
