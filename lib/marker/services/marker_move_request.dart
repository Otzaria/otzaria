import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/services/marker_locator.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';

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

/// כמו [markerTextMissing], מול תוכן הספר כולו, לריצה ב-isolate: רק השורות
/// של הסימון מופרדות מהתגים.
bool markerTextMissingIn(List<Map<String, dynamic>> segments, String content) {
  final lines = content.split('\n');
  for (final json in segments) {
    final segment = MarkerSegment.fromJson(json);
    final section = segment.sectionIndex;
    if (section < 0 || section >= lines.length) return true;
    final source = TextRendererService.stripHtml(lines[section]);
    if (!locateMarkerSegment(segment, source).found) return true;
  }
  return false;
}
