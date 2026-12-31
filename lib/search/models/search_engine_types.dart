// The app's own search result and request types. Their JSON, enum names and
// equality are saved in tabs and history: do not rename.
import 'package:otzaria_search/otzaria_text.dart'
    as engine
    show HighlightPattern;
import 'package:otzaria_search/otzaria_text.dart'
    show HighlightMatcher, HighlightRange, UserRegexKind;

// The engine's Otzaria helpers (query split, highlight patterns and matchers,
// user regex, book stamps) and its WordMatchMode (same names as the app's saved JSON).
export 'package:otzaria_search/otzaria_text.dart' hide HighlightPattern;
export 'package:otzaria/search/models/search_index_input_types.dart';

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
