import 'dart:math' as math;
import 'dart:ui' show Rect;

import 'package:characters/characters.dart';
import 'package:pdfrx/pdfrx.dart';

/// טווח ה-grapheme שמכסה את [startUtf16]–[endUtf16] (לא כולל) ב-[text]. אות
/// שנבחרה חלקית — למשל בלי הניקוד שלה — נכללת כולה.
({int start, int end})? graphemeRangeCovering(
  String text,
  int startUtf16,
  int endUtf16,
) {
  if (endUtf16 <= startUtf16) return null;
  var position = 0;
  var index = 0;
  int? start;
  int? end;
  for (final char in text.characters) {
    final next = position + char.length;
    if (start == null && next > startUtf16) start = index;
    if (position < endUtf16) end = index + 1;
    position = next;
    index++;
    if (position >= endUtf16 && start != null) break;
  }
  if (start == null || end == null || end <= start) return null;
  return (start: start, end: end);
}

/// רדיוס הפינות של שורה צבועה בגובה [height]. בשורה נמוכה מ-3 פיקסלים (זום
/// רחוק, ניקוד בשכבת הטקסט) הגבול העליון קטן מ-1, והגבלה רגילה הייתה נכשלת.
double pdfHighlightRadius(double borderRadius, double height) {
  final maxRadius = height / 3;
  if (maxRadius <= 1) return math.max(0, maxRadius);
  return (borderRadius * height / 18).clamp(1.0, maxRadius);
}

/// השורות של שברי טקסט בקואורדינטות העמוד, שבהן שורה אופקית, לפני הסיבוב
/// של התצוגה: בעמוד מסובב שורה מוצגת לאורך, ואיחוד אחרי הסיבוב היה שגוי.
List<PdfRect> pdfHighlightLines(Iterable<PdfRect> fragments) => [
  for (final line in joinedLineRects([
    for (final f in fragments)
      Rect.fromLTRB(f.left, -f.top, f.right, -f.bottom),
  ]))
    PdfRect(line.left, -line.top, line.right, -line.bottom),
];

/// השורות של שברי הטווח [range]. מעבר שורה בטקסט העמוד מפריד: המשך של הטווח
/// בטור הסמוך, באותו גובה, אינו אותה שורה גם כשהרווח בין הטורים צר.
List<PdfRect> pdfRangeLines(PdfPageTextRange range) {
  final text = range.pageText.fullText;
  final lines = <PdfRect>[];
  var run = <PdfRect>[];
  int? previous;
  for (final fragment in range.enumerateFragmentBoundingRects()) {
    final start = fragment.start;
    if (previous != null && text.substring(previous, start).contains('\n')) {
      lines.addAll(pdfHighlightLines(run));
      run = [];
    }
    run.add(fragment.bounds);
    previous = start;
  }
  return lines..addAll(pdfHighlightLines(run));
}

/// הרווח הרחב ביותר בין מילים של שורה אחת, ביחס לגובהה. רחב ממנו — טור אחר
/// או קצה עמודה, גם כשהטקסט נקרא ברצף.
const double _maxWordGap = 1.5;

/// מאחד שברים זה לצד זה בגובה אחד לשורה, כולל הרווח שבין המילים; טור אחר
/// באותו גובה ומילה גבוהה בין שתי שורות נשארים נפרדים.
List<Rect> joinedLineRects(Iterable<Rect> fragments) {
  final lines = <Rect>[];
  bool sameLine(Rect a, Rect b) {
    final low = math.min(a.height, b.height);
    final overlap = math.min(a.bottom, b.bottom) - math.max(a.top, b.top);
    if (overlap < low * 0.5) return false;
    if ((a.center.dy - b.center.dy).abs() > low * 0.5) return false;
    final gap = math.max(a.left, b.left) - math.min(a.right, b.right);
    return gap < math.max(a.height, b.height) * _maxWordGap;
  }

  for (final fragment in fragments) {
    if (fragment.isEmpty) continue;
    final index = lines.indexWhere((line) => sameLine(line, fragment));
    if (index < 0) {
      lines.add(fragment);
    } else {
      lines[index] = lines[index].expandToInclude(fragment);
    }
  }
  return lines;
}
