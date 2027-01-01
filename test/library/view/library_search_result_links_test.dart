import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/library/hidden/hidden_library_filter.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/theme/theme_exports.dart';

import '../../test_helpers/memory_cache_provider.dart';
import 'library_panel_harness.dart';

const _eliyahu = 'רבי אליהו';
const _karo = 'רבי יוסף קארו';

/// שם מחבר אמיתי מהקטלוג שיש בו ", " — אינו שני מחברים.
const _teitelbaum = 'הרב יואל טייטלבוים, האדמו"ר מסאטמר';

({Library library, Map<String, Book> books}) _tree() {
  final halacha = panelCategory(
    'הלכה',
    books: (self) => [
      TextBook(title: 'שולחן ערוך', author: _karo, category: self),
      TextBook(title: 'ערוך השולחן', author: 'רבי יחיאל מיכל', category: self),
      TextBook(title: 'ספר א', author: _eliyahu, category: self),
      TextBook(
        title: 'ספר ב',
        author: '$_eliyahu, $_teitelbaum',
        authorNames: const [_eliyahu, _teitelbaum],
        category: self,
      ),
      TextBook(title: 'ספר ג', author: _teitelbaum, category: self),
    ],
  );
  panelCategory(
    'טור',
    parent: halacha,
    books: (self) => [
      TextBook(
        title: 'ארבעה טורים',
        author: 'רבי יעקב בן אשר',
        category: self,
      ),
      TextBook(title: 'בית יוסף', author: _karo, category: self),
    ],
  );
  final library = panelLibrary([halacha]);
  return (
    library: library,
    books: {for (final book in library.getAllBooks()) book.title: book},
  );
}

/// הקישור בשורת הנתיב או המחבר של [bookTitle].
Finder _link(String bookTitle, String text) =>
    find.descendant(of: panelRow(bookTitle), matching: find.text(text));

