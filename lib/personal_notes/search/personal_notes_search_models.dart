import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/models/personal_notes_sort_order.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';

import 'personal_notes_search_cancellation.dart';

/// הסינון של מנהל ההערות. כל התנאים חלים לפני הספירה והדפדוף.
class PersonalNotesSearchOptions {
  const PersonalNotesSearchOptions({
    this.sortOrder = PersonalNotesSortOrder.bookLocation,
    this.tag,
    this.updatedFrom,
    this.updatedThrough,
    this.missingOnly = false,
    this.includeMissing = true,
    this.allowGeneralBookFilter = false,
  });

  final PersonalNotesSortOrder sortOrder;
  final String? tag;
  final DateTime? updatedFrom;
  final DateTime? updatedThrough;
  final bool missingOnly;
  final bool includeMissing;

  /// הבחירה המפורשת ב״הערות כלליות״ במנהל. בסינון ספר רגיל הן אינן נכללות.
  final bool allowGeneralBookFilter;
}

class PersonalNotesSearchHit {
  const PersonalNotesSearchHit({
    required this.note,
    required this.snippet,
    this.highlights = const [],
  });

  final PersonalNote note;
  final String snippet;
  final List<({int start, int end})> highlights;
}

class PersonalNotesSearchPage {
  PersonalNotesSearchPage({
    required Iterable<PersonalNotesSearchHit> hits,
    required this.total,
    this.totalWithoutBookFilter,
    required this.offset,
    required this.revision,
  }) : hits = List.unmodifiable(hits);

  final List<PersonalNotesSearchHit> hits;
  final int total;

  /// מניין עם אותם תנאי חיפוש פרט לסינון הספרים, אם התבקש.
  final int? totalWithoutBookFilter;

  final int offset;
  final PersonalNotesSearchRevision revision;

  int get nextOffset => offset + hits.length;
  bool get hasMore => nextOffset < total;
}

/// מפתחות וספירות בלבד; תוכן ההערות אינו נטען לצורך עץ הניווט או מסנן התגיות.
class PersonalNotesSearchCatalog {
  PersonalNotesSearchCatalog({
    required Iterable<BookNotesInfo> books,
    required Iterable<String> tags,
    required this.missingCount,
    required this.revision,
  }) : books = List.unmodifiable(books),
       tags = List.unmodifiable(tags);

  final List<BookNotesInfo> books;
  final List<String> tags;
  final int missingCount;
  final PersonalNotesSearchRevision revision;
}
