import 'package:characters/characters.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/plugins/models/plugin_reader_selection.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';
import 'package:otzaria/plugins/services/text_source_map_service.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';

/// Where a selection sits in the lines of a book.
typedef ReaderSelectionAnchor = ({
  int? lineStart,
  int? lineEnd,
  int? startColumn,
  int? pointerColumn,
});

/// טווח בטקסט המקור של קטע אחד בספר (או של עמוד PDF).
typedef SectionTextRange = ({int section, PluginTextRangeAnchor range});

/// טווח המקור של [selectedText] בכל שורה של [lines] שהבחירה עוברת בה, או
/// null כשאין ודאות: מילים חוזרות בלי רמז למקום, או שורה שאינה מעוגנת.
/// [markLine] מוסיף לשורה סמנים שהתצוגה מוסיפה, בלי לשנות את טקסט המקור.
List<SectionTextRange>? selectionSourceRanges({
  required String bookId,
  required List<String> lines,
  required int paragraphIndex,
  required String selectedText,
  required ReaderSelectionAnchor anchor,
  required RenderSettings settings,
  String Function(int sectionIndex, String line)? markLine,
}) {
  const service = ReaderSelectionService();
  String lineAt(int section) =>
      markLine?.call(section, lines[section]) ?? lines[section];
  String rendered(int section) =>
      renderSelectionLine(rawText: lineAt(section), settings: settings);

  final text = selectedText.trim();
  if (text.isEmpty || lines.isEmpty) return null;

  SectionTextRange? rangeIn(int section, String piece, int? startHint) {
    final raw = lineAt(section);
    final range = service
        .buildFromRenderedSelection(
          bookId: bookId,
          bookTitle: bookId,
          sectionIndex: section,
          rawText: raw,
          settings: settings,
          selectedText: piece,
          startHint: startHint,
        )
        ?.sourceRange;
    return range == null ||
            range.exactText.trim().isEmpty ||
            !sourceRangeShows(bookId, section, raw, settings, range, piece)
        ? null
        : (section: section, range: range);
  }

  final lineStart = anchor.lineStart;
  final lineEnd = anchor.lineEnd;
  if (lineStart != null &&
      lineEnd != null &&
      lineEnd > lineStart &&
      lineStart >= 0 &&
      lineEnd < lines.length) {
    final shown = [for (var i = lineStart; i <= lineEnd; i++) rendered(i)];
    final located = locateSelectionRangesPerLine(
      selectedText: text,
      visibleLines: shown,
      startColumnHint: anchor.startColumn,
      requireUnique: true,
    );
    if (located == null) return null;
    final ranges = <SectionTextRange>[];
    for (final (:line, :start, :end) in located) {
      final piece = shown[line].substring(start, end);
      if (piece.trim().isEmpty) continue;
      final range = rangeIn(lineStart + line, piece, start);
      // שורה שאינה מעוגנת פוסלת את כולן: חלק חסר היה מטעה.
      if (range == null) return null;
      ranges.add(range);
    }
    return ranges.isEmpty ? null : ranges;
  }

  final section =
      lineStart != null && lineStart >= 0 && lineStart < lines.length
      ? lineStart
      : paragraphIndex;
  if (section < 0 || section >= lines.length) return null;
  final hint =
      anchor.startColumn ??
      (section == paragraphIndex ? anchor.pointerColumn : null);
  if (hint == null && _occurrences(rendered(section), text) > 1) return null;
  final range = rangeIn(section, text, hint);
  return range == null ? null : [range];
}

/// מספר המופעים של [needle] ב-[rendered], כשרווחים נחשבים רווח אחד.
int _occurrences(String rendered, String needle) {
  final whitespace = RegExp(r'\s+');
  final text = rendered.replaceAll(whitespace, ' ');
  final target = needle.replaceAll(whitespace, ' ').trim();
  if (target.isEmpty) return 0;
  var count = 0;
  for (
    var at = text.indexOf(target);
    at >= 0;
    at = text.indexOf(target, at + 1)
  ) {
    count++;
  }
  return count;
}

/// האם [range], כשהוא מוצג באותן הגדרות, הוא הטקסט [piece] עצמו: אותן אותיות,
/// סימנים וגבולות מילה. אחרת ההדגשה הייתה נצבעת על מה שלא נבחר.
@visibleForTesting
bool sourceRangeShows(
  String bookId,
  int sectionIndex,
  String raw,
  RenderSettings settings,
  PluginTextRangeAnchor range,
  String piece,
) {
  const maps = TextSourceMapService();
  final map = maps.build(
    bookId: bookId,
    sectionIndex: sectionIndex,
    rawText: raw,
    settings: settings,
  );
  final graphemes = map.renderedText.characters.toList(growable: false);
  final start = maps.sourceBoundaryToRendered(map, range.start.grapheme);
  final end = maps.sourceBoundaryToRendered(map, range.end.grapheme);
  if (start < 0 || end > graphemes.length || start >= end) return false;
  return _asSeen(graphemes.sublist(start, end).join()) == _asSeen(piece);
}

/// [text] כפי שהוא נראה: בלי סימני כיוון ותווים ברוחב אפס, ורצף רווחים כרווח.
String _asSeen(String text) =>
    text.replaceAll(_invisible, '').replaceAll(RegExp(r'\s+'), ' ').trim();

final RegExp _invisible = RegExp(
  '[\u200B-\u200F\u202A-\u202E\u2060-\u2069\uFEFF\uFFFC]',
);
