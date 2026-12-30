import 'package:otzaria/book_common/selection/selection_source_ranges.dart';
import 'package:otzaria/book_common/text_anchor/anchor_paragraphs.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/book_protection/utils/copy_guard.dart';
import 'package:otzaria/marker/models/marker_book_uid.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_text_format.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/plugins/services/text_source_map_service.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/selection/plugin_selection_payload.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';

/// טיוטה מהבחירה בטקסט הראשי, או null כשאי אפשר לעגן בוודאות. כל פסקה
/// מאותרת בטקסט המוצג, עם סמני השמות כמו בקורא, וממופה לטקסט המקור.
MarkerDraft? markerDraftFromSelection({
  required TextBookLoaded state,
  required List<String> lines,
  required int paragraphIndex,
  required String selectedText,
  required ReaderSelectionAnchor anchor,
  required RenderSettings settings,
}) => markerDraftFor(
  book: state.book,
  bookUid: markerBookUidOf(state.book),
  protection: state.protection,
  ref: state.currentTitle,
  lines: lines,
  paragraphIndex: paragraphIndex,
  selectedText: selectedText,
  anchor: anchor,
  settings: settings,
  wholeBook: true,
  markLine: (sectionIndex, line) =>
      readerLineWithDivineNames(state, line, sectionIndex),
);

/// כמו [markerDraftFromSelection], לכל ספר — גם למפרש שמוצג לצד הספר.
/// [markLine] מוסיף לשורה סמנים שהתצוגה מוסיפה, בלי לשנות את טקסט המקור.
/// [wholeBook] — [lines] הן כל הספר, ולא רק השורות שהמפרש טען.
MarkerDraft? markerDraftFor({
  required TextBook book,
  required String? bookUid,
  required BookProtection protection,
  required String? ref,
  required List<String> lines,
  required int paragraphIndex,
  required String selectedText,
  required ReaderSelectionAnchor anchor,
  required RenderSettings settings,
  bool wholeBook = false,
  String Function(int sectionIndex, String line)? markLine,
}) {
  String lineAt(int sectionIndex) =>
      markLine?.call(sectionIndex, lines[sectionIndex]) ?? lines[sectionIndex];

  // הסימון שומר את הטקסט ומציג אותו ברשימה, ולכן כפוף למגבלת ההעתקה.
  final text = limitTextToCopySegments(protection, selectedText).trim();
  final (:lineStart, :lineEnd, :startColumn, :pointerColumn) = anchor;
  final maxSegments = protection.maxCopySegments;
  final ranges = selectionSourceRanges(
    bookId: book.title,
    lines: lines,
    paragraphIndex: paragraphIndex,
    selectedText: text,
    anchor: (
      lineStart: lineStart,
      lineEnd:
          maxSegments != null &&
              lineStart != null &&
              lineEnd != null &&
              lineEnd - lineStart >= maxSegments
          ? lineStart + maxSegments - 1
          : lineEnd,
      startColumn: startColumn,
      pointerColumn: pointerColumn,
    ),
    settings: settings,
    markLine: markLine,
  );
  if (ranges == null) return null;
  MarkerSegment segmentOf(SectionTextRange place) {
    final raw = lineAt(place.section);
    return MarkerSegment(
      sectionIndex: place.section,
      range: place.range,
      html: markerSegmentHtml(
        bookId: book.title,
        sectionIndex: place.section,
        rawText: raw,
        processedHtml: TextRendererService.processText(raw, settings),
        range: place.range,
        holyNames: TextSourceMapService.holyNamesFor(raw, settings),
      ),
    );
  }

  return MarkerDraft(
    bookTitle: book.title,
    bookUid: bookUid,
    segments: _withEvidence(
      ranges.map(segmentOf).toList(),
      wholeBook ? lines : null,
    ),
    text: text.replaceAll(RegExp(r'\s+'), ' '),
    ref: ref,
    book: book,
    sources: {
      for (final place in ranges)
        place.section: TextRendererService.stripHtml(lineAt(place.section)),
    },
  );
}

List<MarkerSegment> _withEvidence(
  List<MarkerSegment> segments,
  List<String>? book,
) {
  if (book == null) return segments;
  final [first, ...rest] = segments;
  return [
    first.copyWith(
      evidence: AnchorParagraphs(book).evidence(
        first.sectionIndex,
        segments.last.sectionIndex,
        repeated: false,
      ),
    ),
    ...rest,
  ];
}
