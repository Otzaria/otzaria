import 'dart:collection';
import 'dart:convert';

import 'package:characters/characters.dart';
import 'package:crypto/crypto.dart';
import 'package:otzaria/book_common/text_anchor/anchor_letters.dart';
import 'package:otzaria/book_common/text_anchor/anchor_matcher.dart';
import 'package:otzaria/plugins/models/plugin_reader_selection.dart';
import 'package:otzaria/plugins/models/text_source_map.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';
import 'package:otzaria/plugins/utils/grapheme_occurrences.dart';

/// תוצאת [locateRangeAnchor]. [range] — המיקום בטקסט שנבדק, רק כשנמצא.
class RangeAnchorLocation {
  const RangeAnchorLocation(this.status, [this.range]);

  static const RangeAnchorLocation notFound = RangeAnchorLocation(
    AnchorMatchStatus.notFound,
  );
  static const RangeAnchorLocation uncertain = RangeAnchorLocation(
    AnchorMatchStatus.uncertain,
  );

  final AnchorMatchStatus status;
  final PluginTextRangeAnchor? range;

  bool get found => status == AnchorMatchStatus.found;
}

/// המיקום של [anchor] ב-[sourceText]. העוגן אינו משתנה: הוא הראיה, והמיקום
/// נגזר ממנו לכל טקסט בנפרד. [fullContext] — כמו ב-[matchAnchor].
/// [sameParagraph] — ידוע מהשכנות שזו הפסקה שסומנה, גם אם נערכה.
RangeAnchorLocation locateRangeAnchor(
  PluginTextRangeAnchor anchor,
  String sourceText, {
  bool fullContext = false,
  bool sameParagraph = false,
}) {
  if (sourceText.isEmpty) return RangeAnchorLocation.notFound;
  final text = RangeAnchorText.of(sourceText);
  // אותה פסקה בדיוק: המקום השמור הוא התשובה, ועוגן שאינו מתאר אותה סותר את
  // עצמו. מה שכתוב בו במקום אחר בפסקה אינו מה שסומן.
  if (anchor.sourceTextHash == text.hash) {
    return _describes(anchor, text)
        ? _asSaved(anchor, text)
        : RangeAnchorLocation.uncertain;
  }
  final query = rangeAnchorQuery(anchor);
  // בלי הקשר שנשמר אין ראיה שזו אותה פסקה, אלא אם כולה זהה.
  if (fullContext && query.contextLength == 0) {
    return RangeAnchorLocation.uncertain;
  }
  if (query.needle.isEmpty) {
    return _locatePunctuation(anchor, query, text, fullContext: fullContext);
  }
  final candidates = anchorCandidates(text.letters, query);
  if (!fullContext && _unchangedAt(anchor, text)) {
    // עותק עם אותו הקשר נוסף לפסקה, והמקום השמור יכול להיות של כל אחד מהם.
    final alone =
        candidates.where((c) => anchorHasContext(query, c)).length == 1 ||
        anchor.sourceTextHash == null && _sameOccurrences(anchor, text);
    return alone ? _asSaved(anchor, text) : RangeAnchorLocation.uncertain;
  }
  // מעט אותיות בלי הקשר מצד אחד כתובות גם בפסקה זרה, והן ראיה רק כשהן הפסקה
  // כולה. בייבוא בלי הקשר לא ידוע מה היה סביבן, ונשאר רק המקום המדויק.
  final known = query.contextLength + query.needle.length;
  if (!sameParagraph &&
      (query.before.isEmpty || query.after.isEmpty) &&
      known < anchorContextNeeded &&
      candidates.length == 1 &&
      (query.contextLength == 0
          ? !_atStoredPlace(anchor, query, text, candidates.single)
          : text.letters.length != known)) {
    return RangeAnchorLocation.uncertain;
  }
  final result = matchAnchor(
    text.letters,
    query,
    fullContext: fullContext,
    candidates: candidates,
  );
  final match = result.match;
  if (match == null) return RangeAnchorLocation(result.status);
  final bounds = _withEdges(
    anchor.exactText,
    text.graphemes,
    text.letters.starts[match.first],
    text.letters.ends[match.last - 1],
  );
  return _at(anchor, text, bounds.start, bounds.end);
}

/// המילה היחידה [match] במקום שנשמר, כשהעוגן נשמר בלי הקשר; מה שידוע שהיה
/// הפסקה כולה צריך להיות הפסקה כולה.
bool _atStoredPlace(
  PluginTextRangeAnchor anchor,
  AnchorQuery query,
  RangeAnchorText text,
  AnchorCandidate match,
) =>
    text.letters.starts[match.first] == anchor.start.grapheme &&
    (anchor.start.grapheme != 0 || text.letters.length == query.needle.length);

/// [anchor] כחיפוש לפי אותיות.
AnchorQuery rangeAnchorQuery(PluginTextRangeAnchor anchor) => AnchorQuery(
  before: _contextText(anchor.beforeText),
  text: anchor.exactText,
  after: _contextText(anchor.afterText),
  atStart: anchor.start.grapheme == 0,
  atEnd:
      anchor.afterText.truncatedAtBoundary &&
      anchor.afterText.maxGraphemes > 0 &&
      _contextText(anchor.afterText).isEmpty,
);

