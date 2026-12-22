// seforim-engine branch: the search result and request model types the app
// kept from Otzaria's former search engine 7.2.0 (its generated API, copied as is so
// saved JSON, enum names and equality stay the same), now owned by the app:
// the engine (package:otzaria_search) fills them.
import 'package:otzaria_search/otzaria_text.dart'
    as engine
    show HighlightPattern;
import 'package:otzaria_search/otzaria_text.dart'
    show HighlightMatcher, HighlightRange, UserRegexKind;

// The engine's Otzaria helpers (query split, highlight patterns and matchers,
// user regex, book stamps) and its WordMatchMode (same names as the app's saved JSON).
export 'package:otzaria_search/otzaria_text.dart' hide HighlightPattern;

enum ResultsOrder { catalogue, relevance, generation }

class SearchResult {
  final String title;
  final String reference;
  final String text;
  final BigInt id;
  final BigInt segment;
  final bool isPdf;
  final String filePath;

  /// כמה תוצאות גולמיות מאוחדות בכרטיס הזה (1 = ללא איחוד). ראו
  /// [`ResultGrouping`]: בחיפוש מקובץ התוצאה היא נציג הקבוצה, והמונה
  /// הוא "נמצאו X תוצאות בטווח". כש-`truncated` דלוק המונה הוא תחתית —
  /// קבוצה שפונתה מהתקרה וחזרה מאבדת את חבריה המוקדמים.
  final int mergedCount;

  /// שאר חברות הקבוצה (ללא הנציג), עד [`MERGED_SIBLINGS_CAP`] — מיקומים
  /// בלבד, בלי snippet, כדי שהאפליקציה תוכל להציג "הרחב" ולקפוץ אליהן.
  /// `merged_count` עשוי לעלות על `merged.len() + 1` כשהקבוצה גדולה מהתקרה.
  final List<MergedSibling> merged;

  /// Whether `text` is the line this document was indexed from. Always
  /// [`TextStatus::Ok`] for text stored in the index; see [`TextStorage`].
  final TextStatus textStatus;

  /// The phrase continues from the end of this line onto the start of the next
  /// line (the document with `id + 1`): `text` is the end of this line and the start
  /// of the next, joined at a `<br>` line break, with the phrase painted across it.
  /// Such a hit is counted once, for this line.
  final bool continuesToNextLine;

  const SearchResult({
    required this.title,
    required this.reference,
    required this.text,
    required this.id,
    required this.segment,
    required this.isPdf,
    required this.filePath,
    required this.mergedCount,
    required this.merged,
    required this.textStatus,
    required this.continuesToNextLine,
  });

  @override
  int get hashCode =>
      title.hashCode ^
      reference.hashCode ^
      text.hashCode ^
      id.hashCode ^
      segment.hashCode ^
      isPdf.hashCode ^
      filePath.hashCode ^
      mergedCount.hashCode ^
      merged.hashCode ^
      textStatus.hashCode ^
      continuesToNextLine.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SearchResult &&
          runtimeType == other.runtimeType &&
          title == other.title &&
          reference == other.reference &&
          text == other.text &&
          id == other.id &&
          segment == other.segment &&
          isPdf == other.isPdf &&
          filePath == other.filePath &&
          mergedCount == other.mergedCount &&
          merged == other.merged &&
          textStatus == other.textStatus &&
          continuesToNextLine == other.continuesToNextLine;
}

/// חברת קבוצה מאוחדת: מיקום בלבד (בלי טקסט/הדגשה) — מספיק כדי להציג
/// שורת-משנה בכרטיס מקובץ ולפתוח את הספר במקום הנכון.
class MergedSibling {
  final String title;
  final String reference;
  final BigInt id;
  final BigInt segment;
  final bool isPdf;
  final String filePath;

  const MergedSibling({
    required this.title,
    required this.reference,
    required this.id,
    required this.segment,
    required this.isPdf,
    required this.filePath,
  });

  @override
  int get hashCode =>
      title.hashCode ^
      reference.hashCode ^
      id.hashCode ^
      segment.hashCode ^
      isPdf.hashCode ^
      filePath.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MergedSibling &&
          runtimeType == other.runtimeType &&
          title == other.title &&
          reference == other.reference &&
          id == other.id &&
          segment == other.segment &&
          isPdf == other.isPdf &&
          filePath == other.filePath;
}

