import 'dart:async';
import 'dart:math' as math;

import 'package:otzaria/book_common/utils/link_anchor_regions.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/text_book/utils/inline_notes_utils.dart'
    as inline_notes;
import 'package:otzaria/text_book/utils/toc_section_range.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show getTitleFromPath;

/// כותרת תת-התפריט "מפרשים" בתפריט ההקשר של גוף הספר.
const String kParagraphCommentatorsMenuLabel = 'מפרשים על פסקה זו';
const String kSectionCommentatorsMenuLabel = 'מפרשים על כל הקטע';

/// מטמון מפרשים וקישורים לפסקה או לטווח; [changes] מעדכן תפריט פתוח.
class ParagraphCommentatorsCache {
  final Map<(Object, int, int), List<String>> _values = {};
  final Map<(Object, int, int), List<Link>> _commentaryLinks = {};
  final Map<(Object, int, int), List<Link>> _referenceLinks = {};
  final Map<(Object, int, int), Map<String, int>> _firstSourceIndices = {};
  final Map<(Object, int, int), Completer<List<Link>?>> _pending = {};
  final StreamController<Object?> _changes = StreamController.broadcast();

  Stream<Object?> get changes => _changes.stream;

  /// מרענן את התפריט אם הבחירה שהוחלה שונה מהבקשה.
  void notifyCommentatorSelectionAdjusted() {
    if (!_changes.isClosed && _changes.hasListener) _changes.add(null);
  }

  List<String>? value(
    TextBook book,
    int paragraphIndex, {
    int? endIndex,
  }) => _values[_key(book, paragraphIndex, endIndex)];

  /// קטעי המפרשים מהשאילתה, לתצוגה מקדימה בריחוף על שם המפרש.
  List<Link>? commentaryLinks(
    TextBook book,
    int paragraphIndex, {
    int? endIndex,
  }) => _commentaryLinks[_key(book, paragraphIndex, endIndex)];

  /// קישורי הפסקה או הטווח שאינם מפרשים — לתת-התפריט "קישורים".
  List<Link>? referenceLinks(
    TextBook book,
    int paragraphIndex, {
    int? endIndex,
  }) => _referenceLinks[_key(book, paragraphIndex, endIndex)];

  /// שורת המקור הראשונה של מפרש בתוך הפסקה או היחידה, באינדקס 0-based.
  int? firstSourceIndex(
    TextBook book,
    int paragraphIndex,
    String title, {
    int? endIndex,
  }) => _firstSourceIndices[_key(book, paragraphIndex, endIndex)]?[title];

  /// קישורים מהבקשה הקיימת, לפני שמיון הדורות הושלם.
  Future<List<Link>?>? pendingReferenceLinks(
    TextBook book,
    int paragraphIndex, {
    int? endIndex,
  }) => _pending[_key(book, paragraphIndex, endIndex)]?.future;

  bool isLoading(TextBook book, int paragraphIndex, {int? endIndex}) =>
      _pending.containsKey(_key(book, paragraphIndex, endIndex));

  Future<void> prefetch({
    required TextBookRepository repository,
    required TextBook book,
    required int paragraphIndex,
    int? endIndex,
  }) async {
    final key = _key(book, paragraphIndex, endIndex);
    if (_changes.isClosed ||
        _values.containsKey(key) ||
        _pending.containsKey(key)) {
      return;
    }
    final pending = Completer<List<Link>?>();
    _pending[key] = pending;
    try {
      final links = await repository.getBookLinksInRange(
        book,
        startIndex: paragraphIndex,
        endIndex: endIndex ?? paragraphIndex,
        targetBookTitles: null,
      );
      if (_changes.isClosed) return;
      final referenceLinks = [
        for (final link in links)
          if (!LinkTypes.isDependentTextLink(link.connectionType)) link,
      ];
      pending.complete(referenceLinks);
      // המיון בתפריט סינכרוני — הדורות חייבים להיות במטמון לפני ההודעה.
      await CommentaryService.preloadErasForLinks(
        referenceLinks,
      ).catchError((_) {});
      if (_changes.isClosed) return;
      final firstSourceIndices = <String, int>{};
      final commentaryLinks = <Link>[];
      for (final link in links) {
        if (!LinkTypes.isDependentTextLink(link.connectionType) ||
            !link.overlapsSourceLines(
              paragraphIndex + 1,
              (endIndex ?? paragraphIndex) + 1,
            )) {
          continue;
        }
        commentaryLinks.add(link);
        final sourceIndex = math.max(link.index1 - 1, paragraphIndex);
        final title = getTitleFromPath(link.path2);
        final previous = firstSourceIndices[title];
        if (previous == null || sourceIndex < previous) {
          firstSourceIndices[title] = sourceIndex;
        }
      }
      _values[key] = firstSourceIndices.keys.toList();
      _firstSourceIndices[key] = firstSourceIndices;
      _commentaryLinks[key] = commentaryLinks;
      _referenceLinks[key] = referenceLinks;
    } finally {
      if (!pending.isCompleted) pending.complete(null);
      _pending.remove(key);
      if (!_changes.isClosed) _changes.add(key);
    }
  }

