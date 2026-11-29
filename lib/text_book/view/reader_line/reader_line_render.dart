/// רכיבי רינדור שמזהים שורת מקור בתוך פריט קריאה: פסקה ממוזגת, שורה
/// שמוצגת כבלוק בתוך פריט, וסמן הבחירה שבשוליים.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/book_common/selection/selection_hit_test.dart';
import 'package:otzaria/text_book/utils/mikra_dorot.dart';
import 'package:otzaria/text_book/utils/mikra_structure.dart';
import 'package:otzaria/text_book/utils/reading_layout.dart';
import 'package:otzaria/text_book/view/widgets/selection_gutter_painter.dart';

/// שורת המקור שתחת נקודה בפריט קריאה.
@immutable
class ReaderLineHit {
  const ReaderLineHit({
    required this.lineIndex,
    required this.root,
    this.column,
    this.lineRange,
  });

  final int lineIndex;

  /// מיקום הנקודה בטקסט המוצג של השורה.
  final int? column;

  /// טווח השורה בטקסט ה-RenderParagraph שתחת [root]; null — השורה היא הפסקה כולה.
  final TextRange? lineRange;

  /// תת-העץ שבו נמצאת השורה, לעוזרי ה-hit-test של הבחירה.
  final RenderObject root;
}

/// שורת מקור אחת בתוך פסקה ממוזגת.
@immutable
class ReaderParagraphLineData {
  const ReaderParagraphLineData({
    required this.lineIndex,
    required this.range,
    this.background,
    this.selected = false,
    this.gutter,
    this.qere,
    this.nekudot,
    this.division,
    this.dorot,
  });

  final int lineIndex;

  /// טווח הטקסט של השורה (UTF-16) בטקסט הפסקה, בלי כותרת ובלי הרווח המחבר.
  final TextRange range;
  final Color? background;
  final bool selected;

  /// ציון פרק/פסוק שמצויר בגליון הצדדי של הפסקה (ספרי מקרא); null — אין.
  final MikraGutterLabel? gutter;

  /// הקרי של הכתיבים שבשורה, לגליון שמנגד (ספרי מקרא); null — אין.
  final List<MikraQere>? qere;

  /// נקוד על שבשורה (ספרי מקרא); null — אין.
  final List<MikraNekuda>? nekudot;

  /// פרשה ועלייה שמתחילות בשורה (חומשי התורה).
  final MikraDivisionLabel? division;

  /// השנה לבריאת העולם שבגליון (ספרי מקרא); null — אין.
  final MikraDorotLabel? dorot;

  @override
  bool operator ==(Object other) =>
      other is ReaderParagraphLineData &&
      other.lineIndex == lineIndex &&
      other.range == range &&
      other.background == background &&
      other.selected == selected &&
      other.gutter == gutter &&
      listEquals(other.qere, qere) &&
      listEquals(other.nekudot, nekudot) &&
      other.division == division &&
      other.dorot == dorot;

  @override
  int get hashCode =>
      Object.hash(
        lineIndex,
        range,
        background,
        selected,
        gutter,
        qere == null ? null : Object.hashAll(qere!),
        nekudot == null ? null : Object.hashAll(nekudot!),
        division,
        dorot,
      );
}

/// נושא את מפת השורות של פסקה ממוזגת ומצייר את רקע השורות המודגשות.
class ReaderParagraphLines extends SingleChildRenderObjectWidget {
  const ReaderParagraphLines({
    super.key,
    required this.lines,
    this.gutterStyle,
    this.qereStyle,
    this.divisionStyle,
    this.dorotStyle,
    required super.child,
  });

  final List<ReaderParagraphLineData> lines;

  /// סגנון ציוני הגליון; הציור רק כשיש לשורה [ReaderParagraphLineData.gutter].
  final TextStyle? gutterStyle;

  /// סגנון הקרי בגליון שמנגד; הציור רק כשיש לשורה [ReaderParagraphLineData.qere].
  final TextStyle? qereStyle;

  /// סגנון הפרשה והעלייה; כהה וגדול מ-[gutterStyle].
  final TextStyle? divisionStyle;

  /// סגנון השנה לבריאת העולם (זהב); null — אין.
  final TextStyle? dorotStyle;