/// Whether a result's text is the line its document was indexed from.
///
/// - `Ok` — it is (always, for text stored in the index).
/// - `Stale` — the library database no longer matches the index (the row changed
///   in any way, moved or disappeared). `text` is the database's current line,
///   HTML-escaped and unhighlighted (empty when the row is gone). Reindexing the
///   book fixes it.
/// - `Unavailable` — the line source is unconfigured, suspended, busy (another
///   connection is writing the database) or unreadable. `text` is empty.
enum TextStatus { ok, stale, unavailable }

/// טווח הקרבה הנדרש בין מילות שאילתה מרובת-מילים במסלול המתקדם.
enum SearchScope {
  /// ההתנהגות הקיימת: המילים מופיעות לפי סדר השאילתה, עם מגבלת
  /// מילים-ביניים לכל זוג סמוך (`distance` / `custom_spacing`).
  wordDistance,

  /// כל המילים באותה פסקה (מסמך אינדקס אחד = שורת ספר), בכל סדר ובכל
  /// מרחק. `distance`/`custom_spacing` אינם רלוונטיים במצב זה.
  sameParagraph,

  /// כל המילים תחת אותה כותרת (אותו בלוק `reference` — סעיף/פרק), גם
  /// כשהן פזורות על פני שורות שונות. התוצאות הן השורות שבתוך סעיף
  /// חותך שמכילות מילה מהשאילתה.
  sameSection,
}

/// מצב איחוד תוצאות. `None` בפרמטר `grouping` = ההתנהגות הקיימת (שטוח).
///
/// - `SameSection` — כל התוצאות שתחת אותה כותרת באותו ספר (אותו `sectionId`;
///   ב-PDF: אותו עמוד) מתאחדות לכרטיס אחד עם מונה — "נמצאו X תוצאות בטווח".
/// - `IdenticalText` — שורות שגוף הטקסט העברי שלהן זהה (חתימת `lineHash`)
///   מתאחדות גם חוצה-ספרים — אותה משנה במהדורות שונות, מדרש מצוטט וכו'.
///   שורה קצרה מדי לחתימה (ראו [`line_dedup_hash`]) לעולם אינה מתאחדת.
///
/// הנציג של קבוצה הוא התוצאה הטובה ביותר לפי סדר המיון הנוכחי, והקבוצות
/// ממוינות לפי הנציג; `limit`/`offset` נספרים בקבוצות (לא בתוצאות גולמיות).
enum ResultGrouping { sameSection, identicalText }

/// One event of a combined stream search (`search_*_stream_with_counts`).
///
/// The first event carries the counts computed in the *same* index pass as
/// the ranked results (`total_count` + `book_counts`, with empty `results`);
/// every following event is a snippet-built results chunk (`None` counts).
/// One user search previously cost three full query executions — stream,
/// total count, and count-by-book — this collapses them into one.
class SearchStreamUpdate {
  /// Full hit count of the query; `Some` only on the first event.
  final int? totalCount;

  /// Live-document count per distinct `filePath`; `Some` only on the first
  /// event. Sums to `total_count`.
  final Map<String, int>? bookCounts;

  /// The results chunk (empty on the first, counts-bearing event).
  final List<SearchResult> results;

  /// `true` when a broad single-word query overflowed its collection budget
  /// and only the highest-priority term expansions were served, so both the
  /// counts and the results are partial (see [`SearchEngine::single_regex_term_query`]).
  /// Meaningful only on the first, counts-bearing event; always `false` on
  /// result chunks and on the mark-free exact/fuzzy paths, which never
  /// degrade this way (the vocalized exact/fuzzy paths can, like the
  /// advanced path). A *grouped* search on any path can also set it when
  /// the group cap overflows ([`GROUP_COLLECTOR_MAX_GROUPS`]) — then
  /// `group_count` is a lower bound while `total_count`/`book_counts`
  /// stay exact. The UI surfaces this as a "results may be partial —
  /// narrow the search" warning.
  final bool truncated;

  /// מספר הקבוצות הכולל כשהחיפוש רץ עם `grouping`; `Some` רק באירוע
  /// הראשון (נושא-הספירות), כמו `total_count`. `total_count` ו-
  /// `book_counts` נשארים ספירות גולמיות גם בחיפוש מקובץ.
  final int? groupCount;

