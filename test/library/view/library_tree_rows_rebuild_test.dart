// עץ הספרייה: שורה שלא השתנתה אינה נבנית מחדש כשתיקייה נפתחת או נסגרת,
// בסוף תנועת המגירה, וכשסימון המקלדת עובר משורה לשורה.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/view/library_branch_surface.dart';
import 'package:otzaria/library/view/library_rows.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../../test_helpers/memory_cache_provider.dart';
import 'library_panel_harness.dart';

void main() {
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  /// תיקיות עליונות רבות, ובראשונה תיקייה גדולה של 200 ספרים.
  Future<LibraryPanelHarness> pumpTree(WidgetTester tester) {
    final responsa = panelCategory('שו״ת', order: 0);
    panelCategory(
      'אחרונים',
      parent: responsa,
      books: (self) => [
        for (var i = 0; i < 200; i++)
          TextBook(title: 'תשובה $i', order: i, category: self),
      ],
    );
    final others = [
      for (var i = 0; i < 30; i++)
        panelCategory(
          'תיקייה $i',
          order: i + 1,
          books: (self) => [TextBook(title: 'ספר $i', category: self)],
        ),
    ];
    return LibraryPanelHarness.live(
      tester,
      library: panelLibrary([responsa, ...others]),
    );
  }

  /// השורות שכבר היו בעץ ונבנו מחדש בזמן [action], לפי שם.
  Future<List<String>> rebuiltRows(
    WidgetTester tester,
    Future<void> Function() action,
  ) async {
    final existing = find
        .byType(LibraryRow, skipOffstage: false)
        .evaluate()
        .toSet();
    final rebuilt = <String>[];
    debugOnRebuildDirtyWidget = (element, _) {
      final widget = element.widget;
      if (widget is LibraryRow && existing.contains(element)) {
        rebuilt.add(widget.title);
      }
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    await action();
    debugOnRebuildDirtyWidget = null;
    return rebuilt;
  }

  testWidgets('פתיחת תיקייה גדולה בונה מחדש רק את שורת התיקייה', (
    tester,
  ) async {
    final harness = await pumpTree(tester);
    await harness.tapRow(tester, 'שו״ת');
    expect(panelRowTitles(tester), contains('אחרונים'));
    final before = panelRowTitles(tester).toSet();

    final rebuilt = await rebuiltRows(tester, () async {
      await tester.tap(panelRow('אחרונים'));
      // כל התנועה, כולל הבנייה שבסופה.
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 30));
      }
    });

    expect(panelRowTitles(tester), contains('תשובה 0'));
    final unchanged = rebuilt.where(
      (title) => before.contains(title) && title != 'אחרונים',
    );
    expect(unchanged, isEmpty, reason: 'rebuilt: $rebuilt');
  });

  testWidgets('סגירת תיקייה גדולה בונה מחדש רק את שורת התיקייה', (
    tester,
  ) async {
    final harness = await pumpTree(tester);
    await harness.tapRow(tester, 'שו״ת');
    await harness.tapRow(tester, 'תיקייה 0');
    final before = panelRowTitles(tester).toSet();

    final rebuilt = await rebuiltRows(tester, () async {
      await tester.tap(panelRow('תיקייה 0'));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 30));
      }
    });

    expect(panelRowTitles(tester), isNot(contains('ספר 0')));
    // ספר 0 שבתוך התיקייה שנסגרת יוצא מהעץ, ולכן משתנה.
    final unchanged = rebuilt.where(
      (title) =>
          before.contains(title) && title != 'תיקייה 0' && title != 'ספר 0',
    );
    expect(unchanged, isEmpty, reason: 'rebuilt: $rebuilt');
  });

  testWidgets('יציאה מעץ הספרייה משחררת את מטמון השורות שלו', (
    tester,
  ) async {
    final harness = await pumpTree(tester);
    LibraryBranchSurface categorySurface() => tester.widget(
      find.ancestor(
        of: panelRow('שו״ת'),
        matching: find.byType(LibraryBranchSurface),
      ),
    );
    final first = categorySurface();

    await harness.search(tester, 'תשובה');
    expect(panelTree, findsNothing);
    await harness.search(tester, '');
    expect(panelTree, findsOneWidget);
    expect(categorySurface(), isNot(same(first)));
  });

  testWidgets('חץ למטה בונה מחדש רק את שתי השורות שהסימון עובר ביניהן', (
    tester,
  ) async {
    final harness = await pumpTree(tester);
    await tester.tap(panelSearchField);
    await harness.settle(tester);
    await harness.press(tester, LogicalKeyboardKey.arrowDown);
    await harness.press(tester, LogicalKeyboardKey.arrowDown);
    final from = panelMarkedRow(tester);
    expect(from, isNotNull);

    final rebuilt = await rebuiltRows(
      tester,
      () => harness.press(tester, LogicalKeyboardKey.arrowDown),
    );

    final to = panelMarkedRow(tester);
    expect(to, isNot(from));
    expect(rebuilt.toSet(), {from, to}, reason: 'rebuilt: $rebuilt');
  });
}
