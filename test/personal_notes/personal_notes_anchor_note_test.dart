import 'dart:math';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/services/personal_notes_service.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/personal_notes/utils/note_anchor_utils.dart';
import 'package:otzaria/text_book/utils/note_inline_render.dart';

class _MemoryNotesDb implements PersonalNotesDatabase {
  final notes = <String, PersonalNote>{};

  @override
  Future<List<PersonalNote>> loadNotes(String bookId) async =>
      notes.values.where((note) => note.bookId == bookId).toList();

  @override
  Future<void> insertNote(PersonalNote note) async => notes[note.id] = note;

  @override
  Future<Set<String>> updateNoteLocations(
    List<({PersonalNote was, PersonalNote now})> changed,
  ) async {
    for (final note in changed.map((c) => c.now)) {
      notes[note.id] = note;
    }
    return const {};
  }

  @override
  Future<PersonalNote?> getNote(String id) async => notes[id];

  @override
  Future<void> updateNoteContent(PersonalNote note, {NoteOwnership? owns}) =>
      updateNote(note);

  @override
  Future<void> updateNotePlace(PersonalNote note, {NoteOwnership? owns}) =>
      updateNote(note);

  @override
  Future<void> updateNote(PersonalNote note) async => notes[note.id] = note;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const line = '<b>וַיֹּאמֶר</b> אֱלֹהִים יְהִי אוֹר, וַיְהִי אוֹר';
  const source = 'וַיֹּאמֶר אֱלֹהִים יְהִי אוֹר, וַיְהִי אוֹר';
  const book =
      'שורה ראשונה\n$line\nוירא אלהים את האור כי טוב\nויבדל אלהים בין האור ובין החשך';

  late _MemoryNotesDb database;
  late PersonalNotesService service;

  setUp(() {
    database = _MemoryNotesDb();
    service = PersonalNotesService(database: database, random: Random(1));
  });

  Future<PersonalNote> add({
    int? lineNumber = 2,
    int? endLineNumber,
    String? selectedText,
    int? occurrenceIndex,
    bool requireWordAnchor = false,
    String content = book,
  }) async {
    final before = database.notes.keys.toSet();
    await service.addNote(
      bookId: 'ספר',
      bookContent: content,
      lineNumber: lineNumber,
      endLineNumber: endLineNumber,
      content: 'הערה',
      contentPlain: 'הערה',
      contentFormat: PersonalNoteContentFormat.plain,
      selectedText: selectedText,
      occurrenceIndex: occurrenceIndex,
      requireWordAnchor: requireWordAnchor,
    );
    return database.notes.values.singleWhere(
      (note) => !before.contains(note.id),
    );
  }

  Future<PersonalNote> move(
    PersonalNote note,
    PersonalNoteScope scope, {
    int? lineNumber,
    int? endLineNumber,
    String? sourceText,
    int? sourceOffset,
  }) => service.setNoteLocation(
    bookId: 'ספר',
    bookContent: book,
    noteId: note.id,
    scope: scope,
    lineNumber: lineNumber,
    endLineNumber: endLineNumber,
    sourceText: sourceText,
    sourceOffset: sourceOffset,
  );

  test('הערה עוברת בין מילים, שורות והספר כולו', () async {
    final note = await add();
    expect(note.scope, PersonalNoteScope.lines);

    final words = await move(
      note,
      PersonalNoteScope.words,
      lineNumber: 2,
      sourceText: 'אוֹר',
      sourceOffset: source.lastIndexOf('אוֹר'),
    );
    expect(words.scope, PersonalNoteScope.words);
    expect(words.anchorText, 'אור');
    expect(words.anchorStart, line.lastIndexOf('אוֹר'));
    expect(words.displayTitle, 'אור');

    final lines = await move(
      words,
      PersonalNoteScope.lines,
      lineNumber: 2,
      endLineNumber: 4,
    );
    expect(lines.scope, PersonalNoteScope.lines);
    expect((lines.lineNumber, lines.lastLineNumber), (2, 4));
    expect(lines.anchorText, isNull);
    expect(lines.coversLine(3), isTrue);

    final whole = await move(lines, PersonalNoteScope.book);
    expect(whole.scope, PersonalNoteScope.book);
    expect(whole.lineNumber, isNull);
    expect(whole.endLineNumber, isNull);
    expect(whole.hasLocation, isFalse);

    final reloaded = (await service.loadNotes(
      bookId: 'ספר',
      bookContent: book,
    )).single;
    expect(reloaded.status, PersonalNoteStatus.book);
  });

