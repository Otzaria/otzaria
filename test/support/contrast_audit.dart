import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// בודק ניגודיות לפי מה שצויר בפועל, לא לפי הערכה.
///
/// לכל טקסט ואייקון בעץ (כל [RenderParagraph] ו-[RenderEditable]): צבע הטקסט
/// נקרא מה-span, והרקע נקרא מהפיקסלים של אותו מקום בציור נוסף שבו כל הטקסט
/// שקוף. כך נמדד הזוג שהמשתמש רואה, גם כשהרקע הוא שכבה חצי שקופה מעל
/// משטח אחר, ולא זוג שמישהו חשב שמתאים.
///
/// עוטפים את העץ ב-`RepaintBoundary(key: ContrastAudit.boundaryKey)`.
class ContrastAudit {
  ContrastAudit._();

  static final GlobalKey boundaryKey = GlobalKey(debugLabel: 'contrast audit');

  /// סף לטקסט (WCAG AA).
  static const double textThreshold = 4.5;

  /// סף לאייקון ולטקסט מושבת (WCAG 1.4.11).
  static const double iconThreshold = 3.0;

  /// כל הטקסטים והאייקונים הנראים, עם הניגודיות שנמדדה.
  static Future<List<ContrastSample>> measure(WidgetTester tester) async {
    final boundary =
        boundaryKey.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
    final items = <_Item>[];
    void visit(RenderObject node) {
      if (node is RenderParagraph || node is RenderEditable) {
        final item = _Item.of(node as RenderBox, boundary);
        if (item != null) items.add(item);
      }
      node.visitChildren(visit);
    }

    boundary.visitChildren(visit);

    // ציור בלי טקסט: הרקע האמיתי מתחת לכל טקסט.
    for (final item in items) {
      item.hide();
    }
    await tester.pump();
    final image = await tester.runAsync(() => boundary.toImage());
    final bytes = await tester.runAsync(
      () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
    );
    for (final item in items) {
      item.restore();
    }
    await tester.pump();

    final samples = <ContrastSample>[];
    for (final item in items) {
      final bg = _dominant(bytes!, image!.width, image.height, item.rect);
      if (bg == null) continue;
      for (final span in item.spans) {
        final fg = Color.alphaBlend(
          span.color.withValues(alpha: span.color.a * item.opacity),
          bg,
        );
        samples.add(
          ContrastSample(
            text: span.text,
            isIcon: span.isIcon,
            foreground: span.color,
            background: bg,
            ratio: contrast(fg, bg),
            rect: item.rect,
          ),
        );
      }
    }
    image!.dispose();
    return samples;
  }

  /// הדגימות שמתחת לסף: טקסט 4.5, אייקון [iconThreshold].
  static List<ContrastSample> failures(
    List<ContrastSample> samples, {
    double text = textThreshold,
    double icon = iconThreshold,
  }) => [
    for (final s in samples)
      if (s.ratio < (s.isIcon ? icon : text)) s,
  ];

  static double contrast(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
  }

  static Color? _dominant(ByteData bytes, int width, int height, Rect rect) {
    final r = rect.intersect(
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    );
    if (r.isEmpty || r.width < 1 || r.height < 1) return null;
    final counts = <int, int>{};
    for (var y = r.top.floor(); y < r.bottom.ceil() && y < height; y++) {
      for (var x = r.left.floor(); x < r.right.ceil() && x < width; x++) {
        final o = (y * width + x) * 4;
        final rgba = bytes.getUint32(o);
        counts[rgba] = (counts[rgba] ?? 0) + 1;
      }
    }
    if (counts.isEmpty) return null;
    final top = counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
    final a = top & 0xFF;
    if (a == 0) return null; // שקוף: מחוץ לחלון.
    return Color.fromARGB(
      0xFF,
      (top >> 24) & 0xFF,
      (top >> 16) & 0xFF,
      (top >> 8) & 0xFF,
    );
  }
}

/// טקסט או אייקון אחד והניגודיות שלו.
class ContrastSample {
  const ContrastSample({
    required this.text,
    required this.isIcon,
    required this.foreground,
    required this.background,
    required this.ratio,
    required this.rect,
  });

  final String text;
  final bool isIcon;
  final Color foreground;
  final Color background;
  final double ratio;
  final Rect rect;

  static String hex(Color c) =>
      c.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase();

  @override
  String toString() =>
      '${isIcon ? 'icon' : 'text'} "${text.length > 24 ? '${text.substring(0, 24)}…' : text}" '
      '${hex(foreground)} on ${hex(background)} = ${ratio.toStringAsFixed(2)}';
}

class _Span {
  _Span(this.text, this.color, this.isIcon);
  final String text;
  final Color color;
  final bool isIcon;
}

class _Item {
  _Item(this.box, this.rect, this.spans, this.opacity);

  final RenderBox box;
  final Rect rect;
  final List<_Span> spans;
  final double opacity;
  InlineSpan? _original;

  static _Item? of(RenderBox box, RenderRepaintBoundary boundary) {
    if (!box.hasSize || box.size.isEmpty || !box.attached) return null;
    var opacity = 1.0;
    RenderObject? node = box.parent;
    while (node != null && node != boundary) {
      if (node is RenderOffstage && node.offstage) return null;
      if (node is RenderOpacity) opacity *= node.opacity;
      if (node is RenderAnimatedOpacity) opacity *= node.opacity.value;
      node = node.parent;
    }
    if (opacity == 0) return null;
    final origin = box.localToGlobal(Offset.zero, ancestor: boundary);
    final rect = origin & box.size;
    final text = box is RenderParagraph
        ? box.text
        : (box as RenderEditable).text;
    if (text == null) return null;
    final spans = <_Span>[];
    void walk(InlineSpan span, TextStyle? inherited) {
      final style = inherited?.merge(span.style) ?? span.style;
      if (span is TextSpan) {
        final t = span.text ?? '';
        if (t.trim().isNotEmpty) {
          final color =
              style?.color ??
              style?.foreground?.color ??
              const Color(0xFF000000);
          final r = t.runes.first;
          final isIcon =
              t.runes.length == 1 &&
              ((r >= 0xE000 && r <= 0xF8FF) || r >= 0xF0000);
          spans.add(_Span(t, color, isIcon));
        }
        for (final child in span.children ?? const <InlineSpan>[]) {
          walk(child, style);
        }
      }
    }

    walk(text, null);
    if (spans.isEmpty) return null;
    return _Item(box, rect, spans, opacity);
  }

  void hide() {
    final box = this.box;
    if (box is RenderParagraph) {
      _original = box.text;
      box.text = _transparent(box.text);
    } else if (box is RenderEditable) {
      _original = box.text;
      box.text = _transparent(box.text!);
    }
  }

  void restore() {
    final box = this.box;
    if (_original == null || !box.attached) return;
    if (box is RenderParagraph) box.text = _original!;
    if (box is RenderEditable) box.text = _original;
  }

  static InlineSpan _transparent(InlineSpan span) {
    if (span is! TextSpan) return span;
    final style = (span.style ?? const TextStyle()).copyWith(
      color: span.style?.foreground == null ? const Color(0x00000000) : null,
      foreground: span.style?.foreground == null
          ? null
          : (Paint()..color = const Color(0x00000000)),
      decorationColor: const Color(0x00000000),
      shadows: const [],
    );
    return TextSpan(
      text: span.text,
      style: style,
      children: span.children?.map(_transparent).toList(),
      recognizer: span.recognizer,
      semanticsLabel: span.semanticsLabel,
      locale: span.locale,
      spellOut: span.spellOut,
    );
  }
}
