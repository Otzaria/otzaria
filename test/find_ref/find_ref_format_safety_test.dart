import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/find_ref/repository/find_ref_format_resolver.dart';
import 'package:otzaria/find_ref/repository/library_book_index.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/utils/file/page_converter.dart';

import 'helpers/find_ref_format_harness.dart';

void main() {
  setUpAll(setUpFormatTests);
  setUp(resetFormatTest);

  formatTestWidgets('אין מיפוי אמין: הודעה ופתיחת ברירת מחדל', (tester) async {
    final pair = formatPair();
    pdfAnchorsReaderForTesting = (_) async => [];
    final tabs = await showFormatResults(
      tester,
      results: [formatRef(pair)],
      library: Library(categories: [pair.category]),
    );
    await tester.tap(find.byTooltip('פתח בתצוגת PDF'));
    await pumpFormatUntil(tester, () => tabs.opens.isNotEmpty);
    final open = tabs.opens.single;
    expect(open.navigateToPositionIfReused, isFalse);
    expect(open.matchBookOnly, isTrue);
    expect((open.tab as PdfBookTab).pageNumber, 1);
    expect(find.text('לא נמצא מיקום תואם ב-PDF'), findsOneWidget);
    // Flutter מאמת timers לפני addTearDown; המשוב כבר נבדק, ולכן מסתירים כאן.
    UiSnack.hide();
    await tester.pump();
  });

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
            ?.findAncestorWidgetOfExactType<IconButton>()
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

  formatTestWidgets('ספרים שונים חולקים סריקת ספרייה אחת', (tester) async {
    final genesis = formatPair();
    final exodus = formatPair(title: 'שמות', id: 201);
    final library = CountingFormatLibrary(
      categories: [genesis.category, exodus.category],
    );
    await showFormatResults(
      tester,
      results: [formatRef(genesis), formatRef(exodus)],
      library: library,
    );
    expect(find.byTooltip('פתח בתצוגת PDF'), findsNWidgets(2));
    expect(library.companionLookups, 2);
    expect(library.titleIndexBuilds, 1);
  });

  test('שני חלונות חולקים אינדקס כותרות אחד לאותו קטלוג', () async {
    final pair = formatPair();
    final library = CountingFormatLibrary(categories: [pair.category]);
    DataRepository.instance.library = Future.value(library);

    final first = FindRefFormatResolver(FindRefBookIndexCache());
    final second = FindRefFormatResolver(FindRefBookIndexCache());
    final ref = formatRef(pair);
    final identity = DataRepository.instance.libraryCacheIdentity;
    expect(
      (await first.otherEditionCatalog(ref))?.catalogIdentity,
      same(identity),
    );
    expect(
      (await second.otherEditionCatalog(ref))?.catalogIdentity,
      same(identity),
    );
    await const HiddenLibraryStore().save(
      HiddenLibrarySelection(bookKeys: {PerBookSettings.bookKey(pair.pdf)}),
    );
    expect(await first.otherEditionCatalog(ref), isNull);
    expect(await second.otherEditionCatalog(ref), isNull);
    expect(library.titleIndexBuilds, 1);
  });

  formatTestWidgets('פתיחת טקסט ממדף אחר משתמשת במהדורה שכבר נמצאה', (
    tester,
  ) async {
    final pair = formatPair();
    pair.category.books.remove(pair.pdf);
    final pdfShelf = formatPair(title: 'סריקות').category..books.clear();
    final pdf = PdfBook(
      id: pair.pdf.id,
      title: pair.text.title,
      path: pair.pdf.path,
      category: pdfShelf,
    );
    pdfShelf.books.add(pdf);
    final library = CountingFormatLibrary(
      categories: [pair.category, pdfShelf],
    );

    final tabs = await showFormatResults(
      tester,
      results: [
        formatRef((text: pair.text, pdf: pdf, category: pdfShelf), pdf: true),
      ],
      library: library,
    );
    await tester.tap(find.byTooltip('פתח בתצוגת טקסט'));
    await pumpFormatUntil(tester, () => tabs.opens.isNotEmpty);
    final tab = tabs.opens.single.tab as TextBookTab;
    expect(tab.book, same(pair.text));
    expect(tab.index, 20);
    expect(library.companionTreeScans, 0);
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
}
