import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/marker/models/marker_book_uid.dart';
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

  /// לפי מזהה הסימונים, ואחרת לפי הכותרת והמקור ([bookSource] של הסימון).
  /// [pdf] — ספר ה-PDF; סימון במהדורה חלופית מחזיר את הספר באותה מהדורה.
  Book? find(
    String bookTitle,
    String? bookUid, {
    bool pdf = false,
    String? bookSource,
  }) {
    final parts = bookUid == null ? null : splitMarkerBookUid(bookUid);
    final byUid = parts == null ? null : _byUid[parts.uid];
    final book = byUid != null && (byUid is PdfBook) == pdf
        ? byUid
        : _byTitleOf(
            bookTitle,
            bookSource ?? markerBookSourceOfUid(bookUid),
            pdf,
          );
    final version = parts?.version;
    return version != null && book is TextBook
        ? book.copyWith(versionTitle: version)
        : book;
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