  @override
  RenderReaderParagraphLines createRenderObject(BuildContext context) =>
      RenderReaderParagraphLines(
        lines,
        gutterStyle,
        qereStyle,
        divisionStyle,
        dorotStyle,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    RenderReaderParagraphLines renderObject,
  ) {
    renderObject
      ..lines = lines
      ..gutterStyle = gutterStyle
      ..qereStyle = qereStyle
      ..divisionStyle = divisionStyle
      ..dorotStyle = dorotStyle;
  }
}

/// מרחק ציוני הגליון מקצה הפסקה (בצד ההתחלה, ימין בעברית).
const double kMikraGutterGap = 10;

/// רוחב הגליון שמנגד לפרק ולפסוק (ימין): הקרי של הכתיבים.
const double kMikraQereWidth = 72;

/// השנה לבריאת העולם: בגליון השמאלי, מעבר לפרק ולפסוק ([kMikraDorotFrom] מקצה
/// הפסקה), ברוחב [kMikraDorotWidth].
const double kMikraDorotFrom = 48;
const double kMikraDorotWidth = 64;

/// השנה (או השנים) לבריאת העולם: כל שנה בשורה, ותחת שנה שהספר מביא בה דעות —
/// מקורה בסוגריים, באותיות קטנות; בראש פרק שבתוך קטע — מעומעם.
TextSpan mikraDorotSpan(MikraDorotLabel label, TextStyle style) {
  final color = style.color;
  final base = label.start || color == null
      ? style
      : style.copyWith(color: color.withValues(alpha: color.a * 0.62));
  final source = base.copyWith(
    fontSize: (base.fontSize ?? 10) * 0.82,
    fontWeight: FontWeight.w400,
  );
  final items = label.items;
  return TextSpan(
    style: base,
    children: [
      for (final (i, item) in items.indexed) ...[
        if (i > 0) const TextSpan(text: '\n'),
        TextSpan(text: item.year),
        if (item.source != null)
          TextSpan(text: '\n(${item.source})', style: source),
      ],
    ],
  );
}

class RenderReaderParagraphLines extends RenderProxyBox {
  RenderReaderParagraphLines(
    this._lines, [
    this._gutterStyle,
    this._qereStyle,
    this._divisionStyle,
    this._dorotStyle,
  ]);

  TextStyle? _dorotStyle;
  set dorotStyle(TextStyle? value) {
    if (value == _dorotStyle) return;
    _dorotStyle = value;
    markNeedsPaint();
  }

  TextStyle? _qereStyle;
  set qereStyle(TextStyle? value) {
    if (value == _qereStyle) return;
    _qereStyle = value;
    markNeedsPaint();
  }

  TextStyle? _divisionStyle;
  set divisionStyle(TextStyle? value) {
    if (value == _divisionStyle) return;
    _divisionStyle = value;
    markNeedsPaint();
  }

  TextStyle? _gutterStyle;
  set gutterStyle(TextStyle? value) {
    if (value == _gutterStyle) return;
    _gutterStyle = value;
    markNeedsPaint();
  }

  List<ReaderParagraphLineData> _lines;
  List<ReaderParagraphLineData> get lines => _lines;
  set lines(List<ReaderParagraphLineData> value) {
    if (listEquals(value, _lines)) return;
    _lines = value;
    _linePositions = null;
    _rects.clear();
    markNeedsPaint();
  }

  RenderParagraph? _paragraph;
  Map<int, int>? _linePositions;
  final Map<int, List<Rect>> _rects = {};

  @override
  void performLayout() {
    super.performLayout();
    _paragraph = null;
    _rects.clear();
  }

  RenderParagraph? get paragraph {
    final cached = _paragraph;
    if (cached != null && cached.attached) return cached;
    RenderParagraph? found;
    void visit(RenderObject object) {
      if (found != null) return;
      if (object is RenderParagraph) {
        found = object;
        return;
      }
      object.visitChildren(visit);
    }

    final child = this.child;
    if (child != null) visit(child);
    return _paragraph = found;
  }

  Map<int, int> _indexLinePositions() {
    final positions = <int, int>{};
    for (var i = 0; i < _lines.length; i++) {
      positions.putIfAbsent(_lines[i].lineIndex, () => i);
    }
    return positions;
  }

  int? _positionOfLine(int lineIndex) {
    // בפסקאות קצרות סריקה חוסכת הקצאת מפה.
    if (_lines.length <= 8) {
      for (var i = 0; i < _lines.length; i++) {
        if (_lines[i].lineIndex == lineIndex) return i;
      }
      return null;
    }
    return (_linePositions ??= _indexLinePositions())[lineIndex];
  }

