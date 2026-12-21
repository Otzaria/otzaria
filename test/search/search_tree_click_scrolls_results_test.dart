import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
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
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/bloc/search_state.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/view/tantivy_full_text_search.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart'
    show MergedSibling, SearchResult, TextStatus;

import '../test_helpers/memory_cache_provider.dart';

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

/// bloc אמיתי שרק מתעד אירועים (בלי מנוע): התוצאות מפורסמות ידנית.
class _SearchBloc extends SearchBloc {
  _SearchBloc(SearchState state) {
    emit(state);
  }

  final events = <SearchEvent>[];

  /// הרצת החיפוש הנוכחית; [publishRun] מדמה הרצה חדשה.
  int run = 0;

  @override
  int get searchRunId => run;

  void publish(SearchState state) => emit(state);

  void publishRun(SearchState state) {
    run++;
    emit(state);
  }

  @override
  void add(SearchEvent event) {
    events.add(event);
  }
}

SearchResult _result(
  int segment, {
  required int bookId,
  required String title,
  List<MergedSibling> merged = const [],
}) => SearchResult(
  id: BigInt.from(segment),
  title: title,
  reference: '$title, קטע $segment',
  text: 'ידע תדע כי גר יהיה זרעך בארץ לא להם',
  segment: BigInt.from(segment),
  isPdf: false,
  filePath: 'id:$bookId',
  mergedCount: merged.length + 1,
  merged: merged,
  textStatus: TextStatus.ok,
  continuesToNextLine: false,
);

/// 30 תוצאות בבראשית (תנ"ך) ואחריהן 5 בברכות (משנה).
final _genesis = [
  for (var i = 1; i <= 30; i++) _result(i, bookId: 1, title: 'בראשית'),
];
final _berakhot = [
  for (var i = 31; i <= 35; i++) _result(i, bookId: 2, title: 'ברכות'),
];

const _counts = {
  '/': 35,
  '/תנ"ך': 30,
  '/תנ"ך/id:1': 30,
  '/משנה': 5,
  '/משנה/id:2': 5,
};

Library _library({bool withMishna = true}) {
  Category category(String title, Book book) => Category(
    title: title,
    description: '',
    shortDescription: '',
    order: 1,
    subCategories: const [],
    books: [book],
    parent: null,
  );
  final tanach = category(
    'תנ"ך',
    TextBook(id: 1, title: 'בראשית', categoryPath: '/תנ"ך'),
  );
  final mishna = category(
    'משנה',
    TextBook(id: 2, title: 'ברכות', categoryPath: '/משנה'),
  );
  final library = Library(categories: [tanach, if (withMishna) mishna]);
  tanach.parent = library;
  mishna.parent = library;
  return library;
}

/// הודעת הכישלון: ההתנהגות כאן היא החלטת צוות, לא פרט מימוש.
const _decision =
    'החלטת צוות (#7625, PR #7737): לחיצה על קטגוריה בעץ תוצאות החיפוש '
    'גוללת אליה ולא מסננת (סינון = Ctrl+לחיצה). אם זה נכשל, זה שינוי של '
    'ההחלטה ולא תיקון באג: לדון בצוות לפני שמשנים את הבדיקה.';

