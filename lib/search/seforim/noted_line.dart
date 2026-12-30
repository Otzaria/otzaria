import 'dart:math';

import 'package:otzaria_search/note_layout.dart';
import 'package:otzaria_search/otzaria_search.dart'
    show Snippet, SnippetMark, linePartBreak;
import 'package:otzaria_search/seforim_db.dart'
    show UserDocument, UserDocumentLine, isUserId;

import 'app_seforim_db.dart' show AppSeforimDb;

/// A footnote marker or a footnote: its content's bounds in the line.
typedef NoteRange = ({int start, int end, bool isMarker});

/// Between two notes of one run in a personal line. The index reads it as the
/// space of [otzariaNoteLayout], and it tells where a note ends.
const noteBreak = '\u001E';

/// The personal document [doc] with the footnotes of its lines read as those
/// of the library's: after the line, so its phrases go on across them.
UserDocument withNotesApart(UserDocument doc) =>
    UserDocument(doc.key, doc.stamp, [
      for (final line in doc.lines)
        UserDocumentLine(
          _notesApart(_withLetters(line.text)),
          locator: line.locator,
          sectionId: line.sectionId,
          noCross: line.noCross,
        ),
    ]);

/// [line] with the quotes and letters that are written as entities, which the
/// index reads as the end of a word: רמב&quot;ם.
String _withLetters(String line) => !line.contains('&')
    ? line
    : line.replaceAllMapped(
        _tagOrLetter,
        (m) => switch (m[1]?.toLowerCase()) {
          null => m[0]!,
          'quot' => '"',
          'apos' => "'",
          final number => switch (int.parse(
            number.startsWith('#x') ? number.substring(2) : number.substring(1),
            radix: number.startsWith('#x') ? 16 : 10,
          )) {
            final code when code == 0x22 || code == 0x27 || _isHebrew(code) =>
              String.fromCharCode(code),
            _ => m[0]!,
          },
        },
      );

final _tagOrLetter = RegExp(
  '<[^>]*>|&(quot|apos|#[0-9]{2,5}|#x[0-9a-f]{2,4});',
  caseSensitive: false,
);

bool _isHebrew(int code) =>
    code >= 0x0591 && code <= 0x05F4 || code >= 0xFB1D && code <= 0xFB4F;

/// The lines of a PDF page as one text, with an enumerator (`(ב)`, `[יא]`,
/// `{פ}`) between two of them marked as a note: a phrase goes on across it.
String pageText(List<String> lines) {
  // a stray `<` would take the text up to the mark for a tag
  if (lines.any((line) => line.contains('<'))) return lines.join('\n');
  return [
    for (final (i, line) in lines.indexed)
      line.replaceFirstMapped(
        _enumerators,
        (m) => [
          for (final (part, enumerator) in [
            (m[1], i > 0),
            (m[2], false),
            (m[3], i < lines.length - 1),
          ])
            if (part != null) enumerator ? '$_inPlace$part</sup>' : part,
        ].join(),
      ),
  ].join('\n');
}

/// The tag of a note that a result shows as the text it is.
const _inPlace = '<sup class="footnote-marker in-place">';

/// A PDF line: its first enumerator, its content, and its last one. A pair
/// of readings, `(כתיב) [קרי]`, is content.
final _enumerators = () {
  const mark = '[א-ת0-9\'"׳״*]{1,5}';
  const word = r'[^\s()\[\]<>]+';
  return RegExp(
    '^(\\s*(?:\\($mark\\)(?!\\s*\\[$word\\])|\\[$mark\\]|\\{$mark\\}))?'
    r'(\s*[^\s:.,׃].*?)'
    '((?:\\($mark\\)|(?<!\\($word\\)\\s*)\\[$mark\\]|\\{$mark\\})[\\s:.,׃]*)?\$',
  );
}();

String _notesApart(String line) {
  final notes = footnoteRanges(line);
  if (notes.isEmpty) return line;
  final text = otzariaNoteLayout(line, null);
  // the line itself, with a space for each note
  var at = notes.fold(line.length, (n, note) => n - (note.$2 - note.$1) + 1);
  final out = StringBuffer(text.substring(0, at));
  for (final (start, end) in notes) {
    out
      ..write(text[at] == ' ' ? noteBreak : linePartBreak)
      ..write(line.substring(start, end));
    at += 1 + end - start;
  }
  final apart = out.toString();
  return personalLineOf(apart) == line ? apart : line;
}

/// The line that [withNotesApart] made [indexed] of.
String personalLineOf(String indexed) {
  final [body, ...notes] = indexed.split(_anyBreak);
  if (notes.isEmpty) return indexed;
  final places = footnoteRanges(body);
  if (places.length != notes.length) return indexed;
  final line = StringBuffer();
  var last = 0;
  for (final (i, (start, end)) in places.indexed) {
    line
      ..write(body.substring(last, start))
      ..write(notes[i]);
    last = end;
  }
  line.write(body.substring(last));
  return line.toString();
}

final _anyBreak = RegExp('[$linePartBreak$noteBreak]');

/// A line with its footnotes in their places. The index reads them after the
/// line ([otzariaNoteLayout]); a result shows them where the book has them.
class NotedLine {
  NotedLine._(this.html, this.notes, this._runs, [this._breakAt]);

