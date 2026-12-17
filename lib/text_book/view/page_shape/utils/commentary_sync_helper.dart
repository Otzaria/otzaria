import 'package:otzaria/book_common/utils/link_anchor_markers.dart'
    show anchorMarkerLetter, linkAnchorSpans, projectAnchorPoints;
import 'package:otzaria/models/links.dart';
import 'package:otzaria/text_book/models/book_notes.dart';

/// עוזר לסנכרון מפרשים - מוצא את הקישור הטוב ביותר
class CommentarySyncHelper {
  /// בדיקה אם שורה היא כותרת (H1, H2, H3, H4...)
  static bool isHeaderLine(String line) {
    final headerPattern = RegExp(r'^\s*<h[1-6]', caseSensitive: false);
    return headerPattern.hasMatch(line);
  }

  /// מציאת האינדקס הלוגי (עם טיפול בכותרות)
  /// אם השורה היא כותרת, מחזיר את השורה הבאה
  static int getLogicalIndex(int currentIndex, List<String> content) {
    if (currentIndex < 0 || currentIndex >= content.length) {
      return currentIndex;
    }

    // אם השורה הנוכחית היא כותרת, נדלג לשורה הבאה
    int logicalIndex = currentIndex;
    while (logicalIndex < content.length &&
        isHeaderLine(content[logicalIndex])) {
      logicalIndex++;
    }

    // אם הגענו לסוף הטקסט, נחזור לאינדקס המקורי
    if (logicalIndex >= content.length) {
      return currentIndex;
    }

    return logicalIndex;
  }

  /// המרחק בפיקסלים שיש לגלול כדי ששורת היעד תשב על קו העוגן.
  ///
  /// [leadingEdge] - הקצה העליון של שורת היעד, כשבר מגובה החלון
  /// [viewportHeight] - גובה חלון המפרש בפיקסלים
  /// [alignment] - קו העוגן, כשבר מגובה החלון
  /// [epsilon] - סף בפיקסלים שמתחתיו היעד נחשב במקומו
  /// מחזיר null כשאין צורך לזוז — כך שתזוזה של שבר פיקסל לא תירה אנימציה
  /// חדשה שמבטלת את הקודמת.
  static double? glideDelta({
    required double leadingEdge,
    required double viewportHeight,
    required double alignment,
    required double epsilon,
  }) {
    final delta = (leadingEdge - alignment) * viewportHeight;
    if (!delta.isFinite || delta.abs() < epsilon) {
      return null;
    }
    return delta;
  }

  /// האם להזיז את המפרש אל [targetIndex], בהינתן הסנכרון האחרון.
  ///
  /// המפרש זז רק כשהיעד או השורה הנבחרת שממנה הוא נגזר השתנו. הבדיקה היא על
  /// *שינוי* השורה הנבחרת ולא על עצם קיומה: בחירת טקסט פולטת מצב בכל תזוזת
  /// עכבר, ואנימציית הגלילה שנורית מחדש בכל אחת מהן מרעידה את המפרש
  /// (issue #976).
  ///
  /// [targetIndex] - אינדקס היעד במפרש
  /// [selectedMainIndex] - השורה הנבחרת בטקסט הראשי, או null כשאין
  /// [lastSyncedIndex] / [lastSyncedMainIndex] - מה שסונכרן בפעם הקודמת
  static bool shouldMoveCommentary({
    required int targetIndex,
    required int? selectedMainIndex,
    required int? lastSyncedIndex,
    required int? lastSyncedMainIndex,
  }) {
    return targetIndex != lastSyncedIndex ||
        selectedMainIndex != lastSyncedMainIndex;
  }
}

typedef _MarkerTarget = ({int offset, int targetLine});

/// אינדקס יעדי הסנכרון של טור מפרש אחד, לפי מספר שורת המקור.
class CommentarySyncIndex {
  CommentarySyncIndex.empty()
    : _targets = const [],
      _markersBySource = const {};

