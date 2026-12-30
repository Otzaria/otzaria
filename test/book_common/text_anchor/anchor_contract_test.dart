// The contract of the shared text anchor, for notes and for plugin highlights.
// All data is synthetic. No actual book or notes database is opened.
import 'package:characters/characters.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/text_anchor/anchor_letters.dart';
import 'package:otzaria/book_common/text_anchor/anchor_matcher.dart';
import 'package:otzaria/book_common/text_anchor/anchor_paragraphs.dart';
import 'package:otzaria/book_common/text_anchor/range_anchor_locator.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/services/personal_notes_service.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/personal_notes/utils/note_anchor_utils.dart';
import 'package:otzaria/plugins/models/plugin_reader_selection.dart';
import 'package:otzaria/plugins/services/plugin_highlight_anchor_service.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';
import 'package:otzaria/text_book/utils/note_inline_render.dart';

class _Db implements PersonalNotesDatabase {
  final rows = <String, PersonalNote>{};
  int repairs = 0;
  @override
  Future<List<PersonalNote>> loadNotes(String bookId) async =>
      rows.values.where((n) => n.bookId == bookId).toList();
  @override
  Future<void> insertNote(PersonalNote n) async {
    rows[n.id] = n;
  }

  @override
  Future<void> updateNoteContent(PersonalNote note, {NoteOwnership? owns}) =>
      updateNote(note);

  @override
  Future<void> updateNotePlace(PersonalNote note, {NoteOwnership? owns}) =>
      updateNote(note);

  @override
  Future<void> updateNote(PersonalNote n) async {
    rows[n.id] = n;
  }