  (Object, int, int) _key(TextBook book, int paragraphIndex, int? endIndex) => (
    (
      book.id,
      book.title,
      book.source.wireKey,
      book.categoryId,
      book.fileType,
      book.versionTitle,
    ),
    paragraphIndex,
    endIndex ?? paragraphIndex,
  );

  void dispose() {
    _values.clear();
    _commentaryLinks.clear();
    _referenceLinks.clear();
    _firstSourceIndices.clear();
    _changes.close();
  }
}

/// הפסקה שמתחתיה "עבור למפרש" פותח את כרטיס המפרשים (#8126).
int? commentatorJumpParagraph(TextBookLoaded state) =>
    state.selectedIndex ??
    (state.selectedIndices.isEmpty
        ? null
        : state.selectedIndices.reduce(math.min));

/// היעדים של "עבור למפרש" בכרטיס שמתחת ל-[paragraphIndex]: אותם מפרשים
/// (והערות) שהתפריט "מפרשים על פסקה זו" מציע — הפסקה, או כל הקטע אם היא כותרת.
Set<String> commentatorJumpTargetsBelow(
  TextBookLoaded state,
  int paragraphIndex,
) => paragraphCommentators(
  availableCommentators: state.availableCommentators,
  content: state.content,
  paragraphIndex: paragraphIndex,
  linksByLine: state.linksByLine,
  endIndex: headingSectionRange(
    tableOfContents: state.tableOfContents,
    content: state.content,
    index: paragraphIndex,
  )?.end,
  bookNotes: state.bookNotes,
).commentators.toSet();

/// מחזיר את המפרשים בטווח ואת ההערות שמשמשות להצצה.
({List<String> commentators, List<BookNoteWithSource> notes})
paragraphCommentators({
  required List<String> availableCommentators,
  required List<String> content,
  required int paragraphIndex,
  required Map<int, List<Link>> linksByLine,
  int? endIndex,
  List<String>? queriedCommentators,
  BookNotes? bookNotes,
}) {
  final onParagraph = queriedCommentators?.toSet() ?? <String>{};
  final lastIndex = endIndex ?? paragraphIndex;
  final indices = [
    for (var index = paragraphIndex; index <= lastIndex; index++) index,
  ];
  for (final index in indices) {
    for (final link in linksByLine[index + 1] ?? const <Link>[]) {
      if (!LinkTypes.isDependentTextLink(link.connectionType)) continue;
      onParagraph.add(getTitleFromPath(link.path2));
    }
  }
  final notes = inline_notes
      .notesWithSourceForLines(content, indices, dbNotes: bookNotes)
      .toList();
  if (notes.isNotEmpty) {
    onParagraph.add(kNotesCommentatorTitle);
  }
  return (
    commentators: availableCommentators.where(onParagraph.contains).toList(),
    notes: notes,
  );
}

/// קטעי ההצצה של כל מפרש בפסקה או בטווח, לפי שורת המקור ואז מיקום היעד.
/// [linksByLine] (חלון הטעינה) מאוחד עם [queriedLinks] (שאילתת הפסקה); יעד
/// זהה (ספר, מסד וטווח) נספר פעם אחת, ויעדים שונים נשארים נפרדים.
Map<String, List<Link>> paragraphCommentatorLinks({
  required Map<int, List<Link>> linksByLine,
  required int paragraphIndex,
  int? endIndex,
  List<Link>? queriedLinks,
}) {
  final lastIndex = endIndex ?? paragraphIndex;
  final firstLine = paragraphIndex + 1;
  int byPosition(Link a, Link b) {
    final bySource = math
        .max(a.index1, firstLine)
        .compareTo(math.max(b.index1, firstLine));
    if (bySource != 0) return bySource;
    final byStart = a.index2.compareTo(b.index2);
    return byStart != 0
        ? byStart
        : (a.index2End ?? a.index2).compareTo(b.index2End ?? b.index2);
  }

  final uniqueLinks = <String, Link>{};
  for (final links in [
    for (var index = paragraphIndex; index <= lastIndex; index++)
      ?linksByLine[index + 1],
    ?queriedLinks,
  ]) {
    for (final link in links) {
      if (!LinkTypes.isDependentTextLink(link.connectionType) ||
          !link.overlapsSourceLines(firstLine, lastIndex + 1)) {
        continue;
      }
      final key = link.contentIdentityKey;
      final previous = uniqueLinks[key];
      if (previous == null || byPosition(link, previous) < 0) {
        uniqueLinks[key] = link;
      }
    }
  }
  final byCommentator = <String, List<Link>>{};
  for (final link in uniqueLinks.values) {
    byCommentator.putIfAbsent(getTitleFromPath(link.path2), () => []).add(link);
  }
  for (final links in byCommentator.values) {
    links.sort(byPosition);
  }
  return byCommentator;
}

