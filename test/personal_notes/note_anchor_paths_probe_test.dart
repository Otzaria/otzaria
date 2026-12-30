import 'dart:math';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/services/personal_notes_service.dart';
import 'package:otzaria/text_book/utils/note_inline_render.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as u;
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';

class _Db implements PersonalNotesDatabase {
  final notes = <String, PersonalNote>{};
  @override
  Future<List<PersonalNote>> loadNotes(String b) async => notes.values.toList();
  @override
  Future<void> insertNote(PersonalNote n) async => notes[n.id] = n;
  @override
  Future<Set<String>> updateNoteLocations(
    List<({PersonalNote was, PersonalNote now})> c,
  ) async {
    for (final n in c.map((c) => c.now)) {
      notes[n.id] = n;
    }
    return const {};
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

String underlined(String html) => RegExp(
  r'<a href="otzaria://note\?[^>]*>(.*?)</a>',
  dotAll: true,
).allMatches(html).map((m) => u.stripHtmlIfNeeded(m[1]!)).join();

void main() {
  Future<PersonalNote> add(List<String> book, int line, {String? sel}) =>
      PersonalNotesService(database: _Db(), random: Random(1)).createNote(
        bookId: 'ספר',
        bookContent: book.join('\n'),
        lineNumber: line,
        content: 'ה',
        contentPlain: 'ה',
        contentFormat: PersonalNoteContentFormat.plain,
        selectedText: sel,
      );
  String draw(String raw, PersonalNote n) => underlined(
    buildAnnotatedLineHtml(
      rawLine: raw,
      sourceLine: raw,
      notesForLine: [n],
      lineIndex0: 0,
      underlineColor: const Color(0xFF000000),
    ),
  );

  test('L1 note on one line of a joined commentary passage', () async {
    const lines = ['שורה ראשונה של המפרש', 'שורה שנייה ארוכה', 'שורה שלישית'];
    final n = await add(lines, 1);
    final d = draw(lines.join('<br>'), n);
    expect(d.contains('שנייה'), isFalse);
  });
  test('L2 word note in the main edition, drawn on another edition', () async {
    final n = await add(['אמר רבא הלכה כאביי ואסור לעשות כן'], 1, sel: 'כאביי');
    final d = draw('אמר רבא הילכתא כרבא ומותר לעשות כן בכל מקום', n);
    expect(d, isEmpty);
  });
  test(
    'L3 a repeated word anchored to the same line loses to a nearer copy',
    () async {
      final db = _Db();
      final s = PersonalNotesService(database: db, random: Random(1));
      const was = 'אמר רבא הלכה כך ואמר אביי הלכה כן';
      await s.createNote(
        bookId: 'ספר',
        bookContent: was,
        lineNumber: 1,
        content: 'ה',
        contentPlain: 'ה',
        contentFormat: PersonalNoteContentFormat.plain,
        selectedText: 'הלכה',
        occurrenceIndex: 1,
      );
      // המופע שסומן נמחק; המופע הראשון נשאר
      const now = 'אמר רבא הלכה כך ואמר אביי שלא כן';
      final n = (await s.loadNotes(bookId: 'ספר', bookContent: now)).single;
      final html = buildAnnotatedLineHtml(
        rawLine: now,
        sourceLine: now,
        notesForLine: [n],
        lineIndex0: 0,
        underlineColor: const Color(0xFF000000),
      );
      expect(underlined(html), isEmpty);
    },
  );

  test('L4 word chosen in the second line of a joined passage', () async {
    const lines = ['שורה ראשונה של המפרש', 'שורה שנייה ארוכה', 'שורה שלישית'];
    // כמו ContextMenuUtils._createCommentaryNote: השורה הראשונה של הקישור, והטקסט מהקטע המחובר
    final n = await PersonalNotesService(database: _Db(), random: Random(1))
        .createNote(
          bookId: 'ספר',
          bookContent: lines.join('\n'),
          lineNumber: 1,
          content: 'ה',
          contentPlain: 'ה',
          contentFormat: PersonalNoteContentFormat.plain,
          selectedText: 'שנייה',
          sourceSelectedText: 'שנייה',
          sourceSelectionOffset: 25,
        );
    final d = draw(lines.join('<br>'), n);
    expect(d, 'שנייה');
  });
}
