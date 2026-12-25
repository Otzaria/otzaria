/// הדגשת בחירה שממלאת את גובה השורה, בלי פס לא-צבוע בין שורה לשורה.
/// `BoxHeightStyle.max` מחליף את גובה הגליף בגובה שורת התצוגה המלאה.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart' show Theme;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/theme/app_surface_colors.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/widgets/smart_text/tur_seif_gap_fit.dart';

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
    final paragraph = renderObject as _RenderSelectionFillParagraph;
    final scheme = Theme.of(context).colorScheme;
    // הדעיכה של Flutter חלה על הרקע והטקסט יחד.
    paragraph.markColors =
        selectionRegistrar == null || overflow == TextOverflow.fade
        ? null
        : (
            background: AppSurfaces.permanentMark(scheme),
            foreground: AppSurfaces.onPermanentMark(scheme),
            reader: AppSurfaceColors.of(context).readerBackground,
          );
    super.updateRenderObject(context, renderObject);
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
  TextSpan apply(TextSpan current) => _copyTextSpan(
    current,
    current.style?.merge(override) ?? override,
    current.children?.map((child) {
      return child is TextSpan && child.runtimeType == TextSpan
          ? apply(child)
          : child;
    }).toList(),
  );
  return apply(span);
}

TextSpan _copyTextSpan(
  TextSpan span,
  TextStyle? style,
  List<InlineSpan>? children,
) => TextSpan(
  text: span.text,
  children: children,
  style: style,
  recognizer: span.recognizer,
  mouseCursor: span.mouseCursor,
  onEnter: span.onEnter,
  onExit: span.onExit,
  semanticsLabel: span.semanticsLabel,
  semanticsIdentifier: span.semanticsIdentifier,
  locale: span.locale,
  spellOut: span.spellOut,
);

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
    _fitTurSeifGaps();
    super.performLayout();
    _hardBreakShifts = null;
    _selectionBounds = null;
    final pending = _pendingRegistrar;
    if (pending != null) {
      _pendingRegistrar = null;
      super.registrar = pending;
    }
  }

  /// הטקסט שהתקבל מהווידג'ט, כשהטקסט שבפריסה נגזר ממנו לפי הפריסה (רוחב, יישור):
  /// רווח תג הסעיף של הטור מוקטן כשהאות פותחת שורה (#4394).
  InlineSpan? _gapSource;
  Object? _gapLayoutKey;
  bool _settingGapText = false;
  TextPainter? _gapPainter;

  /// הטקסט האחרון שנמצא בלי תגי סעיף — כדי לא לסרוק אותו שוב בכל פריסה.
  InlineSpan? _gapFreeText;

  void _fitTurSeifGaps() {
    final source = _gapSource ?? _markInput?.text ?? text;
    if (identical(source, _gapFreeText)) return;
    final maxWidth = softWrap || overflow == TextOverflow.ellipsis
        ? constraints.maxWidth
        : double.infinity;
    final layoutKey = (
      maxWidth,
      constraints.minWidth,
      textAlign,
      textDirection,
      textScaler,
      strutStyle,
      maxLines,
      locale,
      textWidthBasis,
      textHeightBehavior,
    );
    if (_gapSource != null && _gapLayoutKey == layoutKey) return;
    // רוב הפסקאות: בלי U+00A0 — בלי לבנות את הטקסט השטוח.
    if (!mayHaveTurSeifGap(source) || turSeifGapOffsets(_plainText).isEmpty) {
      _gapFreeText = source;
      return;
    }
    final plainText = _plainText;
    final painter = _gapPainter ??= TextPainter(textDirection: textDirection);
    final fitted = shrinkTurSeifGapsAtLineStart(
      source,
      plainText,
      painter,
      (candidate) => _layoutGapPainter(painter, candidate, maxWidth),
    );
    if (!identical(fitted, _markInput?.text ?? text)) {
      _settingGapText = true;
      try {
        text = fitted;
      } finally {
        _settingGapText = false;
      }
    }
    _gapSource = source;
    _gapLayoutKey = layoutKey;
  }

  // הטקסט המותאם נקבע בתוך performLayout, ומיד אחריו הפסקה נפרסת איתו.
  @override
  void markNeedsLayout() {
    if (_settingGapText) return;
    super.markNeedsLayout();
  }

  void _layoutGapPainter(
    TextPainter painter,
    InlineSpan candidate,
    double maxWidth,
  ) {
    painter
      ..text = candidate
      ..textAlign = textAlign
      ..textDirection = textDirection
      ..textScaler = textScaler
      ..maxLines = maxLines
      ..locale = locale
      ..strutStyle = strutStyle
      ..textWidthBasis = textWidthBasis
      ..textHeightBehavior = textHeightBehavior
      ..hyphens = hyphens
      ..ellipsis = overflow == TextOverflow.ellipsis ? '…' : null;
    if (firstChild != null) {
      painter.setPlaceholderDimensions(
        layoutInlineChildren(
          constraints.maxWidth,
          ChildLayoutHelper.layoutChild,
          ChildLayoutHelper.getBaseline,
        ),
      );
    }
    painter.layout(minWidth: constraints.minWidth, maxWidth: maxWidth);
  }

  _MarkColors? _markColors;

  set markColors(_MarkColors? value) {
    if (_markColors == value) return;
    _markColors = value;
    if (_markPainter != null) markNeedsPaint();
  }

  ({InlineSpan text, Color? mark})? _markInput;
  TextPainter? _markPainter;
  TextPainter? _selectionMaskPainter;
  ({InlineSpan text, _MarkColors colors, Color selection})? _selectionMaskInput;
  double _selectionMaskOpacity = 0;
  void Function(List<ui.TextBox>)? _paintAdjustedSelection;
  String? _cachedPlainText;

  String get _plainText =>
      _cachedPlainText ??= text.toPlainText(includeSemanticsLabels: false);

  @override
  set text(InlineSpan value) {
    final mark = _markColors?.background;
    final gapSource = _gapSource;
    if (!_settingGapText && gapSource != null) {
      if (identical(value, gapSource) && _markInput?.mark == mark) return;
      _gapSource = null;
      _gapLayoutKey = null;
    }
    final previous = _markInput;
    if (previous != null &&
        identical(previous.text, value) &&
        previous.mark == mark) {
      return;
    }
    _markInput = (text: value, mark: mark);
    final foreground = mark == null
        ? value
        : _withoutMarkBackground(value, mark);
    if (identical(foreground, value)) {
      if (_markPainter != null) {
        _markPainter!.dispose();
        _markPainter = null;
        _selectionMaskPainter?.dispose();
        _selectionMaskPainter = null;
        _selectionMaskInput = null;
        markNeedsPaint();
      }
    } else {
      (_markPainter ??= TextPainter(textDirection: textDirection)).text =
          _markBackgroundOnly(value, mark!);
      markNeedsPaint();
    }
    final previousText = text;
    super.text = foreground;
    if (!identical(text, previousText)) _cachedPlainText = null;
  }

  @override
  void systemFontsDidChange() {
    super.systemFontsDidChange();
    _gapLayoutKey = null;
    _gapPainter?.markNeedsLayout();
    _markPainter?.markNeedsLayout();
    _selectionMaskPainter?.markNeedsLayout();
  }

  @override
  void dispose() {
    _gapPainter?.dispose();
    _markPainter?.dispose();
    _selectionMaskPainter?.dispose();
    super.dispose();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final painter = _markPainter;
    if (painter == null) return super.paint(context, offset);

    // הרקע משתמש באותן ריצות טקסט כמו הגליפים, כולל גרפמה שחוצה ספאנים.
    // Flutter מצייר מעליו את הבחירה, את רקע החיפוש ואת הגליפים.
    _layoutMarkPainter(painter);
    final canvas = context.canvas;
    final clip =
        overflow != TextOverflow.visible &&
        (painter.didExceedMaxLines ||
            size.height < painter.height ||
            size.width < painter.width);
    if (clip) {
      canvas.save();
      canvas.clipRect(offset & size);
    }
    painter.paint(canvas, offset);
    if (clip) canvas.restore();

    final color = selectionColor;
    if (color != null && _updateSelectionMask(color)) {
      _paintAdjustedSelection = (boxes) {
        _paintSelectionWithMask(context.canvas, offset, boxes, color);
      };
    }
    try {
      super.paint(context, offset);
    } finally {
      _paintAdjustedSelection = null;
    }
  }

  void _layoutMarkPainter(TextPainter painter) {
    painter
      ..textAlign = textAlign
      ..textDirection = textDirection
      ..textScaler = textScaler
      ..maxLines = maxLines
      ..locale = locale
      ..strutStyle = strutStyle
      ..textWidthBasis = textWidthBasis
      ..textHeightBehavior = textHeightBehavior
      ..hyphens = hyphens
      ..ellipsis = overflow == TextOverflow.ellipsis ? '…' : null;
    if (firstChild != null) {
      painter.setPlaceholderDimensions(
        layoutInlineChildren(
          constraints.maxWidth,
          (child, _) => child.size,
          (child, _, baseline) =>
              child.getDistanceToBaseline(baseline, onlyReal: true),
        ),
      );
    }
    painter.layout(
      minWidth: constraints.minWidth,
      maxWidth: softWrap || overflow == TextOverflow.ellipsis
          ? constraints.maxWidth
          : double.infinity,
    );
  }

  bool _updateSelectionMask(Color selection) {
    final colors = _markColors!;
    final text = _markInput!.text;
    final previous = _selectionMaskInput;
    if (previous != null &&
        identical(previous.text, text) &&
        previous.colors == colors &&
        previous.selection == selection) {
      return _selectionMaskOpacity > 0;
    }
    _selectionMaskPainter?.dispose();
    _selectionMaskPainter = null;
    _selectionMaskInput = (text: text, colors: colors, selection: selection);
    _selectionMaskOpacity = _selectionOpacityToRemove(selection, colors);
    return _selectionMaskOpacity > 0;
  }

  void _paintSelectionWithMask(
    Canvas canvas,
    Offset offset,
    List<ui.TextBox> boxes,
    Color color,
  ) {
    final rects = [
      for (final box in boxes)
        if (!box.toRect().isEmpty) box.toRect().shift(offset),
    ];
    if (rects.isEmpty) return;
    final bounds = rects.reduce((a, b) => a.expandToInclude(b));
    final mask = _selectionMaskPainter ??= TextPainter(
      textDirection: textDirection,
      text: _markBackgroundOnly(
        _markInput!.text,
        _markColors!.background,
        mask: Paint()
          ..color = AppSurfaces.markedSelectionMask(_selectionMaskOpacity)
          ..blendMode = BlendMode.dstOut,
      ),
    );
    _layoutMarkPainter(mask);
    // מסכת הרקע מחלישה רק את הבחירה מעל הסימון. השכבה מוגבלת לבחירה,
    // ונוצרת רק כשצבע הבחירה הרגיל מוריד את הניגודיות מתחת לסף.
    canvas.save();
    canvas.clipRect(bounds);
    canvas.saveLayer(bounds, Paint());
    final selection = Paint()..color = color;
    for (final rect in rects) {
      canvas.drawRect(rect, selection);
    }
    mask.paint(canvas, offset);
    canvas.restore();
    canvas.restore();
  }

  /// ציור הבחירה בפריימוורק קורא לכאן בלי `boxHeightStyle`, כלומר `tight`.
  /// סגנון שהמתקשר ביקש במפורש נשאר שלו.
  @override
  List<ui.TextBox> getBoxesForSelection(
    TextSelection selection, {
    ui.BoxHeightStyle boxHeightStyle = ui.BoxHeightStyle.tight,
    ui.BoxWidthStyle boxWidthStyle = ui.BoxWidthStyle.tight,
  }) {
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
    final clamped = [
      for (final box in boxes)
        ui.TextBox.fromLTRBD(
          math.max(0, box.left),
          box.top,
          math.min(size.width, box.right),
          box.bottom,
          box.direction,
        ),
    ];
    // בעת ציור הפסקה Flutter קורא לכאן כדי לקבל את תיבות מילוי הבחירה.
    final adjust = _paintAdjustedSelection;
    if (adjust == null) return clamped;
    adjust(clamped);
    return const [];
  }

  // Flutter מבקש את פינת תיבות הבחירה, שב-RTL עשויה להצביע אחרי הספרה הראשונה.
  // TODO: להסיר כש-https://github.com/flutter/flutter/issues/196327 יתוקן.
  @override
  TextPosition getPositionForOffset(Offset offset) {
    if (textDirection != TextDirection.rtl) {
      return _snapToGrapheme(super.getPositionForOffset(offset), offset);
    }
    final bounds = _selectionBounds ??= _measureSelectionBounds();
    if (offset.dy <= bounds.top) return const TextPosition(offset: 0);
    if (offset.dy >= bounds.bottom) {
      return TextPosition(
        offset: bounds.length,
        affinity: TextAffinity.upstream,
      );
    }
    final dx = _shiftAt(offset.dy)?.dx ?? 0;
    return _snapToGrapheme(
      super.getPositionForOffset(offset.translate(dx, 0)),
      offset,
    );
  }

  /// עמדה בין אות לניקוד שלה מוצמדת לקצה הקרוב של הצירוף (#6828).
  TextPosition _snapToGrapheme(TextPosition position, Offset offset) {
    final i = position.offset;
    if (i <= 0) return position;
    final plain = _plainText;
    // העמדה בין \r ל-\n היא סוף השורה.
    if (i >= plain.length || plain.codeUnitAt(i) == 0x0a) return position;
    final graphemes = CharacterBoundary(plain);
    final start = graphemes.getLeadingTextBoundaryAt(i);
    if (start == null ||
        start == i ||
        plain.codeUnitAt(start) == PlaceholderSpan.placeholderCodeUnit) {
      return position;
    }
    final end = graphemes.getTrailingTextBoundaryAt(i);
    if (end == null) return position;
    final boxes = _unshiftBoxes(
      super.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: end),
        boxHeightStyle: ui.BoxHeightStyle.max,
      ),
    );
    final first = boxes.firstOrNull;
    if (first == null) return position;
    final last = boxes.last;
    // משווים מרחק אופקי באותה שורה, ומרחק לשני קצות הצירוף אם הוא נשבר.
    final sameLineY = first.top == last.top ? offset.dy : null;
    final leading = Offset(
      first.start,
      sameLineY ?? (first.top + first.bottom) / 2,
    );
    final trailing = Offset(
      last.end,
      sameLineY ?? (last.top + last.bottom) / 2,
    );
    final pastCenter =
        (offset - trailing).distanceSquared <
        (offset - leading).distanceSquared;
    return pastCenter
        ? TextPosition(offset: end, affinity: TextAffinity.upstream)
        : TextPosition(offset: start);
  }

  /// הסמן נגזר מתיבת האות המתוקנת לפי ה-affinity, כמו ב-TextPainter.
  /// TODO: להסיר כש-flutter#196326 יתוקן.
  @override
  Offset getOffsetForCaret(TextPosition position, Rect caretPrototype) {
    final offset = super.getOffsetForCaret(position, caretPrototype);
    final shift = _shifts.isEmpty ? null : _shiftAt(offset.dy + 1);
    if (shift == null) return offset;
    final plain = _plainText;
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

  ({double top, double bottom, int length})? _selectionBounds;

  ({double top, double bottom, int length}) _measureSelectionBounds() {
    final length = _plainText.length;
    final boxes = getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: length),
      boxHeightStyle: ui.BoxHeightStyle.max,
    );
    return (
      top: boxes.firstOrNull?.top ?? 0,
      bottom: boxes.lastOrNull?.bottom ?? size.height,
      length: length,
    );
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

