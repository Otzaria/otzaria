import 'package:flutter/material.dart';

/// רוחב השוליים הימניים שבהם מצויר סמן הבחירה, צמוד לטקסט ומחוצה לו.
const double kSelectionGutterWidth = 8;

/// מלבן הסמן לצד רכיב ברוחב [width]: בקצה החיצוני של שוליים ברוחב [gutter]
/// מימינו, כך שאינו עולה על האותיות שבתחילת השורה.
Rect selectionBarRect(double width, double gutter, double top, double bottom) =>
    Rect.fromLTRB(width + gutter - _barWidth, top, width + gutter, bottom);

const _barWidth = 3.0;

/// צורת הסמן: קצוות מעוגלים לגמרי, בלי לשנות את המלבן ששומר על הפריסה.
/// קצה שממשיך לפריט נבחר סמוך ([roundTop]/[roundBottom] כבויים) נשאר ישר.
RRect selectionBarShape(
  Rect rect, {
  bool roundTop = true,
  bool roundBottom = true,
}) {
  const round = Radius.circular(_barWidth / 2);
  return RRect.fromRectAndCorners(
    rect,
    topLeft: roundTop ? round : Radius.zero,
    topRight: roundTop ? round : Radius.zero,
    bottomLeft: roundBottom ? round : Radius.zero,
    bottomRight: roundBottom ? round : Radius.zero,
  );
}

/// חפיפה אל הפריט הסמוך: שני מלבנים שנוגעים בגבול עשוי פיקסל חלקי משאירים בו
/// קו דק.
const _joinOverlap = 1.0;

/// האם הסמן של פריט שורותיו [itemLines] ממשיך לפריט שלפניו ולפריט שאחריו, כלומר
/// השורה הקיצונית נבחרת וגם שכנתה שמחוץ לפריט.
({bool top, bool bottom}) selectionBarJoins(
  List<int> itemLines,
  bool Function(int line) isSelected,
) => (
  top: isSelected(itemLines.first) && isSelected(itemLines.first - 1),
  bottom: isSelected(itemLines.last) && isSelected(itemLines.last + 1),
);

/// מותח את [rect] עד קצות הפריט שגובהו [height] בצד שממשיך לפריט נבחר סמוך.
Rect joinSelectionBar(
  Rect rect,
  double height, {
  required bool top,
  required bool bottom,
}) => Rect.fromLTRB(
  rect.left,
  top ? -_joinOverlap : rect.top,
  rect.right,
  bottom ? height + _joinOverlap : rect.bottom,
);

/// מאחד מלבני סמן שנוגעים זה בזה אנכית, כדי שבחירה מרובת שורות תצויר כפס אחד
/// עם קצוות מעוגלים רק בקצוות הרצף.
List<Rect> mergeSelectionBars(Iterable<Rect> rects) {
  final sorted = rects.toList()..sort((a, b) => a.top.compareTo(b.top));
  final merged = <Rect>[];
  for (final rect in sorted) {
    if (merged.isNotEmpty && rect.top <= merged.last.bottom + 0.5) {
      merged.last = merged.last.expandToInclude(rect);
    } else {
      merged.add(rect);
    }
  }
  return merged;
}

/// Paints the selected paragraph marker without affecting text layout or taps.
class SelectionGutterPainter extends CustomPainter {
  const SelectionGutterPainter(
    this.color, {
    required this.gutter,
    this.joinTop = false,
    this.joinBottom = false,
  });

  final Color color;

  /// הסמן ממשיך אל הפריט שמעל / שמתחת, ולכן נמתח אליו בלי עיגול בקצה.
  final bool joinTop;
  final bool joinBottom;

  /// רוחב השוליים הפנויים מימין לרכיב, שבהם מצויר הסמן.
  final double gutter;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.drawRRect(
      selectionBarShape(
        joinSelectionBar(
          selectionBarRect(size.width, gutter, 0, size.height),
          size.height,
          top: joinTop,
          bottom: joinBottom,
        ),
        roundTop: !joinTop,
        roundBottom: !joinBottom,
      ),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant SelectionGutterPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.gutter != gutter ||
      oldDelegate.joinTop != joinTop ||
      oldDelegate.joinBottom != joinBottom;

  @override
  bool? hitTest(Offset position) => false;
}
