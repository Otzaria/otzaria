import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:otzaria/book_common/highlights/reader_highlights.dart';
import 'package:otzaria/book_common/selection/selection_source_ranges.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/pdf_book/highlights/pdf_highlight_geometry.dart';
import 'package:otzaria/personal_notes/models/pdf_note_anchor.dart';
import 'package:otzaria/personal_notes/utils/personal_notes_book_key.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/plugins/models/plugin_reader_selection.dart';
import 'package:otzaria/plugins/services/plugin_highlight_reveal_service.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';
import 'package:pdfrx/pdfrx.dart';

typedef _PlacedPage = ({
  List<PluginHighlight> sources,
  WeakReference<PdfPageText>? text,
  List<PluginHighlight> highlights,
  List<List<PdfRect>> lines,
});

/// הדגשות הקורא על טקסט העמודים של ספר PDF: ציור, לחיצה ומקום הבחירה. קטע
/// הוא מספר עמוד (מ-1), והעוגן הוא בטקסט שחולץ ממנו.
class PdfPageHighlights {
  PdfPageHighlights({
    required this.book,
    required this.viewer,
    required this.brightness,
  }) {
    ReaderHighlights.changes.addListener(repaint);
    _byViewer[viewer] = this;
  }

  static final Expando<PdfPageHighlights> _byViewer = Expando();

  /// של הצופה [viewer], למי שמחזיק רק אותו.
  static PdfPageHighlights? of(PdfViewerController viewer) => _byViewer[viewer];

  final PdfBook book;
  final PdfViewerController viewer;
  final Brightness Function() brightness;

  /// עמודים שטעינת הטקסט שלהם כבר בדרך מהציור.
  final Set<int> _loading = {};

  /// עמודים שההדגשות בהם כבר מוקמו, כל עוד הן לא התחלפו: טקסט שפונה מהמטמון
  /// של pdfrx אינו נטען שוב.
  final Map<int, _PlacedPage> _placed = {};
  bool _disposed = false;

  void dispose() {
    _disposed = true;
    if (identical(_byViewer[viewer], this)) _byViewer[viewer] = null;
    ReaderHighlights.changes.removeListener(repaint);
  }

  void repaint() {
    if (!_disposed && viewer.isReady) viewer.invalidate();
  }

  /// טקסט העמוד מהמטמון המשותף לצופה, אם כבר חולץ. עמוד שעוד לא נטען מחזיר
  /// טקסט ריק, והוא אינו טקסט העמוד.
  PdfPageText? textOf(int page) {
    if (!viewer.isReady) return null;
    final text = PdfPageTextCache.forDocument(viewer.document).get(page);
    return text == null || text.fullText.isEmpty ? null : text;
  }

  /// ההדגשות בעמוד, ממוקמות בטקסט שלו.
  List<PluginHighlight> highlightsIn(PdfPageText text) =>
      ReaderHighlights.forPdfPage(
        book,
        text.pageNumber,
        sourceText: () => text.fullText,
      );

  /// `pagePaintCallbacks` של הצופה: שורות רציפות, במיזוג שמשאיר את האותיות
  /// בצבען כאילו הצבע מתחת לטקסט.
  void paint(ui.Canvas canvas, Rect pageRect, PdfPage page) {
    final number = page.pageNumber;
    final placed = _placedOn(number);
    if (placed == null) {
      if (_loading.add(number)) {
        unawaited(
          loadText(number)
              .then((text) {
                // רק עמוד שנראה: כשהמוכנים מראש רבים מהמטמון, ציור חוזר עבור
                // האחרים היה מפנה וטוען אותם בלי סוף.
                if (text != null && _isVisible(number)) repaint();
              })
              .whenComplete(() => _loading.remove(number)),
        );
      }
      return;
    }
    final (:highlights, :lines, sources: _, text: _) = placed;
    final revealed = PluginHighlightRevealService.instance.highlightId;
    // הראשונה גוברת, ולכן מצוירת אחרונה.
    for (var i = highlights.length - 1; i >= 0; i--) {
      final highlight = highlights[i];
      for (final line in lines[i]) {
        _paintLine(
          canvas,
          line.toRectInDocument(page: page, pageRect: pageRect),
          highlight.style,
          revealed: highlight.highlightId == revealed,
        );
      }
    }
  }

