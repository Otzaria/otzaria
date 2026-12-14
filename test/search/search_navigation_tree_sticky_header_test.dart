import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/search/view/search_navigation_tree.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria/widgets/navigation/nav_tree_collapse_all_button.dart';

/// כותרת עץ תוצאות החיפוש (עם "הרחב הכל"/"כווץ הכל") נשארת גלויה גם אחרי
/// גלילת השורות (issue #6818).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const bookCount = 300;

  late Category folder;
  late Library library;
  late Map<String, int> facetCounts;

  setUp(() {
    folder = Category(
      title: 'תיקייה',
      description: '',
      shortDescription: '',
      order: 1,
      subCategories: const [],
      books: [
        for (var i = 0; i < bookCount; i++)
          TextBook(id: i + 1, title: 'ספר $i', order: i),
      ],
      parent: null,
    );
    library = Library(categories: [folder]);
    folder.parent = library;
    final folderFacet = FacetHelper.categoryFacet(folder);
    facetCounts = {
      library.path: bookCount,
      folderFacet: bookCount,
      for (final book in folder.books)
        FacetHelper.buildBookFacet(folderFacet, book): 1,
    };
  });

  testWidgets('אחרי גלילה לסוף העץ כפתור "כווץ הכל" עדיין גלוי ופועל '
      '(issue #6818)', (tester) async {
    final toggled = <(String, bool)>[];
    final folderFacet = FacetHelper.categoryFacet(folder);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 600,
            child: SearchNavigationTree(
              library: library,
              facetCounts: facetCounts,
              selectedFacets: const [],
              expansion: {folderFacet: true},
              filterQuery: '',
              isLoading: false,
              hasResults: true,
              onSetFacet: (_) {},
              onToggleFacet: (_) {},
              onToggleExpand: (path, isExpanded) =>
                  toggled.add((path, isExpanded)),
              onClearAll: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(NavTreeHeader), findsOneWidget);

    final position = tester
        .state<ScrollableState>(find.byType(Scrollable))
        .position;
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();

    // השורות הראשונות כבר נגללו החוצה...
    expect(find.text('ספר 0'), findsNothing);
    expect(find.text('ספר ${bookCount - 1}'), findsOneWidget);
    // ...והכותרת עם הכפתור נשארה במקומה.
    expect(find.byType(NavTreeHeader), findsOneWidget);
    final button = find.byType(NavTreeCollapseAllButton);
    expect(button, findsOneWidget);
    expect(tester.getTopLeft(find.byType(NavTreeHeader)).dy, lessThan(20));

    await tester.tap(button);
    await tester.pump();
    expect(toggled, [(folderFacet, true)]);
  });
}
