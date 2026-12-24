import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/marker/models/marker_book_uid.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/models/books.dart';

/// ספרי הספרייה לפי מזהה הסימונים ולפי כותרת, לאיתור הספר של סימון. ספר PDF
/// וספר טקסט באותה כותרת נשמרים בנפרד, וכל מהדורת PDF במזהה המסמך שלה.
class MarkerBookIndex {
  MarkerBookIndex(Iterable<Book> books) {
    for (final book in books) {
      _byUid.putIfAbsent(markerBookUidOf(book), () => book);
      (book is PdfBook ? _pdfByTitle : _byTitle)
          .putIfAbsent(book.title, () => [])
          .add(book);
    }
  }

  /// אינדקס אחד לכל טעינה של הספרייה, ולא בכל לחיצה על סימון.
  static final Expando<MarkerBookIndex> _ofLibrary = Expando();

  static MarkerBookIndex of(Library library) =>
      _ofLibrary[library] ??= MarkerBookIndex(library.getIndexableBooks());

  final Map<String, Book> _byUid = {};
  final Map<String, List<Book>> _byTitle = {};
  final Map<String, List<Book>> _pdfByTitle = {};

  /// לפי המזהה כשגם הכותרת מתאימה, ואחרת לפי הכותרת והמקור ([bookSource]):
  /// מזהה שהוקצה מחדש לספר אחר אינו מספיק. [pdf] — ספר ה-PDF.
  Book? find(
    String bookTitle,
    String? bookUid, {
    bool pdf = false,
    String? bookSource,
  }) {
    final parts = bookUid == null ? null : splitMarkerBookUid(bookUid);
    final byUid = parts == null ? null : _byUid[parts.uid];
    final idBook = byUid != null && (byUid is PdfBook) == pdf ? byUid : null;
    // כותרת שאינה עוד בקטלוג וספר שמחזיק את המזהה: כנראה שינוי שם, והקורא
    // מאמת אותו בטקסט לפני שהסימון מקושר אליו.
    final book = idBook != null && idBook.title == bookTitle
        ? idBook
        : _byTitleOf(
                bookTitle,
                bookSource ?? markerBookSourceOfUid(bookUid),
                pdf,
              ) ??
              idBook;
    final version = parts?.version;
    return version != null && book is TextBook
        ? book.copyWith(versionTitle: version)
        : book;
  }

  /// האם [bookUid] הוא בקטלוג הספר [bookTitle].
  bool holds(String bookTitle, String bookUid) =>
      _byUid[splitMarkerBookUid(bookUid).uid]?.title == bookTitle;

  /// האם הקטלוג מאשר שסימון [mark] שייך לספר [bookTitle]/[bookUid]: מזהה
  /// שהתחלף — רק ספר אחד בכותרת ובמקור; שינוי שם — הכותרת הישנה איננה.
  bool confirms(
    MarkerHighlight mark, {
    required String bookTitle,
    required String bookUid,
  }) {
    final book = _byUid[splitMarkerBookUid(bookUid).uid];
    if (book == null ||
        book.title != bookTitle ||
        (book is PdfBook) != mark.pdf) {
      return false;
    }
    final source = markerBookSourceOf(book);
    int count(String title) => [
      for (final other in (mark.pdf ? _pdfByTitle : _byTitle)[title] ?? [])
        if (markerBookSourceOf(other) == source) other,
    ].length;
    return switch (markerBookMatch(
      mark.bookUid,
      bookUid,
      markSource: mark.bookSource,
      bookSource: source,
      markTitle: mark.bookTitle,
      bookTitle: bookTitle,
    )) {
      MarkerBookMatch.same => true,
      MarkerBookMatch.movedId => count(bookTitle) == 1,
      MarkerBookMatch.renamed => count(mark.bookTitle) == 0,
      MarkerBookMatch.other => false,
    };
  }

  /// [source] ידוע — רק ספר מאותו מקור, כדי שספר אישי או ממסד מצורף שנמחק
  /// לא יוחלף בספר אחר באותה כותרת. מקור לא ידוע — הספר הרשמי קודם.
  Book? _byTitleOf(String title, String? source, bool pdf) {
    final books = (pdf ? _pdfByTitle : _byTitle)[title];
    if (books == null) return null;
    if (source != null) {
      return books
          .where((book) => markerBookSourceOf(book) == source)
          .firstOrNull;
    }
    return books.where((book) => book.source.isOfficial).firstOrNull ??
        books.first;
  }
}