typedef _MarkColors = ({Color background, Color foreground, Color reader});

double _selectionOpacityToRemove(Color selection, _MarkColors colors) {
  if (selection.a == 0) return 0;
  final mark = Color.alphaBlend(colors.background, colors.reader);
  final foreground = colors.foreground.computeLuminance() + 0.05;
  double contrast(double alpha) {
    final background =
        AppSurfaces.selectedMarkBackground(
          mark,
          selection,
          alpha,
        ).computeLuminance() +
        0.05;
    return math.max(foreground, background) / math.min(foreground, background);
  }

  if (contrast(selection.a) >= 4.5 || contrast(0) < 4.5) return 0;
  var low = 0.0;
  var high = selection.a;
  // מרווח קטן עבור העיגול של הרקע בצביעה בפועל.
  for (var i = 0; i < 8; i++) {
    final middle = (low + high) / 2;
    if (contrast(middle) >= 4.55) {
      low = middle;
    } else {
      high = middle;
    }
  }
  return 1 - low / selection.a;
}

bool _hasMarkBackground(TextStyle? style, Color mark) {
  final color = style?.backgroundColor ?? style?.background?.color;
  return color?.toARGB32() == mark.toARGB32();
}

InlineSpan _withoutMarkBackground(InlineSpan span, Color mark) =>
    _mapTextStyles(
      span,
      (style) => _hasMarkBackground(style, mark)
          ? style!.copyWith(background: _transparentPaint)
          : style,
    );

final _transparentPaint = Paint()..color = const Color(0x00000000);

InlineSpan _markBackgroundOnly(InlineSpan span, Color mark, {Paint? mask}) =>
    _mapTextStyles(span, (style) {
      final hasBackground =
          style?.background != null || style?.backgroundColor != null;
      return (style ?? const TextStyle()).copyWith(
        foreground: _transparentPaint,
        background: _hasMarkBackground(style, mark)
            ? mask
            : hasBackground
            ? _transparentPaint
            : null,
        shadows: const [],
        decoration: TextDecoration.none,
      );
    });

InlineSpan _mapTextStyles(
  InlineSpan span,
  TextStyle? Function(TextStyle?) map,
) {
  if (span is! TextSpan || span.runtimeType != TextSpan) return span;
  final style = map(span.style);
  final children = span.children;
  List<InlineSpan>? updated;
  if (children != null) {
    for (var i = 0; i < children.length; i++) {
      final child = _mapTextStyles(children[i], map);
      if (!identical(child, children[i])) {
        (updated ??= children.toList())[i] = child;
      }
    }
  }
  return identical(style, span.style) && updated == null
      ? span
      : _copyTextSpan(span, style, updated ?? children);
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
