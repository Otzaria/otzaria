import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/tools/biographies/models/biography.dart';
import 'package:otzaria/tools/biographies/repository/biographies_repository.dart';

typedef _YearsVersion = ({int authorsRevision, Object? libraryIdentity});

/// מסתמך רק על מיפוי המחברים המפורש של הקטלוג הרשמי;
/// אינו מסיק תאריכים מתקופה, משם דומה או מטקסט הביוגרפיה.
class BookChronologyRepository {
  static final instance = BookChronologyRepository();

  final BiographiesRepository _biographies;

  BookChronologyRepository({BiographiesRepository? biographies})
    : _biographies = biographies ?? BiographiesRepository.instance;

  static int? knownDeathYear(Biography biography) =>
      biography.died?.mainGregorianYear;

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

  ({_YearsVersion version, Map<int, int> years})? _cachedYears;
  ({_YearsVersion version, Future<void> request})? _loadingYears;

  _YearsVersion get _yearsVersion => (
    authorsRevision: _biographies.catalogAuthorRevision,
    libraryIdentity: _biographies.libraryCacheIdentity,
  );

  /// שנת פטירה לפי מזהה ספר רשמי. בזמן טעינה מחזירה null.
  int? cachedDeathYearById(int bookId) {
    final cached = _cachedYears;
    if (cached != null && cached.version == _yearsVersion) {
      return cached.years[bookId];
    }
    unawaited(warmUpDeathYearsById());
    return null;
  }

  /// טוען את שנות הפטירה ברקע עם פתיחת חלון האיתור.
  Future<void> warmUpDeathYearsById() {
    final current = _yearsVersion;
    if (_cachedYears?.version == current) return Future.value();
    if (_loadingYears case (:final version, :final request)
        when version == current) {
      return request;
    }
    _cachedYears = null;
    final books = _biographies.libraryBooks();
    // בקשת הספרים יכולה להתחיל לטעון קטלוג שעדיין אין לו מזהה.
    final version = _yearsVersion;
    final request = _loadYearsById(version, books).whenComplete(() {
      if (_loadingYears?.version == version) _loadingYears = null;
    });
    _loadingYears = (version: version, request: request);
    return request;
  }

  /// שנות הפטירה של ספרים רשמיים לפי כותרת, מטבלת המזהים
  /// ([warmUpDeathYearsById]), בלי להשאיר בזיכרון את חבילת הביוגרפיות.
  Future<Map<String, int>> deathYearsByTitle(Iterable<String> titles) async {
    try {
      await warmUpDeathYearsById();
      final byTitle = await _biographies.libraryBooksByTitle();
      return {
        for (final title in titles)
          if (byTitle[title]?.id case final int id)
            if (cachedDeathYearById(id) case final int year) title: year,
      };
    } catch (error) {
      debugPrint('Commentator chronology unavailable: $error');
      return const {};
    }
  }

  Future<void> _loadYearsById(
    _YearsVersion version,
    Future<List<Book>> books,
  ) async {
    Map<int, int> years;
    try {
      final (byAuthor, catalog) = await (
        _biographies.catalogAuthorYears(knownDeathYear),
        books,
      ).wait;
      if (version != _yearsVersion) return;
      years = {
        for (final book in catalog)
          if (book.id case final int id)
            if (_commonDeathYear(book, (name) => byAuthor[name])
                case final int year)
              id: year,
      };
    } catch (error) {
      debugPrint('Book chronology by id unavailable: $error');
      years = const {};
    }
    if (version == _yearsVersion) {
      _cachedYears = (version: version, years: years);
    }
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
