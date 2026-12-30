/// כלים לטיפול בהערות שוליים inline שמקודדות בתוכן השורה כ-HTML:
///   <sup class="footnote-marker">marker</sup><i class="footnote">body</i>
///
/// בספרי המסד (סכמה 7) הגוף בטבלת `line_note` ([BookNotes]) ובשורה נשאר רק
/// ה-<sup>; כל פונקציה מאחדת את שני המקורות.
library;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:otzaria/book_common/utils/link_anchor_markers.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/divine_names/utils/divine_name_markers.dart';
import 'package:otzaria/printing/print_content_models.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_book/utils/numbered_note_markers.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show HolyNameStyle, stripHtmlIfNeeded;

final RegExp _footnoteBodyRegExp = RegExp(
  r'<i\b[^>]*\bclass\s*=\s*"[^"]*\bfootnote\b[^"]*"[^>]*>(.*?)</i>',
  caseSensitive: false,
  dotAll: true,
);

final RegExp _footnoteMarkerRegExp = RegExp(
  r'<sup\b[^>]*\bfootnote-marker\b[^>]*>.*?</sup>',
  caseSensitive: false,
  dotAll: true,
);

final RegExp _footnoteBodyStartRegExp = RegExp(
  r'\s*<i\b[^>]*\bclass\s*=\s*"[^"]*\bfootnote\b',
  caseSensitive: false,
);

const String _supCloseTag = '</sup>';

// נמנע מהקצאת קידומת של כל השורה עבור כל הערה.
int _precedingSupClose(String html, int bodyStart) {
  final lastStart = bodyStart - _supCloseTag.length;
  return lastStart < 0 ? -1 : html.lastIndexOf(_supCloseTag, lastStart);
}

/// סימוני ה-<sup> שגוף ההערה שלהם הוצא לטבלה — כל אחד בלי גוף צמוד אחריו.
/// לפי החוזה, ה-k-י מהם שייך להערה ה-k-ית שיש לה marker.
List<Match> _strippedMarkers(String html) => [
  for (final match in _footnoteMarkerRegExp.allMatches(html))
    if (_footnoteBodyStartRegExp.matchAsPrefix(html, match.end) == null) match,
];

/// ה-inner HTML של [_strippedMarkers], לפי הסדר: הסימן של ההערה ה-k-ית שיש לה
/// `line_note.hasMarker` (המחולל מוודא שהוא זהה לסימן המקורי).
List<String> bookNoteMarkers(String html) => [
  for (final match in _strippedMarkers(html))
    match[0]!.substring(
      match[0]!.indexOf('>') + 1,
      match[0]!.length - _supCloseTag.length,
    ),
];

final _supRegExp = RegExp(
  r'<sup\b[^>]*>.*?</sup>',
  caseSensitive: false,
  dotAll: true,
);

// תג footnote בתוך הסמן שייך לסמן, ולא לגוף הערה שכבר שוחזר.
Iterable<Match> _footnoteBodies(String html) sync* {
  final markers = _supRegExp.allMatches(html).iterator;
  var marker = markers.moveNext() ? markers.current : null;
  for (final body in _footnoteBodyRegExp.allMatches(html)) {
    while (marker != null && marker.end <= body.start) {
      marker = markers.moveNext() ? markers.current : null;
    }
    if (marker == null || body.start < marker.start) yield body;
  }
}

/// הערות הטבלה של שורה, בסדר הקריאה.
List<BookNote> _dbNotesAt(BookNotes? dbNotes, int lineIndex) =>
    dbNotes == null || lineIndex < 0 ? const [] : dbNotes.notesAt(lineIndex);

String _previewAnchor(String marker, int lineIndex, int noteIndex) =>
    '<a class="book-note-marker" '
    'href="otzaria://book-note?line=$lineIndex&note=$noteIndex">'
    '$marker</a>';