  const SearchStreamUpdate({
    this.totalCount,
    this.bookCounts,
    required this.results,
    required this.truncated,
    this.groupCount,
  });

  @override
  int get hashCode =>
      totalCount.hashCode ^
      bookCounts.hashCode ^
      results.hashCode ^
      truncated.hashCode ^
      groupCount.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SearchStreamUpdate &&
          runtimeType == other.runtimeType &&
          totalCount == other.totalCount &&
          bookCounts == other.bookCounts &&
          results == other.results &&
          truncated == other.truncated &&
          groupCount == other.groupCount;
}

class SearchPageResult {
  final int totalCount;
  final List<SearchResult> results;

  /// `true` when a broad single-word query overflowed its collection budget
  /// and only the highest-priority term expansions were served, so both
  /// `total_count` and `results` are partial (see
  /// [`SearchEngine::single_regex_term_query`]). The regex, advanced and
  /// *vocalized* exact/fuzzy paths can degrade this way (a vocalized word
  /// materializes a term set like an advanced word); the mark-free
  /// exact/fuzzy paths never do this. A *grouped* search on any path can
  /// also set it when the group cap overflows
  /// ([`GROUP_COLLECTOR_MAX_GROUPS`]) — then `group_count` is a lower
  /// bound while `total_count` stays exact.
  final bool truncated;

  /// מספר הקבוצות הכולל כשהחיפוש רץ עם `grouping` — זה המספר שדפדוף
  /// (limit/offset) נספר בו. `None` בחיפוש שטוח. `total_count` נשאר
  /// תמיד ספירת התוצאות הגולמיות.
  final int? groupCount;

  const SearchPageResult({
    required this.totalCount,
    required this.results,
    required this.truncated,
    this.groupCount,
  });

  @override
  int get hashCode =>
      totalCount.hashCode ^
      results.hashCode ^
      truncated.hashCode ^
      groupCount.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SearchPageResult &&
          runtimeType == other.runtimeType &&
          totalCount == other.totalCount &&
          results == other.results &&
          truncated == other.truncated &&
          groupCount == other.groupCount;
}

class FacetCount {
  final String path;
  final BigInt count;

  const FacetCount({required this.path, required this.count});

  @override
  int get hashCode => path.hashCode ^ count.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FacetCount &&
          runtimeType == other.runtimeType &&
          path == other.path &&
          count == other.count;
}

/// A total hit count paired with the single-word truncation flag — the
/// status-bearing return of [`SearchEngine::count_with_status`] and its
/// advanced/exact/fuzzy variants. `truncated` carries the same meaning as
/// [`SearchStreamUpdate::truncated`]: `true` when a broad single-word query
/// overflowed its collection budget, so `count` undercounts the true total.
class CountResult {
  final int count;
  final bool truncated;

  const CountResult({required this.count, required this.truncated});

  @override
  int get hashCode => count.hashCode ^ truncated.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CountResult &&
          runtimeType == other.runtimeType &&
          count == other.count &&
          truncated == other.truncated;
}

/// Per-`filePath` live-document counts paired with the truncation flag — the
/// status-bearing return of [`SearchEngine::count_by_book_with_status`] and
/// its advanced/exact/fuzzy variants. When `truncated`, the per-book counts
/// are partial.
class BookCountResult {
  final Map<String, int> counts;
  final bool truncated;

  const BookCountResult({required this.counts, required this.truncated});

  @override
  int get hashCode => counts.hashCode ^ truncated.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BookCountResult &&
          runtimeType == other.runtimeType &&
          counts == other.counts &&
          truncated == other.truncated;
}

/// Per-child facet counts paired with the truncation flag — the status-bearing
/// return of [`SearchEngine::get_facet_counts_with_status`] and its
/// advanced/exact/fuzzy variants. When `truncated`, the facet counts are
/// partial.
class FacetCountsResult {
  final List<FacetCount> counts;
  final bool truncated;

  const FacetCountsResult({required this.counts, required this.truncated});

  @override
  int get hashCode => counts.hashCode ^ truncated.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FacetCountsResult &&
          runtimeType == other.runtimeType &&
          counts == other.counts &&
          truncated == other.truncated;
}

