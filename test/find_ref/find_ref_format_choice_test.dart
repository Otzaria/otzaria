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
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/utils/file/page_converter.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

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
    // טאב פתוח של אותו PDF נגלל רק באותה כותרת; אחרת נשאר במקומו (#6798).
    expect(tabs.opens.single.reuseOnlyAtSameLocation, isTrue);
  });

  formatTestWidgets('שורת PDF עם מקבילת טקסט מציעה רק לחצן טקסט ופותחת אותו', (
    tester,
  ) async {
    final pair = formatPair();
    final tabs = await showFormatResults(
      tester,
      results: [formatRef(pair, pdf: true)],
      library: Library(categories: [pair.category]),
    );
    final button = find.byTooltip('פתח בתצוגת טקסט');
    await pumpFormatUntil(tester, () => button.evaluate().length == 1);
    expect(find.byTooltip('פתח בתצוגת PDF'), findsNothing);
    expect(find.byIcon(OtzariaIcons.document_bullet_list_24_regular), findsOne);
    await tester.tap(button);
    await pumpFormatUntil(tester, () => tabs.opens.isNotEmpty);
    final tab = tabs.opens.single.tab as TextBookTab;
    expect(tab.book, same(pair.text));
    expect(tab.index, 20);
    expect(tabs.opens.single.navigateToPositionIfReused, isTrue);
    expect(tabs.opens.single.reuseOnlyAtSameLocation, isTrue);
  });

  formatTestWidgets('לחצן טקסט מכבד סימנייה נוספת באותו עמוד PDF', (
    tester,
  ) async {
    final pair = formatPair();
    pdfAnchorsReaderForTesting = (_) async => const [
      (page: 7, ref: 'פרק א'),
      (page: 7, ref: 'פרק ב'),
      (page: 12, ref: 'פרק ג'),
    ];
    final tabs = await showFormatResults(
      tester,
      results: [formatRef(pair, pdf: true)],
      library: Library(categories: [pair.category]),
    );
    await tester.tap(find.byTooltip('פתח בתצוגת טקסט'));
    await pumpFormatUntil(tester, () => tabs.opens.isNotEmpty);
    expect((tabs.opens.single.tab as TextBookTab).index, 20);
  });

  formatTestWidgets('שורת PDF עם כותרת קודמת לא מקבלת לחצן מהקטלוג החדש', (
    tester,
  ) async {
    final pair = formatPair(title: 'כותרת חדשה');
    final stale = formatRef(pair, pdf: true, bookOnly: true).copyWith(
      title: 'כותרת קודמת',
      reference: 'כותרת קודמת',
    );
    await showFormatResults(
      tester,
      results: [stale],
      library: Library(categories: [pair.category]),
    );
    expect(find.text(stale.reference), findsOneWidget);
    expect(find.byTooltip('פתח בתצוגת טקסט'), findsNothing);
  });

  formatTestWidgets('שורת PDF בלי מקבילת טקסט אינה מציעה לחצן', (tester) async {
    final pair = formatPair();
    pair.category.books.remove(pair.text);
    await showFormatResults(
      tester,
      results: [formatRef(pair, pdf: true)],
      library: Library(categories: [pair.category]),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byTooltip('פתח בתצוגת PDF'), findsNothing);
    expect(find.byTooltip('פתח בתצוגת טקסט'), findsNothing);
  });

  formatTestWidgets('לחצן ה-PDF נמצא משמאל לשאר הלחצנים בשורה', (tester) async {
    final pair = formatPair();
    await showFormatResults(
      tester,
      results: [formatRef(pair)],
      library: Library(categories: [pair.category]),
    );
    final pdf = find.byTooltip('פתח בתצוגת PDF');
    await pumpFormatUntil(tester, () => pdf.evaluate().length == 1);
    final title = find.text(formatRef(pair).reference);
    // בממשק RTL הלחצנים נמצאים משמאל לכותרת, ולחצן ה-PDF הוא הקיצוני.
    expect(tester.getCenter(pdf).dx, lessThan(tester.getCenter(title).dx));
    // הלחצן של המפרשים שומר את מקומו גם כשהרשימה עוד לא נטענה.
    final commentators = find.byTooltip(
      'הצג מפרשים זמינים',
      skipOffstage: false,
    );
    expect(commentators, findsOneWidget);
    expect(
      tester.getCenter(pdf).dx,
      lessThan(tester.getCenter(commentators).dx),
    );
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

  formatTestWidgets('מהדורת הטקסט באה ממקור שורת ה-PDF כשנתיב הקובץ משותף', (
    tester,
  ) async {
    final first = formatPair(source: BookSource.attached('first'));
    final second = formatPair(source: BookSource.attached('second'));
    final pdf = PdfBook(
      id: second.pdf.id,
      title: second.pdf.title,
      path: first.pdf.path,
      source: second.pdf.source,
      category: second.category,
    );
    second.category.books
      ..remove(second.pdf)
      ..add(pdf);
    final tabs = await showFormatResults(
      tester,
      results: [
        formatRef(
          (text: second.text, pdf: pdf, category: second.category),
          pdf: true,
          bookOnly: true,
        ),
      ],
      library: Library(categories: [first.category, second.category]),
    );
    await tester.tap(find.byTooltip('פתח בתצוגת טקסט'));
    await pumpFormatUntil(tester, () => tabs.opens.isNotEmpty);
    expect((tabs.opens.single.tab as TextBookTab).book, same(second.text));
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
    expect(tabs.opens.single.reuseOnlyAtSameLocation, isTrue);
  });

  // שני PDF באותה כותרת ובאותו מקור, במדפים אחרים: זהות המהדורה אינה ידועה,
  // ולכן אין לחצן, ולא המועמד הראשון לפי סדר הסריקה (#7655).
  for (final pdfRow in [false, true]) {
    formatTestWidgets(
      pdfRow
          ? 'שורת PDF עם שתי מקבילות טקסט במדפים אחרים אינה מציעה לחצן'
          : 'שתי מהדורות PDF במדפים אחרים: אין לחצן PDF',
      (tester) async {
        final pair = formatPair();
        final shelves = [
          for (final name in ['סריקות א', 'סריקות ב'])
            Category(
              title: name,
              description: '',
              shortDescription: '',
              order: 0,
              subCategories: [],
              books: [],
              parent: null,
            ),
        ];
        if (pdfRow) {
          pair.category.books.remove(pair.text);
          for (final (i, shelf) in shelves.indexed) {
            shelf.books.add(
              TextBook(
                id: 300 + i,
                title: pair.text.title,
                category: shelf,
                categoryId: 300 + i,
              ),
            );
          }
        } else {
          pair.category.books.remove(pair.pdf);
          for (final (i, shelf) in shelves.indexed) {
            shelf.books.add(
              PdfBook(
                id: 400 + i,
                title: pair.text.title,
                path: '/find-ref-format/shelf-$i.pdf',
                category: shelf,
              ),
            );
          }
        }
        final ref = formatRef(pair, pdf: pdfRow);
        await showFormatResults(
          tester,
          results: [ref],
          library: Library(categories: [pair.category, ...shelves]),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byTooltip('פתח בתצוגת PDF'), findsNothing);
        expect(find.byTooltip('פתח בתצוגת טקסט'), findsNothing);
      },
    );
  }

  formatTestWidgets('מהדורת PDF יחידה במדף אחר עדיין מוצעת', (tester) async {
    final pair = formatPair();
    pair.category.books.remove(pair.pdf);
    final shelf = Category(
      title: 'סריקות',
      description: '',
      shortDescription: '',
      order: 0,
      subCategories: [],
      books: [],
      parent: null,
    );
    final pdf = PdfBook(
      id: 500,
      title: pair.text.title,
      path: pair.pdf.path,
      category: shelf,
    );
    shelf.books.add(pdf);
    final tabs = await showFormatResults(
      tester,
      results: [formatRef(pair)],
      library: Library(categories: [pair.category, shelf]),
    );
    final button = find.byTooltip('פתח בתצוגת PDF');
    await pumpFormatUntil(tester, () => button.evaluate().length == 1);
    await tester.tap(button);
    await pumpFormatUntil(tester, () => tabs.opens.isNotEmpty);
    expect((tabs.opens.single.tab as PdfBookTab).book, same(pdf));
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

  formatTestWidgets('לחצן מדור קטלוג קודם אינו פותח מהדורה מהקטלוג החדש', (
    tester,
  ) async {
    final pair = formatPair();
    final tabs = await showFormatResults(
      tester,
      results: [formatRef(pair, bookOnly: true)],
      library: Library(categories: [pair.category]),
    );
    final button = find.byTooltip('פתח בתצוגת PDF');
    expect(button, findsOneWidget);
    final replacement = formatPair();
    DataRepository.instance.library = Future.value(
      Library(categories: [replacement.category]),
    );
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(tabs.opens, isEmpty);
    expect(find.byType(FindRefDialog), findsOneWidget);
  });
}