/// הופך את סימוני ההערות המוטמעים לקישורי-ריחוף, בלי לשנות את הטקסט הגלוי.
/// [dbNotes] — הערות הטבלה; ה-href ממספר אותן אחרי הערות ה-inline של השורה.
String addInlineNotePreviewLinks(
  String html, {
  required int lineIndex,
  BookNotes? dbNotes,
}) {
  if (!html.contains('footnote')) return html;

  final replacements = <({int start, int end, String value})>[];
  var noteIndex = 0;
  for (final bodyMatch in _footnoteBodies(html)) {
    final closeIndex = _precedingSupClose(html, bodyMatch.start);
    if (closeIndex < 0 ||
        html
            .substring(closeIndex + _supCloseTag.length, bodyMatch.start)
            .trim()
            .isNotEmpty) {
      noteIndex++;
      continue;
    }
    final openIndex = html.lastIndexOf('<sup', closeIndex);
    final contentStart = openIndex < 0 ? -1 : html.indexOf('>', openIndex) + 1;
    if (openIndex < 0 || contentStart <= openIndex) {
      noteIndex++;
      continue;
    }
    final marker = html.substring(contentStart, closeIndex);
    replacements.add((
      start: openIndex,
      end: closeIndex + _supCloseTag.length,
      value: _previewAnchor(marker, lineIndex, noteIndex),
    ));
    noteIndex++;
  }

  final lineNotes = _dbNotesAt(dbNotes, lineIndex);
  if (lineNotes.isNotEmpty) {
    final anchored = [
      for (var i = 0; i < lineNotes.length; i++)
        if (lineNotes[i].marker != null) i,
    ];
    final markers = _strippedMarkers(html);
    for (var k = 0; k < markers.length && k < anchored.length; k++) {
      final match = markers[k];
      final sup = match[0]!;
      final marker = sup.substring(
        sup.indexOf('>') + 1,
        sup.length - _supCloseTag.length,
      );
      replacements.add((
        start: match.start,
        end: match.end,
        value: _previewAnchor(marker, lineIndex, noteIndex + anchored[k]),
      ));
    }
    replacements.sort((a, b) => a.start.compareTo(b.start));
  }

  if (replacements.isEmpty) return html;

  // החלפה קדימה במעבר יחיד, בלי לייצר מחרוזת חדשה לכל הערה.
  final result = StringBuffer();
  var writtenUntil = 0;
  for (final replacement in replacements) {
    if (replacement.start < writtenUntil) {
      // HTML פגום עם מקטעי החלפה חופפים: לשמור את מסלול התאימות.
      var fallback = html;
      for (final item in replacements.reversed) {
        fallback = fallback.replaceRange(item.start, item.end, item.value);
      }
      return fallback;
    }
    result
      ..write(html.substring(writtenUntil, replacement.start))
      ..write(replacement.value);
    writtenUntil = replacement.end;
  }
  result.write(html.substring(writtenUntil));
  return result.toString();
}

/// העיטור המשותף לתצוגה, לשחזור בחירה ולחיתוך HTML להעתקה.
String decorateNoteMarkers(
  String html, {
  required int lineIndex,
  required BookNotes dbNotes,
  bool numberedLinks = false,
  bool chavrutaBerakhot = false,
  String? sourceLine,
}) {
  var result = addInlineNotePreviewLinks(
    html,
    lineIndex: lineIndex,
    dbNotes: dbNotes,
  );
  if (numberedLinks) {
    result = addNumberedNoteMarkerLinks(result, lineIndex: lineIndex);
  }
  return chavrutaBerakhot
      ? markChavrutaPlainNoteMarkers(
          result,
          sourceLine: sourceLine ?? html,
          notes: dbNotes.notesAt(lineIndex),
        )
      : result;
}

/// עיבוד גוף ההערה [note] (מיקום ב-`notesAt`) של שורה [lineIndex] מהטבלה, למשל
/// הזרקת חלקי עוגני הקישורים שבו.
typedef BookNoteBodyDecorator = String Function(
  int lineIndex,
  int note,
  String body,
);

