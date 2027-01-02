import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/view/book_hover_preview.dart';
import 'package:otzaria/library/view/library_items.dart';
import 'package:otzaria/library/view/library_panel.dart';
import 'package:otzaria/library/view/library_rows.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/side_panels/side_panels_controller.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/panels/library_settings_panel.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/dialogs/dialogs_exports.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/misc/expanding_chevron.dart';

import '../../helpers/key_chords.dart';
import '../../test_helpers/memory_cache_provider.dart';
import 'library_panel_harness.dart';

/// עץ קטן: הלכה ← שולחן ערוך ← מפרשים, וחסידות.
({
  Library library,
  Category halacha,
  Category shulchan,
  Category commentaries,
  Category chasidut,
})
_tree() {
  final halacha = panelCategory(
    'הלכה',
    books: (self) => [
      TextBook(title: 'משנה ברורה', author: 'החפץ חיים', category: self),
      TextBook(title: 'ערוך השולחן', category: self),
    ],
  );
  final shulchan = panelCategory('שולחן ערוך', parent: halacha);
  final commentaries = panelCategory(
    'מפרשים',
    parent: shulchan,
    books: (self) => [TextBook(title: 'מגן אברהם', category: self)],
  );
  final chasidut = panelCategory(
    'חסידות',
    order: 2,
    books: (self) => [TextBook(title: 'תניא', category: self)],
  );
  return (
    library: panelLibrary([halacha, chasidut]),
    halacha: halacha,
    shulchan: shulchan,
    commentaries: commentaries,
    chasidut: chasidut,
  );
}

/// הפוקוס עובר מעצמו לשדה רק במחשב; במובייל הוא היה פותח מקלדת.
final _desktop = TargetPlatformVariant.only(TargetPlatform.windows);

