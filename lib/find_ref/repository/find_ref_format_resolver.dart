import 'package:flutter/foundation.dart' show debugPrint;
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/find_ref/repository/db_reference_result.dart';
import 'package:otzaria/find_ref/repository/library_book_index.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/utils/file/page_converter.dart';
import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';

/// יעד לפתיחה חד-פעמית במהדורה המקבילה. מיקום null = אין מיפוי אמין: מוצגת
/// ההודעה הרגילה וכרטיסייה פתוחה אינה זזה.
class FindRefFormatTarget {
  const FindRefFormatTarget({
    required this.book,
    required this.index,
    required this.catalogIdentity,
    required this.hasExplicitLocation,
  });

  final Book book;
  final int? index;
  final Object catalogIdentity;
  final bool hasExplicitLocation;

  bool get locationMissing => hasExplicitLocation && index == null;
  bool get isCurrent => identical(
    DataRepository.instance.libraryCacheIdentity,
    catalogIdentity,
  );
}

/// מהדורה מקבילה לשורת איתור (PDF לטקסט ולהפך). המלווה נבדק רק לשורות שנבנו,
/// פעם אחת לספר בכל דור קטלוג, וגם תשובה שלילית נשמרת.
class FindRefFormatResolver {
  FindRefFormatResolver(this._indexes);

  final FindRefBookIndexCache _indexes;
  LibraryBookIndex? _index;
  Object? _catalogIdentity;
  Expando<({Book? book})> _companions = Expando();
  Expando<({Book? book})> _textCompanions = Expando();
  // סריקת עץ אחת לכל דור קטלוג, במקום אחת לכל ספר שאין לו מלווה במדפו.
  Map<String, List<Book>>? _byTitle;

  Future<({LibraryBookIndex index, Object identity})?> _snapshot() async {
    final repository = DataRepository.instance;
    final catalog = repository.library;
    try {
      final library = await catalog;
      if (!identical(repository.libraryCacheIdentity, catalog)) return null;
      final index = _indexes.indexFor(library);
      if (!identical(_index, index) || !identical(_catalogIdentity, catalog)) {
        _index = index;
        _catalogIdentity = catalog;
        _companions = Expando();
        _textCompanions = Expando();
        _byTitle = null;
      }
      return (index: index, identity: catalog);
    } catch (_) {
      // אי אפשר לזהות מלווה בבטחה; הפתיחה הרגילה נשארת זמינה.
      return null;
    }
  }

  TextBook? _sourceBook(DbReferenceResult ref, LibraryBookIndex index) {
    if (ref.isPdf || ref.bookId <= 0) return null;
    final book = index.resolveFindRefBook(
      ref.title,
      bookId: ref.bookId,
      source: ref.source,
      preferTextBook: true,
    );
    // אין המרה על בסיס fallback של כותרת: מזהים יכולים להתנגש בין מסדים.
    if (book is! TextBook ||
        book.id != ref.bookId ||
        book.source != ref.source ||
        !index.visibility.allowsBook(book)) {
      return null;
    }
    return book;
  }

  // הלחצן מציע מהדורה מסוימת, ולכן רק מלווה ודאי: כשכמה מהדורות מתאימות
  // באותה מידה אין לחצן, ולא המועמד הראשון לפי סדר הסריקה.
  PdfBook? _companion(TextBook source, LibraryBookIndex index) {
    final library = index.library;
    if (library is! Library) return null;
    final book = (_companions[source] ??= (
      book: library.getUnambiguousCompanionBook(
        source,
        PdfBook,
        byTitle: _byTitle ??= library.booksByNormalizedTitle(),
      ),
    )).book;
    return book is PdfBook && index.visibility.allowsBook(book) ? book : null;
  }

  PdfBook? _sourcePdf(DbReferenceResult ref, LibraryBookIndex index) {
    if (!ref.isPdf || ref.filePath.isEmpty) return null;
    // לפי הנתיב ולא לפי הכותרת: לאותה כותרת יש גם ספר טקסט.
    final book = index.pdfBookByPath(ref.filePath);
    return book != null && index.visibility.allowsBook(book) ? book : null;
  }

