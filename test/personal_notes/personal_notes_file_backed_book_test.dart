import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/messages/notes_messages.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/data_providers/cache_database_holder.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/models/book.dart' as migration_models;
import 'package:otzaria/migration/models/category.dart' as migration_models;
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:path/path.dart' as p;

import '../test_helpers/memory_cache_provider.dart';

/// ספר שתוכנו יושב בקובץ DOCX חיצוני נקרא בעבר ב-`readAsString`, שזורק על ZIP
/// בינארי. ה-catch החזיר תוכן ריק, ולכן ההערות איבדו את העיגון לטקסט ונפלו
/// למסלול העיגון-לפי-עמוד שנועד ל-PDF בלבד.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late MyDatabase seforimDb;
  late SeforimRepository seforimRepo;
  late int categoryId;
  late PersonalNotesRepository notesRepository;

  const bookLines = [
    'בראשית ברא אלהים את השמים ואת הארץ',
    'והארץ היתה תהו ובהו וחשך על פני תהום',
    'ויאמר אלהים יהי אור ויהי אור',
  ];

  // docxToText מוסיף שורת <h1> עם שם הספר בראש הפלט, ולכן שורות הספר מתחילות
  // ב-2. מספרי השורות בהערות הם 1-based.
  const firstBookLine = 2;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('notes-file-backed-');
    final libraryPath = p.join(tempDir.path, 'library');
    final dataRootPath = p.join(tempDir.path, 'data_root');
    await Directory(libraryPath).create(recursive: true);

    await Settings.init(cacheProvider: MemoryCacheProvider());
    AppPaths.debugOverrideDataRootPath(dataRootPath);
    await UserBooksDatabaseHolder.instance.close();

    await Settings.setValue<String>(
      SettingsRepository.keyLibraryPath,
      libraryPath,
    );
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryFolderName,
      '',
    );
    await Settings.setValue<String>(SettingsRepository.keyDbEffectivePath, '');

    final dbPath = p.join(libraryPath, DatabaseConstants.databaseFileName);
    seforimDb = MyDatabase.withPath(dbPath);
    seforimRepo = SeforimRepository(seforimDb);
    await seforimRepo.ensureInitialized();
    categoryId = await seforimRepo.insertCategory(
      const migration_models.Category(title: 'שורש'),
    );

    await SqliteDataProvider.instance.dispose();
    await SqliteDataProvider.instance.initialize();

    notesRepository = PersonalNotesRepository();
  });

  tearDown(() async {
    await SqliteDataProvider.instance.dispose();
    await UserBooksDatabaseHolder.instance.close();
    // שני המסדים יושבים בתיקייה הזמנית; פתוחים — Windows מסרב למחוק אותה.
    await CacheDatabaseHolder.instance.close();
    await PersonalNotesDatabase.instance.close();
    seforimDb.close();
    AppPaths.debugOverrideDataRootPath(null);
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  /// כותב DOCX תקין שכל פסקה בו היא שורה בספר.
  Future<File> writeDocx(String name, List<String> paragraphs) async {
    final body = paragraphs
        .map((line) => '<w:p><w:r><w:t>$line</w:t></w:r></w:p>')
        .join();
    final xml = utf8.encode(
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:body>$body</w:body>'
      '</w:document>',
    );
    final archive = Archive()
      ..addFile(ArchiveFile('word/document.xml', xml.length, xml));
    final file = File(p.join(tempDir.path, name));
    await file.writeAsBytes(Uint8List.fromList(ZipEncoder().encode(archive)));
    return file;
  }

  Future<void> registerBook(String title, File file, String fileType) async {
    final sourceId = await seforimRepo.insertSource('test::$title', -1);
    await seforimRepo.insertBook(
      migration_models.Book(
        categoryId: categoryId,
        sourceId: sourceId,
        title: title,
        fileType: fileType,
        filePath: file.path,
        // הספר שחשף את הבאג היה בדיוק כך: קובץ חיצוני שההמרה שלו נכשלה,
        // ולכן ה-DB נשאר עם 0 שורות.
        totalLines: 0,
      ),
    );
  }

  test('הערה על ספר DOCX מקבלת כותרת תצוגה מן השורה', () async {
    const title = 'ספר וורד';
    await registerBook(
      title,
      await writeDocx('$title.docx', bookLines),
      'docx',
    );

    final notes = await notesRepository.addNote(
      bookId: title,
      lineNumber: firstBookLine + 2,
      content: 'הערה על יהי אור',
      contentPlain: 'הערה על יהי אור',
      contentFormat: PersonalNoteContentFormat.plain,
      categoryId: categoryId,
    );

    expect(notes, hasLength(1));
    expect(
      notes.single.displayTitle,
      contains('ויאמר אלהים יהי אור'),
      reason: 'תוכן ריק היה משאיר את כותרת התצוגה ריקה',
    );
  });

  test('הערה על ספר DOCX נשארת מעוגנת בטעינה מחדש', () async {
    const title = 'ספר מעוגן';
    await registerBook(
      title,
      await writeDocx('$title.docx', bookLines),
      'docx',
    );

    await notesRepository.addNote(
      bookId: title,
      lineNumber: firstBookLine + 1,
      content: 'הערה',
      contentPlain: 'הערה',
      contentFormat: PersonalNoteContentFormat.plain,
      selectedText: 'תהו ובהו',
      categoryId: categoryId,
    );

    final loaded = await notesRepository.loadNotes(
      title,
      categoryId: categoryId,
    );

    expect(loaded, hasLength(1));
    expect(loaded.single.status, PersonalNoteStatus.located);
    expect(
      loaded.single.anchorText,
      contains('תהו ובהו'),
      reason: 'בלי תוכן אמיתי אין מול מה לחשב עוגן',
    );
  });

  test('העוגן עוקב אחרי השורה כשהקובץ נערך ושורה נוספה בראשו', () async {
    const title = 'ספר נערך';
    final file = await writeDocx('$title.docx', bookLines);
    await registerBook(title, file, 'docx');

    await notesRepository.addNote(
      bookId: title,
      lineNumber: firstBookLine + 2,
      content: 'הערה',
      contentPlain: 'הערה',
      contentFormat: PersonalNoteContentFormat.plain,
      selectedText: 'יהי אור',
      categoryId: categoryId,
    );

    // הקובץ נערך: נוספה שורה בראש, ולכן הטקסט המעוגן זז שורה אחת קדימה.
    await writeDocx('$title.docx', ['הקדמה חדשה', ...bookLines]);

    final loaded = await notesRepository.loadNotes(
      title,
      categoryId: categoryId,
    );

    expect(loaded.single.status, PersonalNoteStatus.located);
    expect(
      loaded.single.lineNumber,
      firstBookLine + 3,
      reason: 'בלי תוכן אמיתי אין מול מה לעגן, וההערה נשארת במקומה הישן',
    );
  });

  test('הוספה אחרי עריכת DOCX משתמשת בטקסט ובעוגן המעודכנים', () async {
    const title = 'ספר מתעדכן בהוספה';
    final file = await writeDocx('$title.docx', bookLines);
    await registerBook(title, file, 'docx');
    await notesRepository.loadNotes(title, categoryId: categoryId);
    await writeDocx('$title.docx', ['הקדמה חדשה', ...bookLines]);

    final notes = await notesRepository.addNote(
      bookId: title,
      lineNumber: firstBookLine,
      content: 'הערה',
      contentPlain: 'הערה',
      contentFormat: PersonalNoteContentFormat.plain,
      selectedText: 'הקדמה',
      categoryId: categoryId,
    );

    expect(notes.single.anchorText, 'הקדמה');
    expect(notes.single.anchorSuffix, contains('חדשה'));
  });

  test('עריכת הערה אחרי שינוי DOCX מיישבת את העוגן מול הקובץ החדש', () async {
    const title = 'ספר מתעדכן בעריכה';
    final file = await writeDocx('$title.docx', bookLines);
    await registerBook(title, file, 'docx');
    final added = await notesRepository.addNote(
      bookId: title,
      lineNumber: firstBookLine + 2,
      content: 'הערה',
      contentPlain: 'הערה',
      contentFormat: PersonalNoteContentFormat.plain,
      selectedText: 'יהי אור',
      occurrenceIndex: 0,
      categoryId: categoryId,
    );
    await notesRepository.loadNotes(title, categoryId: categoryId);
    await writeDocx('$title.docx', ['הקדמה חדשה', ...bookLines]);

    final updated = await notesRepository.updateNote(
      bookId: title,
      noteId: added.single.id,
      content: 'עריכה',
      contentPlain: 'עריכה',
      contentFormat: PersonalNoteContentFormat.plain,
      categoryId: categoryId,
    );

    expect(updated.single.status, PersonalNoteStatus.located);
    expect(updated.single.lineNumber, firstBookLine + 3);
    expect(updated.single.anchorText, 'יהי אור');
  });

  test('שינוי מיקום אחרי עריכת DOCX קורא את השורה החדשה', () async {
    const title = 'ספר מתעדכן במיקום';
    final file = await writeDocx('$title.docx', bookLines);
    await registerBook(title, file, 'docx');
    final added = await notesRepository.addNote(
      bookId: title,
      lineNumber: firstBookLine,
      content: 'הערה',
      contentPlain: 'הערה',
      contentFormat: PersonalNoteContentFormat.plain,
      categoryId: categoryId,
    );
    await notesRepository.loadNotes(title, categoryId: categoryId);
    await writeDocx('$title.docx', ['הקדמה חדשה', ...bookLines]);

    final moved = await notesRepository.repositionNote(
      bookId: title,
      noteId: added.single.id,
      lineNumber: firstBookLine,
      categoryId: categoryId,
    );

    expect(moved.single.displayTitle, 'הקדמה חדשה');
    expect(moved.single.anchorText, isNull);
  });

  test('ספר טקסט רגיל ממשיך לעבוד', () async {
    const title = 'ספר טקסט';
    final file = File(p.join(tempDir.path, '$title.txt'));
    await file.writeAsString(bookLines.join('\n'));
    await registerBook(title, file, 'txt');

    final notes = await notesRepository.addNote(
      bookId: title,
      lineNumber: 1,
      content: 'הערה',
      contentPlain: 'הערה',
      contentFormat: PersonalNoteContentFormat.plain,
      categoryId: categoryId,
    );

    expect(notes.single.displayTitle, contains('בראשית ברא אלהים'));
  });

  test('ספר PDF נשאר בעיגון-לפי-עמוד — המספר אינו נכווץ', () async {
    const title = 'ספר פידיאף';
    final file = File(p.join(tempDir.path, '$title.pdf'));
    await file.writeAsBytes(const [0x25, 0x50, 0x44, 0x46]);
    await registerBook(title, file, 'pdf');

    final notes = await notesRepository.addNote(
      bookId: title,
      lineNumber: 42,
      content: 'הערה על עמוד 42',
      contentPlain: 'הערה על עמוד 42',
      contentFormat: PersonalNoteContentFormat.plain,
      categoryId: categoryId,
    );

    expect(
      notes.single.lineNumber,
      42,
      reason: 'ל-PDF אין שורות, ומספר העמוד נשמר כפי שהוא',
    );
  });

  group('ספרים אישיים באותו שם', () {
    const title = 'ספר אישי';
    const key = '$title|user';
    late SeforimRepository userRepo;
    late int sourceId, rootId;

    setUp(() async {
      userRepo = await UserBooksDatabaseHolder.instance.repository;
      rootId = await userRepo.insertCategory(
        const migration_models.Category(title: 'ספרים אישיים'),
      );
      sourceId = await userRepo.insertSource('personal', -1);
    });

    Future<({int category, File file})> addBook(String folder) async {
      final category = await userRepo.insertCategory(
        migration_models.Category(title: folder, parentId: rootId, level: 1),
      );
      final file = File(p.join(tempDir.path, folder, '$title.txt'));
      await file.create(recursive: true);
      await file.writeAsString(bookLines.join('\n'));
      await userRepo.insertBook(
        migration_models.Book(
          categoryId: category,
          sourceId: sourceId,
          title: title,
          isPersonal: true,
          isContentExternal: true,
          filePath: file.path,
          fileType: 'txt',
        ),
      );
      return (category: category, file: file);
    }

    Future<PersonalNote> noteIn(int category) => notesRepository.createNote(
      bookId: key,
      categoryId: category,
      lineNumber: 2,
      content: 'הערה',
      contentPlain: 'הערה',
      contentFormat: PersonalNoteContentFormat.plain,
      selectedText: 'תהו ובהו',
      requireWordAnchor: true,
    );

    test('ההערה מוצגת בספר שלה בלבד, גם כשהטקסט זהה', () async {
      final a = await addBook('א');
      final note = await noteIn(a.category);
      expect(note.evidence!.source, startsWith('uid:'));
      final b = await addBook('ב');
      await PersonalNotesDatabase.instance.close();
      final inB = (await notesRepository.loadNotes(
        key,
        categoryId: b.category,
      )).single;
      expect(inB.withheld, NoteWithheld.sharedBookKey);
      final inA = (await notesRepository.loadNotes(
        key,
        categoryId: a.category,
      )).single;
      expect(inA, note);

      // עריכת התוכן מהספר האחר אינה משייכת אליו.
      await notesRepository.persistNote(
        bookId: key,
        categoryId: b.category,
        noteId: note.id,
        content: 'נערך',
        contentPlain: 'נערך',
        contentFormat: PersonalNoteContentFormat.plain,
      );
      final stored = (await PersonalNotesDatabase.instance.getNote(note.id))!;
      expect(stored.content, 'נערך');
      expect(stored.lineNumber, 2);
      expect(stored.evidence, note.evidence);

      // קביעת מיקום בספר האחר משייכת.
      await notesRepository.setNoteLocation(
        bookId: key,
        categoryId: b.category,
        noteId: note.id,
        scope: PersonalNoteScope.lines,
        lineNumber: 1,
      );
      expect(
        (await notesRepository.loadNotes(
          key,
          categoryId: b.category,
        )).single.lineNumber,
        1,
      );
      expect(
        (await notesRepository.loadNotes(
          key,
          categoryId: a.category,
        )).single.hasLocation,
        isFalse,
      );
    });

    test('קובץ שנעלם וחזר: המיקום נשמר ואינו מוצג בינתיים', () async {
      final a = await addBook('א');
      final note = await noteIn(a.category);
      final away = await a.file.rename('${a.file.path}.bak');
      final gone = (await notesRepository.loadNotes(
        key,
        categoryId: a.category,
      )).single;
      expect(gone.withheld, NoteWithheld.bookUnavailable);
      expect(await PersonalNotesDatabase.instance.getNote(note.id), note);
      await away.rename(a.file.path);
      await a.file.writeAsString(['חדש', ...bookLines].join('\n'));
      final back = (await notesRepository.loadNotes(
        key,
        categoryId: a.category,
      )).single;
      expect(back.lineNumber, 3);
    });

    test('העברת הערה בזמן שהקובץ חסר נדחית ואינה מוחקת את העוגן', () async {
      final a = await addBook('א');
      final note = await noteIn(a.category);
      final away = await a.file.rename('${a.file.path}.bak');
      await expectLater(
        notesRepository.moveNote(
          bookId: key,
          noteId: note.id,
          lineNumber: 2,
          categoryId: a.category,
        ),
        throwsStateError,
      );
      expect(await PersonalNotesDatabase.instance.getNote(note.id), note);
      await away.rename(a.file.path);
    });

    test('הודעת הדחייה של העברה כשהקובץ חסר מוצגת בלי "Bad state"', () async {
      final a = await addBook('א');
      final note = await noteIn(a.category);
      final away = await a.file.rename('${a.file.path}.bak');
      Object? error;
      try {
        await notesRepository.moveNote(
          bookId: key,
          noteId: note.id,
          lineNumber: 2,
          categoryId: a.category,
        );
      } catch (e) {
        error = e;
      }
      expect(
        NotesMessages.noteRepositionFailed(error!),
        'שינוי מיקום ההערה נכשל: ${NotesMessages.bookTextUnavailable}',
      );
      await away.rename(a.file.path);
    });

    test('קובץ שהוחלף בזמן הקריאה מחושב שוב', () async {
      final a = await addBook('א');
      await noteIn(a.category);
      final revision = PersonalNotesDatabase.instance.revision.value;
      final loading = notesRepository.loadNotes(key, categoryId: a.category);
      await a.file.writeAsString(['א', 'ב', ...bookLines].join('\n'));
      final loaded = (await loading).single;
      final now = (await notesRepository.loadNotes(
        key,
        categoryId: a.category,
      )).single;
      expect(loaded, now);
      expect(now.lineNumber, 4);
      expect(PersonalNotesDatabase.instance.revision.value, revision);
    });

    test('הזזת הערה נשארת במהדורה שלה גם בלי קטגוריה', () async {
      await addBook('א');
      final b = await addBook('ב');
      final note = await noteIn(b.category);
      final moved = await notesRepository.moveNote(
        bookId: key,
        noteId: note.id,
        lineNumber: 1,
      );
      expect(moved.evidence!.source, note.evidence!.source);
    });

    test('העברת הערה מספר חסר אינה משייכת אותה לספר אחר באותו שם', () async {
      await addBook('א');
      final b = await addBook('ב');
      final note = await noteIn(b.category);
      await b.file.rename('${b.file.path}.bak');
      await expectLater(
        notesRepository.moveNote(bookId: key, noteId: note.id, lineNumber: 1),
        throwsStateError,
      );
      expect(await PersonalNotesDatabase.instance.getNote(note.id), note);
    });
  });
}