/// מחזיר את תוכן ההערה שאליה מפנה [url] — מהשורה או מהטבלה ([dbNotes]).
String? inlineNoteFromPreviewUrl(
  List<String> content,
  String url, {
  BookNotes? dbNotes,
  BookNoteBodyDecorator? decorateBody,
}) {
  final uri = Uri.tryParse(url);
  if (uri?.scheme != 'otzaria' || uri?.host != 'book-note') return null;
  final lineIndex = int.tryParse(uri!.queryParameters['line'] ?? '');
  final noteIndex = int.tryParse(uri.queryParameters['note'] ?? '');
  if (lineIndex == null || noteIndex == null || lineIndex < 0) return null;
  if (lineIndex >= content.length && _dbNotesAt(dbNotes, lineIndex).isEmpty) {
    return null;
  }
  final lineNotes = notesForLines(
    content,
    [lineIndex],
    dbNotes: dbNotes,
    decorateBody: decorateBody,
  );
  if (noteIndex < 0 || noteIndex >= lineNotes.length) return null;
  return lineNotes[noteIndex];
}

/// טווחי גופי ההערות המוטמעות ב-[html], שהתצוגה מסירה מהשורה.
List<({int start, int end})> inlineNoteBodyRanges(String html) => [
  if (html.contains('footnote'))
    for (final body in _footnoteBodies(html))
      (start: body.start, end: body.end),
];

/// מסיר את גוף ההערות (<i class="footnote">...</i>) משורה אחת.
/// משאיר את ה-<sup> במקומו כעוגן ויזואלי לאיפה הייתה ההערה.
String stripInlineNotes(String html, {List<int>? sourceOffsets}) {
  if (!html.contains('footnote')) return html;
  StringBuffer? result;
  var last = 0;
  var written = 0;
  void copy(int end) {
    (result ??= StringBuffer()).write(html.substring(last, end));
    sourceOffsets?.setRange(written, written + end - last, sourceOffsets, last);
    written += end - last;
  }

  for (final body in _footnoteBodies(html)) {
    copy(body.start);
    last = body.end;
  }
  if (result == null) return html;
  copy(html.length);
  if (sourceOffsets != null) sourceOffsets.length = written;
  return result.toString();
}

final _exportNoteKeyword = RegExp('footnote', caseSensitive: false);

bool _hasFootnoteClass(dom.Element element) =>
    element.classes.any((name) => name.toLowerCase() == 'footnote');

/// מיקומי הערות לייצוא ב-HTML אחרי החלת הפרופיל, כולל גופים עם תגיות מקוננות.
List<PrintBookNote> bookNotesForExport(String html) {
  if (!_exportNoteKeyword.hasMatch(html)) return const [];
  final fragment = html_parser.parseFragment(html, generateSpans: true);
  final markers = [
    for (final marker in fragment.querySelectorAll('sup'))
      if (marker.sourceSpan != null && marker.endSourceSpan != null)
        (
          start: marker.sourceSpan!.start.offset,
          end: marker.endSourceSpan!.end.offset,
        ),
  ]..sort((a, b) => a.end.compareTo(b.end));
  final bodies = [
    for (final body in fragment.querySelectorAll('i'))
      if (_hasFootnoteClass(body) &&
          body.sourceSpan != null &&
          body.endSourceSpan != null)
        (
          start: body.sourceSpan!.start.offset,
          end: body.endSourceSpan!.end.offset,
        ),
  ]..sort((a, b) => a.start.compareTo(b.start));

  final notes = <PrintBookNote>[];
  var markerIndex = 0;
  var previousBodyEnd = 0;
  for (final body in bodies) {
    if (body.start < previousBodyEnd) continue;
    while (markerIndex < markers.length &&
        markers[markerIndex].end <= body.start) {
      markerIndex++;
    }
    final marker = markerIndex > 0 ? markers[markerIndex - 1] : null;
    if (markerIndex < markers.length &&
        markers[markerIndex].start < body.start) {
      continue; // גוף בתוך סמן שייך לסמן.
    }
    final hasMarker =
        marker != null &&
        marker.start >= previousBodyEnd &&
        html
            .substring(marker.end, body.start)
            .replaceAll(_inlineCloseTag, '')
            .trim()
            .isEmpty;
    notes.add((
      start: body.start,
      end: body.end,
      markerStart: hasMarker ? marker.start : null,
      markerEnd: hasMarker ? marker.end : null,
    ));
    previousBodyEnd = body.end;
  }
  return notes;
}

