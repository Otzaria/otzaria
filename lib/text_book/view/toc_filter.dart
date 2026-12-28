import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/utils/find_match_utils.dart';
import 'package:otzaria/utils/file/page_map_builder.dart'
    show hebrewNumeralValue;

/// מחזירה עץ תוכן עניינים מסונן לפי טקסט החיפוש.
///
/// אם הטקסט מנורמל לריק (למשל רק ניקוד/רווחים), מוחזר עץ ריק.
List<TocEntry> filterTocEntriesForSearch(
  List<TocEntry> entries,
  String rawQuery,
) {
  final query = normalizeFindQuery(rawQuery);
  if (query.isEmpty) return [];
  // הנרמול המילולי מסיר גם פיסוק שיכול לציין את צד הדף.
  final dafQueryKey = rawQuery.contains('.') || rawQuery.contains(':')
      ? null
      : _amudQueryKey(query);
  // פסיק מפריד בין כותרת לתת-כותרת ("כא, ב"), כמו בהפניות של איתור המקורות.
  final parts = [
    for (final part in rawQuery.split(','))
      if (normalizeFindQuery(part) case final p when p.isNotEmpty) ' $p ',
  ];

  List<_RetainedEntry> filter({required bool allowGaps}) => _filterEntries(
    entries,
    query,
    dafQueryKey: dafQueryKey,
    parts: parts.length > 1 ? parts : const [],
    allowGaps: allowGaps,
    skipFirst: true,
  );

  // "א, ד" הוא קודם כל ד שישירות תחת א, ולא קטע ד של כל הלכה בפרק א. רק כשאין
  // כזה מותר לדלג על רמות ביניים ("חלק א, סימן ד" כשביניהם כותרת הלכות).
  var kept = filter(allowGaps: false);
  if (kept.isEmpty && parts.length > 1) kept = filter(allowGaps: true);

  return [for (final entry in kept) entry.toTocEntry(null)];
}

/// הנרמול אינו תלוי בשאילתה, ולכן נשמר בין הקלדה להקלדה.
final Expando<String> _matchTextCache = Expando<String>();
final Expando<String> _rankTextCache = Expando<String>();
final Expando<String> _rankFullTextCache = Expando<String>();
final Expando<int> _dafKeyCache = Expando<int>();
final Expando<String> _wordsTextCache = Expando<String>();
final _amudQueryPattern = RegExp(r'^(?:דף )?([א-ת]{1,4}) (?:ע|עמוד )?([אב])$');

/// הטקסט שלפיו נקבעת ההתאמה.
String _matchText(TocEntry entry) =>
    _matchTextCache[entry] ??= normalizeFindText(entry.text);

/// האם [part] (מרופד ברווחים) מופיע בכותרת כמילים שלמות: "כא" אינו "קכא".
bool _hasWords(TocEntry entry, String part) =>
    (_wordsTextCache[entry] ??= ' ${_matchText(entry)} ').contains(part);

/// האם החלקים שלפני האחרון תואמים ל-[parent] ולאבותיו לפי הסדר.
bool _matchesAncestors(TocEntry? parent, List<String> parts, bool allowGaps) {
  for (final part in parts.reversed.skip(1)) {
    while (allowGaps && parent != null && !_hasWords(parent, part)) {
      parent = parent.parent;
    }
    if (parent == null || !_hasWords(parent, part)) return false;
    parent = parent.parent;
  }
  return true;
}

int? _amudQueryKey(String query) {
  final match = _amudQueryPattern.firstMatch(query);
  if (match == null) return null;
  final number = hebrewNumeralValue(match.group(1)!);
  if (number == null) return null;
  return number * 2 + (match.group(2) == 'ב' ? 1 : 0);
}

int _dafTitleKey(TocEntry entry) {
  final cached = _dafKeyCache[entry];
  if (cached != null) return cached;
  final normalized = _matchText(entry);
  if (!normalized.startsWith('דף ')) return _dafKeyCache[entry] = 0;
  final raw = entry.text.trimRight();
  final side = raw.endsWith('.')
      ? ' א'
      : raw.endsWith(':')
      ? ' ב'
      : '';
  // גם כותרת שנדחתה נשמרת במטמון; היעדר סימן אינו עמוד ב.
  return _dafKeyCache[entry] = _amudQueryKey('$normalized$side') ?? 0;
}

