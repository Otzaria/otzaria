import 'package:otzaria/data/cache/acronyms_cache.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/find_ref/repository/library_book_index.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';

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

  /// הכינויים מהמסד, כשהספרייה כבר נטענה; אחרת רק אלה שנגזרים מהכותרת.
  factory CommentatorSearchIndex.forLibrary(
    Iterable<String> titles, {
    required Library? library,
    required AcronymsCache acronyms,
  }) {
    final books = library == null ? null : LibraryBookIndex(library);
    return CommentatorSearchIndex(
      titles,
      aliasesOf: (title) {
        final book = books?.resolveCommentatorBook(title, bookId: null);
        return acronyms.aliasesFor(
          book?.source ?? BookSource.official,
          book?.id,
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
