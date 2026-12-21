/// הרווח שלפני אות הסעיף בטור (#4394): באמצע שורה מעט רחב מרווח רגיל, ובתחילת
/// שורה — אפס, כדי שהשוליים יישארו ישרים.
///
/// מנוע הטקסט נותן לכל רווח שאפשר לשבור בו אותו רוחב בשורה מיושרת, ואינו
/// "תולה" רווח שאינו נשבר. לכן רוחב נוסף קבוע לפני האות היה נשאר בשוליים
/// בשבירת שורה — בתחילת השורה של האות, או בסוף השורה שלפניה. במקום זה הרווח
/// שאחרי "סעיף" (תו U+00A0 שקוף בגודל הטקסט) מוקטן לגודל התווים המוסתרים רק
/// בתג שהאות שלו פותחת שורה בפריסה בפועל.
library;

import 'package:flutter/painting.dart';
import 'package:otzaria/text_book/utils/inline_section_markers.dart'
    show kTurSeifHiddenScale;

final RegExp _gapAfterWord = RegExp('(?<![א-ת])(?:סעיפים|סעיף)\u00A0');

/// בדיקה זולה, בלי לבנות את הטקסט השטוח: האם באחד מעלי [root] יש U+00A0.
bool mayHaveTurSeifGap(InlineSpan root) {
  var found = false;
  root.visitChildren((span) {
    if (span is TextSpan && (span.text?.contains('\u00A0') ?? false)) {
      found = true;
      return false;
    }
    return true;
  });
  return found;
}

/// אופסטי הרווחים שאחרי "סעיף"/"סעיפים" בטקסט המוצג, לפי הסדר.
List<int> turSeifGapOffsets(String plainText) => [
  if (plainText.contains('\u00A0'))
    for (final match in _gapAfterWord.allMatches(plainText)) match.end - 1,
];

/// הסגנון האפקטיבי של התו שב-[offset] (לפי `toPlainText` בלי תוויות נגישות).
TextStyle? effectiveStyleAt(InlineSpan root, int offset) {
  var position = 0;
  TextStyle? found;
  bool visit(InlineSpan span, TextStyle? inherited) {
    final style = inherited == null
        ? span.style
        : (span.style == null ? inherited : inherited.merge(span.style));
    if (span is TextSpan) {
      final text = span.text;
      if (text != null) {
        if (offset < position + text.length) {
          found = style;
          return false;
        }
        position += text.length;
      }
      for (final child in span.children ?? const <InlineSpan>[]) {
        if (!visit(child, style)) return false;
      }
      return true;
    }
    // WidgetSpan ושאר ה-PlaceholderSpan תופסים תו אחד.
    if (offset == position) {
      found = style;
      return false;
    }
    position += 1;
    return true;
  }

  visit(root, null);
  return found;
}

/// האם התו שב-[offset] הוא רווח תג הסעיף ברוחבו המלא: שקוף, ובגודל שאינו
/// גודל התווים המוסתרים.
bool isWideTurSeifGap(InlineSpan root, int offset) {
  final style = effectiveStyleAt(root, offset);
  final color = style?.color;
  final fontSize = style?.fontSize;
  return color != null && color.a == 0 && fontSize != null && fontSize > 1;
}