  factory CommentarySyncIndex(Iterable<Link> links) {
    final targetBySource = <int, int>{};
    final markersBySource = <int, List<_MarkerTarget>>{};
    for (final link in links) {
      final current = targetBySource[link.index1];
      if (current == null || link.index2 < current) {
        targetBySource[link.index1] = link.index2;
      }
      if (link.anchorStart == null || link.anchorOffsetsAreRaw) continue;
      for (final span in linkAnchorSpans(link)) {
        if (span.start < 0 ||
            span.end != null ||
            anchorMarkerLetter(link, span: span) == null) {
          continue;
        }
        (markersBySource[link.index1] ??= []).add((
          offset: span.start,
          targetLine: link.index2,
        ));
      }
    }
    final targets = [
      for (final entry in targetBySource.entries)
        (sourceLine: entry.key, targetLine: entry.value),
    ]..sort((a, b) => a.sourceLine.compareTo(b.sourceLine));
    for (final markers in markersBySource.values) {
      markers.sort(_compareMarkers);
    }
    return CommentarySyncIndex._(targets, markersBySource);
  }

  CommentarySyncIndex._(this._targets, this._markersBySource);

  final List<({int sourceLine, int targetLine})> _targets;
  final Map<int, List<_MarkerTarget>> _markersBySource;
  ({int line, List<BookNote> notes, List<_MarkerTarget> values})? _projection;

  static int _compareMarkers(_MarkerTarget a, _MarkerTarget b) =>
      a.offset != b.offset
      ? a.offset.compareTo(b.offset)
      : b.targetLine.compareTo(a.targetLine);

  List<_MarkerTarget> _visibleMarkers(int line, List<BookNote> notes) {
    final markers = _markersBySource[line];
    if (markers == null) return const [];
    if (notes.isEmpty) return markers;
    final cached = _projection;
    if (cached != null &&
        cached.line == line &&
        identical(cached.notes, notes)) {
      return cached.values;
    }
    final offsets = projectAnchorPoints(markers.map((m) => m.offset), notes);
    final projected = [
      for (var i = 0; i < markers.length; i++)
        if (offsets[i] case final offset?)
          (offset: offset, targetLine: markers[i].targetLine),
    ]..sort(_compareMarkers);
    _projection = (line: line, notes: notes, values: projected);
    return projected;
  }

  /// האם בשורת המקור (מבוססת אפס) יש סמני עוגן שהסנכרון יכול ללכת לפיהם.
  bool hasMarkersOn(int mainIndex) =>
      _markersBySource.containsKey(mainIndex + 1);

  /// האם יש קישור ששורת המקור שלו (מבוססת אפס) בין [first] ל-[last].
  bool hasSourceBetween(int first, int last) {
    final match = _lowerBound(first + 1);
    return match < _targets.length && _targets[match].sourceLine <= last + 1;
  }

  /// מחזיר יעד מבוסס אפס לפי הקישור הקודם הקרוב או לפי הראשון כשאין קודם.
  /// אם הוגדר [sourceRange], רק קישורים בטווח המקור הזה הם יעדים אפשריים.
  ///
  /// [markerOffset] הוא ההיסט הגלוי בשורה המוצגת. [notes] ממפות את סמני
  /// העוגן לשורה הזאת; לפני הסמן הראשון מוחזר יעד תחילת השורה.
  int? targetIndexFor(
    int logicalMainIndex, {
    ({int start, int end})? sourceRange,
    int? markerOffset,
    List<BookNote> notes = const [],
  }) {
    final first = sourceRange == null ? 0 : _lowerBound(sourceRange.start + 1);
    if (first == _targets.length) return null;

    final end = sourceRange?.end;
    final mainLine = end != null && logicalMainIndex > end
        ? end
        : logicalMainIndex;
    final next = _lowerBound(mainLine + 2, start: first);
    final target = _targets[next == first ? first : next - 1];
    if (end != null && target.sourceLine > end + 1) return null;
    if (markerOffset != null && target.sourceLine == logicalMainIndex + 1) {
      final markers = _visibleMarkers(target.sourceLine, notes);
      var low = 0;
      var high = markers.length;
      while (low < high) {
        final mid = (low + high) >> 1;
        if (markers[mid].offset <= markerOffset) {
          low = mid + 1;
        } else {
          high = mid;
        }
      }
      if (low > 0) return markers[low - 1].targetLine - 1;
    }
    return target.targetLine - 1;
  }

  int _lowerBound(int sourceLine, {int start = 0}) {
    var low = start;
    var high = _targets.length;
    while (low < high) {
      final mid = low + (high - low) ~/ 2;
      if (_targets[mid].sourceLine < sourceLine) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }
}