  test('מיקום שאינו בספר, או מילים שאינן בשורה, אינם משנים את ההערה', () async {
    final note = await add();
    await expectLater(
      move(note, PersonalNoteScope.words, lineNumber: 2, sourceText: 'חושך'),
      throwsArgumentError,
    );
    await expectLater(
      move(note, PersonalNoteScope.lines, lineNumber: 3, endLineNumber: 9),
      throwsArgumentError,
    );
    expect(database.notes[note.id], note);
  });

  test('הערה על הספר נוצרת בלי שורה ובלי תוכן הספר', () async {
    final note = await add(lineNumber: null, content: '');
    expect(note.status, PersonalNoteStatus.book);
    expect(note.lineNumber, isNull);
    expect(note.displayTitle, isNull);
    expect(note.title, 'הערה', reason: 'הכותרת היא תחילת התוכן');
  });

  test('הערה על כמה שורות, ובחירה שחוצה שורות', () async {
    final before = database.notes.length;
    for (final end in [9, 2, 0, 1 << 40]) {
      await expectLater(
        add(lineNumber: 3, endLineNumber: end),
        throwsArgumentError,
        reason: 'סוף $end אינו בספר, או לפני ההתחלה',
      );
    }
    expect(database.notes.length, before);
    final range = await add(lineNumber: 3, endLineNumber: 4);
    expect((range.lineNumber, range.endLineNumber), (3, 4));

    final selected = await add(selectedText: 'וַיְהִי אוֹר\nוירא אלהים');
    expect((selected.lineNumber, selected.endLineNumber), (2, 3));
    expect(selected.isWordAnchored, isFalse);
    expect(selected.displayTitle, isNot(contains('וירא')));

    final reloaded = await service.loadNotes(bookId: 'ספר', bookContent: book);
    expect(
      reloaded.where((note) => note.id == selected.id).single.status,
      PersonalNoteStatus.located,
    );
  });

  test('בחירה שאינה ממשיכה בשורה הבאה נשארת בשורה אחת', () async {
    final note = await add(selectedText: 'אחר לגמרי');
    expect(note.endLineNumber, isNull);
  });

  test('הערה על כמה שורות זזה כולה כשהספר משתנה', () async {
    final note = await add(lineNumber: 3, endLineNumber: 4);
    final shifted = 'שורה חדשה\n$book';
    final reloaded = (await service.loadNotes(
      bookId: 'ספר',
      bookContent: shifted,
    )).single;
    expect(reloaded.id, note.id);
    expect((reloaded.lineNumber, reloaded.endLineNumber), (4, 5));
  });

  test('occurrenceIndex בוחר מופע, ומופע שאינו קיים אינו יוצר הערה', () async {
    final second = await add(
      selectedText: 'אור',
      occurrenceIndex: 1,
      requireWordAnchor: true,
    );
    expect(second.anchorStart, line.lastIndexOf('אוֹר'));

    await expectLater(
      add(selectedText: 'אור', occurrenceIndex: 2, requireWordAnchor: true),
      throwsArgumentError,
    );
    expect(database.notes, hasLength(1));
  });

  test('מילים שלא אותרו: השגיאה אומרת על אילו שורות אפשר לשמור', () async {
    Matcher at(int? line, int? endLine) => throwsA(
      isA<NoteWordsNotFoundError>()
          .having((e) => e.lineNumber, 'lineNumber', line)
          .having((e) => e.endLineNumber, 'endLineNumber', endLine),
    );
    await expectLater(
      add(selectedText: 'אינו כאן', requireWordAnchor: true),
      at(2, null),
    );
    await expectLater(
      add(selectedText: 'אינו כאן', endLineNumber: 3, requireWordAnchor: true),
      at(2, 3),
    );
    await expectLater(
      add(selectedText: 'אור', content: '', requireWordAnchor: true),
      at(null, null),
    );
    expect(database.notes, isEmpty);
  });

