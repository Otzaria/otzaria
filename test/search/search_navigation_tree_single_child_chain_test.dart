import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/view/search_navigation_tree.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';

/// issue #6818: אחרי "הרחב הכל" ספר שיושב בתיקיות מקוננות הציג כל רמת
/// תיקייה בשורה משלה (תנ"ך › ראשונים › אברבנאל = 3 שורות). תיקייה שכל
/// תוצאותיה בתת-תיקייה יחידה מוצגת עכשיו יחד איתה בשורה אחת.
void main() {
  Category makeCategory(
    String title, {
    List<Category> subCategories = const [],
    List<Book> books = const [],
  }) => Category(
    title: title,
    description: '',
    shortDescription: '',
    order: 1,
    subCategories: subCategories,
    books: books,
    parent: null,
  );

  Library makeLibraryFrom(List<Category> topLevel) {
    final library = Library(categories: topLevel);
    void link(Category parent) {
      for (final sub in parent.subCategories) {
        sub.parent = parent;
        link(sub);
      }
    }

    for (final cat in topLevel) {
      cat.parent = library;
    }
    link(library);
    return library;
  }

  TextBook makeBook(int id, String title, String categoryPath) =>
      TextBook(id: id, title: title, categoryPath: categoryPath);

  // תנ"ך › ראשונים › {אברבנאל: 2 ספרים, רלב"ג › תורה: ספר אחד}.
  Library rishonimLibrary() => makeLibraryFrom([
    makeCategory(
      'תנ"ך',
      subCategories: [
        makeCategory(
          'ראשונים',
          subCategories: [
            makeCategory(
              'אברבנאל',
              books: [
                makeBook(1, 'אברבנאל על בראשית', '/תנ"ך/ראשונים/אברבנאל'),
                makeBook(2, 'אברבנאל על שמות', '/תנ"ך/ראשונים/אברבנאל'),
              ],
            ),
            makeCategory(
              'רלב"ג',
              subCategories: [
                makeCategory(
                  'תורה',
                  books: [
                    makeBook(3, 'רלב"ג על התורה', '/תנ"ך/ראשונים/רלב"ג/תורה'),
                  ],
                ),
              ],
            ),
          ],
        ),
      ],
    ),
    makeCategory('משנה'),
  ]);

  const counts = {
    '/': 9,
    '/תנ"ך': 7,
    '/תנ"ך/ראשונים': 7,
    '/תנ"ך/ראשונים/אברבנאל': 5,
    '/תנ"ך/ראשונים/אברבנאל/id:1': 3,
    '/תנ"ך/ראשונים/אברבנאל/id:2': 2,
    '/תנ"ך/ראשונים/רלב"ג': 2,
    '/תנ"ך/ראשונים/רלב"ג/תורה': 2,
    '/תנ"ך/ראשונים/רלב"ג/תורה/id:3': 2,
    '/משנה': 2,
  };

  // כל הענפים פתוחים — המצב אחרי "הרחב הכל".
  const allExpanded = {
    '/תנ"ך': true,
    '/תנ"ך/ראשונים': true,
    '/תנ"ך/ראשונים/אברבנאל': true,
    '/תנ"ך/ראשונים/רלב"ג': true,
    '/תנ"ך/ראשונים/רלב"ג/תורה': true,
  };

  Future<void> pumpTree(
    WidgetTester tester, {
    Library? library,
    Map<String, int> facetCounts = counts,
    Set<String> selectedFacets = const {},
    Map<String, bool> expansion = allExpanded,
    void Function(String facet)? onSetFacet,
    void Function(String facet)? onToggleFacet,
    void Function(String path, bool isExpanded)? onToggleExpand,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 320,
            height: 600,
            child: SearchNavigationTree(
              library: library ?? rishonimLibrary(),
              facetCounts: facetCounts,
              selectedFacets: selectedFacets,
              expansion: expansion,
              filterQuery: '',
              isLoading: false,
              hasResults: true,
              onSetFacet: onSetFacet ?? (_) {},
              onToggleFacet: onToggleFacet ?? (_) {},
              onToggleExpand: onToggleExpand ?? (_, _) {},
              onClearAll: () {},
            ),
          ),
        ),
      ),
    );
  }

  List<String> rowTitles(WidgetTester tester) => tester
      .widgetList<NavTreeTile>(find.byType(NavTreeTile))
      .map((tile) => tile.title)
      .toList();

  NavTreeTile tile(WidgetTester tester, String title) =>
      tester.widget<NavTreeTile>(
        find.ancestor(of: find.text(title), matching: find.byType(NavTreeTile)),
      );

  Finder chevron(String title) => find.descendant(
    of: find.ancestor(of: find.text(title), matching: find.byType(NavTreeTile)),
    matching: find.byType(IconButton),
  );

  testWidgets('אחרי "הרחב הכל" שרשרת תיקיות עם ילד יחיד היא שורה אחת', (
    tester,
  ) async {
    await pumpTree(tester);

    expect(rowTitles(tester), [
      'תנ"ך › ראשונים',
      'אברבנאל',
      'אברבנאל על בראשית',
      'אברבנאל על שמות',
      'רלב"ג › תורה',
      'רלב"ג על התורה',
      'משנה',
    ]);
  });

  testWidgets('הספירה של שורה מאוחדת לא משתנה, והילדים מוזחים רמה אחת', (
    tester,
  ) async {
    await pumpTree(tester);

    expect(tile(tester, 'תנ"ך › ראשונים').count, 7);
    expect(tile(tester, 'תנ"ך › ראשונים').level, 0);
    expect(tile(tester, 'אברבנאל').level, 1);
    expect(tile(tester, 'רלב"ג › תורה').count, 2);
    expect(tile(tester, 'רלב"ג על התורה').level, 2);
  });

  testWidgets('לחיצה על שורה מאוחדת מסננת לפי התיקייה העמוקה', (tester) async {
    final selected = <String>[];
    await pumpTree(tester, onSetFacet: selected.add);

    await tester.tap(find.text('רלב"ג › תורה'));
    await tester.pump();

    expect(selected, ['/תנ"ך/ראשונים/רלב"ג/תורה']);
  });

  testWidgets('שורה מאוחדת מסומנת כנבחרת גם כשנבחרה תיקייה עליונה בשרשרת', (
    tester,
  ) async {
    await pumpTree(tester, selectedFacets: {'/תנ"ך'});

    expect(tile(tester, 'תנ"ך › ראשונים').isSelected, isTrue);
    expect(tile(tester, 'אברבנאל').isSelected, isFalse);
  });

  testWidgets('Ctrl+לחיצה על שורה מאוחדת מבטלת את התיקייה שנבחרה בשרשרת', (
    tester,
  ) async {
    final toggled = <String>[];
    await pumpTree(
      tester,
      selectedFacets: {'/תנ"ך'},
      onToggleFacet: toggled.add,
    );

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.tap(find.text('תנ"ך › ראשונים'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();

    expect(toggled, ['/תנ"ך']);
  });

  testWidgets('בחירת ספר פותחת את השורה המאוחדת שמעליו', (tester) async {
    await pumpTree(
      tester,
      expansion: const {},
      selectedFacets: {'/תנ"ך/ראשונים/רלב"ג/תורה/id:3'},
    );

    expect(rowTitles(tester), [
      'תנ"ך › ראשונים',
      'אברבנאל',
      'רלב"ג › תורה',
      'רלב"ג על התורה',
      'משנה',
    ]);
  });

  testWidgets('החץ בשורה מאוחדת פותחת וסוגר את התיקייה העמוקה', (tester) async {
    final toggles = <(String, bool)>[];
    await pumpTree(
      tester,
      onToggleExpand: (path, isExpanded) => toggles.add((path, isExpanded)),
    );

    await tester.tap(chevron('רלב"ג › תורה'));
    await tester.pump();

    expect(toggles, [('/תנ"ך/ראשונים/רלב"ג/תורה', true)]);
  });

  testWidgets('תיקייה עם תוצאות שאינן בתת-התיקייה היחידה אינה מאוחדת', (
    tester,
  ) async {
    // 3 מהתוצאות של רלב"ג אינן בקטלוג המקומי (ספק חיצוני) — סינון לפי
    // "תורה" היה מסתיר אותן, ולכן "רלב"ג" נשארת שורה משלה.
    await pumpTree(
      tester,
      facetCounts: {
        ...counts,
        '/': 12,
        '/תנ"ך': 10,
        '/תנ"ך/ראשונים': 10,
        '/תנ"ך/ראשונים/רלב"ג': 5,
      },
    );

    expect(rowTitles(tester), [
      'תנ"ך › ראשונים',
      'אברבנאל',
      'אברבנאל על בראשית',
      'אברבנאל על שמות',
      'רלב"ג',
      'תורה',
      'רלב"ג על התורה',
      'משנה',
    ]);
  });
}
