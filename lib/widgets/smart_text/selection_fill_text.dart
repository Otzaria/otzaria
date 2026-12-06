/// הדגשת בחירה שממלאת את גובה השורה, בלי פס לא-צבוע בין שורה לשורה.
/// `BoxHeightStyle.max` מחליף את גובה הגליף בגובה שורת התצוגה המלאה.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart' show Theme;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/theme/app_surfaces.dart';

// Flutter 3.50 מצייר מקף רך גם כשהשורה נשברת ברווח שאחריו (#195210).
const _readerHyphens = ui.Hyphens.hidden;

/// `RichText` שתיבות הבחירה בו נמדדות בגובה שורת התצוגה המלאה.
class SelectionFillRichText extends RichText {
  SelectionFillRichText({
    super.key,
    required super.text,
    super.textAlign,
    super.textDirection,
    super.softWrap,
    super.overflow,
    super.textScaler,
    super.maxLines,
    super.locale,
    super.strutStyle,
    super.textWidthBasis,
    super.textHeightBehavior,
    super.hyphens,
    super.selectionRegistrar,
    super.selectionColor,
  });

  @override
  RenderParagraph createRenderObject(BuildContext context) {
    final renderObject = _RenderSelectionFillParagraph(
      text,
      textAlign: textAlign,
      textDirection: textDirection ?? Directionality.of(context),
      softWrap: softWrap,
      overflow: overflow,
      textScaler: textScaler,
      maxLines: maxLines,
      strutStyle: strutStyle,
      textWidthBasis: textWidthBasis,
      textHeightBehavior: textHeightBehavior,
      locale: locale ?? Localizations.maybeLocaleOf(context),
      selectionColor: selectionColor,
      devicePixelRatio:
          MediaQuery.maybeDevicePixelRatioOf(context) ??
          View.maybeOf(context)?.devicePixelRatio ??
          1.0,
    );
    // RichText קובע את רשם הפסקה מתוך ההקשר, גם כשיש WidgetSpan.
    updateRenderObject(context, renderObject);
    return renderObject;
  }

  @override
  void updateRenderObject(BuildContext context, RenderParagraph renderObject) {
    super.updateRenderObject(context, renderObject);
    (renderObject as _RenderSelectionFillParagraph).markBackground =
        AppSurfaces.permanentMark(Theme.of(context).colorScheme);
  }
}

/// `Text.rich` שהדגשת הבחירה בו ממלאת את גובה השורה.
///
/// יורש מ-`Text` כדי שהעץ יכיל `Text` (אחרת `find.text` בטסטים לא מוצא כלום),
/// ודורס את `build` בלבד: הספאנים כאן טקסט טהור, ולכן המיכל של `Text` מיותר.
class SelectionFillText extends Text {
  const SelectionFillText.rich(
    super.textSpan, {
    super.key,
    super.style,
    super.strutStyle,
    super.textAlign,
  }) : super.rich(hyphens: _readerHyphens);

  @override
  Widget build(BuildContext context) {
    final registrar = SelectionContainer.maybeOf(context);
    if (registrar == null) {
      return super.build(context);
    }

    final defaultTextStyle = DefaultTextStyle.of(context);
    final selectionStyle = DefaultSelectionStyle.of(context);
    TextStyle? effectiveStyle = style;
    if (style == null || style!.inherit) {
      effectiveStyle = defaultTextStyle.style.merge(style);
    }
    if (MediaQuery.boldTextOf(context)) {
      effectiveStyle = effectiveStyle!.merge(
        const TextStyle(fontWeight: FontWeight.bold),
      );
    }
    final lineHeightScaleFactor =
        MediaQuery.maybeLineHeightScaleFactorOverrideOf(context);
    final text = _withTextSpacingOverrides(
      TextSpan(style: effectiveStyle, children: [textSpan!]),
      lineHeightScaleFactor: lineHeightScaleFactor,
      letterSpacing: MediaQuery.maybeLetterSpacingOverrideOf(context),
      wordSpacing: MediaQuery.maybeWordSpacingOverrideOf(context),
    );
    return MouseRegion(
      cursor: selectionStyle.mouseCursor ?? SystemMouseCursors.text,
      child: SelectionFillRichText(
        text: text,
        textAlign: textAlign ?? defaultTextStyle.textAlign ?? TextAlign.start,
        softWrap: defaultTextStyle.softWrap,
        overflow: effectiveStyle?.overflow ?? defaultTextStyle.overflow,
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: defaultTextStyle.maxLines,
        strutStyle: strutStyle?.merge(
          StrutStyle(height: lineHeightScaleFactor),
        ),
        textWidthBasis: defaultTextStyle.textWidthBasis,
        textHeightBehavior:
            defaultTextStyle.textHeightBehavior ??
            DefaultTextHeightBehavior.maybeOf(context),
        hyphens: _readerHyphens,
        selectionRegistrar: registrar,
        selectionColor:
            selectionStyle.selectionColor ?? DefaultSelectionStyle.defaultColor,
      ),
    );
  }
}

