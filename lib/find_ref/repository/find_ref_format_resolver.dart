import 'package:flutter/foundation.dart' show debugPrint;
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/find_ref/repository/db_reference_result.dart';
import 'package:otzaria/find_ref/repository/library_book_index.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/utils/file/page_converter.dart';
import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';

enum FindRefOpenFormat { text, pdf }

/// יעד לבחירת פורמט חד-פעמית. null במיקום פירושו שאין מיפוי אמין:
/// הקורא מציג את ההודעה הרגילה ואינו מזיז כרטיסייה שכבר פתוחה.
class FindRefFormatTarget {
  const FindRefFormatTarget({
    required this.book,
    required this.index,
    required this.catalogIdentity,
    required this.hasExplicitLocation,
    required this.formatChanged,
  });

  final Book book;
  final int? index;
  final Object catalogIdentity;
  final bool hasExplicitLocation;
  final bool formatChanged;

  bool get locationMissing => hasExplicitLocation && index == null;
  bool get isCurrent => identical(
    DataRepository.instance.libraryCacheIdentity,
    catalogIdentity,
  );
}

/// משתמש בזהות תוצאת האיתור ובמנגנון המהדורות הקיים. החיפוש במלווה נעשה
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

  Book? _sourceBook(DbReferenceResult ref, LibraryBookIndex index) {
    final book = ref.isPdf
        ? index.pdfBookByPath(ref.filePath)
        : ref.bookId > 0
        ? index.resolveFindRefBook(
            ref.title,
            bookId: ref.bookId,
            source: ref.source,
            preferTextBook: true,
          )
        : null;
    // אין המרה על בסיס fallback של כותרת: מזהים יכולים להתנגש בין מסדים.
    if (book == null ||
        book.source != ref.source ||
        !index.visibility.allowsBook(book)) {
      return null;
    }
    if (ref.isPdf) return book is PdfBook ? book : null;
    return book is TextBook && book.id == ref.bookId ? book : null;
  }

  Book? _companion(Book source, LibraryBookIndex index) {
    final library = index.library;
    if (library is! Library) return null;
    final book = (_companions[source] ??= (
      book: library.getCompanionBook(
        source,
        source is PdfBook ? TextBook : PdfBook,
      ),
    )).book;
    return book != null && index.visibility.allowsBook(book) ? book : null;
  }

  Future<FindRefOpenFormat?> alternativeFor(DbReferenceResult ref) async {
    if (ref.isPdf ? ref.filePath.isEmpty : ref.bookId <= 0) return null;
    final snapshot = await _snapshot();
    if (snapshot == null) return null;
    final source = _sourceBook(ref, snapshot.index);
    if (source == null) return null;
    final companion = _companion(source, snapshot.index);
    if (companion == null) return null;
    // מקור הטקסט כבר זוהה בעץ לפי id, כמו ב-_prepareRef. מסכת בבלי עם
    // PDF נלווה והעדפת PDF נפתחת בו כרגיל, ולכן הפעולה החלופית היא טקסט.
    final normallyPdf =
        source is PdfBook ||
        source.source.isOfficial &&
            talmudBavliOpensInPdf() &&
            isTalmudBavliBook(source) &&
            isTalmudBavliBook(companion);
    return normallyPdf ? FindRefOpenFormat.text : FindRefOpenFormat.pdf;
  }

  Future<FindRefFormatTarget?> prepare(
    DbReferenceResult ref,
    FindRefOpenFormat format,
  ) async {
    final snapshot = await _snapshot();
    if (snapshot == null) return null;
    final source = _sourceBook(ref, snapshot.index);
    if (source == null) return null;
    final wantsPdf = format == FindRefOpenFormat.pdf;
    final target = (source is PdfBook) == wantsPdf
        ? source
        : _companion(source, snapshot.index);
    if (target == null || (target is PdfBook) != wantsPdf) return null;
    final hasLocation = ref.reference != ref.title;
    final changed = !identical(source, target);
    if (!identical(
      DataRepository.instance.libraryCacheIdentity,
      snapshot.identity,
    )) {
      return null;
    }
    int? position = ref.segment.toInt();
    try {
      if (changed) {
        if (!hasLocation) {
          position = wantsPdf ? 1 : 0;
        } else if (source is TextBook && target is PdfBook) {
          position = await textToPdfPage(source, position, pdfBook: target);
        } else if (source is PdfBook && target is TextBook) {
          position = await pdfToTextPage(
            source,
            const [],
            position,
            textBook: target,
          );
        }
      }
    } catch (error, stack) {
      debugPrint('[FindRef] alternate format mapping failed: $error\n$stack');
      position = null;
    }
    return FindRefFormatTarget(
      book: target,
      index: position,
      catalogIdentity: snapshot.identity,
      hasExplicitLocation: hasLocation,
      formatChanged: changed,
    );
  }
}
