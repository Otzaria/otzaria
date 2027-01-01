import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/services/personal_notes_service.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/personal_notes/utils/note_anchor_utils.dart';
import 'package:otzaria/personal_notes/utils/note_text_utils.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';
import 'package:otzaria/plugins/services/text_source_map_service.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';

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
  test('בחירה ללא פיסוק מאמצע השורה נשארת במקומה לאחר טעינה מחדש', () async {
    final database = _MemoryNotesDb();
    final service = PersonalNotesService(database: database, random: Random(1));
    const raw =
        'אחד שתים שלוש ארבע חמש שש שבע שמונה תשע רבי יוחנן, מאי דכתיב? עוד טקסט';
    final shown = removePunctuation(raw);
    final selected = shown
        .substring(shown.indexOf('רבי יוחנן'), shown.indexOf('עוד טקסט'))
        .trim();

    final added = (await service.addNote(
      bookId: 'ספר',
      bookContent: raw,
      lineNumber: 1,
      content: 'הערה',
      contentPlain: 'הערה',
      contentFormat: PersonalNoteContentFormat.plain,
      selectedText: selected,
    )).single;
    expect(added.anchorText, isNotNull);
    expect(added.status, PersonalNoteStatus.located);

    final reloaded = (await service.loadNotes(
      bookId: 'ספר',
      bookContent: raw,
    )).single;
    expect(reloaded.status, PersonalNoteStatus.located);
    expect(reloaded.lineNumber, 1);
    expect(reloaded.anchorStart, raw.indexOf('רבי יוחנן'));
  });

  test('רמז המיקום של תצוגה בלי פיסוק עובר דרך שירות ההערות', () async {
    final database = _MemoryNotesDb();
    final service = PersonalNotesService(database: database, random: Random(1));
    final raw = '${List.filled(40, 'א,').join()} מילה משהו מילה';
    final shown = removePunctuation(raw);

    final note = (await service.addNote(
      bookId: 'ספר',
      bookContent: raw,
      lineNumber: 1,
      content: 'הערה',
      contentPlain: 'הערה',
      contentFormat: PersonalNoteContentFormat.plain,
      selectedText: 'מילה',
      selectionColumn: shown.lastIndexOf('מילה'),
      punctuationHidden: true,
    )).single;

    expect(note.anchorStart, raw.lastIndexOf('מילה'));
  });

  test('עוגן הערה משתמש בבחירת המקור ושומר כותרת תצוגה נפרדת', () async {
    const raw = 'מילה <b>יהוה</b> מילה אמר מילה <i>יהוה</i> מילה';
    const settings = RenderSettings(
      replaceHolyNames: true,
      formatParentheses: false,
    );
    final map = const TextSourceMapService().build(
      bookId: 'ספר',
      sectionIndex: 0,
      rawText: raw,
      settings: settings,
    );
    final selectedText = 'יקוק';
    final selection = const ReaderSelectionService().buildFromRenderedSelection(
      bookId: 'ספר',
      bookTitle: 'ספר',
      sectionIndex: 0,
      rawText: raw,
      settings: settings,
      selectedText: selectedText,
      startHint: map.renderedText.lastIndexOf(selectedText),
    );
    final sourceText = stripHtmlIfNeeded(raw);
    final note =
        (await PersonalNotesService(
              database: _MemoryNotesDb(),
              random: Random(1),
            ).addNote(
              bookId: 'ספר',
              bookContent: raw,
              lineNumber: 1,
              content: 'הערה',
              contentPlain: 'הערה',
              contentFormat: PersonalNoteContentFormat.plain,
              selectedText: selectedText,
              sourceSelectedText: selection!.sourceSelectedText,
              sourceSelectionOffset: selection.sourceRange.start.utf16,
            ))
            .single;

    expect(note.displayTitle, selectedText);
    expect(note.anchorText, 'יהוה');
    expect(note.anchorStart, raw.lastIndexOf('יהוה'));
    expect(note.anchorPrefix, contains('אמר מילה'));
    expect(note.anchorSuffix, contains(' מילה'));
    expect(sourceText.lastIndexOf('יהוה'), selection.sourceRange.start.utf16);
  });

  test('טעינה מחדש מאמתת עוגן מקור גם כשהכותרת היא שם מקוצר', () async {
    final database = _MemoryNotesDb();
    final service = PersonalNotesService(database: database, random: Random(1));
    const raw = 'פתיחה אחרת לגמרי לפני יהוה וסיום';
    final note = (await service.addNote(
      bookId: 'ספר',
      bookContent: raw,
      lineNumber: 1,
      content: 'הערה',
      contentPlain: 'הערה',
      contentFormat: PersonalNoteContentFormat.plain,
      selectedText: "ה'",
      sourceSelectedText: 'יהוה',
      sourceSelectionOffset: raw.indexOf('יהוה'),
    )).single;

    expect(note.displayTitle, "ה'");
    expect(note.anchorText, 'יהוה');
    expect(
      service.noteTextMatchesLine(note, [raw], 1, 'ספר'),
      isTrue,
    );
    final reloaded = (await service.loadNotes(
      bookId: 'ספר',
      bookContent: raw,
    )).single;
    expect(reloaded.status, PersonalNoteStatus.located);
    expect(reloaded.anchorText, 'יהוה');

    final sameTitleWithoutSource = (await service.loadNotes(
      bookId: 'ספר',
      bookContent: "קטע אחר עם ה' בלבד",
    )).single;
    expect(sameTitleWithoutSource.status, PersonalNoteStatus.missing);
  });

  test('איתור מחדש בשורה סמוכה משתמש בעוגן המקור ולא בכותרת', () async {
    final database = _MemoryNotesDb();
    final service = PersonalNotesService(database: database, random: Random(1));
    const raw = 'פתיחה אחרת יהוה סוף';
    final note = (await service.addNote(
      bookId: 'ספר',
      bookContent: raw,
      lineNumber: 1,
      content: 'הערה',
      contentPlain: 'הערה',
      contentFormat: PersonalNoteContentFormat.plain,
      selectedText: "ה'",
      sourceSelectedText: 'יהוה',
      sourceSelectionOffset: raw.indexOf('יהוה'),
    )).single;

    final moved = (await service.loadNotes(
      bookId: 'ספר',
      bookContent: "שורה ה' בלבד\nפתיחה אחרת יהוה סוף",
    )).single;

    expect(moved.id, note.id);
    expect(moved.status, PersonalNoteStatus.located);
    expect(moved.lineNumber, 2);
  });

  test('הערה שמילתה נמחקה נשארת בשורה, גם כשהמשפט מצוטט במקום רחוק', () async {
    final database = _MemoryNotesDb();
    final service = PersonalNotesService(database: database, random: Random(1));
    const line = 'ועוד שם אמר רבא הלכה כרבי עקיבא מחבירו ולא מחביריו';
    final filler = List.filled(20, 'שורה אחרת').join('\n');
    await service.addNote(
      bookId: 'ספר',
      bookContent: '$line\n$filler\n$line',
      lineNumber: 1,
      content: 'הערה',
      contentPlain: 'הערה',
      contentFormat: PersonalNoteContentFormat.plain,
      selectedText: 'רבא',
    );
    final note = (await service.loadNotes(
      bookId: 'ספר',
      bookContent: '${line.replaceFirst('רבא ', '')}\n$filler\n$line',
    )).single;
    expect(note.status, PersonalNoteStatus.located);
    expect(note.lineNumber, 1);
  });

  test('הערה על סימן שאינו אות נמצאת במקומו', () async {
    final service = PersonalNotesService(
      database: _MemoryNotesDb(),
      random: Random(1),
    );
    const line = 'דבר* אחר';
    final added = (await service.addNote(
      bookId: 'ספר',
      bookContent: line,
      lineNumber: 1,
      content: 'הערה',
      contentPlain: 'הערה',
      contentFormat: PersonalNoteContentFormat.plain,
      selectedText: '*',
    )).single;
    final range = locateNoteWords(added, line)!;
    expect(line.substring(range.start, range.end), '*');
    expect(
      (await service.loadNotes(bookId: 'ספר', bookContent: line)).single.status,
      PersonalNoteStatus.located,
    );
  });

  test('הערה ישנה שסומנה כחסרה בגלל פיסוק חוזרת לשורה המקורית', () async {
    final database = _MemoryNotesDb();
    final service = PersonalNotesService(database: database, random: Random(1));
    const raw =
        'אחד שתים שלוש ארבע חמש שש שבע שמונה תשע רבי יוחנן, מאי דכתיב? עוד טקסט';
    final shown = removePunctuation(raw);
    final selected = shown
        .substring(shown.indexOf('רבי יוחנן'), shown.indexOf('עוד טקסט'))
        .trim();
    final note = (await service.addNote(
      bookId: 'ספר',
      bookContent: raw,
      lineNumber: 1,
      content: 'הערה',
      contentPlain: 'הערה',
      contentFormat: PersonalNoteContentFormat.plain,
      selectedText: selected,
    )).single;
    database.notes[note.id] = note.copyWith(
      clearAnchor: true,
      status: PersonalNoteStatus.missing,
      lastKnownLineNumber: 1,
    );

    final restored = (await service.loadNotes(
      bookId: 'ספר',
      bookContent: raw,
    )).single;
    expect(restored.status, PersonalNoteStatus.located);
    expect(restored.lineNumber, 1);

    database.notes[note.id] = note.copyWith(
      clearAnchor: true,
      status: PersonalNoteStatus.missing,
      lastKnownLineNumber: 1,
    );
    final stillMissing = (await service.loadNotes(
      bookId: 'ספר',
      bookContent: 'שורה אחרת בלי הביטוי המקורי',
    )).single;
    expect(stillMissing.status, PersonalNoteStatus.missing);
  });

  test(
    'הערה שאיבדה את מיקומה נשמרת ללא שורה, ומיקום מחדש מנקה את השורה הקודמת',
    () async {
      final database = _MemoryNotesDb();
      final service = PersonalNotesService(
        database: database,
        random: Random(1),
      );
      const book = 'שורה ראשונה בספר\nשורה שנייה עם רבי יוחנן';
      final note = (await service.addNote(
        bookId: 'ספר',
        bookContent: book,
        lineNumber: 2,
        content: 'הערה',
        contentPlain: 'הערה',
        contentFormat: PersonalNoteContentFormat.plain,
      )).single;

      final missing = (await service.loadNotes(
        bookId: 'ספר',
        bookContent: 'טקסט אחר לגמרי',
      )).single;
      expect(missing.status, PersonalNoteStatus.missing);
      expect(missing.lineNumber, isNull);
      expect(missing.lastKnownLineNumber, 2);
      expect(database.notes[note.id]!.lineNumber, isNull);

      database.notes[note.id] = note;
      final replaced = (await service.loadNotes(
        bookId: 'ספר',
        bookContent: 'שורה ראשונה בספר\nמשהו אחר לגמרי',
      )).single;
      expect(replaced.status, PersonalNoteStatus.missing);
      expect(replaced.lineNumber, isNull);
      expect(replaced.lastKnownLineNumber, 2);

      final moved = (await service.repositionNote(
        bookId: 'ספר',
        noteId: note.id,
        bookContent: book,
        lineNumber: 1,
      )).single;
      expect(moved.lineNumber, 1);
      expect(moved.lastKnownLineNumber, isNull);
    },
  );

  test('אקראי: עדכון של ספר נוסחאי אינו מזיז הערה למילים אחרות', () async {
    const heads = [
      'וידבר יהוה אל משה לאמר דבר אל בני ישראל ואמרת אליהם',
      'אמר רבי יוחנן משום רבי שמעון בן יוחאי',
      'תנו רבנן שלשה דברים נאמרו',
      'מתני כיצד מעברין את הערים',
    ];
    const words = [
      'אדם',
      'בהמה',
      'כסף',
      'זהב',
      'שדה',
      'כרם',
      'בית',
      'עיר',
      'דרך',
      'מים',
      'לחם',
      'יין',
    ];
    final random = Random(11);
    var found = 0, waiting = 0, similar = 0;
    for (var round = 0; round < 1500; round++) {
      final book = [
        for (var i = 0; i < 30; i++)
          [
            heads[random.nextInt(heads.length)],
            for (var w = 0; w < 8; w++) words[random.nextInt(words.length)],
            '$i',
          ].join(' '),
      ];
      final at = random.nextInt(book.length);
      final line = book[at].split(' ');
      final from = random.nextInt(line.length - 2);
      int offsetIn(List<String> line, int word) =>
          line.take(word).fold(0, (sum, w) => sum + w.length + 1);
      final selected = line.sublist(from, from + 1 + random.nextInt(2));
      final database = _MemoryNotesDb();
      final service = PersonalNotesService(database: database, random: random);
      await service.addNote(
        bookId: 'ספר',
        bookContent: book.join('\n'),
        lineNumber: at + 1,
        content: 'הערה',
        contentPlain: 'הערה',
        contentFormat: PersonalNoteContentFormat.plain,
        selectedText: selected.join(' '),
        selectionColumn: offsetIn(line, from),
        requireWordAnchor: true,
      );

      // שורות שנוספו, ולפעמים גם מילה שנוספה בשורה עצמה או שורה שנמחקה.
      final added = [0, 1, 2, 7][random.nextInt(4)];
      final edit = random.nextInt(3);
      final wordAt = random.nextInt(from + 1);
      final now = [...book];
      if (edit == 1) now[at] = ([...line]..insert(wordAt, 'תוספת')).join(' ');
      if (edit == 2) now.removeAt(at);
      now.insertAll(random.nextInt(at + 1), [
        for (var i = 0; i < added; i++) 'שורה חדשה לגמרי $i',
      ]);
      final note = (await service.loadNotes(
        bookId: 'ספר',
        bookContent: now.join('\n'),
      )).single;
      final reason = '$round: ${selected.join(' ')} | ${book[at]}';
      expect(note.isWordAnchored, isTrue, reason: reason);
      if (note.status == PersonalNoteStatus.missing) {
        waiting++;
        continue;
      }
      if (edit == 2) {
        // השורה נמחקה, ובמקומה שורה שגם ההקשר שלה כמעט זהה.
        similar++;
        continue;
      }
      found++;
      expect(note.lineNumber, at + 1 + added, reason: reason);
      final drawn = locateAnchor(
        rawLine: now[at + added],
        anchorText: note.anchorText!,
        prefix: note.anchorPrefix,
        suffix: note.anchorSuffix,
        hintStart: note.anchorStart,
      );
      // מילה שנוספה סמוך מדי: ההערה בשורה שלה, בלי קו.
      if (drawn == null) continue;
      expect(
        drawn.start,
        edit == 1
            ? offsetIn([...line]..insert(wordAt, 'תוספת'), from + 1)
            : offsetIn(line, from),
        reason: reason,
      );
    }
    expect(found, greaterThan(700));
    expect(waiting, greaterThan(100));
    expect(similar, lessThan(50));
  });

  // הפסקה שבצילום של המדווח. סימני כיוון או רווח ברוחב אפס, בבחירה או בספר,
  // אינם מאבדים את המילים והופכים את ההערה להערה על כל הפסקה.
  group('תווים שאינם נראים (#8250)', () {
    const line =
        'רָבִינָא אָמַר: בְּרֵישָׁא לָא פְּלִיג רַבִּי שִׁמְעוֹן, מַאי טַעְמָא — '
        'מִשּׁוּם דְּהָוֵה לֵיהּ מַתְנֶה עַל מַה שֶּׁכָּתוּב בַּתּוֹרָה, וְכׇל '
        'הַמַּתְנֶה עַל מַה שֶּׁכָּתוּב בַּתּוֹרָה — תְּנָאוֹ בָּטֵל.';
    final words = line.split(' ');
    for (final (name, inBook, selected) in [
      ('בבחירה', line, (String text) => '\u200f$text\u200e'),
      ('בספר', line.replaceAll(' ', '\u200b '), (String text) => text),
    ]) {
      test(name, () async {
        for (var from = 0; from < words.length; from++) {
          for (final size in [1, 2, 5]) {
            if (from + size > words.length) continue;
            final text = words.sublist(from, from + size).join(' ');
            if (text.startsWith('—') || text.endsWith('—')) continue;
            final service = PersonalNotesService(database: _MemoryNotesDb());
            final note = await service.createNote(
              bookId: 'נזיר',
              bookContent: inBook,
              lineNumber: 1,
              content: 'הערה',
              contentPlain: 'הערה',
              contentFormat: PersonalNoteContentFormat.plain,
              selectedText: selected(text),
              selectionColumn: words
                  .take(from)
                  .fold<int>(
                    0,
                    (sum, word) =>
                        sum + removeHebrewDiacritics(word).length + 1,
                  ),
              requireWordAnchor: true,
            );
            final range = locateNoteWords(note, inBook)!;
            expect(
              inBook.substring(range.start, range.end).replaceAll('\u200b', ''),
              text,
            );
          }
        }
      });
    }
  });
}
