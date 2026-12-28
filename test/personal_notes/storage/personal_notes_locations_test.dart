import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/personal_notes/models/notes_book_text.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/services/personal_notes_service.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../test_helpers/memory_cache_provider.dart';

/// שמירת מיקום שחושב בטעינה: רק שדות המיקום, ורק להערה שלא השתנתה בינתיים,
/// גם כשהעריכה באה מחלון אחר (חיבור SQLite אחר).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const bookId = 'ספר';
  const line = 'לפני תחילת הלימוד מטרה בסוף הפרק הראשון';
  const book = 'פתיחה\n$line\nחתימה';
  const updated = 'הקדמה\nפתיחה\n$line\nחתימה';

  late Directory dataRoot;
  final db = PersonalNotesDatabase.instance;
  final service = PersonalNotesService();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() async {
    dataRoot = await Directory.systemTemp.createTemp('notes_locations_test_');
    AppPaths.debugOverrideDataRootPath(dataRoot.path);
    await db.close();
    await Settings.setValue(
      SettingsRepository.keyDatabasesPath,
      '${dataRoot.path}/databases',
    );
  });

  tearDown(() async {
    await db.close();
    AppPaths.debugOverrideDataRootPath(null);
    await Settings.setValue(SettingsRepository.keyDatabasesPath, '');
    try {
      await dataRoot.delete(recursive: true);
    } catch (_) {}
  });

  Future<PersonalNote> create({String? selected, int line = 2}) =>
      service.createNote(
        bookId: bookId,
        bookContent: book,
        lineNumber: line,
        content: 'תוכן',
        contentPlain: 'תוכן',
        contentFormat: PersonalNoteContentFormat.plain,
        tags: const ['עיון'],
        selectedText: selected,
        requireWordAnchor: selected != null,
      );

  /// טעינה שבמהלכה חלון אחר מריץ את [sql] של הסבב.
  Future<List<PersonalNote>> loadWhileEach(
    String Function(int round) sql, {
    int round = 0,
  }) => service.loadNotes(
    bookId: bookId,
    loadBook: () async => NotesBookText(
      updated,
      isCurrent: () async {
        round++;
        // אחרי שההערות נקראו והמיקום חושב, ולפני הכתיבה.
        final other = sqlite3.open(
          await AppPaths.resolveNotesDbPath('personal_notes.db'),
        );
        try {
          other.execute(sql(round));
        } finally {
          other.close();
        }
        return true;
      },
    ),
  );

  /// טעינה שבמהלכה חלון אחר מריץ [sql].
  Future<List<PersonalNote>> loadWhile(
    String sql,
  ) => loadWhileEach((_) => sql);

  test('הראיות והמיקום נשמרים וחוזרים אחרי סגירת המסד', () async {
    final note = await create(selected: 'מטרה');
    expect(note.evidence, isNotNull);
    await db.close();
    expect(await db.getNote(note.id), note);

    final moved = (await service.loadNotes(
      bookId: bookId,
      bookContent: updated,
    )).single;
    expect(moved.lineNumber, 3);
    await db.close();
    expect(await db.getNote(note.id), moved);
    expect(moved.updatedAt, note.updatedAt);
    expect(moved.evidence, note.evidence);
  });

  test('תגיות ותוכן שנערכו בחלון אחר בזמן הטעינה אינם נדרסים', () async {
    final note = await create(selected: 'מטרה');
    final loaded = (await loadWhile(
      "UPDATE personal_notes SET tags = '[\"חדש\"]', content = 'נערך', "
      "updated_at = '2030-01-01T00:00:00.000Z'",
    )).single;
    expect(loaded.lineNumber, 3);
    expect(loaded.content, 'נערך');
    final stored = (await db.getNote(note.id))!;
    expect(stored, loaded);
    expect(stored.updatedAt, DateTime.utc(2030));
  });

  test('תיקון ידני של המיקום גובר על חיפוש שהתחיל לפניו', () async {
    final note = await create();
    final loaded = (await loadWhile(
      'UPDATE personal_notes SET line_number = 1, display_title = NULL, '
      'anchor_evidence = NULL',
    )).single;
    expect(loaded.lineNumber, 1);
    expect((await db.getNote(note.id))!.lineNumber, 1);
  });

  test('הערה שנמחקה בזמן הטעינה אינה נוצרת מחדש', () async {
    final note = await create(selected: 'מטרה');
    expect(await loadWhile('DELETE FROM personal_notes'), isEmpty);
    expect(await db.getNote(note.id), isNull);
  });

  test('חלון אחר שמקדים כל כתיבה: מוצג רק מה שנמצא עכשיו במסד', () async {
    final gone = await create(selected: 'מטרה');
    final kept = await create();
    String edit(int round) =>
        "UPDATE personal_notes SET content = 'סבב $round'";
    // ההערה נמחקת אחרי שהמיקום שלה חושב בפעם האחרונה.
    final shown = await loadWhileEach(
      (round) => round < 3
          ? edit(round)
          : round == 3
          ? "DELETE FROM personal_notes WHERE id = '${gone.id}'; ${edit(3)}"
          : 'SELECT 1',
    );
    expect(shown.single.id, kept.id);
    expect(shown.single.content, 'סבב 3');
    expect(shown.single.lineNumber, 3);
    // הסבב האחרון מוצג בלי להיכתב, והטעינה הבאה שומרת.
    expect((await db.getNote(kept.id))!.lineNumber, 2);
    await loadWhile('SELECT 1');
    expect((await db.getNote(kept.id))!.lineNumber, 3);
  });

  test('דילוג על הערה אחת אינו מעכב את האחרות', () async {
    final edited = await create(selected: 'מטרה');
    final other = await create();
    final shown = await loadWhileEach(
      (round) => round == 1
          ? "UPDATE personal_notes SET content = 'נערך' "
                "WHERE id = '${edited.id}'"
          : 'SELECT 1',
    );
    expect(shown.map((note) => note.lineNumber), [3, 3]);
    expect((await db.getNote(edited.id))!.content, 'נערך');
    expect((await db.getNote(other.id))!.lineNumber, 3);
  });

  test('טעינה חוזרת של אותו ספר אינה כותבת', () async {
    await create(selected: 'מטרה');
    await create();
    await service.loadNotes(bookId: bookId, bookContent: updated);
    final raw = await db.database;
    final before = raw.select('SELECT total_changes() AS n').first['n'];
    for (var i = 0; i < 3; i++) {
      await service.loadNotes(bookId: bookId, bookContent: updated);
    }
    expect(raw.select('SELECT total_changes() AS n').first['n'], before);
  });

  test(
    'כשכמה ספרים חולקים את המפתח, ספר אחד אינו משנה את הערות האחר',
    () async {
      final note = await create(selected: 'מטרה');
      final other = await service.loadNotes(
        bookId: bookId,
        bookContent: 'ספר אחר\nבאותו שם\nבתיקייה אחרת',
        sharesKey: () async => true,
      );
      expect(other.single.hasLocation, isFalse);
      expect(await db.getNote(note.id), note);
      // גם בטקסט זהה: בלי ראיה לספר, ההערה יכולה להיות של האחר.
      final unproven = await service.loadNotes(
        bookId: bookId,
        bookContent: book,
        sharesKey: () async => true,
      );
      expect(unproven.single.withheld, NoteWithheld.sharedBookKey);
      expect(await db.getNote(note.id), note);
    },
  );

  test('מסד מגרסה קודמת מקבל את עמודת הראיות בלי לאבד הערות', () async {
    final note = await create(selected: 'מטרה');
    final path = await AppPaths.resolveNotesDbPath('personal_notes.db');
    await db.close();
    final raw = sqlite3.open(path);
    raw.execute('ALTER TABLE personal_notes DROP COLUMN anchor_evidence');
    raw.close();

    expect(await db.getNote(note.id), note.withoutEvidence());
    // נפתחה בספר שבו נכתבה, ולכן מקומה ודאי והראיות נשמרות.
    final seen = (await service.loadNotes(
      bookId: bookId,
      bookContent: book,
    )).single;
    expect(seen.isPlaceEstimated, isFalse);
    expect(
      seen,
      note.copyWith(
        // השורה שנשמרה נשארת גם אחרי שהראיות נלמדו.
        evidence: note.evidence!.learned(
          origin: note.lineNumber! - 1,
          estimated: false,
        ),
      ),
    );
  });

  group('הספר מתחלף בזמן החישוב', () {
    test('תוצאה מול ספר א׳ אינה נכתבת ואינה מתפרסמת בספר ב׳', () async {
      final note = await create(selected: 'מטרה');
      final texts = ['א\nב\nג\n$line', updated];
      var loads = 0;
      final loaded = (await service.loadNotes(
        bookId: bookId,
        loadBook: () async {
          final text = texts[loads++];
          return NotesBookText(text, isCurrent: () async => text == updated);
        },
      )).single;
      expect(loads, 2);
      expect(loaded.lineNumber, 3);
      await db.close();
      expect(await db.getNote(note.id), loaded);
    });

    test('ספר שמשתנה בלי הפסק: אין מיקום ואין כתיבה', () async {
      final note = await create(selected: 'מטרה');
      final loaded = (await service.loadNotes(
        bookId: bookId,
        loadBook: () async =>
            NotesBookText(updated, isCurrent: () async => false),
      )).single;
      expect(loaded.hasLocation, isFalse);
      expect(loaded.withheld, NoteWithheld.loadFailed);
      expect(await db.getNote(note.id), note);
    });
  });

  test('ספר שלא נקרא אינו מאשר מיקום ישן ואינו מוחק אותו', () async {
    final note = await create(selected: 'מטרה');
    final whole = await create();
    final general = await service.createNote(
      bookId: bookId,
      bookContent: '',
      lineNumber: null,
      content: 'על הספר',
      contentPlain: 'על הספר',
      contentFormat: PersonalNoteContentFormat.plain,
    );
    for (final reason in [
      NoteWithheld.loadFailed,
      NoteWithheld.bookUnavailable,
    ]) {
      final loaded = await service.loadNotes(
        bookId: bookId,
        loadBook: () async => NotesBookText.missing(reason),
      );
      for (final shown in loaded.where((n) => n.id != general.id)) {
        expect(shown.hasLocation, isFalse);
        expect(shown.withheld, reason);
        expect(shown.lastKnownLineNumber, 2);
        expect(shown.content, 'תוכן');
      }
      expect(loaded.firstWhere((n) => n.id == general.id), general);
    }
    await db.close();
    expect(await db.getNote(note.id), note);
    expect(await db.getNote(whole.id), whole);
    final back = await service.loadNotes(bookId: bookId, bookContent: updated);
    expect(back.where((n) => n.lineNumber == 3), hasLength(2));
  });

  group('עריכה בשני חלונות', () {
    Future<void> elsewhere(String sql) async {
      final other = sqlite3.open(
        await AppPaths.resolveNotesDbPath('personal_notes.db'),
      );
      other.execute(sql);
      other.close();
    }

    test('עריכת תוכן אינה מחזירה מיקום שנקבע מאז', () async {
      final note = await create(selected: 'מטרה');
      final edited = note.copyWith(content: 'נערך', contentPlain: 'נערך');
      await elsewhere('UPDATE personal_notes SET line_number = 1');
      await db.updateNoteContent(edited);
      final stored = (await db.getNote(note.id))!;
      expect((stored.content, stored.lineNumber), ('נערך', 1));
    });

    test('קביעת מיקום אינה מחזירה תוכן ותגיות שנערכו מאז', () async {
      final note = await create(selected: 'מטרה');
      await elsewhere(
        "UPDATE personal_notes SET content = 'נערך', tags = '[\"חדש\"]'",
      );
      await db.updateNotePlace(
        note.copyWith(lineNumber: 3, clearAnchor: true),
      );
      final stored = (await db.getNote(note.id))!;
      expect((stored.content, stored.lineNumber), ('נערך', 3));
      expect(stored.tags, ['חדש']);
      expect(stored.anchorText, isNull);
    });

    test('עריכה של הערה שנמחקה נכשלת ואינה משחזרת אותה', () async {
      final note = await create();
      await elsewhere('DELETE FROM personal_notes');
      await expectLater(db.updateNoteContent(note), throwsStateError);
      await expectLater(db.updateNotePlace(note), throwsStateError);
      expect(await db.loadNotes(bookId), isEmpty);
    });

    test('הערה שעברה לספר אחר אחרי שנקראה אינה נכתבת ואינה נמחקת', () async {
      final note = await create(selected: 'מטרה');
      bool mine(PersonalNote now) => now.bookId == bookId;
      expect(mine(note), isTrue);
      await elsewhere("UPDATE personal_notes SET book_id = 'ספר אחר'");
      final moved = await db.getNote(note.id);
      for (final write in [
        () => db.deleteNote(note.id, owns: mine),
        () => db.updateNoteContent(
          note.copyWith(content: 'נערך', contentPlain: 'נערך'),
          owns: mine,
        ),
        () => db.updateNotePlace(note.copyWith(lineNumber: 3), owns: mine),
      ]) {
        await expectLater(write(), throwsStateError);
        expect(await db.getNote(note.id), moved);
      }
      // הטרנזקציה שנדחתה נסגרה, והמסד ממשיך לכתוב.
      await db.deleteNote(note.id);
      expect(await db.getNote(note.id), isNull);
    });
  });

  test('שני ספרים זהים באותו מפתח: כל הערה בספר שבו נכתבה', () async {
    Future<PersonalNote> createIn(String source) => service.createNote(
      bookId: bookId,
      bookContent: book,
      source: source,
      lineNumber: 2,
      content: source,
      contentPlain: source,
      contentFormat: PersonalNoteContentFormat.plain,
    );
    final a = await createIn('uid:1'), b = await createIn('uid:2');
    Future<Map<String, PersonalNote>> open(
      String source, {
      bool shared = true,
    }) async {
      await db.close();
      return {
        for (final note in await service.loadNotes(
          bookId: bookId,
          loadBook: () async => NotesBookText(updated, source: source),
          sharesKey: () async => shared,
        ))
          note.id: note,
      };
    }

    // קודם הספר האחר: ביקור בו אינו משנה את ההערה.
    final inB = await open('uid:2');
    expect(inB[a.id]!.withheld, NoteWithheld.sharedBookKey);
    expect(inB[b.id]!.lineNumber, 3);
    expect(await db.getNote(a.id), a);
    final inA = await open('uid:1');
    expect(inA[a.id]!.lineNumber, 3);
    expect(inA[b.id]!.hasLocation, isFalse);

    // שיוך ידני, וביטולו בקביעה חוזרת בספר הראשון.
    await service.moveNote(
      bookId: bookId,
      bookContent: updated,
      source: 'uid:2',
      noteId: a.id,
      lineNumber: 3,
    );
    expect((await open('uid:2'))[a.id]!.hasLocation, isTrue);
    expect((await open('uid:1'))[a.id]!.hasLocation, isFalse);

    // הספר הוסר, והאחר נשאר יחיד במפתח: גם אז היא אינה שלו.
    final alone = await open('uid:9', shared: false);
    expect(alone[b.id]!.withheld, NoteWithheld.otherBook);
    expect((await db.getNote(b.id))!.lineNumber, 3);
  });

  test('ספר שיובא שוב מזוהה לפי התיקייה שלו, וספר אחר אינו', () async {
    final note = await service.createNote(
      bookId: bookId,
      bookContent: book,
      source: 'uid:1@תיקייה',
      lineNumber: 2,
      content: 'הערה',
      contentPlain: 'הערה',
      contentFormat: PersonalNoteContentFormat.plain,
    );
    Future<bool> shownIn(String source, {bool shared = false}) async =>
        (await service.loadNotes(
          bookId: bookId,
          loadBook: () async => NotesBookText(book, source: source),
          sharesKey: () async => shared,
        )).single.hasLocation;
    expect(await shownIn('uid:7@תיקייה'), isTrue);
    expect(await shownIn('uid:7@תיקייה', shared: true), isTrue);
    expect(await shownIn('uid:7@אחרת'), isFalse);
    // אותו id: התיקייה הועברה. לצד ספר נוסף הוא אולי הוקצה מחדש במחשב אחר.
    expect(await shownIn('uid:1@אחרת'), isTrue);
    expect(await shownIn('uid:1@אחרת', shared: true), isFalse);
    expect(await db.getNote(note.id), note);
  });

  test('הערה ישנה מקבלת את זהות הספר כל עוד הוא יחיד במפתח', () async {
    final note = await create(selected: 'מטרה');
    expect(note.evidence!.source, isEmpty);
    Future<PersonalNote> open(String source, {required bool shared}) async =>
        (await service.loadNotes(
          bookId: bookId,
          loadBook: () async => NotesBookText(book, source: source),
          sharesKey: () async => shared,
        )).single;
    expect((await open('uid:1', shared: false)).hasLocation, isTrue);
    await db.close();
    expect((await db.getNote(note.id))!.evidence!.source, 'uid:1');
    expect((await db.getNote(note.id))!.updatedAt, note.updatedAt);
    expect((await open('uid:2', shared: true)).hasLocation, isFalse);
    expect((await open('uid:1', shared: true)).hasLocation, isTrue);
  });
}