// נרמול הדירוג שומר על סמנטיקת השאילתה בלי FFI לכל כותרת.
String _rankText(TocEntry entry) => _rankTextCache[entry] ??=
    normalizeFindRankText(entry.text, normalizedFindText: _matchText(entry));

/// fullText בונה מחדש את שרשרת ההורים בכל קריאה — ממטמנים כמו את הכותרת.
String _rankFullText(TocEntry entry) {
  return _rankFullTextCache[entry] ??=
      entry.parent == null || entry.parent!.level <= 1
      ? _rankText(entry)
      : normalizeFindRankText(entry.fullText);
}

class _RetainedEntry {
  final TocEntry source;
  final List<_RetainedEntry> children;
  final int rank;
  final int lengthDelta;

  const _RetainedEntry(
    this.source,
    this.children, {
    this.rank = 6,
    this.lengthDelta = 0,
  });

  TocEntry toTocEntry(TocEntry? parent) {
    final entry = TocEntry(
      text: source.text,
      index: source.index,
      level: source.level,
      parent: parent,
    );
    if (children.isNotEmpty) {
      entry.children = [for (final child in children) child.toTocEntry(entry)];
    }
    return entry;
  }
}

List<_RetainedEntry> _filterEntries(
  List<TocEntry> entries,
  String query, {
  int? dafQueryKey,
  List<String> parts = const [],
  bool allowGaps = false,
  bool skipFirst = false,
}) {
  List<_RetainedEntry>? kept;
  // לכל האחים אותם אבות, ולכן האבות נבדקים פעם אחת.
  final ancestorsMatch =
      parts.isNotEmpty &&
      entries.isNotEmpty &&
      _matchesAncestors(entries.first.parent, parts, allowGaps);
  for (var i = 0; i < entries.length; i++) {
    final entry = entries[i];
    final isTitle = skipFirst && i == 0 && isBookTitleRoot(entry);
    final literalMatches =
        !isTitle &&
        findNormalizedTextMatches(
          normalizedQuery: query,
          normalizedPrimaryText: _matchText(entry),
        );
    final chainMatches =
        !isTitle && ancestorsMatch && _hasWords(entry, parts.last);
    final selfMatches =
        literalMatches ||
        chainMatches ||
        (!isTitle && dafQueryKey != null && _dafTitleKey(entry) == dafQueryKey);
    final children = _filterEntries(
      entry.children,
      query,
      dafQueryKey: dafQueryKey,
      parts: parts,
      allowGaps: allowGaps,
    );
    if (!selfMatches && children.isEmpty) continue;

    if (selfMatches && !literalMatches && children.isEmpty) {
      (kept ??= []).add(_RetainedEntry(entry, children, rank: 7));
      continue;
    }
    // אב לצאצא תואם נשאר בסדר הספר, אלא אם השאילתה תואמת מילים שלמות בשמו.
    final rankByTitle =
        children.isEmpty ||
        (selfMatches && ' ${_matchText(entry)} '.contains(' $query '));
    (kept ??= []).add(
      rankByTitle
          ? _rankEntry(entry, children, query)
          : _RetainedEntry(entry, children),
    );
  }

  if (kept == null) return const [];
  if (kept.length > 1) kept.sort(_compareRelevance);
  return kept;
}

_RetainedEntry _rankEntry(
  TocEntry entry,
  List<_RetainedEntry> children,
  String query,
) {
  final rankText = _rankText(entry);
  final rankFullText = _rankFullText(entry);
  return _RetainedEntry(
    entry,
    children,
    rank: findNormalizedTextMatchRank(
      normalizedQuery: query,
      normalizedPrimaryText: rankText,
      normalizedSecondaryText: rankFullText,
    ),
    lengthDelta: findNormalizedTextMatchLengthDelta(
      normalizedQuery: query,
      normalizedPrimaryText: rankText,
      normalizedSecondaryText: rankFullText,
    ),
  );
}

int _compareRelevance(_RetainedEntry a, _RetainedEntry b) {
  final rank = a.rank.compareTo(b.rank);
  if (rank != 0) return rank;

  if (a.rank < 6) {
    final length = a.lengthDelta.compareTo(b.lengthDelta);
    if (length != 0) return length;
  }

  final level = a.source.level.compareTo(b.source.level);
  if (level != 0) return level;

  return a.source.index.compareTo(b.source.index);
}