/// שורת המקור הראשונה למפרש בתוך היחידה. הנתון מהשאילתה משלים קישורים
/// שעדיין אינם בחלון הטעינה; הערות נפתרות מגוף המקור או מטבלת ההערות.
int? firstCommentatorSourceIndex({
  required String title,
  required List<String> content,
  required int paragraphIndex,
  required int endIndex,
  required Map<int, List<Link>> linksByLine,
  BookNotes? bookNotes,
  int? queriedSourceIndex,
}) {
  if (paragraphIndex < 0 || endIndex < paragraphIndex) return null;
  final queried =
      queriedSourceIndex != null &&
          queriedSourceIndex >= paragraphIndex &&
          queriedSourceIndex <= endIndex
      ? queriedSourceIndex
      : null;
  for (var index = paragraphIndex; index <= endIndex; index++) {
    if (title == kNotesCommentatorTitle) {
      if (inline_notes.notesForLines(
        content,
        [index],
        dbNotes: bookNotes,
      ).isNotEmpty) {
        return index;
      }
    } else {
      if (index == queried) return index;
      for (final link in linksByLine[index + 1] ?? const <Link>[]) {
        if (link.overlapsSourceLines(index + 1, index + 1) &&
            LinkTypes.isDependentTextLink(link.connectionType) &&
            getTitleFromPath(link.path2) == title) {
          return index;
        }
      }
    }
  }
  return null;
}

// בלי כתובת מפורטת, שורות יעד שונות נשארות פריטים נפרדים.
(String, String?, String?, Object) _linkMenuEntryKey(Link link) {
  final heRef = link.heRef.trim();
  final hasRef = heRef.isNotEmpty && heRef != getTitleFromPath(link.path2);
  return (
    link.targetIdentityKey,
    link.targetBookId == null ? link.path2 : null,
    link.targetFileType,
    hasRef ? link.fallbackDisplayReference : (link.index2, link.index2End),
  );
}

/// קישורי הפסקה לפי דורות. פריטים באותה כתובת מתאחדים תוך מתן קדימות לסעיף הנבחר.
List<Link> paragraphReferenceLinks({
  required Map<int, List<Link>> linksByLine,
  required int paragraphIndex,
  int? endIndex,
  List<Link>? queriedLinks,
  TextBookLoaded? sectionState,
  LinkAnchorSelection? selection,
}) {
  final lastIndex = endIndex ?? paragraphIndex;
  final candidates = [
    for (final link in [
      for (var index = paragraphIndex; index <= lastIndex; index++)
        ...?linksByLine[index + 1],
      ...?queriedLinks,
    ])
      if (!LinkTypes.isDependentTextLink(link.connectionType) &&
          link.start == null &&
          link.end == null)
        link,
  ];
  final priorities = sectionState == null
      ? null
      : sectionLinkPriorities(candidates, sectionState, selection: selection);
  final preferred = priorities?.preferred ?? const <Link>{};
  final sections = priorities?.sections ?? const <Link>{};
  final byEntry = <(String, String?, String?, Object), List<Link>>{};
  for (final link in candidates) {
    byEntry.putIfAbsent(_linkMenuEntryKey(link), () => []).add(link);
  }
  final representatives = <Link>[];
  for (final group in byEntry.values) {
    final covering = group.length > 1
        ? lastSectionsByCoveringRange(group, sections)
        : const <Link, Link>{};
    representatives.add(
      group
          .where((link) => !covering.containsKey(link))
          .reduce(
            (kept, link) =>
                _precedesInMenu(link, kept, preferred) ? link : kept,
          ),
    );
  }
  final sorted = CommentaryService.sortLinksByEraSync(representatives);
  return withPreferredFirst(withSectionLinksFirst(sorted, sections), preferred);
}

bool _precedesInMenu(Link link, Link kept, Set<Link> preferred) {
  final linkPreferred = preferred.contains(link);
  if (linkPreferred != preferred.contains(kept)) return linkPreferred;
  if (link.index2 != kept.index2) return link.index2 < kept.index2;
  final end = link.index2End ?? link.index2;
  final keptEnd = kept.index2End ?? kept.index2;
  if (end != keptEnd) return end > keptEnd;
  return _hasAnchor(link) && !_hasAnchor(kept);
}

bool _hasAnchor(Link link) =>
    link.anchorStart != null ||
    link.anchorSpans.isNotEmpty ||
    link.linkedAnchorStart != null;