/// One event of [`SearchEngine::search_user_regex_stream`].
///
/// The last event has `done` set and carries the final `total_count`/`book_counts` and
/// `truncated` (and `cancelled` when the token stopped it). Term kinds also send their counts
/// first, before the results, as the other streams do; a cross-space search reports
/// `progress_done`/`progress_total` (candidate lines, or books read) and `found_so_far`
/// while it runs, and the page's results as soon as they are found.
class UserRegexStreamUpdate {
  final UserRegexKind kind;
  final List<SearchResult> results;

  /// One entry per result, in order.
  final List<UserRegexLineMatches> matchRanges;
  final int? totalCount;
  final Map<String, int>? bookCounts;
  final int foundSoFar;
  final int progressDone;
  final int progressTotal;

  /// Partial: a term budget ran out, more than `MAX_LINE_HITS` lines matched, or some lines
  /// could not be read (the library database suspended or busy).
  final bool truncated;
  final bool done;
  final bool cancelled;

  const UserRegexStreamUpdate({
    required this.kind,
    required this.results,
    required this.matchRanges,
    this.totalCount,
    this.bookCounts,
    required this.foundSoFar,
    required this.progressDone,
    required this.progressTotal,
    required this.truncated,
    required this.done,
    required this.cancelled,
  });

  @override
  int get hashCode =>
      kind.hashCode ^
      results.hashCode ^
      matchRanges.hashCode ^
      totalCount.hashCode ^
      bookCounts.hashCode ^
      foundSoFar.hashCode ^
      progressDone.hashCode ^
      progressTotal.hashCode ^
      truncated.hashCode ^
      done.hashCode ^
      cancelled.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UserRegexStreamUpdate &&
          runtimeType == other.runtimeType &&
          kind == other.kind &&
          results == other.results &&
          matchRanges == other.matchRanges &&
          totalCount == other.totalCount &&
          bookCounts == other.bookCounts &&
          foundSoFar == other.foundSoFar &&
          progressDone == other.progressDone &&
          progressTotal == other.progressTotal &&
          truncated == other.truncated &&
          done == other.done &&
          cancelled == other.cancelled;
}

/// The match ranges of one result of a cross-space search.
class UserRegexLineMatches {
  /// UTF-16 ranges in the result's whole line as [`SearchEngine::get_document_by_id`]
  /// returns its `text` (the snippet is already painted). Empty for term kinds: their
  /// snippets are painted, and [`UserRegexMatcher`] finds them in the book.
  final List<HighlightRange> ranges;

  const UserRegexLineMatches({required this.ranges});

  @override
  int get hashCode => ranges.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UserRegexLineMatches &&
          runtimeType == other.runtimeType &&
          ranges == other.ranges;
}

/// Where a document's display text is kept.
///
/// - `InIndex` — in the index's doc store (PDF, file-backed and personal books,
///   attached databases, empty-book markers). The default everywhere. (Not
///   `Index`: Dart enums already have an `index` member.)
/// - `LibraryDb` — only in the inverted index; the display text is read from the
///   library database configured with [`configure_line_source`] when a result is
///   built. Only for an official book whose text came from that database's rows,
///   through [`SearchEngine::add_text_book`]: `file_path` must be `id:<bookId>`, and
///   a document's `segment` is the 0-based position of its row among the book's
///   rows ordered by `lineIndex`. Each line keeps a check of its exact text
///   (`lineCheck`), which the row read back must match. The lines the call lists in
///   `stored_lines` are stored as for `InIndex` instead. A personal book
///   (`uid:<bookId>`) is read the same way from the user-books database configured
///   with [`configure_user_books_line_source`], and a book of an attached database
///   (`db:<slug>:<bookId>`) from the one configured with
///   [`configure_attached_line_source`].
enum TextStorage { libraryDb, inIndex }

/// What the index records about one book: [`SearchEngine::get_book_stamps`]. A stamp is 0
/// when the book was written without it, or when its documents disagree on it (a partial
/// rewrite): either way it proves nothing.
class BookStamps {
  final String filePath;

  /// The high half of the book's document ids, assigned by the engine.
  final int bookNumber;

  /// Live documents of the book.
  final int documents;

  /// [`compute_book_fingerprint`]: text and metadata.
  final BigInt contentHash;

  /// [`compute_content_fingerprint`] of the book's raw text.
  final BigInt textHash;

