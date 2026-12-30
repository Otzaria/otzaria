/// בניית HTML של שורה עם סימון הערות אישיות inline (וקישורי inline קיימים).
///
/// הערה המעוגנת למילים ([PersonalNote.isWordAnchored]) מסומנת בקו תחתון מקווקו
/// סביב הביטוי; הערת-שורה-שלמה מסמנת את כל השורה. הסימון הוא `<a>` עם סכמת
/// `otzaria://note?line=...` ש-[SmartTextWidget] מטפל בה בלחיצה.
library;

import 'package:flutter/material.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/utils/note_anchor_utils.dart';
import 'package:otzaria/personal_notes/utils/note_lost_words.dart';
import 'package:otzaria/text_book/utils/inline_notes_utils.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as text_utils;

String _colorToHex(Color color) {
  final value = color.toARGB32() & 0xFFFFFF;
  return '#${value.toRadixString(16).padLeft(6, '0')}';
}

/// מזריק קישורי inline לפי start/end — על הטקסט השמור, לפני כל הזרקה אחרת.
String injectInlineLinks(String rawLine, List<Link> inlineLinks) {
  if (rawLine.isEmpty || inlineLinks.isEmpty) return rawLine;
  if (rawLine.contains('otzaria://inline-link')) return rawLine;

  final ranges = <HtmlWrapRange>[];
  for (final link in inlineLinks) {
    final start = link.start;
    final end = link.end;
    if (start == null || end == null) continue;
    if (start < 0 || end > rawLine.length || start >= end) continue;
    final url =
        'otzaria://inline-link?path=${Uri.encodeComponent(link.path2)}&index=${link.index2}&ref=${Uri.encodeComponent(link.heRef)}';
    ranges.add(
      HtmlWrapRange(
        start: start,
        end: end,
        openTag: '<a href="$url" style="text-decoration: underline;">',
        closeTag: '</a>',
      ),
    );
  }
  return wrapHtmlRanges(rawLine, ranges);
}

