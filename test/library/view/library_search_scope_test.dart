import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/view/library_rows.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';

import '../../support/golden_fonts.dart';
import '../../test_helpers/memory_cache_provider.dart';
import 'library_panel_harness.dart';

const _query = 'בראשית';
const _author = 'רש"י';
const _primaryTitle = 'ביאור לבראשית';
const _sameAuthorTitle = 'עיונים בבראשית';
const _descendantTitle = 'חידושים לבראשית';
const _otherTitle = 'דרשות לבראשית';
const _byAuthor = 'צמצם לפי מחבר';
const _byCategory = 'צמצם לפי קטגוריה';
const _categoryChip = 'קטגוריה: /תנ״ך/פירושים';

typedef _Fixture = ({LibraryPanelHarness panel, List<Book> books});

Future<_Fixture> _pump(
  WidgetTester tester, {
  String? author = _author,
  List<String>? authorNames,
  String categoryTitle = 'פירושים',
  bool includeCategories = false,
  PanelOptions options = const PanelOptions(textScale: 1.3),
}) async {
  final tanach = panelCategory('תנ״ך');
  final midrash = panelCategory('מדרש', order: 2);
  final first = panelCategory(
    categoryTitle,
    parent: tanach,
    books: (self) => [
      TextBook(
        title: _primaryTitle,
        category: self,
        author: author,
        authorNames: authorNames,
      ),
    ],
  );
  final other = panelCategory(
    'פירושים',
    parent: midrash,
    books: (self) => [
      TextBook(title: _sameAuthorTitle, category: self, author: _author),
      TextBook(title: _otherTitle, category: self, author: 'אבן עזרא'),
    ],
  );
  final descendant = panelCategory(
    'הרחבות',
    parent: first,
    books: (self) => [
      TextBook(title: _descendantTitle, category: self, author: 'רמב״ן'),
    ],
  );
  final books = [
    first.books.single,
    other.books.first,
    descendant.books.single,
    other.books.last,
  ];
  final panel = await LibraryPanelHarness.live(
    tester,
    library: panelLibrary([tanach, midrash]),
    options: options,
    search: (query) => switch (query) {
      _query => panelResults(
        books,
        categories: includeCategories ? [first, descendant, other] : const [],
        kinds: includeCategories
            ? {
                books[0]: BookMatchKind.title.bit,
                books[1]: BookMatchKind.author.bit,
                books[2]: BookMatchKind.title.bit,
                books[3]: BookMatchKind.title.bit,
              }
            : const {},
      ),
      'דרשות' => panelResults([books.last]),
      _ => panelResults(const []),
    },
  );
  return (panel: panel, books: books);
}

Iterable<AppContextMenuEntry> _entries(WidgetTester tester, String label) =>
    panelRowMenu(tester, _primaryTitle).where((entry) => entry.label == label);

Future<void> _choose(
  WidgetTester tester,
  LibraryPanelHarness panel,
  String label,
) async {
  _entries(tester, label).single.onTap!();
  await panel.settle(tester);
}

Future<void> _removeChip(
  WidgetTester tester,
  LibraryPanelHarness panel,
  String label,
) async {
  final chip = find.widgetWithText(Chip, label);
  expect(chip, findsOneWidget);
  tester.widget<Chip>(chip).onDeleted!();
  await panel.settle(tester);
}

