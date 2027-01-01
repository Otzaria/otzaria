import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/view/search_navigation_tree.dart';
import 'package:otzaria/semantic_search/view/widgets/semantic_facet_filtering.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';

class _MockLibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

/// #7948: בחיפוש החכם הספירה בעץ היא רק מתוך 30 התוצאות שמוצגות, ולחיצה
/// על קטגוריה מריצה חיפוש חדש עם 30 תוצאות משלה, ולכן "מדרש (1)" הופך
/// ל-30. הוחלט (אפשרות א) שבחיפוש החכם העץ לא מציג מספרים; בחיפוש הרגיל
/// המספרים נשארים.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Category makeCategory(String title, {List<Book> books = const []}) =>
      Category(
        title: title,
        description: '',
        shortDescription: '',
        order: 1,
        subCategories: const [],
        books: books,
        parent: null,
      );

  Library makeLibrary() {
    final tanach = makeCategory(
      'תנ"ך',
      books: [TextBook(id: 7, title: 'תהילים', categoryPath: '/תנ"ך')],
    );
    final library = Library(categories: [tanach, makeCategory('משנה')]);
    for (final cat in library.subCategories) {
      cat.parent = library;
    }
    return library;
  }

  const counts = {'/': 5, '/תנ"ך': 5, '/תנ"ך/id:7': 5};

  late StreamController<LibraryState> libraryStates;
  late LibraryState libraryState;

  setUp(() {
    libraryStates = StreamController<LibraryState>.broadcast();
    libraryState = LibraryState(library: makeLibrary());
  });

  tearDown(() => libraryStates.close());

  LibraryBloc libraryBloc() {
    final bloc = _MockLibraryBloc();
    whenListen(bloc, libraryStates.stream, initialState: libraryState);
    return bloc;
  }

  List<int?> shownCounts(WidgetTester tester) => tester
      .widgetList<NavTreeTile>(find.byType(NavTreeTile))
      .map((tile) => tile.count)
      .toList();

  testWidgets('עץ החיפוש החכם אינו מציג את מספר התוצאות (issue #7948)', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BlocProvider<LibraryBloc>.value(
            value: libraryBloc(),
            child: SemanticFacetFiltering(
              facetCounts: counts,
              selectedFacets: const ['/'],
              isLoading: false,
              hasResults: true,
              onSetFacet: (_) {},
              onToggleFacet: (_) {},
              onClearAll: () {},
              onToggleDimension: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // הקטגוריה עם התוצאות מוצגת, אבל בלי מספר.
    expect(find.text('תנ"ך'), findsOneWidget);
    expect(shownCounts(tester), isNotEmpty);
    expect(shownCounts(tester), everyElement(isNull));
    expect(find.text('5'), findsNothing);
  });

  testWidgets('בעץ החיפוש הרגיל המספרים נשארים', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SearchNavigationTree(
            library: libraryState.library!,
            facetCounts: counts,
            selectedFacets: const ['/'],
            expansion: const {'/תנ"ך': true},
            filterQuery: '',
            isLoading: false,
            hasResults: true,
            onSetFacet: (_) {},
            onToggleFacet: (_) {},
            onToggleExpand: (_, _) {},
            onClearAll: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(shownCounts(tester), contains(5));
  });
}
