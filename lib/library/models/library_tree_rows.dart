import 'package:otzaria/book_common/models/book_sort_order.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/shelf_order.dart';
import 'package:otzaria/models/books.dart';

/// מכסת הספרים המוצגים בתיקייה פתוחה; מעבר לה מופיעה שורת "הצג עוד".
const int kLibraryTreeBooksCap = 120;

enum LibraryTreeRowKind { category, book, showMore }

/// שורה גלויה בעץ הספרייה המשוטח. [isGroupStart] ו-[isGroupEnd] מסמנים את
/// קצות הכרטיס של כל תיקייה עליונה, ו-[isBranchStart] ו-[closedBranches] את
/// קצות התוכן של כל תיקייה פתוחה.
class LibraryTreeRow {
  LibraryTreeRow({
    required this.kind,
    required this.level,
    required this.parentPath,
    this.category,
    this.book,
    this.hiddenBooks = 0,
    this.isExpanded = false,
    this.isGroupStart = false,
    this.isGroupEnd = false,
  });

  final LibraryTreeRowKind kind;
  final int level;

  /// נתיב התיקייה המכילה — מבדיל בין שורות זהות תחת הורים שונים.
  final String parentPath;
  final Category? category;
  final Book? book;

  /// בשורת "הצג עוד": כמה ספרים עוד לא מוצגים.
  final int hiddenBooks;
  final bool isExpanded;
  final bool isGroupStart;
  bool isGroupEnd;

  /// השורה הראשונה בתוכן של תיקייה פתוחה.
  bool isBranchStart = false;

  /// תיקייה פתוחה שיש בה תוכן; תיקייה ריקה אינה פותחת כלום.
  bool opensBranch = false;

  /// כמה תיקיות פתוחות מסתיימות בשורה, מהפנימית החוצה.
  int closedBranches = 0;
}

/// השורות הגלויות בעץ, לפי התיקיות הפתוחות ([expandedPaths]) והתיקיות
/// שהוצגו במלואן ([fullPaths]).
List<LibraryTreeRow> buildLibraryTreeRows({
  required Category root,
  required Set<String> expandedPaths,
  Set<String> fullPaths = const {},
  BookSortOrder bookSortOrder = BookSortOrder.catalog,
  Map<Book, int> deathYears = const {},
}) {
  final rows = <LibraryTreeRow>[];

  void collect(Category current, int level) {
    final shelf = libraryShelfOrder(
      current,
      order: bookSortOrder,
      deathYearOf: (book) => deathYears[book],
    );
    final isRoot = level == 0;
    final path = current.path;
    final bookCount = shelf.leadingBooks.length + shelf.trailingBooks.length;
    final cap = fullPaths.contains(path) ? bookCount : kLibraryTreeBooksCap;

    // ספר מוביל נספר במכסה כמו כל ספר (#6232).
    var shown = 0;
    void addBook(Book book) {
      if (shown >= cap) return;
      shown++;
      rows.add(
        LibraryTreeRow(
          kind: LibraryTreeRowKind.book,
          book: book,
          level: level,
          parentPath: path,
          isGroupStart: isRoot,
          isGroupEnd: isRoot,
        ),
      );
    }

    shelf.leadingBooks.forEach(addBook);
    for (final sub in shelf.subCategories) {
      final isExpanded = expandedPaths.contains(sub.path);
      rows.add(
        LibraryTreeRow(
          kind: LibraryTreeRowKind.category,
          category: sub,
          level: level,
          parentPath: path,
          isExpanded: isExpanded,
          isGroupStart: isRoot,
        ),
      );
      if (isExpanded) {
        final parentIndex = rows.length - 1;
        collect(sub, level + 1);
        if (rows.length > parentIndex + 1) {
          rows[parentIndex].opensBranch = true;
          rows[parentIndex + 1].isBranchStart = true;
          rows.last.closedBranches++;
        }
      }
      if (isRoot) rows.last.isGroupEnd = true;
    }
    shelf.trailingBooks.forEach(addBook);
    if (bookCount > shown) {
      rows.add(
        LibraryTreeRow(
          kind: LibraryTreeRowKind.showMore,
          hiddenBooks: bookCount - shown,
          level: level,
          parentPath: path,
          isGroupStart: isRoot,
          isGroupEnd: isRoot,
        ),
      );
    }
  }

  collect(root, 0);
  return rows;
}

/// שרשרת התיקיות מתחת לשורש ועד [category] עצמה.
/// [Library] היא ההורה של עצמה — בלי בדיקת הזהות הטיפוס לא מסתיים.
List<Category> libraryCategoryChain(Category? category) {
  final chain = <Category>[];
  for (
    var c = category;
    c != null && c.parent != null && !identical(c, c.parent);
    c = c.parent
  ) {
    chain.insert(0, c);
  }
  return chain;
}

/// נתיב האב של תיקייה לתצוגה בתוצאות ('תנך, ראשונים'); ריק בתיקייה עליונה.
String categoryParentPath(Category category) => [
  for (final ancestor in libraryCategoryChain(category.parent)) ancestor.title,
].join(', ');
