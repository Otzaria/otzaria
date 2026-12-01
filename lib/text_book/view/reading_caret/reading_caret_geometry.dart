import 'package:characters/characters.dart';
import 'package:flutter/rendering.dart';

/// A position in the paragraph that actually paints the reader's text.
/// Keeping the text snapshot prevents a recycled list child from adopting an
/// old caret. Affinity distinguishes the two visual sides of a wrapped line.
class ReadingCaretPosition {
  ReadingCaretPosition(this.paragraph, this.position, {String? text})
    : text = text ?? paragraph.text.toPlainText(),
      _span = paragraph.text;

  final RenderParagraph paragraph;
  final TextPosition position;
  final String text;
  InlineSpan _span;

  bool get isValid {
    if (!paragraph.attached ||
        !paragraph.hasSize ||
        paragraph.registrar == null ||
        position.offset < 0 ||
        position.offset > text.length) {
      return false;
    }
    if (!identical(_span, paragraph.text)) {
      if (paragraph.text.toPlainText() != text) return false;
      _span = paragraph.text;
    }
    return true;
  }

  Rect? get localRect {
    if (!isValid) return null;
    final offset = paragraph.getOffsetForCaret(position, Rect.zero);
    final height = paragraph.getFullHeightForCaret(position);
    if (!offset.isFinite || !height.isFinite || height <= 0) return null;
    return Rect.fromLTWH(offset.dx, offset.dy, 1, height);
  }

  Rect? get globalRect {
    final rect = localRect;
    return rect == null
        ? null
        : MatrixUtils.transformRect(paragraph.getTransformTo(null), rect);
  }

  /// Selection dispatch uses a hit point, whereas a caret may sit exactly on
  /// the outside edge of an RTL paragraph. Only use an inset if the real
  /// paragraph still maps it to the same text offset and visual line. A blind
  /// clamp can select an adjacent paragraph or the other side of a wrap.
  Offset? get selectionPoint {
    final rect = localRect;
    if (rect == null) return null;
    final center = Offset(rect.left, rect.center.dy);
    final bounds = Offset.zero & paragraph.size;
    for (final point in [
      center,
      center + const Offset(-0.1, 0),
      center + const Offset(0.1, 0),
    ]) {
      if (!bounds.contains(point)) continue;
      final hit = paragraph.getPositionForOffset(point);
      if (hit.offset != position.offset) continue;
      final hitOffset = paragraph.getOffsetForCaret(hit, Rect.zero);
      if ((hitOffset.dy - rect.top).abs() > 0.5) continue;
      return paragraph.localToGlobal(point);
    }
    return null;
  }
}

/// Visual grapheme stops from the existing RenderParagraph, without laying out
/// a second copy of the text. The owner caches this only until layout changes.
class ReadingCaretGeometry {
  ReadingCaretGeometry(this.paragraph)
    : text = paragraph.text,
      size = paragraph.size,
      textScaler = paragraph.textScaler,
      textDirection = paragraph.textDirection,
      textAlign = paragraph.textAlign {
    final plain = text.toPlainText();
    if (plain.isEmpty) return;
    final offsets = <int>[0];
    var offset = 0;
    for (final grapheme in plain.characters) {
      offset += grapheme.length;
      offsets.add(offset);
    }
    final seen = <(int, int, int)>{};
    for (final offset in offsets) {
      for (final affinity in TextAffinity.values) {
        final stop = ReadingCaretPosition(
          paragraph,
          TextPosition(offset: offset, affinity: affinity),
          text: plain,
        );
        final rect = stop.localRect;
        if (rect == null || stop.selectionPoint == null) continue;
        if (!seen.add((
          offset,
          (rect.top * 100).round(),
          (rect.left * 100).round(),
        ))) {
          continue;
        }
        stops.add(stop);
      }
    }
    stops.sort((a, b) {
      final first = a.localRect!;
      final second = b.localRect!;
      final row = (first.top - second.top).abs() < 0.5
          ? 0
          : first.top.compareTo(second.top);
      return row != 0 ? row : first.left.compareTo(second.left);
    });
  }

