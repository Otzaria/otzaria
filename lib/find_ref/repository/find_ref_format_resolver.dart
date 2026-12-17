import 'package:flutter/foundation.dart' show debugPrint;
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/find_ref/repository/db_reference_result.dart';
import 'package:otzaria/find_ref/repository/library_book_index.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/utils/file/page_converter.dart';
import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';

/// יעד לפתיחה חד-פעמית במהדורת ה-PDF. null במיקום פירושו שאין מיפוי אמין:
/// הקורא מציג את ההודעה הרגילה ואינו מזיז כרטיסייה שכבר פתוחה.
class FindRefFormatTarget {
  const FindRefFormatTarget({
    required this.book,
    required this.index,
    required this.catalogIdentity,
    required this.hasExplicitLocation,
  });

  final PdfBook book;
  final int? index;
  final Object catalogIdentity;
  final bool hasExplicitLocation;

  bool get locationMissing => hasExplicitLocation && index == null;
  bool get isCurrent => identical(
    DataRepository.instance.libraryCacheIdentity,
    catalogIdentity,
  );
}

/// מציע לשורת טקסט לפתוח את מהדורת ה-PDF המקבילה. משתמש בזהות תוצאת האיתור ובמנגנון המהדורות הקיים. החיפוש במלווה נעשה
/// רק לשורות שנבנו, פעם אחת לספר בדור הקטלוג; גם תוצאה שלילית נשמרת.
class FindRefFormatResolver {
  FindRefFormatResolver(this._indexes);

  final FindRefBookIndexCache _indexes;
  LibraryBookIndex? _index;
  Object? _catalogIdentity;
  Expando<({Book? book})> _companions = Expando();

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

  PdfBook? _companion(TextBook source, LibraryBookIndex index) {
    final library = index.library;
    if (library is! Library) return null;
    final book = (_companions[source] ??= (
      book: library.getCompanionBook(source, PdfBook),
    )).book;
    return book is PdfBook && index.visibility.allowsBook(book) ? book : null;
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

  Future<FindRefFormatTarget?> prepare(DbReferenceResult ref) async {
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