  /// [`compute_book_metadata_fingerprint`].
  final BigInt metadataHash;

  /// The caller's `source_hash`, stored as given.
  final BigInt sourceHash;

  const BookStamps({
    required this.filePath,
    required this.bookNumber,
    required this.documents,
    required this.contentHash,
    required this.textHash,
    required this.metadataHash,
    required this.sourceHash,
  });

  @override
  int get hashCode =>
      filePath.hashCode ^
      bookNumber.hashCode ^
      documents.hashCode ^
      contentHash.hashCode ^
      textHash.hashCode ^
      metadataHash.hashCode ^
      sourceHash.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BookStamps &&
          runtimeType == other.runtimeType &&
          filePath == other.filePath &&
          bookNumber == other.bookNumber &&
          documents == other.documents &&
          contentHash == other.contentHash &&
          textHash == other.textHash &&
          metadataHash == other.metadataHash &&
          sourceHash == other.sourceHash;
}

/// One book of [`SearchEngine::add_library_books`]: where its rows are, and everything the
/// index records about it, exactly as `add_text_book_bytes` takes it.
///
/// [`SearchEngine::add_library_books`]: crate::api::search_engine::SearchEngine::add_library_books
class LibraryBookInput {
  final LibraryBookSource source;

  /// The attached database's slug: given exactly when `source` is `Attached`.
  final String? attachedSlug;

  /// The book's `book.id` in that database.
  final int bookId;

  /// When given, the rows are read only if `book.title` is still this (the app's guard
  /// against a book id reused by a library update); otherwise the book is `Missing`.
  final String? dbTitle;
  final String title;
  final String topics;
  final String filePath;
  final List<String>? extraFacets;

  /// The book's `sourceHash` (the database's `book.contentHash`), stored as given;
  /// `None`/0 for none.
  final BigInt? sourceHash;

  /// As for `add_text_book_bytes`. `LibraryDb` is kept only when every row is one line
  /// (no row holds `\n`) and, in the library, the book has no `line_note` rows (their
  /// bodies are indexed back in their lines, as the app does); `file_path` must then be `id:<bookId>` (library),
  /// `uid:<bookId>` (user books) or `db:<slug>:<bookId>` (attached) of this very book.
  final TextStorage textStorage;

  const LibraryBookInput({
    required this.source,
    this.attachedSlug,
    required this.bookId,
    this.dbTitle,
    required this.title,
    required this.topics,
    required this.filePath,
    this.extraFacets,
    this.sourceHash,
    required this.textStorage,
  });

  @override
  int get hashCode =>
      source.hashCode ^
      attachedSlug.hashCode ^
      bookId.hashCode ^
      dbTitle.hashCode ^
      title.hashCode ^
      topics.hashCode ^
      filePath.hashCode ^
      extraFacets.hashCode ^
      sourceHash.hashCode ^
      textStorage.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LibraryBookInput &&
          runtimeType == other.runtimeType &&
          source == other.source &&
          attachedSlug == other.attachedSlug &&
          bookId == other.bookId &&
          dbTitle == other.dbTitle &&
          title == other.title &&
          topics == other.topics &&
          filePath == other.filePath &&
          extraFacets == other.extraFacets &&
          sourceHash == other.sourceHash &&
          textStorage == other.textStorage;
}

/// The outcome for one input book, in input order.
class LibraryBookResult {
  final int bookId;
  final LibraryBookStatus status;

  /// Documents added (0 unless `Indexed`).
  final int docs;

  /// The storage the book was indexed with (`InIndex` when `LibraryDb` was refused).
  final TextStorage textStorage;

  /// The number the engine gave the book (0 unless `Indexed`).
  final int bookNumber;

  /// The book's `contentHash`, as `compute_book_fingerprint` gives it (0 unless `Indexed`).
  final BigInt contentHash;

  /// The book's `textHash`, as `compute_content_fingerprint_bytes` gives it (0 unless
  /// `Indexed`).
  final BigInt textHash;

  /// The book's `metadataHash`, as `compute_book_metadata_fingerprint` gives it (0 unless
  /// `Indexed`).
  final BigInt metadataHash;

  /// The `source_hash` it was given (0 unless `Indexed`).
  final BigInt sourceHash;
  final String? error;

