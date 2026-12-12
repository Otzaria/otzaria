import 'package:otzaria/data/cache/acronyms_cache.dart';
import 'package:otzaria/data/cache/books_cache.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';

/// חיפוש בשמות מפרשים במנוע של חיפוש הכותרות בספרייה: מתעלם מגרשיים וממקפים,
/// סלחני לטעות כתיב, מתאים מילים בכל סדר, ומכיר כינויים ("ר"ח ב"ק").
class CommentatorSearchIndex {
  /// [aliasesOf] מחזיר כינויים מנורמלים של מפרש, כפי שנשמרים ב-[AcronymsCache].
  CommentatorSearchIndex(
    Iterable<String> titles, {
    required List<String> Function(String title) aliasesOf,
  }) : _titles = titles.toSet().toList(growable: false) {
    _index = PreparedBookSearchIndex([
      for (var i = 0; i < _titles.length; i++)
        BookSearchEntry(
          index: i,
          title: _titles[i],
          author: '',
          topics: '',
          acronyms: aliasesOf(_titles[i]),
        ),
    ]);
  }

  /// מאתר כינויים רק לכותרות בחלונית. ללא עץ ספרייה משתמש בקטלוג הרשמי הרזה.
  factory CommentatorSearchIndex.forLibrary(
    Iterable<String> titles, {
    required Library? library,
    required AcronymsCache acronyms,
    Iterable<BookCacheEntry> officialBooks = const [],
  }) {
    final wanted = titles.toSet();
    final catalogBooks = <String, Book>{};
    void collect(Category category) {
      for (final book in category.books) {
        if (!wanted.contains(book.title)) continue;
        final existing = catalogBooks[book.title];
        if (existing == null || (existing is! TextBook && book is TextBook)) {
          catalogBooks[book.title] = book;
        }
      }
      category.subCategories.forEach(collect);
    }

    if (library != null) collect(library);
    final officialIds = <String, int>{};
    if (library == null) {
      for (final book in officialBooks) {
        if (wanted.contains(book.title)) {
          officialIds.putIfAbsent(book.title, () => book.id);
        }
      }
    }
    return CommentatorSearchIndex(
      wanted,
      aliasesOf: (title) {
        final book = catalogBooks[title];
        return acronyms.aliasesFor(
          book?.source ?? BookSource.official,
          book != null && book.source.isOfficial && !book.isOfficialLibraryBook
              ? null
              : book?.id ?? officialIds[title],
          title,
        );
      },
    );
  }

  final List<String> _titles;
  late final PreparedBookSearchIndex _index;

  /// המפרשים התואמים ל-[rawQuery]. `null` — אין בשאילתה מילים, ולכן אין סינון.
  Set<String>? match(String rawQuery) {
    final query = BookSearchQuery.parse(rawQuery, sortByRatio: false);
    if (query.queryWords.isEmpty) return null;
    return {for (final i in _index.search(query).indices) _titles[i]};
  }
}
