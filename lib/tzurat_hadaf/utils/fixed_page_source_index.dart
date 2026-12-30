import 'package:otzaria/models/books.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../repository/daf_source_coverage.dart';

typedef FixedPageSourceEntry = ({DafPageRef page, DafCoveredSource source});

/// ספר מזוהה במניפסט לפי זהותו, ללא הנחה על שמו או על משפחת הספר.
bool matchesFixedPageSource(TextBook book, DafCoveredSource source) =>
    book.isOfficialLibraryBook &&
    book.versionTitle == null &&
    book.id != null &&
    book.id == source.bookId &&
    book.title == source.title;

/// נבנה פעם אחת לכל קבוצת מהדורות; מעבר עמוד אינו סורק את ריצות המניפסט.
class FixedPageSourceIndex {
  /// [isPrimary]: האם ספר פותח את הכרך; בלעדיו כל ספרי הכיסוי פותחים.
  FixedPageSourceIndex(
    DafSourceCoverage coverage,
    Iterable<DafPageRef> pages, {
    this._isPrimary,
  }) {
    for (final page in pages) {
      final seen = <(int, String, int, int, String)>{};
      for (final source in coverage.sourcesOf(
        DafSourceCoverage.pageKey(page.tract, page.page),
      )) {
        if (!seen.add((
          source.bookId,
          source.title,
          source.firstLine,
          source.lastLine,
          source.contentSha256,
        ))) {
          continue;
        }
        final entry = (page: page, source: source);
        (_books[(source.bookId, source.title)] ??= []).add(entry);
        (_pages[(source.bookId, source.title, page.tract, page.page)] ??= [])
            .add(entry);
      }
    }
    for (final entry in _books.entries.toList()) {
      _books[entry.key] = List.unmodifiable(entry.value);
    }
    for (final entry in _pages.entries.toList()) {
      _pages[entry.key] = List.unmodifiable(entry.value);
    }
  }
  final bool Function(String tract, int bookId)? _isPrimary;
  final _books = <(int, String), List<FixedPageSourceEntry>>{};
  final _pages = <(int, String, String, String), List<FixedPageSourceEntry>>{};

  bool get hasSources => _books.isNotEmpty;

  List<FixedPageSourceEntry> forBook(TextBook book) {
    if (!book.isOfficialLibraryBook ||
        book.versionTitle != null ||
        book.id == null) {
      return const [];
    }
    return _books[(book.id!, book.title)] ?? const [];
  }

  /// המקומות של [book] במהדורות שפתיחתו מציעה. מפרש שמופיע במהדורה ואינו מספריה
  /// הראשיים נשאר ב-[forBook] בלבד.
  List<FixedPageSourceEntry> openingsOf(TextBook book) {
    final entries = forBook(book);
    final isPrimary = _isPrimary;
    if (isPrimary == null || entries.isEmpty) return entries;
    return [
      for (final entry in entries)
        if (isPrimary(entry.page.tract, entry.source.bookId)) entry,
    ];
  }

  List<FixedPageSourceEntry> onPage(TextBook book, DafPageRef page) {
    if (!book.isOfficialLibraryBook ||
        book.versionTitle != null ||
        book.id == null) {
      return const [];
    }
    return _pages[(book.id!, book.title, page.tract, page.page)] ?? const [];
  }
}

/// שורה לא מכוסה מפנה במפורש לשורה מכוסה קרובה, ולא מקבלת מיפוי מומצא.
({FixedPageSourceEntry entry, int line})? nearestFixedPageSource(
  List<FixedPageSourceEntry> entries,
  int requestedLine,
) {
  FixedPageSourceEntry? best;
  var distance = 1 << 62, actual = 0;
  for (final entry in entries) {
    final line = requestedLine.clamp(
      entry.source.firstLine,
      entry.source.lastLine,
    );
    final delta = (line - requestedLine).abs();
    if (delta < distance) {
      best = entry;
      distance = delta;
      actual = line;
    }
  }
  return best == null ? null : (entry: best, line: actual);
}
