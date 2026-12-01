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

  static int? knownDeathYear(Biography biography) {
    final value = biography.died?.gregorian?.trim();
    if (value == null || !RegExp(r'^-?\d{1,4}$').hasMatch(value)) return null;
    final year = int.tryParse(value);
    return year == 0 ? null : year;
  }

  /// דרושה אותה שנה מוכרת לכל המחברים. סדר שמותיהם בקטלוג אלפביתי,
  /// ולכן אין קדימות למחבר הראשון.
  static int? deathYearForBook(
    Book book,
    Map<String, Biography> authors,
  ) {
    if (!book.isOfficialLibraryBook || book.authors.isEmpty) return null;
    int? commonYear;
    for (final name in book.authors) {
      final biography = authors[name];
      if (biography == null) return null;
      final year = knownDeathYear(biography);
      if (year == null || (commonYear != null && commonYear != year)) {
        return null;
      }
      commonYear = year;
    }
    return commonYear;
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
    BookSource source = BookSource.official,
    Map<String, BookSource> sourceByTitle = const {},
  }) async {
    final officialTitles = titles
        .where((title) => (sourceByTitle[title] ?? source).isOfficial)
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
