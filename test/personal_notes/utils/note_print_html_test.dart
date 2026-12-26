import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/utils/note_print_html.dart';

void main() {
  test('תוכן Quill הופך לפסקאות HTML עם עיצוב ותווים מוגנים', () {
    final content = jsonEncode([
      {'insert': 'רגיל & '},
      {
        'insert': 'מודגש',
        'attributes': {'bold': true},
      },
      {'insert': '\nשורה <שנייה> '},
      {
        'insert': 'קישור',
        'attributes': {'link': 'https://example.com/?a=1&b=2'},
      },
      {
        'insert': ' פנימי',
        'attributes': {'link': 'otzaria://book/x'},
      },
      {'insert': '\n'},
    ]);

    expect(
      noteHtmlParagraphs(
        content: content,
        contentPlain: '',
        format: PersonalNoteContentFormat.quillDelta,
      ),
      [
        'רגיל &amp; <b>מודגש</b>',
        'שורה &lt;שנייה&gt; קישור (https://example.com/?a=1&amp;b=2) פנימי',
      ],
    );
  });

  test('טקסט פשוט ותוכן פגום נופלים לשורות הטקסט הפשוט', () {
    for (final (content, format) in [
      ('', PersonalNoteContentFormat.plain),
      ('{לא JSON', PersonalNoteContentFormat.quillDelta),
    ]) {
      expect(
        noteHtmlParagraphs(
          content: content,
          contentPlain: 'א < ב\nג\n',
          format: format,
        ),
        ['א &lt; ב', 'ג'],
      );
    }
  });
}
