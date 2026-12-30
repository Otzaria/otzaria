import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/seforim/noted_line.dart';
import 'package:otzaria/search/seforim/seforim_snippet.dart';
import 'package:otzaria_search/note_layout.dart';
import 'package:otzaria_search/otzaria_search.dart';
import 'package:otzaria_search/seforim_db.dart'
    show UserDocument, UserDocumentLine;

String _window(
  String text, {
  int start = 0,
  int? end,
  List<(int, int)> marks = const [],
  int? breakAt,
}) => snippetWindowHtml(
  text,
  Snippet(
    score: 0,
    wordDistance: 0,
    windowWordCount: 0,
    start: start,
    end: end ?? text.length,
    flags: 0,
    marks: [for (final (from, to) in marks) SnippetMark(from, to - from, 0)],
    breakAt: breakAt,
  ),
);

/// הסימון של [word], כפי שהמנוע מוסר אותו.
(int, int) _markOf(String text, String word) {
  final at = text.indexOf(word);
  return (at, at + word.length);
}

void main() {
  test('a window or a mark that ends inside a tag leaves no part of it', () {
    const text = '<h1>שאלה תשובה</h1>';
    final cut = text.length - 1;
    expect(
      _window(text, end: cut, marks: [(text.indexOf('תשובה'), cut)]),
      'שאלה <mark>תשובה</mark>',
    );
  });

  test('a mark stays when the window starts inside the tag before it', () {
    const text = 'א <b class="x">שבת</b> ב';
    expect(
      _window(text, start: 5, marks: [_markOf(text, 'שבת')]),
      '<mark>שבת</mark> ב',
    );
  });

  test('a mark over a word with tags inside it is one mark', () {
    const text = 'א ש<b>ב</b>ת ב';
    expect(
      _window(text, marks: [_markOf(text, 'ש<b>ב</b>ת')]),
      'א <mark>שבת</mark> ב',
    );
  });

  test('a word break in the markup is a space, a formatting tag is not', () {
    expect(
      _window('<h2>פרק</h2><p>ראשון</p>א<br/>ב<i>ג</i>'),
      'פרק ראשון א בג',
    );
  });

  test('entities stay whole or go; loose markup characters are escaped', () {
    const text = 'רש&quot;י &nbsp;א < ב & ג';
    expect(_window(text), 'רש&quot;י &nbsp;א &lt; ב &amp; ג');
    expect(_window(text, start: 5), 'י &nbsp;א &lt; ב &amp; ג');
    expect(_window(text, end: 5), 'רש');
  });

  test('nikud inside a mark stays', () {
    const text = 'אָמַר רַבִּי';
    expect(
      _window(text, marks: [_markOf(text, 'רַבִּי')]),
      'אָמַר <mark>רַבִּי</mark>',
    );
  });

  test('a match that continues onto the next line breaks there', () {
    const text = '<p>סוף שורה</p>\n<p>תחילת שורה</p>';
    expect(
      _window(text, breakAt: text.indexOf('\n')),
      'סוף שורה<br>תחילת שורה',
    );
  });

  test('a footnote is shown as one, apart from its line', () {
    const text = 'גוף השורה$linePartBreakהערה ראשונה';
    expect(
      _window(text, marks: [_markOf(text, 'ראשונה')]),
      'גוף השורה <otzaria-note>הערה <mark>ראשונה</mark></otzaria-note>',
    );
    expect(
      _window(text, start: text.indexOf('ראשונה')),
      '<otzaria-note>ראשונה</otzaria-note>',
    );
    const next = 'שורה$linePartBreakהערה\nהבאה';
    expect(
      _window(next, breakAt: next.indexOf('\n')),
      'שורה <otzaria-note>הערה</otzaria-note><br>הבאה',
    );
  });

  test('a window of words far apart is cut around its first mark', () {
    final far = List.filled(300, 'מילה').join(' ');
    final text = '$far שבת <b class="x">$far</b> קודש $far';
    final shown = _window(
      text,
      marks: [_markOf(text, 'שבת'), _markOf(text, 'קודש')],
    );
    expect(shown.length, inInclusiveRange(700, 830));
    expect(
      shown,
      matches(r'^\.\.\. (?:מילה )+<mark>שבת</mark>(?: מילה)+ \.\.\.$'),
    );
  });

  test('random windows show exactly their visible text and marks', () {
    final random = Random(7);
    const pieces = [
      'שבת', 'רַבִּי', 'א', ' ', ' ', '\n', '.', '"', '<b>', '</b>', '<br>', //
      '</h1>', '<span class="a b">', '&nbsp;', '&quot;', '<', '&', '𝔄',
    ];
    final tag = RegExp('<[^>]*>');
    final entity = RegExp('&(?:nbsp|quot);');
    String squeeze(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();
    for (var round = 0; round < 3000; round++) {
      final text = [
        for (var i = 0; i < 1 + random.nextInt(14); i++)
          pieces[random.nextInt(pieces.length)],
      ].join();
      // מה שנראה מכל מקום בטקסט: כלום בתוך תג, ישות שלמה בתחילתה
      final shown = [for (var i = 0; i < text.length; i++) text[i]];
      for (final m in tag.allMatches(text)) {
        shown.fillRange(m.start, m.end, '');
      }
      final entities = {
        for (final m in entity.allMatches(text))
          if (shown[m.start].isNotEmpty) m.start: m,
      };
      final a = random.nextInt(text.length + 1);
      final b = random.nextInt(text.length + 1);
      final from = min(a, b), to = max(a, b);
      final marked = <int>{};
      final marks = <(int, int)>[];
      for (var i = 0; i < random.nextInt(4); i++) {
        final at = random.nextInt(text.length);
        final end = min(text.length, at + 1 + random.nextInt(6));
        marks.add((at, end));
        marked.addAll([for (var j = at; j < end; j++) j]);
      }
      final plain = StringBuffer(), inMarks = StringBuffer();
      for (var i = 0; i < text.length; i++) {
        var char = shown[i], length = 1;
        if (entities[i] case final m?) {
          char = from <= i && m.end <= to ? '"' : '';
          length = m.end - i;
          if (m[0] == '&nbsp;') char = char.isEmpty ? '' : '\u00a0';
        }
        if (i >= from && i < to) {
          plain.write(char);
          if (marked.contains(i)) inMarks.write(char);
        }
        i += length - 1;
      }

      final html = _window(text, start: from, end: to, marks: marks);
      String read(String s) => s
          .replaceAll('&lt;', '<')
          .replaceAll('&quot;', '"')
          .replaceAll('&nbsp;', '\u00a0')
          .replaceAll('&amp;', '&');
      final reason = '$text [$from, $to) $marks -> $html';
      // הרווחים שמפריד תג מוסיף אינם חלק מהטקסט
      String letters(String s) => squeeze(s).replaceAll(' ', '');
      expect(
        letters(read(html.replaceAll(RegExp('</?mark>'), ''))),
        letters(plain.toString()),
        reason: reason,
      );
      expect(
        letters(
          read(
            RegExp(
              '<mark>(.*?)</mark>',
              dotAll: true,
            ).allMatches(html).map((m) => m[1]).join(),
          ),
        ),
        letters(inMarks.toString()),
        reason: reason,
      );
      expect(html.replaceAll(RegExp('</?mark>'), ''), isNot(contains('<')));
      expect(html, isNot(contains('<mark></mark>')));
    }
  });

  group('a line with footnotes', () {
    /// הקטע של [word] בשורה, כשהמנוע מוסר חלון של [context] תווים מכל צד.
    String shown(
      String line,
      String word, {
      List<LineNote> notes = const [],
      int context = 1000,
    }) {
      final indexed = otzariaNoteLayout(line, notes);
      final noted = NotedLine.of(indexed, line, notes)!;
      final (from, to) = _markOf(indexed, word);
      return snippetWindowHtml(
        noted.html,
        noted.snippet(
          Snippet(
            score: 0,
            wordDistance: 0,
            windowWordCount: 0,
            start: max(0, from - context),
            end: min(indexed.length, to + context),
            flags: 0,
            marks: [SnippetMark(from, to - from, 0)],
          ),
        ),
        notes: noted.notes,
      );
    }

    const line =
        'גוף<sup class="footnote-marker">12</sup>'
        '<i class="footnote">הערה <b>מפורשת</b></i> סוף';

    test('shows each of them in its place', () {
      expect(
        shown(line, 'גוף'),
        '<mark>גוף</mark> <otzaria-note-marker>12</otzaria-note-marker> '
        '<otzaria-note>הערה מפורשת</otzaria-note> סוף',
      );
      expect(
        shown(line, 'מפורשת'),
        'גוף <otzaria-note-marker>12</otzaria-note-marker> '
        '<otzaria-note>הערה <mark>מפורשת</mark></otzaria-note> סוף',
      );
    });

    test('takes a note from its own table row', () {
      expect(
        shown(
          'אב<sup class="footnote-marker">1</sup> גד',
          'הערה',
          notes: const [LineNote(3, true, 'הערה')],
        ),
        'אב <otzaria-note-marker>1</otzaria-note-marker> '
        '<otzaria-note><mark>הערה</mark></otzaria-note> גד',
      );
    });

    test('a match in a note shows the words around the note', () {
      final far = List.filled(300, 'מילה').join(' ');
      final result = shown(
        '$far לפני<i class="footnote">מפורשת</i> אחרי $far',
        'מפורשת',
        context: 10,
      );
      expect(
        result,
        contains(
          'מילה לפני <otzaria-note><mark>מפורשת</mark></otzaria-note> '
          'אחרי מילה',
        ),
      );
      expect(result, startsWith('... '));
      expect(result, endsWith(' ...'));
      expect(result.length, lessThan(900));
    });

    test('a text that is not the line is not placed in it', () {
      final indexed = otzariaNoteLayout(line, const []);
      expect(NotedLine.of('$indexed\nהמשך', line, const []), isNull);
      expect(NotedLine.of('שורה', 'שורה', const []), isNull);
    });

    test('a personal line keeps its notes apart, and is given back', () {
      String apart(String line) => withNotesApart(
        UserDocument('', '', [UserDocumentLine(line, locator: 0)]),
      ).lines.single.text;
      final random = Random(7);
      const pieces = [
        'אב ',
        ' הו',
        '&amp;',
        '<b>זח</b>',
        '<b>',
        '</i>',
        '<sup class="footnote-marker">א</sup>',
        '<sup class="footnote-marker"></sup>',
        '<sup>ג</sup>',
        '<i class="footnote">כל <b>מנ</b> סע</i>',
        '<i class="footnote">כל</b> סע</i>',
        '<i class="footnote">בלי סוף',
      ];
      var noted = 0;
      for (var round = 0; round < 3000; round++) {
        final line = [
          for (var i = 0; i < 1 + random.nextInt(9); i++)
            pieces[random.nextInt(pieces.length)],
        ].join();
        final indexed = apart(line);
        expect(personalLineOf(indexed), line);
        if (indexed == line) continue;
        noted++;
        expect(
          indexed.replaceAll(noteBreak, ' '),
          otzariaNoteLayout(line, null),
        );
        expect(NotedLine.of(indexed, line, const [])!.html, line);
      }
      expect(noted, greaterThan(1000));
      expect(apart('שורה <i>נטויה</i>'), 'שורה <i>נטויה</i>');
    });

    test('every word of any line keeps its letters and its mark', () {
      final random = Random(7);
      const pieces = [
        'אב ',
        'גד',
        ' הו',
        '&quot;',
        '<b>זח</b>',
        'ט&nbsp;י',
        '. ',
        '<sup class="footnote-marker">א</sup>',
        '<sup class="footnote-marker">[ב]</sup> ',
        '<i class="footnote">כל <b>מנ</b> סע</i>',
        '<span class="footnote">פצ</span>',
      ];
      for (var round = 0; round < 3000; round++) {
        final source = [
          for (var i = 0; i < 1 + random.nextInt(9); i++)
            pieces[random.nextInt(pieces.length)],
        ].join();
        final notes = [
          for (var i = 0; i < random.nextInt(3); i++)
            LineNote(random.nextInt(14) - 1, random.nextBool(), 'קר $i שת'),
        ];
        final indexed = otzariaNoteLayout(source, notes);
        final noted = NotedLine.of(indexed, source, notes);
        if (noted == null) {
          expect(indexed, isNot(contains(linePartBreak)), reason: source);
          continue;
        }
        for (final word in RegExp('[א-ת]+').allMatches(indexed)) {
          final snippet = noted.snippet(
            Snippet(
              score: 0,
              wordDistance: 0,
              windowWordCount: 0,
              start: word.start,
              end: word.end,
              flags: 0,
              marks: [SnippetMark(word.start, word.end - word.start, 0)],
            ),
          );
          final mark = snippet.marks.single;
          expect(
            noted.html.substring(mark.start, mark.start + mark.length),
            word[0],
          );
          expect(
            snippetWindowHtml(noted.html, snippet, notes: noted.notes),
            contains('<mark>${word[0]}</mark>'),
            reason: source,
          );
        }
      }
    });
  });
}
