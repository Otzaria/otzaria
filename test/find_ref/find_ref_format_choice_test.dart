import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/find_ref/view/find_ref_dialog.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/utils/file/page_converter.dart';

import 'helpers/find_ref_format_harness.dart';

void main() {
  setUpAll(setUpFormatTests);
  setUp(resetFormatTest);

  formatTestWidgets('PDF פותח את המהדורה והמיקום המקבילים בלי לשנות העדפה', (
    tester,
  ) async {
    final pair = formatPair();
    final tabs = await showFormatResults(
      tester,
      results: [formatRef(pair)],
      library: Library(categories: [pair.category]),
    );
    expect(find.byTooltip('פתח בתצוגת PDF'), findsOneWidget);
    await tester.tap(find.byTooltip('פתח בתצוגת PDF'));
    await pumpFormatUntil(tester, () => tabs.opens.isNotEmpty);
    final tab = tabs.opens.single.tab as PdfBookTab;
    expect(tab.book, same(pair.pdf));
    expect(tab.pageNumber, 7);
    expect(tab.requiresStableLayout, isTrue);
    expect(tabs.opens.single.navigateToPositionIfReused, isTrue);
  });

  formatTestWidgets('שורת PDF אינה מציעה לחצן פתיחה אחר', (tester) async {
    final pair = formatPair();
    await showFormatResults(
      tester,
      results: [formatRef(pair, pdf: true)],
      library: Library(categories: [pair.category]),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byTooltip('פתח בתצוגת PDF'), findsNothing);
    expect(find.byTooltip('פתח בתצוגת טקסט'), findsNothing);
  });

  formatTestWidgets('מזהה זהה במקור רשמי ואישי אינו מחליף מהדורה', (
    tester,
  ) async {
    final official = formatPair();
    final personal = formatPair(source: BookSource.user);
    final tabs = await showFormatResults(
      tester,
      results: [formatRef(personal)],
      library: Library(categories: [official.category, personal.category]),
    );
    expect(find.byTooltip('פתח בתצוגת PDF'), findsOneWidget);
    await tester.tap(find.byTooltip('פתח בתצוגת PDF'));
    await pumpFormatUntil(tester, () => tabs.opens.isNotEmpty);
    expect((tabs.opens.single.tab as PdfBookTab).book, same(personal.pdf));
  });

  formatTestWidgets('שורה ראשונה ממופה לעמוד ראשון ואינה חוזרת להיסטוריה', (
    tester,
  ) async {
    final pair = formatPair();
    final tabs = await showFormatResults(
      tester,
      results: [formatRef(pair, position: 0)],
      library: Library(categories: [pair.category]),
      history: [Bookmark(ref: pair.pdf.title, book: pair.pdf, index: 12)],
    );
    expect(find.byTooltip('פתח בתצוגת PDF'), findsOneWidget);
    await tester.tap(find.byTooltip('פתח בתצוגת PDF'));
    await pumpFormatUntil(tester, () => tabs.opens.isNotEmpty);
    expect((tabs.opens.single.tab as PdfBookTab).pageNumber, 1);
    expect(tabs.opens.single.navigateToPositionIfReused, isTrue);
  });

  formatTestWidgets('לחיצה רגילה נשארת טקסט גם כשמוצע PDF', (tester) async {
    final pair = formatPair();
    final ref = formatRef(pair);
    final tabs = await showFormatResults(
      tester,
      results: [ref],
      library: Library(categories: [pair.category]),
    );
    await tester.tap(find.text(ref.reference));
    await pumpFormatUntil(tester, () => tabs.opens.isNotEmpty);
    expect((tabs.opens.single.tab as TextBookTab).book, same(pair.text));
    expect((tabs.opens.single.tab as TextBookTab).index, 20);
  });

  for (final hidden in [false, true]) {
    formatTestWidgets(
      hidden
          ? 'מלווה מוסתר אינו מוצע'
          : 'ספר בלי מלווה נשאר זמין בפתיחה הרגילה',
      (tester) async {
        final pair = formatPair();
        if (hidden) {
          await const HiddenLibraryStore().save(
            HiddenLibrarySelection(
              bookKeys: {PerBookSettings.bookKey(pair.pdf)},
            ),
          );
        } else {
          pair.category.books.remove(pair.pdf);
        }
        final ref = formatRef(pair);
        final tabs = await showFormatResults(
          tester,
          results: [ref],
          library: Library(categories: [pair.category]),
        );
        expect(find.byTooltip('פתח בתצוגת PDF'), findsNothing);
        expect(find.byTooltip('פתח בתצוגת טקסט'), findsNothing);
        await tester.tap(find.text(ref.reference));
        await pumpFormatUntil(tester, () => tabs.opens.isNotEmpty);
        expect((tabs.opens.single.tab as TextBookTab).index, 20);
      },
    );
  }

  for (final interruption in ['close', 'query', 'route', 'catalog']) {
    formatTestWidgets('מיפוי מאוחר אינו פותח תוצאה לאחר $interruption', (
      tester,
    ) async {
      final pair = formatPair();
      final gate = Completer<List<({int page, String ref})>>();
      var started = false;
      pdfAnchorsReaderForTesting = (_) {
        started = true;
        return gate.future;
      };
      final tabs = await showFormatResults(
        tester,
        results: [formatRef(pair)],
        library: Library(categories: [pair.category]),
      );
      expect(find.byTooltip('פתח בתצוגת PDF'), findsOneWidget);
      await tester.tap(find.byTooltip('פתח בתצוגת PDF'));
      await pumpFormatUntil(tester, () => started);
      switch (interruption) {
        case 'close':
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        case 'query':
          await tester.enterText(find.byType(TextField), 'שאילתה אחרת');
        case 'route':
          unawaited(
            showDialog<void>(
              context: tester.element(find.byType(FindRefDialog)),
              builder: (_) => const AlertDialog(content: Text('חלון אחר')),
            ),
          );
          // מיפוי ה-PDF עוד מושהה, ולכן מחוון הטעינה אינו אמור להתייצב.
          await tester.pump(const Duration(milliseconds: 400));
        case 'catalog':
          DataRepository.instance.library = Future.value(
            Library(categories: []),
          );
      }
      gate.complete(formatAnchors);
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tabs.opens, isEmpty);
      if (interruption == 'route') {
        expect(find.text('חלון אחר'), findsOneWidget);
        AppWindowKeys.current.navigator.currentState!.pop();
        await tester.pumpAndSettle();
        expect(find.byType(FindRefDialog), findsOneWidget);
      }
    });
  }
}
