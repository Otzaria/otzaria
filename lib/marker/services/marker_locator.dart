import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:characters/characters.dart';
import 'package:crypto/crypto.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/plugins/models/plugin_reader_selection.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as text_utils;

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
  static const MarkerLocation uncertain = MarkerLocation(
    MarkerLocationStatus.uncertain,
  );

  final MarkerLocationStatus status;
  final PluginTextRangeAnchor? range;

  bool get found => status == MarkerLocationStatus.found;
}

/// כמה אותיות הקשר (משני הצדדים יחד) צריכות להתאים כדי שמועמד ייחשב ודאי,
/// ומהן כמה לפחות בצד אחד. בפסקה קצרה נדרש כל ההקשר שנשמר.
const int markerContextNeeded = 12;
const int markerSideNeeded = 6;

/// מועמד נוסף ששונה מהטוב ביותר בפחות מזה אינו "רחוק בבירור", והמיקום אינו
/// ודאי.
const int markerContextMargin = 6;

/// המיקום של [segment] ב-[sourceText], בלי לשנות דבר: העוגן השמור הוא הראיה,
/// והמיקום נגזר ממנו לכל טקסט בנפרד.
///
/// השוואה לפי אותיות וספרות בלבד, בלי ניקוד, טעמים, פיסוק ורווחים. אותו
/// מיקום עם הקשר זהה הוא אותו טקסט; אחרת כל מועמד נבחן לפי ההקשר שנשמר, ורק
/// מועמד יחיד שעומד בסף, כשכל האחרים רחוקים ממנו, נחשב נמצא.
///
/// [fullContext] — לפסקה אחרת מזו שסומנה: כל אות הקשר שנשמרה חייבת להתאים,
/// חוץ ממה שנקטע בקצה הפסקה (פיצול ואיחוד), ולפחות [markerContextNeeded].
MarkerLocation locateMarkerSegment(
  MarkerSegment segment,
  String sourceText, {
  bool fullContext = false,
}) {
  final anchor = segment.range;
  if (sourceText.isEmpty) return MarkerLocation.notFound;
  final text = _MarkerText.of(sourceText);
  // בלי הקשר שנשמר אין ראיה שזו אותה פסקה, אלא אם כולה זהה.
  if (fullContext &&
      markerLetters(_contextText(anchor.beforeText)).isEmpty &&
      markerLetters(_contextText(anchor.afterText)).isEmpty) {
    return anchor.sourceTextHash == text.hash
        ? MarkerLocation(MarkerLocationStatus.found, anchor)
        : MarkerLocation.uncertain;
  }
  if (_unchangedAt(anchor, text)) {
    return MarkerLocation(MarkerLocationStatus.found, anchor);
  }
  final needle = markerLetters(anchor.exactText);
  if (needle.isEmpty) return MarkerLocation.notFound;
  final before = markerLetters(_contextText(anchor.beforeText));
  final after = markerLetters(_contextText(anchor.afterText));
  final candidates = <({int at, int score, int before, int after})>[];
  final letters = text.letters;
  final first = needle.first;
  for (var i = 0; i + needle.length <= letters.length; i++) {
    if (letters[i].key != first) continue;
    var j = 1;
    while (j < needle.length && letters[i + j].key == needle[j]) {
      j++;
    }
    if (j < needle.length) continue;
    var b = 0;
    while (b < before.length &&
        i - 1 - b >= 0 &&
        letters[i - 1 - b].key == before[before.length - 1 - b]) {
      b++;
    }
    var a = 0;
    final end = i + needle.length;
    while (a < after.length &&
        end + a < letters.length &&
        letters[end + a].key == after[a]) {
      a++;
    }
    candidates.add((at: i, score: b + a, before: b, after: a));
  }
  if (candidates.isEmpty) return MarkerLocation.notFound;

  ({int at, int score, int before, int after})? chosen;
  final available = before.length + after.length;
  if (fullContext) {
    // הקשר שנקטע רק כי הפסקה החדשה נגמרת שם.
    bool passes(({int at, int score, int before, int after}) c) =>
        (c.before == before.length || c.at - c.before == 0) &&
        (c.after == after.length ||
            c.at + needle.length + c.after == letters.length) &&
        c.score >= min(markerContextNeeded, available);
    final passing = candidates.where(passes).toList();
    if (available > 0 && passing.length == 1) {
      final best = passing.single;
      final close = candidates.any(
        (c) => c.at != best.at && c.score > best.score - markerContextMargin,
      );
      if (!close) chosen = best;
    }
  } else if (available == 0) {
    // עוגן בלי הקשר (סימון ישן שיובא) נמצא רק במופע יחיד, באותו מקום.
    if (candidates.length == 1 &&
        letters[candidates.single.at].at == anchor.start.grapheme) {
      chosen = candidates.single;
    }
  } else {
    bool passes(({int at, int score, int before, int after}) c) {
      if (available < markerContextNeeded) {
        return c.before == before.length && c.after == after.length;
      }
      final side =
          (before.isNotEmpty &&
              c.before >= min(markerSideNeeded, before.length)) ||
          (after.isNotEmpty && c.after >= min(markerSideNeeded, after.length));
      return c.score >= markerContextNeeded && side;
    }

    final passing = candidates.where(passes).toList();
    if (passing.length == 1) {
      final best = passing.single;
      final close = candidates.any(
        (c) => c.at != best.at && c.score > best.score - markerContextMargin,
      );
      if (!close) chosen = best;
    }
  }
  if (chosen == null) return MarkerLocation.uncertain;
  final bounds = _withEdges(
    anchor.exactText,
    text.graphemes,
    letters[chosen.at].at,
    letters[chosen.at + needle.length - 1].at + 1,
  );
  final range = const ReaderSelectionService().buildRangeAnchor(
    text: sourceText,
    startGrapheme: bounds.start,
    endGrapheme: bounds.end,
    layer: 'source',
    sourceTextHash: anchor.sourceTextHash == null ? null : text.hash,
  );
  return range == null
      ? MarkerLocation.uncertain
      : MarkerLocation(MarkerLocationStatus.found, range);
}

