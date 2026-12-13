import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/bloc/search_state.dart';
import 'package:otzaria/search/models/search_query_snapshot.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/search/view/full_text_facet_filtering.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';

class _MockLibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

class _MockSearchBloc extends MockBloc<SearchEvent, SearchState>
    implements SearchBloc {}

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

/// תיקיית "הערות אישיות" בעץ הסינון: מוצגת לפי הספירה שמדור ההערות מפרסם.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Library makeLibrary(String categoryTitle) {
    final tanach = Category(
      title: categoryTitle,
      description: '',
      shortDescription: '',
      order: 1,
      subCategories: [],
      books: [],
      parent: null,
    );
    final library = Library(categories: [tanach]);
    tanach.parent = library;
    return library;
  }

  late _MockSearchBloc searchBloc;
  late _MockLibraryBloc libraryBloc;
  late _MockSettingsBloc settingsBloc;
  late StreamController<SearchState> searchStates;
  late SearchingTab tab;

  void setUpBlocs({
    List<String> currentFacets = const ['/'],
    String query = 'ניגונים',
    bool showNotes = true,
    String categoryTitle = 'תנ"ך',
  }) {
    searchStates = StreamController<SearchState>.broadcast();
    searchBloc = _MockSearchBloc();
    const configuration = SearchConfiguration();
    whenListen(
      searchBloc,
      searchStates.stream,
      initialState: SearchState(
        searchQuery: query,
        facetCounts: {'/': 4, '/$categoryTitle': 4},
        configuration: SearchConfiguration(currentFacets: currentFacets),
        executedQuery: SearchQuerySnapshot(
          query: query,
          configuration: configuration,
        ),
      ),
    );

    libraryBloc = _MockLibraryBloc();
    whenListen(
      libraryBloc,
      const Stream<LibraryState>.empty(),
      initialState: LibraryState(
        library: makeLibrary(categoryTitle),
        isLoading: false,
        currentCategory: null,
      ),
    );

    settingsBloc = _MockSettingsBloc();
    whenListen(
      settingsBloc,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial().copyWith(
        showPersonalNotesInSearch: showNotes,
      ),
    );
  }

  setUpAll(() => registerFallbackValue(SetFacet('/')));

  setUp(() {
    tab = SearchingTab('חיפוש', null);
  });

  tearDown(() async {
    tab.dispose();
    await searchStates.close();
    await searchBloc.close();
    await libraryBloc.close();
    await settingsBloc.close();
  });

  Future<void> pumpPanel(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MultiBlocProvider(
            providers: [
              BlocProvider<SearchBloc>.value(value: searchBloc),
              BlocProvider<LibraryBloc>.value(value: libraryBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: SizedBox(
              width: 320,
              height: 600,
              child: SearchFacetFiltering(tab: tab),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Finder notesTile() => find.ancestor(
    of: find.text('הערות אישיות'),
    matching: find.byType(NavTreeTile),
  );

  testWidgets('הערות שנמצאו מוצגות כתיקייה בעץ עם הספירה שלהן', (
    tester,
  ) async {
    setUpBlocs();
    await pumpPanel(tester);
    expect(find.text('הערות אישיות'), findsNothing);

    tab.personalNotesCount.value = (
      snapshot: searchBloc.state.executedQuery!,
      total: 3,
    );
    await tester.pump();

    expect(notesTile(), findsOneWidget);
    expect(
      find.descendant(of: notesTile(), matching: find.text('(3)')),
      findsOneWidget,
    );
  });

  testWidgets('בלי הערות תואמות התיקייה אינה מוצגת', (tester) async {
    setUpBlocs();
    await pumpPanel(tester);
    tab.personalNotesCount.value = (
      snapshot: searchBloc.state.executedQuery!,
      total: 0,
    );
    await tester.pump();

    expect(find.text('הערות אישיות'), findsNothing);
  });

  testWidgets('תיקייה נבחרת נשארת בעץ גם בספירה 0, כדי שאפשר יהיה לבטל', (
    tester,
  ) async {
    setUpBlocs(currentFacets: const [FacetHelper.personalNotesFacet]);
    await pumpPanel(tester);
    tab.personalNotesCount.value = (
      snapshot: searchBloc.state.executedQuery!,
      total: 0,
    );
    await tester.pump();

    expect(find.text('הערות אישיות'), findsOneWidget);
  });

  testWidgets('לחיצה על התיקייה בוחרת את ה-facet שלה', (tester) async {
    setUpBlocs();
    await pumpPanel(tester);
    tab.personalNotesCount.value = (
      snapshot: searchBloc.state.executedQuery!,
      total: 2,
    );
    await tester.pump();

    await tester.tap(find.text('הערות אישיות'));
    await tester.pump();

    verify(
      () => searchBloc.add(
        any(
          that: isA<SetFacet>().having(
            (event) => event.facet,
            'facet',
            FacetHelper.personalNotesFacet,
          ),
        ),
      ),
    ).called(1);
  });

  testWidgets('כשהצגת ההערות בתוצאות כבויה התיקייה אינה מוצגת', (
    tester,
  ) async {
    setUpBlocs(showNotes: false);
    await pumpPanel(tester);
    tab.personalNotesCount.value = (
      snapshot: searchBloc.state.executedQuery!,
      total: 5,
    );
    await tester.pump();

    expect(find.text('הערות אישיות'), findsNothing);
  });

  testWidgets('תיקיית הערות אישיות נבדלת מתיקיית ספרייה באותו השם', (
    tester,
  ) async {
    setUpBlocs(categoryTitle: 'הערות אישיות');
    await pumpPanel(tester);
    tab.personalNotesCount.value = (
      snapshot: searchBloc.state.executedQuery!,
      total: 3,
    );
    await tester.pump();

    await tester.tap(
      find.ancestor(of: find.text('(4)'), matching: notesTile()),
    );
    await tester.tap(
      find.ancestor(of: find.text('(3)'), matching: notesTile()),
    );

    final picks = verify(
      () => searchBloc.add(captureAny(that: isA<SetFacet>())),
    ).captured.cast<SetFacet>().map((event) => event.facet).toList();
    expect(picks, ['/הערות אישיות', FacetHelper.personalNotesFacet]);
    expect(picks.toSet(), hasLength(2));
  });

  testWidgets('כשהצגת ההערות כבויה גם תיקייה נבחרת מוסתרת', (tester) async {
    setUpBlocs(
      currentFacets: const [FacetHelper.personalNotesFacet],
      showNotes: false,
    );
    await pumpPanel(tester);

    expect(notesTile(), findsNothing);
  });

  testWidgets('חיפוש חדש אינו מציג ספירה של החיפוש הקודם', (tester) async {
    setUpBlocs();
    await pumpPanel(tester);
    tab.personalNotesCount.value = (
      snapshot: searchBloc.state.executedQuery!,
      total: 3,
    );
    await tester.pump();
    expect(notesTile(), findsOneWidget);

    searchStates.add(
      searchBloc.state.copyWith(
        searchQuery: 'שאילתה אחרת',
        executedQuery: SearchQuerySnapshot(
          query: 'שאילתה אחרת',
          configuration: searchBloc.state.configuration,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(searchBloc.state.executedQuery?.query, 'שאילתה אחרת');
    expect(notesTile(), findsNothing);
  });

  testWidgets('בלי טקסט חיפוש ספירה ישנה אינה מציגה תיקייה', (tester) async {
    setUpBlocs(query: '');
    await pumpPanel(tester);
    tab.personalNotesCount.value = (
      snapshot: SearchQuerySnapshot(
        query: 'ניגונים',
        configuration: const SearchConfiguration(),
      ),
      total: 5,
    );
    await tester.pump();

    expect(find.text('הערות אישיות'), findsNothing);
  });
}