  TextBook? _textCompanion(PdfBook source, LibraryBookIndex index) {
    final library = index.library;
    if (library is! Library) return null;
    final book = (_textCompanions[source] ??= (
      book: library.getUnambiguousCompanionBook(
        source,
        TextBook,
        byTitle: _byTitle ??= library.booksByNormalizedTitle(),
      ),
    )).book;
    return book is TextBook && index.visibility.allowsBook(book) ? book : null;
  }

  /// האם יש לשורה מהדורה מקבילה בפורמט השני: PDF לשורת טקסט, טקסט לשורת PDF.
  Future<bool> hasOtherEdition(DbReferenceResult ref) =>
      ref.isPdf ? hasTextEdition(ref) : hasPdfEdition(ref);

  Future<bool> hasTextEdition(DbReferenceResult ref) async {
    if (!ref.isPdf) return false;
    final snapshot = await _snapshot();
    if (snapshot == null) return false;
    final source = _sourcePdf(ref, snapshot.index);
    return source != null && _textCompanion(source, snapshot.index) != null;
  }

  Future<bool> hasPdfEdition(DbReferenceResult ref) async {
    if (ref.isPdf || ref.bookId <= 0) return false;
    final snapshot = await _snapshot();
    if (snapshot == null) return false;
    final source = _sourceBook(ref, snapshot.index);
    if (source == null) return false;
    final companion = _companion(source, snapshot.index);
    if (companion == null) return false;
    // מסכת בבלי עם PDF נלווה והעדפת PDF נפתחת בו כרגיל, ואין מה להציע.
    final normallyPdf =
        source.source.isOfficial &&
        talmudBavliOpensInPdf() &&
        isTalmudBavliBook(source) &&
        isTalmudBavliBook(companion);
    return !normallyPdf;
  }

  /// היעד לפתיחה במהדורה השנייה של [ref].
  Future<FindRefFormatTarget?> prepare(DbReferenceResult ref) =>
      ref.isPdf ? _prepareText(ref) : _preparePdf(ref);

  Future<FindRefFormatTarget?> _prepareText(DbReferenceResult ref) async {
    final snapshot = await _snapshot();
    if (snapshot == null) return null;
    final source = _sourcePdf(ref, snapshot.index);
    if (source == null) return null;
    final target = _textCompanion(source, snapshot.index);
    if (target == null) return null;
    final hasLocation = ref.reference != ref.title;
    if (!identical(
      DataRepository.instance.libraryCacheIdentity,
      snapshot.identity,
    )) {
      return null;
    }
    int? position = 0;
    if (hasLocation) {
      try {
        // ה-segment של שורת PDF הוא מספר העמוד; ה-outline נקרא מהקובץ.
        position = await pdfToTextPage(source, const [], ref.segment.toInt());
      } catch (error, stack) {
        debugPrint('[FindRef] text location mapping failed: $error\n$stack');
        position = null;
      }
    }
    return FindRefFormatTarget(
      book: target,
      index: position,
      catalogIdentity: snapshot.identity,
      hasExplicitLocation: hasLocation,
    );
  }

  Future<FindRefFormatTarget?> _preparePdf(DbReferenceResult ref) async {
    final snapshot = await _snapshot();
    if (snapshot == null) return null;
    final source = _sourceBook(ref, snapshot.index);
    if (source == null) return null;
    final target = _companion(source, snapshot.index);
    if (target == null) return null;
    final hasLocation = ref.reference != ref.title;
    if (!identical(
      DataRepository.instance.libraryCacheIdentity,
      snapshot.identity,
    )) {
      return null;
    }
    int? position = ref.segment.toInt();
    try {
      position = hasLocation
          ? await textToPdfPage(source, position, pdfBook: target)
          : 1;
    } catch (error, stack) {
      debugPrint('[FindRef] PDF page mapping failed: $error\n$stack');
      position = null;
    }
    return FindRefFormatTarget(
      book: target,
      index: position,
      catalogIdentity: snapshot.identity,
      hasExplicitLocation: hasLocation,
    );
  }
}