  final RenderParagraph paragraph;
  final InlineSpan text;
  final Size size;
  final TextScaler textScaler;
  final TextDirection textDirection;
  final TextAlign textAlign;
  final List<ReadingCaretPosition> stops = [];

  bool get isCurrent =>
      paragraph.attached &&
      paragraph.hasSize &&
      identical(paragraph.text, text) &&
      paragraph.size == size &&
      paragraph.textScaler == textScaler &&
      paragraph.textDirection == textDirection &&
      paragraph.textAlign == textAlign;

  ReadingCaretPosition? closest(Offset globalPoint) {
    if (stops.isEmpty) return null;
    final local = paragraph.globalToLocal(globalPoint);
    final hit = paragraph.getPositionForOffset(local);
    final exact = stops.where((stop) => stop.position.offset == hit.offset);
    final candidates = exact.isEmpty ? stops : exact;
    ReadingCaretPosition? best;
    var distance = double.infinity;
    for (final stop in candidates) {
      final rect = stop.localRect!;
      final dy = local.dy < rect.top
          ? rect.top - local.dy
          : local.dy > rect.bottom
          ? local.dy - rect.bottom
          : 0.0;
      final candidate = dy * dy * 100 + (rect.left - local.dx).abs();
      if (candidate < distance) {
        best = stop;
        distance = candidate;
      }
    }
    return best;
  }

  List<ReadingCaretPosition> rowOf(ReadingCaretPosition position) {
    final rect = position.localRect;
    if (rect == null) return const [];
    return stops
        .where((stop) => (stop.localRect!.top - rect.top).abs() < 0.5)
        .toList();
  }

  ReadingCaretPosition? horizontal(
    ReadingCaretPosition position, {
    required bool left,
  }) {
    final rect = position.localRect;
    if (rect == null) return null;
    final row = rowOf(position);
    final candidates = left ? row.reversed : row;
    for (final stop in candidates) {
      final delta = stop.localRect!.left - rect.left;
      if (left ? delta < -0.1 : delta > 0.1) return stop;
    }
    final forward = left == (textDirection == TextDirection.rtl);
    final adjacent = adjacentRow(position, forward: forward);
    return edge(adjacent, start: forward);
  }

  List<ReadingCaretPosition> adjacentRow(
    ReadingCaretPosition position, {
    required bool forward,
  }) {
    final rect = position.localRect;
    if (rect == null) return const [];
    double? top;
    for (final stop in forward ? stops : stops.reversed) {
      final y = stop.localRect!.top;
      if (forward ? y > rect.top + 0.5 : y < rect.top - 0.5) {
        top = y;
        break;
      }
    }
    return top == null
        ? const []
        : stops
              .where((stop) => (stop.localRect!.top - top!).abs() < 0.5)
              .toList();
  }

  ReadingCaretPosition? edge(
    List<ReadingCaretPosition> row, {
    required bool start,
  }) {
    if (row.isEmpty) return null;
    final right = start == (textDirection == TextDirection.rtl);
    return right ? row.last : row.first;
  }

  ReadingCaretPosition? get first =>
      stops.isEmpty ? null : edge(rowOf(stops.first), start: true);

  ReadingCaretPosition? get last =>
      stops.isEmpty ? null : edge(rowOf(stops.last), start: false);

  ReadingCaretPosition? nearestColumn(
    List<ReadingCaretPosition> row,
    double globalX,
  ) {
    ReadingCaretPosition? best;
    var distance = double.infinity;
    for (final stop in row) {
      final dx = (stop.globalRect!.left - globalX).abs();
      if (dx < distance) {
        best = stop;
        distance = dx;
      }
    }
    return best;
  }
}
