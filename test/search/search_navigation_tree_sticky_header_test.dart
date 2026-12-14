import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/search/view/search_navigation_tree.dart';
import 'package:otzaria/widgets/feedback/app_scrollbar.dart';
import 'package:otzaria/widgets/feedback/edge_scrollbar_behavior.dart';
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
      for (final book in folder.books)
        FacetHelper.buildBookFacet(FacetHelper.resolveCategoryPath(book), book):
            1,
    };
  });

  Future<void> pumpTree(
    WidgetTester tester, {
    TargetPlatform platform = TargetPlatform.linux,
    ScrollbarOrientation side = ScrollbarOrientation.right,
    double width = 220,
    double height = 600,
    double textScale = 1,
    String query = '',
    Widget? headerAction,
    void Function(String, bool)? onToggleExpand,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: platform),
        scrollBehavior: EdgeScrollbarBehavior(side),
        home: Scaffold(
          body: Directionality(
            textDirection: TextDirection.rtl,
            child: Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: width,
                height: height,
                child: MediaQuery.withClampedTextScaling(
                  minScaleFactor: textScale,
                  maxScaleFactor: textScale,
                  child: SearchNavigationTree(
                    library: library,
                    facetCounts: facetCounts,
                    selectedFacets: const [],
                    expansion: {FacetHelper.categoryFacet(folder): true},
                    filterQuery: query,
                    isLoading: false,
                    hasResults: true,
                    onSetFacet: (_) {},
                    onToggleFacet: (_) {},
                    onToggleExpand: onToggleExpand ?? (_, _) {},
                    onClearAll: () {},
                    rootHeaderAction: headerAction,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('אחרי גלילה לסוף העץ כפתור "כווץ הכל" עדיין גלוי ופועל '
      '(issue #6818)', (tester) async {
    final toggled = <(String, bool)>[];
    final folderFacet = FacetHelper.categoryFacet(folder);
    await pumpTree(
      tester,
      onToggleExpand: (path, isExpanded) => toggled.add((path, isExpanded)),
    );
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
    // הכותרת שומרת את רצועת פס הגלילה כמו השורות, כך שהיא מיושרת איתן.
    expect(
      tester.getTopRight(find.byType(NavTreeHeader)).dx,
      tester.getTopRight(find.byType(Viewport)).dx,
    );

    await tester.tap(button);
    await tester.pump();
    expect(toggled, [(folderFacet, true)]);
  });

  testWidgets('פס הגלילה בצד שמאל כשהחלונית מבקשת צד זה', (tester) async {
    await pumpTree(tester, side: ScrollbarOrientation.left);

    final scrollbar = find.byType(ScrollbarGutter);
    final header = find.byType(NavTreeHeader);
    expect(scrollbar, findsOneWidget);
    expect(
      tester.widget<ScrollbarGutter>(scrollbar).side,
      ScrollbarOrientation.left,
    );
    expect(
      tester.getTopLeft(header).dx - tester.getTopLeft(scrollbar).dx,
      greaterThan(0),
    );
    expect(
      tester.getTopLeft(header).dx,
      tester.getTopLeft(find.byType(Viewport)).dx,
    );
  });

  testWidgets('במובייל אין פס גלילה ורצועה לצד הכותרת הקבועה', (tester) async {
    await pumpTree(tester, platform: TargetPlatform.android);

    expect(find.byType(ScrollbarGutter), findsNothing);
    expect(tester.getSize(find.byType(NavTreeHeader)).width, 220);
    expect(find.byType(Scrollable), findsOneWidget);
  });

  testWidgets('הגלגלת גוללת את העץ כשהמצביע נמצא בכותרת', (tester) async {
    await pumpTree(tester);

    final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
    final header = find.byType(NavTreeHeader);
    final top = tester.getTopLeft(header);
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.hover(tester.getCenter(header)));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 240)));
    await tester.pumpAndSettle();

    expect(scrollable.position.pixels, greaterThan(0));
    expect(tester.getTopLeft(header), top);
  });

  testWidgets('PageDown גולל מהכותרת וחץ למטה מעביר את המיקוד לשורה', (
    tester,
  ) async {
    final headerFocus = FocusNode();
    addTearDown(headerFocus.dispose);
    await pumpTree(
      tester,
      headerAction: IconButton(
        onPressed: () {},
        focusNode: headerFocus,
        icon: const Icon(Icons.add),
      ),
    );
    final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
    headerFocus.requestFocus();
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();

    expect(scrollable.position.pixels, greaterThan(0));
    expect(headerFocus.hasPrimaryFocus, isTrue);

    scrollable.position.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();

    final focused = FocusManager.instance.primaryFocus?.context;
    expect(focused?.findAncestorWidgetOfExactType<NavTreeTile>(), isNotNull);
  });

  testWidgets('בחלונית נמוכה אפשר לגלול אל כפתור הכותרת ואל השורות', (
    tester,
  ) async {
    final toggled = <(String, bool)>[];
    await pumpTree(
      tester,
      width: 320,
      height: 32,
      textScale: 1.3,
      onToggleExpand: (path, isExpanded) => toggled.add((path, isExpanded)),
    );
    expect(tester.takeException(), isNull);

    final header = find.byType(NavTreeHeader);
    final button = find.byType(NavTreeCollapseAllButton);
    final viewport = find.byType(Viewport);
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable))
        .position;
    position.jumpTo(
      tester.getCenter(button).dy - tester.getCenter(viewport).dy,
    );
    await tester.pumpAndSettle();
    expect(button.hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(toggled, [(FacetHelper.categoryFacet(folder), true)]);

    position.jumpTo(
      tester.getSize(header).height + 2 * kNavTreeListPadding.top,
    );
    await tester.pumpAndSettle();
    expect(find.byType(NavTreeTile).hitTestable(), findsWidgets);
  });
  testWidgets('מיקום הגלילה נשמר במעבר אל איתור ספר ובחזרה', (
    tester,
  ) async {
    await pumpTree(tester);
    tester
        .state<ScrollableState>(find.byType(Scrollable))
        .position
        .jumpTo(1900);
    await tester.pumpAndSettle();

    await pumpTree(tester, query: 'ספר');
    expect(
      tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels,
      greaterThan(1000),
    );

    await pumpTree(tester);
    expect(
      tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels,
      greaterThan(1000),
    );
  });
}