  TextRange? rangeForLine(int lineIndex) {
    final position = _positionOfLine(lineIndex);
    return position == null ? null : _lines[position].range;
  }

  /// מלבני השורה בגובה שורת התצוגה המלא, במרחב של הפסקה. מקטעים מופרדים
  /// (טקסט דו-כיווני) נשארים נפרדים, כדי לא לכסות את טקסט השורה השכנה.
  List<Rect> lineRects(int lineIndex) {
    final cached = _rects[lineIndex];
    if (cached != null) return cached;
    final range = rangeForLine(lineIndex);
    final paragraph = this.paragraph;
    if (range == null ||
        paragraph == null ||
        !paragraph.hasSize ||
        range.isCollapsed) {
      return const [];
    }
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: range.start, extentOffset: range.end),
      boxHeightStyle: ui.BoxHeightStyle.max,
    );
    final rows = <Rect>[];
    for (final box in boxes) {
      final rect = box.toRect();
      final row = rows.indexWhere(
        (r) =>
            (r.top - rect.top).abs() < 0.5 &&
            (r.bottom - rect.bottom).abs() < 0.5 &&
            rect.left <= r.right + 0.5 &&
            rect.right >= r.left - 0.5,
      );
      if (row < 0) {
        rows.add(rect);
      } else {
        rows[row] = rows[row].expandToInclude(rect);
      }
    }
    final transform = paragraph.getTransformTo(this);
    final result = [
      for (final rect in rows) MatrixUtils.transformRect(transform, rect),
    ];
    _rects[lineIndex] = result;
    return result;
  }

  /// הטווח האנכי של [lineIndex] במרחב של הפסקה הזו; לשורה ריקה — שורת הסמן.
  ({double top, double bottom})? lineExtent(int lineIndex) {
    final rects = lineRects(lineIndex);
    if (rects.isEmpty) {
      final range = rangeForLine(lineIndex);
      final paragraph = this.paragraph;
      if (range == null || paragraph == null || !paragraph.hasSize) {
        return null;
      }
      final position = TextPosition(offset: range.start);
      final caret = paragraph.getOffsetForCaret(position, Rect.zero);
      final height = paragraph.getFullHeightForCaret(position);
      final rect = MatrixUtils.transformRect(
        paragraph.getTransformTo(this),
        Rect.fromLTWH(caret.dx, caret.dy, 1, height),
      );
      return (top: rect.top, bottom: rect.bottom);
    }
    var top = rects.first.top;
    var bottom = rects.first.bottom;
    for (final rect in rects.skip(1)) {
      if (rect.top < top) top = rect.top;
      if (rect.bottom > bottom) bottom = rect.bottom;
    }
    return (top: top, bottom: bottom);
  }

  /// כמו [lineExtent], אך נגמר בתחילת השורה הבאה בפסקה: שורת תצוגה משותפת
  /// שייכת לשורה שמתחילה בה, כך שהשורות מחלקות את הגובה בלי חפיפה.
  ({double top, double bottom})? flowExtent(int lineIndex) {
    final extent = lineExtent(lineIndex);
    if (extent == null) return null;
    final at = _positionOfLine(lineIndex);
    if (at == null || at + 1 >= _lines.length) return extent;
    final next = lineExtent(_lines[at + 1].lineIndex);
    if (next == null || next.top >= extent.bottom) return extent;
    return (
      top: extent.top,
      bottom: next.top < extent.top ? extent.top : next.top,
    );
  }

  /// הטווח האנכי של כל שורה נבחרת, במרחב של הפסקה הזו.
  List<({double top, double bottom})> selectedExtents() => [
    for (final line in _lines)
      if (line.selected && lineRects(line.lineIndex).isNotEmpty)
        lineExtent(line.lineIndex)!,
  ];

  /// השורה שתחת [globalPosition]; נקודה בכותרת המוזרקת שייכת לשורה שאחריה.
  ReaderLineHit? locate(Offset globalPosition) {
    final paragraph = this.paragraph;
    if (paragraph == null || !paragraph.hasSize || _lines.isEmpty) return null;
    final offset = paragraph
        .getPositionForOffset(paragraph.globalToLocal(globalPosition))
        .offset;
    var line = _lines.last;
    for (final candidate in _lines) {
      if (offset <= candidate.range.end) {
        line = candidate;
        break;
      }
    }
    final column = (offset - line.range.start)
        .clamp(0, line.range.end - line.range.start)
        .toInt();
    return ReaderLineHit(
      lineIndex: line.lineIndex,
      column: column,
      lineRange: line.range,
      root: this,
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final canvas = context.canvas;
    for (final line in _lines) {
      final color = line.background;
      if (color == null) continue;
      final paint = Paint()..color = color;
      for (final rect in lineRects(line.lineIndex)) {
        canvas.drawRect(rect.shift(offset), paint);
      }
    }
    super.paint(context, offset);
    _paintGutterLabels(canvas, offset);
    _paintDorot(canvas, offset);
    _paintRightGutter(canvas, offset);
    _paintNekudot(canvas, offset);
  }

  /// מקום האות ה-[letterOffset] (א–ת) בטווח [range] של [text]; סוף הטווח אם
  /// אין בו כל כך הרבה אותיות.
  static int _offsetOfLetter(String text, TextRange range, int letterOffset) {
    final end = math.min(range.end, text.length);
    var letters = 0;
    for (var pos = range.start; pos < end; pos++) {
      final c = text.codeUnitAt(pos);
      if (c >= 0x05D0 && c <= 0x05EA) {
        if (letters == letterOffset) return pos;
        letters++;
      }
    }
    return end;
  }

  /// נקוד על: מרכז כל נקודה במרחב הפסקה, ורדיוסה.
  @visibleForTesting
  List<({Offset center, double radius})> nekudotEntries() {
    final entries = <({Offset center, double radius})>[];
    final paragraph = this.paragraph;
    if (paragraph == null || !paragraph.hasSize) return entries;
    String? text;
    Matrix4? transform;
    for (final line in _lines) {
      final dots = line.nekudot;
      if (dots == null || dots.isEmpty) continue;
      text ??= paragraph.text.toPlainText(includeSemanticsLabels: false);
      transform ??= paragraph.getTransformTo(this);
      for (final dot in dots) {
        final pos = _offsetOfLetter(text, line.range, dot.letterOffset);
        if (pos >= text.length) continue;
        final boxes = paragraph.getBoxesForSelection(
          TextSelection(baseOffset: pos, extentOffset: pos + 1),
        );
        if (boxes.isEmpty) continue;
        final box = MatrixUtils.transformRect(transform, boxes.first.toRect());
        // גובה אחיד לכל השורה: יחסית לתיבת הגופן ולא לדיו של האות.
        final radius = box.height * 0.055;
        final y = dot.above
            ? box.top + box.height * 0.1
            : box.bottom - box.height * 0.04;
        entries.add((center: Offset(box.center.dx, y), radius: radius));
      }
    }
    return entries;
  }

  void _paintNekudot(Canvas canvas, Offset offset) {
    final entries = nekudotEntries();
    if (entries.isEmpty) return;
    final color = _textColor(paragraph?.text) ?? const Color(0xFF000000);
    final paint = Paint()..color = color;
    for (final entry in entries) {
      canvas.drawCircle(entry.center + offset, entry.radius, paint);
    }
  }

  /// צבע הטקסט הראשון שיש לו צבע בפסקה — לנקודות.
  static Color? _textColor(InlineSpan? span) {
    if (span == null) return null;
    final own = span.style?.color;
    if (own != null) return own;
    if (span is TextSpan) {
      for (final child in span.children ?? const <InlineSpan>[]) {
        final color = _textColor(child);
        if (color != null) return color;
      }
    }
    return null;
  }

  /// הקרי בגליון שמנגד (ימין): לכל כתיב — שורת התצוגה שבה הוא, לפי מספר
  /// האותיות שלפניו בשורה (שאינו תלוי בהסרת ניקוד, טעמים ופיסוק).
  @visibleForTesting
  List<({double top, double bottom, MikraQere qere})> qereEntries() {
    final entries = <({double top, double bottom, MikraQere qere})>[];
    final paragraph = this.paragraph;
    if (paragraph == null || !paragraph.hasSize) return entries;
    String? text;
    Matrix4? transform;
    for (final line in _lines) {
      final list = line.qere;
      if (list == null || list.isEmpty) continue;
      text ??= paragraph.text.toPlainText(includeSemanticsLabels: false);
      transform ??= paragraph.getTransformTo(this);
      for (final qere in list) {
        final pos = _offsetOfLetter(text, line.range, qere.letterOffset);
        final position = TextPosition(offset: pos);
        final caret = paragraph.getOffsetForCaret(position, Rect.zero);
        final height = paragraph.getFullHeightForCaret(position);
        final rect = MatrixUtils.transformRect(
          transform,
          Rect.fromLTWH(caret.dx, caret.dy, 1, height),
        );
        entries.add((top: rect.top, bottom: rect.bottom, qere: qere));
      }
    }
    return entries;
  }

  /// הקרי במקביל לשורה שבה הכתיב: כמה קריים באותה שורה — ערימה מאוזנת סביב
  /// מרכז השורה (הראשון מעט מעליה והאחרון מעט מתחתיה), בלי מספרים. ציון
  /// שתפוס כבר בגליון ([taken] — פרשה ועלייה) אינו מכוסה: הקרי יורד מתחתיו.
  List<({TextPainter painter, double top})> _layoutQere(
    List<({double top, double bottom})> taken,
  ) {
    final style = _qereStyle;
    final out = <({TextPainter painter, double top})>[];
    if (style == null || !hasSize) return out;
    final entries = qereEntries();
    if (entries.isEmpty) return out;
    final noteStyle = style.copyWith(
      fontSize: (style.fontSize ?? 12) * 0.8,
      color: style.color?.withValues(alpha: (style.color!.a * 0.75)),
    );
    const maxWidth = kMikraQereWidth - kMikraGutterGap;
    var lastBottom = double.negativeInfinity;
    var i = 0;
    while (i < entries.length) {
      var j = i + 1;
      while (j < entries.length &&
          (entries[j].top - entries[i].top).abs() < 1) {
        j++;
      }
      final painters = [
        for (final entry in entries.sublist(i, j))
          TextPainter(
            text: TextSpan(
              style: style,
              children: [
                if (entry.qere.qere != null) TextSpan(text: entry.qere.qere),
                if (entry.qere.qere != null && entry.qere.note != null)
                  const TextSpan(text: '\n'),
                if (entry.qere.note != null)
                  TextSpan(text: entry.qere.note, style: noteStyle),
              ],
            ),
            textDirection: TextDirection.rtl,
          )..layout(maxWidth: maxWidth),
      ];
      final total = painters.fold<double>(0, (sum, p) => sum + p.height);
      final center = (entries[i].top + entries[i].bottom) / 2;
      var top = math.max(center - total / 2, lastBottom);
      // מתחת לכל ציון תפוס שהערימה הייתה נוגעת בו.
      var moved = true;
      while (moved) {
        moved = false;
        for (final box in taken) {
          if (top < box.bottom && top + total > box.top) {
            top = box.bottom;
            moved = true;
          }
        }
      }
      for (final painter in painters) {
        out.add((painter: painter, top: top));
        top += painter.height;
      }
      lastBottom = top;
      i = j;
    }
    return out;
  }

  /// פרשה (מודגשת) ועלייה (דקה) בגובה השורה שבה הן מתחילות; שני ציונים
  /// סמוכים — השני יורד מתחת לראשון.
  List<({TextPainter painter, double top})> _layoutDivisions() {
    final style = _divisionStyle;
    final out = <({TextPainter painter, double top})>[];
    if (style == null || !hasSize) return out;
    var lastBottom = double.negativeInfinity;
    for (final entry in divisionEntries()) {
      final label = entry.label;
      final painter = TextPainter(
        text: TextSpan(
          style: style,
          children: [
            if (label.parasha != null)
              TextSpan(
                text: label.parasha,
                style: style.copyWith(fontWeight: FontWeight.w800),
              ),
            TextSpan(
              text: label.parasha != null ? '\n${label.aliyah}' : label.aliyah,
              style: style.copyWith(fontWeight: FontWeight.w300),
            ),
          ],
        ),
        textDirection: TextDirection.rtl,
      )..layout();
      final top = entry.top < lastBottom ? lastBottom : entry.top;
      out.add((painter: painter, top: top));
      lastBottom = top + painter.height;
    }
    return out;
  }

  /// הגליון הימני כולו (פרשה ועלייה, ואחריהן הקרי), כפי שהוא מצויר.
  List<({TextPainter painter, double top})> _layoutRightGutter() {
    final divisions = _layoutDivisions();
    return [
      ...divisions,
      ..._layoutQere([
        for (final d in divisions)
          (top: d.top, bottom: d.top + d.painter.height),
      ]),
    ];
  }

  /// התיבות שבגליון הימני — לבדיקה שאין שתיים חופפות.
  @visibleForTesting
  List<({double top, double bottom})> rightGutterBoxes() {
    final boxes = <({double top, double bottom})>[];
    for (final item in _layoutRightGutter()) {
      boxes.add((top: item.top, bottom: item.top + item.painter.height));
      item.painter.dispose();
    }
    return boxes;
  }

  void _paintRightGutter(Canvas canvas, Offset offset) {
    for (final item in _layoutRightGutter()) {
      item.painter.paint(
        canvas,
        offset + Offset(size.width + kMikraGutterGap, item.top),
      );
      item.painter.dispose();
    }
  }

  /// ציוני פרק ופסוק בגליון: ציון אחד לכל שורת תצוגה — כשכמה פסוקים מתחילים
  /// בשורה אחת, מוצג הטווח שלהם (הפרק מודגש, הפסוק דק).
  @visibleForTesting
  List<({double top, MikraGutterLabel first, MikraGutterLabel last})>
  gutterEntries() {
    final entries =
        <({double top, MikraGutterLabel first, MikraGutterLabel last})>[];
    for (final line in _lines) {
      final label = line.gutter;
      if (label == null) continue;
      final extent = lineExtent(line.lineIndex);
      if (extent == null) continue;
      final last = entries.isEmpty ? null : entries.last;
      if (last != null && (last.top - extent.top).abs() < 1) {
        entries[entries.length - 1] = (
          top: last.top,
          first: last.first,
          last: label,
        );
      } else {
        entries.add((top: extent.top, first: label, last: label));
      }
    }
    return entries;
  }

  void _paintGutterLabels(Canvas canvas, Offset offset) {
    final style = _gutterStyle;
    if (style == null || !hasSize) return;
    for (final entry in gutterEntries()) {
      final spans = <InlineSpan>[];
      final chapter = entry.first.chapter;
      if (chapter != null) {
        spans.add(
          TextSpan(
            text: chapter,
            style: style.copyWith(fontWeight: FontWeight.w800),
          ),
        );
        spans.add(TextSpan(text: ':', style: style));
      }
      spans.add(
        TextSpan(
          text: entry.first.verse,
          style: style.copyWith(fontWeight: FontWeight.w300),
        ),
      );
      if (entry.first != entry.last) {
        final lastChapter = entry.last.chapter;
        spans.add(
          TextSpan(
            text: lastChapter == null
                ? '־${entry.last.verse}'
                : '־$lastChapter:${entry.last.verse}',
            style: style.copyWith(fontWeight: FontWeight.w300),
          ),
        );
      }
      final painter = TextPainter(
        text: TextSpan(children: spans, style: style),
        textDirection: TextDirection.rtl,
      )..layout();
      // פרק ופסוק בשמאל הפסקה, בצד שלא של הפרשות והעליות.
      painter.paint(
        canvas,
        offset + Offset(-kMikraGutterGap - painter.width, entry.top),
      );
      painter.dispose();
    }
  }

  /// השנה לבריאת העולם בכל שורה שיש לה, בגובה השורה.
  @visibleForTesting
  List<({double top, MikraDorotLabel label})> dorotEntries() {
    final entries = <({double top, MikraDorotLabel label})>[];
    for (final line in _lines) {
      final label = line.dorot;
      if (label == null) continue;
      final extent = lineExtent(line.lineIndex);
      if (extent == null) continue;
      entries.add((top: extent.top, label: label));
    }
    return entries;
  }

  /// השנה באותיות זהב, משמאל לפרק ולפסוק; בראש פרק שבתוך קטע — מעומעמת.
  /// שתי שנים סמוכות — השנייה יורדת מתחת לראשונה.
  void _paintDorot(Canvas canvas, Offset offset) {
    final style = _dorotStyle;
    if (style == null || !hasSize) return;
    var lastBottom = double.negativeInfinity;
    for (final entry in dorotEntries()) {
      final painter = TextPainter(
        text: mikraDorotSpan(entry.label, style),
        textDirection: TextDirection.rtl,
        textAlign: TextAlign.left,
      )..layout(maxWidth: kMikraDorotWidth - kMikraGutterGap);
      final top = math.max(entry.top, lastBottom);
      painter.paint(
        canvas,
        offset + Offset(-kMikraDorotFrom - painter.width, top),
      );
      lastBottom = top + painter.height;
      painter.dispose();
    }
  }

  /// פרשה (מודגשת) ועלייה (דקה) בימין הפסקה, בגובה השורה שבה הן מתחילות.
  @visibleForTesting
  List<({double top, MikraDivisionLabel label})> divisionEntries() {
    final entries = <({double top, MikraDivisionLabel label})>[];
    for (final line in _lines) {
      final label = line.division;
      if (label == null) continue;
      final extent = lineExtent(line.lineIndex);
      if (extent == null) continue;
      entries.add((top: extent.top, label: label));
    }
    return entries;
  }
}

