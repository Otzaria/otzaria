import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/tools/biographies/models/biography.dart';
import 'package:otzaria/tools/biographies/repository/biographies_repository.dart';

/// מסתמך רק על מיפוי המחברים המפורש של הקטלוג הרשמי;
/// אינו מסיק תאריכים מתקופה, משם דומה או מטקסט הביוגרפיה.
class BookChronologyRepository {
  static final instance = BookChronologyRepository();

  final BiographiesRepository _biographies;

  BookChronologyRepository({BiographiesRepository? biographies})
    : _biographies = biographies ?? BiographiesRepository.instance;

  static int? knownDeathYear(Biography biography) =>
      biography.died?.gregorianYear;

  /// דרושה אותה שנה מוכרת לכל המחברים. סדר שמותיהם בקטלוג אלפביתי,
  /// ולכן אין קדימות למחבר הראשון.
  static int? deathYearForBook(
    Book book,
    Map<String, Biography> authors,
  ) => _commonDeathYear(
    book,
    (name) => switch (authors[name]) {
      final Biography biography => knownDeathYear(biography),
      null => null,
    },
  );

  static int? _commonDeathYear(Book book, int? Function(String) yearOf) {
    if (!book.isOfficialLibraryBook || book.authors.isEmpty) return null;
    int? commonYear;
    for (final name in book.authors) {
      final year = yearOf(name);
      if (year == null || (commonYear != null && commonYear != year)) {
        return null;
      }
      commonYear = year;
    }
    return commonYear;
  }

  Map<int, int>? _yearsById;
  int? _yearsRevision;
  Future<void>? _loadingYearsById;

  /// שנת הפטירה של ספר רשמי לפי מזההו, לשימוש סינכרוני (דירוג באיתור,
  /// #6877). מחזירה null עד שהטעינה תסתיים; עדכון הביוגרפיות טוען מחדש.
  int? cachedDeathYearById(int bookId) {
    unawaited(warmUpDeathYearsById());
    return _yearsById?[bookId];
  }

  /// טוען ברקע את השנים של [cachedDeathYearById]. חלון האיתור קורא לזה
  /// כשהוא נפתח, כדי שגם החיפוש הראשון ימוין לפיהן.
  Future<void> warmUpDeathYearsById() {
    if (_yearsRevision == _biographies.revision) return Future.value();
    return _loadingYearsById ??= _loadYearsById().whenComplete(
      () => _loadingYearsById = null,
    );
  }

  /// החבילה מפוענחת ב-isolate ואינה נשמרת; נשמרים רק זוגות מזהה–שנה.
  Future<void> _loadYearsById() async {
    final revision = _biographies.revision;
    Map<int, int> years;
    try {
      final byAuthor = await _biographies.catalogAuthorYears(knownDeathYear);
      years = {
        for (final book in await _biographies.libraryBooks())
          if (book.id case final int id)
            if (_commonDeathYear(book, (name) => byAuthor[name])
                case final int year)
              id: year,
      };
    } catch (error) {
      debugPrint('Book chronology by id unavailable: $error');
      years = const {};
    }
    _yearsById = years;
    _yearsRevision = revision;
  }

  Future<Map<Book, int>> forBooks(Iterable<Book> books) async {
    final official = books.where((book) => book.isOfficialLibraryBook).toList();
    final names = {for (final book in official) ...book.authors};
    if (names.isEmpty) return const {};
    try {
      final authors = await _biographies.forCatalogAuthors(names);
      return {
        for (final book in official)
          if (deathYearForBook(book, authors) case final int year) book: year,
      };
    } catch (error) {
      // כשל במטא־נתון אופציונלי לא חוסם פתיחת ספר או דפדוף במדף.
      debugPrint('Book chronology unavailable: $error');
      return const {};
    }
  }

  Future<Map<String, int>> forCommentators(
    Iterable<String> titles, {
    required Map<String, BookSource> sourceByTitle,
  }) async {
    final officialTitles = titles
        .where((title) => sourceByTitle[title]?.isOfficial == true)
        .toSet();
    if (officialTitles.isEmpty) return const {};
    try {
      // כותרת רשמית כפולה אינה ממופה. ספר אישי או מצורף לא יקבל
      // שנה מספר רשמי בעל אותו שם.
      final byTitle = await _biographies.libraryBooksByTitle();
      final books = [
        for (final title in officialTitles)
          if (byTitle[title] case final Book book) book,
      ];
      final years = await forBooks(books);
      return {for (final entry in years.entries) entry.key.title: entry.value};
    } catch (error) {
      debugPrint('Commentator chronology unavailable: $error');
      return const {};
    }
  }
}