  NotedLine._plain(String line)
    : this._(line, const [], [(from: 0, at: 0, length: line.length)]);

  final String html;
  final List<NoteRange> notes;

  /// Where the next line begins, in a match that goes on to it ([joined]).
  final int? _breakAt;

  /// The stretches of the indexed text and where each stands in [html].
  final List<({int from, int at, int length})> _runs;

  /// The line whose indexed text is [indexed]; null when it has no footnotes
  /// or [indexed] is not this line's (e.g. it goes on to the next line).
  static NotedLine? of(String indexed, String line, List<LineNote> notes) {
    final html = rehydrateLineNotes(line, notes) ?? line;
    final ranges = footnoteRanges(html);
    if (ranges.isEmpty) return null;
    final text = StringBuffer();
    final runs = <({int from, int at, int length})>[];
    void copy(int start, int end) {
      if (start == end) return;
      runs.add((from: text.length, at: start, length: end - start));
      text.write(html.substring(start, end));
    }

    var last = 0;
    for (final (start, end) in ranges) {
      copy(last, start);
      text.write(' ');
      last = end;
    }
    copy(last, html.length);
    for (final (start, end) in ranges) {
      // a break before the first note of a run, a space before the others
      final before = text.length < indexed.length ? indexed[text.length] : '';
      text.write(
        before == ' ' || before == noteBreak ? before : linePartBreak,
      );
      copy(start, end);
    }
    if (text.toString() != indexed) return null;
    return NotedLine._(html, [
      for (final (start, end) in ranges)
        if (_tag(html, start) case final tag when tag != _inPlace)
          (start: start, end: end, isMarker: _marker.hasMatch(tag)),
    ], runs);
  }

  /// The two lines of a match that goes on to the next line, at [breakAt] of
  /// its text [indexed]. Null when neither has footnotes.
  static NotedLine? joined(
    String indexed,
    int breakAt,
    NotedLine? line,
    NotedLine? next,
  ) {
    if (line == null && next == null) return null;
    final first = line ?? NotedLine._plain(indexed.substring(0, breakAt));
    final second = next ?? NotedLine._plain(indexed.substring(breakAt + 1));
    final shift = first.html.length + 1;
    return NotedLine._(
      '${first.html}\n${second.html}',
      [
        ...first.notes,
        for (final (:start, :end, :isMarker) in second.notes)
          (start: start + shift, end: end + shift, isMarker: isMarker),
      ],
      [
        ...first._runs,
        for (final (:from, :at, :length) in second._runs)
          (from: from + breakAt + 1, at: at + shift, length: length),
      ],
      first.html.length,
    );
  }

  static final _marker = RegExp('^<sup(?![a-z0-9])', caseSensitive: false);
  static String _tag(String html, int end) =>
      html.substring(html.lastIndexOf('<', end - 1), end);

  Iterable<(int, int)> _places(int start, int end) sync* {
    for (final run in _runs) {
      final from = max(start, run.from), to = min(end, run.from + run.length);
      if (from < to) yield (run.at + from - run.from, run.at + to - run.from);
    }
  }

  /// The characters shown at least on both sides of the marks.
  static const _context = 200;

  /// [snippet] of the indexed text as a window of [html].
  Snippet snippet(Snippet snippet) {
    final marks = [
      for (final mark in snippet.marks)
        for (final (from, to) in _places(mark.start, mark.start + mark.length))
          SnippetMark(from, to - from, mark.termId),
    ]..sort((a, b) => a.start - b.start);
    var start = html.length, end = 0;
    for (final (from, to) in _places(snippet.start, snippet.end)) {
      start = min(start, from);
      end = max(end, to);
    }
    if (marks.isNotEmpty) {
      final before = marks.first.start - _context;
      final after = marks.last.start + marks.last.length + _context;
      start = min(start, before <= 0 ? 0 : html.lastIndexOf(' ', before) + 1);
      final space = after >= html.length ? -1 : html.indexOf(' ', after);
      end = max(end, space < 0 ? html.length : space);
    }
    return Snippet(
      score: snippet.score,
      wordDistance: snippet.wordDistance,
      windowWordCount: snippet.windowWordCount,
      start: start,
      end: end,
      flags:
          (start > 0 ? Snippet.flagLeadingEllipsis : 0) |
          (end < html.length ? Snippet.flagTrailingEllipsis : 0),
      marks: marks,
      breakAt: _breakAt,
    );
  }
}

/// Those of the [indexed] texts, by line id, that have footnotes: in [db], or
/// in the personal line itself.
Map<int, NotedLine> notedLinesOf(AppSeforimDb db, Map<int, String> indexed) {
  final ids = <int>[], lines = <int, String>{};
  for (final MapEntry(:key, :value) in indexed.entries) {
    if (!value.contains(linePartBreak)) continue;
    isUserId(key) ? lines[key] = personalLineOf(value) : ids.add(key);
  }
  if (ids.isNotEmpty) lines.addAll(db.sql.lineTexts(ids));
  final notes = ids.isEmpty
      ? const <int, List<LineNote>>{}
      : db.sql.lineNoteRows(ids);
  return {
    for (final MapEntry(:key, :value) in lines.entries)
      key: ?NotedLine.of(indexed[key]!, value, notes[key] ?? const []),
  };
}
