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
  if (hidden.isEmpty && !_hasUnlisted(library)) return library;

  final filtered = Library(categories: []);
  final unlisted = <Book>[];
  _copyVisible(library, filtered, hidden, unlisted);
  filtered.offTreeBooks = [...library.offTreeBooks, ...unlisted];
  return filtered;
}

bool _hasUnlisted(Category category) =>
    category.books.any((book) => !book.listing.isListed) ||
    category.subCategories.any(_hasUnlisted);

/// מעתיק אל [to] את מה שמוצג מתוך [from]; ספרים שהספרייה הגדירה כלא מוצגים
/// נוספים ל-[unlisted]. מחזיר האם להציג את המדף.
///
/// מדף שהתרוקן מהסתרות של המשתמש נשאר: הסתרת ספר אינה אמורה להעלים מדף שלם,
/// ואפשר להסתיר את הקטגוריה במפורש. מדף שכל ספריו אינם מוצגים יורד.
bool _copyVisible(
  Category from,
  Category to,
  HiddenLibrarySelection hidden,
  List<Book> unlisted,
) {
  var hiddenByUser = false;
  for (final book in from.books) {
    final listed = book.listing.isListed;
    if (hidden.isBookHidden(book)) {
      hiddenByUser |= listed;
    } else {
      (listed ? to.books : unlisted).add(book);
    }
  }
  for (final category in from.subCategories) {
    if (hidden.isCategoryHidden(category)) {
      hiddenByUser = true;
      continue;
    }
    final copy = Category(
      title: category.title,
      pathSegment: category.pathSegment,
      description: category.description,
      shortDescription: category.shortDescription,
      order: category.order,
      subCategories: [],
      books: [],
      parent: to,
      isOfficial: category.isOfficial,
    );
    if (_copyVisible(category, copy, hidden, unlisted)) {
      to.subCategories.add(copy);
    }
  }
  final wasEmpty = from.books.isEmpty && from.subCategories.isEmpty;
  return wasEmpty ||
      hiddenByUser ||
      to.books.isNotEmpty ||
      to.subCategories.isNotEmpty;
}
