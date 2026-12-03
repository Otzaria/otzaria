import 'dart:async';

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
import 'package:otzaria/utils/text/text_manipulation.dart'
    show getTitleFromPath;

/// כותרת תת-התפריט "מפרשים" בתפריט ההקשר של גוף הספר.
const String kParagraphCommentatorsMenuLabel = 'מפרשים על פסקה זו';

/// מטמון את מפרשי הפסקה ואת שאר קישוריה, שנטענו בשאילת טווח.
///
/// [changes] מאפשר לתת־התפריט הפתוח להתעדכן כשהשאילתה מסתיימת.
class ParagraphCommentatorsCache {
  final Map<(Object, int), List<String>> _values = {};
  final Map<(Object, int), List<Link>> _referenceLinks = {};
  final Map<(Object, int), Completer<List<Link>?>> _pending = {};
  final StreamController<Object?> _changes = StreamController.broadcast();

  Stream<Object?> get changes => _changes.stream;

  List<String>? value(TextBook book, int paragraphIndex) =>
      _values[_key(book, paragraphIndex)];

  /// קישורי הפסקה שאינם מפרשים — לתת-התפריט "קישורים".
  List<Link>? referenceLinks(TextBook book, int paragraphIndex) =>
      _referenceLinks[_key(book, paragraphIndex)];

  /// קישורים מהבקשה הקיימת, לפני שמיון הדורות הושלם.
  Future<List<Link>?>? pendingReferenceLinks(
    TextBook book,
    int paragraphIndex,
  ) => _pending[_key(book, paragraphIndex)]?.future;

  bool isLoading(TextBook book, int paragraphIndex) =>
      _pending.containsKey(_key(book, paragraphIndex));

  Future<void> prefetch({
    required TextBookRepository repository,
    required TextBook book,
    required int paragraphIndex,
  }) async {
    final key = _key(book, paragraphIndex);
    if (_values.containsKey(key) || _pending.containsKey(key)) return;
    final pending = Completer<List<Link>?>();
    _pending[key] = pending;
    try {
      final links = await repository.getBookLinksInRange(
        book,
        startIndex: paragraphIndex,
        endIndex: paragraphIndex,
        targetBookTitles: null,
      );
      final referenceLinks = [
        for (final link in links)
          if (!LinkTypes.isDependentTextLink(link.connectionType)) link,
      ];
      pending.complete(referenceLinks);
      // המיון בתפריט סינכרוני — הדורות חייבים להיות במטמון לפני ההודעה.
      await CommentaryService.preloadErasForLinks(
        referenceLinks,
      ).catchError((_) {});
      _values[key] = {
        for (final link in links)
          if (LinkTypes.isDependentTextLink(link.connectionType))
            getTitleFromPath(link.path2),
      }.toList();
      _referenceLinks[key] = referenceLinks;
    } finally {
      if (!pending.isCompleted) pending.complete(null);
      _pending.remove(key);
      if (!_changes.isClosed) _changes.add(key);
    }
  }

  (Object, int) _key(TextBook book, int paragraphIndex) => (
    (
      book.id,
      book.title,
      book.source.wireKey,
      book.categoryId,
      book.fileType,
      book.versionTitle,
    ),
    paragraphIndex,
  );

  void dispose() => _changes.close();
}

/// המפרשים מתוך [availableCommentators] שיש להם תוכן על הפסקה [paragraphIndex].
/// [queriedCommentators] מגיע משאילתת הטווח; [linksByLine] מצרף קישורים
/// מקומיים, לרבות ספרי משתמש. הערות inline מצרפות את [kNotesCommentatorTitle].
List<String> paragraphCommentators({
  required List<String> availableCommentators,
  required List<String> content,
  required int paragraphIndex,
  required Map<int, List<Link>> linksByLine,
  List<String>? queriedCommentators,
  BookNotes? bookNotes,
}) {
  final onParagraph = queriedCommentators?.toSet() ?? <String>{};
  for (final link in linksByLine[paragraphIndex + 1] ?? const <Link>[]) {
    if (!LinkTypes.isDependentTextLink(link.connectionType)) continue;
    onParagraph.add(getTitleFromPath(link.path2));
  }
  if (inline_notes.notesForLines(content, [
    paragraphIndex,
  ], dbNotes: bookNotes).isNotEmpty) {
    onParagraph.add(kNotesCommentatorTitle);
  }
  return availableCommentators.where(onParagraph.contains).toList();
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
  List<Link>? queriedLinks,
  TextBookLoaded? sectionState,
  LinkAnchorSelection? selection,
}) {
  final candidates = [
    for (final link in [...?linksByLine[paragraphIndex + 1], ...?queriedLinks])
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
