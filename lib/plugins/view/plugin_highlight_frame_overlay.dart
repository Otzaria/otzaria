import 'dart:ui' show BoxHeightStyle;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/plugins/services/plugin_highlight_renderer.dart';
import 'package:otzaria/widgets/smart_text/selection_fill_text.dart';

@visibleForTesting
int debugPluginHighlightParagraphScans = 0;

class PluginHighlightFrameOverlay extends SingleChildRenderObjectWidget {
  final List<PluginHighlightRenderedRange> ranges;

  /// הטקסט שבו [ranges] נמדדים, כשהוא שונה מהמוצג (רווחים שה-HTML מכווץ,
  /// `<br>` שמוצג כמעבר שורה). null: הטווחים כבר בטקסט המוצג.
  final String? rangeText;

  const PluginHighlightFrameOverlay({
    super.key,
    required this.ranges,
    this.rangeText,
    required super.child,
  });

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderPluginHighlightFrameOverlay(ranges, rangeText);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderPluginHighlightFrameOverlay renderObject,
  ) {
    renderObject
      ..ranges = ranges
      ..rangeText = rangeText;
  }
}

class RenderPluginHighlightFrameOverlay extends RenderProxyBox {
  RenderPluginHighlightFrameOverlay(this._ranges, [this._rangeText]);

  List<PluginHighlightRenderedRange> _ranges;
  String? _rangeText;

  set ranges(List<PluginHighlightRenderedRange> value) {
    if (identical(value, _ranges)) return;
    _ranges = value;
    markNeedsPaint();
  }

  set rangeText(String? value) {
    if (value == _rangeText) return;
    _rangeText = value;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) return;
    if (_ranges.isEmpty) {
      super.paint(context, offset);
      return;
    }