  @override
  Future<PersonalNote?> getNote(String id) async => rows[id];
  @override
  Future<Set<String>> updateNoteLocations(
    List<({PersonalNote was, PersonalNote now})> changes,
  ) async {
    repairs += changes.length;
    for (final n in changes.map((c) => c.now)) {
      rows[n.id] = n;
    }
    return const {};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

PluginTextRangeAnchor _range(String text, String chosen) {
  final at = text.indexOf(chosen);
  if (at < 0) throw ArgumentError(chosen);
  final start = text.substring(0, at).characters.length;
  return const ReaderSelectionService().buildRangeAnchor(
    text: text,
    startGrapheme: start,
    endGrapheme: start + chosen.characters.length,
    layer: 'source',
    sourceTextHash: RangeAnchorText.hashOf(text),
  )!;
}

void main() {
  late _Db db;
  late PersonalNotesService service;
  setUp(() {
    db = _Db();
    service = PersonalNotesService(database: db);
  });
  const book = 'בדיקה';
  const line = 'לפני תחילת הלימוד מטרה בסוף הפרק הראשון';
  Future<PersonalNote> add(
    String text, {
    String? selected,
    int at = 1,
    int? end,
  }) => service.createNote(
    bookId: book,
    bookContent: text,
    lineNumber: at,
    endLineNumber: end,
    content: 'תוכן מקורי',
    contentPlain: 'תוכן מקורי',
    contentFormat: PersonalNoteContentFormat.plain,
    tags: const ['עיון'],
    selectedText: selected,
    requireWordAnchor: selected != null,
    sourceSelectedText: selected,
    sourceSelectionOffset: selected == null
        ? null
        : text.split('\n')[at - 1].indexOf(selected),
  );
  Future<PersonalNote> reload(String text) async =>
      (await service.loadNotes(bookId: book, bookContent: text)).single;
  void preserved(PersonalNote a, PersonalNote b) {
    expect(b.id, a.id);
    expect(b.bookId, a.bookId);
    expect(b.tags, a.tags);
    expect(b.content, a.content);
    expect(b.contentPlain, a.contentPlain);
    expect(b.createdAt, a.createdAt);
    expect(b.updatedAt, a.updatedAt);
    expect(db.rows.length, 1);
  }

  test('C01 control - unique far placement, then no repeated write', () async {
    final original = await add(line, selected: 'מטרה');
    final changed = [...List.filled(20, 'אחר'), line].join('\n');
    final n = await reload(changed);
    preserved(original, n);
    expect(n.lineNumber, 21);
    final r = locateNoteWords(n, line)!;
    expect((r.start, r.end), (line.indexOf('מטרה'), line.indexOf('מטרה') + 4));
    final writes = db.repairs;
    expect(await reload(changed), n);
    expect(db.repairs, writes);
  });

  test('C02 same evidence at distances 5 and 6 is ambiguous', () {
    final result = uniqueAnchorPlace<int>(
      from: 10,
      length: 30,
      containing: () => [15, 16],
      placeAt: (i) => i == 15 || i == 16 ? i : null,
    );
    expect(result, isNull);
  });

  test('C03 duplicate near and far must not move the note', () async {
    final n = await add(line, selected: 'מטרה');
    final next = await reload(
      ['זר', line, ...List.filled(11, 'אחר'), line].join('\n'),
    );
    preserved(n, next);
    expect(next.hasLocation, isFalse);
  });

  test('C04 missing in B, unique return away from old line in C', () async {
    final n = await add(line, selected: 'מטרה');
    expect((await reload('זר')).status, PersonalNoteStatus.missing);
    final next = await reload([...List.filled(12, 'אחר'), line].join('\n'));
    preserved(n, next);
    expect(next.lineNumber, 13);
    expect(next.status, PersonalNoteStatus.located);
  });

  test('C05 an explicit short line note must stay a line note', () async {
    final n = await add('דברי תורה');
    expect(n.scope, PersonalNoteScope.lines);
    final next = await reload('פתיחה דברי תורה');
    preserved(n, next);
    expect(next.isWordAnchored, isFalse);
  });

  test('C06 two identical line targets must not select the first', () async {
    await add('פתיחה\nדברי תורה\nסיום', at: 2);
    final next = await reload('דברי תורה\nחדש\nדברי תורה');
    expect(next.hasLocation, isFalse);
  });

  test('C07 inserted inner section must not replace the old end', () async {
    final n = await add('ראשית\nאמצע\nסיום', end: 3);
    final next = await reload('ראשית\nנוסף\nאמצע\nסיום');
    preserved(n, next);
    // Under a v1 contiguous range the safe fallback is hidden. A future
    // representation can instead map the original members to {1,3,4}.
    if (next.hasLocation) {
      expect(
        [
          for (var i = 1; i <= 4; i++)
            if (next.coversLine(i)) i,
        ],
        [1, 3, 4],
      );
    } else {
      expect(next.status, PersonalNoteStatus.missing);
    }
  });

  test('C08 stale end after deletion cannot extend past book', () async {
    await add('ראשית\nאמצע\nסיום', end: 3);
    final next = await reload('ראשית\nאמצע');
    expect(next.hasLocation && next.coversLine(3), isFalse);
  });

  test('C09 legacy word with no context and two hits must abstain', () {
    expect(locateAnchor(rawLine: 'אמר אמר', anchorText: 'אמר'), isNull);
  });

  test('C10 no hint, no ordinal, multiple selections', () {
    expect(
      computeAnchorForSelection(rawLine: 'אמר אמר', selectedText: 'אמר'),
      isNull,
    );
  });

  test('C11 overlapping occurrence index must agree with plugin', () {
    final r = computeAnchorForSelection(
      rawLine: 'אאא',
      selectedText: 'אא',
      occurrenceIndex: 1,
    );
    expect(r?.start, 1);
    expect(r?.end, 3);
  });

  test('C12 short changed context cannot be active just by position', () {
    final a = _range('א כל ב', 'כל');
    expect(locateRangeAnchor(a, 'ג כל ד').found, isFalse);
    final p = const PluginHighlightAnchorService().resolve(
      anchor: a,
      sourceText: 'ג כל ד',
    );
    expect(p.status, isNot('active'));
    expect(p.range, isNull);
  });

  test('C13 matching source hash, inconsistent exactText in JSON', () {
    const text = 'פתיחה אב סיום';
    final data = {..._range(text, 'אב').toJson(), 'exactText': 'גד'};
    final a = PluginTextRangeAnchor.fromJson(data);
    expect(locateRangeAnchor(a, text).found, isFalse);
  });

  test('C14 fullContext also applies to punctuation', () {
    final a = _range('א : ב', ':');
    expect(locateRangeAnchor(a, 'מ א : ב ס', fullContext: true).found, isFalse);
  });

  test('C15 different internal word boundaries are not display settings', () {
    final q = AnchorQuery(
      before: '',
      text: 'אב גד',
      after: '',
      atStart: true,
      atEnd: true,
    );
    expect(
      matchAnchor(AnchorLetters.ofText('אבגד'), q).status,
      isNot(AnchorMatchStatus.found),
    );
  });

  test(
    'C16 broken passage map must not underline the entire passage',
    () async {
      final n = await add('ראשית\nסיום', at: 2);
      final html = buildAnnotatedLineHtml(
        rawLine: 'ראשית סיום',
        sourceLines: const ['ראשית', 'סיום'],
        lineIndex0: 0,
        notesForLine: [n],
        underlineColor: const Color(0xff111111),
      );
      expect(html, isNot(contains('otzaria://note?')));
    },
  );

  test(
    'C17 control - middle of a word, selection in the second occurrence',
    () {
      const raw = 'תלמוד תלמוד';
      final a = computeAnchorForSelection(
        rawLine: raw,
        selectedText: 'למו',
        sourceSelectionOffset: 7,
        sourceSelectionText: raw,
      )!;
      expect((a.start, a.end), (7, 10));
      final restored = locateAnchor(
        rawLine: raw,
        anchorText: 'למו',
        prefix: a.prefix,
        suffix: a.suffix,
        hintStart: a.start,
      )!;
      expect((restored.start, restored.end), (7, 10));
    },
  );

  test('C18 control - projected punctuation is never a whole line', () async {
    final n = await add('ראשית: סיום', selected: ':');
    final r = locateNoteWords(n, 'ראשית: סיום')!;
    expect('ראשית: סיום'.substring(r.start, r.end), ':');
    expect(locateNoteWords(n, 'ראשית סיום'), isNull);
  });

  test('C19 control - a point note keeps its document and page', () async {
    const a = PdfNoteAnchor(
      pageNumber: 7,
      x: 0.25,
      y: 0.75,
      documentId: 'doc-a',
    );
    final n = await service.createNote(
      bookId: book,
      bookContent: '',
      lineNumber: 7,
      content: 'עיון',
      contentPlain: 'עיון',
      contentFormat: PersonalNoteContentFormat.plain,
      pdfAnchor: a,
    );
    final next = await reload('טקסט אחר');
    preserved(n, next);
    expect(next.pdfAnchor, a);
    expect(next.lineNumber, 7);
  });

  test('C20 control - coincident notes expose both independent IDs', () async {
    final a = await add(line, selected: 'מטרה');
    final b = await add(line, selected: 'מטרה');
    final html = buildAnnotatedLineHtml(
      rawLine: line,
      sourceLine: line,
      notesForLine: [a, b],
      lineIndex0: 0,
      underlineColor: const Color(0xff111111),
    );
    final href = RegExp(r'href="(otzaria://note\?[^"]+)"')
        .firstMatch(html)!
        .group(1)!;
    expect(
      personalNotesForPreview(href, [a, b]).map((n) => n.id),
      unorderedEquals([a.id, b.id]),
    );
  });

  test(
    'C21 deleting a word must not transfer it to a nearby quotation',
    () async {
      const text = 'ועוד שם אמר רבא הלכה כרבי עקיבא מחבירו ולא מחביריו';
      final n = await add('$text\nאחר\n$text', selected: 'רבא');
      final changed = text.replaceFirst('רבא ', '');
      final next = await reload('$changed\nאחר\n$text');
      preserved(n, next);
      expect(next.lineNumber, isNot(3));
      expect(locateNoteWords(next, changed), isNull);
    },
  );

  test(
    'C22 changed order of the first five words is not proof of identity',
    () async {
      await add('אחד שני שלישי רביעי חמישי סיום');
      final next = await reload('חמישי רביעי שלישי שני אחד פתיחה');
      expect(next.hasLocation, isFalse);
    },
  );

  test(
    'C23 edited mark may not move merely because one short word survived',
    () async {
      final n = await add('לפני הלימוד כל הפרק הראשון', selected: 'כל');
      final next = await reload('טקסט אחר\nכותרת כל העמודים');
      preserved(n, next);
      expect(next.lineNumber, isNot(2));
    },
  );

  test('C24 control - no cross-book load even for identical content', () async {
    final n = await add(line, selected: 'מטרה');
    final other = await service.loadNotes(bookId: 'אחר', bookContent: line);
    expect(other, isEmpty);
    expect(db.rows[n.id], n);
    expect(db.repairs, 0);
  });

  test('C25 punctuation at the edges of the selection stays in it', () async {
    const quoted = 'אמר (רבי), הלכה: "כך" ולא אחרת בשום פנים';
    for (final chosen in ['(רבי),', 'הלכה:', '"כך"']) {
      db.rows.clear();
      await add(quoted, selected: chosen);
      const now = 'הנה $quoted';
      final next = await reload(now);
      final r = locateNoteWords(next, now)!;
      expect(now.substring(r.start, r.end), chosen);
    }
  });

  test(
    'C26 a range of lines moves whole, though its lines are alike',
    () async {
      const range = ['ראשית העניין הזה', 'אמצע העניין הזה', 'סיום העניין הזה'];
      List<String> other(int from, int count) => [
        for (var i = from; i < from + count; i++) 'שורה אחרת ${'א' * (i + 1)}',
      ];
      await add(
        [...other(0, 3), ...range, ...other(3, 9)].join('\n'),
        at: 4,
        end: 6,
      );
      final next = await reload(
        [...other(0, 3), ...other(3, 7), ...range, ...other(10, 2)].join('\n'),
      );
      expect((next.lineNumber, next.endLineNumber), (11, 13));
      expect(next.hasLocation, isTrue);
    },
  );

  test('C27 a line that moved away is not the line in its old place', () async {
    final before = ['פתיחה אחת', 'דין ראשון כאן', 'דין שני כאן', 'סוף הפרק'];
    await add(before.join('\n'), at: 2, end: 3);
    final next = await reload(
      [
        'פתיחה אחת',
        'דין שלישי כאן',
        'דין שני כאן',
        'סוף הפרק',
        before[1],
      ].join('\n'),
    );
    expect(next.hasLocation, isFalse);
  });

  test('C28 the edited original is not replaced by its whole copy', () async {
    const word = 'אמר רבי יוחנן הלכה זו של מטרה נאמרה בסיני ואין חולק עליה';
    await add(['לפני', word, 'אחרי'].join('\n'), selected: 'מטרה', at: 2);
    final edited = word.replaceFirst('נאמרה', 'נמסרה');
    final next = await reload(
      ['לפני', edited, 'אחרי', 'עוד שורה', word].join('\n'),
    );
    expect(next.lineNumber, 2);
    expect(next.hasLocation, isTrue);
  });

  test(
    'C29 a short word left in a foreign paragraph is not the mark',
    () async {
      await add('לפני\nכל\nאחרי', selected: 'כל', at: 2);
      final next = await reload('לפני\nפסקה זרה שיש בה כל דבר אחר\nאחרי');
      expect(next.hasLocation, isFalse);
      expect(
        locateRangeAnchor(_range('כל', 'כל'), 'פסקה זרה עם כל דבר').found,
        isFalse,
      );
    },
  );

  test('C30 a word anchor with no context holds only at its own place', () {
    const source = 'אלף בית גימל';
    const none = PluginAnchorContext(
      raw: '',
      normalized: '',
      maxGraphemes: 30,
      actualGraphemes: 0,
      truncatedAtBoundary: true,
    );
    final real = _range(source, 'בית');
    final imported = PluginTextRangeAnchor(
      layer: real.layer,
      start: real.start,
      end: real.end,
      exactText: real.exactText,
      beforeText: none,
      afterText: none,
      occurrenceIndexInSection: 0,
      occurrenceCountInSection: 1,
    );
    expect(locateRangeAnchor(imported, '$source דלת').found, isTrue);
    expect(locateRangeAnchor(imported, 'אלף גימל דלת בית').found, isFalse);
  });
}
