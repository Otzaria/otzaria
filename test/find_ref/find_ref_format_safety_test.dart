import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/utils/file/page_converter.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';

import 'helpers/find_ref_format_harness.dart';

class _EditionWithToc extends TextBook {
  _EditionWithToc() : super(id: 202, title: 'בראשית', categoryId: 202);

  @override
  Future<List<TocEntry>> get tableOfContents async => [
    TocEntry(text: 'פרק א', index: 0),
    TocEntry(text: 'פרק ב', index: 60),
    TocEntry(text: 'פרק ג', index: 120),
  ];
}

void main() {
  setUpAll(setUpFormatTests);
  setUp(resetFormatTest);

  for (final sourcePdf in [false, true]) {
    formatTestWidgets(
      'אין מיפוי אמין: הודעה ופתיחת ברירת מחדל, PDF מקור=$sourcePdf',
      (tester) async {
        final pair = formatPair();
        pdfAnchorsReaderForTesting = (_) async => [];
        final tabs = await showFormatResults(
          tester,
          results: [formatRef(pair, pdf: sourcePdf)],
          library: Library(categories: [pair.category]),
        );
        await tester.tap(
          find.byTooltip(sourcePdf ? 'פתח בתצוגת טקסט' : 'פתח בתצוגת PDF'),
        );
        await pumpFormatUntil(tester, () => tabs.opens.isNotEmpty);
        final open = tabs.opens.single;
        expect(open.navigateToPositionIfReused, isFalse);
        expect(open.matchBookOnly, isTrue);
        if (sourcePdf) {
          final tab = open.tab as TextBookTab;
          expect(tab.index, 0);
          expect(tab.linkSelectedLine, isNull);
          expect(find.text('לא נמצא מיקום תואם בטקסט'), findsOneWidget);
        } else {
          expect((open.tab as PdfBookTab).pageNumber, 1);
          expect(find.text('לא נמצא מיקום תואם ב-PDF'), findsOneWidget);
        }
        // Flutter מאמת timers לפני addTearDown; המשוב כבר נבדק, ולכן מסתירים כאן.
        UiSnack.hide();
        await tester.pump();
      },
    );
  }

  formatTestWidgets('תוצאת ספר בלבד ממשיכה מהיסטוריית המהדורה שנבחרה', (
    tester,
  ) async {
    final pair = formatPair();
    var anchorReads = 0;
    pdfAnchorsReaderForTesting = (_) async {
      anchorReads++;
      return formatAnchors;
    };
    final tabs = await showFormatResults(
      tester,
      results: [formatRef(pair, bookOnly: true)],
      library: Library(categories: [pair.category]),
      history: [Bookmark(ref: pair.pdf.title, book: pair.pdf, index: 12)],
    );
    await tester.tap(find.byTooltip('פתח בתצוגת PDF'));
    await pumpFormatUntil(tester, () => tabs.opens.isNotEmpty);
    expect((tabs.opens.single.tab as PdfBookTab).pageNumber, 12);
    expect(tabs.opens.single.navigateToPositionIfReused, isFalse);
    expect(anchorReads, 0);
  });

  formatTestWidgets('Tab ו-Enter מפעילים את בחירת הפורמט ולא את פתיחת השורה', (
    tester,
  ) async {
    final pair = formatPair();
    final tabs = await showFormatResults(
      tester,
      results: [formatRef(pair)],
      library: Library(categories: [pair.category]),
    );
    bool formatHasFocus() =>
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<ActionButton>()
            ?.tooltip ==
        'פתח בתצוגת PDF';
    for (var i = 0; i < 15 && !formatHasFocus(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(formatHasFocus(), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await pumpFormatUntil(tester, () => tabs.opens.isNotEmpty);
    expect((tabs.opens.single.tab as PdfBookTab).pageNumber, 7);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  formatTestWidgets('שתי הפניות לאותו ספר חולקות חיפוש מלווה אחד', (
    tester,
  ) async {
    final pair = formatPair();
    final first = formatRef(pair);
    final library = CountingFormatLibrary(categories: [pair.category]);
    await showFormatResults(
      tester,
      results: [
        first,
        first.copyWith(reference: '${pair.text.title} פרק ג', segment: 40),
      ],
      library: library,
    );
    expect(find.byTooltip('פתח בתצוגת PDF'), findsNWidgets(2));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(library.companionLookups, 1);
  });

  formatTestWidgets('מלווה שנוסף בדור קטלוג חדש אינו נשאר חסר במטמון', (
    tester,
  ) async {
    final oldPair = formatPair();
    oldPair.category.books.remove(oldPair.pdf);
    final ref = formatRef(oldPair);
    final tabs = await showFormatResults(
      tester,
      results: [ref],
      library: Library(categories: [oldPair.category]),
    );
    expect(find.byTooltip('פתח בתצוגת PDF'), findsNothing);
    final newPair = formatPair();
    DataRepository.instance.library = Future.value(
      Library(categories: [newPair.category]),
    );
    await tester.enterText(find.byType(TextField), 'בר נוסף');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.byTooltip('פתח בתצוגת PDF'), findsOneWidget);
    await tester.tap(find.byTooltip('פתח בתצוגת PDF'));
    await pumpFormatUntil(tester, () => tabs.opens.isNotEmpty);
    expect((tabs.opens.single.tab as PdfBookTab).book, same(newPair.pdf));
  });

  formatTestWidgets('זהות מלווה עמומה באותה קטגוריה אינה מנוחשת', (
    tester,
  ) async {
    final pair = formatPair();
    pair.category.books.add(
      PdfBook(
        id: 999,
        title: pair.text.title,
        path: '/find-ref-format/another.pdf',
        category: pair.category,
      ),
    );
    await showFormatResults(
      tester,
      results: [formatRef(pair)],
      library: Library(categories: [pair.category]),
    );
    expect(find.byTooltip('פתח בתצוגת PDF'), findsNothing);
  });

  formatTestWidgets('מיפוי PDF מכבד מהדורת טקסט שכבר נבחרה', (tester) async {
    final pair = formatPair();
    final library = CountingFormatLibrary(categories: [pair.category]);
    await showFormatResults(
      tester,
      results: [formatRef(pair, pdf: true)],
      library: library,
    );
    final lookups = library.companionLookups;
    int? position;
    var completed = false;
    unawaited(
      pdfToTextPage(pair.pdf, const [], 7, textBook: _EditionWithToc()).then((
        value,
      ) {
        position = value;
        completed = true;
      }),
    );
    await pumpFormatUntil(tester, () => completed);
    expect(position, 60);
    expect(library.companionLookups, lookups);
  });
}
