import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/book_sort_order.dart';
import 'package:otzaria/library/hidden/hidden_library_filter.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/shelf_order.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';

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

TextBook _book(
  String title, {
  int id = 0,
  int order = 999,
  bool leads = false,
}) => TextBook(id: id, title: title, order: order, leadsShelf: leads);

List<String> _labels(ShelfOrder shelf) => [
  for (final entry in shelf.entries)
    switch (entry) {
      Category(:final title) => 'תיקייה:$title',
      Book(:final title) => title,
      _ => '?',
    },
];

void main() {
  group('shelfOrder — ספרים מובילים, תתי-תיקיות, שאר הספרים (#6232)', () {
    final commentaries = _category('מפרשים', books: [_book('מרפא לנפש')]);
    final early = _category('קדומים', books: [_book('ספר קדום')]);

    test('ספר מוביל לפני תתי-התיקיות, שאר הספרים אחריהן', () {
      final shelf = shelfOrder(
        [commentaries],
        [_book('ספר אחר'), _book('חובות הלבבות', leads: true)],
      );
      expect(_labels(shelf), ['חובות הלבבות', 'תיקייה:מפרשים', 'ספר אחר']);
      expect(shelf.leadingBooks.map((b) => b.title), ['חובות הלבבות']);
      expect(shelf.books.map((b) => b.title), ['חובות הלבבות', 'ספר אחר']);
      expect(shelf.length, 3);
      expect([
        for (var i = 0; i < shelf.length; i++) shelf.entryAt(i),
      ], shelf.entries);
    });

    test('בלי ספר מוביל — הסדר הקודם: תיקיות ואז ספרים', () {
      final shelf = shelfOrder(
        [early, commentaries],
        [_book('ב'), _book('א')],
      );
      expect(_labels(shelf), ['תיקייה:קדומים', 'תיקייה:מפרשים', 'ב', 'א']);
      expect(shelf.leadingBooks, isEmpty);
    });

    test('כמה ספרים מובילים שומרים על הסדר שבו התקבלו', () {
      final shelf = shelfOrder(
        [commentaries],
        [
          _book('בראשית רבה', leads: true),
          _book('ספר שאינו מוביל'),
          _book('שמות רבה', leads: true),
        ],
      );
      expect(_labels(shelf), [
        'בראשית רבה',
        'שמות רבה',
        'תיקייה:מפרשים',
        'ספר שאינו מוביל',
      ]);
    });

    test('כל הספרים מובילים, או מדף בלי תתי-תיקיות', () {
      expect(
        _labels(shelfOrder([commentaries], [_book('א', leads: true)])),
        ['א', 'תיקייה:מפרשים'],
      );
      expect(
        _labels(shelfOrder(const [], [_book('ב'), _book('א', leads: true)])),
        ['א', 'ב'],
      );
      expect(shelfOrder(const [], const []).isEmpty, isTrue);
    });
  });

  group('libraryShelfOrder — מיון הספרייה בתוך כל קבוצה', () {
    Category shelf() => _category(
      'חובות הלבבות',
      subCategories: [
        _category('מפרשים', order: 2, books: [_book('מרפא לנפש')]),
        _category('קדומים', order: 1, books: [_book('ספר קדום')]),
        _category('ריקה', order: 0),
      ],
      books: [
        _book('תולדות', id: 4, order: 3),
        _book('חובות הלבבות', id: 1, order: 2, leads: true),
        _book('אגרת', id: 3, order: 1),
        _book('בעל המדף השני', id: 2, order: 4, leads: true),
      ],
    );

    test('סדר הקטלוג: מובילים, תיקיות שיש בהן ספרים, שאר הספרים', () {
      expect(_labels(libraryShelfOrder(shelf())), [
        'חובות הלבבות',
        'בעל המדף השני',
        'תיקייה:קדומים',
        'תיקייה:מפרשים',
        'אגרת',
        'תולדות',
      ]);
    });

    test('לפי שם הספר: ממוין בתוך כל קבוצה, המובילים נשארים ראשונים', () {
      expect(
        _labels(libraryShelfOrder(shelf(), order: BookSortOrder.alphabetical)),
        [
          'בעל המדף השני',
          'חובות הלבבות',
          'תיקייה:קדומים',
          'תיקייה:מפרשים',
          'אגרת',
          'תולדות',
        ],
      );
    });

    test('לפי שנת פטירה: ממוין בתוך כל קבוצה, בלי שנה — בסוף הקבוצה', () {
      final category = shelf();
      final years = {
        for (final book in category.books)
          if (book.title != 'חובות הלבבות')
            book: switch (book.title) {
              'תולדות' => 100,
              'אגרת' => 200,
              _ => 300,
            },
      };
      expect(
        _labels(
          libraryShelfOrder(
            category,
            order: BookSortOrder.chronological,
            deathYearOf: (book) => years[book],
          ),
        ),
        [
          'בעל המדף השני',
          'חובות הלבבות',
          'תיקייה:קדומים',
          'תיקייה:מפרשים',
          'תולדות',
          'אגרת',
        ],
      );
    });

    test('ספר מוביל מוסתר יורד מהמדף, והשאר בסדר הרגיל', () {
      final library = Library(categories: [shelf()]);
      for (final sub in library.subCategories) {
        sub.parent = library;
      }
      final original = library.subCategories.single;
      final leading = original.books.firstWhere(
        (b) => b.title == 'חובות הלבבות',
      );
      final hidden = HiddenLibrarySelection(
        bookKeys: {PerBookSettings.bookKey(leading)},
      );
      final filtered = filterHiddenFromLibrary(library, hidden);
      expect(_labels(libraryShelfOrder(filtered.subCategories.single)), [
        'בעל המדף השני',
        'תיקייה:קדומים',
        'תיקייה:מפרשים',
        'אגרת',
        'תולדות',
      ]);
    });
  });
}
