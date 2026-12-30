import 'package:otzaria/book_common/models/book_sort_order.dart';
import 'package:otzaria/library/models/catalog_order.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/utils/search_catalogue_order_helper.dart';

/// סדר התצוגה של מדף (#6232): ספרים מובילים ([Book.leadsShelf]), אחריהם
/// תתי-התיקיות, ואחריהם שאר הספרים.
class ShelfOrder {
  const ShelfOrder({
    required this.leadingBooks,
    required this.subCategories,
    required this.trailingBooks,
  });

  static const empty = ShelfOrder(
    leadingBooks: [],
    subCategories: [],
    trailingBooks: [],
  );

  final List<Book> leadingBooks;
  final List<Category> subCategories;
  final List<Book> trailingBooks;

  /// כל ספרי המדף בסדר התצוגה.
  List<Book> get books => [...leadingBooks, ...trailingBooks];

  /// כל הפריטים בסדר התצוגה; כל פריט הוא [Book] או [Category].
  List<Object> get entries => [
    ...leadingBooks,
    ...subCategories,
    ...trailingBooks,
  ];

  int get length =>
      leadingBooks.length + subCategories.length + trailingBooks.length;

  /// הפריט ה-[index] בסדר התצוגה, בלי להעתיק את המדף (רשימות עצלות).
  Object entryAt(int index) {
    if (index < leadingBooks.length) return leadingBooks[index];
    final subIndex = index - leadingBooks.length;
    if (subIndex < subCategories.length) return subCategories[subIndex];
    return trailingBooks[subIndex - subCategories.length];
  }

  bool get isEmpty => length == 0;
}

/// כלל ההרכבה היחיד של מדף: [books] ו-[subCategories] כבר ממוינים, וכל קבוצת
/// ספרים שומרת על הסדר שבו התקבלה.
ShelfOrder shelfOrder(Iterable<Category> subCategories, Iterable<Book> books) {
  final leading = <Book>[];
  final trailing = <Book>[];
  for (final book in books) {
    (book.leadsShelf ? leading : trailing).add(book);
  }
  return ShelfOrder(
    leadingBooks: leading,
    subCategories: subCategories.toList(),
    trailingBooks: trailing,
  );
}

/// תוכן [shelf] כפי שהספרייה מציגה אותו: תתי-תיקיות שיש בהן ספרים בסדר
/// הקטלוג, וספרים לפי [order] — בתוך כל קבוצה של [shelfOrder].
ShelfOrder libraryShelfOrder(
  Category shelf, {
  BookSortOrder order = BookSortOrder.catalog,
  int? Function(Book book)? deathYearOf,
}) {
  final books = orderBooks(
    shelf.books.toList()..sort(compareBooksByCatalog),
    order: order,
    titleOf: (book) => book.title,
    deathYearOf: deathYearOf ?? (_) => null,
  );
  final subCategories = shelf.subCategories.where((c) => c.hasBooks).toList()
    ..sort(SearchCatalogueOrderHelper.subCategoryOrder(shelf));
  return shelfOrder(subCategories, books);
}
