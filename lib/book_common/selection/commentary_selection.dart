import 'package:flutter/material.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/book_common/selection/selected_text_restore.dart';

typedef CommentarySelectionCopy = ({
  String? text,
  Link? link,
  SourceSelection? source,
});

SelectionLine plainCommentarySelectionLine(String text) => (
  text: text,
  blockPrefixLength: 0,
  markers: const [],
  structural: const [],
  notes: const [],
);

List<SelectionLine> renderedCommentarySelectionLines({
  required Iterable<String> orderedKeys,
  required Map<String, String> titlesByKey,
  required Map<String, SelectionLine> linesByKey,
}) => [
  for (final key in orderedKeys) ...[
    if (titlesByKey[key] case final title? when title.isNotEmpty)
      plainCommentarySelectionLine(title),
    if (linesByKey[key] case final line? when line.text.isNotEmpty) line,
  ],
];

/// משחזר מעברי שורה ומשייך ציוני הערות רק כשהמיקום חד-משמעי.
({String? text, SourceSelection? source}) restoreCommentarySelection(
  String? shownText,
  List<SelectionLine> lines, {
  String prefix = '',
}) {
  if (shownText == null || shownText.isEmpty || lines.isEmpty) {
    return (text: shownText, source: null);
  }
  final restored = restoreSelectedTextLineBreaksDetailed(
    selectedText: shownText,
    visibleLines: [for (final line in lines) line.text],
  );
  final start = restored.startLine;
  final end = restored.endLine;
  final column = restored.startColumn;
  final text = '$prefix${shownText.contains('\n') ? shownText : restored.text}';
  if (restored.ambiguous ||
      start == null ||
      end == null ||
      column == null ||
      !lines.getRange(start, end + 1).any((line) => line.notes.isNotEmpty)) {
    return (text: text, source: null);
  }
  SelectionLine copyLine(int i) {
    final line = lines[i];
    final before = i == start ? prefix : '';
    final skip = before.isEmpty ? 0 : column;
    return (
      text: '$before${line.text.substring(skip)}',
      blockPrefixLength: 0,
      markers: const [],
      structural: const [],
      notes: [
        for (final (from, to) in line.notes)
          if (to > skip)
            (
              before.length + (from < skip ? 0 : from - skip),
              before.length + to - skip,
            ),
      ],
    );
  }

  return (
    text: text,
    source: SourceSelection.strip(
      shownText: text,
      lines: [for (var i = start; i <= end; i++) copyLine(i)],
      startColumn: prefix.isEmpty ? column : 0,
    ),
  );
}

/// Restores the line breaks of a multi-line selection that Flutter returns
/// flat, from the rendered title and text of each shown commentary item.
String? restoreCommentaryLineBreaks(
  String? flat, {
  required Iterable<String> orderedKeys,
  required Map<String, String> titlesByKey,
  required Map<String, String> textsByKey,
}) {
  if (flat == null || flat.isEmpty || flat.contains('\n')) return flat;
  final lines = <String>[];
  for (final key in orderedKeys) {
    final title = titlesByKey[key];
    if (title != null && title.isNotEmpty) lines.add(title);
    final content = textsByKey[key];
    if (content != null && content.isNotEmpty) lines.add(content);
  }
  if (lines.isEmpty) return flat;
  return restoreSelectedTextLineBreaks(
    selectedText: flat,
    visibleLines: lines,
  );
}

/// The global endpoints of the selection that holds [itemKeys], or null.
(Offset, Offset)? commentarySelectionEndpoints(
  Map<String, GlobalKey> itemKeys,
) {
  SelectableRegionState? sa;
  for (final k in itemKeys.values) {
    sa = k.currentContext?.findAncestorStateOfType<SelectableRegionState>();
    if (sa != null) break;
  }
  final saRender = sa?.context.findRenderObject();
  if (saRender is! RenderBox) return null;
  final List<TextSelectionPoint> eps;
  try {
    eps = sa!.selectionEndpoints;
  } catch (_) {
    return null;
  }
  if (eps.length < 2) return null;
  return (
    saRender.localToGlobal(eps.first.point),
    saRender.localToGlobal(eps.last.point),
  );
}

Rect? _itemRect(GlobalKey key) {
  final box = key.currentContext?.findRenderObject();
  if (box is! RenderBox || !box.attached) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// Whether the selection ends fall in two different commentary items.
/// Such a selection gets no source title of a single item. Returns false
/// when the ends cannot be located.
bool selectionSpansMultipleItems(Map<String, GlobalKey> itemKeys) {
  final ends = commentarySelectionEndpoints(itemKeys);
  if (ends == null) return false;
  String? k1;
  String? k2;
  for (final entry in itemKeys.entries) {
    final rect = _itemRect(entry.value);
    if (rect == null) continue;
    if (rect.contains(ends.$1)) k1 = entry.key;
    if (rect.contains(ends.$2)) k2 = entry.key;
  }
  return k1 != null && k2 != null && k1 != k2;
}

/// The keys of the items that lie between the selection ends (inclusive).
Set<String> selectedItemKeys(Map<String, GlobalKey> itemKeys) {
  final ends = commentarySelectionEndpoints(itemKeys);
  if (ends == null) return const {};
  final top = ends.$1.dy < ends.$2.dy ? ends.$1.dy : ends.$2.dy;
  final bottom = ends.$1.dy < ends.$2.dy ? ends.$2.dy : ends.$1.dy;
  return {
    for (final entry in itemKeys.entries)
      if (_itemRect(entry.value) case final rect?
          when rect.bottom >= top && rect.top <= bottom)
        entry.key,
  };
}

/// הקישורים של הפריטים שבבחירה, בסדר [orderedLinks].
List<Link> selectedItemLinks(
  Map<String, GlobalKey> itemKeys,
  Iterable<Link> orderedLinks,
  String Function(Link) keyOf,
) {
  final keys = selectedItemKeys(itemKeys);
  if (keys.isEmpty) return const [];
  return orderedLinks.where((link) => keys.contains(keyOf(link))).toList();
}

/// הגבלת הספרים הנבחרים וספירת המקור המרבית בספר מוגן אחד.
typedef CommentaryCopyGuard = ({BookProtection protection, int segmentCount});
