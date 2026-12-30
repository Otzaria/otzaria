import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/book_sort_order.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/library_tree_rows.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';

Category _category(
  String title, {
  int order = 999,
  List<Category> subCategories = const [],
  List<Book> books = const [],
}) {
  final category = Category(
    title: title,
    description: '',
    shortDescription: '',
    order: order,
    subCategories: List.of(subCategories),
    books: List.of(books),
    parent: null,
  );
  for (final sub in category.subCategories) {
    sub.parent = category;
  }
  return category;
}

Library _library(List<Category> categories) {
  final library = Library(categories: categories);
  for (final sub in library.subCategories) {
    sub.parent = library;
  }
  return library;
}

TextBook _book(String title, {int order = 999}) =>
    TextBook(title: title, order: order);

List<LibraryTreeRow> _rows(
  Category root, {
  Set<String> expanded = const {},
  Set<String> full = const {},
}) => buildLibraryTreeRows(
  root: root,
  expandedPaths: expanded,
  fullPaths: full,
);

void main() {
  group('buildLibraryTreeRows', () {
    test('קטגוריות מכווצות: שורת כותרת אחת לכל קטגוריה, עם שני דגלי קצה', () {
      final root = _library([
        _category('הלכה', books: [_book('ספר א')]),
        _category('תנ"ך', books: [_book('ספר ב')]),
      ]);

      final rows = _rows(root);

      expect(rows, hasLength(2));
      expect(rows[0].kind, LibraryTreeRowKind.category);
      expect(
        rows[0].category!.title,
        'תנ"ך',
        reason: 'סדר קטגוריות עליונות לפי הרשימה הקבועה, לא לפי order',
      );
      expect(rows[1].category!.title, 'הלכה');
      for (final row in rows) {
        expect(row.isGroupStart, isTrue);
        expect(
          row.isGroupEnd,
          isTrue,
          reason: 'כרטיס מכווץ = קבוצה בת שורה אחת',
        );
      }
    });

    test('קטגוריה ללא ספרים (גם בעומק) מסוננת החוצה', () {
      final root = _library([
        _category('ריקה', subCategories: [_category('תת ריקה')]),
        _category('מלאה', books: [_book('ספר')]),
      ]);

      final rows = _rows(root);

      expect(rows, hasLength(1));
      expect(rows.single.category!.title, 'מלאה');
    });

    test(
      'קטגוריה מורחבת: תת-קטגוריות לפני ספרים, ממוינים, ודגלי קצה נכונים',
      () {
        final expanded = _category(
          'הלכה',
          subCategories: [
            _category('שו"ת', order: 2, books: [_book('שות א')]),
            _category('פסק', order: 1, books: [_book('פסק א')]),
          ],
          books: [
            _book('ספר מאוחר', order: 5),
            _book('ספר מוקדם', order: 1),
          ],
        );
        final root = _library([expanded]);

        final rows = _rows(root, expanded: {expanded.path});

        expect(
          rows.map((r) => r.kind).toList(),
          [
            LibraryTreeRowKind.category, // הלכה
            LibraryTreeRowKind.category, // פסק (order 1)
            LibraryTreeRowKind.category, // שו"ת (order 2)
            LibraryTreeRowKind.book, // ספר מוקדם
            LibraryTreeRowKind.book, // ספר מאוחר
          ],
        );
        expect(rows[1].category!.title, 'פסק');
        expect(rows[2].category!.title, 'שו"ת');
        expect(rows[3].book!.title, 'ספר מוקדם');
        expect(rows[4].book!.title, 'ספר מאוחר');

        expect(rows.first.isGroupStart, isTrue);
        expect(rows.first.isGroupEnd, isFalse);
        expect(
          rows.sublist(1, 4).every((r) => !r.isGroupStart && !r.isGroupEnd),
          isTrue,
        );
        expect(
          rows.last.isGroupEnd,
          isTrue,
          reason: 'השורה האחרונה בקבוצה עליונה סוגרת את הכרטיס',
        );
      },
    );

    test('דגלי המגירה: מי פותחת, מי ראשונה בה, וכמה מסתיימות בשורה', () {
      final inner = _category('פנימית', books: [_book('עמוק')]);
      final top = _category(
        'עליונה',
        subCategories: [inner],
        books: [_book('אחרון')],
      );
      final next = _category('שכנה', books: [_book('ספר')]);
      final root = _library([top, next]);
      final rows = _rows(
        root,
        expanded: {top.path, inner.path, next.path},
      );

      expect(
        [
          for (final row in rows)
            (
              row.category?.title ?? row.book!.title,
              row.level,
              opens: row.opensBranch,
              starts: row.isBranchStart,
              closes: row.closedBranches,
            ),
        ],
        [
          ('עליונה', 0, opens: true, starts: false, closes: 0),
          ('פנימית', 1, opens: true, starts: true, closes: 0),
          ('עמוק', 2, opens: false, starts: true, closes: 1),
          ('אחרון', 1, opens: false, starts: false, closes: 1),
          ('שכנה', 0, opens: true, starts: false, closes: 0),
          ('ספר', 1, opens: false, starts: true, closes: 1),
        ],
      );
    });

    test('שורה אחת סוגרת כמה מגירות מקוננות', () {
      final deep = _category('ב', books: [_book('אחרון')]);
      final top = _category('א', subCategories: [deep]);
      final rows = _rows(_library([top]), expanded: {top.path, deep.path});
      expect(rows.map((row) => row.closedBranches), [0, 0, 2]);
      expect(rows.last.isGroupEnd, isTrue);
    });

    test('רמות: ספר בשורש ברמה 0 ובכרטיס משלו, ספר בקטגוריה ברמה 1', () {
      final sub = _category('תת', books: [_book('פנימי')]);
      final root = _library([
        _category('עליונה', subCategories: [sub], books: [_book('אמצעי')]),
      ]);
      root.books.add(_book('שורש'));

      final rows = _rows(root, expanded: {root.subCategories.first.path});

      final byTitle = {
        for (final row in rows)
          if (row.book != null) row.book!.title: row,
      };
      expect(byTitle['שורש']!.kind, LibraryTreeRowKind.book);
      expect(byTitle['שורש']!.level, 0);
      expect(byTitle['שורש']!.isGroupStart, isTrue);
      expect(byTitle['שורש']!.isGroupEnd, isTrue);
      expect(byTitle['אמצעי']!.kind, LibraryTreeRowKind.book);
      expect(byTitle['אמצעי']!.level, 1);
    });

    test('מעל המכסה: 120 ספרים ואז "הצג עוד" עם מספר הנותרים', () {
      expect(kLibraryTreeBooksCap, 120);
      final big = _category(
        'גדולה',
        books: List.generate(125, (i) => _book('ספר $i', order: i)),
      );
      final root = _library([big]);

      final rows = _rows(root, expanded: {big.path});
      final books = rows.map((row) => row.book).whereType<Book>().toList();
      expect(books, hasLength(120));
      expect(books.first.title, 'ספר 0');
      expect(books.last.title, 'ספר 119');
      expect(rows.last.kind, LibraryTreeRowKind.showMore);
      expect(rows.last.hiddenBooks, 5);
      expect(rows.last.parentPath, big.path);
      expect(
        rows.last.isGroupEnd,
        isTrue,
        reason: '"הצג עוד" היא השורה הסוגרת של הכרטיס',
      );

      final full = _rows(root, expanded: {big.path}, full: {big.path});
      expect(full.map((row) => row.book).whereType<Book>(), hasLength(125));
      expect(full.last.kind, LibraryTreeRowKind.book);
    });

    test('בדיוק במכסה אין שורת "הצג עוד"', () {
      final shelf = _category(
        'מדף',
        books: List.generate(120, (i) => _book('ספר $i', order: i)),
      );
      final rows = _rows(_library([shelf]), expanded: {shelf.path});
      expect(rows, hasLength(121));
      expect(rows.last.kind, LibraryTreeRowKind.book);
    });

    test('סדר המיון חל על המדף כולו, גם על מה שמעבר למכסה', () {
      final books = List.generate(125, (i) => _book('ספר $i', order: i));
      final library = _library([])..books.addAll(books);
      final rows = buildLibraryTreeRows(
        root: library,
        expandedPaths: const {},
        bookSortOrder: BookSortOrder.chronological,
        deathYears: {books.last: 1204},
      );
      expect(rows.first.book, same(books.last));
      expect(rows.last.kind, LibraryTreeRowKind.showMore);
      expect(rows.last.hiddenBooks, 5);
    });

    test('מהדורות PDF קיימות של הבבלי נגישות לצד מהדורת הטקסט', () {
      final pdf = PdfBook(
        title: 'ברכות',
        path: r'C:\books\תלמוד בבלי\ברכות.pdf',
        externalLibraryId: DatabaseConstants.talmudBavliPdfExternalLibraryId(
          'ברכות',
        ),
      );
      final orphanPdf = PdfBook(
        title: 'שבת',
        path: r'C:\books\תלמוד בבלי\שבת.pdf',
        externalLibraryId: DatabaseConstants.talmudBavliPdfExternalLibraryId(
          'שבת',
        ),
      );
      final text = _book('ברכות');
      final manualPdf = PdfBook(
        title: 'ברכות',
        path: '/personal/ברכות.PDF',
        source: BookSource.user,
      );
      final seder = _category('סדר זרעים', books: [text]);
      final bavli = _category(
        'תלמוד בבלי',
        subCategories: [seder],
        books: [pdf, orphanPdf, manualPdf],
      );
      final root = _library([bavli]);

      final rows = _rows(
        root,
        expanded: {bavli.path, seder.path},
      );

      expect(
        rows.map((row) => row.book).whereType<Book>(),
        unorderedEquals([
          same(text),
          same(pdf),
          same(manualPdf),
          same(orphanPdf),
        ]),
      );
    });

    test('parentPath משקף את הקטגוריה המכילה (ייחודיות keys)', () {
      final subA = _category('תת', books: [_book('ספר')]);
      final subB = _category('תת אחרת', books: [_book('ספר')]);
      final catA = _category('א', subCategories: [subA]);
      final catB = _category('ב', subCategories: [subB]);
      final root = _library([catA, catB]);

      final rows = _rows(
        root,
        expanded: {catA.path, catB.path, subA.path, subB.path},
      );

      final bookRows = rows
          .where((r) => r.kind == LibraryTreeRowKind.book)
          .toList();
      expect(bookRows, hasLength(2));
      expect(bookRows[0].parentPath, isNot(bookRows[1].parentPath));
    });
  });

  group('ספר מוביל לפני תתי-התיקיות של המדף (#6232)', () {
    Category shelf({int extraBooks = 1}) => _category(
      'חובות הלבבות',
      subCategories: [
        _category('קדומים', order: 1, books: [_book('ספר קדום')]),
        _category('מפרשים', order: 2, books: [_book('מרפא לנפש')]),
      ],
      books: [
        for (var i = 0; i < extraBooks; i++)
          TextBook(id: 100 + i, title: 'ספר $i', order: i),
        TextBook(
          id: 10,
          title: 'חובות הלבבות',
          order: extraBooks,
          leadsShelf: true,
        ),
      ],
    );

    String label(LibraryTreeRow row) =>
        row.category?.title ?? row.book?.title ?? 'הצג עוד';

    for (final order in BookSortOrder.values) {
      test('בכל סדר מיון (${order.name}): המוביל, התיקיות, שאר הספרים', () {
        final rows = buildLibraryTreeRows(
          root: shelf(),
          expandedPaths: const {},
          bookSortOrder: order,
        );
        expect(rows.map(label), [
          'חובות הלבבות',
          'קדומים',
          'מפרשים',
          'ספר 0',
        ]);
        expect(rows.first.kind, LibraryTreeRowKind.book);
      });
    }

    test('בתיקייה פתוחה המוביל שלה לפני תתי-התיקיות שלה', () {
      final inner = shelf();
      final root = _library([
        _category('מחשבה', subCategories: [inner]),
      ]);
      final rows = _rows(
        root,
        expanded: {root.subCategories.single.path, inner.path},
      );
      expect(rows.map(label), [
        'מחשבה',
        'חובות הלבבות',
        'חובות הלבבות',
        'קדומים',
        'מפרשים',
        'ספר 0',
      ]);
      expect(rows[1].kind, LibraryTreeRowKind.category);
      expect(rows[2].book?.title, 'חובות הלבבות');
      expect(rows[2].level, 2);
    });

    test('המוביל נספר במכסה', () {
      final rows = buildLibraryTreeRows(
        root: shelf(extraBooks: 120),
        expandedPaths: const {},
      );
      final books = rows.map((row) => row.book).whereType<Book>().toList();
      expect(books, hasLength(120));
      expect(books.first.title, 'חובות הלבבות');
      expect(books.last.title, 'ספר 118');
      expect(rows.last.kind, LibraryTreeRowKind.showMore);
      expect(rows.last.hiddenBooks, 1);
    });

    test('בלי ספר מוביל (מסד בלי leadsShelf) הסדר הוא תיקיות ואז ספרים', () {
      final root = _category(
        'חובות הלבבות',
        subCategories: [
          _category('מפרשים', books: [_book('מרפא לנפש')]),
        ],
        books: [_book('חובות הלבבות')],
      );
      expect(_rows(root).map(label), ['מפרשים', 'חובות הלבבות']);
    });
  });

  group('שרשרת ההורים', () {
    late Library library;
    late Category top;
    late Category middle;
    late Category leaf;

    setUp(() {
      leaf = _category('משנה ברורה');
      middle = _category('אחרונים', subCategories: [leaf]);
      top = _category('הלכה', subCategories: [middle]);
      library = _library([top]);
    });

    test('מהתיקייה העליונה ועד התיקייה עצמה, בלי השורש', () {
      expect(libraryCategoryChain(leaf), [
        same(top),
        same(middle),
        same(leaf),
      ]);
      expect(libraryCategoryChain(null), isEmpty);
      expect(categoryParentPath(leaf), 'הלכה, אחרונים');
      expect(categoryParentPath(top), '');
    });

    // Library היא ההורה של עצמה; בלי בדיקת הזהות החיפוש נתקע (issue #1374).
    test('שורש שהוא ההורה של עצמו אינו מייצר לולאה אינסופית', () {
      expect(libraryCategoryChain(library), isEmpty);
      expect(categoryParentPath(library), '');
    });
  });
}