/// מטקסט שעבר פרופיל ייצוא מסיר רק את גופי ההערות.
String stripBookNotesForExport(String html, [List<PrintBookNote>? notes]) {
  notes ??= bookNotesForExport(html);
  if (notes.isEmpty) return html;
  final line = StringBuffer();
  var from = 0;
  for (final note in notes) {
    line.write(html.substring(from, note.start));
    from = note.end;
  }
  return (line..write(html.substring(from))).toString();
}

/// גוף ההערה עם סימן המקור שלה בייצוא טקסט או PDF.
String bookNotePlainText(String html, PrintBookNote note) {
  final marker = note.markerStart == null
      ? ''
      : html.substring(note.markerStart!, note.markerEnd!);
  final body = html.substring(note.start, note.end);
  return stripHtmlIfNeeded('$marker $body').trim();
}

final _noteMarkerKeyword = RegExp(
  '(?:footnote|book-note)-marker|$storedNumberedNoteMarkerClass',
  caseSensitive: false,
);
final _noteMarkerRegExp = RegExp(
  ' ?(?:<span class="$storedNumberedNoteMarkerClass">'
  r'(?:<a class="numbered-note-marker"[^>]*>[^<]*</a>|[^<]*)</span>|'
  r'<a class="book-note-marker"'
  r'(?: href="otzaria://book-note\?line=\d+&(?:amp;)?note=\d+")?>.*?</a>|'
  r'''(<sup(?=\s)(?:[^<>"']|"[^"]*"|'[^']*')*>).*?</sup\s*>)''',
  caseSensitive: false,
  dotAll: true,
);

bool _isNoteMarker(Match match) {
  final tag = match[1];
  if (tag == null || tag == '<sup class="footnote-marker">') return true;
  if (!_noteMarkerKeyword.hasMatch(tag)) return false;
  final element = html_parser.parseFragment(tag).children.singleOrNull;
  return element?.classes.any(
        (token) => token.toLowerCase() == 'footnote-marker',
      ) ==
      true;
}

/// עוטף כל ציון הערה ב-[open] וב-[close], כדי לאתר אותו אחרי העיבוד.
String tagFootnoteMarkers(String html, String open, String close) {
  if (!_noteMarkerKeyword.hasMatch(html)) return html;
  return html.replaceAllMapped(_noteMarkerRegExp, (match) {
    final marker = match[0]!;
    if (!_isNoteMarker(match)) return marker;
    final space = marker.startsWith(' ') ? ' ' : '';
    return '$space$open${marker.substring(space.length)}$close';
  });
}

/// מסיר ציוני הערות מזוהים ומשאיר רווח קיים אם אחריו בא טקסט.
String removeFootnoteMarkers(String html, {List<int>? sourceOffsets}) {
  if (!_noteMarkerKeyword.hasMatch(html)) return html;
  StringBuffer? result;
  var written = 0;
  void copy(int start, int end) {
    (result ??= StringBuffer()).write(html.substring(start, end));
    sourceOffsets?.setRange(
      written,
      written + end - start,
      sourceOffsets,
      start,
    );
    written += end - start;
  }

  var last = 0;
  for (final marker in _noteMarkerRegExp.allMatches(html)) {
    if (!_isNoteMarker(marker)) continue;
    final keepSpace =
        marker[0]!.startsWith(' ') &&
        marker.end < html.length &&
        html[marker.end].trim().isNotEmpty;
    copy(last, keepSpace ? marker.start + 1 : marker.start);
    last = marker.end;
  }
  if (result == null) return html;
  copy(last, html.length);
  sourceOffsets?.length = written;
  return result.toString();
}