/// קישורי הקטגוריה והמחבר בתוצאות החיפוש בספרייה (issue #4231).
void main() {
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  Future<LibraryPanelHarness> pump(
    WidgetTester tester, {
    List<String> results = const ['בית יוסף', 'ערוך השולחן'],
    List<Book>? books,
    bool hideBook = false,
    PanelOptions options = const PanelOptions(),
  }) async {
    final tree = _tree();
    final harness = await LibraryPanelHarness.live(
      tester,
      library: hideBook
          ? filterHiddenFromLibrary(
              tree.library,
              HiddenLibrarySelection(
                bookKeys: {
                  PerBookSettings.bookKey(tree.books['ארבעה טורים']!),
                },
              ),
            )
          : tree.library,
      search: (_) => panelResults(
        books ?? [for (final title in results) tree.books[title]!],
      ),
      options: options,
    );
    await harness.search(tester, 'יוסף');
    return harness;
  }

  void expectOnlyAuthor(
    LibraryPanelHarness harness,
    String author,
    List<String> titles,
  ) {
    expect(harness.library.state.authorFilter, author);
    expect(
      harness.library.state.searchResults!.map((book) => book.title),
      unorderedEquals(titles),
    );
    expect(harness.opened, isEmpty);
    expect(harness.panels.isOpen, isTrue);
  }

  for (final (folder, marked) in [('טור', 'טור'), ('הלכה', 'הלכה')]) {
    testWidgets('לחיצה על "$folder" בנתיב מציגה את התיקייה בעץ', (
      tester,
    ) async {
      final harness = await pump(tester);
      await tester.tap(_link('בית יוסף', folder));
      await harness.settle(tester);

      expect(harness.library.state.searchResults, isNull);
      expect(harness.query.text, isEmpty);
      expect(panelMarkedRow(tester), marked);
      expect(panelRowWidget(tester, marked).isExpanded, isTrue);
      expect(harness.opened, isEmpty);
    });
  }

  testWidgets('קישור לתיקייה משתמש בעץ המסונן ואינו מציג ספר מוסתר', (
    tester,
  ) async {
    final harness = await pump(tester, hideBook: true);
    await tester.tap(_link('בית יוסף', 'טור'));
    await harness.settle(tester);
    expect(panelMarkedRow(tester), 'טור');
    expect(find.text('בית יוסף'), findsOneWidget);
    expect(find.text('ארבעה טורים'), findsNothing);
  });

  testWidgets("לחיצה על המחבר מציגה את כל ספריו, והצ'יפ מנקה", (tester) async {
    final harness = await pump(tester);
    expect(find.text('שולחן ערוך'), findsNothing);
    await tester.tap(_link('בית יוסף', _karo));
    await harness.settle(tester);
    expectOnlyAuthor(harness, _karo, ['בית יוסף', 'שולחן ערוך']);
    expect(find.text('מחבר: $_karo'), findsOneWidget);

    await tester.tap(find.byTooltip('נקה סינון'));
    await harness.settle(tester);
    expect(harness.library.state.authorFilter, isNull);
    expect(panelTree, findsOneWidget);
    expect(find.text('מחבר: $_karo'), findsNothing);
  });

  testWidgets('קישור המחבר פועל גם על ספר בעץ', (tester) async {
    final harness = await LibraryPanelHarness.live(
      tester,
      library: _tree().library,
    );
    await harness.tapRow(tester, 'הלכה');
    await tester.tap(_link('שולחן ערוך', _karo));
    await harness.settle(tester);
    expectOnlyAuthor(harness, _karo, ['בית יוסף', 'שולחן ערוך']);
  });

  testWidgets('Tab מהשורה מגיע לקישורי המחבר והתיקיות, ו־Enter מפעיל', (
    tester,
  ) async {
    final harness = await pump(tester);
    Focus.of(tester.element(find.text('בית יוסף'))).requestFocus();
    await tester.pump();
    for (final text in [_karo, 'הלכה', 'טור']) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(
        Focus.of(tester.element(_link('בית יוסף', text))).hasPrimaryFocus,
        isTrue,
        reason: text,
      );
    }
    await harness.press(tester, LogicalKeyboardKey.enter);
    expect(panelMarkedRow(tester), 'טור');
    expect(harness.opened, isEmpty);
  });

  testWidgets('Enter על קישור המחבר מציג את ספריו ואינו פותח את השורה', (
    tester,
  ) async {
    final harness = await pump(tester);
    Focus.of(tester.element(_link('בית יוסף', _karo))).requestFocus();
    await tester.pump();
    await harness.press(tester, LogicalKeyboardKey.enter);
    expectOnlyAuthor(harness, _karo, ['בית יוסף', 'שולחן ערוך']);
  });

  testWidgets('לחיצה על שם הספר פותחת אותו ואינה מפעילה קישור', (tester) async {
    final harness = await pump(tester);
    await tester.tap(find.text('ערוך השולחן'));
    await harness.settle(tester);
    expect(harness.openedTitles, ['ערוך השולחן']);
    expect(harness.library.state.authorFilter, isNull);
  });

  testWidgets('לחיצה ימנית או ארוכה על קישור פותחת את תפריט הספר', (
    tester,
  ) async {
    final harness = await pump(tester);
    final author = _link('בית יוסף', _karo);
    Future<void> expectMenu() async {
      await harness.settle(tester);
      expect(find.text('פתיחה ברקע'), findsOneWidget);
      expect(harness.library.state.authorFilter, isNull);
      await harness.press(tester, LogicalKeyboardKey.escape);
      expect(find.text('פתיחה ברקע'), findsNothing);
    }

    await tester.tap(
      author,
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await expectMenu();
    await tester.longPress(author);
    await expectMenu();
  });

  group('ספר של כמה מחברים', () {
    const shared = ['ספר א', 'ספר ב'];

    testWidgets('קישור נפרד לכל מחבר, וכל אחד מציג את ספריו', (tester) async {
      final harness = await pump(tester, results: shared);
      expect(_link('ספר ב', _eliyahu), findsOneWidget);
      expect(_link('ספר ב', _teitelbaum), findsOneWidget);
      expect(find.text('$_eliyahu, $_teitelbaum'), findsNothing);
      expect(find.byTooltip('כל ספרי המחבר'), findsNWidgets(3));

      await tester.tap(_link('ספר ב', _teitelbaum));
      await harness.settle(tester);
      expectOnlyAuthor(harness, _teitelbaum, ['ספר ב', 'ספר ג']);
      expect(find.text('מחבר: $_teitelbaum'), findsOneWidget);
    });

    testWidgets('המחבר של ספר יחיד מציג גם את הספר המשותף', (tester) async {
      final harness = await pump(tester, results: shared);
      await tester.tap(_link('ספר א', _eliyahu));
      await harness.settle(tester);
      expectOnlyAuthor(harness, _eliyahu, shared);
    });

    for (final (label, seed, brightness) in [
      ('בהיר', AppSeedColors.defaultLight, Brightness.light),
      ('כהה', AppSeedColors.defaultDark, Brightness.dark),
      ('לבן', AppSeedColors.white, Brightness.light),
    ]) {
      testWidgets('שני המחברים נגישים במקלדת במסך צר ובערכת $label', (
        tester,
      ) async {
        final harness = await pump(
          tester,
          results: shared,
          options: PanelOptions(
            size: const Size(360, 900),
            textScale: 1.3,
            theme: panelTheme(seed: seed, brightness: brightness),
          ),
        );
        final first = _link('ספר ב', _eliyahu);
        final second = _link('ספר ב', _teitelbaum);
        expect(first.hitTestable(), findsOneWidget);
        expect(second.hitTestable(), findsOneWidget);
        expect(
          tester.getRect(first).left,
          greaterThan(tester.getRect(second).right),
        );

        Focus.of(tester.element(find.text('ספר ב'))).requestFocus();
        await tester.pump();
        for (final author in [first, second]) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          expect(Focus.of(tester.element(author)).hasPrimaryFocus, isTrue);
        }
        await harness.press(tester, LogicalKeyboardKey.space);
        expectOnlyAuthor(harness, _teitelbaum, ['ספר ב', 'ספר ג']);
      });
    }
  });

  testWidgets('PDF מקומי מקטלוג היברובוקס אינו מקשר לספרי המחבר באוצריא', (
    tester,
  ) async {
    final results = FileSystemData.mapHebrewBooksToLocal(
      [
        ExternalLibraryBook(
          id: 42,
          title: 'בית יוסף מהיברובוקס',
          author: _karo,
          topics: 'הלכה, טור',
          externalLibraryId: 'hb:42',
          link: 'https://hebrewbooks.org/42',
        ),
      ],
      {'42.pdf': '/hebrewbooks/42.pdf'},
    );
    expect(results.single, isA<PdfBook>());
    await pump(tester, books: results);

    expect(_link('בית יוסף מהיברובוקס', _karo), findsOneWidget);
    expect(_link('בית יוסף מהיברובוקס', 'הלכה, טור'), findsOneWidget);
    expect(find.byTooltip('כל ספרי המחבר'), findsNothing);
    expect(find.byTooltip('הצג את התיקייה בעץ'), findsNothing);
  });
}