/// שורת מקור שמוצגת כבלוק נפרד בתוך פריט (שורה מיושרת, טבלה וכו').
class ReaderLineBlock extends SingleChildRenderObjectWidget {
  const ReaderLineBlock({
    super.key,
    required this.lineIndex,
    this.selected = false,
    required super.child,
  });

  final int lineIndex;
  final bool selected;

  @override
  RenderReaderLineBlock createRenderObject(BuildContext context) =>
      RenderReaderLineBlock(lineIndex: lineIndex, selected: selected);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderReaderLineBlock renderObject,
  ) {
    renderObject
      ..lineIndex = lineIndex
      ..selected = selected;
  }
}

class RenderReaderLineBlock extends RenderProxyBox {
  RenderReaderLineBlock({required this.lineIndex, required this._selected});

  int lineIndex;

  bool _selected;
  bool get selected => _selected;
  set selected(bool value) {
    if (value == _selected) return;
    _selected = value;
    markNeedsPaint();
  }
}

/// סמן הבחירה שבשוליים לפריט של כמה שורות: נמתח רק לאורך השורות הנבחרות.
class ReaderLineGutter extends SingleChildRenderObjectWidget {
  const ReaderLineGutter({
    super.key,
    required this.color,
    required this.selectedLines,
    required this.gutter,
    required super.child,
  });