  void _paintLine(
    Canvas canvas,
    Rect rect,
    PluginHighlightStyle style, {
    required bool revealed,
  }) {
    final height = rect.height;
    final padded = Rect.fromLTRB(
      rect.left - height * 0.12,
      rect.top - height * 0.08,
      rect.right + height * 0.12,
      rect.bottom + height * 0.08,
    );
    final shape = RRect.fromRectAndRadius(
      padded,
      Radius.circular(pdfHighlightRadius(style.borderRadius, height)),
    );
    if (revealed || style.markerMode == 'text-background') {
      canvas.drawRRect(
        shape,
        Paint()
          // עמוד בהיר: הכפלה צובעת את הנייר ומשאירה את הדיו שחור. עמוד כהה
          // (הפוך): מסך צובע את הרקע השחור ומשאיר את האותיות הבהירות.
          ..blendMode = brightness() == Brightness.dark
              ? BlendMode.screen
              : BlendMode.multiply
          ..color = PluginHighlightStyle.colorOf(
            style.backgroundColor,
            opacity: revealed ? 1 : style.opacity,
          ),
      );
    }
    if (revealed || style.markerMode == 'box') {
      canvas.drawRRect(
        shape,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = (height * 0.06).clamp(1.0, 3.0)
          ..color = PluginHighlightStyle.colorOf(style.backgroundColor),
      );
    }
    // צבע האותיות עצמן אינו ניתן לשינוי ב-PDF, ולכן סימן שורה הוא קו.
    if (style.underline ||
        style.markerMode == 'underline' ||
        style.markerMode == 'line-marker') {
      final thickness = (height * 0.1).clamp(1.5, 4.0);
      canvas.drawRect(
        Rect.fromLTRB(
          rect.left,
          rect.bottom - thickness,
          rect.right,
          rect.bottom,
        ),
        Paint()
          ..color = PluginHighlightStyle.colorOf(
            style.underlineColor ?? style.backgroundColor,
          ),
      );
    }
  }

  bool _isVisible(int page) {
    if (_disposed || !viewer.isReady) return false;
    final pages = viewer.layout.pageLayouts;
    return page <= pages.length && pages[page - 1].overlaps(viewer.visibleRect);
  }

  /// ההדגשות בעמוד ומלבניהן ביחידות העמוד, או null עד שהטקסט שלו נטען.
  _PlacedPage? _placedOn(int page) {
    final sources = ReaderHighlights.forPdfPage(book, page);
    if (sources.isEmpty) {
      _placed.remove(page);
      return (
        sources: const [],
        text: null,
        highlights: const [],
        lines: const [],
      );
    }
    final text = textOf(page);
    final known = _placed[page];
    if (known != null &&
        (text == null || identical(known.text?.target, text)) &&
        listEquals(known.sources, sources)) {
      return known;
    }
    if (text == null) return null;
    final highlights = highlightsIn(text);
    return _placed[page] = (
      sources: sources,
      text: WeakReference(text),
      highlights: highlights,
      lines: [
        for (final highlight in highlights) rangeLines(text, highlight.range),
      ],
    );
  }

  /// השורות של [range] בטקסט העמוד, לציור וללחיצה.
  static List<PdfRect> rangeLines(
    PdfPageText text,
    PluginTextRangeAnchor range,
  ) {
    if (range.exactText.isEmpty) return const [];
    final length = text.fullText.length;
    final start = range.start.utf16.clamp(0, length);
    final end = range.end.utf16.clamp(start, length);
    if (end <= start) return const [];
    return pdfRangeLines(
      PdfPageTextRange(pageText: text, start: start, end: end),
    );
  }

  /// טקסט העמוד, בטעינה אם צריך; null כשהעמוד עוד לא נטען או שאין בו טקסט.
  Future<PdfPageText?> loadText(int pageNumber) async {
    if (_disposed || !viewer.isReady) return null;
    final document = viewer.document;
    if (pageNumber < 1 || pageNumber > document.pages.length) return null;
    final page = document.pages[pageNumber - 1];
    if (!page.isLoaded) return null;
    try {
      await PdfPageTextCache.forDocument(document).load(page);
    } catch (error) {
      debugPrint('PdfPageHighlights: text of page $pageNumber failed: $error');
      return null;
    }
    return _disposed || !viewer.isReady || !identical(viewer.document, document)
        ? null
        : textOf(pageNumber);
  }

  /// הבחירה במסמך, או null כשאין.
  PdfTextSelectionRange? get selection => viewer.isReady
      ? viewer.textSelectionDelegate.textSelectionPointRange
      : null;