  test('מופע שאינו קיים בשורה אחת אינו הופך לבחירה שחוצה שורות', () async {
    // בשורה 2 יש שני מופעים של "אור" בלבד; השלישי אינו קיים.
    final error = await add(
      selectedText: 'אור',
      occurrenceIndex: 2,
      requireWordAnchor: true,
    ).then<Object?>((_) => null, onError: (Object e) => e);
    expect(error, isA<NoteWordsNotFoundError>());
    error as NoteWordsNotFoundError;
    expect((error.lineNumber, error.endLineNumber), (2, null));
    final note = await add(selectedText: 'אור', occurrenceIndex: 2);
    expect((note.lineNumber, note.endLineNumber), (2, null));
  });

  test('JSON: הערת ספר נשמרת כ-missing עם scope, וחוזרת כהערת ספר', () async {
    final note = await add(lineNumber: null, content: '');
    final json = note.toJson();
    expect(json['status'], 'missing');
    expect(json['scope'], 'book');
    expect(PersonalNote.fromJson(json), note);

    final range = await add(lineNumber: 3, endLineNumber: 4);
    expect(PersonalNote.fromJson(range.toJson()).endLineNumber, 4);
  });

  test(
    'הערה על נקודתיים מעוגנת לנקודתיים ולא לכל השורה (issue #5500)',
    () async {
      const colonLine = 'משנה א: אלו דברים שאין להם שיעור: הפאה';
      final note = await add(
        content: 'שורה ראשונה\n$colonLine',
        selectedText: ':',
        occurrenceIndex: 1,
      );

      expect(note.anchorText, ':');
      expect(note.anchorStart, colonLine.lastIndexOf(':'));
      expect(note.anchorEnd, colonLine.lastIndexOf(':') + 1);
      final html = buildAnnotatedLineHtml(
        rawLine: colonLine,
        notesForLine: [note],
        lineIndex0: 1,
        underlineColor: const Color(0xFF000000),
      );
      expect(html, startsWith('משנה א: אלו דברים שאין להם שיעור<a '));
      expect(html, endsWith(':</a> הפאה'));
    },
  );
  test('removed colon does not relocate the note to another Mishnah', () async {
    const oldBook =
        'משנה ראשונה עם נקודתיים:\nמשנה שנייה מדויקת מאוד:\nמשנה שלישית עם נקודתיים:';
    const updatedBook =
        'משנה ראשונה עם נקודתיים:\nמשנה שנייה מדויקת מאוד\nמשנה שלישית עם נקודתיים:';
    final note = await add(content: oldBook, selectedText: ':');
    expect(note.lineNumber, 2);
    final reopened = (await service.loadNotes(
      bookId: 'ספר',
      bookContent: updatedBook,
    )).single;
    // המשנה עצמה עדיין שם, בין אותן שכנות: ההערה נשארת בה, בלי סימון.
    expect(reopened.lineNumber, 2);
    expect(
      locateNoteWords(reopened, 'משנה שנייה מדויקת מאוד'),
      isNull,
    );
  });

  test('inserted Mishnah with same punctuation does not steal note', () async {
    const oldBook =
        'משנה ראשונה עם נקודתיים:\nמשנה שנייה מדויקת מאוד:\nמשנה שלישית עם נקודתיים:';
    const updatedBook =
        'משנה ראשונה עם נקודתיים:\nמשנה חדשה ובלתי קשורה:\nמשנה שנייה מדויקת מאוד:\nמשנה שלישית עם נקודתיים:';
    final note = await add(content: oldBook, selectedText: ':');
    expect(note.lineNumber, 2);
    final reopened = (await service.loadNotes(
      bookId: 'ספר',
      bookContent: updatedBook,
    )).single;
    expect(reopened.lineNumber, 3);
  });
  test(
    'punctuation note is not relocated between two identical candidates',
    () async {
      const text = 'משנה שנייה מדויקת מאוד:';
      final note = await add(
        content: 'ראשונה\n$text\nשלישית',
        selectedText: ':',
      );
      expect(note.lineNumber, 2);

      final reopened = (await service.loadNotes(
        bookId: 'ספר',
        bookContent: '$text\nשורה אחרת\n$text',
      )).single;
      expect(reopened.status, PersonalNoteStatus.missing);
      expect(reopened.lineNumber, isNull);
    },
  );
}
