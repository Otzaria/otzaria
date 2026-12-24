import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/services/marker_locator.dart';

/// סימון שהטקסט שלו לא נמצא כשנפתח מהרשימה, ומחכה שהמשתמש יבחר בספר את
/// הטקסט הנכון ויעביר אותו אליו מתפריט הבחירה. אחד בכל פעם, בזיכרון בלבד.
abstract final class MarkerMoveRequest {
  static MarkerHighlight? _mark;

  static void start(MarkerHighlight mark) => _mark = mark;

  static void clear() => _mark = null;

  /// הסימון שמחכה להעברה בספר הזה, אם יש.
  static MarkerHighlight? forBook(String title, String? uid) {
    final mark = _mark;
    if (mark == null || mark.pdf) return null;
    return mark.bookTitle == title && mark.bookUid == uid ? mark : null;
  }
}

/// האם אחד ממקטעי [mark] אינו נמצא בטקסט [lines] של הספר (מקור כל פסקה).
bool markerTextMissing(MarkerHighlight mark, List<String> lines) {
  for (final segment in mark.segments) {
    final section = segment.sectionIndex;
    if (section < 0 || section >= lines.length) return true;
    if (!locateMarkerSegment(segment, lines[section]).found) return true;
  }
  return false;
}
