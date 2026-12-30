import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/link_processing.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/widgets/misc/app_selection_area.dart';

/// אזור נפרד בחלונית ההערות עם ההערות שנכתבו על המפרשים המוצגים לצד הספר.
/// לחיצה על הערה פותחת את הערות אותו מפרש בחלונית, ושם אפשר לערוך אותן.
/// "הצג רק הערות לטקסט הנראה" חל גם כאן: רק הערות על קטעי המפרש שמקושרים
/// לשורות הנראות בקורא, כמו בטורי המפרשים (#8488).
class CommentaryNotesSection extends StatefulWidget {
  /// מפתחות ההערות של המפרשים, לפי סדר התצוגה.
  final List<String> bookIds;

  /// מפרשי־על נטענים בטור דרך המפרש הראשי שלהם.
  final Map<String, String> superCommentatorParents;
  final void Function(String bookId, int lineNumber) onOpenNote;
  final PersonalNotesLoader loader;

  /// מתעדכן בכל שינוי בהערות, גם בשמירה שעוקפת את ה-PersonalNotesBloc.
  final ValueListenable<int>? revision;

  CommentaryNotesSection({
    super.key,
    required this.bookIds,
    this.superCommentatorParents = const {},
    required this.onOpenNote,
    this.loader = loadStoredPersonalNotes,
    ValueListenable<int>? revision,
  }) : revision = revision ?? PersonalNotesDatabase.instance.revision;

  @override
  State<CommentaryNotesSection> createState() => _CommentaryNotesSectionState();
}

class _CommentaryNotesSectionState extends State<CommentaryNotesSection> {
  final _selectionDelegate = _CommentaryNotesSelectionDelegate();
  List<(String, List<PersonalNote>)> _groups = const [];
  int _loadToken = 0;

  /// השורות הנראות בקורא והקישורים שלהן, כשהסינון לטקסט הנראה פעיל.
  _VisibleSource? _visibleSource;

  /// קטעי המפרשים שמקושרים לשורות הנראות; null = בלי סינון.
  List<Link>? _visibleLinks;
  int _visibleToken = 0;

  @override
  void initState() {
    super.initState();
    widget.revision?.addListener(_load);
    _load();
  }

  @override
  void didUpdateWidget(covariant CommentaryNotesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision) {
      oldWidget.revision?.removeListener(_load);
      widget.revision?.addListener(_load);
    }
    if (!listEquals(oldWidget.bookIds, widget.bookIds)) _load();
  }

  @override
  void dispose() {
    widget.revision?.removeListener(_load);
    _selectionDelegate.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final token = ++_loadToken;
    final groups = <(String, List<PersonalNote>)>[];
    for (final bookId in widget.bookIds) {
      final notes = (await widget.loader(bookId))
          .where((note) => note.lineNumber != null)
          .toList();
      if (notes.isNotEmpty) groups.add((bookId, notes));
    }
    if (!mounted || token != _loadToken) return;
    setState(() => _groups = groups);
  }

  void _syncVisibleSource(_VisibleSource? source) {
    final previous = _visibleSource;
    if (source == null) {
      _visibleSource = null;
      _visibleLinks = null;
      ++_visibleToken;
      return;
    }
    if (previous != null &&
        identical(previous.links, source.links) &&
        listEquals(previous.lines, source.lines) &&
        listEquals(previous.bookIds, source.bookIds)) {
      return;
    }
    _visibleSource = source;
    unawaited(_loadVisibleLinks(source));
  }

  Future<void> _loadVisibleLinks(_VisibleSource source) async {
    final token = ++_visibleToken;
    final links = await getCommentaryLinksForLines(
      indexes: source.lines,
      links: source.links,
      linksByLine: source.linksByLine,
      commentatorsToShow: source.bookIds,
    );
    if (!mounted || token != _visibleToken) return;
    setState(() => _visibleLinks = links);
  }

  List<PersonalNote> _visibleNotes(String bookId, List<PersonalNote> notes) {
    final links = _visibleLinks;
    // קישורי מפרשי־העל אינם ב-state.links. עד לשיתוף קישורי הטור,
    // שומרים עבורם על התנהגות ההצגה הקודמת.
    if (links == null || widget.superCommentatorParents.containsKey(bookId)) {
      return notes;
    }
    final segments = [
      for (final link in links)
        if (utils.getTitleFromPath(link.path2) == bookId)
          (first: link.index2, last: link.index2End ?? link.index2),
    ];
    return [
      for (final note in notes)
        if (segments.any(
          (segment) =>
              note.lineNumber! <= segment.last &&
              (note.lastLineNumber ?? note.lineNumber!) >= segment.first,
        ))
          note,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final showOnlyVisible = context.select<PersonalNotesBloc?, bool>(
      (bloc) => bloc?.state.showOnlyVisible ?? false,
    );
    // בלי סינון לא נבנים מחדש בכל גלילה של הקורא.
    final reader = context.select<TextBookBloc?, _ReaderLines?>(
      (bloc) => switch (bloc?.state) {
        final TextBookLoaded state when showOnlyVisible => (
          lines: state.visibleIndices,
          links: state.links,
          linksByLine: state.linksByLine,
        ),
        _ => null,
      },
    );
    // כמו בהערות הספר: בלי שורות נראות ידועות אין סינון.
    _syncVisibleSource(
      reader != null && reader.lines.isNotEmpty
          ? (
              lines: reader.lines,
              links: reader.links,
              linksByLine: reader.linksByLine,
              bookIds: widget.bookIds,
            )
          : null,
    );
    final groups = [
      for (final (bookId, notes) in _groups)
        if (_visibleNotes(bookId, notes) case final shown when shown.isNotEmpty)
          (bookId, shown),
    ];
    if (groups.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);

    return AppSelectionArea(
      child: SelectionContainer(
        delegate: _selectionDelegate,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(
                'הערות על המפרשים המוצגים',
                style: theme.textTheme.titleSmall,
              ),
            ),
            for (final (bookId, notes) in groups) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                  bookId,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),
              for (final note in notes)
                ListTile(
                  dense: true,
                  title: Text(
                    note.title.isNotEmpty
                        ? note.title
                        : 'שורה ${note.lineNumber}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    note.contentPlain,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => widget.onOpenNote(bookId, note.lineNumber!),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

typedef _ReaderLines = ({
  List<int> lines,
  List<Link> links,
  Map<int, List<Link>> linksByLine,
});

typedef _VisibleSource = ({
  List<int> lines,
  List<Link> links,
  Map<int, List<Link>> linksByLine,
  List<String> bookIds,
});

// כל רכיב טקסט באזור מייצג שורה נפרדת בתוכן המועתק.
class _CommentaryNotesSelectionDelegate
    extends StaticSelectionContainerDelegate {
  @override
  SelectedContent? getSelectedContent() {
    final lines = [
      for (final selectable in selectables)
        if (selectable.getSelectedContent()?.plainText case final text?
            when text.isNotEmpty)
          text,
    ];
    return lines.isEmpty ? null : SelectedContent(plainText: lines.join('\n'));
  }
}