  /// הטווחים שנבחרו בכל עמוד, ביחידות UTF-16 של טקסט העמוד. עמוד אמצעי
  /// שטקסטו אינו ב-[middle] נשמט.
  static List<({PdfPageText text, int start, int end})> selectedPages(
    PdfTextSelectionRange range, [
    Map<int, PdfPageText> middle = const {},
  ]) {
    final first = range.start.text;
    final last = range.end.text;
    final end = range.end.index + 1;
    if (first.pageNumber == last.pageNumber) {
      return [(text: first, start: range.start.index, end: end)];
    }
    return [
      (text: first, start: range.start.index, end: first.fullText.length),
      for (var page = first.pageNumber + 1; page < last.pageNumber; page++)
        if (middle[page] case final text?)
          (text: text, start: 0, end: text.fullText.length),
      (text: last, start: 0, end: end),
    ];
  }

  /// טווח המקור של [range] בכל עמוד, או null כשהטקסט של עמוד בה אינו ידוע.
  /// הטווח מכיל את הטקסט, ולכן על הקורא לבדוק קודם שהמסמך מתיר העתקה.
  Future<List<SectionTextRange>?> sourceRanges(
    PdfTextSelectionRange range,
  ) async {
    final middle = <int, PdfPageText>{};
    for (
      var page = range.start.text.pageNumber + 1;
      page < range.end.text.pageNumber;
      page++
    ) {
      final text = await loadText(page);
      if (text == null) return null;
      middle[page] = text;
    }
    const service = ReaderSelectionService();
    final ranges = <SectionTextRange>[];
    for (final (:text, :start, :end) in selectedPages(range, middle)) {
      final full = text.fullText;
      // עמוד סרוק, או שטקסטו לא חולץ: הבחירה עוברת בו, ואין לדעת במה.
      if (full.trim().isEmpty) return null;
      final chosen = start < end && end <= full.length
          ? full.substring(start, end)
          : '';
      if (chosen.trim().isEmpty) continue;
      final graphemes = graphemeRangeCovering(full, start, end);
      if (graphemes == null) return null;
      final anchor = service.buildRangeAnchor(
        text: full,
        startGrapheme: graphemes.start,
        endGrapheme: graphemes.end,
        layer: 'source',
        sourceTextHash: sha256.convert(utf8.encode(full)).toString(),
      );
      if (anchor == null) return null;
      ranges.add((section: text.pageNumber, range: anchor));
    }
    return ranges.isEmpty ? null : ranges;
  }

  /// ההדגשות שנקודת הלחיצה [globalPosition] נופלת עליהן, והעמוד שלהן.
  ({int page, List<PluginHighlight> highlights})? clickedAt(
    Offset globalPosition,
  ) {
    if (!viewer.isReady) return null;
    final local = viewer.globalToLocal(globalPosition);
    final hit = local == null
        ? null
        : viewer.getPdfPageHitTestResult(
            local,
            useDocumentLayoutCoordinates: false,
          );
    final placed = hit == null ? null : _placedOn(hit.page.pageNumber);
    if (hit == null || placed == null) return null;
    // כמו בציור: השורות המאוחדות, בכיוון שבו העמוד מוצג.
    final point = hit.offset.toOffset(page: hit.page);
    final clicked = [
      for (final (i, highlight) in placed.highlights.indexed)
        if (placed.lines[i].any(
          (line) => line.toRect(page: hit.page).inflate(1).contains(point),
        ))
          highlight,
    ];
    return clicked.isEmpty
        ? null
        : (page: hit.page.pageNumber, highlights: clicked);
  }

  /// נקודה בתחילת ההדגשה, למעבר אליה כמו להערה אישית; null כשטקסט העמוד
  /// אינו זמין או שהיא אינה נמצאת בו.
  Future<PdfNoteAnchor?> anchorOf(PluginHighlight highlight) async {
    final number = highlight.sectionIndex;
    final text = await loadText(number);
    if (text == null) return null;
    final placed = highlightsIn(text)
        .where((other) => other.highlightId == highlight.highlightId)
        .firstOrNull;
    final rect = placed == null
        ? null
        : rangeLines(text, placed.range).firstOrNull;
    if (rect == null) return null;
    final page = viewer.document.pages[number - 1];
    final swapped = page.rotation.index.isOdd;
    final width = swapped ? page.height : page.width;
    final height = swapped ? page.width : page.height;
    final x = (rect.left + rect.right) / 2 / width;
    final y = (rect.top + rect.bottom) / 2 / height;
    if (!x.isFinite || !y.isFinite) return null;
    return PdfNoteAnchor(
      pageNumber: number,
      x: x.clamp(0.0, 1.0),
      y: y.clamp(0.0, 1.0),
      documentId: pdfPersonalNoteDocumentId(book),
    );
  }
}