/// פיסוק וגרשיים שבקצות מה שסומן נשארים בסימון כשהם עדיין שם, כדי שהמקום
/// שנמצא יהיה הבחירה עצמה ולא רק האותיות שבה.
({int start, int end}) _withEdges(
  String exactText,
  List<String> graphemes,
  int start,
  int end,
) {
  final exact = exactText.characters.toList();
  final first = exact.indexWhere((g) => _letterKey(g) != null);
  final last = exact.lastIndexWhere((g) => _letterKey(g) != null);
  if (first < 0) return (start: start, end: end);
  final head = exact.sublist(0, first);
  final tail = exact.sublist(last + 1);
  bool matches(List<String> edge, int from) {
    if (from < 0 || from + edge.length > graphemes.length) return false;
    for (var i = 0; i < edge.length; i++) {
      if (graphemes[from + i] != edge[i]) return false;
    }
    return true;
  }

  return (
    start: head.isNotEmpty && matches(head, start - head.length)
        ? start - head.length
        : start,
    end: tail.isNotEmpty && matches(tail, end) ? end + tail.length : end,
  );
}

/// האותיות והספרות של [text], כל אחת בלי הסימנים שעליה. לכל עוגן, חדש או
/// ישן, ולכל טקסט — אותו נרמול.
List<String> markerLetters(String text) => [
  for (final grapheme in text.characters) ?_letterKey(grapheme),
];

String? _letterKey(String grapheme) {
  final key = text_utils.removeAttachedMarks(grapheme);
  return key.isNotEmpty && _isLetter.hasMatch(key) ? key : null;
}

final RegExp _isLetter = RegExp(r'^[\p{L}\p{N}]+$', unicode: true);

/// הקשר שנשמר: הטקסט כפי שהיה; עוגנים ישנים שבהם רק הנרמול נשמר נקראים ממנו.
String _contextText(PluginAnchorContext context) =>
    context.raw.isNotEmpty ? context.raw : context.normalized;

/// הטקסט במקום השמור זהה למה שסומן, וההקשר השמור זהה למה שסביבו: אותו טקסט.
bool _unchangedAt(PluginTextRangeAnchor anchor, _MarkerText text) {
  final graphemes = text.graphemes;
  final start = anchor.start.grapheme;
  final end = anchor.end.grapheme;
  if (start < 0 || end > graphemes.length || start >= end) return false;
  final hash = anchor.sourceTextHash;
  if (hash != null && hash == text.hash) return true;
  if (graphemes.sublist(start, end).join() != anchor.exactText) return false;
  final before = anchor.beforeText;
  final after = anchor.afterText;
  final beforeCount = before.raw.characters.length;
  final afterCount = after.raw.characters.length;
  if (start - beforeCount < 0 || end + afterCount > graphemes.length) {
    return false;
  }
  if (graphemes.sublist(start - beforeCount, start).join() != before.raw ||
      graphemes.sublist(end, end + afterCount).join() != after.raw) {
    return false;
  }
  // הקשר שנקטע בקצה הפסקה תואם רק אם עדיין בקצה.
  if (before.truncatedAtBoundary &&
      beforeCount < before.maxGraphemes &&
      start - beforeCount != 0) {
    return false;
  }
  if (after.truncatedAtBoundary &&
      afterCount < after.maxGraphemes &&
      end + afterCount != graphemes.length) {
    return false;
  }
  return true;
}

/// ניתוח טקסט פסקה לאיתור, נשמר לטקסטים האחרונים: כל הסימונים בפסקה, ובשתי
/// תצוגות, מאותרים מול אותו ניתוח.
class _MarkerText {
  _MarkerText(String text)
    : graphemes = text.characters.toList(growable: false),
      _source = text;

  static final LinkedHashMap<String, _MarkerText> _recent = LinkedHashMap();
  static const int _maxRecent = 16;

  static _MarkerText of(String text) {
    final cached = _recent.remove(text);
    final result = cached ?? _MarkerText(text);
    _recent[text] = result;
    if (_recent.length > _maxRecent) _recent.remove(_recent.keys.first);
    return result;
  }

  final String _source;
  final List<String> graphemes;

  late final List<({String key, int at})> letters = [
    for (var i = 0; i < graphemes.length; i++)
      if (_letterKey(graphemes[i]) case final key?) (key: key, at: i),
  ];

  late final String hash = sha256.convert(utf8.encode(_source)).toString();
}