TextSpan _withTextSpacingOverrides(
  TextSpan span, {
  required double? lineHeightScaleFactor,
  required double? letterSpacing,
  required double? wordSpacing,
}) {
  if (lineHeightScaleFactor == null &&
      letterSpacing == null &&
      wordSpacing == null) {
    return span;
  }
  final override = TextStyle(
    height: lineHeightScaleFactor,
    letterSpacing: letterSpacing,
    wordSpacing: wordSpacing,
  );
  TextSpan apply(TextSpan current) => TextSpan(
    text: current.text,
    children: current.children?.map((child) {
      return child is TextSpan && child.runtimeType == TextSpan
          ? apply(child)
          : child;
    }).toList(),
    style: current.style?.merge(override) ?? override,
    recognizer: current.recognizer,
    mouseCursor: current.mouseCursor,
    onEnter: current.onEnter,
    onExit: current.onExit,
    semanticsLabel: current.semanticsLabel,
    semanticsIdentifier: current.semanticsIdentifier,
    locale: current.locale,
    spellOut: current.spellOut,
  );
  return apply(span);
}

/// מחזיר את [built] כשה-`RichText` שבשורשו נבנה מחדש עם [strutStyle] ועם מילוי
/// גובה השורה לבחירה. מבנה לא מוכר חוזר כפי שהוא.
Widget withSelectionFillRichText(Widget built, {StrutStyle? strutStyle}) {
  if (built is RichText) {
    return _rebuild(built, strutStyle);
  }
  if (built is MouseRegion && built.child is RichText) {
    return MouseRegion(
      onEnter: built.onEnter,
      onExit: built.onExit,
      onHover: built.onHover,
      cursor: built.cursor,
      opaque: built.opaque,
      hitTestBehavior: built.hitTestBehavior,
      child: _rebuild(built.child! as RichText, strutStyle),
    );
  }
  return built;
}

/// בלי `selectionRegistrar` נשאר `RichText` רגיל, עם אותן הגדרות ציור.
RichText _rebuild(RichText source, StrutStyle? strutStyle) {
  final selectable = source.selectionRegistrar != null;
  if (!selectable &&
      source.hyphens == _readerHyphens &&
      (strutStyle == null || strutStyle == source.strutStyle)) {
    return source;
  }
  final construct = selectable ? SelectionFillRichText.new : RichText.new;
  return construct(
    key: source.key,
    text: source.text,
    textAlign: source.textAlign,
    textDirection: source.textDirection,
    softWrap: source.softWrap,
    overflow: source.overflow,
    textScaler: source.textScaler,
    maxLines: source.maxLines,
    locale: source.locale,
    strutStyle: strutStyle ?? source.strutStyle,
    textWidthBasis: source.textWidthBasis,
    textHeightBehavior: source.textHeightBehavior,
    hyphens: _readerHyphens,
    selectionRegistrar: source.selectionRegistrar,
    selectionColor: source.selectionColor,
  );
}

class _RenderSelectionFillParagraph extends RenderParagraph {
  _RenderSelectionFillParagraph(
    super.text, {
    super.textAlign,
    required super.textDirection,
    super.softWrap,
    super.overflow,
    super.textScaler,
    super.maxLines,
    super.locale,
    super.strutStyle,
    super.textWidthBasis,
    super.textHeightBehavior,
    super.selectionColor,
    super.devicePixelRatio,
  });

  /// הבחירה ממיינת את הנרשמים לפי מיקומם, ופסקה שלא נפרסה (פריט רשימה שמור
  /// מחוץ לתצוגה) מפילה את המיון — לכן נרשמים לבחירה רק אחרי הפריסה הראשונה.
  SelectionRegistrar? _pendingRegistrar;

  @override
  SelectionRegistrar? get registrar =>
      hasSize ? super.registrar : _pendingRegistrar;

  @override
  set registrar(SelectionRegistrar? value) {
    if (hasSize) {
      super.registrar = value;
    } else {
      _pendingRegistrar = value;
    }
  }

