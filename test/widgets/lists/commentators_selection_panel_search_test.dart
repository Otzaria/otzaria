// חיפוש בפאנל סינון המפרשים: אותו סובלנות של חיפוש הכותרות בספרייה (#7091).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/data/cache/acronyms_cache.dart';
import 'package:otzaria/data/cache/books_cache.dart';
import 'package:otzaria/models/book_source.dart';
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

  Future<void> openSearch(
    WidgetTester tester, {
    List<CommentatorGroup> candidateGroups = groups,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: CommentatorsSelectionPanel(
              groups: candidateGroups,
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
    final acronyms = AcronymsCache.instance;
    addTearDown(acronyms.clear);
    const title = 'רבינו חננאל על בבא קמא';
    await openSearch(
      tester,
      candidateGroups: [
        CommentatorGroup(
          title: groups.first.title,
          commentators: groups.first.commentators,
          targetsByTitle: const {
            title: {(source: BookSource.official, bookId: 2146)},
          },
        ),
        groups.last,
      ],
    );

    await search(tester, 'ר״ח ב״ק');
    expect(tile(title), findsNothing);
    acronyms.setAcronymsForTesting(
      {
        2146: ['ר"ח ב"ק', 'ר"ח בבא קמא'],
      },
      titlesByBookId: const {2146: title},
    );
    await tester.pumpAndSettle();
    expect(tile(title), findsOneWidget);
    expect(tile('רש"י על בבא קמא'), findsNothing);

    acronyms.clear();
    await tester.pumpAndSettle();
    expect(tile(title), findsNothing);
    acronyms.setAcronymsForTesting(
      {
        2146: ['ר"ח ב"ק'],
      },
      titlesByBookId: const {2146: 'ספר אחר'},
    );
    await tester.pumpAndSettle();
    expect(tile(title), findsNothing);
  });

  testWidgets('מפרש ללא זהות יעד לא יורש כינוי של ספר באותו שם', (
    tester,
  ) async {
    final books = BooksCache.instance;
    final acronyms = AcronymsCache.instance;
    addTearDown(books.clear);
    addTearDown(acronyms.clear);
    books.setBooksForTesting(const [
      BookCacheEntry(
        id: 199,
        title: 'קצות החושן',
        filePath: null,
        fileType: 'txt',
        categoryId: 1,
        orderIndex: 0,
      ),
    ]);
    acronyms.setAcronymsForTesting(
      {
        199: ['כינוי זר'],
      },
      titlesByBookId: const {199: 'קצות החושן'},
    );
    await openSearch(tester);

    await search(tester, 'כינוי זר');
    expect(tile('קצות החושן'), findsNothing);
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