/// מסיר גם את אות ההפניה וגם את גוף ההערה — לחיפוש ולאינדוקס, שבהם תגי ה-HTML
/// נמחקים והשאריות היו נשארות כטקסט חשוף שמזהם את התוצאות.
/// אות ההפניה מפרידה מילים באינדקס, ולכן במקומה נשאר רווח.
String stripInlineNotesForSearch(String html) {
  if (!html.contains('footnote')) return html;
  return html
      .replaceAll(_footnoteMarkerRegExp, ' ')
      .replaceAll(_footnoteBodyRegExp, '');
}

/// מסיר מהכותרת את סימוני ההערות ואת גופן, בלי לשנות את עיצוב שאר הכותרת.
String stripInlineNotesFromHeading(String html) {
  if (!html.contains('footnote')) return html;
  // גוף הערה עשוי להכיל <i> מקונן, ולכן אינו ניתן להסרה ב-regex שטוח.
  final fragment = html_parser.parseFragment(html);
  final notes = fragment.querySelectorAll('sup.footnote-marker, i.footnote');
  if (notes.isEmpty) return html;
  for (final note in notes) {
    note.remove();
  }
  return fragment.outerHtml;
}

/// בודק אם הספר מכיל לפחות שורה אחת עם הערה — בשורה או בטבלה ([dbNotes]).
bool hasInlineNotes(List<String> content, {BookNotes? dbNotes}) {
  if (dbNotes != null && !dbNotes.isEmpty) return true;
  for (final line in content) {
    if (line.contains('footnote') && _footnoteBodies(line).isNotEmpty) {
      return true;
    }
  }
  return false;
}

/// ההערות של השורות [indexes]: ה-<sup> הצמוד (אם יש) ואחריו הגוף; הערות הטבלה
/// ([dbNotes]) באות אחרי הערות השורה, וגופן עובר דרך [decorateBody].
List<String> notesForLines(
  List<String> content,
  Iterable<int> indexes, {
  BookNotes? dbNotes,
  BookNoteBodyDecorator? decorateBody,
}) => [
  for (final note in notesWithSourceForLines(
    content,
    indexes,
    dbNotes: dbNotes,
    decorateBody: decorateBody,
  ))
    note.html,
];

/// אותן הערות, עם אינדקס שורת המקור של כל אחת.
Iterable<BookNoteWithSource> notesWithSourceForLines(
  List<String> content,
  Iterable<int> indexes, {
  BookNotes? dbNotes,
  BookNoteBodyDecorator? decorateBody,
}) sync* {
  for (final idx in indexes) {
    if (idx < 0) continue;
    if (idx < content.length && content[idx].contains('footnote')) {
      final line = content[idx];
      for (final iMatch in _footnoteBodies(line)) {
        yield (lineIndex: idx, html: _inlineNoteHtml(line, iMatch));
      }
    }
    for (final (position, note) in _dbNotesAt(dbNotes, idx).indexed) {
      final body = bookNoteBodyWithDivineNames(dbNotes!, idx, note);
      yield (
        lineIndex: idx,
        html: BookNotes.toInlineHtml(
          note,
          body: decorateBody?.call(idx, position, body) ?? body,
        ),
      );
    }
  }
}

// lastIndexOf ולא regex עם $: אחרת נצמד רצף של <sup>-ים קודמים עם התוכן שביניהם.
String _inlineNoteHtml(String line, Match iMatch) {
  final body = iMatch.group(1) ?? '';
  final closeIdx = _precedingSupClose(line, iMatch.start);
  if (closeIdx >= 0) {
    final tail = line.substring(closeIdx + _supCloseTag.length, iMatch.start);
    if (tail.trim().isEmpty) {
      final openIdx = line.lastIndexOf('<sup', closeIdx);
      if (openIdx >= 0) {
        final supTag = line.substring(openIdx, closeIdx + _supCloseTag.length);
        return '$supTag $body';
      }
    }
  }
  return body;
}

