// Which place is chosen when several are possible, and when none is: the QA
// acceptance cases (Q, X), and one minimal case per family of wrong placements
// that random_updates_test.dart found (F). Every family has a control that the
// valid mark still shows. Synthetic data only.
import 'dart:convert';

import 'package:characters/characters.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/text_anchor/anchor_paragraphs.dart';
import 'package:otzaria/book_common/text_anchor/range_anchor_locator.dart';
import 'package:otzaria/personal_notes/models/notes_book_text.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/services/personal_notes_service.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/personal_notes/utils/note_anchor_utils.dart';
import 'package:otzaria/personal_notes/utils/note_locator.dart';
import 'package:otzaria/plugins/models/plugin_reader_selection.dart';
import 'package:otzaria/plugins/services/plugin_highlight_registry.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';

class _Store implements PersonalNotesDatabase {
  final rows = <String, PersonalNote>{};
  @override
  Future<List<PersonalNote>> loadNotes(String key) async =>
      rows.values.where((row) => row.bookId == key).toList();
  @override
  Future<void> insertNote(PersonalNote note) async {
    rows[note.id] = note;
  }

  @override
  Future<Set<String>> updateNoteLocations(
    List<({PersonalNote was, PersonalNote now})> changes,
  ) async {
    for (final c in changes) {
      rows[c.now.id] = c.now;
    }
    return <String>{};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

PluginTextRangeAnchor _range(String raw, String chosen) {
  final start = raw.substring(0, raw.indexOf(chosen)).characters.length;
  return const ReaderSelectionService().buildRangeAnchor(
    text: raw,
    startGrapheme: start,
    endGrapheme: start + chosen.characters.length,
    layer: 'source',
    sourceTextHash: RangeAnchorText.hashOf(raw),
  )!;
}

void main() {
  const key = 'ניסוי|user';
  const block = ['ראש', 'מבוא', 'לפני', 'מרכז העניין', 'אחרי', 'המשך', 'סוף'];
  const twin = ['זר א', 'זר ב', 'לפני', 'מרכז העניין', 'אחרי', 'זר ג', 'זר ד'];
  const old = ['מבוא', 'ראשית', 'אמצע', 'סיום', 'סוף'];
  late _Store store;
  late PersonalNotesService service;
  setUp(() {
    store = _Store();
    service = PersonalNotesService(database: store);
  });
  Future<PersonalNote> add(
    List<String> lines,
    int first, {
    int? last,
    String source = '',
  }) => service.createNote(
    source: source,
    bookId: key,
    bookContent: lines.join('\n'),
    lineNumber: first,
    endLineNumber: last,
    content: 'הערה',
    contentPlain: 'הערה',
    contentFormat: PersonalNoteContentFormat.plain,
    tags: const ['לימוד'],
  );
  Future<PersonalNote> load(List<String> lines) async =>
      (await service.loadNotes(
        bookId: key,
        bookContent: lines.join('\n'),
      )).single;

  test(
    'Q01 legacy range beyond shortened book does not abort other notes',
    () async {
      final original = await add(old, 2, last: 4);
      store.rows[original.id] = original.withoutEvidence();
      final other = await add(old, 1);
      final loaded = await service.loadNotes(
        bookId: key,
        bookContent: 'מבוא\nראשית',
      );
      expect(loaded, hasLength(2));
      final legacy = loaded.firstWhere((n) => n.id == original.id);
      expect(legacy.hasLocation, isFalse);
      expect(legacy.content, original.content);
      expect(legacy.tags, original.tags);
      expect(loaded.firstWhere((n) => n.id == other.id).content, other.content);
    },
  );

  test('Q02 a legacy range stays as it was saved, and is followed', () async {
    final n = await add(old, 2, last: 4);
    store.rows[n.id] = n.withoutEvidence();
    final kept = await load(old);
    expect((kept.lineNumber, kept.endLineNumber), (2, 4));
    // from here on every member counts
    final moved = await load(['נוסף', ...old]);
    expect((moved.lineNumber, moved.endLineNumber), (3, 5));
    final result = await load(['מבוא', 'ראשית', 'פרק זר', 'סיום', 'סוף']);
    expect(result.coversLine(3), isFalse);
  });

  test('Q03 unrelated middle replacement is not a verified member', () async {
    await add(old, 2, last: 4);
    final result = await load(['מבוא', 'ראשית', 'פרק זר', 'סיום', 'סוף']);
    expect(result.coversLine(3), isFalse);
  });

  test(
    'Q04 just one surviving title cannot prove the other two members',
    () async {
      await add(old, 2, last: 4);
      final result = await load([
        'מבוא',
        'ראשית',
        'זר לחלוטין',
        'שונה לגמרי',
        'סוף',
      ]);
      expect(result.coversLine(3) || result.coversLine(4), isFalse);
    },
  );

  test(
    'Q05 matching immediate neighbors at old index, original moved as a block',
    () async {
      await add(block, 4);
      final result = await load([...twin, ...block]);
      expect(result.lineNumber, isNot(4));
      if (result.hasLocation) expect(result.lineNumber, 11);
    },
  );

  test(
    'Q06 control: original remains and outer neighbors disambiguate',
    () async {
      await add(block, 4);
      final result = await load([...block, ...twin]);
      expect(result.lineNumber, 4);
    },
  );

  test('Q07 copied full block, no additional discriminator', () async {
    await add(block, 4);
    expect((await load([...block, ...block])).hasLocation, isFalse);
  });

  test('Q08 unchanged validated group must move intact', () async {
    final before = await add(old, 2, last: 4);
    final result = await load(['נוסף', ...old]);
    expect((result.lineNumber, result.endLineNumber), (3, 5));
    expect(result.evidence, before.evidence);
    expect(result.updatedAt, before.updatedAt);
  });

  test('Q09 ambiguous source key cannot grant a drawable target by text alone', () async {
    final before = await add(old, 2);
    final notes = await service.loadNotes(
      bookId: key,
      bookContent: old.join('\n'),
      sharesKey: () async => true,
    );
    expect(store.rows[before.id], before);
    // A future adapter may keep a row for review while suppressing only paint.
    expect(notes.any((n) => n.hasLocation), isFalse);
  });

  test('Q10 source and selection hints exactly between equal hits', () {
    expect(
      computeAnchorForSelection(
        rawLine: 'א א',
        selectedText: 'א',
        selectionColumnHint: 1,
      ),
      isNull,
    );
  });

  test(
    'Q11 changed source and two indistinguishable 30-character contexts',
    () {
      final part = '${'א' * 35} מטרה ${'ב' * 35}';
      final saved = _range(part, 'מטרה');
      expect(locateRangeAnchor(saved, '$part $part').found, isFalse);
      expect(locateRangeAnchor(saved, part).found, isTrue);
    },
  );

  test('Q12 shifted UTF16 endpoints are rejected or recomputed', () {
    const raw = 'אָב מטרה סוף';
    final saved = _range(raw, 'מטרה');
    final json = saved.toJson();
    for (final side in ['start', 'end']) {
      final fields = Map<String, dynamic>.from(json[side] as Map);
      fields['utf16'] = (fields['utf16'] as int) + 1;
      json[side] = fields;
    }
    final PluginTextRangeAnchor imported;
    try {
      imported = PluginTextRangeAnchor.fromJson(json);
    } on FormatException {
      return;
    }
    final resolved = locateRangeAnchor(imported, raw).range;
    if (resolved == null) return;
    expect(raw.substring(resolved.start.utf16, resolved.end.utf16), 'מטרה');
  });

  test(
    'Q13 title-only plugin record must not paint or reanchor in private book',
    () {
      final registry = PluginHighlightRegistry.forTesting();
      addTearDown(registry.dispose);
      registry.setHighlight(
        ownerPluginId: 'qa',
        payload: {
          'bookId': 'ניסוי',
          'sectionIndex': 0,
          'range': _range('מטרה', 'מטרה').toJson(),
          'style': {'backgroundColor': '#ffcc00'},
        },
      );
      final visible = registry.getAllHighlights(
        bookId: 'ניסוי',
        bookUid: 'uid:private',
        sectionIndex: 0,
      );
      final changed = registry.reanchorSection(
        bookId: 'ניסוי',
        bookUid: 'uid:private',
        sectionIndex: 0,
        sourceText: 'שונה',
      );
      expect((visible.length, changed.length), (0, 0));
    },
  );

  test('Q14 mismatched evidence span cannot authorize extra lines', () async {
    final n = await add(old, 2);
    final inconsistent = n.copyWith(endLineNumber: 4);
    final result = NoteLocator(
      AnchorParagraphs(old),
      bookTitle: 'ניסוי',
    ).locate(inconsistent);
    expect(result.coversLine(4), isFalse);
  });

  test('Q15 invalid explicit end is rejected before writing', () async {
    await expectLater(add(old, 2, last: 50), throwsArgumentError);
    expect(store.rows, isEmpty);
  });

  test(
    'Q16 control: temporary disappearance, then recovery with evidence',
    () async {
      final original = await add(block, 4);
      final missing = await load(['אחר']);
      expect(missing.hasLocation, isFalse);
      final recovered = await load(['חדש', ...block]);
      expect(recovered.lineNumber, 5);
      expect(recovered.id, original.id);
      expect(recovered.evidence, original.evidence);
    },
  );

  // --- families of the random updates ---

  Future<PersonalNote> words(List<String> lines, int at, String text) =>
      service.createNote(
        bookId: key,
        bookContent: lines.join('\n'),
        lineNumber: at,
        content: 'הערה',
        contentPlain: 'הערה',
        contentFormat: PersonalNoteContentFormat.plain,
        selectedText: text,
        sourceSelectedText: text,
        sourceSelectionOffset: lines[at - 1].indexOf(text),
        requireWordAnchor: true,
      );
  const around = ['פתח דבר', 'שער ראשון', 'שער שני', 'שער שלישי', 'חתימה'];
  const sentence = 'מאימתי קורין את שמע בערבית משעה שהכהנים נכנסים';
  final marked = [...around.take(2), sentence, ...around.skip(2)];

  test(
    'F01 the marked words were deleted and the sentence is quoted beside',
    () async {
      await words(marked, 3, 'קורין את שמע');
      final next = await load([
        ...around.take(2),
        'מאימתי בערבית משעה שהכהנים נכנסים',
        sentence,
        ...around.skip(2),
      ]);
      if (next.hasLocation) expect(locateNoteWords(next, sentence), isNotNull);
      expect(next.lineNumber, isNot(4), reason: 'הציטוט אינו מה שסומן');
    },
  );

  test(
    'F02 the original was edited and a whole copy stands far away',
    () async {
      await words(marked, 3, 'קורין את שמע');
      final next = await load([
        ...around.take(2),
        '$sentence לאכול בתרומתן',
        ...around.skip(2),
        'נוסף',
        sentence,
      ]);
      expect(next.lineNumber, 3);
    },
  );

  test('F03 the edited original is itself copied', () async {
    await add(marked, 3);
    const edited = '$sentence לאכול';
    final beside = await load([
      ...around.take(2),
      edited,
      ...around.skip(2),
      'נוסף',
      edited,
    ]);
    expect(beside.lineNumber, 3, reason: 'השכנות מבדילות');
    final alike = await load([
      ...around.take(2),
      edited,
      ...around.skip(2),
      ...around.take(2),
      edited,
      ...around.skip(2),
    ]);
    expect(alike.hasLocation, isFalse, reason: 'שום דבר אינו מבדיל');
  });

  test(
    'F04 a marked paragraph that was split or merged is not whole',
    () async {
      await add(marked, 3);
      final split = await load([
        ...around.take(2),
        'מאימתי קורין את שמע בערבית',
        'משעה שהכהנים נכנסים',
        ...around.skip(2),
      ]);
      expect(split.hasLocation, isFalse);
      final merged = await load([
        ...around.take(2),
        '$sentence שער שני',
        ...around.skip(3),
      ]);
      expect(merged.hasLocation, isFalse);
      expect((await load(marked)).lineNumber, 3, reason: 'הנוסח המקורי חזר');
    },
  );

  test('F05 a marked word inside a split paragraph stays marked', () async {
    await words(marked, 3, 'בערבית');
    final next = await load([
      ...around.take(2),
      'מאימתי קורין את שמע בערבית משעה',
      'שהכהנים נכנסים',
      ...around.skip(2),
    ]);
    expect(next.lineNumber, 3);
  });

  test('F06 one of two identical paragraphs is gone', () async {
    final twice = ['ראש', sentence, 'אמצע', 'המשך', sentence, 'סוף'];
    await add(twice, 2);
    expect(
      (await load(['ראש', 'אמצע', 'המשך', sentence, 'סוף'])).hasLocation,
      isFalse,
      reason: 'מה שנשאר עומד בין השכנות של האחרת',
    );
    expect(
      (await load(['ראש', sentence, 'אמצע', 'המשך', 'סוף'])).lineNumber,
      2,
    );
  });

  test(
    'F07 a line that is written all over the book keeps its own place',
    () async {
      final gemara = [
        for (var i = 0; i < 60; i++) ...['משנה', 'סעיף $i', 'גמרא'],
      ];
      await add(gemara, 91);
      expect((await load(['חדש', 'ועוד', ...gemara])).lineNumber, 93);
      expect((await load(gemara.sublist(30))).lineNumber, 61);
    },
  );

  test('F08 a paragraph that moved with one neighbour', () async {
    await add(marked, 3);
    final next = await load([
      around[0],
      around[2],
      around[3],
      around[1],
      sentence,
      around[4],
    ]);
    expect(next.lineNumber, 5);
  });

  test('F14 an ordinary update: lines added above, a verse corrected, and the '
      'marked verse quoted below', () async {
    const verses = [
      'פרק ראשון',
      'בראשית ברא אלהים את השמים ואת הארץ',
      'והארץ היתה תהו ובהו וחשך על פני תהום',
      'ויאמר אלהים יהי אור ויהי אור',
      'וירא אלהים את האור כי טוב',
      'ויקרא אלהים לאור יום ולחשך קרא לילה',
      'ויאמר אלהים יהי רקיע בתוך המים',
    ];
    await add(verses, 2);
    final updated = [
      verses[0],
      'פתיחה חדשה שנוספה בעדכון',
      'ועוד שורה חדשה',
      ...verses.sublist(1, 3),
      '${verses[3]} וזה לשון הפסוק',
      ...verses.sublist(4),
    ];
    expect((await load([...updated, verses[1], verses[3]])).lineNumber, 4);
    // כשהמקור עצמו נמחק, ציטוט שלו בתוך פסקה אחרת אינו מקבל את ההערה.
    final deleted = await load([
      ...[...updated]..remove(verses[1]),
      'אמר רבי יצחק: ${verses[1]}',
    ]);
    expect(deleted.hasLocation, isFalse);
  });

  test('F09 the member lines of a range changed their order', () async {
    await add(old, 2, last: 4);
    for (final lines in [
      ['מבוא', 'אמצע', 'ראשית', 'סיום', 'סוף'],
      ['מבוא', 'ראשית', 'אמצע', 'אמצע', 'סיום', 'סוף'],
      ['מבוא', 'ראשית', '', 'אמצע', 'סיום', 'סוף'],
      ['מבוא', 'ראשית', 'סיום', 'סוף'],
    ]) {
      final next = await load(lines);
      final shown = [
        for (final (i, line) in lines.indexed)
          if (next.coversLine(i + 1) && line.isNotEmpty) line,
      ];
      expect(
        shown.isEmpty || shown.join() == 'ראשיתאמצעסיום',
        isTrue,
        reason: '$lines -> $shown',
      );
    }
    final outside = await load(['חדש', 'מבוא', ...old.sublist(1), 'נוסף']);
    expect((outside.lineNumber, outside.endLineNumber), (3, 5));
  });

  test('F10 a word in a doubled sentence: note and plugin agree', () async {
    final part = '${'א' * 40} מטרה ${'ב' * 40}';
    final note = await words([part], 1, 'מטרה');
    final saved = _range(part, 'מטרה');
    for (final doubled in ['$part $part', '$part, $part.']) {
      expect(locateNoteWords(note, doubled), isNull);
      expect(locateRangeAnchor(saved, doubled).found, isFalse);
    }
    // כשהכפל היה שם כשסומן, המופע ידוע כל עוד הפסקה לא השתנתה.
    final twice = '$part $part';
    final second = twice.lastIndexOf('מטרה');
    final own = await service.createNote(
      bookId: 'אחר',
      bookContent: twice,
      lineNumber: 1,
      content: 'הערה',
      contentPlain: 'הערה',
      contentFormat: PersonalNoteContentFormat.plain,
      selectedText: 'מטרה',
      sourceSelectedText: 'מטרה',
      sourceSelectionOffset: second,
    );
    expect(locateNoteWords(own, twice)?.start, second);
  });

  test('F11 all the surroundings are doubled as well', () async {
    await words(marked, 3, 'קורין את שמע');
    expect((await load([...marked, ...marked])).hasLocation, isFalse);
    expect((await load(marked)).lineNumber, 3);
  });

  test(
    'F12 corrupt evidence is ignored, and does not stop the others',
    () async {
      final note = await words(marked, 3, 'קורין את שמע');
      final json = note.toJson();
      for (final broken in [
        '{',
        '[]',
        '{"l":[]}',
        '{"l":["a"],"w":["1"],"b":[],"a":[],"n":0,"v":"x"}',
        '{"l":["a"],"w":["0.5"],"b":["^"],"a":["^"],"n":0,"v":"x"}',
        '{"l":["a","b"],"w":["1"],"b":["^"],"a":["^"],"n":0,"v":"x"}',
        '{"l":["a"],"w":["1"],"b":["^"],"a":["^"],"n":-4,"v":"x"}',
      ]) {
        final read = PersonalNote.fromJson({...json, 'anchorEvidence': broken});
        expect(read.evidence, isNull, reason: broken);
        store.rows[note.id] = read;
        expect((await load(marked)).lineNumber, 3, reason: broken);
      }
    },
  );

  test('F13 offsets of every unit agree in points, marks and rare letters', () {
    const raw =
        'בְּרֵאשִׁ֖ית 𝔸 בָּרָ֣א \u200fאֱלֹהִים\u200e כל\u00a0אדם בית־ספר שׁוֹרֶק, ﬡבג';
    for (final chosen in [
      'בָּרָ֣א',
      'אֱלֹהִים',
      'אדם',
      'ספר',
      'וֹרֶ',
      ',',
      'ﬡב',
    ]) {
      final json = _range(raw, chosen).toJson();
      for (final unit in ['utf16', 'codePoint']) {
        final shifted = {
          ...json,
          for (final side in ['start', 'end'])
            side: {
              ...(json[side] as Map),
              unit: (json[side] as Map)[unit] + 3,
            },
        };
        for (final text in [raw, 'חדש $raw']) {
          final found = locateRangeAnchor(
            PluginTextRangeAnchor.fromJson(shifted),
            text,
          ).range;
          if (found == null) continue;
          expect(
            text.substring(found.start.utf16, found.end.utf16),
            chosen,
            reason: '$unit ב־$text',
          );
          expect(
            String.fromCharCodes(
              text.runes
                  .skip(found.start.codePoint)
                  .take(
                    found.end.codePoint - found.start.codePoint,
                  ),
            ),
            chosen,
          );
        }
      }
      expect(locateRangeAnchor(_range(raw, chosen), raw).found, isTrue);
    }
  });

  test('F14 a line whose edge was cut off and then edited', () async {
    const line = 'ראשית הדברים נקודת העניין המשך וסיום הפסקה';
    await add(['לפני', line, 'אחרי'], 2);
    for (final now in [
      ['ראשית', 'הדברים נקודת העניין וסיום הפסקה'],
      ['ראשית הדברים נקודת המשך וסיום', 'הפסקה'],
    ]) {
      final shown = await load(['לפני', ...now, 'אחרי']);
      expect(shown.hasLocation, isFalse, reason: '$now');
    }
    expect((await load(['לפני', '$line נוסף', 'אחרי'])).lineNumber, 2);
  });

  test(
    'F15 only part of a word was left where the copied line stood',
    () async {
      const lines = ['פתיחה ארוכה', 'משנה שניה', 'השחר', 'מאימתי קורין', 'סוף'];
      await words(lines, 3, 'השח');
      final quoted = ['השחר', ...lines.sublist(0, 2), 'ר', ...lines.sublist(3)];
      expect((await load(quoted)).hasLocation, isFalse);
      final moved = ['השחר', ...lines.sublist(0, 2), ...lines.sublist(3)];
      expect((await load(moved)).lineNumber, 1);
    },
  );

  test('F16 one letter of the original is left beside its quotation', () async {
    const lines = ['פתיחה', 'משנה שניה', 'בלבד', 'מאימתי קורין', 'סוף'];
    await words(lines, 3, 'בלב');
    // the line after it was joined to another, so only one neighbour is left
    final now = ['בלבד', 'פתיחה', 'משנה שניה', 'ד', 'מאימתי קורין סוף'];
    expect((await load(now)).hasLocation, isFalse);
    expect((await load(['בלבד', 'פתיחה', 'משנה שניה'])).lineNumber, 1);
  });

  // The place that is shown depends on the book and not on the editions of it
  // that were opened on the way.
  group('F17 the same place with and without the versions between', () {
    const far = [
      'שער ראשון', 'שער שני', 'לפני לפניו', 'לפניו', //
      'דברי שהכהנים סוף קורין אומרים תורה ולא', 'אחריו', 'אחרי אחריו',
      'שער שלישי', 'סוף הספר',
    ];
    final moved = [
      ...far.where((l) => l != far[4]).take(6),
      far[4],
      'סוף הספר',
    ];
    final edited = [
      for (final line in moved)
        line == far[4] ? 'דברי סוף קורין אומרים תורה ולא' : line,
    ];
    for (final (name, versions, shown) in [
      // none of its neighbours is beside it: unknown, whatever was opened
      ('moved and then edited', [moved, edited], null),
      (
        'its old line number is now a line with one of its words',
        [
          [...far, 'נוסף'],
          [far[4], 'תורה', ...far.where((l) => l != far[4])],
        ],
        1,
      ),
    ]) {
      test(name, () async {
        Future<int?> after(List<List<String>> versions) async {
          store.rows.clear();
          await words(far, 5, 'אומרים תורה ולא');
          late PersonalNote note;
          for (final lines in versions) {
            note = await load(lines);
          }
          return note.lineNumber;
        }

        expect(await after([versions.last]), shown);
        expect(await after(versions), shown);
      });
    }
  });

  // Nothing in the text tells these from the original, so the words are not
  // marked; the list opens the paragraph that stands where the original did.
  test('F18 a copy of half the paragraph took its place', () async {
    const lines = ['לפניו', 'הלכה כאביי רבא תנו רבא כלי', 'אחריו', 'סוף'];
    await words(lines, 2, 'נו');
    final now = await load([
      'הלכה כאביי רבא',
      'תנו רבא כלי',
      'לפניו',
      'תנו רבא כלי',
      'אחריו',
      'סוף', //
    ]);
    expect(
      now.hasLocation && locateNoteWords(now, 'תנו רבא כלי') != null,
      isFalse,
    );
    expect((await load(lines)).lineNumber, 2);
    expect(locateNoteWords(await load(lines), lines[1]), isNotNull);
  });

  group('X follow-up acceptance cases', () {
    Future<PersonalNote> from(
      String uid,
      List<String> lines,
      bool shared,
    ) async => (await service.loadNotes(
      bookId: key,
      loadBook: () async => NotesBookText(lines.join('\n'), source: uid),
      sharesKey: () async => shared,
    )).single;

    test('X01 only the other book of the same title remains', () async {
      final n = await add(old, 2, source: 'uid:1');
      for (final shared in [true, false]) {
        expect((await from('uid:2', old, shared)).hasLocation, isFalse);
        expect(store.rows[n.id], n);
      }
      expect((await from('uid:1', old, true)).hasLocation, isTrue);
    });

    test('X03 the end of a range beside a word anchor means nothing', () async {
      final n = await words(marked, 3, 'קורין את שמע');
      final other = await service.createNote(
        bookId: key,
        bookContent: marked.join('\n'),
        lineNumber: 1,
        content: 'אחרת',
        contentPlain: 'אחרת',
        contentFormat: PersonalNoteContentFormat.plain,
      );
      for (final end in [999, 1]) {
        for (final row in [n, n.withoutEvidence()]) {
          store.rows[n.id] = row.copyWith(endLineNumber: end);
          final shown = await service.loadNotes(
            bookId: key,
            bookContent: marked.join('\n'),
          );
          final broken = shown.firstWhere((row) => row.id == n.id);
          expect((broken.lineNumber, broken.lastLineNumber), (3, 3));
          expect(shown.firstWhere((row) => row.id == other.id).lineNumber, 1);
        }
      }
    });

    test('X04 evidence of the right lines with another line number', () async {
      for (final n in [
        await add(old, 2),
        await words(marked, 3, 'קורין את שמע'),
      ]) {
        store.rows.clear();
        final lines = n.isWordAnchored ? marked : old;
        final json = n.toJson();
        final evidence = jsonDecode(json['anchorEvidence'] as String) as Map;
        store.rows[n.id] = PersonalNote.fromJson({
          ...json,
          'anchorEvidence': jsonEncode({...evidence, 'n': 0}),
        });
        expect((await load(lines)).lineNumber, n.lineNumber);
      }
    });

    // Hiding it, as asked, also hides a note whose book did not change: a
    // repeated opening is not a sign of a change. A quarter of the notes that
    // random_updates_test.dart makes would be lost on the unchanged book.
    test(
      'X05 a legacy note at a repeated line stays and is followed',
      () async {
        const twins = ['חדש', 'ראשית', 'עוד', 'מבוא', 'ראשית', 'סוף'];
        final n = await add(twins, 2);
        store.rows[n.id] = n.withoutEvidence();
        expect((await load(twins)).lineNumber, 2);
        expect((await load(['הקדמה', 'שער', ...twins])).lineNumber, 4);
        expect((await load(twins)).lineNumber, 2);
      },
    );
  });
}
