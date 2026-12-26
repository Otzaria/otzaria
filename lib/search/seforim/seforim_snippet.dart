import 'dart:math';

import 'package:otzaria_search/otzaria_search.dart'
    show Snippet, SnippetMark, linePartBreak;
import 'package:otzaria_search/seforim_db.dart' show SearchHit;

import 'noted_line.dart';

/// The snippet of [hit] as the results page expects it: the window's text with
/// `<mark>` around the matched words, and `<br>` where the match continues
/// onto the next line. [noted] is the line when it has footnotes.
String snippetHtml(SearchHit hit, [NotedLine? noted]) {
  final text = noted?.html ?? hit.text;
  final notes = noted?.notes ?? const <NoteRange>[];
  return switch (hit.snippet) {
    null => visibleHtml(text, end: min(text.length, _maxShown), notes: notes),
    final snippet => snippetWindowHtml(
      text,
      noted?.snippet(snippet) ?? snippet,
      notes: notes,
    ),
  };
}

/// The most UTF-16 units of a line that a snippet shows, and those before its
/// first mark: words far apart make a window of thousands.
const _maxShown = 800, _maxBefore = 200;

/// The window of [snippet] in [text], see [visibleHtml].
String snippetWindowHtml(
  String text,
  Snippet snippet, {
  List<NoteRange> notes = const [],
}) {
  var Snippet(:start, :end, :marks) = snippet;
  if (end - start > _maxShown) {
    final first = marks.map((m) => m.start).fold(end, min);
    if (first - _maxBefore > start) {
      final word = text.indexOf(' ', first - _maxBefore) + 1;
      start = word > 0 && word <= first ? word : first;
    }
    if (start + _maxShown < end) {
      final space = text.lastIndexOf(' ', start + _maxShown);
      end = space > first ? space : start + _maxShown;
    }
  }
  return [
    if (snippet.leadingEllipsis || start > snippet.start) '...',
    visibleHtml(
      text,
      start: start,
      end: end,
      marks: marks,
      lineBreak: snippet.breakAt,
      notes: notes,
    ),
    if (snippet.trailingEllipsis || end < snippet.end) '...',
  ].join(' ');
}

final _tagOrEntity = RegExp('<[^>]*>|&#?[a-zA-Z0-9]{1,31};');

/// Tags that end a word; every other tag may stand inside one.
final _breakingTag = RegExp(
  '^</?(?:address|article|aside|blockquote|br|caption|center|d[dlt]|div|'
  'figcaption|figure|footer|h[1-6r]|header|li|main|nav|[ou]l|p|pre|section|'
  'table|tbody|t[dhr]|tfoot|thead)(?![a-z0-9])',
  caseSensitive: false,
);

/// The visible text of [html] between [start] and [end]: without its tags,
/// [notes] and the later parts of the line in `<otzaria-note>`, and [marks]
/// in `<mark>`. The bounds and the marks may cut through a tag or an entity.
String visibleHtml(
  String html, {
  int start = 0,
  int? end,
  List<SnippetMark> marks = const [],
  int? lineBreak,
  List<NoteRange> notes = const [],
}) {
  final to = end ?? html.length;
  final writer = _VisibleWriter(
    marks,
    notes,
    inNote: start > 0 && html.lastIndexOf(linePartBreak, start - 1) >= 0,
  );

  void text(int from, int until) {
    for (var i = from < start ? start : from; i < until && i < to; i++) {
      if (i == lineBreak) {
        writer.lineBreak();
      } else if (html[i] == linePartBreak) {
        writer.nextPart();
      } else {
        writer.write(i, switch (html[i]) {
          '<' => '&lt;',
          '&' => '&amp;',
          '\n' || noteBreak => ' ',
          final char => char,
        });
      }
    }
  }

  var at = _markupStart(html, start);
  for (final markup in _tagOrEntity.allMatches(html, at)) {
    if (markup.start >= to) break;
    text(at, markup.start);
    at = markup.end;
    final source = markup[0]!;
    if (source.startsWith('<')) {
      if (_breakingTag.hasMatch(source)) writer.wordBreak();
    } else if (markup.start >= start && markup.end <= to) {
      writer.write(markup.start, source);
    }
  }
  text(at, to);
  return writer.close();
}

/// Where the tag or the entity that [at] cuts begins; [at] when it cuts none.
int _markupStart(String html, int at) {
  if (at == 0) return 0;
  for (final opening in const ['<', '&']) {
    final from = html.lastIndexOf(opening, at - 1);
    if (from < 0) continue;
    final markup = _tagOrEntity.matchAsPrefix(html, from);
    if (markup != null && markup.end > at) return from;
  }
  return at;
}

class _VisibleWriter {
  _VisibleWriter(List<SnippetMark> marks, this._notes, {required bool inNote})
    : _marks = [...marks]..sort((a, b) => a.start.compareTo(b.start)),
      _notePending = inNote;

  final List<SnippetMark> _marks;
  final List<NoteRange> _notes;
  final _out = StringBuffer();
  int _next = 0, _nextNote = 0;
  NoteRange? _note;
  bool _marked = false, _inNote = false, _spaced = true;
  bool _notePending, _breakPending = false;
  String _separator = '';

  /// The character at [offset] of the source, as HTML.
  void write(int offset, String html) {
    while (_next < _marks.length &&
        _marks[_next].start + _marks[_next].length <= offset) {
      _next++;
    }
    final marked = _next < _marks.length && _marks[_next].start <= offset;
    while (_nextNote < _notes.length && _notes[_nextNote].end <= offset) {
      _nextNote++;
    }
    final inside =
        _nextNote < _notes.length && _notes[_nextNote].start <= offset;
    final note = inside ? _notes[_nextNote] : null;
    final opens = note != null && note != _note;
    if (note != _note) _closeNote();
    if (opens) wordBreak();
    _separate();
    if (opens) _out.write('<${_tagOf(note)}>');
    _note = note;
    if (marked != _marked) _mark(marked);
    _out.write(html);
    _spaced = html == ' ';
  }

  void wordBreak() {
    if (_separator.isEmpty) _separator = ' ';
  }

  void lineBreak() {
    _separator = '<br>';
    _notePending = false;
    _breakPending = true;
  }

  void nextPart() {
    wordBreak();
    _notePending = true;
    _breakPending = true;
  }

  // the breaks are written only between two visible characters
  void _separate() {
    if (_breakPending) _endNote();
    _breakPending = false;
    if (_separator.isNotEmpty) {
      _mark(false);
      if (_separator == ' ' ? !_spaced : _out.isNotEmpty) {
        _out.write(_separator);
      }
      _spaced = true;
      _separator = '';
    }
    if (_notePending) {
      _mark(false);
      _out.write('<otzaria-note>');
      _inNote = true;
      _notePending = false;
    }
  }

  static String _tagOf(NoteRange note) =>
      note.isMarker ? 'otzaria-note-marker' : 'otzaria-note';

  void _closeNote() {
    _mark(false);
    if (_note case final note?) _out.write('</${_tagOf(note)}>');
    _note = null;
  }

  void _endNote() {
    _mark(false);
    if (_inNote) _out.write('</otzaria-note>');
    _inNote = false;
  }

  void _mark(bool on) {
    if (on != _marked) _out.write(on ? '<mark>' : '</mark>');
    _marked = on;
  }

  String close() {
    _closeNote();
    _endNote();
    return _out.toString();
  }
}