  final Color color;

  /// משמש לזיהוי שינוי בבחירה; הציור עצמו נקרא מהשורות שבתת-העץ.
  final Set<int> selectedLines;

  /// רוחב השוליים הפנויים מימין לרכיב, שבהם מצויר הסמן.
  final double gutter;

  @override
  RenderReaderLineGutter createRenderObject(BuildContext context) =>
      RenderReaderLineGutter(
        color: color,
        selectedLines: selectedLines,
        gutter: gutter,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    RenderReaderLineGutter renderObject,
  ) {
    renderObject
      ..color = color
      ..selectedLines = selectedLines
      ..gutter = gutter;
  }
}

class RenderReaderLineGutter extends RenderProxyBox {
  RenderReaderLineGutter({
    required this._color,
    required this._selectedLines,
    required this._gutter,
  });

  Color _color;
  set color(Color value) {
    if (value == _color) return;
    _color = value;
    markNeedsPaint();
  }

  Set<int> _selectedLines;
  set selectedLines(Set<int> value) {
    if (setEquals(value, _selectedLines)) return;
    _selectedLines = value;
    markNeedsPaint();
  }

  double _gutter;
  set gutter(double value) {
    if (value == _gutter) return;
    _gutter = value;
    markNeedsPaint();
  }

  /// מלבני הסמן במרחב של הרכיב הזה.
  @visibleForTesting
  List<Rect> barRects() {
    final rects = <Rect>[];
    final child = this.child;
    if (_selectedLines.isEmpty || child == null || !hasSize) return rects;
    void add(double top, double bottom) {
      rects.add(selectionBarRect(size.width, _gutter, top, bottom));
    }

    void visit(RenderObject object) {
      if (object is RenderReaderParagraphLines) {
        if (!object.hasSize) return;
        final transform = object.getTransformTo(this);
        for (final extent in object.selectedExtents()) {
          final rect = MatrixUtils.transformRect(
            transform,
            Rect.fromLTRB(0, extent.top, 1, extent.bottom),
          );
          add(rect.top, rect.bottom);
        }
        return;
      }
      if (object is RenderReaderLineBlock) {
        if (object.selected && object.hasSize) {
          final rect = MatrixUtils.transformRect(
            object.getTransformTo(this),
            Offset.zero & object.size,
          );
          add(rect.top, rect.bottom);
        }
        return;
      }
      object.visitChildren(visit);
    }

    visit(child);
    return rects;
  }