void main() {
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  group('עץ', () {
    testWidgets('לחיצה על תיקייה פותחת וסוגרת אותה במקומה', (tester) async {
      final harness = await LibraryPanelHarness.live(
        tester,
        library: _tree().library,
      );
      expect(panelRowTitles(tester), ['הלכה', 'חסידות']);
      expect(panelRowWidget(tester, 'הלכה').isExpanded, isFalse);

      await harness.tapRow(tester, 'הלכה');
      expect(panelRowTitles(tester), [
        'הלכה',
        'שולחן ערוך',
        'משנה ברורה',
        'ערוך השולחן',
        'חסידות',
      ]);
      expect(panelRowWidget(tester, 'הלכה').isExpanded, isTrue);
      expect(panelRowWidget(tester, 'משנה ברורה').level, 1);

      await harness.tapRow(tester, 'הלכה');
      expect(panelRowTitles(tester), ['הלכה', 'חסידות']);
      expect(harness.panels.isOpen, isTrue);
      expect(harness.opened, isEmpty);
    });

    testWidgets('התיקיות שנפתחו נשמרות בין פתיחות של החלונית', (tester) async {
      final harness = await LibraryPanelHarness.live(
        tester,
        library: _tree().library,
      );
      await harness.tapRow(tester, 'חסידות');
      harness.panels.close();
      await tester.pumpAndSettle();
      expect(find.byType(LibraryPanel), findsNothing);

      harness.panels.open(SidePanel.library);
      await harness.settle(tester);
      expect(panelRowTitles(tester), ['הלכה', 'חסידות', 'תניא']);
    });

    testWidgets('"הצג עוד" משלים את התיקייה במקומה', (tester) async {
      final shelf = panelCategory(
        'מדף',
        books: (self) => [
          for (var i = 0; i < 125; i++)
            TextBook(title: 'ספר $i', order: i, category: self),
        ],
      );
      final harness = await LibraryPanelHarness.live(
        tester,
        library: panelLibrary([shelf]),
      );
      await harness.tapRow(tester, 'מדף');
      final list = find.descendant(
        of: panelTree,
        matching: find.byType(Scrollable),
      );
      final more = find.text('הצג עוד 5 ספרים');
      await tester.scrollUntilVisible(more, 500, scrollable: list.first);
      expect(find.text('ספר 124'), findsNothing);

      await tester.tap(more);
      await harness.settle(tester);
      expect(more, findsNothing);
      await tester.scrollUntilVisible(
        find.text('ספר 124'),
        200,
        scrollable: list.first,
      );
      expect(harness.panels.isOpen, isTrue);
    });

    testWidgets('רק השורות הגלויות נבנות גם באלפי ספרים (#4766)', (
      tester,
    ) async {
      final library = panelLibrary([]);
      library.books.addAll([
        for (var i = 0; i < 5000; i++)
          TextBook(title: 'ספר $i', order: i, category: library),
      ]);
      final harness = await LibraryPanelHarness.live(tester, library: library);
      harness.memory.fullPaths.add(library.path);
      harness.panels.close();
      await tester.pumpAndSettle();
      harness.panels.open(SidePanel.library);
      await harness.settle(tester);
      await harness.press(tester, LogicalKeyboardKey.arrowDown);
      expect(
        find.byType(LibraryRow, skipOffstage: false).evaluate().length,
        lessThan(100),
      );
    });

    testWidgets('"בית הספרייה" סוגר תיקיות ומנקה את החיפוש', (tester) async {
      final tree = _tree();
      final harness = await LibraryPanelHarness.live(
        tester,
        library: tree.library,
        search: (_) => panelResults(tree.chasidut.books),
      );
      await harness.tapRow(tester, 'הלכה');
      await harness.search(tester, 'תניא');
      expect(panelResultsList, findsOneWidget);

      harness.focus.requestLibraryHome();
      await harness.settle(tester);
      expect(harness.query.text, isEmpty);
      expect(panelRowTitles(tester), ['הלכה', 'חסידות']);
      expect(panelMarkedRow(tester), isNull);
    });
  });

  group('פתיחת ספר', () {
    testWidgets('לחיצה פותחת את הספר, עוברת אליו וסוגרת את החלונית', (
      tester,
    ) async {
      final harness = await LibraryPanelHarness.live(
        tester,
        library: _tree().library,
      );
      await harness.tapRow(tester, 'חסידות');
      await harness.tapRow(tester, 'תניא');
      expect(harness.openedTitles, ['תניא']);
      expect(
        harness.navigation.events.whereType<NavigateToScreen>(),
        hasLength(1),
      );
      expect(harness.panels.isOpen, isFalse);
    });

    for (final (name, key) in [
      ('Ctrl', LogicalKeyboardKey.controlLeft),
      ('Cmd', LogicalKeyboardKey.metaLeft),
    ]) {
      testWidgets('$name ולחיצה פותחים ברקע, מסמנים את השורה ומשאירים את '
          'החלונית', (tester) async {
        final harness = await LibraryPanelHarness.live(
          tester,
          library: _tree().library,
        );
        await harness.tapRow(tester, 'הלכה');
        await harness.tapRow(tester, 'ערוך השולחן', holding: key);
        expect(harness.openedTitles, ['ערוך השולחן']);
        expect(harness.navigation.events, isEmpty);
        expect(harness.history.events, isEmpty);
        expect(harness.panels.isOpen, isTrue);
        expect(panelMarkedRow(tester), 'ערוך השולחן');
      });
    }

    testWidgets('לחיצה אמצעית פותחת ברקע בעץ ובתוצאות', (tester) async {
      final tree = _tree();
      final harness = await LibraryPanelHarness.live(
        tester,
        library: tree.library,
        search: (_) => panelResults(tree.halacha.books),
      );
      await harness.tapRow(tester, 'חסידות');
      await harness.tapRow(tester, 'תניא', buttons: kMiddleMouseButton);
      expect(panelMarkedRow(tester), 'תניא');

      await harness.search(tester, 'ערוך');
      expect(panelMarkedRow(tester), 'משנה ברורה');
      await harness.tapRow(
        tester,
        'ערוך השולחן',
        buttons: kMiddleMouseButton,
      );
      expect(panelMarkedRow(tester), 'ערוך השולחן');
      expect(harness.openedTitles, ['תניא', 'ערוך השולחן']);
      expect(harness.navigation.events, isEmpty);
      expect(harness.panels.isOpen, isTrue);
    });

    testWidgets('Ctrl+Enter פותח את השורה המסומנת ברקע', (tester) async {
      final tree = _tree();
      final harness = await LibraryPanelHarness.live(
        tester,
        library: tree.library,
        search: (_) => panelResults(tree.halacha.books),
      );
      await harness.search(tester, 'ברורה');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await harness.press(tester, LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(harness.openedTitles, ['משנה ברורה']);
      expect(harness.navigation.events, isEmpty);
      expect(harness.panels.isOpen, isTrue);
    });

    testWidgets('"פתיחה ברקע" בתפריט משאירה את החלונית פתוחה', (tester) async {
      final harness = await LibraryPanelHarness.live(
        tester,
        library: _tree().library,
      );
      await harness.tapRow(tester, 'חסידות');
      panelRowMenu(
        tester,
        'תניא',
      ).singleWhere((entry) => entry.label == 'פתיחה ברקע').onTap!();
      await harness.settle(tester);
      expect(harness.openedTitles, ['תניא']);
      expect(harness.navigation.events, isEmpty);
      expect(harness.panels.isOpen, isTrue);
    });

    testWidgets('רק למסכת בבלי רשמית יש פתיחה כטקסט וכ-PDF', (tester) async {
      Category seder(String corpus) {
        final root = panelCategory(corpus);
        panelCategory(
          'סדר $corpus',
          parent: root,
          books: (self) => [
            TextBook(title: 'ברכות $corpus', category: self, categoryId: 10),
          ],
        );
        return root;
      }

      const bavli = 'תלמוד בבלי';
      const yerushalmi = 'תלמוד ירושלמי';
      final harness = await LibraryPanelHarness.live(
        tester,
        library: panelLibrary([seder(bavli), seder(yerushalmi)]),
      );
      for (final corpus in [bavli, yerushalmi]) {
        await harness.tapRow(tester, corpus);
        await harness.tapRow(tester, 'סדר $corpus');
        final labels = panelRowMenu(
          tester,
          'ברכות $corpus',
        ).map((entry) => entry.label);
        for (final format in ['פתיחה כטקסט', 'פתיחה כ-PDF']) {
          expect(
            labels,
            corpus == bavli ? contains(format) : isNot(contains(format)),
          );
        }
      }

      // התפריט נפתח בפועל גם ברוחב החלונית, בלי גלישה.
      await tester.tap(
        panelRow('ברכות $bavli'),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await harness.settle(tester);
      expect(find.text('פתיחה כ-PDF'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('חיפוש', () {
    testWidgets('פחות משלושה תווים אינם מחליפים את העץ', (tester) async {
      final harness = await LibraryPanelHarness.live(
        tester,
        library: _tree().library,
      );
      await harness.search(tester, 'תנ');
      expect(harness.repository!.queries, isEmpty);
      expect(panelTree, findsOneWidget);
    });

    testWidgets('הקלדה רצופה שולחת חיפוש אחד, והתוצאה הראשונה מסומנת', (
      tester,
    ) async {
      final tree = _tree();
      final harness = await LibraryPanelHarness.live(
        tester,
        library: tree.library,
        search: (_) => panelResults(tree.halacha.books),
      );
      for (final text in ['ברו', 'ברור', 'ברורה']) {
        await tester.enterText(panelSearchField, text);
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(harness.repository!.queries, isEmpty);
      await tester.pump(const Duration(milliseconds: 250));
      await harness.settle(tester);
      expect(harness.repository!.queries, ['ברורה']);
      expect(panelMarkedRow(tester), 'משנה ברורה');
      expect(find.text('2 תוצאות'), findsOneWidget);
    });

    testWidgets('ניקוי השדה מחזיר את העץ כפי שהיה', (tester) async {
      final tree = _tree();
      final harness = await LibraryPanelHarness.live(
        tester,
        library: tree.library,
        search: (_) => panelResults(tree.chasidut.books),
      );
      await harness.tapRow(tester, 'הלכה');
      await harness.search(tester, 'תניא');
      expect(panelTree, findsNothing);

      await tester.tap(find.byTooltip('נקה'));
      await harness.settle(tester);
      expect(harness.query.text, isEmpty);
      expect(panelRowTitles(tester), contains('משנה ברורה'));
    });

    testWidgets('תוצאה שהיא תיקייה נפתחת בעץ והחיפוש מתנקה (#2691)', (
      tester,
    ) async {
      final tree = _tree();
      final harness = await LibraryPanelHarness.live(
        tester,
        library: tree.library,
        search: (_) => panelResults(const [], categories: [tree.commentaries]),
      );
      await harness.search(tester, 'מפרשים');
      expect(find.text('הלכה, שולחן ערוך'), findsOneWidget);

      await harness.tapRow(tester, 'מפרשים');
      expect(harness.query.text, isEmpty);
      expect(panelTree, findsOneWidget);
      expect(panelRowWidget(tester, 'מפרשים').isExpanded, isTrue);
      expect(find.text('מגן אברהם'), findsOneWidget);
      expect(panelMarkedRow(tester), 'מפרשים');
      expect(harness.panels.isOpen, isTrue);
    });

    testWidgets('כשאין תוצאות אפשר להמשיך לאיתור מקור עם אותו טקסט', (
      tester,
    ) async {
      final harness = await LibraryPanelHarness.live(
        tester,
        library: _tree().library,
      );
      await harness.search(tester, 'ברכות ב');
      expect(find.text('לא נמצא ספר בשם הזה'), findsOneWidget);

      // תוכן האיתור עצמו אינו נושא הבדיקה: בודקים מה התבקש להיפתח.
      SidePanel? requested;
      harness.panels.addListener(() => requested = harness.panels.panel);
      await tester.tap(find.text('איתור מקור'));
      expect(requested, SidePanel.findRef);
      expect(harness.focus.findRefSearchController.text, 'ברכות ב');
      harness.focus.findRefSearchController.clear();
      harness.panels.close();
    });

    testWidgets('חיפוש שנכשל מבטל פתיחה שהמתינה ל־Enter', (tester) async {
      final tree = _tree();
      final harness = await LibraryPanelHarness.pump(
        tester,
        state: LibraryState(library: tree.library),
      );
      await tester.enterText(panelSearchField, 'ברורה');
      await harness.submit(tester);
      final searching = harness.stub.state.copyWith(
        searchQuery: 'ברורה',
        isSearching: true,
      );
      await harness.show(tester, searching);
      await harness.show(
        tester,
        searching.copyWith(isSearching: false, error: 'כשל'),
      );
      await harness.show(
        tester,
        searching.copyWith(
          isSearching: false,
          searchResults: tree.halacha.books,
        ),
      );
      expect(harness.opened, isEmpty);
      expect(harness.panels.isOpen, isTrue);
    });
  });

  group('מקלדת', () {
    testWidgets('החצים עוברים שורה־שורה ונעצרים בקצוות (#3622)', (
      tester,
    ) async {
      final tree = _tree();
      final harness = await LibraryPanelHarness.live(
        tester,
        library: tree.library,
        search: (_) => panelResults([
          ...tree.halacha.books,
          ...tree.chasidut.books,
        ]),
      );
      await harness.search(tester, 'ספר');
      final visited = [panelMarkedRow(tester)];
      for (var i = 0; i < 3; i++) {
        await harness.press(tester, LogicalKeyboardKey.arrowDown);
        visited.add(panelMarkedRow(tester));
      }
      expect(visited, ['משנה ברורה', 'ערוך השולחן', 'תניא', 'תניא']);
      for (var i = 0; i < 3; i++) {
        await harness.press(tester, LogicalKeyboardKey.arrowUp);
      }
      expect(panelMarkedRow(tester), 'משנה ברורה');
      expect(harness.focus.librarySearchFocusNode.hasFocus, isTrue);
    });

    testWidgets('Ctrl+End ו־Ctrl+Home לקצות הרשימה, ועם Shift הם של השדה', (
      tester,
    ) async {
      final tree = _tree();
      final harness = await LibraryPanelHarness.live(
        tester,
        library: tree.library,
        search: (_) => panelResults([
          ...tree.halacha.books,
          ...tree.chasidut.books,
        ]),
      );
      await harness.search(tester, 'ספר');
      const ctrl = LogicalKeyboardKey.controlLeft;
      await tester.sendKeyChord(LogicalKeyboardKey.end, const [ctrl]);
      await tester.pumpAndSettle();
      expect(panelMarkedRow(tester), 'תניא');
      await tester.sendKeyChord(LogicalKeyboardKey.home, const [
        ctrl,
        LogicalKeyboardKey.shiftLeft,
      ]);
      await tester.pumpAndSettle();
      expect(panelMarkedRow(tester), 'תניא');
      await tester.sendKeyChord(LogicalKeyboardKey.home, const [ctrl]);
      await tester.pumpAndSettle();
      expect(panelMarkedRow(tester), 'משנה ברורה');
    });

    testWidgets('חצים ו־Enter פותחים תיקייה בעץ ואז ספר שבתוכה', (
      tester,
    ) async {
      final harness = await LibraryPanelHarness.live(
        tester,
        library: _tree().library,
      );
      await harness.press(tester, LogicalKeyboardKey.arrowDown);
      await harness.press(tester, LogicalKeyboardKey.arrowDown);
      expect(panelMarkedRow(tester), 'חסידות');
      await harness.submit(tester);
      expect(panelRowTitles(tester), ['הלכה', 'חסידות', 'תניא']);
      expect(harness.panels.isOpen, isTrue);

      await harness.press(tester, LogicalKeyboardKey.arrowDown);
      await harness.submit(tester);
      expect(harness.openedTitles, ['תניא']);
      expect(harness.panels.isOpen, isFalse);
    }, variant: _desktop);

    testWidgets('Tab ומקש התפריט בשדה מגיעים לשורה המסומנת', (tester) async {
      final books = [for (var i = 0; i < 60; i++) TextBook(title: 'ספר $i')];
      final harness = await LibraryPanelHarness.live(
        tester,
        library: panelLibrary([]),
        search: (_) => panelResults(books),
      );
      await harness.search(tester, 'ספר');
      for (var i = 0; i < 25; i++) {
        await harness.press(tester, LogicalKeyboardKey.arrowDown);
      }
      expect(panelMarkedRow(tester), 'ספר 25');

      await harness.press(tester, LogicalKeyboardKey.contextMenu);
      expect(find.text('אודות הספר'), findsOneWidget);
      await harness.press(tester, LogicalKeyboardKey.escape);
      expect(find.text('אודות הספר'), findsNothing);
      expect(harness.focus.librarySearchFocusNode.hasFocus, isTrue);

      LibraryBookRow? focusedRow() => FocusManager
          .instance
          .primaryFocus
          ?.context
          ?.findAncestorWidgetOfExactType<LibraryBookRow>();
      for (var i = 0; i < 12 && focusedRow() == null; i++) {
        await harness.press(tester, LogicalKeyboardKey.tab);
      }
      expect(focusedRow()?.book.title, 'ספר 25');
      await harness.press(tester, LogicalKeyboardKey.tab);
      expect(focusedRow()?.book.title, 'ספר 26');
    }, variant: _desktop);

    testWidgets('השורה המסומנת נגללת אל תוך התצוגה', (tester) async {
      final books = [for (var i = 0; i < 60; i++) TextBook(title: 'ספר $i')];
      final harness = await LibraryPanelHarness.live(
        tester,
        library: panelLibrary([]),
        search: (_) => panelResults(books),
      );
      await harness.search(tester, 'ספר');
      for (var i = 0; i < 6; i++) {
        await harness.press(tester, LogicalKeyboardKey.pageDown);
      }
      expect(panelMarkedRow(tester), 'ספר 59');
      final list = tester.getRect(panelResultsList);
      final row = tester.getRect(panelRow('ספר 59'));
      expect(row.top, greaterThanOrEqualTo(list.top));
      expect(row.bottom, lessThanOrEqualTo(list.bottom + 0.5));
    });

    testWidgets('חץ למעלה בתוצאות משאיר את השורה מתחת לצל', (tester) async {
      final harness = await LibraryPanelHarness.live(
        tester,
        library: panelLibrary([]),
        search: (_) => panelResults([
          for (var i = 0; i < 40; i++) TextBook(title: 'ספר $i'),
        ]),
        options: const PanelOptions(size: Size(1200, 480)),
      );
      await harness.search(tester, 'ספר');
      for (var i = 0; i < 2; i++) {
        await harness.press(tester, LogicalKeyboardKey.pageDown);
      }
      for (var i = 0; i < 9; i++) {
        await harness.press(tester, LogicalKeyboardKey.arrowUp);
        final row = tester.getRect(panelRow(panelMarkedRow(tester)!));
        expect(
          row.top - tester.getRect(panelResultsList).top,
          greaterThanOrEqualTo(AppShadows.scrollEdgeExtent - 1),
        );
      }
    });

    testWidgets('Backspace בשדה מוחק תו אחד בלבד (#1061)', (tester) async {
      final tree = _tree();
      final harness = await LibraryPanelHarness.live(
        tester,
        library: tree.library,
        search: (_) => panelResults(tree.halacha.books),
      );
      await harness.search(tester, 'ברורה');
      harness.query.selection = const TextSelection.collapsed(offset: 5);
      await harness.press(tester, LogicalKeyboardKey.backspace);
      expect(harness.query.text, 'ברור');
      expect(harness.panels.isOpen, isTrue);
    });

    testWidgets('Esc סוגר את ההגדרות, ואחריו את החלונית', (tester) async {
      final harness = await LibraryPanelHarness.live(
        tester,
        library: _tree().library,
      );
      await tester.tap(find.byTooltip('הגדרות הספרייה'));
      await harness.settle(tester);
      expect(find.byType(LibrarySettingsPanel), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(LibrarySettingsPanel), findsNothing);
      expect(harness.panels.isOpen, isTrue);

      await harness.press(tester, LogicalKeyboardKey.escape);
      expect(harness.panels.isOpen, isFalse);
    }, variant: _desktop);

    testWidgets('Esc בדיאלוג מעל החלונית מחזיר את הפוקוס לשדה', (tester) async {
      final harness = await LibraryPanelHarness.live(
        tester,
        library: _tree().library,
      );
      unawaited(
        showSingleActionDialog(
          context: tester.element(panelTree),
          title: 'דיאלוג',
          content: 'תוכן',
          confirmText: 'אישור',
        ),
      );
      await tester.pumpAndSettle();
      expect(harness.focus.librarySearchFocusNode.hasFocus, isFalse);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('דיאלוג'), findsNothing);
      expect(harness.panels.isOpen, isTrue);
      expect(harness.focus.librarySearchFocusNode.hasFocus, isTrue);
    }, variant: _desktop);
  });

  group('לחצן המידע', () {
    const description = 'ביאור על שולחן ערוך אורח חיים';
    final popover = find.byKey(const ValueKey('anchored-popover'));
    Finder infoOf(String title) => find.descendant(
      of: panelRow(title),
      matching: find.byType(LibraryInfoButton),
    );

    Future<LibraryPanelHarness> pumpOpenFolder(
      WidgetTester tester, {
      Size size = const Size(1200, 900),
    }) async {
      final folder = panelCategory(
        'הלכה',
        description: 'ספרי הלכה',
        books: (self) => [
          TextBook(
            title: 'משנה ברורה',
            category: self,
            heShortDesc: 'ביאור',
            heDesc: description,
          ),
          TextBook(title: 'ערוך השולחן', category: self),
        ],
      );
      final harness = await LibraryPanelHarness.live(
        tester,
        library: panelLibrary([
          folder,
          panelCategory(
            'חסידות',
            order: 2,
            books: (self) => [TextBook(title: 'תניא', category: self)],
          ),
        ]),
        options: PanelOptions(size: size),
      );
      await tester.tap(panelRow('הלכה'));
      await harness.settle(tester);
      return harness;
    }

    testWidgets('בכל ספר, ובתיקייה רק כשיש לה תיאור', (tester) async {
      await pumpOpenFolder(tester);
      expect(infoOf('משנה ברורה'), findsOneWidget);
      expect(infoOf('ערוך השולחן'), findsOneWidget);
      expect(infoOf('הלכה'), findsOneWidget);
      expect(infoOf('חסידות'), findsNothing);
    });

    testWidgets(
      'בלי ריחוף הלחצן פעיל לקורא מסך, ונגיעה במקומו פותחת את השורה',
      (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        final harness = await pumpOpenFolder(tester);
        final node = tester.getSemantics(
          find.descendant(
            of: infoOf('משנה ברורה'),
            matching: find.byType(Icon),
          ),
        );
        expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
        semantics.dispose();

        await tester.tapAt(tester.getCenter(infoOf('משנה ברורה')));
        await harness.settle(tester);
        expect(popover, findsNothing);
        expect(harness.openedTitles, ['משנה ברורה']);
      },
      variant: _desktop,
    );

    testWidgets('בלי תפריט: בעץ נשמר מקומו מתחת לחץ, ובתוצאות אין רווח', (
      tester,
    ) async {
      final tree = _tree();
      final harness = await LibraryPanelHarness.live(
        tester,
        library: tree.library,
        search: (_) => panelResults(tree.halacha.books),
      );
      // הקצה הוא שמאל: החלונית מימין לשמאל.
      double edgeGap(String title) =>
          tester.getRect(infoOf(title)).left -
          tester.getRect(panelRow(title)).left;
      await harness.tapRow(tester, 'הלכה');
      final chevron = tester.getRect(
        find.descendant(
          of: panelRow('שולחן ערוך'),
          matching: find.byType(ExpandingChevron),
        ),
      );
      expect(
        tester.getRect(infoOf('משנה ברורה')).left,
        greaterThanOrEqualTo(chevron.right),
      );

      await harness.search(tester, 'ברורה');
      expect(edgeGap('משנה ברורה'), AppTokens.spaceSM);
    });

    testWidgets('בריחוף מוצג התיאור המלא, בלי התצוגה המקדימה', (tester) async {
      await pumpOpenFolder(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(infoOf('משנה ברורה')));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(description), findsOneWidget);
      expect(find.byType(BookPreviewContent), findsNothing);
    });

    testWidgets('הלחיצה פותחת חלון ליד השורה, ולחיצה בחוץ סוגרת רק אותו', (
      tester,
    ) async {
      final harness = await pumpOpenFolder(tester);
      await tester.tap(infoOf('משנה ברורה'));
      await harness.settle(tester);

      final row = tester.getRect(panelRow('משנה ברורה'));
      final box = tester.getRect(popover);
      expect(box.overlaps(row), isFalse);
      expect(box.top, row.top);
      expect(row.left - box.right, inInclusiveRange(0, 16));
      expect(harness.opened, isEmpty);

      // לחיצה על שורה אחרת סוגרת את החלון ואינה פותחת את הספר.
      await tester.tapAt(tester.getCenter(panelRow('ערוך השולחן')));
      await harness.settle(tester);
      expect(popover, findsNothing);
      expect(harness.panels.isOpen, isTrue);
      expect(harness.opened, isEmpty);
    });

    testWidgets('Esc סוגר רק את החלון', (tester) async {
      final harness = await pumpOpenFolder(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(infoOf('הלכה')));
      addTearDown(mouse.removePointer);
      await tester.pumpAndSettle();
      await tester.tap(infoOf('הלכה'));
      await harness.settle(tester);
      expect(popover, findsOneWidget);

      await harness.press(tester, LogicalKeyboardKey.escape);
      expect(popover, findsNothing);
      expect(harness.panels.isOpen, isTrue);
    }, variant: _desktop);

    testWidgets('"אודות הספר" בתפריט הימני פותח את אותו חלון', (tester) async {
      final harness = await pumpOpenFolder(tester);
      await harness.tapRow(tester, 'משנה ברורה', buttons: kSecondaryButton);
      await tester.tap(find.text('אודות הספר'));
      await harness.settle(tester);
      expect(popover, findsOneWidget);
      expect(
        tester
            .getRect(popover)
            .overlaps(tester.getRect(panelRow('משנה ברורה'))),
        isFalse,
      );
    });

    testWidgets('בחלון צר החלון מתחת לשורה ובתוך המסך', (tester) async {
      final harness = await pumpOpenFolder(tester, size: const Size(360, 640));
      await tester.tap(infoOf('משנה ברורה'));
      await harness.settle(tester);
      final box = tester.getRect(popover);
      expect(
        box.top,
        greaterThan(tester.getRect(panelRow('משנה ברורה')).bottom),
      );
      expect(
        (Offset.zero & const Size(360, 640)).expandToInclude(box),
        Offset.zero & const Size(360, 640),
      );
    });
  });

  group('הגדרות', () {
    testWidgets('הכפתור פותח וסוגר את ההגדרות בתוך החלונית', (tester) async {
      final harness = await LibraryPanelHarness.live(
        tester,
        library: _tree().library,
      );
      final button = find.byTooltip('הגדרות הספרייה');
      expect(find.byType(LibrarySettingsPanel), findsNothing);
      await tester.tap(button);
      await harness.settle(tester);
      expect(find.byType(LibrarySettingsPanel), findsOneWidget);
      expect(find.text('טעינת הספרייה מחדש'), findsOneWidget);
      expect(panelTree, findsOneWidget);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.byType(LibrarySettingsPanel), findsNothing);
    });
  });

  group('טעינה ושגיאה', () {
    testWidgets('שגיאת טעינה מציעה ניסיון חוזר', (tester) async {
      final harness = await LibraryPanelHarness.pump(
        tester,
        state: LibraryState(library: _tree().library, error: 'כשל'),
      );
      await tester.tap(find.text('נסה שוב'));
      expect(harness.stub.events.whereType<RefreshLibrary>(), hasLength(1));
      expect(panelTree, findsNothing);
    });

    testWidgets('בזמן חיפוש ראשון מוצג מחוון במקום העץ', (tester) async {
      await LibraryPanelHarness.pump(
        tester,
        state: LibraryState(
          library: _tree().library,
          searchQuery: 'ברורה',
          isSearching: true,
        ),
      );
      expect(find.byType(LoadingIndicator), findsOneWidget);
      expect(find.text('מחפש...'), findsOneWidget);
      expect(panelTree, findsNothing);
    });
  });
}
