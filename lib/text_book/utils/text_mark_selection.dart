import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/book_protection/utils/copy_guard.dart';
import 'package:otzaria/utils/text/text_highlight_range.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/selection/plugin_selection_payload.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';

/// מעגן את הטקסט המותר להעתקה בפסקאות שנבחרו, גם כשהתפריט נפתח בסופן.
TextMarkSelection? buildReaderTextMarkSelection({
  required TextBookLoaded state,
  required List<String> lines,
  required int paragraphIndex,
  required String? selectedText,
  required int? lineStart,
  required int? lineEnd,
  required int? startColumn,
  required RenderSettings settings,
}) {
  if (selectedText == null || selectedText.trim().isEmpty) return null;
  final text = limitTextToCopySegments(state.protection, selectedText);
  final first = lineStart ?? paragraphIndex;
  final fallback = (
    text: text,
    index: first,
    range: null as TextHighlightRange?,
  );
  if (first < 0 || first >= lines.length) return fallback;
  var last = (lineEnd ?? first).clamp(first, lines.length - 1);
  final maximum = state.protection.maxCopySegments;
  if (maximum != null) last = last.clamp(first, first + maximum - 1);
  final raw = [
    for (var i = first; i <= last; i++)
      readerLineWithDivineNames(state, lines[i], i),
  ];
  final shown = [
    for (final line in raw)
      renderSelectionLine(rawText: line, settings: settings),
  ];
  final ranges = locateSelectionRangesPerLine(
    selectedText: text,
    visibleLines: shown,
    startColumnHint: startColumn,
  );
  if (ranges == null || ranges.isEmpty) return fallback;

  const service = ReaderSelectionService();
  final firstRange = ranges.first;
  final lastRange = ranges.last;
  final start = service.buildFromRenderedSelection(
    bookId: state.book.title,
    bookTitle: state.book.title,
    sectionIndex: first + firstRange.line,
    rawText: raw[firstRange.line],
    settings: settings,
    selectedText: shown[firstRange.line].substring(
      firstRange.start,
      firstRange.end,
    ),
    startHint: firstRange.start,
  );
  final end = firstRange.line == lastRange.line
      ? start
      : service.buildFromRenderedSelection(
          bookId: state.book.title,
          bookTitle: state.book.title,
          sectionIndex: first + lastRange.line,
          rawText: raw[lastRange.line],
          settings: settings,
          selectedText: shown[lastRange.line].substring(
            lastRange.start,
            lastRange.end,
          ),
          startHint: lastRange.start,
        );
  if (start == null || end == null) return fallback;
  final range = TextHighlightRange(
    startLine: start.sectionIndex,
    endLine: end.sectionIndex,
    startOffset: start.sourceRange.start.grapheme,
    endOffset: end.sourceRange.end.grapheme,
  );
  return (
    text: text,
    index: range.startLine,
    range: range.isValid ? range : null,
  );
}
