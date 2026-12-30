import 'dart:math';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/services/personal_notes_service.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/personal_notes/utils/personal_note_source_selection.dart';
import 'package:otzaria/text_book/utils/note_inline_render.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as u;
import 'package:otzaria/widgets/smart_text/render_settings.dart';

class _Db implements PersonalNotesDatabase {
  final notes = <String, PersonalNote>{};
  @override
  Future<List<PersonalNote>> loadNotes(String b) async =>
      notes.values.where((n) => n.bookId == b).toList();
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
  Future<PersonalNote?> getNote(String id) async => notes[id];
  @override
  Future<void> updateNoteContent(PersonalNote note, {NoteOwnership? owns}) =>
      updateNote(note);

  @override
  Future<void> updateNotePlace(PersonalNote note, {NoteOwnership? owns}) =>
      updateNote(note);

  @override
  Future<void> updateNote(PersonalNote n) async => notes[n.id] = n;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

String underlined(String html) => RegExp(
  r'<a href="otzaria://note\?[^>]*>(.*?)</a>',
  dotAll: true,
).allMatches(html).map((m) => u.stripHtmlIfNeeded(m[1]!)).join();
String letters(String s) => u
    .removeAttachedMarks(s)
    .replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

void main() {
  late _Db db;
  late PersonalNotesService service;
  setUp(() {
    db = _Db();
    service = PersonalNotesService(database: db, random: Random(1));
  });

  Future<PersonalNote> add(
    List<String> book,
    int line,
    String shown,
    RenderSettings s,
    int col, {
    bool map = true,
  }) async {
    final m = map
        ? mapPersonalNoteSourceSelection(
            bookId: 'ספר',
            lineIndex: line,
            rawLine: book[line],
            settings: s,
            selectedText: shown,
            startHint: col,
          )
        : null;
    return service.createNote(
      bookId: 'ספר',
      bookContent: book.join('\n'),
      lineNumber: line + 1,
      content: 'ה',
      contentPlain: 'ה',
      contentFormat: PersonalNoteContentFormat.plain,
      selectedText: shown,
      selectionColumn: col,
      sourceSelectedText: m?.text,
      sourceSelectionOffset: m?.offset,
      punctuationHidden: s.removePunctuation,
    );
  }

  String draw(String raw, PersonalNote n) => underlined(
    buildAnnotatedLineHtml(
      rawLine: raw,
      sourceLine: raw,
      notesForLine: [n],
      lineIndex0: 0,
      underlineColor: const Color(0xFF000000),
    ),
  );

  const plain = RenderSettings();
  final odd = <String, String>{
    'rlm in word': 'אמר רבא הל\u200Fכה כך אמר אביי אסור',
    'rlm between': 'אמר רבא \u200Fהלכה\u200F כך אמר אביי אסור',
    'zwsp': 'אמר רבא הל\u200Bכה כך אמר אביי אסור',
    'zwnj': 'אמר רבא הל\u200Cכה כך אמר אביי אסור',
    'cgj': 'אמר רבא הל\u034Fכה כך אמר אביי אסור',
    'soft hyphen': 'אמר רבא הל\u00ADכה כך אמר אביי אסור',
    'bom': 'אמר רבא הל\uFEFFכה כך אמר אביי אסור',
    'nbsp': 'אמר רבא&nbsp;הלכה\u00A0כך אמר אביי אסור',
    'presentation': 'אמר רבא הלכ\uFB4B כך אמר אביי אסור',
    'comment': 'אמר רבא הל<!-- x -->כה כך אמר אביי אסור',
  };
  for (final e in odd.entries) {
    test('N1 odd char: ${e.key}', () async {
      // המשתמש בוחר את המילה כפי שהמערכת מוסרת אותה: עם התו ובלעדיו
      final shown = renderSelectionLine(rawText: e.value, settings: plain);
      final word = RegExp(r'\S*הל\S*').firstMatch(shown)![0]!;
      for (final sel in {
        word,
        word.replaceAll(RegExp('[\u200B-\u200F\u00AD\uFEFF\u034F]'), ''),
      }) {
        final n = await add([e.value], 0, sel, plain, shown.indexOf(word));
        final d = draw(e.value, n);
        expect(letters(d).length, lessThan(8), reason: 'whole line');
      }
    });
  }

  test('N2 marked word removed from the line by an update', () async {
    const was = 'אמר רבא הלכה כך אמר אביי אסור',
        now = 'אמר רבא הלכתא כך אמר אביי אסור לגמרי';
    final n = await add([was], 0, 'הלכה', plain, 8);
    final d = draw(now, n);
    expect(letters(d).length, lessThan(8));
  });

  test('N3 a short word anchors to another line after an insert', () async {
    final book = [
      'אמר רבא הלכה כאביי',
      'רב פפא אמר לא קשיא',
      'הא דאמר אביי הלכה כך',
    ];
    final n = await add(book, 2, 'הלכה', plain, 13);
    final now = [
      'אמר רבא הלכה כאביי',
      'רב פפא אמר לא קשיא',
      'שורה חדשה',
      'הא דאמר אביי הלכה כך',
    ];
    final r = (await service.loadNotes(
      bookId: 'ספר',
      bookContent: now.join('\n'),
    )).single;
    expect(r.lineNumber == 4 || r.status == PersonalNoteStatus.missing, isTrue);
    expect(n.lineNumber, 3);
  });

  test('N4 same word stays on the wrong paragraph after an insert', () async {
    final book = [
      'פתיחה',
      'אמר רבי יוחנן שלשה דברים',
      'אמר רבי עקיבא חביב אדם',
    ];
    await add(book, 2, 'אמר רבי', plain, 0);
    final now = ['פתיחה', 'חדש', ...book.sublist(1)];
    final r = (await service.loadNotes(
      bookId: 'ספר',
      bookContent: now.join('\n'),
    )).single;
    expect(r.lineNumber == 4 || r.status == PersonalNoteStatus.missing, isTrue);
  });

  test('N5 letters inside a longer word', () async {
    await add(['אלו ואלו דברי אלהים חיים'], 0, 'אל', plain, 0);
    final m = await add(['שנו חכמים כל ישראל'], 0, 'כל', plain, 10);
    final d = draw('שנו חכמים כלי ישראל', m);
    expect(d, isEmpty);
  });

  test(
    'N6 book shows a name replaced; no source mapping (link panel path)',
    () async {
      const raw = 'ברוך אתה יְהֹוָה אלהינו מלך העולם שהכל נהיה בדברו';
      const s = RenderSettings(
        replaceHolyNames: true,
        holyNameStyle: u.HolyNameStyle.hehApostrophe,
      );
      final shown = renderSelectionLine(rawText: raw, settings: s);
      const sel = "אתה ה' אלהינו";
      final n = await add([raw], 0, sel, s, shown.indexOf(sel), map: false);
      final d = draw(raw, n);
      expect(letters(d).length, lessThan(25));
    },
  );

  for (final mapped in [true, false]) {
    test('N7 fuzz: note is drawn on the chosen words, mapped=$mapped', () async {
      const lines = [
        'וַיְדַבֵּ֣ר יְהֹוָ֔ה אֶל־מֹשֶׁ֖ה לֵּאמֹֽר׃ {פ} דַּבֵּ֞ר אֶל־בְּנֵ֤י יִשְׂרָאֵל֙ וְאָמַרְתָּ֣ אֲלֵהֶ֔ם אֲנִ֖י יְהוָ֥ה אֱלֹהֵיכֶֽם׃',
        'יְהוָ֣ה ׀ יְהוָ֗ה אֵ֥ל רַח֖וּם וְחַנּ֑וּן אֶ֥רֶךְ אַפַּ֖יִם וְרַב־חֶ֥סֶד וֶאֱמֶֽת׃ (ס)',
        '<b>אמר רבא</b> הלכה כך, <small>(ברכות ב.)</small> אמר רבא מותר. אמר  ליה אביי: אמר רבא אסור',
        'ברוך אתה יהוה אלהינו מלך העולם<br>ברוך אתה יהוה  המלך הקדוש, ברוך יהוה לעולם אמן ואמן',
        'תנו רבנן: "ד\' דברים" [צ"ל ג\' דברים] נאמרו - בד\' מינים; ואלו הן, א. ב. ג. ד. א. ב. ג. ד.',
        'אמר רבא<sup class="footnote-marker">1</sup><i class="footnote">כן הוא בכ"י</i> הלכה כך &amp; אמר&nbsp;רבא אסור',
      ];
      final variants = <RenderSettings>[
        for (final n in [false, true])
          for (final t in [false, true])
            for (final p in [false, true]) ...[
              RenderSettings(
                removeNikud: n,
                removeTeamim: t,
                removePunctuation: p,
              ),
              for (final h in u.HolyNameStyle.values)
                RenderSettings(
                  removeNikud: n,
                  removeTeamim: t,
                  removePunctuation: p,
                  replaceHolyNames: true,
                  holyNameStyle: h,
                ),
            ],
      ];

      final rnd = Random(5);
      var total = 0, smeared = 0, wrong = 0, wrongPlace = 0;
      final ex = <String>[];
      final where = <String, int>{};
      for (final s in variants) {
        for (var li = 0; li < lines.length; li++) {
          final shown = renderSelectionLine(rawText: lines[li], settings: s);
          final ws = RegExp(r'\S+').allMatches(shown).toList();
          for (var k = 0; k < 15; k++) {
            final a = rnd.nextInt(ws.length),
                b = min(ws.length - 1, a + rnd.nextInt(3));
            final sel = shown.substring(ws[a].start, ws[b].end);
            if (letters(sel).isEmpty) continue;
            total++;
            db.notes.clear();
            final n = await add(
              [lines[li]],
              0,
              sel,
              s,
              ws[a].start,
              map: mapped,
            );
            final html = buildAnnotatedLineHtml(
              rawLine: lines[li],
              sourceLine: lines[li],
              notesForLine: [n],
              lineIndex0: 0,
              underlineColor: const Color(0xFF000000),
              replaceHolyNames: s.replaceHolyNames,
            );
            final d = underlined(html);
            final shownD = letters(
              renderSelectionLine(rawText: d, settings: s),
            );
            if (!n.isWordAnchored) {
              smeared++;
              where['line$li ${s.replaceHolyNames ? s.holyNameStyle.name : "as is"} punct=${s.removePunctuation}'] =
                  (where['line$li ${s.replaceHolyNames ? s.holyNameStyle.name : "as is"} punct=${s.removePunctuation}'] ??
                      0) +
                  1;
              if (ex.length < 14) ex.add('SMEAR "$sel"');
            } else if (shownD != letters(sel)) {
              wrong++;
              if (ex.length < 14) ex.add('WRONG "$sel" drew "$d"');
            } else {
              final pre = letters(
                renderSelectionLine(
                  rawText: html.substring(
                    0,
                    html.indexOf('<a href="otzaria://note'),
                  ),
                  settings: s,
                ),
              );
              if (pre != letters(shown.substring(0, ws[a].start))) {
                wrongPlace++;
                if (ex.length < 14) ex.add('PLACE "$sel" line$li');
              }
            }
          }
        }
      }
      expect(
        (smeared, wrong, wrongPlace),
        (0, 0, 0),
        reason: '$total ${ex.join('\n')}',
      );
    });
  }
}