/// בונה את ה-HTML של השורה עם סימוני ההערות — ההזרקה האחרונה.
///
/// [rawLine] - HTML השורה אחרי שאר ההזרקות (כולל [injectInlineLinks]).
/// [sourceLine] - שורת המקור שבה נמדד [PersonalNote.anchorStart].
/// [sourceLines] - שורות הספר שמהן [rawLine] מחובר ב-`<br>`, החל מ-[lineIndex0]:
/// כל הערה מסומנת רק בשורה שלה. בלעדיהן כל `<br>` מפריד שורות.
/// [notesForLine] - ההערות השייכות לשורה זו.
/// [lineIndex0] - אינדקס השורה (0-based), מוטמע ב-URL לטיפול בלחיצה.
/// [underlineColor] - צבע הקו התחתון של ההערה (בד"כ primary של ה-theme).
String buildAnnotatedLineHtml({
  required String rawLine,
  String? sourceLine,
  List<String>? sourceLines,
  required List<PersonalNote> notesForLine,
  required int lineIndex0,
  required Color underlineColor,
  bool replaceHolyNames = false,
}) {
  if (rawLine.isEmpty || notesForLine.isEmpty) return rawLine;
  // כבר סומנה; `note?` ולא `note` — כדי לא לתפוס את otzaria://note-marker.
  if (rawLine.contains('otzaria://note?')) return rawLine;

  // ההערה מדלגת על כל <a> קיים — למניעת <a> מקונן.
  // גוף הערה מוטמעת אינו מוצג בשורה, ולכן גם אינו מסומן.
  final skippedSpans = _mergedSpans([
    ..._anchorElementSpans(rawLine),
    for (final body in inlineNoteBodyRanges(rawLine)) [body.start, body.end],
  ]);
  final hex = _colorToHex(underlineColor);
  // קו מקווקו במקום מנוקד: המיקום משוער, והחלונית מסבירה.
  final estimatedIds = {
    for (final note in notesForLine)
      if (note.isPlaceEstimated) note.id,
  };
  final boundaries = <({int offset, String id, bool opening})>[];
  final segments = _lineSegments(rawLine, sourceLine, sourceLines, lineIndex0);

  void addNoteSpan(int start, int end, String id) {
    for (final gap in _subtractSpans(start, end, skippedSpans)) {
      boundaries.add((offset: gap[0], id: id, opening: true));
      boundaries.add((offset: gap[1], id: id, opening: false));
    }
  }

  for (final note in notesForLine) {
    if (note.pdfAnchor != null) continue;
    if (note.isWordAnchored) {
      // ביטוי שאינו עוד בשורה אינו מסומן; ההערה עצמה נשארת ברשימה.
      final range = _wordsRange(
        note,
        rawLine,
        sourceLine,
        segments,
        wholeLine: sourceLines == null,
      );
      if (range == null) continue;
      final expanded = replaceHolyNames
          ? _expandToHolyName(rawLine, range)
          : range;
      addNoteSpan(expanded.start, expanded.end, note.id);
      continue;
    }
    // כשלא ידוע איזה חלק מהקטע הוא השורה, ההערה נשארת ברשימה בלבד.
    for (final segment in segments) {
      if ((segments.length == 1 || note.coversLine(segment.line + 1)) &&
          !isNoteOnWordsWithin(note, segment.source)) {
        addNoteSpan(segment.start, segment.end, note.id);
      }
    }
  }

  boundaries.sort((a, b) {
    final offsetOrder = a.offset.compareTo(b.offset);
    if (offsetOrder != 0) return offsetOrder;
    return (a.opening ? 1 : 0).compareTo(b.opening ? 1 : 0);
  });
  int lineAt(int offset) =>
      segments.where((s) => s.start <= offset).lastOrNull?.line ?? lineIndex0;
  final ranges = <HtmlWrapRange>[];
  final activeIds = <String>{};
  var cursor = 0;
  for (final boundary in boundaries) {
    if (cursor < boundary.offset && activeIds.isNotEmpty) {
      final ids = activeIds
          .map((id) => '&id=${Uri.encodeComponent(id)}')
          .join();
      final style = activeIds.any(estimatedIds.contains) ? 'dashed' : 'dotted';
      ranges.add(
        HtmlWrapRange(
          start: cursor,
          end: boundary.offset,
          // currentcolor שומר את צבע הטקסט; inherit אינו נתמך ברינדור ה-HTML.
          openTag:
              '<a href="otzaria://note?line=${lineAt(cursor)}$ids" '
              'style="text-decoration: underline; text-decoration-style: $style; '
              'text-decoration-color: $hex; color: currentcolor;">',
          closeTag: '</a>',
        ),
      );
    }
    if (boundary.opening) {
      activeIds.add(boundary.id);
    } else {
      activeIds.remove(boundary.id);
    }
    cursor = boundary.offset;
  }
  return wrapHtmlRanges(rawLine, ranges);
}

/// שורת ספר ומקומה ב-HTML שמוצג; [line] 0-based.
typedef _LineSegment = ({int line, String source, int start, int end});

final RegExp _lineBreak = RegExp(r'<br\s*/?>', caseSensitive: false);

/// שורות הספר שבתוך [rawLine]. ההזרקות אינן מוסיפות `<br>`, ולכן ה-`<br>` של
/// המקור ושל [rawLine] תואמים לפי הסדר; כשאינם, אין דרך לדעת מה מקומה של כל
/// שורה, והרשימה ריקה.
List<_LineSegment> _lineSegments(
  String rawLine,
  String? sourceLine,
  List<String>? sourceLines,
  int lineIndex0,
) {
  final lines = sourceLines ?? (sourceLine ?? rawLine).split(_lineBreak);
  if (lines.length < 2) {
    return [
      (
        line: lineIndex0,
        source: sourceLine ?? lines.firstOrNull ?? rawLine,
        start: 0,
        end: rawLine.length,
      ),
    ];
  }
  final breaks = _lineBreak.allMatches(rawLine).toList();
  final segments = <_LineSegment>[];
  var start = 0, passed = 0;
  for (final (i, line) in lines.indexed) {
    passed += _lineBreak.allMatches(line).length;
    final last = i == lines.length - 1;
    if (last ? passed != breaks.length : passed >= breaks.length) {
      return const [];
    }
    final end = last ? rawLine.length : breaks[passed].start;
    segments.add((line: lineIndex0 + i, source: line, start: start, end: end));
    if (!last) start = breaks[passed++].end;
  }
  return segments;
}

