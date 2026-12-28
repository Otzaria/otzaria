/// הערות שנשמרו בגרסאות קודמות, במסדים ישנים ובכתב מחוץ למישור הבסיסי:
/// אחרי העדכון הן נשארות במקומן, והעריכה אינה מקצרת אותן.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/book_common/text_anchor/anchor_letters.dart';
import 'package:otzaria/book_common/text_anchor/paragraph_evidence.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/messages/notes_messages.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/personal_notes/services/personal_notes_service.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/personal_notes/utils/note_collection_utils.dart';
import 'package:otzaria/personal_notes/utils/note_location_edit.dart';
import 'package:otzaria/personal_notes/utils/personal_notes_book_key.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../book_common/text_anchor/random_updates_model.dart' show FakeNotesDb;
import '../helpers/seforim_fixture_db.dart';
import '../test_helpers/memory_cache_provider.dart';

const _key = 'בדיקה';
const _lines = [
  'מבוא לספר',
  'ראשית הדברים נקודת העניין וסיום הפסקה',
  'המשך הדברים בפסקה השנייה של הטווח',
  'סיום הספר',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeNotesDb db;
  late PersonalNotesService service;
  setUp(() {
    db = FakeNotesDb();
    service = PersonalNotesService(database: db);
  });

  Future<PersonalNote> save(int first, int last) async {
    final note = await service.createNote(
      bookId: _key,
      bookContent: _lines.join('\n'),
      lineNumber: first,
      endLineNumber: last,
      content: 'הערה',
      contentPlain: 'הערה',
      contentFormat: PersonalNoteContentFormat.plain,
    );
    return db.rows[note.id] = note.withoutEvidence();
  }

  Future<PersonalNote> load(List<String> lines) async =>
      (await service.loadNotes(
        bookId: _key,
        bookContent: lines.join('\n'),
      )).single;

  group('טווח שורות מגרסה קודמת', () {
    test('נשאר כולו כשהספר לא השתנה', () async {
      final saved = await save(2, 3);
      for (var i = 0; i < 2; i++) {
        final shown = await load(_lines);
        expect((shown.lineNumber, shown.endLineNumber), (2, 3));
        expect(shown.hasLocation, isTrue);
      }
      expect(db.rows[saved.id]!.withoutEvidence(), saved);
      expect(db.rows[saved.id]!.evidence!.span, 2);
    });

    test('זז כולו עם השורה הראשונה שלו, וחוזר', () async {
      await save(2, 3);
      final moved = await load(['נוסף', ..._lines]);
      expect((moved.lineNumber, moved.endLineNumber), (3, 4));
      final back = await load(_lines);
      expect((back.lineNumber, back.endLineNumber), (2, 3));
    });

    test('נשאר כשתחילת הכותרת שלו חוזרת בספר', () async {
      final lines = [..._lines, _lines[1], 'שורה אחרת'];
      final saved = await save(2, 3);
      db.rows[saved.id] = saved;
      final shown = await load(lines);
      expect((shown.lineNumber, shown.endLineNumber), (2, 3));
    });

    test('שאינו נכנס בספר מחכה, עם השורות שנשמרו לו', () async {
      final saved = await save(2, 4);
      final shown = await load(_lines.sublist(0, 3));
      expect(shown.hasLocation, isFalse);
      expect((await load(_lines)).endLineNumber, saved.endLineNumber);
    });
  });

  // הנוסח שהגרסה הקודמת שמרה מולו, ונוסחים שבהם השורה זזה או הועתקה.
  group('מיקום משוער של הערה מגרסה קודמת', () {
    const verse = 'ראשית הדברים נקודת העניין';
    const saved = ['שער', 'מבוא', verse, 'אחרי', 'סוף'];
    const copied = ['שער', 'מבוא', verse, 'ביניים', verse, 'אחרי', 'סוף'];

    Future<PersonalNote> legacy(List<String> lines, int line) async {
      final note = await service.createNote(
        bookId: _key,
        bookContent: lines.join('\n'),
        lineNumber: line,
        content: 'הערה',
        contentPlain: 'הערה',
        contentFormat: PersonalNoteContentFormat.plain,
        tags: const ['תג'],
      );
      return db.rows[note.id] = note.withoutEvidence();
    }

    test('שורה יחידה בספר שלא השתנה אינה משוערת', () async {
      await legacy(saved, 3);
      final shown = await load(saved);
      expect(shown.lineNumber, 3);
      expect(shown.isPlaceEstimated, isFalse);
      expect(noteEstimatedPlace(shown), isNull);
      // גם אחרי שזזה עם שכנותיה: הראיות שלה אינן בספק.
      final moved = await load(['נוסף', ...saved]);
      expect((moved.lineNumber, moved.isPlaceEstimated), (4, false));
    });

    test('שורה שחוזרת מוצגת במקומה, עם הסבר', () async {
      await legacy(copied, 3);
      final shown = await load(copied);
      expect(shown.lineNumber, 3);
      expect(shown.isPlaceEstimated, isTrue);
      expect(noteEstimatedPlace(shown), contains('3'));
      expect(db.rows.values.single.evidence!.origin, 2);
    });

    test('עותק שנפתח ראשון אינו מחליף את המקור: הנוסח חזר', () async {
      await legacy(saved, 3);
      // העותק הוא בשורה שנשמרה, והמקור ירד: אין דרך לדעת, וזה מוסבר.
      final first = await load(copied);
      expect((first.lineNumber, first.isPlaceEstimated), (3, true));
      final back = await load(saved);
      expect((back.lineNumber, back.isPlaceEstimated), (3, true));
    });

    test('מקום שנלמד בשורה אחרת מפנה את מקומו לשורה שנשמרה', () async {
      final note = await legacy(saved, 3);
      final away = await load(['שער', verse, 'זר', 'אחר', 'סוף']);
      expect((away.lineNumber, away.isPlaceEstimated), (2, true));
      expect(db.rows[note.id]!.evidence!.origin, 2);
      expect((await load(saved)).lineNumber, 3);
      // גם כשהעותק ההוא נשאר בספר.
      await load(['שער', verse, 'זר', 'אחר', 'סוף']);
      final both = await load(['שער', verse, verse, 'אחרי', 'סוף']);
      expect(both.lineNumber, 3);
    });

    test('הראיות של הנוסח שנפתח ראשון נשמרות עד שהוא חוזר', () async {
      await legacy(copied, 3);
      final learned = (await load(copied), db.rows.values.single).$2.evidence;
      // נשאר עותק אחד, בשורה שנשמרה, ובלי השכנות: אולי הוא המקור.
      final alone = await load(['אחר', 'זר', verse, 'עוד', 'נוסף']);
      expect((alone.lineNumber, alone.isPlaceEstimated), (3, true));
      expect(db.rows.values.single.evidence, learned);
      final moved = await load(['נוסף', ...copied]);
      expect((moved.lineNumber, moved.isPlaceEstimated), (4, true));
      expect((await load(copied)).lineNumber, 3);
    });

    test('כשאין דרך להכריע אין מיקום, ושום דבר אינו נכתב', () async {
      await legacy(copied, 3);
      final learned = (await load(copied), db.rows.values.single).$2;
      // הראיות מצביעות על השורה שזזה, ובשורה שנשמרה יש עותק.
      const moved = ['ביניים', verse, verse, 'שער', 'מבוא', verse, 'ביניים'];
      final shown = await load(moved);
      expect(shown.hasLocation, isFalse);
      expect(shown.withheld, NoteWithheld.undecided);
      expect(notePlaceProblem(shown), NotesMessages.notePlaceUndecided);
      expect(shown.lastKnownLineNumber, 3);
      expect(db.rows.values.single, learned);
      expect((await load(copied)).lineNumber, 3);
      // בחירת המשתמש מאמתת את המקום, ומכאן הוא אינו משוער.
      final edit = NoteLocationEdit.of(shown, moved)!;
      expect((edit.range.start.paragraph, edit.changed), (2, true));
      await service.setNoteLocation(
        bookId: _key,
        bookContent: moved.join('\n'),
        noteId: learned.id,
        scope: PersonalNoteScope.lines,
        lineNumber: 6,
      );
      final chosen = await load(moved);
      expect((chosen.lineNumber, chosen.isPlaceEstimated), (6, false));
      expect(chosen.evidence!.origin, isNull);
      expect((chosen.content, chosen.tags), (learned.content, learned.tags));
    });

    test('מיקום משוער אפשר לאשר בלי לשנות אותו', () async {
      await legacy(copied, 3);
      final edit = NoteLocationEdit.of(await load(copied), copied)!;
      expect((edit.differs, edit.changed), (false, true));
    });

    test('השורה שנשמרה עוברת בגיבוי ובשחזור', () async {
      await legacy(copied, 3);
      final note = (await load(copied), db.rows.values.single).$2;
      expect(PersonalNote.fromJson(note.toJson()), note);
      final broken = {
        ...jsonDecode(note.evidence!.encode()) as Map<String, dynamic>,
      }..remove('o');
      final read = ParagraphEvidence.decode(jsonEncode(broken))!;
      expect((read.origin, read.estimated), (null, false));
    });
  });

  test('שינוי מיקום של טווח שומר את מספר השורות שלו', () async {
    final note = await save(2, 3);
    final moved = await service.moveNote(
      bookId: _key,
      bookContent: _lines.join('\n'),
      noteId: note.id,
      lineNumber: 3,
    );
    expect((moved.lineNumber, moved.endLineNumber), (3, 4));
  });

  test('טווח בלי מיקום נפתח לעריכה על כל השורות שנשמרו לו', () async {
    final note = await save(2, 3);
    final missing = note.copyWith(
      status: PersonalNoteStatus.missing,
      clearLineNumber: true,
      lastKnownLineNumber: 2,
    );
    final edit = NoteLocationEdit.of(missing, _lines)!;
    expect(edit.range.start.paragraph, 1);
    expect(edit.range.end.paragraph, 2);
    expect(edit.changed, isTrue);
  });

  group('אותיות מחוץ למישור הבסיסי', () {
    // 𐤁𐤓𐤀𐤔𐤉𐤕 𐤁𐤓𐤀
    const first = '\u{10901}\u{10913}\u{10900}\u{10914}\u{10909}\u{10915}';
    const second = '\u{10901}\u{10913}\u{10900}';

    test('כל מילה נשארת שלמה', () {
      expect(AnchorLetters.ofText('$first אמר $second').words(), [
        first,
        'אמר',
        second,
      ]);
    });

    test('הערה על שורה כזו נשארת אחרי עריכת מילה אחת', () async {
      final lines = ['מבוא', '$first $second אלהים את השמים ואת', 'סוף'];
      await service.createNote(
        bookId: _key,
        bookContent: lines.join('\n'),
        lineNumber: 2,
        content: 'הערה',
        contentPlain: 'הערה',
        contentFormat: PersonalNoteContentFormat.plain,
      );
      final shown = await load([
        'מבוא',
        '$first $second אלהים את השמים וגם',
        'סוף',
      ]);
      expect(shown.lineNumber, 2);
    });
  });

  test('ספר גדול: המיקום מחושב בלי לעצור את הממשק', () async {
    final lines = [
      for (var i = 0; i < 20000; i++) 'שורה מספר $i עם עוד כמה מילים בספר',
    ];
    for (var i = 0; i < 20; i++) {
      await service.createNote(
        bookId: _key,
        bookContent: lines.join('\n'),
        lineNumber: 1 + i * 900,
        content: 'הערה',
        contentPlain: 'הערה',
        contentFormat: PersonalNoteContentFormat.plain,
        selectedText: 'מספר ${i * 900}',
        requireWordAnchor: true,
      );
    }
    final content = ['הקדמה', ...lines].join('\n');
    var turns = 0;
    final timer = Timer.periodic(Duration.zero, (_) => turns++);
    final notes = await service.loadNotes(bookId: _key, bookContent: content);
    timer.cancel();
    expect(notes.map((note) => note.lineNumber), [
      for (var i = 0; i < 20; i++) 2 + i * 900,
    ]);
    // חישוב באותו isolate היה מסתיים לפני שהלולאה מתפנה.
    expect(turns, greaterThan(3));
  });

  group('מסד מצורף ישן', () {
    late Directory dir;
    late AttachedLibraryRegistry registry;
    final previous = AttachedLibraryRegistry.instance;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('notes-attached-');
      await Settings.init(cacheProvider: MemoryCacheProvider());
      AppPaths.debugOverrideDataRootPath('${dir.path}/data');
      registry = AttachedLibraryRegistry(idleTimeout: null);
      AttachedLibraryRegistry.instance = registry;
    });
    tearDown(() async {
      AttachedLibraryRegistry.instance = previous;
      await registry.closeAll();
      await PersonalNotesDatabase.instance.close();
      AppPaths.debugOverrideDataRootPath(null);
      await dir.delete(recursive: true);
    });

    for (final variant in [
      SeforimFixtureVariant.minimal,
      SeforimFixtureVariant.full,
      SeforimFixtureVariant.missingCategory,
    ]) {
      test('בלי fileType (${variant.name}): ההערות נשארות בספר', () async {
        registry.update([
          AttachedLibrary(
            slug: 'old',
            displayName: 'מסד ישן',
            path: SeforimFixtureDb.create(dir, variant),
            addedAt: DateTime(2026),
          ),
        ]);
        final key = personalNotesBookKeyFor(
          SeforimFixtureIds.bereshitTitle,
          BookSource.attached('old'),
        );
        final repository = PersonalNotesRepository();
        final note = await repository.createNote(
          bookId: key,
          lineNumber: 1,
          content: 'הערה',
          contentPlain: 'הערה',
          contentFormat: PersonalNoteContentFormat.plain,
        );
        expect((await repository.loadNotes(key)).single.lineNumber, 1);
        // הערה שנשמרה בגרסה קודמת, בלי ראיות.
        final raw = await PersonalNotesDatabase.instance.database;
        raw.execute('UPDATE personal_notes SET anchor_evidence = NULL');
        await PersonalNotesDatabase.instance.close();
        final old = (await repository.loadNotes(key)).single;
        expect(old.withheld, isNull);
        expect(old.lineNumber, note.lineNumber);
      });
    }
  });
}