  void _paintBars(PaintingContext context, Offset offset) {
    final paint = Paint()..color = _color;
    for (final rect in mergeSelectionBars(barRects())) {
      context.canvas.drawRRect(selectionBarShape(rect.shift(offset)), paint);
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    _paintBars(context, offset);
  }
}

/// פריטי הקריאה הבנויים, למדידת שורות ולעיגון בזמן שינוי פריסה.
class ReaderItemBoxes {
  final Map<int, RenderReaderItemBox> _boxes = {};

  RenderBox? boxForItem(int item) {
    final box = _boxes[item];
    return box != null && box.attached && box.hasSize ? box : null;
  }

  /// גבולות [line] בפריט [item] כחלק מגובהו; null כשהפריט או השורה לא בנויים.
  ({double top, double bottom})? lineExtent(int item, int line) {
    final box = _boxes[item];
    if (box == null || !box.attached || !box.hasSize) return null;
    final height = box.size.height;
    if (height <= 0) return null;
    final rect = _lineRect(box, line);
    if (rect == null) return null;
    return (top: rect.top / height, bottom: rect.bottom / height);
  }

  static Rect? _lineRect(RenderBox box, int line) {
    Rect? found;
    void visit(RenderObject object) {
      if (found != null) return;
      if (object is RenderReaderParagraphLines) {
        if (object.hasSize && object.rangeForLine(line) != null) {
          final extent = object.flowExtent(line);
          if (extent != null) {
            found = MatrixUtils.transformRect(
              object.getTransformTo(box),
              Rect.fromLTRB(0, extent.top, 1, extent.bottom),
            );
          }
        }
        return;
      }
      if (object is RenderReaderLineBlock) {
        if (object.lineIndex == line && object.hasSize) {
          found = MatrixUtils.transformRect(
            object.getTransformTo(box),
            Offset.zero & object.size,
          );
        }
        return;
      }
      object.visitChildren(visit);
    }

    visit(box);
    return found;
  }
}

/// עוטף פריט ברשימת הקורא — חייב להיות שורש הפריט, כי הגבולות
/// נמדדים ביחס לגובה הפריט שהרשימה מדווחת.
class ReaderItemBox extends SingleChildRenderObjectWidget {
  const ReaderItemBox({
    super.key,
    required this.item,
    required this.boxes,
    this.onUnmount,
    required super.child,
  });