/// מחזיר לשורה את גופי ההערות מהטבלה, כל אחד באופסט `charPos` שלו (והערה בלי
/// מיקום — אחרי ה-<sup> שלה או בסוף). שורה שכבר יש בה גוף הערה לא משתנה.
/// [bodyOf] — גוף חלופי להערה, למשל עם סמני שמות הקודש.
String rehydrateInlineNotes(
  String line,
  List<BookNote> notes, {
  String Function(BookNote note)? bodyOf,
}) {
  if (notes.isEmpty || _footnoteBodies(line).isNotEmpty) return line;
  final markers = _strippedMarkers(line);
  final rawPoints = _rawInsertionPoints(
    line,
    notes.where((note) => note.charPos >= 0).map((note) => note.charPos),
  );
  final inserts = <({int at, int order, String html})>[];
  var anchoredSeen = 0;
  for (var order = 0; order < notes.length; order++) {
    final note = notes[order];
    int at;
    if (note.charPos >= 0) {
      final raw = rawPoints[note.charPos]!;
      final marker = note.marker != null && anchoredSeen < markers.length
          ? markers[anchoredSeen]
          : null;
      // הסריקה הגלויה יכולה להיעצר לפני תגי פתיחה שמקדימים סמן ריק.
      at =
          marker != null &&
              raw < marker.end &&
              (raw >= marker.start || _onlyTagsBetween(line, raw, marker.start))
          ? _afterInlineClosings(line, marker.end)
          : raw;
    } else if (note.marker != null && anchoredSeen < markers.length) {
      at = markers[anchoredSeen].end;
    } else {
      at = line.length;
    }
    if (note.marker != null) anchoredSeen++;
    if (order > 0 &&
        note.charPos >= 0 &&
        notes[order - 1].charPos == note.charPos &&
        inserts.last.at > at) {
      at = inserts.last.at;
    }
    inserts.add((
      at: at,
      order: order,
      html: _footnoteHtml(bodyOf?.call(note) ?? note.body),
    ));
  }
  inserts.sort(
    (a, b) => a.at != b.at ? a.at.compareTo(b.at) : a.order.compareTo(b.order),
  );
  final out = StringBuffer();
  var last = 0;
  for (final insert in inserts) {
    out
      ..write(line.substring(last, insert.at))
      ..write(insert.html);
    last = insert.at;
  }
  out.write(line.substring(last));
  return out.toString();
}

bool _onlyTagsBetween(String html, int from, int end) {
  var at = from;
  while (at < end) {
    if (html.codeUnitAt(at) != 0x3C) return false;
    final close = html.indexOf('>', at);
    if (close < 0 || close >= end) return false;
    at = close + 1;
  }
  return at == end;
}

final _inlineCloseTag = RegExp(
  r'</(?:b|i|em|strong|u|s|strike|span|sup|sub|small|big|font|del|ins|a|abbr|acronym|cite|code|dfn|kbd|q|samp|tt|var|mark|bdi|bdo|ruby|rt|rp)\s*>',
  caseSensitive: false,
);

@visibleForTesting
int debugInlineNoteScanChars = 0;