/// issue #7625: לחיצה על קטגוריה בעץ הניווט של תוצאות החיפוש גוללת אליה
/// את התוצאות, בלי לשנות את הסינון.
void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  Future<_SearchBloc> pumpSearch(
    WidgetTester tester,
    SearchState state,
  ) async {
    final library = _library();
    final data = DataRepository.instance;
    final previousLibrary = data.cachedLibraryFutureForTesting;
    data.library = Future.value(library);

    final searchBloc = _SearchBloc(state);
    final settingsBloc = _MockSettingsBloc();
    final tabsBloc = _MockTabsBloc();
    final navigationBloc = _MockNavigationBloc();
    final indexingBloc = _MockIndexingBloc();
    final libraryBloc = _MockLibraryBloc();
    final tab = SearchingTab('חיפוש', '', searchBloc: searchBloc);
    tab.isLeftPaneOpen.value = true;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 700);

    whenListen(
      settingsBloc,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial(),
    );
    whenListen(
      tabsBloc,
      const Stream<TabsState>.empty(),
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
      initialState: LibraryState(library: library, isLoading: false),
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
      if (previousLibrary == null) {
        data.invalidateLibraryCache();
      } else {
        data.library = previousLibrary;
      }
    });

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SearchBloc>.value(value: searchBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<NavigationBloc>.value(value: navigationBloc),
            BlocProvider<IndexingBloc>.value(value: indexingBloc),
            BlocProvider<LibraryBloc>.value(value: libraryBloc),
          ],
          child: Scaffold(body: TantivyFullTextSearch(tab: tab)),
        ),
      ),
    );
    await _settle(tester);
    return searchBloc;
  }

  Finder treeRow(String title) => find.descendant(
    of: find.byType(NavTreeTile),
    matching: find.text(title),
  );

  Finder card(int segment) =>
      find.textContaining(', קטע $segment').hitTestable();

  testWidgets('לחיצה על קטגוריה גוללת לתוצאה הראשונה שלה ולא מסננת', (
    tester,
  ) async {
    final bloc = await pumpSearch(
      tester,
      SearchState(
        searchQuery: 'תדע',
        totalResults: 35,
        facetCounts: _counts,
        results: [..._genesis, ..._berakhot],
      ),
    );
    expect(card(31), findsNothing, reason: 'ברכות מתחת לחלון לפני הלחיצה');

    await tester.tap(treeRow('משנה'));
    await _settle(tester);

    expect(bloc.events.whereType<SetFacet>(), isEmpty, reason: _decision);
    expect(bloc.state.currentFacets, ['/'], reason: _decision);
    expect(bloc.state.results, hasLength(35));
    expect(card(31), findsOneWidget, reason: _decision);
  });

  testWidgets('קטגוריה שתוצאותיה עוד לא נטענו: נטען המשך ואז נגלל אליה', (
    tester,
  ) async {
    final bloc = await pumpSearch(
      tester,
      SearchState(
        searchQuery: 'תדע',
        totalResults: 35,
        facetCounts: _counts,
        results: _genesis,
      ),
    );

    await tester.tap(treeRow('משנה'));
    await _settle(tester);
    expect(bloc.events.whereType<SetFacet>(), isEmpty, reason: _decision);
    expect(bloc.events.whereType<LoadMoreResults>(), isNotEmpty);

    bloc.publish(bloc.state.copyWith(results: [..._genesis, ..._berakhot]));
    await _settle(tester);

    expect(bloc.state.currentFacets, ['/']);
    expect(card(31), findsOneWidget);
  });

  testWidgets('עמוד המשך שנכשל עוצר את ההמתנה ולא מבקש שוב בלי סוף', (
    tester,
  ) async {
    final bloc = await pumpSearch(
      tester,
      SearchState(
        searchQuery: 'תדע',
        totalResults: 35,
        facetCounts: _counts,
        results: _genesis,
      ),
    );

    await tester.tap(treeRow('משנה'));
    await _settle(tester);
    expect(bloc.events.whereType<LoadMoreResults>(), hasLength(1));

    // כישלון או ביטול: isLoading חוזר ל-false והתוצאות לא השתנו.
    bloc.publish(bloc.state.copyWith(isLoading: true));
    await _settle(tester);
    bloc.publish(bloc.state.copyWith(isLoading: false));
    await _settle(tester);

    expect(bloc.events.whereType<LoadMoreResults>(), hasLength(1));
    expect(bloc.events.whereType<SetFacet>(), isEmpty);
  });

  // סקירת PR #7737: בקשה מהרצה קודמת אינה גוללת ברשימה חדשה ואינה מבטלת
  // את הבקשה האחרונה לאותה קטגוריה.
  testWidgets('A→B→A עם החלפת קטלוג: הבקשה הישנה אינה מבטלת את האחרונה', (
    tester,
  ) async {
    final runA = SearchState(
      searchQuery: 'תדע',
      totalResults: 35,
      facetCounts: _counts,
      results: [..._genesis, ..._berakhot],
    );
    final bloc = await pumpSearch(tester, runA);
    final data = DataRepository.instance;
    final oldCatalog = Completer<Library>();
    data.library = oldCatalog.future;
    await tester.tap(treeRow('משנה'));
    await _settle(tester);

    bloc.publishRun(
      SearchState(
        searchQuery: 'גר',
        totalResults: 30,
        facetCounts: const {'/': 30, '/תנ"ך': 30, '/תנ"ך/id:1': 30},
        results: _genesis,
      ),
    );
    await _settle(tester);
    bloc.publishRun(runA.copyWith(results: [..._genesis, ..._berakhot]));
    await _settle(tester);
    final newCatalog = Completer<Library>();
    data.library = newCatalog.future;
    await tester.tap(treeRow('משנה'));
    await _settle(tester);

    // הקטלוג הישן (בלי ברכות במשנה) מגיע ראשון, ואחריו החדש.
    oldCatalog.complete(_library(withMishna: false));
    await _settle(tester);
    newCatalog.complete(_library());
    await _settle(tester);
    await _settle(tester);

    expect(bloc.events.whereType<SetFacet>(), isEmpty, reason: _decision);
    expect(card(31), findsOneWidget);
  });

  testWidgets('הרצה חוזרת של אותו ביטוי עם שלילה: הבקשה הקודמת אינה גוללת', (
    tester,
  ) async {
    final bloc = await pumpSearch(
      tester,
      SearchState(
        searchQuery: 'תדע',
        totalResults: 35,
        facetCounts: _counts,
        results: _genesis,
      ),
    );
    await tester.tap(treeRow('משנה'));
    await _settle(tester);
    expect(bloc.events.whereType<LoadMoreResults>(), hasLength(1));

    // אותו ביטוי עם ביטוי שלילי: הרצה חדשה, ובה ברכות כבר בעמוד הראשון.
    bloc.publishRun(
      SearchState(
        searchQuery: 'תדע',
        negativeQuery: 'זרעך',
        totalResults: 35,
        facetCounts: _counts,
        results: [..._genesis, ..._berakhot],
      ),
    );
    await _settle(tester);

    expect(card(31), findsNothing, reason: 'הבקשה שייכת להרצה הקודמת');
    expect(card(1), findsOneWidget);
  });

  testWidgets(
    'איחוד טקסט זהה: גלילה לכרטיס שאחד המופעים המאוחדים בו בקטגוריה',
    (
      tester,
    ) async {
      // הנציג בבראשית, ואחד המופעים המאוחדים בו בברכות (משנה).
      final grouped = [
        for (var i = 1; i < 30; i++) _result(i, bookId: 1, title: 'בראשית'),
        _result(
          30,
          bookId: 1,
          title: 'בראשית',
          merged: [
            MergedSibling(
              title: 'ברכות',
              reference: 'ברכות, קטע 77',
              id: BigInt.from(77),
              segment: BigInt.from(77),
              isPdf: false,
              filePath: 'id:2',
            ),
          ],
        ),
      ];
      final bloc = await pumpSearch(
        tester,
        SearchState(
          searchQuery: 'תדע',
          totalResults: 31,
          totalGroups: 30,
          facetCounts: const {
            '/': 31,
            '/תנ"ך': 30,
            '/תנ"ך/id:1': 30,
            '/משנה': 1,
            '/משנה/id:2': 1,
          },
          results: grouped,
          configuration: const SearchConfiguration(
            resultGrouping: ResultGroupingMode.identicalText,
          ),
        ),
      );
      expect(card(30), findsNothing, reason: 'הכרטיס מתחת לחלון לפני הלחיצה');

      await tester.tap(treeRow('משנה'));
      await _settle(tester);

      expect(bloc.events.whereType<SetFacet>(), isEmpty, reason: _decision);
      expect(bloc.events.whereType<LoadMoreResults>(), isEmpty);
      expect(card(30), findsOneWidget);
    },
  );

  testWidgets('קטגוריה מחוץ לסינון הפעיל עדיין מסננת אליה כמו קודם', (
    tester,
  ) async {
    final bloc = await pumpSearch(
      tester,
      SearchState(
        searchQuery: 'תדע',
        totalResults: 30,
        facetCounts: _counts,
        results: _genesis,
        configuration: const SearchConfiguration(currentFacets: ['/תנ"ך']),
      ),
    );

    await tester.tap(treeRow('משנה'));
    await tester.pump();

    expect(
      bloc.events.whereType<SetFacet>().map((event) => event.facet),
      ['/משנה'],
    );
  });
}

/// כמה פריימים מוגבלים: מחוון טעינה אינו נעצר, ו-pumpAndSettle היה נתקע.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}