  final int item;
  final ReaderItemBoxes boxes;
  final VoidCallback? onUnmount;

  @override
  RenderReaderItemBox createRenderObject(BuildContext context) =>
      RenderReaderItemBox(item: item, boxes: boxes);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderReaderItemBox renderObject,
  ) {
    renderObject.update(item: item, boxes: boxes);
  }

  @override
  void didUnmountRenderObject(RenderReaderItemBox renderObject) {
    onUnmount?.call();
  }
}

/// רושם רק פריטים בנויים; הרישום מוסר כשהפריט יוצא מהעץ.
Widget wrapReaderItem({
  required int item,
  required ReadingLayout layout,
  required ReaderItemBoxes boxes,
  required Widget child,
}) => ReaderItemBox(item: item, boxes: boxes, child: child);

class RenderReaderItemBox extends RenderProxyBox {
  RenderReaderItemBox({required this._item, required this._boxes});

  int _item;
  ReaderItemBoxes _boxes;

  void update({required int item, required ReaderItemBoxes boxes}) {
    if (item == _item && identical(boxes, _boxes)) return;
    _unregister();
    _item = item;
    _boxes = boxes;
    if (attached) _boxes._boxes[_item] = this;
  }

  void _unregister() {
    if (identical(_boxes._boxes[_item], this)) _boxes._boxes.remove(_item);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _boxes._boxes[_item] = this;
  }

  @override
  void detach() {
    _unregister();
    super.detach();
  }
}

/// שורת המקור שתחת [globalPosition] בתת-העץ של [root], או null כשהנקודה
/// אינה בגובה של פסקה ממוזגת או של בלוק שורה (כרטיס מפרשים, כותרת, רווח).
ReaderLineHit? readerLineAt(RenderObject root, Offset globalPosition) {
  RenderBox? hit;
  void visit(RenderObject object) {
    if (hit != null) return;
    if (object is RenderReaderParagraphLines ||
        object is RenderReaderLineBlock) {
      final box = object as RenderBox;
      if (!box.attached || !box.hasSize) return;
      final dy = box.globalToLocal(globalPosition).dy;
      if (dy >= 0 && dy <= box.size.height) hit = box;
      return;
    }
    object.visitChildren(visit);
  }

  visit(root);
  final box = hit;
  if (box is RenderReaderParagraphLines) return box.locate(globalPosition);
  if (box is RenderReaderLineBlock) {
    return ReaderLineHit(
      lineIndex: box.lineIndex,
      column: renderedTextOffsetAtPosition(
        root: box,
        globalPosition: globalPosition,
      ),
      root: box,
    );
  }
  return null;
}
