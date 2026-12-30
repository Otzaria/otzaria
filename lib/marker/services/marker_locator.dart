import 'package:otzaria/book_common/text_anchor/anchor_matcher.dart';
import 'package:otzaria/book_common/text_anchor/range_anchor_locator.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';

/// המיקום של [segment] ב-[sourceText], לציור ולניווט. מקטע שהבדיקה מול הספר
/// לא אישרה אינו נמצא: גם פסקה זהה יכולה להיות עותק, ורק הבדיקה רואה את כל
/// הספר. [unchangedOnly] — רק בפסקה הזהה לזו שנשמרה.
RangeAnchorLocation locateMarkerSegment(
  MarkerSegment segment,
  String sourceText, {
  bool fullContext = false,
  bool unchangedOnly = false,
}) {
  final range = segment.range;
  if (segment.status != MarkerAnchorStatus.active ||
      unchangedOnly &&
          range.sourceTextHash != RangeAnchorText.of(sourceText).hash) {
    return RangeAnchorLocation.uncertain;
  }
  return locateRangeAnchor(range, sourceText, fullContext: fullContext);
}

/// המצב שהבדיקה היזומה מול הספר כותבת למסד.
MarkerAnchorStatus markerStatusOf(AnchorMatchStatus status) => switch (status) {
  AnchorMatchStatus.found => MarkerAnchorStatus.active,
  AnchorMatchStatus.uncertain => MarkerAnchorStatus.stale,
  AnchorMatchStatus.notFound => MarkerAnchorStatus.failed,
};
