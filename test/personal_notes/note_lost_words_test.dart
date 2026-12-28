import 'dart:math';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/services/personal_notes_service.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/personal_notes/utils/note_location_edit.dart';
import 'package:otzaria/personal_notes/utils/note_lost_words.dart';
import 'package:otzaria/personal_notes/utils/note_text_utils.dart';
import 'package:otzaria/text_book/utils/note_inline_render.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show stripHtmlIfNeeded;

class _Db implements PersonalNotesDatabase {
  _Db([Iterable<PersonalNote> notes = const []]) {
    for (final note in notes) {
      this.notes[note.id] = note;
    }
  }

  final notes = <String, PersonalNote>{};
  int writes = 0;

  @override
  Future<List<PersonalNote>> loadNotes(String b) async => notes.values.toList();

  @override
  Future<void> insertNote(PersonalNote n) async => notes[n.id] = n;

  @override
  Future<Set<String>> updateNoteLocations(
    List<({PersonalNote was, PersonalNote now})> changed,
  ) async {
    writes += changed.length;
    for (final n in changed.map((c) => c.now)) {
      notes[n.id] = n;
    }
    return const {};
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

final _written = DateTime.utc(2026, 5, 1);

/// הערה ששמרה את [title] בלי עוגן, כמו שנשמרה כשהמילים לא אותרו.
PersonalNote _spread(
  String title, {
  int line = 1,
  PersonalNoteStatus status = PersonalNoteStatus.located,
}) {
  final located = status == PersonalNoteStatus.located;
  return PersonalNote(
    id: 'a',
    bookId: 'ספר',
    lineNumber: located ? line : null,
    lastKnownLineNumber: located ? null : line,
    displayTitle: title,
    status: status,
    content: 'תוכן ההערה',
    contentPlain: 'תוכן ההערה',
    contentFormat: PersonalNoteContentFormat.plain,
    tags: const ['תגית'],
    createdAt: _written,
    updatedAt: _written,
  );
}

Future<PersonalNote> _load(PersonalNote note, List<String> book) async =>
    (await PersonalNotesService(
      database: _Db([note]),
      random: Random(1),
    ).loadNotes(bookId: note.bookId, bookContent: book.join('\n'))).single;

void main() {
  const line = 'אָמַר רַבָּא <b>הֲלָכָה</b> כְּאַבַּיֵי בְּיַעַל קַגַּם';

  String underlined(PersonalNote note, String raw) => buildAnnotatedLineHtml(
    rawLine: raw,
    notesForLine: [note],
    lineIndex0: note.lineNumber! - 1,
    underlineColor: const Color(0xFF000000),
  );

  test('מילה שכתובה פעם אחת בשורה: מוצעת בעריכה, וההערה אינה משתנה', () async {
    final was = _spread('הלכה');
    final now = await _load(was, [line]);
    expect(now, was);
    expect(underlined(now, line), line);

    final words = wordsOfNoteWithin(now, line)!;
    expect(words.text, 'הֲלָכָה');
    expect(
      stripHtmlIfNeeded(line).substring(words.offset),
      startsWith(words.text),
    );
    final edit = NoteLocationEdit.of(now, [line])!;
    expect(edit.scope, PersonalNoteScope.words);
    expect(edit.range.start, (paragraph: 0, offset: words.offset));
    expect(edit.range.end.offset, words.offset + words.text.length);
  });

  test('המילה כתובה פעמיים בשורה: אין הצעה, ואין סימון על כל השורה', () async {
    const twice = 'אמר רבא הלכה כאביי ורב פפא אמר הלכה כרבא';
    final was = _spread('הלכה');
    expect(await _load(was, [twice]), was);
    expect(wordsOfNoteWithin(was, twice), isNull);
    expect(underlined(was, twice), twice);
  });

  test('אותיות בתוך מילה אחרת אינן המילה', () {
    const raw = 'שנו חכמים כלי ישראל וכל אדם';
    expect(wordsOfNoteWithin(_spread('כל'), raw), isNull);
  });

  test('שם קודש שהוצג מוחלף', () {
    const raw = 'ברוך אתה יְהֹוָה אלהינו מלך העולם שהכל נהיה בדברו';
    for (final title in ["אתה ה' אלהינו", 'אתה יקוק אלהינו']) {
      expect(
        wordsOfNoteWithin(_spread(title), raw)?.text,
        'אתה יְהֹוָה אלהינו',
        reason: title,
      );
    }
    const twice = 'אתה יהוה אלהינו, אתה יהוה אלהינו ומלכנו לעולם ועד';
    expect(wordsOfNoteWithin(_spread("אתה ה' אלהינו"), twice), isNull);
  });

  test('הערה עם ראיות היא הערת שורה גם כשלשורה נוספה פתיחה', () async {
    final db = _Db();
    final service = PersonalNotesService(database: db, random: Random(1));
    await service.createNote(
      bookId: 'ספר',
      bookContent: 'לפני\nדברי תורה\nאחרי',
      lineNumber: 2,
      content: 'הערה',
      contentPlain: 'הערה',
      contentFormat: PersonalNoteContentFormat.plain,
    );
    const now = 'פתיחה דברי תורה';
    final note = (await service.loadNotes(
      bookId: 'ספר',
      bookContent: 'לפני\n$now\nאחרי',
    )).single;
    expect(note.lineNumber, 2);
    expect(wordsOfNoteWithin(note, now), isNull);
    expect(underlined(note, now), contains('otzaria://note?'));
  });

  group('הערה על השורה אינה משתנה', () {
    test('הכותרת היא תחילת השורה', () async {
      for (final raw in [line, 'פרק א', '<h2>משנה ברכות פרק ראשון</h2>']) {
        final note = _spread(extractDisplayTextFromLine(raw));
        final now = await _load(note, [raw, 'שורה', raw]);
        expect(now.withoutEvidence(), note, reason: raw);
        expect(now.evidence, isNotNull);
      }
    });

    test('הטקסט שלפני הכותרת או אחריה השתנה', () async {
      const was = 'מאימתי קורין את שמע בערבית משעה שהכהנים נכנסים';
      final note = _spread(extractDisplayTextFromLine(was));
      for (final now in ['(א) $was', '<b>משנה</b> $was', '$was לאכול']) {
        final loaded = await _load(note, [now]);
        expect(loaded.withoutEvidence(), note, reason: now);
      }
    });

    test('כותרת קצרה שחוזרת: השכנות מכריעות, ובלעדיהן אין ניחוש', () async {
      const was = [
        'ברכות פרק ראשון',
        'משנה א',
        'מאימתי קורין',
        'משנה ב',
        'ברכות פרק שני',
        'משנה א',
      ];
      final now = [was.first, 'הקדמה שנוספה', ...was.skip(1)];
      final legacy = _spread('משנה א', line: 2);
      expect((await _load(legacy, now)).status, PersonalNoteStatus.missing);
      final seen = await _load(legacy, was);
      final moved = await _load(seen, now);
      expect(moved.isWordAnchored, isFalse);
      expect(moved.lineNumber, 3);
    });

    test('הערה על כמה שורות ועל הספר', () async {
      final range = _spread('הלכה').copyWith(endLineNumber: 2);
      expect((await _load(range, [line, line])).isWordAnchored, isFalse);
      final book = _spread('הלכה').copyWith(
        status: PersonalNoteStatus.book,
        clearLineNumber: true,
      );
      expect(await _load(book, [line]), book);
    });
  });

  test('אקראי: ההצעה היא בדיוק המילים שנבחרו, ואין הצעה כשהן חוזרות', () async {
    final random = Random(7);
    const words = [
      'אמר',
      'רבא',
      'הלכה',
      'כאביי',
      'תנו',
      'רבנן',
      'מצוה',
      'מעשה',
      'ברכות',
      'שבת',
      'פסח',
      'סוכה',
      'כל',
      'כלי',
    ];
    var restored = 0, waiting = 0;
    for (var round = 0; round < 1500; round++) {
      final book = [
        for (var i = 0; i < 12; i++)
          [
            for (var w = 0; w < 4 + random.nextInt(8); w++)
              words[random.nextInt(words.length)],
            'סימן$i',
          ].join(' '),
      ];
      final at = random.nextInt(book.length);
      final source = book[at].split(' ');
      final from = random.nextInt(source.length);
      final count = 1 + random.nextInt(min(3, source.length - from));
      final start = source.take(from).fold(0, (n, w) => n + w.length + 1);
      final title = source.skip(from).take(count).join(' ');
      if (title == extractDisplayTextFromLine(book[at])) continue;
      final was = _spread(title, line: at + 1);
      final now = await _load(was, book);
      expect(now, was);
      final offered = wordsOfNoteWithin(was, book[at]);
      if (offered != null) {
        restored++;
        expect(offered, (text: title, offset: start));
      } else {
        waiting++;
        final whole = RegExp('(?<= )(?=$title )');
        expect(
          whole.allMatches(' ${book[at]} '),
          hasLength(greaterThan(1)),
          reason: '$title | ${book[at]}',
        );
      }
    }
    expect(restored, greaterThan(800));
    expect(waiting, greaterThan(50));
  });
}
