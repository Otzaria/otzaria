import 'package:flutter/widgets.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';
import 'package:otzaria/plugins/utils/highlight_click_resolver.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/book_common/highlights/reader_highlights.dart';
import 'package:otzaria/book_common/selection/commentary_copy_guard.dart';
import 'package:otzaria/book_common/selection/commentary_selection.dart';
import 'package:otzaria/book_common/utils/commentary_plugin_menu_entries.dart';
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/marker/services/marker_selection.dart';
import 'package:otzaria/marker/view/reader/marker_reader_menu.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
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
  final content = link.loadedContent;
  if (content == null || content.isEmpty) return const [];
  final Map<int, String> known;
  if (link.index2End == null) {
    known = {link.index2 - 1: content};
  } else {
    final lines = link.loadedContentLines;
    if (lines == null || lines.isEmpty) return const [];
    known = {for (final line in lines) line.lineIndex: line.content};
  }
  final first = known.keys.reduce((a, b) => a < b ? a : b);
  final last = known.keys.reduce((a, b) => a > b ? a : b);
  final key = linkKey(link);
  final settings = RenderSettings.fromProfile(
    displayProfile,
    fontSize: fontSize,
  );
  String? selected;
  ({int lineStart, int lineEnd, int? startColumn})? place;
  final text = selectedText?.trim();
  if (text != null && text.isNotEmpty) {
    final itemKey = itemKeys[key];
    if (selectionSpansMultipleItems(itemKeys) ||
        linkKey(selectedLink ?? link) != key ||
        itemKey == null) {
      return const [];
    }
    selected = text;
    // היסטי המעקב הם רמז למופע כשמילים חוזרות. בקטע של כמה שורות הם נמדדים
    // מתחילת הקטע, ומתורגמים לשורה ולעמודה בה.
    final tracked = CommentarySelectionTracker.selectionIn(itemKey);
    if (tracked != null) {
      final from = tracked.start < tracked.end ? tracked.start : tracked.end;
      final to = tracked.start < tracked.end ? tracked.end : tracked.start;
      place = known.length == 1
          ? (lineStart: first, lineEnd: last, startColumn: from)
          : markerSelectionInLines(
              known: known,
              settings: settings,
              shown: tracked.text,
              start: from,
              end: to,
            );
    }
  }
  final target = commentaryTargetForLink(link);
  final book = target.book;
  if (book is! TextBook) return const [];
  final lines = markerKnownLines(known);
  List<AppContextMenuEntry> entriesAt(int section) =>
      buildCommentaryMarkerEntries(
        context: context,
        root: context.findRenderObject(),
        book: book,
        ref: target.currentRef,
        protection: () => BookProtectionRepository.instance.forLink(link),
        lines: lines,
        paragraphIndex: section,
        selectedText: selected,
        anchor: (
          lineStart: selected == null ? section : place?.lineStart ?? first,
          lineEnd: selected == null ? section : place?.lineEnd ?? last,
          startColumn: place?.startColumn,
          pointerColumn: null,
        ),
        settings: () => settings,
        tapPosition: tapPosition,
        clickedMarks: selected == null && known.length > 1
            ? (pieces) => _clickedInPassage(
                context,
                book: book,
                section: section,
                known: known,
                joinedRaw: content,
                pieces: pieces,
                settings: settings,
                tapPosition: tapPosition,
              )
            : null,
      );
  if (selected != null) return entriesAt(first);
  // לחיצה בלי בחירה: הסימון שנלחץ, בשורה הראשונה שיש בה כזה.
  for (var section = first; section <= last; section++) {
    if (!known.containsKey(section)) continue;
    final entries = entriesAt(section);
    if (entries.isNotEmpty) return entries;
  }
  return const [];
}

/// הסימונים שנלחצו בקטע של כמה שורות: הם נבדקים בטקסט המחובר שמוצג, כדי
/// שאותן מילים בשורה אחרת של הקטע לא ייחשבו ללחיצה על הסימון.
Set<String> _clickedInPassage(
  BuildContext context, {
  required TextBook book,
  required int section,
  required Map<int, String> known,
  required String joinedRaw,
  required List<PluginHighlight> pieces,
  required RenderSettings settings,
  required Offset tapPosition,
}) {
  final root = context.findRenderObject();
  final lines = [
    for (final line in known.keys.toList()..sort())
      (section: line, raw: known[line]!),
  ];
  final spans = root == null ? null : readerLineSpans(lines, joinedRaw);
  final span = spans?.lines.where((s) => s.section == section).firstOrNull;
  if (spans == null || span == null) return const {};
  return {
    for (final piece in resolveClickedHighlights(
      root: root!,
      globalPosition: tapPosition,
      bookId: book.title,
      sectionIndex: section,
      rawText: joinedRaw,
      settings: settings,
      highlights: ReaderHighlights.shiftedInto(
        pieces,
        spans.joined,
        span.start,
      ),
    ))
      piece.highlightId,
  };
}

/// מוסיף את פריטי המרקר לתפריט של מפרש לפני המפריד הראשון — ליד פעולות
/// ההעתקה, כמו בתפריט של הספר, ולא בתחתית התפריט.
List<AppContextMenuEntry> withMarkerEntries(
  List<AppContextMenuEntry> menu,
  List<AppContextMenuEntry> marker,
) {
  if (marker.isEmpty) return menu;
  final divider = menu.indexWhere((entry) => entry.isDivider);
  return [
    ...menu.take(divider < 0 ? menu.length : divider),
    ...marker,
    ...menu.skip(divider < 0 ? menu.length : divider),
  ];
}