    final paragraphs = _collectParagraphs();
    // המיפוי לטקסט המוצג מחושב פעם אחת לשני המעברים.
    final ranges = _displayedRanges(paragraphs);
    _paintRanges(context, offset, paragraphs, ranges, paintFrames: false);
    super.paint(context, offset);
    _paintRanges(context, offset, paragraphs, ranges, paintFrames: true);
  }

  /// הטווחים כפי שהם נצבעים, ב-graphemes של הטקסט המוצג.
  @visibleForTesting
  List<PluginHighlightRenderedRange> get displayedRanges =>
      _displayedRanges(_collectParagraphs());

  /// ההדגשות שהנקודה [globalPosition] על הצבע שלהן, כולל אותיות וסמנים
  /// שהתצוגה הוסיפה בתוך הטווח.
  List<PluginHighlight> highlightsAt(Offset globalPosition) {
    final point = globalToLocal(globalPosition);
    if (child == null || _ranges.isEmpty || !size.contains(point)) {
      return const [];
    }
    final paragraphs = _collectParagraphs();
    final hits = <PluginHighlight>[];
    for (final range in _displayedRanges(paragraphs)) {
      final hit = paragraphs.any((p) {
        if (p.skipped) return false;
        final count = p.utf16Offsets.length - 1;
        final from = (range.start - p.start).clamp(0, count);
        final to = (range.end - p.start).clamp(0, count);
        return from < to &&
            p.paragraph
                .getBoxesForSelection(
                  TextSelection(
                    baseOffset: p.utf16Offsets[from],
                    extentOffset: p.utf16Offsets[to],
                  ),
                  boxHeightStyle: BoxHeightStyle.includeLineSpacingMiddle,
                )
                .any((box) => box.toRect().shift(p.offset).contains(point));
      });
      if (hit) hits.add(range.highlight);
    }
    return hits;
  }

  /// ממפה את הטווחים מ-[_rangeText] לטקסט המוצג לפי התווים שאינם רווח, שהם
  /// זהים בשניהם.
  List<PluginHighlightRenderedRange> _displayedRanges(
    List<_ParagraphGraphemes> paragraphs,
  ) {
    final source = _rangeText;
    if (source == null) return _ranges;
    final sourceSolid = _solidGraphemes(source.characters);
    final displayedSolid = <int>[];
    for (final p in paragraphs) {
      if (p.skipped) continue;
      displayedSolid.addAll(
        _solidGraphemes(p.text.characters, p.start),
      );
    }
    // מספר התווים שאינם רווח לפני הגבול [boundary] ב-[_rangeText].
    int solidBefore(int boundary) {
      var lo = 0;
      var hi = sourceSolid.length;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (sourceSolid[mid] < boundary) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      return lo;
    }

    final result = <PluginHighlightRenderedRange>[];
    for (final range in _ranges) {
      final from = solidBefore(range.start);
      final to = solidBefore(range.end);
      if (to <= from || to > displayedSolid.length) continue;
      result.add(
        PluginHighlightRenderedRange(
          start: displayedSolid[from],
          end: displayedSolid[to - 1] + 1,
          highlight: range.highlight,
        ),
      );
    }
    return result;
  }

  /// סמן אובייקט (U+FFFC, תמונה בתוך השורה) אינו תו של הטקסט, ולכן אינו נספר.
  static List<int> _solidGraphemes(Characters text, [int base = 0]) {
    final result = <int>[];
    var i = base;
    for (final grapheme in text) {
      if (grapheme != '\uFFFC' && grapheme.trim().isNotEmpty) result.add(i);
      i++;
    }
    return result;
  }

  List<_ParagraphGraphemes> _collectParagraphs() {
    final result = <_ParagraphGraphemes>[];
    var graphemeCursor = 0;
    var skipped = false;
    void visit(RenderObject object) {
      if (object is RenderPluginHighlightSkipped) {
        // נספר במיקום הגרפמות כמו כל פסקה, אך אינו ממופה ואינו נצבע.
        final outer = skipped;
        skipped = true;
        object.visitChildren(visit);
        skipped = outer;
        return;
      }
      if (object is RenderParagraph) {
        debugPluginHighlightParagraphScans++;
        final text = object.text.toPlainText();
        // utf16Offsets[i] = היסט ה-UTF-16 של תחילת הגרפמה ה-i.
        final utf16Offsets = <int>[0];
        for (final grapheme in text.characters) {
          utf16Offsets.add(utf16Offsets.last + grapheme.length);
        }
        final graphemeCount = utf16Offsets.length - 1;
        result.add(
          _ParagraphGraphemes(
            object,
            text,
            graphemeCursor,
            utf16Offsets,
            object.localToGlobal(Offset.zero, ancestor: this),
            skipped,
          ),
        );
        graphemeCursor += graphemeCount;
        return;
      }
      object.visitChildren(visit);
    }

    visit(child!);
    return result;
  }

  void _paintRanges(
    PaintingContext context,
    Offset offset,
    List<_ParagraphGraphemes> paragraphs,
    List<PluginHighlightRenderedRange> ranges, {
    required bool paintFrames,
  }) {
    for (final p in paragraphs) {
      if (p.skipped) continue;
      final graphemeCount = p.utf16Offsets.length - 1;
      final paragraphStart = p.start;
      final paragraphEnd = paragraphStart + graphemeCount;

      // הראשונה גוברת ([PluginHighlight.paintOrder]), ולכן מצוירת אחרונה.
      for (final range in ranges.reversed) {
        final mode = range.highlight.style.markerMode;
        if ((paintFrames ? mode != 'box' : mode != 'text-background') ||
            range.start >= paragraphEnd ||
            range.end <= paragraphStart) {
          continue;
        }
        final localStart = (range.start - paragraphStart)
            .clamp(0, graphemeCount)
            .toInt();
        final localEnd = (range.end - paragraphStart)
            .clamp(0, graphemeCount)
            .toInt();
        if (localStart >= localEnd) continue;
        final style = range.highlight.style;
        final paint = Paint()
          ..style = paintFrames ? PaintingStyle.stroke : PaintingStyle.fill
          ..strokeWidth = 1.5
          ..color = _parseColor(
            style.backgroundColor,
            opacity: paintFrames ? 1 : style.opacity,
          );
        final radius = Radius.circular(
          style.borderRadius.clamp(0, 16).toDouble(),
        );
        for (final box in glyphBoxesForSelection(
          p.paragraph,
          TextSelection(
            baseOffset: p.utf16Offsets[localStart],
            extentOffset: p.utf16Offsets[localEnd],
          ),
        )) {
          var rect = box.toRect().shift(offset + p.offset);
          rect = rect.inflate(paintFrames ? .5 : 1);
          context.canvas.drawRRect(
            RRect.fromRectAndRadius(rect, radius),
            paint,
          );
        }
      }
    }
  }
}

/// תוכן שהתצוגה מוסיפה ואינו בטקסט (מספור של רשימה): שכבת ההדגשות אינה
/// ממפה אליו טווחים ואינה צובעת אותו.
class PluginHighlightSkipped extends SingleChildRenderObjectWidget {
  const PluginHighlightSkipped({super.key, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderPluginHighlightSkipped();
}

class RenderPluginHighlightSkipped extends RenderProxyBox {}

class _ParagraphGraphemes {
  const _ParagraphGraphemes(
    this.paragraph,
    this.text,
    this.start,
    this.utf16Offsets,
    this.offset,
    this.skipped,
  );

  final RenderParagraph paragraph;
  final String text;
  final int start;
  final List<int> utf16Offsets;
  final Offset offset;
  final bool skipped;
}

Color _parseColor(String hex, {double opacity = 1}) {
  final value = hex.replaceFirst('#', '');
  final rgb = int.parse(value.substring(0, 6), radix: 16);
  final embeddedAlpha = value.length == 8
      ? int.parse(value.substring(6, 8), radix: 16)
      : 0xFF;
  final alpha = (embeddedAlpha * opacity.clamp(0, 1)).round();
  return Color((alpha << 24) | rgb);
}
