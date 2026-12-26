import 'dart:convert';

import 'package:characters/characters.dart';
import 'package:crypto/crypto.dart';
import 'package:otzaria/book_common/range_edit/text_range_edit.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/services/marker_locator.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';

/// מתאם בין סימון לבין [TextRangeEdit]: המקטע הראשון והאחרון הם פסקאות 0
/// ו-1, והמקטעים שביניהם נשמרים כמות שהם. הסימון שומר graphemes, העורך utf16.
class MarkerRangeEdit {
  MarkerRangeEdit._(this.mark, this.range, this._sources);

  /// null כשהסימון אינו תואם עוד את טקסט המקור.
  static MarkerRangeEdit? of(
    MarkerHighlight original, {
    required String firstSource,
    required String lastSource,
  }) {
    if (original.segments.isEmpty) return null;
    // הגבולות לעריכה הם המקום של הסימון בטקסט הזה; סימון שלא נמצא בו אינו
    // נערך, כדי שהעורך לא ייפתח על מילים אחרות.
    final located = [...original.segments];
    final edges = {0: firstSource, located.length - 1: lastSource};
    for (final MapEntry(key: i, value: source) in edges.entries) {
      final location = locateMarkerSegment(located[i], source);
      if (!location.found) return null;
      located[i] = located[i].copyWith(range: location.range);
    }
    final mark = original.copyWith(segments: located);
    final head = mark.segments.first;
    final tail = mark.segments.last;
    final single = mark.segments.length == 1;
    final sources = single ? [firstSource] : [firstSource, lastSource];
    bool fits(MarkerSegment segment, String source) =>
        segment.start >= 0 &&
        segment.start < segment.end &&
        segment.end <= source.characters.length &&
        source.characters
            .getRange(segment.start, segment.end)
            .string
            .trim()
            .isNotEmpty;
    if (!fits(head, firstSource) || (!single && !fits(tail, lastSource))) {
      return null;
    }
    final range = TextRangeEdit(
      paragraphCount: sources.length,
      paragraphAt: (index) => sources[index],
      start: (paragraph: 0, offset: _utf16(firstSource, head.start)),
      end: (
        paragraph: sources.length - 1,
        offset: _utf16(sources.last, tail.end),
      ),
      crossParagraphs: !single,
    );
    return MarkerRangeEdit._(mark, range, sources);
  }

  final MarkerHighlight mark;
  final TextRangeEdit range;
  final List<String> _sources;

  bool get changed => range.changed;

  /// המקטעים החדשים, או null כשאי אפשר לעגן אותם.
  List<MarkerSegment>? buildSegments() {
    final segments = mark.segments;
    final start = range.start;
    final end = range.end;
    final startG = _grapheme(_sources[start.paragraph], start.offset);
    final endG = _grapheme(_sources[end.paragraph], end.offset);
    if (start.paragraph == end.paragraph) {
      // הטווח בפסקה אחת: נשאר רק המקטע שלה.
      final base = start.paragraph == 0 ? segments.first : segments.last;
      final only = _rebuilt(base, _sources[start.paragraph], startG, endG);
      return only == null ? null : [only];
    }
    final head = _rebuilt(
      segments.first,
      _sources.first,
      startG,
      startG < segments.first.end
          ? segments.first.end
          : _lastWordEnd(_sources.first),
    );
    final tail = _rebuilt(
      segments.last,
      _sources.last,
      endG > segments.last.start
          ? segments.last.start
          : _firstWordStart(_sources.last),
      endG,
    );
    if (head == null || tail == null) return null;
    // הגבולות נקבעו במקום הנוכחי, והוא נעשה למקור של כל המקטעים.
    return [
      head,
      for (final middle in segments.sublist(1, segments.length - 1))
        middle.rebased(),
      tail,
    ];
  }

  /// הטקסט המוצג ברשימה, כמו בסימון חדש.
  static String textOf(List<MarkerSegment> segments) => segments
      .map((segment) => segment.range.exactText)
      .join(' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static MarkerSegment? _rebuilt(
    MarkerSegment segment,
    String source,
    int start,
    int end,
  ) {
    final range = const ReaderSelectionService().buildRangeAnchor(
      text: source,
      startGrapheme: start,
      endGrapheme: end,
      layer: 'source',
      sourceTextHash: sha256.convert(utf8.encode(source)).toString(),
    );
    return range == null
        ? null
        : segment.copyWith(range: range, status: MarkerAnchorStatus.active);
  }

  static int _utf16(String source, int grapheme) =>
      source.characters.take(grapheme).string.length;

  static int _grapheme(String source, int utf16) =>
      source.substring(0, utf16.clamp(0, source.length)).characters.length;

  static int _lastWordEnd(String source) =>
      source.trimRight().characters.length;

  static int _firstWordStart(String source) =>
      source.characters.length - source.trimLeft().characters.length;
}