  @override
  void performLayout() {
    super.performLayout();
    _hardBreakShifts = null;
    final pending = _pendingRegistrar;
    if (pending != null) {
      _pendingRegistrar = null;
      super.registrar = pending;
    }
  }

  /// הבחירות שהפריימוורק צייר בקריאה הנוכחית ל-[paint]; null מחוץ לה.
  List<TextSelection>? _paintedSelections;

  /// רקע הדגשת הטקסט מקישור ([AppSurfaces.permanentMark]).
  Color? _markBackground;
  set markBackground(Color? value) {
    if (value == _markBackground) return;
    _markBackground = value;
    _backgrounds = null;
    markNeedsPaint();
  }

  ({InlineSpan text, List<TextRange> ranges})? _backgrounds;

  List<TextRange> get _backgroundRanges {
    final mark = _markBackground;
    if (mark == null) return const [];
    final cached = _backgrounds;
    if (cached != null && identical(cached.text, text)) return cached.ranges;
    final ranges = _spanBackgroundRanges(text, mark);
    _backgrounds = (text: text, ranges: ranges);
    return ranges;
  }

  /// RenderParagraph מצייר את הבחירה לפני הטקסט, ורקע של ספאן מצויר עם
  /// הטקסט ומכסה אותה. בהדגשת טקסט מקישור (#6756) הבחירה מצוירת לכן רק אחרי
  /// הטקסט — מעל הרקע, כמו מעל הדגשת סעיף שלם. רקע התוצאה הנוכחית בחיפוש
  /// נשאר מעל הבחירה, כדי לשמור על ניגודיות הטקסט שלה (#2198).
  @override
  void paint(PaintingContext context, Offset offset) {
    final color = selectionColor;
    if (color == null || _backgroundRanges.isEmpty) {
      return super.paint(context, offset);
    }
    final painted = _paintedSelections = [];
    try {
      super.paint(context, offset);
    } finally {
      _paintedSelections = null;
    }
    final selectionPaint = Paint()..color = color;
    for (final selection in painted) {
      for (final part in _backgroundParts(selection, inside: true)) {
        for (final box in getBoxesForSelection(part)) {
          context.canvas.drawRect(box.toRect().shift(offset), selectionPaint);
        }
      }
    }
  }

  /// חלקי [selection] שבתוך רקעי הספאנים ([inside]) או מחוצה להם.
  List<TextSelection> _backgroundParts(
    TextSelection selection, {
    required bool inside,
  }) {
    final parts = <TextSelection>[];
    var position = selection.start;
    void add(int start, int end) {
      if (start < end) {
        parts.add(TextSelection(baseOffset: start, extentOffset: end));
      }
    }

    for (final range in _backgroundRanges) {
      final start = math.max(range.start, selection.start);
      final end = math.min(range.end, selection.end);
      if (start >= end) continue;
      inside ? add(start, end) : add(position, start);
      position = end;
    }
    if (!inside) add(position, selection.end);
    return parts;
  }

  /// ציור הבחירה בפריימוורק קורא לכאן בלי `boxHeightStyle`, כלומר `tight`.
  /// סגנון שהמתקשר ביקש במפורש נשאר שלו.
  @override
  List<ui.TextBox> getBoxesForSelection(
    TextSelection selection, {
    ui.BoxHeightStyle boxHeightStyle = ui.BoxHeightStyle.tight,
    ui.BoxWidthStyle boxWidthStyle = ui.BoxWidthStyle.tight,
  }) {
    // בתוך paint הקורא היחיד הוא ציור הבחירה של הפריימוורק; את החלקים שעל
    // רקע של ספאן paint מצייר אחרי הטקסט.
    final painted = _paintedSelections;
    if (painted != null) {
      painted.add(selection);
      _paintedSelections = null;
      try {
        return [
          for (final part in _backgroundParts(selection, inside: false))
            ...getBoxesForSelection(
              part,
              boxHeightStyle: boxHeightStyle,
              boxWidthStyle: boxWidthStyle,
            ),
        ];
      } finally {
        _paintedSelections = painted;
      }
    }
    final boxes = _unshiftBoxes(
      super.getBoxesForSelection(
        selection,
        boxHeightStyle: boxHeightStyle == ui.BoxHeightStyle.tight
            ? ui.BoxHeightStyle.max
            : boxHeightStyle,
        boxWidthStyle: boxWidthStyle,
      ),
    );
    if (!hasSize) return boxes;
    return [
      for (final box in boxes)
        ui.TextBox.fromLTRBD(
          math.max(0, box.left),
          box.top,
          math.min(size.width, box.right),
          box.bottom,
          box.direction,
        ),
    ];
  }