  const LibraryBookResult({
    required this.bookId,
    required this.status,
    required this.docs,
    required this.textStorage,
    required this.bookNumber,
    required this.contentHash,
    required this.textHash,
    required this.metadataHash,
    required this.sourceHash,
    this.error,
  });

  @override
  int get hashCode =>
      bookId.hashCode ^
      status.hashCode ^
      docs.hashCode ^
      textStorage.hashCode ^
      bookNumber.hashCode ^
      contentHash.hashCode ^
      textHash.hashCode ^
      metadataHash.hashCode ^
      sourceHash.hashCode ^
      error.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LibraryBookResult &&
          runtimeType == other.runtimeType &&
          bookId == other.bookId &&
          status == other.status &&
          docs == other.docs &&
          textStorage == other.textStorage &&
          bookNumber == other.bookNumber &&
          contentHash == other.contentHash &&
          textHash == other.textHash &&
          metadataHash == other.metadataHash &&
          sourceHash == other.sourceHash &&
          error == other.error;
}

/// The database a book's rows are read from.
enum LibraryBookSource {
  /// The library database configured with `configure_line_source` (`seforim.db`).
  library_,

  /// The user-books database configured with `configure_user_books_line_source`.
  userBooks,

  /// The attached database named by `attached_slug`, configured with
  /// `configure_attached_line_source`.
  attached,
}

/// What became of one book.
enum LibraryBookStatus {
  /// Its documents were added (`docs` of them).
  indexed,

  /// The book has no rows, its title did not match `db_title`, or its text is empty: the
  /// app's read finds nothing either, and falls back to the book's file.
  missing,

  /// The database could not be read now (unconfigured, suspended, missing, busy).
  unavailable,

  /// Reading or preparing the book failed; `error` says why. Nothing was added.
  failed,

  /// The token was cancelled before the book was added. Nothing was added.
  cancelled,
}

class DocumentInput {
  /// The 0-based position of the line in its book. The engine composes the document id
  /// from it and the book's number: `(bookNumber << 32) + ordinal + 1`.
  final int ordinal;
  final String title;
  final String reference;
  final String topics;
  final String text;
  final BigInt segment;
  final bool isPdf;
  final String filePath;

  /// Book-level **canonical** fingerprint for the `contentHash` column —
  /// [`compute_book_fingerprint`]: the raw text *plus* the metadata baked
  /// into the index (title, topics, extra facets). Recorded once for the book,
  /// so [`SearchEngine::get_book_fingerprints`] can compare an index
  /// against the current library source, including metadata-only changes.
  /// Never compare it against [`compute_content_fingerprint`] (text only) —
  /// that is `text_hash` below. `None`/`0` means "no fingerprint recorded"
  /// (e.g. PDF books).
  final BigInt? contentHash;

  /// Text-only fingerprint ([`compute_content_fingerprint`] over the raw
  /// book text) for the `textHash` column — unlike `content_hash` it does
  /// not shift when metadata changes, so
  /// [`SearchEngine::get_book_text_fingerprints`] detects content drift
  /// only. `None`/`0` means "no fingerprint recorded".
  final BigInt? textHash;

  /// An opaque hash of the book's source (the library database's `book.contentHash`),
  /// stored as given for [`SearchEngine::get_book_stamps`]. `None`/`0`: none.
  final BigInt? sourceHash;

  /// הטקסט המנוקד של השורה (נרמול [`normalize_vocalized_text_for_indexing`])
  /// עבור השדה `textVocalized`. `None` לשורה ללא ניקוד/טעמים — השורה
  /// פשוט לא תשתתף בחיפוש מנוקד. מסלול [`SearchEngine::add_text_book`]
  /// מחשב זאת בעצמו; השדה קיים לצינורות שמוסיפים מסמכים מוכנים.
  final String? textVocalized;

  /// The section (heading block) of the line, as the 0-based ordinal of the line that
  /// opens it. `None`: the line is a section of its own, so "under the same heading"
  /// behaves as "in the same line" for documents given no section.
  final int? sectionOrdinal;

  /// נתיבי facet נוספים לצד `topics` — ממדי סינון (מחבר/תקופה/ספר-יסוד),
  /// למשל `"/author/רש\"י"`, `"/era/ראשונים"`, `"/base"`. ראו
  /// [`FACET_DIMENSION_ROOTS`] לסמנטיקת הסינון (OR בתוך ממד, AND בין
  /// ממדים). `None` = אין.
  final List<String>? extraFacets;

