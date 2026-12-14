import 'dart:async';

import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/search/personal_notes_search.dart';
import 'package:otzaria/personal_notes/search/personal_notes_search_normalizer.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';

/// UI fixtures only. Real SQL, paging, migration and interruption are exercised
/// separately against personal_notes.db in personal_notes_search*_test.dart.
class MemoryPersonalNotesSearch extends PersonalNotesSearch {
  MemoryPersonalNotesSearch(this.read);

  final FutureOr<Iterable<PersonalNote>> Function() read;

  Future<List<PersonalNote>> readNotes(
    PersonalNotesSearchCancellation? cancellation,
  ) async {
    final notes = List<PersonalNote>.of(await read());
    cancellation?.throwIfCancelled();
    return notes;
  }

  PersonalNotesSearchRevision revisionOf(Iterable<PersonalNote> notes) => (
    generation: 0,
    revision: Object.hashAll(notes),
    dataVersion: 0,
  );

  @override
  Future<PersonalNotesSearchCatalog> catalog({
    PersonalNotesSearchCancellation? cancellation,
  }) async {
    final notes = await readNotes(cancellation);
    final byBook = <String, List<PersonalNote>>{};
    for (final note in notes) {
      (byBook[note.bookId] ??= []).add(note);
    }
    return PersonalNotesSearchCatalog(
      books: [
        for (final entry in byBook.entries)
          BookNotesInfo(
            bookId: entry.key,
            noteCount: entry.value.length,
            lastUpdated: entry.value
                .map((note) => note.updatedAt)
                .reduce((a, b) => a.isAfter(b) ? a : b),
          ),
      ],
      tags: normalizePersonalNoteTags(notes.expand((note) => note.tags)),
      missingCount: notes
          .where((note) => !note.isBookNote && !note.hasLocation)
          .length,
      revision: revisionOf(notes),
    );
  }

  @override
  Future<PersonalNotesSearchPage> query(
    String text, {
    PersonalNotesSearchOptions options = const PersonalNotesSearchOptions(),
    PersonalNotesTextQuery? textQuery,
    Set<String>? bookFilter,
    bool includeTotalWithoutBookFilter = false,
    int offset = 0,
    int limit = 50,
    PersonalNotesSearchRevision? expectedRevision,
    PersonalNotesSearchCancellation? cancellation,
  }) async {
    if (textQuery != null) {
      throw UnsupportedError(
        'Structured note queries require a real database fixture',
      );
    }
    final all = await readNotes(cancellation);
    final revision = revisionOf(all);
    if (expectedRevision != null && expectedRevision != revision) {
      throw const PersonalNotesSearchStale();
    }
    final raw = text.trim().toLowerCase();
    final normalized = raw.isEmpty ? '' : normalizePersonalNotesSearchText(raw);
    int day(DateTime date) => date.year * 10000 + date.month * 100 + date.day;
    final matches = all.where((note) {
      final missing = !note.isBookNote && !note.hasLocation;
      if (options.missingOnly && !missing) return false;
      if (!options.missingOnly && !options.includeMissing && missing) {
        return false;
      }
      if (options.tag != null &&
          !note.tags.any(
            (tag) =>
                personalNoteTagKey(tag) == personalNoteTagKey(options.tag!),
          )) {
        return false;
      }
      if (options.updatedFrom != null &&
          day(note.updatedAt) < day(options.updatedFrom!)) {
        return false;
      }
      if (options.updatedThrough != null &&
          day(note.updatedAt) > day(options.updatedThrough!)) {
        return false;
      }
      return raw.isEmpty ||
          note.bookId.toLowerCase().contains(raw) ||
          (note.lineNumber?.toString().contains(raw) ?? false) ||
          note.contentPlain.toLowerCase().contains(raw) ||
          (normalized.isNotEmpty &&
              normalizePersonalNotesSearchText(note.contentPlain)
                  .contains(normalized));
    }).toList();
    final notes =
        (bookFilter == null
              ? matches
              : matches.where((note) {
                  return bookFilter.contains(note.bookId) &&
                      (!note.isGeneralNote || options.allowGeneralBookFilter);
                }).toList())
          ..sort(options.sortOrder.compare);
    return PersonalNotesSearchPage(
      hits: notes
          .skip(offset)
          .take(limit)
          .map(
            (note) =>
                PersonalNotesSearchHit(note: note, snippet: note.contentPlain),
          ),
      total: notes.length,
      totalWithoutBookFilter: includeTotalWithoutBookFilter
          ? matches.length
          : null,
      offset: offset,
      revision: revision,
    );
  }

  @override
  Future<List<PersonalNote>> snapshot({
    PersonalNotesSearchCancellation? cancellation,
  }) async {
    final notes = await readNotes(cancellation);
    return List.unmodifiable(notes);
  }

  @override
  Future<void> dispose() async {}
}

/// Existing delayed UI datasets expose one completer per book. This adapter
/// assembles a single fake query response; it is not a production loading path.
class DelayedMemoryPersonalNotesSearch extends MemoryPersonalNotesSearch {
  DelayedMemoryPersonalNotesSearch({
    required this.listBooks,
    required this.loadBook,
  }) : super(() => const []);

  final Future<List<BookNotesInfo>> Function() listBooks;
  final Future<List<PersonalNote>> Function(String bookId) loadBook;
  List<BookNotesInfo> _books = [];

  @override
  PersonalNotesSearchRevision revisionOf(Iterable<PersonalNote> notes) =>
      (generation: 0, revision: 0, dataVersion: 0);

  @override
  Future<PersonalNotesSearchCatalog> catalog({
    PersonalNotesSearchCancellation? cancellation,
  }) async {
    final books = await listBooks();
    cancellation?.throwIfCancelled();
    _books = books;
    return PersonalNotesSearchCatalog(
      books: books,
      tags: const [],
      missingCount: 0,
      revision: revisionOf(const []),
    );
  }

  @override
  Future<List<PersonalNote>> readNotes(
    PersonalNotesSearchCancellation? cancellation,
  ) async {
    final notes = <PersonalNote>[];
    for (final book in List.of(_books)) {
      notes.addAll(await loadBook(book.bookId));
      cancellation?.throwIfCancelled();
    }
    return notes;
  }

  @override
  Future<List<PersonalNote>> snapshot({
    PersonalNotesSearchCancellation? cancellation,
  }) async {
    _books = await listBooks();
    cancellation?.throwIfCancelled();
    return super.snapshot(cancellation: cancellation);
  }
}