/// עותק של [root] שבו התו שב-[offset] מוקטן לגודל התווים המוסתרים. שאר
/// הספאנים, המזהים והטקסט — כפי שהיו.
InlineSpan shrinkTurSeifGap(InlineSpan root, int offset) {
  var position = 0;
  InlineSpan rebuild(InlineSpan span, TextStyle? inherited) {
    if (span is! TextSpan) {
      position += 1;
      return span;
    }
    final style = inherited == null
        ? span.style
        : (span.style == null ? inherited : inherited.merge(span.style));
    final text = span.text;
    final start = position;
    position += text?.length ?? 0;
    final children = span.children;
    final hit = text != null && offset >= start && offset < position;
    final newChildren = children == null
        ? null
        : [for (final child in children) rebuild(child, style)];
    final childrenChanged =
        newChildren != null &&
        Iterable.generate(
          children!.length,
        ).any((i) => !identical(children[i], newChildren[i]));
    if (!hit && !childrenChanged) return span;
    if (!hit) {
      return _copyTextSpan(span, text: text, children: newChildren);
    }
    final at = offset - start;
    final fontSize = (style?.fontSize ?? 14) * kTurSeifHiddenScale;
    final pieces = <InlineSpan>[
      if (at > 0) _copyTextSpan(span, text: text.substring(0, at)),
      _copyTextSpan(
        span,
        text: text[at],
        style: TextStyle(fontSize: fontSize),
      ),
      if (at + 1 < text.length)
        _copyTextSpan(span, text: text.substring(at + 1)),
    ];
    return TextSpan(
      style: span.style,
      locale: span.locale,
      spellOut: span.spellOut,
      children: [...pieces, ...?newChildren],
    );
  }

  return rebuild(root, null);
}

TextSpan _copyTextSpan(
  TextSpan span, {
  required String? text,
  List<InlineSpan>? children,
  TextStyle? style,
}) => TextSpan(
  text: text,
  children: children,
  style: style ?? (text == span.text ? span.style : null),
  recognizer: span.recognizer,
  mouseCursor: span.mouseCursor,
  onEnter: span.onEnter,
  onExit: span.onExit,
  locale: span.locale,
  spellOut: span.spellOut,
);

/// האם אות הסעיף שאחרי הרווח שב-[gap] פותחת שורה ב-[painter] (שכבר נפרס):
/// אין לפני התג תו גלוי באותה שורה.
bool turSeifLetterStartsLine(TextPainter painter, String plainText, int gap) {
  final letter = gap + 1;
  if (letter >= plainText.length) return false;
  // תחילת התג: המילה המוסתרת, ו-"[" שלפניה אם יש.
  var tagStart = gap;
  while (tagStart > 0 && _isHebrewLetter(plainText.codeUnitAt(tagStart - 1))) {
    tagStart--;
  }
  if (tagStart > 0 && plainText[tagStart - 1] == '[') tagStart--;
  var previous = tagStart - 1;
  while (previous >= 0 && _isSpace(plainText.codeUnitAt(previous))) {
    previous--;
  }
  if (previous < 0) return true;
  final letterLine = painter
      .getLineBoundary(TextPosition(offset: letter))
      .start;
  return letterLine > previous;
}

/// הטקסט לפריסה: כל רווח תג שהאות שלו פותחת שורה מוקטן. אחרי כל הקטנה
/// הפסקה נפרסת מחדש — השורה של האות מתקצרת והמשך הפסקה יכול לזוז — ולכן
/// מקטינים אחד בכל פעם, לפי הסדר. [layout] פורס את [painter] עם הטקסט שקיבל.
/// מחזיר את [source] עצמו כשאין מה להקטין.
InlineSpan shrinkTurSeifGapsAtLineStart(
  InlineSpan source,
  String plainText,
  TextPainter painter,
  void Function(InlineSpan text) layout, {
  int maxPasses = 64,
}) {
  final gaps = turSeifGapOffsets(plainText);
  if (gaps.isEmpty) return source;
  var current = source;
  var next = 0;
  layout(current);
  for (var pass = 0; pass < maxPasses && next < gaps.length; pass++) {
    int? found;
    for (; next < gaps.length; next++) {
      final gap = gaps[next];
      if (!isWideTurSeifGap(current, gap)) continue;
      if (turSeifLetterStartsLine(painter, plainText, gap)) {
        found = gap;
        next++;
        break;
      }
    }
    if (found == null) break;
    current = shrinkTurSeifGap(current, found);
    layout(current);
  }
  return current;
}

bool _isHebrewLetter(int unit) => unit >= 0x05D0 && unit <= 0x05EA;

bool _isSpace(int unit) => unit == 0x20 || unit == 0xA0 || unit == 0x09;
