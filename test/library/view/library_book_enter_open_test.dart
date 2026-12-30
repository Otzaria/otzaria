import 'dart:async';
import 'dart:ui' show SemanticsAction, Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/utils/book_versions_action.dart';

import '../../test_helpers/memory_cache_provider.dart';
import 'library_panel_harness.dart';

/// #4468: Enter בספרייה פותח את הספר המסומן, בשדה החיפוש ובשורה הממוקדת.
void main() {
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  Future<LibraryPanelHarness> pumpResults(
    WidgetTester tester,
    List<Book> books,
  ) => LibraryPanelHarness.pump(
    tester,
    state: LibraryState(
      library: Library(categories: []),
      searchQuery: 'ספר',
      searchResults: books,
    ),
    options: const PanelOptions(query: 'ספר'),
  );

  void focusRow(WidgetTester tester, String title) =>
      Focus.of(tester.element(find.text(title))).requestFocus();

  for (final key in [
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
  ]) {
    testWidgets('${key.keyLabel} על שורה ממוקדת פותח אותה', (tester) async {
      final harness = await pumpResults(tester, [
        TextBook(title: 'ספר ראשון'),
        TextBook(title: 'ספר שני'),
      ]);
      focusRow(tester, 'ספר שני');
      await tester.pump();
      await harness.press(tester, key);
      expect(harness.openedTitles, ['ספר שני']);
      expect(harness.panels.isOpen, isFalse);
    });

    testWidgets('${key.keyLabel} עם מקש צירוף אינו פותח שורה ממוקדת', (
      tester,
    ) async {
      final harness = await pumpResults(tester, [TextBook(title: 'ספר יחיד')]);
      focusRow(tester, 'ספר יחיד');
      await tester.pump();
      for (final modifier in [
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.altLeft,
        LogicalKeyboardKey.metaLeft,
        LogicalKeyboardKey.shiftLeft,
      ]) {
        await tester.sendKeyDownEvent(modifier);
        await tester.sendKeyEvent(key);
        await tester.sendKeyUpEvent(modifier);
        await tester.pump();
        expect(harness.opened, isEmpty, reason: modifier.keyLabel);
      }
    });
  }

  for (final key in [
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
  ]) {
    testWidgets('מיקוד נגישות בתפריט שומר על פעולת ${key.keyLabel}', (
      tester,
    ) async {
      bookVersionsProbeForTesting = (_) async => true;
      addTearDown(() => bookVersionsProbeForTesting = null);
      final semantics = tester.ensureSemantics();
      final harness = await pumpResults(tester, [TextBook(title: 'ספר יחיד')]);
      await tester.pumpAndSettle();
      final button = find.byTooltip('אפשרויות נוספות');
      final node = tester.getSemantics(button);
      expect(node.getSemanticsData().hasAction(SemanticsAction.focus), isTrue);
      tester.binding.renderViews.single.owner!.semanticsOwner!.performAction(
        node.id,
        SemanticsAction.focus,
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .getSemantics(button)
            .getSemanticsData()
            .flagsCollection
            .isFocused,
        Tristate.isTrue,
      );

      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      expect(harness.opened, isEmpty);
      expect(find.text('גרסאות'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(harness.panels.isOpen, isTrue);
      semantics.dispose();
    });
  }

  testWidgets(
    'Enter בשדה החיפוש פותח את השורה המסומנת',
    (tester) async {
      final harness = await pumpResults(tester, [
        TextBook(title: 'ספר ראשון'),
        TextBook(title: 'ספר שני'),
      ]);
      await harness.press(tester, LogicalKeyboardKey.arrowDown);
      await harness.submit(tester);
      expect(harness.openedTitles, ['ספר שני']);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Enter לפני שהתוצאות מוכנות פותח את הראשונה כשהן מגיעות, פעם אחת',
    (tester) async {
      final found = Completer<BooksAndCategoriesSearch>();
      final harness = await LibraryPanelHarness.live(
        tester,
        library: Library(categories: []),
        search: (query) => query == 'ישן'
            ? panelResults([TextBook(title: 'ספר ישן')])
            : found.future,
      );
      await harness.search(tester, 'ישן');
      await tester.enterText(panelSearchField, 'חיפוש חדש');
      await harness.submit(tester);
      // Enter מקצר את ההשהיה, אבל תוצאה של החיפוש הקודם אינה נפתחת.
      expect(harness.repository!.queries, ['ישן', 'חיפוש חדש']);
      expect(harness.opened, isEmpty);
      await harness.submit(tester);
      expect(harness.repository!.queries, hasLength(2));

      found.complete(
        panelResults([TextBook(title: 'ספר חדש'), TextBook(title: 'אחר')]),
      );
      await harness.settle(tester);
      expect(harness.openedTitles, ['ספר חדש']);
      expect(harness.panels.isOpen, isFalse);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'הקלדה נוספת מבטלת את הפתיחה שהמתינה לתוצאות',
    (tester) async {
      final firstSearch = Completer<BooksAndCategoriesSearch>();
      final harness = await LibraryPanelHarness.live(
        tester,
        library: Library(categories: []),
        search: (query) => query == 'ברא'
            ? firstSearch.future
            : panelResults([TextBook(title: query)]),
      );
      await tester.enterText(panelSearchField, 'ברא');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.enterText(panelSearchField, 'בראשית');
      firstSearch.complete(panelResults([TextBook(title: 'ברא')]));
      await tester.pump(const Duration(milliseconds: 300));
      await harness.settle(tester);
      expect(find.text('בראשית'), findsWidgets);
      expect(harness.opened, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'בחירת מחבר מבטלת את החיפוש המושהה, ו־Enter פותח את הספר הראשון שלו',
    (tester) async {
      final shelf = panelCategory(
        'מדף',
        books: (self) => [
          TextBook(title: 'ספר ראשון', author: 'מחבר לדוגמה', category: self),
        ],
      );
      final harness = await LibraryPanelHarness.live(
        tester,
        library: panelLibrary([shelf]),
        search: (_) => panelResults(shelf.books),
      );
      await harness.search(tester, 'ראשון');
      await tester.enterText(panelSearchField, 'חיפוש חדש');
      Focus.of(tester.element(find.text('מחבר לדוגמה'))).requestFocus();
      await tester.pump();
      await harness.press(tester, LogicalKeyboardKey.enter);
      expect(harness.query.text, isEmpty);
      expect(harness.opened, isEmpty);
      expect(harness.library.state.authorFilter, 'מחבר לדוגמה');

      await tester.pump(const Duration(milliseconds: 300));
      expect(harness.repository!.queries, ['ראשון']);
      await harness.submit(tester);
      expect(harness.openedTitles, ['ספר ראשון']);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