  /// Where the display text is kept: `None` or [`TextStorage::InIndex`].
  /// `LibraryDb` is refused here — only [`SearchEngine::add_text_book`] can tie a
  /// line to its library row.
  final TextStorage? textStorage;

  const DocumentInput({
    required this.ordinal,
    required this.title,
    required this.reference,
    required this.topics,
    required this.text,
    required this.segment,
    required this.isPdf,
    required this.filePath,
    this.contentHash,
    this.textHash,
    this.sourceHash,
    this.textVocalized,
    this.sectionOrdinal,
    this.extraFacets,
    this.textStorage,
  });

  @override
  int get hashCode =>
      ordinal.hashCode ^
      title.hashCode ^
      reference.hashCode ^
      topics.hashCode ^
      text.hashCode ^
      segment.hashCode ^
      isPdf.hashCode ^
      filePath.hashCode ^
      contentHash.hashCode ^
      textHash.hashCode ^
      sourceHash.hashCode ^
      textVocalized.hashCode ^
      sectionOrdinal.hashCode ^
      extraFacets.hashCode ^
      textStorage.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DocumentInput &&
          runtimeType == other.runtimeType &&
          ordinal == other.ordinal &&
          title == other.title &&
          reference == other.reference &&
          topics == other.topics &&
          text == other.text &&
          segment == other.segment &&
          isPdf == other.isPdf &&
          filePath == other.filePath &&
          contentHash == other.contentHash &&
          textHash == other.textHash &&
          sourceHash == other.sourceHash &&
          textVocalized == other.textVocalized &&
          sectionOrdinal == other.sectionOrdinal &&
          extraFacets == other.extraFacets &&
          textStorage == other.textStorage;
}

/// One book's place for [`SearchEngine::set_book_order`]: by `catalogue_order`, and by
/// `generation_order` then `catalogue_order` (low first).
class BookOrderEntry {
  final String filePath;
  final int catalogueOrder;
  final int generationOrder;

  const BookOrderEntry({
    required this.filePath,
    required this.catalogueOrder,
    required this.generationOrder,
  });

  @override
  int get hashCode =>
      filePath.hashCode ^ catalogueOrder.hashCode ^ generationOrder.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BookOrderEntry &&
          runtimeType == other.runtimeType &&
          filePath == other.filePath &&
          catalogueOrder == other.catalogueOrder &&
          generationOrder == other.generationOrder;
}

/// Cancels an indexing batch: returns at once; the batch stops before its
/// next book (the app's own flag, checked by the indexing run's writer).
class IndexingCancellationToken {
  bool _cancelled = false;

  void cancel() => _cancelled = true;

  bool get isCancelled => _cancelled;
}

/// A book-view highlight pattern: the engine's prepared [matcher], or (no
/// matcher) the hand-made regexes the app's fallback highlighter runs.
class HighlightPattern {
  /// A single word's regex, or the never-match `(?!)` for several words.
  final String combinedPattern;
  final List<String> wordPatterns;
  final List<bool> wordBoundaryEligible;
  final HighlightMatcher? matcher;

  const HighlightPattern({
    required this.combinedPattern,
    required this.wordPatterns,
    required this.wordBoundaryEligible,
    this.matcher,
  });

  /// The seforim engine's pattern (package:seforim_search).
  static HighlightPattern? of(engine.HighlightPattern? pattern) =>
      pattern == null
      ? null
      : HighlightPattern(
          combinedPattern: pattern.combinedPattern,
          wordPatterns: pattern.wordPatterns,
          wordBoundaryEligible: pattern.wordBoundaryEligible,
          matcher: pattern.matcher,
        );
}

/// A range of one book's lines (in-book search of a section): [start]
/// inclusive, [end] exclusive (null = to the book's end).
class BookLineRange {
  final String filePath;
  final int start;
  final int? end;

  const BookLineRange({required this.filePath, required this.start, this.end});

  bool contains(String path, int line) =>
      path == filePath && line >= start && (end == null || line < end!);

  @override
  int get hashCode => Object.hash(filePath, start, end);

  @override
  bool operator ==(Object other) =>
      other is BookLineRange &&
      filePath == other.filePath &&
      start == other.start &&
      end == other.end;
}
