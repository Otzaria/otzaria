import 'package:flutter/material.dart';
import 'package:otzaria/book_common/selection/commentary_copy_guard.dart';
import 'package:otzaria/book_common/selection/commentary_passage.dart';
import 'package:otzaria/book_common/selection/commentary_selection.dart';
import 'package:otzaria/book_common/selection/selection_source_ranges.dart';
import 'package:otzaria/book_common/utils/commentary_plugin_menu_entries.dart';
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/marker/services/marker_book_cache.dart';
import 'package:otzaria/marker/view/reader/marker_reader_menu.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';

/// פריטי המרקר בתפריט של קטע מפרש: צבעים לבחירה בתוך הקטע בלבד, או פעולות על
/// סימון שנלחץ. [itemKeys] ו-[linkKey] פוסלים בחירה שחוצה כמה קטעים.
List<AppContextMenuEntry> buildCommentaryLinkMarkerEntries({
  required BuildContext context,
  required Link link,
  required String? selectedText,
  required Link? selectedLink,
  required Map<String, GlobalKey> itemKeys,
  required String Function(Link link) linkKey,
  required TextDisplayProfile displayProfile,
  required double fontSize,
  required Offset tapPosition,
}) {
  final target = commentaryTargetForLink(link);
  final book = target.book;
  final settings = RenderSettings.fromProfile(
    displayProfile,
    fontSize: fontSize,
  );
  final passage = book is! TextBook
      ? null
      : CommentaryPassage.ofLink(
          link,
          target: (
            bookTitle: book.title,
            bookUid: markerCommentaryUid(book),
            bookVersion: null,
          ),
          settings: settings,
        );
  if (book is! TextBook || passage == null) return const [];
  final key = linkKey(link);
  final itemKey = itemKeys[key];
  final text = selectedText?.trim() ?? '';
  // היסטי המעקב הם רמז למופע כשמילים חוזרות.
  CommentarySourceSelection? tracked;
  if (text.isNotEmpty) {
    if (itemKey == null ||
        selectionSpansMultipleItems(itemKeys) ||
        linkKey(selectedLink ?? link) != key) {
      return const [];
    }
    tracked = CommentarySelectionTracker.selectionIn(itemKey);
  }
  List<AppContextMenuEntry> entriesAt(
    int section,
    ReaderSelectionAnchor anchor, {
    Set<String> clicked = const {},
  }) => buildCommentaryMarkerEntries(
    context: context,
    root: null,
    book: book,
    ref: target.currentRef,
    protection: () => BookProtectionRepository.instance.forLink(link),
    lines: passage.lines,
    paragraphIndex: section,
    selectedText: text.isEmpty ? null : text,
    anchor: anchor,
    settings: () => settings,
    tapPosition: tapPosition,
    clickedMarks: (_) => clicked,
  );
  if (text.isNotEmpty) {
    return entriesAt(passage.sections.first, passage.anchorOf(tracked));
  }
  // לחיצה בלי בחירה: הסימון שנלחץ, בשורה הראשונה שיש בה כזה.
  final root = context.findRenderObject();
  final clicked = root == null
      ? const <int, List<PluginHighlight>>{}
      : passage.clickedAt(
          root,
          tapPosition,
          highlightsAt: (section, source) => MarkerBookCache.instance.paint(
            bookTitle: book.title,
            bookUid: passage.target.bookUid,
            sectionIndex: section,
            brightness: Theme.of(context).brightness,
            sourceText: () => source,
          ),
        );
  if (clicked.isEmpty) return const [];
  final MapEntry(key: section, value: marks) = clicked.entries.first;
  return entriesAt(
    section,
    (
      lineStart: section,
      lineEnd: section,
      startColumn: null,
      pointerColumn: null,
    ),
    clicked: {for (final mark in marks) mark.highlightId},
  );
}