  /// בחירה מבקשת מיקום בפינת הפסקה, ובשורה שמתחילה ברצף בכיוון ההפוך זו אינה
  /// תחילת הטקסט. TODO: להסיר כש-flutter#196327 יתוקן.
  @override
  TextPosition getPositionForOffset(Offset offset) {
    if (textDirection != TextDirection.rtl) {
      return super.getPositionForOffset(offset);
    }
    if (offset.dy <= 0) return const TextPosition(offset: 0);
    if (offset.dy >= size.height) {
      return TextPosition(
        offset: text.toPlainText(includeSemanticsLabels: false).length,
        affinity: TextAffinity.upstream,
      );
    }
    final dx = _shiftAt(offset.dy)?.dx ?? 0;
    return super.getPositionForOffset(offset.translate(dx, 0));
  }

  /// הסמן נגזר מתיבת האות המתוקנת לפי ה-affinity, כמו ב-TextPainter.
  /// TODO: להסיר כש-flutter#196326 יתוקן.
  @override
  Offset getOffsetForCaret(TextPosition position, Rect caretPrototype) {
    final offset = super.getOffsetForCaret(position, caretPrototype);
    final shift = _shifts.isEmpty ? null : _shiftAt(offset.dy + 1);
    if (shift == null) return offset;
    final plain = text.toPlainText(includeSemanticsLabels: false);
    final graphemes = CharacterBoundary(plain);
    // לחלק מאות מנוקדת אין תיבה, ולכן נמדדת האות כולה.
    ui.TextBox? boxOnLine(int i) {
      if (i < 0 || i >= plain.length || plain[i] == '\n') return null;
      final box = _glyphBoxesForSelection(
        TextSelection(
          baseOffset: graphemes.getLeadingTextBoundaryAt(i)!,
          extentOffset: graphemes.getTrailingTextBoundaryAt(i)!,
        ),
      ).firstOrNull;
      final y = box?.toRect().center.dy;
      return y != null && y >= shift.top && y < shift.bottom ? box : null;
    }

    final i = position.offset;
    final upstream =
        position.affinity == TextAffinity.upstream &&
        i > 0 &&
        plain[i - 1] != '\n';
    final beforeBox = boxOnLine(i - 1);
    // מיקום באמצע אות נצמד, כמו ב-TextPainter, לאות שאחריה.
    final afterBox = boxOnLine(
      i > 0 ? graphemes.getTrailingTextBoundaryAt(i - 1) ?? i : i,
    );
    final before = beforeBox != null && (upstream || afterBox == null);
    final box = before ? beforeBox : afterBox;
    if (box == null) return offset;
    final rtl = box.direction == TextDirection.rtl;
    final edge = before == rtl ? box.left : box.right;
    final dx = rtl ? edge - caretPrototype.width : edge;
    return Offset(dx.clamp(0, size.width), offset.dy);
  }

  List<ui.TextBox> _glyphBoxesForSelection(TextSelection selection) =>
      _unshiftBoxes(super.getBoxesForSelection(selection));

  List<_LineShift>? _hardBreakShifts;

  List<_LineShift> get _shifts => _hardBreakShifts ??= _measureHardBreakShifts(
    this,
    super.getBoxesForSelection,
  );

  _LineShift? _shiftAt(double dy) => _lineShiftAt(_shifts, dy);

  List<ui.TextBox> _unshiftBoxes(List<ui.TextBox> boxes) =>
      _unshiftLineBoxes(boxes, _shifts);
}

/// טווחי הטקסט (באופסטים של הפסקה) שרקע הספאן שלהם הוא [color].
List<TextRange> _spanBackgroundRanges(InlineSpan root, Color color) {
  final ranges = <TextRange>[];
  var offset = 0;
  void visit(InlineSpan span, bool inherited) {
    final style = span.style;
    final background = style?.backgroundColor ?? style?.background?.color;
    final filled = style == null
        ? inherited
        : background != null
        ? background.toARGB32() == color.toARGB32()
        : style.inherit && inherited;
    if (span is TextSpan) {
      final length = span.text?.length ?? 0;
      if (filled && length > 0) {
        ranges.add(TextRange(start: offset, end: offset + length));
      }
      offset += length;
      for (final child in span.children ?? const <InlineSpan>[]) {
        visit(child, filled);
      }
    } else if (span is PlaceholderSpan) {
      offset += 1;
    }
  }

  visit(root, false);
  return ranges;
}