/// סימון של פיסוק בלבד: אותם תווים בדיוק, ולפי ההקשר שסביבם.
RangeAnchorLocation _locatePunctuation(
  PluginTextRangeAnchor anchor,
  AnchorQuery query,
  RangeAnchorText text, {
  required bool fullContext,
}) {
  final exact = anchor.exactText.characters.toList();
  final graphemes = text.graphemes;
  final places = <int>[];
  final candidates = <AnchorCandidate>[];
  for (var i = 0; i + exact.length <= graphemes.length; i++) {
    var j = 0;
    while (j < exact.length && graphemes[i + j] == exact[j]) {
      j++;
    }
    if (j < exact.length) continue;
    final at = text.letters.indexAt(i);
    places.add(i);
    candidates.add(anchorContextAt(text.letters, query, at, at));
  }
  final result = matchAnchor(
    text.letters,
    query,
    candidates: candidates,
    fullContext: fullContext,
  );
  final match = result.match;
  if (match == null || query.contextLength == 0) {
    if (!fullContext && candidates.length == 1 && _unchangedAt(anchor, text)) {
      return _asSaved(anchor, text);
    }
    return candidates.isEmpty
        ? RangeAnchorLocation.notFound
        : RangeAnchorLocation.uncertain;
  }
  final start = places[candidates.indexOf(match)];
  return _at(anchor, text, start, start + exact.length);
}

/// [anchor] במקום שנשמר, שאומת לפי הגרפמות. שאר יחידות המידה נגזרות מהן: עוגן
/// מיובא יכול לסתור את עצמו ביניהן.
RangeAnchorLocation _asSaved(
  PluginTextRangeAnchor anchor,
  RangeAnchorText text,
) {
  bool agrees(PluginTextOffset offset) {
    final before = text.source.characters.take(offset.grapheme).string;
    return before.length == offset.utf16 &&
        before.runes.length == offset.codePoint;
  }

  return agrees(anchor.start) && agrees(anchor.end)
      ? RangeAnchorLocation(AnchorMatchStatus.found, anchor)
      : _at(anchor, text, anchor.start.grapheme, anchor.end.grapheme);
}

RangeAnchorLocation _at(
  PluginTextRangeAnchor anchor,
  RangeAnchorText text,
  int start,
  int end,
) {
  final range = const ReaderSelectionService().buildRangeAnchor(
    text: text.source,
    startGrapheme: start,
    endGrapheme: end,
    layer: 'source',
    sourceTextHash: anchor.sourceTextHash == null ? null : text.hash,
    normalizationProfile: anchor.normalizationProfile,
  );
  return range == null
      ? RangeAnchorLocation.uncertain
      : RangeAnchorLocation(AnchorMatchStatus.found, range);
}

/// פיסוק וגרשיים שבקצות הטקסט המעוגן נשארים בטווח כשהם עדיין שם, כדי שהמקום
/// שנמצא יהיה הבחירה עצמה ולא רק האותיות שבה.
({int start, int end}) _withEdges(
  String exactText,
  List<String> graphemes,
  int start,
  int end,
) {
  final exact = exactText.characters.toList();
  final letters = AnchorLetters.ofGraphemes(exact);
  final head = exact.sublist(0, letters.starts.first);
  final tail = exact.sublist(letters.ends.last);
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

/// הקשר שנשמר: הטקסט כפי שהיה; עוגנים ישנים שבהם רק הנרמול נשמר נקראים ממנו.
String _contextText(PluginAnchorContext context) =>
    context.raw.isNotEmpty ? context.raw : context.normalized;

/// [PluginTextRangeAnchor.exactText] הוא הטקסט שבמקום השמור.
bool _describes(PluginTextRangeAnchor anchor, RangeAnchorText text) {
  final start = anchor.start.grapheme, end = anchor.end.grapheme;
  return start >= 0 &&
      start < end &&
      end <= text.graphemes.length &&
      text.graphemes.getRange(start, end).join() == anchor.exactText;
}

/// בפסקה אותו מספר מופעים של הטקסט כמו כשהעוגן נשמר, והוא אותו אחד מהם.
bool _sameOccurrences(PluginTextRangeAnchor anchor, RangeAnchorText text) {
  final places = findGraphemeOccurrences(
    text.graphemes,
    anchor.exactText.characters.toList(),
  );
  return places.length == anchor.occurrenceCountInSection &&
      places[anchor.occurrenceIndexInSection] == anchor.start.grapheme;
}

/// הטקסט במקום השמור זהה לעוגן, וההקשר השמור זהה למה שסביבו: אותו טקסט.
bool _unchangedAt(PluginTextRangeAnchor anchor, RangeAnchorText text) {
  final graphemes = text.graphemes;
  final start = anchor.start.grapheme;
  final end = anchor.end.grapheme;
  if (!_describes(anchor, text)) return false;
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

/// ניתוח טקסט פסקה לאיתור, נשמר לטקסטים האחרונים: כל העוגנים בפסקה, ובשתי
/// תצוגות, מאותרים מול אותו ניתוח.
class RangeAnchorText {
  RangeAnchorText._(this.source)
    : graphemes = source.characters.toList(growable: false);

  static final LinkedHashMap<String, RangeAnchorText> _recent = LinkedHashMap();
  static const int _maxRecent = 16;

  static RangeAnchorText of(String text) {
    final result = _recent.remove(text) ?? RangeAnchorText._(text);
    _recent[text] = result;
    if (_recent.length > _maxRecent) _recent.remove(_recent.keys.first);
    return result;
  }

  final String source;
  final List<String> graphemes;

  late final AnchorLetters letters = AnchorLetters.ofGraphemes(graphemes);

  late final String hash = hashOf(source);

  /// ה-`sourceTextHash` של עוגן ב-[text].
  static String hashOf(String text) =>
      sha256.convert(utf8.encode(text)).toString();
}
