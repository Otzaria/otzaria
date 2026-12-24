import 'dart:math';

import 'package:characters/characters.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/plugins/models/plugin_reader_selection.dart';
import 'package:otzaria/plugins/services/plugin_highlight_anchor_service.dart';

/// איפה סימון נמצא בטקסט מסוים: [found] בוודאות, [uncertain] כשיש מועמד
/// בלי ראיה מספקת, [notFound] כשהטקסט אינו בפסקה.
enum MarkerLocationStatus {
  found,
  uncertain,
  notFound;

  /// המצב השמור שמתאים, לבדיקה היזומה שכותבת למסד.
  MarkerAnchorStatus get anchorStatus => switch (this) {
    found => MarkerAnchorStatus.active,
    uncertain => MarkerAnchorStatus.stale,
    notFound => MarkerAnchorStatus.failed,
  };
}

/// תוצאת [locateMarkerSegment]. [range] — המיקום בטקסט שנבדק, רק כשנמצא.
class MarkerLocation {
  const MarkerLocation(this.status, [this.range]);

  static const MarkerLocation notFound = MarkerLocation(
    MarkerLocationStatus.notFound,
  );

  final MarkerLocationStatus status;
  final PluginTextRangeAnchor? range;

  bool get found => status == MarkerLocationStatus.found;
}

/// המיקום של [segment] ב-[sourceText], בלי לשנות דבר: העוגן השמור הוא הראיה,
/// והמיקום נגזר ממנו לכל טקסט בנפרד.
MarkerLocation locateMarkerSegment(
  MarkerSegment segment,
  String sourceText,
) {
  const service = PluginHighlightAnchorService();
  PluginHighlightAnchorResult result;
  try {
    result = service.resolve(anchor: segment.range, sourceText: sourceText);
  } on FormatException {
    return MarkerLocation.notFound;
  }
  final range = result.range;
  if (range == null) {
    return result.status == 'failed_to_anchor'
        ? MarkerLocation.notFound
        : const MarkerLocation(MarkerLocationStatus.uncertain);
  }
  if (result.status != 'active') {
    return const MarkerLocation(MarkerLocationStatus.uncertain);
  }
  if (!_offsetStrategies.contains(result.strategy) &&
      !_contextAgrees(segment.range, range)) {
    return const MarkerLocation(MarkerLocationStatus.uncertain);
  }
  return MarkerLocation(MarkerLocationStatus.found, range);
}

const int _minContextMatch = 3;

const Set<String> _offsetStrategies = {'exact-offset', 'source-hash-offset'};

bool _contextAgrees(PluginTextRangeAnchor before, PluginTextRangeAnchor after) {
  int common(List<String> a, List<String> b) {
    var n = 0;
    while (n < a.length && n < b.length && a[n] == b[n]) {
      n++;
    }
    return n;
  }

  bool side(List<String> old, List<String> fresh) {
    final need = min(_minContextMatch, old.length);
    return need == 0 ? fresh.isEmpty : common(old, fresh) >= need;
  }

  List<String> text(PluginAnchorContext context) =>
      (context.normalized.isNotEmpty ? context.normalized : context.raw)
          .characters
          .toList();
  final oldBefore = text(before.beforeText);
  final oldAfter = text(before.afterText);
  if (oldBefore.isEmpty && oldAfter.isEmpty) return true;
  return side(
        oldBefore.reversed.toList(),
        text(after.beforeText).reversed.toList(),
      ) ||
      side(oldAfter, text(after.afterText));
}
