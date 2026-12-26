import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';

/// מחזיר עותק של [library] בלי הספרים והקטגוריות שב-[hidden]. [Library.offTreeBooks]
/// עוברים כמות שהם: העותק מגיע גם לאינדוקס, ו-booksForIndexing מוציא את המוסתרים.
/// ספר שהספרייה הגדירה כלא מוצג ([Book.listing]) עובר מהעץ לשם, ונשאר ניתן לפתיחה.
///
/// העותק נבנה מחדש ואינו חולק אובייקטי קטגוריה עם המקור: העץ המקורי משותף
/// עם גשר התוספים ועם קוד התחזוקה, וההסתרה היא של הממשק בלבד (issue #1448).
/// הספרים עצמם אינם משוכפלים — הם חסרי מצב מבחינת העץ, ושכפולם היה מנתק
/// השוואות זהות שמסכים אחרים נשענים עליהן.
Library filterHiddenFromLibrary(
  Library library,
  HiddenLibrarySelection hidden,
) {
  if (hidden.isEmpty && library.getAllBooks().every(_isListed)) return library;

  final unlisted = <Book>[];
  final filtered = Library(
    categories: library.subCategories
        .map((category) => _filterCategory(category, hidden, unlisted))
        .whereType<Category>()
        .toList(),
  );
  for (final category in filtered.subCategories) {
    category.parent = filtered;
  }
  filtered.books.addAll(_visibleBooks(library, hidden, unlisted));
  filtered.offTreeBooks = [...library.offTreeBooks, ...unlisted];
  return filtered;
}

bool _isListed(Book book) => book.listing.isListed;

/// הספרים של [category] שמוצגים בעץ; אלה שהספרייה הגדירה כלא מוצגים נוספים ל-[unlisted].
List<Book> _visibleBooks(
  Category category,
  HiddenLibrarySelection hidden,
  List<Book> unlisted,
) {
  final visible = <Book>[];
  for (final book in category.books) {
    if (hidden.isBookHidden(book)) continue;
    (_isListed(book) ? visible : unlisted).add(book);
  }
  return visible;
}

/// `null` = הקטגוריה עצמה מוסתרת ויורדת מהעץ עם כל מה שתחתיה.
///
/// קטגוריה שהתרוקנה מהסתרת כל ספריה נשארת: הסתרת ספר אינה אמורה להעלים
/// מדף שלם, והמשתמש יסתיר את הקטגוריה במפורש אם זה מה שהוא רוצה. לעומת זאת
/// קטגוריה שכל ספריה אינם מוצגים יורדת: אין למשתמש מה למצוא בה.
Category? _filterCategory(
  Category category,
  HiddenLibrarySelection hidden,
  List<Book> unlisted,
) {
  if (hidden.isCategoryHidden(category)) return null;

  final copy = Category(
    title: category.title,
    pathSegment: category.pathSegment,
    description: category.description,
    shortDescription: category.shortDescription,
    order: category.order,
    subCategories: [],
    books: _visibleBooks(category, hidden, unlisted),
    parent: category.parent,
    isOfficial: category.isOfficial,
  );

  for (final sub in category.subCategories) {
    final filteredSub = _filterCategory(sub, hidden, unlisted);
    if (filteredSub == null) continue;
    filteredSub.parent = copy;
    copy.subCategories.add(filteredSub);
  }

  if (copy.books.isEmpty &&
      copy.subCategories.isEmpty &&
      category.hasBooks &&
      category.getAllBooks().every((book) => !_isListed(book))) {
    return null;
  }
  return copy;
}
