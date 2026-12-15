import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/search/view/search_navigation_tree.dart';
import 'package:otzaria/text_book/utils/toc_section_range.dart';

/// סינון החיפוש החכם לפי כותרת מתוכן העניינים של ספר שנבחר (#2445).
void main() {
  final root = TocEntry(text: 'ספר', index: 0, level: 1);
  final first = TocEntry(text: 'פרק ראשון', index: 1, level: 2, parent: root);
  final child = TocEntry(text: 'סעיף', index: 3, level: 3, parent: first);
  final second = TocEntry(text: 'פרק שני', index: 5, level: 2, parent: root);
  root.children = [first, second];
  first.children = [child];
  final toc = [root];

  group('tocHeadingLineRange', () {
    test('כותרת כוללת את תתי הכותרות עד הפרק הבא (סוף לא כלול)', () {
      expect(tocHeadingLineRange(toc, first), (start: 1, end: 5));
    });

    test('כותרת משנה נעצרת בכותרת הבאה ברמה שלה או גבוהה ממנה', () {
      expect(tocHeadingLineRange(toc, child), (start: 3, end: 5));
    });

    test('הפרק האחרון נמשך עד סוף הספר', () {
      expect(tocHeadingLineRange(toc, second), (start: 5, end: null));
    });
  });

  group('עץ הסינון — כותרות של ספר יחיד שנבחר', () {
    final book = TextBook(id: 7, title: 'משנה ברורה', categoryPath: 'הלכה');
    final category = Category(
      title: 'הלכה',
      description: '',
      shortDescription: '',
      order: 1,
      subCategories: const [],
      books: [book],
      parent: null,
    );
    final library = Library(categories: [category]);
    category.parent = library;
    final bookFacet = FacetHelper.buildBookFacet(
      FacetHelper.categoryFacet(category),
      book,
    );

    Future<void> pump(
      WidgetTester tester, {
      required Set<String> selected,
      int? selectedHeadingLine,
      Map<String, bool> expansion = const {},
      List<(String, TocEntry?)>? picked,
    }) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 320,
            height: 600,
            child: SearchNavigationTree(
              library: library,
              facetCounts: {'/': 4, '/הלכה': 4, bookFacet: 4},
              selectedFacets: selected,
              expansion: expansion,
              filterQuery: '',
              isLoading: false,
              hasResults: true,
              onSetFacet: (_) {},
              onToggleFacet: (_) {},
              onToggleExpand: (_, _) {},
              onClearAll: () {},
              bookHeadings: (b) => identical(b, book) ? toc : null,
              selectedHeadingLine: selectedHeadingLine,
              onSelectHeading: (b, facet, heading) =>
                  picked?.add((facet, heading)),
            ),
          ),
        ),
      ),
    );

    testWidgets('ספר שלא נבחר אינו מציג כותרות', (tester) async {
      await pump(tester, selected: const {}, expansion: const {'/הלכה': true});
      expect(find.text('משנה ברורה'), findsOneWidget);
      expect(find.text('פרק ראשון'), findsNothing);
    });

    testWidgets('ספר שנבחר לבדו מציג את כותרות הרמה העליונה', (tester) async {
      await pump(tester, selected: {bookFacet});
      expect(find.text('פרק ראשון'), findsOneWidget);
      expect(find.text('פרק שני'), findsOneWidget);
      // שם הספר אינו כותרת, ותת-כותרת מוצגת רק כשפותחים את הפרק.
      expect(find.text('ספר'), findsNothing);
      expect(find.text('סעיף'), findsNothing);
    });

    testWidgets('לחיצה על כותרת מצמצמת אליה, ולחיצה חוזרת מבטלת', (
      tester,
    ) async {
      final picked = <(String, TocEntry?)>[];
      await pump(tester, selected: {bookFacet}, picked: picked);
      await tester.tap(find.text('פרק שני'));
      expect(picked.single, (bookFacet, second));

      picked.clear();
      await pump(
        tester,
        selected: {bookFacet},
        selectedHeadingLine: 5,
        picked: picked,
      );
      await tester.tap(find.text('פרק שני'));
      expect(picked.single, (bookFacet, null));
    });

    testWidgets('ענף הכותרת שנבחרה נפתח מעצמו', (tester) async {
      await pump(tester, selected: {bookFacet}, selectedHeadingLine: 3);
      expect(find.text('סעיף'), findsOneWidget);
    });
  });
}