/// ממפה רק אופסטים מבוקשים, בסריקה משותפת בלי לספור תגי HTML.
Map<int, int> _rawInsertionPoints(String html, Iterable<int> offsets) {
  final sorted = offsets.toSet().toList()..sort();
  if (sorted.isEmpty) return const {};
  final superscripts = _supRegExp.allMatches(html).toList(growable: false);
  final points = <int, int>{};
  var seen = 0;
  var i = 0;
  var supIndex = 0;
  final len = html.length;
  for (final visible in sorted) {
    while (i < len && seen < visible) {
      final previous = i;
      final unit = html.codeUnitAt(i);
      if (unit == 0x3C) {
        final close = html.indexOf('>', i);
        i = close < 0 ? len : close + 1;
      } else {
        if (unit == 0x26) {
          var end = i + 1;
          final limit = i + 10 < len ? i + 10 : len;
          while (end < limit && html.codeUnitAt(end) != 0x3B) {
            end++;
          }
          i = end < limit ? end + 1 : i + 1;
        } else {
          i++;
        }
        seen++;
      }
      assert(() {
        debugInlineNoteScanChars += i - previous;
        return true;
      }());
    }
    if (seen < visible) {
      points[visible] = len;
      continue;
    }
    while (supIndex < superscripts.length && superscripts[supIndex].end <= i) {
      supIndex++;
    }
    // הקפיצה מעבר ל-sup אינה מקדמת את הסורק: התווים שבתוכו עדיין נספרים.
    final sup = supIndex < superscripts.length ? superscripts[supIndex] : null;
    final at = sup != null && sup.start < i ? sup.end : i;
    points[visible] = _afterInlineClosings(html, at);
  }
  return points;
}

int _afterInlineClosings(String html, int from) {
  var at = from;
  while (at < html.length) {
    final close = _inlineCloseTag.matchAsPrefix(html, at);
    if (close == null) break;
    at = close.end;
  }
  return at;
}

/// [rehydrateInlineNotes] על תוכן ספר שלם — שורה לכל `lineIndex`.
String rehydrateInlineNotesInText(String text, BookNotes notes) {
  if (notes.isEmpty) return text;
  final lines = text.split('\n');
  for (var i = 0; i < lines.length; i++) {
    lines[i] = rehydrateInlineNotes(lines[i], notes.notesAt(i));
  }
  return lines.join('\n');
}

/// גוף ההערה [note] של שורה [lineIndex] עטוף בסמני שמות הקודש שבו — הרינדור
/// מחיל עליהם את צורת התצוגה, כמו בשורה עצמה.
String bookNoteBodyWithDivineNames(
  BookNotes notes,
  int lineIndex,
  BookNote note,
) {
  final spans = notes.bodyDivineNames(lineIndex, note.noteIndex);
  return spans.isEmpty ? note.body : wrapDivineNameSpans(note.body, spans);
}

/// השורה והערותיה עם סמני שמות הקודש, לפני החלת פרופיל תצוגה או ייצוא.
String markStoredLineData(
  String line,
  int lineIndex, {
  required DivineNameSpans names,
  required BookNotes notes,
}) => rehydrateInlineNotes(
  injectDivineNameMarkers(line, names, lineIndex),
  notes.notesAt(lineIndex),
  bodyOf: (note) => bookNoteBodyWithDivineNames(notes, lineIndex, note),
);

/// שורה [lineIndex] השמורה עם שמות הקודש של השורה ושל גופי ההערות, וההערות
/// במקומן — למסלולי ההדפסה והייצוא. האופסטים נמדדים לפני כל שינוי גלוי.
String applyStoredLineData(
  String line,
  int lineIndex, {
  required DivineNameSpans names,
  required BookNotes notes,
  required bool substituteOtherNames,
  HolyNameStyle? holyNameStyle,
}) {
  final lineNotes = notes.notesAt(lineIndex);
  if (!substituteOtherNames && holyNameStyle == null) {
    return rehydrateInlineNotes(line, lineNotes);
  }
  final marked = markStoredLineData(
    line,
    lineIndex,
    names: names,
    notes: notes,
  );
  if (identical(marked, line)) return line;
  return resolveDivineNameMarkers(
    marked,
    substituteOtherNames: substituteOtherNames,
    holyNameStyle: holyNameStyle,
  );
}

String _footnoteHtml(String body) => '<i class="footnote">$body</i>';
