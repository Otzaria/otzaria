import 'package:otzaria/data/cache/books_cache.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';

/// צילום זהויות הספרים המוסתרים לחיפוש, שנבנה רק כשבחירת ההסתרה משתנה.
class FindRefVisibility {
  /// בלי הסתרות כלל, גם לא של ספרים שאינם מוצגים (פתיחת ספר מפורש מתוסף).
  FindRefVisibility.empty()
    : selection = const HiddenLibrarySelection(),
      _hidesUnlisted = false;

  /// בלי הסתרות של המשתמש; אינו דורש את עץ הספרייה.
  FindRefVisibility.unlistedOnly()
    : selection = const HiddenLibrarySelection(),
      _hidesUnlisted = true;

  FindRefVisibility(this.selection, Library library) : _hidesUnlisted = true {
    if (selection.isEmpty) return;
    final categoryHidden = selection.booksHiddenByCategory(library);
    final categoryMemo = Expando<bool>();
    for (final book in library.getIndexableBooks()) {
      final hidden = selection.excludesFromIndex(
        book,
        categoryHiddenBooks: categoryHidden,
        categoryMemo: categoryMemo,
      );
      if (hidden) {
        _hiddenBooks.add(book);
        if (book is FileBook) {
          if (book.id != null) {
            _hiddenFileIds.add((book.source, book.id!, book.fileType ?? ''));
          }
          _hiddenPaths.add((book.source, book.path));
        } else if (book.id != null) {
          _hiddenTextIds.add((book.source, book.id!));
        }
        if (book is TextBook && book.source.isOfficial) {
          _hiddenTitles.add(book.title);
        }
      }
    }
  }

  final HiddenLibrarySelection selection;
  final bool _hidesUnlisted;

  /// ספרים שהספרייה הגדירה כלא מוצגים. נקרא חי, כי הקאש נטען אחרי הבנייה. הם
  /// יורדים מהמועמדים בלבד: כמפרשים ([allowsCommentator], [allowsBook]) הם זמינים.
  Set<int> get _unlistedIds =>
      _hidesUnlisted ? BooksCache.instance.unlistedIds : const {};

  /// true כש-[allowsCandidate] מאשר כל ספר.
  bool get isUnrestricted => selection.isEmpty && _unlistedIds.isEmpty;

  final Set<Book> _hiddenBooks = {};
  final Set<(BookSource, int)> _hiddenTextIds = {};
  final Set<(BookSource, int, String)> _hiddenFileIds = {};
  final Set<(BookSource, String)> _hiddenPaths = {};
  final Set<String> _hiddenTitles = {};

  bool allowsBook(Book book) => !_hiddenBooks.contains(book);

  /// מזהי ספרי הטקסט הרשמיים המוסתרים — [allowsCandidate] של ספר רשמי בלי נתיב.
  Set<int> get hiddenOfficialTextIds => {
    ..._unlistedIds,
    for (final (source, id) in _hiddenTextIds)
      if (source == BookSource.official) id,
  };

  bool allowsCandidate(
    BookSource source,
    int bookId,
    String filePath, {
    String fileType = 'txt',
  }) =>
      !(source.isOfficial && _isUnlisted(bookId, fileType)) &&
      (filePath.isEmpty || !_hiddenPaths.contains((source, filePath))) &&
      (bookId <= 0 ||
          (fileType == 'txt'
              ? !_hiddenTextIds.contains((source, bookId))
              : !_hiddenFileIds.contains((source, bookId, fileType))));

  /// קובץ PDF שחולק מזהה עם ספר טקסט במסד הוא ספר נפרד, והסימון אינו חל עליו.
  bool _isUnlisted(int bookId, String fileType) =>
      _unlistedIds.contains(bookId) &&
      (fileType == 'pdf') ==
          (BooksCache.instance.getBookById(bookId)?.fileType == 'pdf');

  bool allowsCommentator(String title, int? bookId) {
    if (bookId != null && bookId > 0) {
      return !_hiddenTextIds.contains((BookSource.official, bookId));
    }
    return !_hiddenTitles.contains(title);
  }
}