/// תיבות בגובה הגליף (`tight`) גם בפסקה שמילוי הבחירה ממפה בה `tight` ל-`max` —
/// למי שממקם ציור ביחס לאותיות עצמן ולא ביחס לשורה.
List<ui.TextBox> glyphBoxesForSelection(
  RenderParagraph paragraph,
  TextSelection selection,
) => paragraph is _RenderSelectionFillParagraph
    ? paragraph._glyphBoxesForSelection(selection)
    : _unshiftLineBoxes(
        paragraph.getBoxesForSelection(selection),
        _plainParagraphShifts(paragraph),
      );

typedef _LineShift = ({double top, double bottom, double left, double dx});

typedef _RawBoxes = List<ui.TextBox> Function(
  TextSelection selection, {
  ui.BoxHeightStyle boxHeightStyle,
});

// לפסקה רגילה אין performLayout משלנו, ולכן המטמון נבדק מול הטקסט, הגודל והיישור.
final Expando<
  ({InlineSpan text, Size size, TextAlign align, List<_LineShift> shifts})
>
_plainShiftsCache = Expando('hardBreakShifts');

List<_LineShift> _plainParagraphShifts(RenderParagraph paragraph) {
  if (paragraph.textDirection != TextDirection.rtl || !paragraph.hasSize) {
    return const [];
  }
  final cached = _plainShiftsCache[paragraph];
  if (cached != null &&
      identical(cached.text, paragraph.text) &&
      cached.size == paragraph.size &&
      cached.align == paragraph.textAlign) {
    return cached.shifts;
  }
  final shifts = _measureHardBreakShifts(
    paragraph,
    paragraph.getBoxesForSelection,
  );
  _plainShiftsCache[paragraph] = (
    text: paragraph.text,
    size: paragraph.size,
    align: paragraph.textAlign,
    shifts: shifts,
  );
  return shifts;
}

// Cluster ב-Skia מסווג רווחי ASCII, וב-Unicode משתמש ב-ICU u_isWhitespace.
final _skiaWhitespace = RegExp(
  r'[\u0009-\u000d\u0020\u1680\u2000-\u2006\u2008-\u200a\u2028\u2029\u205f\u3000]',
);

/// skparagraph מודד שורת RTL שמסתיימת ב-`\n` כאילו ל-`\n` רוחב בקצה השמאלי,
/// והתיבות בה זזות ימינה ממה שצויר. TODO: להסיר כש-flutter#196326 יתוקן.
List<_LineShift> _measureHardBreakShifts(
  RenderParagraph paragraph,
  _RawBoxes rawBoxes,
) {
  if (paragraph.textDirection != TextDirection.rtl) return const [];
  final plain = paragraph.text.toPlainText(includeSemanticsLabels: false);
  final shifts = <_LineShift>[];
  var start = 0;
  for (var i = plain.indexOf('\n'); i >= 0; i = plain.indexOf('\n', i + 1)) {
    final lineStart = start;
    start = i + 1;
    final breakBoxes = rawBoxes(
      TextSelection(baseOffset: i, extentOffset: i + 1),
      boxHeightStyle: ui.BoxHeightStyle.max,
    );
    if (i == lineStart || breakBoxes.isEmpty) continue;
    // רווח לפני השבירה כבר מתקן את מדידות Skia; רוחבו אינו הזזה של הטקסט.
    if (_skiaWhitespace.hasMatch(plain[i - 1])) continue;
    final line = breakBoxes.first;
    var left = double.infinity;
    for (final box in rawBoxes(
      TextSelection(baseOffset: lineStart, extentOffset: i),
    )) {
      if (box.bottom > line.top && box.top < line.bottom) {
        left = math.min(left, box.left);
      }
    }
    final dx = left - line.left;
    if (dx.isFinite && dx > 0.5) {
      shifts.add((top: line.top, bottom: line.bottom, left: line.left, dx: dx));
    }
  }
  return shifts;
}

_LineShift? _lineShiftAt(List<_LineShift> shifts, double dy) {
  for (final shift in shifts) {
    if (dy >= shift.top && dy < shift.bottom) return shift;
  }
  return null;
}

List<ui.TextBox> _unshiftLineBoxes(
  List<ui.TextBox> boxes,
  List<_LineShift> shifts,
) {
  if (shifts.isEmpty) return boxes;
  return [
    for (final box in boxes)
      if (_lineShiftAt(shifts, (box.top + box.bottom) / 2) case final shift?)
        ui.TextBox.fromLTRBD(
          math.max(box.left - shift.dx, shift.left),
          box.top,
          math.max(box.right - shift.dx, shift.left),
          box.bottom,
          box.direction,
        )
      else
        box,
  ];
}
