import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/view/library_rows.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../../test_helpers/memory_cache_provider.dart';
import 'library_panel_harness.dart';

void main() {
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  testWidgets('אות נוספת אחרי שהתוצאות הגיעו אינה בונה מחדש את התוצאות', (
    tester,
  ) async {
    final library = panelLibrary([]);
    library.books.addAll([
      for (var i = 0; i < 200; i++)
        TextBook(title: 'ספר $i', order: i, category: library),
    ]);
    final harness = await LibraryPanelHarness.live(
      tester,
      library: library,
      search: (_) => panelResults(library.books),
    );
    await harness.search(tester, 'ספר');
    expect(
      find.byType(LibraryRow, skipOffstage: false).evaluate().length,
      greaterThan(20),
    );

    var rebuilt = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is LibraryRow) rebuilt++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    await tester.enterText(panelSearchField, 'ספרי');
    await tester.pump();
    debugOnRebuildDirtyWidget = null;

    expect(rebuilt, 0);
    await tester.pump(const Duration(milliseconds: 300));
    await harness.settle(tester);
    expect(harness.repository!.queries, ['ספר', 'ספרי']);
  });

  testWidgets('תחילת חיפוש כשתוצאות קודמות מוצגות אינה בונה מחדש את התוצאות', (
    tester,
  ) async {
    final library = panelLibrary([]);
    library.books.addAll([
      for (var i = 0; i < 200; i++)
        TextBook(title: 'ספר $i', order: i, category: library),
    ]);
    Completer<BooksAndCategoriesSearch>? pending;
    final harness = await LibraryPanelHarness.live(
      tester,
      library: library,
      search: (query) {
        if (query == 'ספר') return panelResults(library.books);
        return (pending = Completer()).future;
      },
    );
    await harness.search(tester, 'ספר');
    expect(
      find.byType(LibraryRow, skipOffstage: false).evaluate().length,
      greaterThan(20),
    );

    await tester.enterText(panelSearchField, 'ספרי');
    await tester.pump();
    var rebuilt = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is LibraryRow) rebuilt++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    // ההשהיה עוברת והחיפוש מתחיל; התוצאות הקודמות נשארות על המסך כמו שהן.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    debugOnRebuildDirtyWidget = null;

    expect(harness.repository!.queries, ['ספר', 'ספרי']);
    expect(rebuilt, 0);
    expect(find.text('ספר 0'), findsOneWidget);

    pending!.complete(panelResults(library.books.sublist(0, 3)));
    await harness.settle(tester);
    expect(
      find.byType(LibraryRow, skipOffstage: false).evaluate().length,
      3,
    );
  });

  testWidgets('חיפוש שמתחיל מתצוגת מחבר מסיר מיד את צ\'יפ המחבר', (
    tester,
  ) async {
    final library = panelLibrary([]);
    library.books.addAll([
      for (var i = 0; i < 30; i++)
        TextBook(title: 'ספר $i', order: i, category: library, author: 'רש"י'),
    ]);
    Completer<BooksAndCategoriesSearch>? pending;
    final harness = await LibraryPanelHarness.live(
      tester,
      library: library,
      search: (_) => (pending = Completer()).future,
    );
    harness.library.add(const ShowAuthorBooks('רש"י'));
    await harness.settle(tester);
    expect(find.text('מחבר: רש"י'), findsOneWidget);

    // החיפוש מתחיל (ההשהיה עברה) ועוד לא הסתיים: המחבר כבר אינו הסינון.
    await tester.enterText(panelSearchField, 'ספרי');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(harness.library.state.isSearching, isTrue);
    expect(harness.library.state.authorFilter, isNull);
    expect(find.text('מחבר: רש"י'), findsNothing);

    pending!.complete(panelResults(library.books.sublist(0, 3)));
    await harness.settle(tester);
    expect(find.text('מחבר: רש"י'), findsNothing);
  });
}
