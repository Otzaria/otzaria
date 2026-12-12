// חיפוש בפאנל סינון המפרשים: אותו סובלנות של חיפוש הכותרות בספרייה (#7091).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/data/cache/acronyms_cache.dart';
import 'package:otzaria/data/cache/books_cache.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/widgets/lists/commentators_selection_panel.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria/widgets/navigation/nav_panel_search.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';

void main() {
  const groups = [
    CommentatorGroup(
      title: 'ראשונים',
      commentators: ['רש"י על בבא קמא', 'רבינו חננאל על בבא קמא'],
    ),
    CommentatorGroup(title: 'אחרונים', commentators: ['קצות החושן']),
  ];

  Future<void> search(WidgetTester tester, String query) async {
    await tester.enterText(find.byType(OtzariaSearchField), query);
    await tester.pumpAndSettle();
  }

  Finder tile(String title) => find.widgetWithText(NavTreeTile, title);

  Future<void> openSearch(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: CommentatorsSelectionPanel(
              groups: groups,
              selectedCommentators: const [],
              onSelectionChanged: (_) {},
              bookTitle: 'בבא קמא',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(NavPanelSearchToggle));
    await tester.pumpAndSettle();
  }

  testWidgets('כינוי מהמסד מתאים לפני טעינת עץ הספרייה', (tester) async {
    final books = BooksCache.instance;
    final acronyms = AcronymsCache.instance;
    addTearDown(books.clear);
    addTearDown(acronyms.clear);
    books.setBooksForTesting(const [
      BookCacheEntry(
        id: 2146,
        title: 'רבינו חננאל על בבא קמא',
        filePath: null,
        fileType: 'txt',
        categoryId: 1,
        orderIndex: 0,
      ),
    ]);
    acronyms.setAcronymsForTesting({
      2146: ['ר"ח ב"ק', 'ר"ח בבא קמא'],
    });
    expect(DataRepository.loadedLibrary, isNull);
    await openSearch(tester);

    await search(tester, 'ר״ח ב״ק');
    expect(tile('רבינו חננאל על בבא קמא'), findsOneWidget);
    expect(tile('רש"י על בבא קמא'), findsNothing);
    expect(DataRepository.loadedLibrary, isNull);
  });

  testWidgets('גרשיים וטעות באות אחת אינם מסתירים את המפרש', (tester) async {
    await openSearch(tester);

    await search(tester, 'רשי');
    expect(tile('רש"י על בבא קמא'), findsOneWidget);
    expect(tile('קצות החושן'), findsNothing);

    await search(tester, 'החושם');
    expect(tile('קצות החושן'), findsOneWidget);
    expect(tile('רש"י על בבא קמא'), findsNothing);

    await search(tester, 'חננאל קמא');
    expect(tile('רבינו חננאל על בבא קמא'), findsOneWidget);
    expect(tile('רש"י על בבא קמא'), findsNothing);

    await search(tester, '');
    expect(tile('רש"י על בבא קמא'), findsOneWidget);
    expect(tile('קצות החושן'), findsOneWidget);
  });
}
