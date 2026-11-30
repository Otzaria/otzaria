import 'package:otzaria/models/links.dart';

/// עוגנים שהמרחק ביניהם קטן מזה שייכים לאותו סמן (למשל "סעיפים א, ב").
const _sameMarkerGap = 3;

/// הקישורים שעוגן-הטווח שלהם בשורה [lineIndex] (0-based) "מכסה" את
/// [start]..[end] (תווים גלויים). אזור העוגן נמשך עד עוגן-הטווח הבא לאותו
/// ספר יעד בשורה, או עד סוף השורה — כך בחירה בגוף סעיף מוצאת את סמן הסעיף.
Set<Link> linksAnchoredAt(
  Iterable<Link> links, {
  required int? lineIndex,
  required int? start,
  int? end,
}) {
  if (lineIndex == null || start == null) return const {};
  final byTarget = <String, List<(LinkAnchorSpan, Link)>>{};
  for (final link in links) {
    if (link.index1 != lineIndex + 1 || link.anchorOffsetsAreRaw) continue;
    for (final span in rangeAnchorSpans(link)) {
      byTarget.putIfAbsent(link.targetIdentityKey, () => []).add((span, link));
    }
  }
  final selectionEnd = end != null && end > start ? end : start + 1;
  final result = <Link>{};
  for (final spans in byTarget.values) {
    spans.sort((a, b) => a.$1.start.compareTo(b.$1.start));
    var group = 0;
    while (group < spans.length) {
      var next = group + 1;
      while (next < spans.length &&
          spans[next].$1.start - spans[next - 1].$1.end! < _sameMarkerGap) {
        next++;
      }
      final regionStart = spans[group].$1.start;
      final regionEnd = next < spans.length ? spans[next].$1.start : null;
      if (regionStart < selectionEnd &&
          (regionEnd == null || start < regionEnd)) {
        for (var i = group; i < next; i++) {
          result.add(spans[i].$2);
        }
      }
      group = next;
    }
  }
  return result;
}

/// עוגני-הטווח של [link] בשורת המקור (לא סמני-נקודה של מפרשים).
Iterable<LinkAnchorSpan> rangeAnchorSpans(Link link) =>
    (link.anchorSpans.isNotEmpty
            ? link.anchorSpans
            : [
                if (link.anchorStart != null)
                  LinkAnchorSpan(
                    start: link.anchorStart!,
                    end: link.anchorEnd,
                  ),
              ])
        .where((span) => span.end != null && span.end! > span.start);

/// [sorted] כשהקישורים שב-[preferred] קודמים, כל קבוצה בסדרה המקורי.
List<Link> withPreferredFirst(List<Link> sorted, Set<Link> preferred) {
  if (preferred.isEmpty) return sorted;
  return [
    ...sorted.where(preferred.contains),
    ...sorted.where((link) => !preferred.contains(link)),
  ];
}