/// צמצום תוצאות החיפוש למחבר או לקטגוריה של ספר מתוכן (#2856).
void main() {
  setUpAll(loadGoldenFonts);
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  testWidgets('multi-author choice uses complete distinct metadata names', (
    tester,
  ) async {
    final (:panel, books: _) = await _pump(
      tester,
      authorNames: [_author, 'לוי, משה', _author],
    );
    await panel.search(tester, _query);
    final entry = _entries(tester, _byAuthor).single;
    expect(entry.onTap, isNull);
    expect(entry.children!.map((child) => child.label), [_author, 'לוי, משה']);
    entry.children!.last.onTap!();
    await panel.settle(tester);
    expect(panel.library.state.searchScope.author, 'לוי, משה');
    expect(panelRowTitles(tester), [_primaryTitle]);
    expect(panel.query.text, _query);
  });

  testWidgets('missing author metadata does not offer an author constraint', (
    tester,
  ) async {
    final (:panel, books: _) = await _pump(tester, author: null);
    await panel.search(tester, _query);
    expect(_entries(tester, _byAuthor), isEmpty);
    expect(_entries(tester, _byCategory), hasLength(1));
  });

  testWidgets('בעץ אין מה לצמצם, ושאר התפריט זהה', (tester) async {
    final (:panel, books: _) = await _pump(tester);
    await panel.tapRow(tester, 'תנ״ך');
    await panel.tapRow(tester, 'פירושים');
    expect(_entries(tester, _byAuthor), isEmpty);
    expect(_entries(tester, _byCategory), isEmpty);
    expect(_entries(tester, 'פתיחה ברקע'), hasLength(1));
  });

  testWidgets(
    'match counts, category rows and the marked row follow the scope',
    (tester) async {
      final (:panel, books: _) = await _pump(tester, includeCategories: true);
      await panel.search(tester, _query);
      await tester.tap(find.byTooltip('סינון תוצאות'));
      await panel.settle(tester);
      expect(find.text('שם הספר (3)'), findsOneWidget);
      expect(find.text('מחבר (1)'), findsOneWidget);
      expect(find.text('תיקיות (3)'), findsOneWidget);

      await _choose(tester, panel, _byAuthor);
      expect(find.text('שם הספר (1)'), findsOneWidget);
      expect(find.text('מחבר (1)'), findsOneWidget);
      expect(find.text('תיקיות (3)'), findsNothing);
      expect(find.byType(LibraryCategoryRow), findsNothing);
      await panel.press(tester, LogicalKeyboardKey.home);
      await panel.press(tester, LogicalKeyboardKey.arrowUp);
      expect(panelMarkedRow(tester), _primaryTitle);

      await _removeChip(tester, panel, 'מחבר: $_author');
      await _choose(tester, panel, _byCategory);
      expect(find.text('שם הספר (2)'), findsOneWidget);
      expect(find.text('תיקיות (2)'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('צמצום לפי מחבר וביטולו משמרים את השאילתה (#2856)', (
    tester,
  ) async {
    final (:panel, :books) = await _pump(tester);
    await panel.search(tester, _query);
    await _choose(tester, panel, _byAuthor);
    expect(panelRowTitles(tester), [_primaryTitle, _sameAuthorTitle]);
    expect(panel.query.text, _query);
    expect(panel.library.state.searchResults, books);

    await _removeChip(tester, panel, 'מחבר: $_author');
    expect(panelRowTitles(tester), books.map((book) => book.title));
    expect(panel.library.state.searchQuery, _query);
  });

  testWidgets('צמצום קטגוריה כולל צאצאים ומבדיל נתיבים (#2856)', (
    tester,
  ) async {
    final (:panel, :books) = await _pump(tester);
    await panel.search(tester, _query);
    await _choose(tester, panel, _byCategory);
    expect(panelRowTitles(tester), [_primaryTitle, _descendantTitle]);
    expect(panel.query.text, _query);

    await _removeChip(tester, panel, _categoryChip);
    expect(panelRowTitles(tester), books.map((book) => book.title));
  });

  testWidgets(
    'scope remains removable when the next query returns no results',
    (
      tester,
    ) async {
      final (:panel, books: _) = await _pump(tester);
      await panel.search(tester, _query);
      await _choose(tester, panel, _byCategory);
      await panel.search(tester, 'אין כזה ספר');
      expect(find.text('לא נמצא ספר בשם הזה'), findsOneWidget);

      await _removeChip(tester, panel, _categoryChip);
      expect(panel.library.state.searchScope.isActive, isFalse);
      expect(panel.query.text, 'אין כזה ספר');
      expect(find.text('לא נמצא ספר בשם הזה'), findsOneWidget);
    },
  );

  testWidgets('a scope excluding all results is explained and removable', (
    tester,
  ) async {
    final (:panel, books: _) = await _pump(tester);
    await panel.search(tester, _query);
    await _choose(tester, panel, _byCategory);
    await panel.search(tester, 'דרשות');
    expect(find.text('הסינון מסתיר את כל התוצאות'), findsOneWidget);
    await _removeChip(tester, panel, _categoryChip);
    expect(panelRowTitles(tester), [_otherTitle]);
    expect(panel.query.text, 'דרשות');
  });

  testWidgets('a menu for replaced results cannot change the scope', (
    tester,
  ) async {
    final (:panel, books: _) = await _pump(tester);
    await panel.search(tester, _query);
    final action = _entries(tester, _byCategory).single.onTap!;
    await panel.search(tester, 'דרשות');
    action();
    await panel.settle(tester);
    expect(panel.library.state.searchScope.isActive, isFalse);
    expect(panelRowTitles(tester), [_otherTitle]);
  });

  testWidgets('הפעולות והצ\'יפים בשפת הממשק שנבחרה', (tester) async {
    final (:panel, books: _) = await _pump(
      tester,
      options: const PanelOptions(language: SettingsLanguage.english),
    );
    await panel.search(tester, _query);
    await _choose(tester, panel, 'Filter by this author');
    expect(find.textContaining('Author:'), findsOneWidget);
    await _choose(tester, panel, 'Filter by this category');
    expect(find.textContaining('Category:'), findsOneWidget);
  });

  for (final (name, seed, brightness) in [
    ('light', AppSeedColors.blue, Brightness.light),
    ('dark', AppSeedColors.blue, Brightness.dark),
    ('white', AppSeedColors.white, Brightness.light),
  ]) {
    testWidgets('scope chips fit $name at 360 px and text x1.3', (
      tester,
    ) async {
      final (:panel, books: _) = await _pump(
        tester,
        author: 'מחבר עם שם ארוך במיוחד שנשאר קריא באמצעות התיאור המלא',
        categoryTitle:
            'פירושים והרחבות בעלי שם ארוך במיוחד שנמצא בתוך הנתיב המלא',
        options: PanelOptions(
          size: const Size(360, 760),
          textScale: 1.3,
          theme: panelTheme(seed: seed, brightness: brightness),
        ),
      );
      await panel.search(tester, _query);
      await _choose(tester, panel, _byAuthor);
      await _choose(tester, panel, _byCategory);
      expect(find.byType(Chip), findsNWidgets(2));
      for (final chip in find.byType(Chip).evaluate()) {
        final bounds = tester.getRect(find.byWidget(chip.widget));
        expect(bounds.left, greaterThanOrEqualTo(0));
        expect(bounds.right, lessThanOrEqualTo(360));
        expect((chip.widget as Chip).onDeleted, isNotNull);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