/// המילים של [note] ב-[rawLine]: בשורה שלה, ועם [wholeLine] (כשלא ידוע אם
/// `<br>` מפריד שורות) גם ברצף כולו.
NoteAnchorRange? _wordsRange(
  PersonalNote note,
  String rawLine,
  String? sourceLine,
  List<_LineSegment> segments, {
  required bool wholeLine,
}) {
  NoteAnchorRange? locate(String line, String? source) => locateAnchor(
    rawLine: line,
    anchorText: note.anchorText!,
    prefix: note.anchorPrefix,
    suffix: note.anchorSuffix,
    hintStart: note.anchorStart,
    evidence: note.evidence,
    hintSourceLine: source,
    // בשורת המקור, סימן זהה בלי ההקשר השמור יכול להיות מופע אחר.
    requirePunctuationContext:
        (source == null || source == line) &&
        ((note.anchorPrefix?.isNotEmpty ?? false) ||
            (note.anchorSuffix?.isNotEmpty ?? false)),
  );

  if (segments.length == 1) return locate(rawLine, sourceLine);
  final segment = segments
      .where((s) => note.coversLine(s.line + 1))
      .firstOrNull;
  if (segment != null) {
    final found = locate(
      rawLine.substring(segment.start, segment.end),
      segment.source,
    );
    if (found != null) {
      return NoteAnchorRange(
        segment.start + found.start,
        segment.start + found.end,
      );
    }
  }
  return wholeLine ? locate(rawLine, sourceLine) : null;
}

/// [spans] ממוינים ומאוחדים כשהם חופפים.
List<List<int>> _mergedSpans(List<List<int>> spans) {
  spans.sort((a, b) => a[0].compareTo(b[0]));
  final merged = <List<int>>[];
  for (final span in spans) {
    if (merged.isNotEmpty && span[0] <= merged.last[1]) {
      if (span[1] > merged.last[1]) merged.last[1] = span[1];
    } else {
      merged.add([...span]);
    }
  }
  return merged;
}

/// מחזיר רק הערות של העוגן; קישור ישן בלי מזהים ממשיך להציג את הערות השורה.
List<PersonalNote> personalNotesForPreview(
  String url,
  Iterable<PersonalNote> notes,
) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.scheme != 'otzaria' || uri.host != 'note') return [];
  final line = int.tryParse(uri.queryParameters['line'] ?? '');
  if (line == null || line < 0) return [];
  final ids = uri.queryParametersAll['id']?.toSet();
  return notes
      .where(
        (note) =>
            note.pdfAnchor == null &&
            note.coversLine(line + 1) &&
            (ids == null || ids.contains(note.id)),
      )
      .toList();
}

NoteAnchorRange _expandToHolyName(String rawLine, NoteAnchorRange range) {
  var start = range.start;
  var end = range.end;
  for (final name in text_utils.findReplaceableHolyNames(rawLine)) {
    if (name.start < end && name.end > start) {
      if (name.start < start) start = name.start;
      if (name.end > end) end = name.end;
    }
  }
  return NoteAnchorRange(start, end);
}

/// מחזיר את המקטעים של [start, end) שאינם חופפים לאף אחד מ-[spans]
/// (רשימה ממוינת של [start, end] שאינם חופפים זה לזה).
List<List<int>> _subtractSpans(int start, int end, List<List<int>> spans) {
  final gaps = <List<int>>[];
  int cursor = start;
  for (final span in spans) {
    final s = span[0];
    final e = span[1];
    if (e <= cursor || s >= end) continue; // אין חפיפה עם מה שנותר.
    if (s > cursor) gaps.add([cursor, s]);
    if (e > cursor) cursor = e;
    if (cursor >= end) break;
  }
  if (cursor < end) gaps.add([cursor, end]);
  return gaps;
}

final RegExp _anchorTagRegExp = RegExp(r'<(/?)a\b[^>]*>', caseSensitive: false);

/// טווחי [start, end) של רכיבי `<a>…</a>` החיצוניים ב-[html], ממוינים.
List<List<int>> _anchorElementSpans(String html) {
  final spans = <List<int>>[];
  var depth = 0;
  var openStart = 0;
  for (final match in _anchorTagRegExp.allMatches(html)) {
    if (match.group(1)!.isEmpty) {
      if (depth == 0) openStart = match.start;
      depth++;
    } else if (depth > 0) {
      depth--;
      if (depth == 0) spans.add([openStart, match.end]);
    }
  }
  if (depth > 0) spans.add([openStart, html.length]);
  return spans;
}
