import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/personal_notes/search/personal_notes_search_normalizer.dart';
import 'package:otzaria/personal_notes/services/personal_note_draft_service.dart';
import 'package:otzaria/personal_notes/services/personal_notes_import_export_service.dart';
import 'package:otzaria/personal_notes/services/personal_notes_service.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

import '../test_helpers/memory_cache_provider.dart';

PersonalNote _note(
  String id, {
  String bookId = 'ספר',
  List<String> tags = const [],
}) => PersonalNote(
  id: id,
  bookId: bookId,
  lineNumber: 2,
  endLineNumber: 3,
  displayTitle: 'מקור ההערה',
  anchorText: 'מילה',
  anchorPrefix: 'לפני ',
  anchorSuffix: ' אחרי',
  anchorStart: 5,
  anchorEnd: 9,
  lastKnownLineNumber: null,
  status: PersonalNoteStatus.located,
  content: 'תוכן ההערה',
  contentPlain: 'תוכן ההערה',
  contentFormat: PersonalNoteContentFormat.plain,
  tags: tags,
  createdAt: DateTime(2025, 1, 1),
  updatedAt: DateTime(2025, 1, 2),
);

Future<PersonalNote?> _readNoteInIsolate(
  String rootPath,
  String id,
  String? libraryPath,
) => Isolate.run(() async {
  AppPaths.debugOverrideDataRootPath(rootPath);
  await Settings.init(cacheProvider: MemoryCacheProvider());
  await Settings.setValue(
    SettingsRepository.keyDatabasesPath,
    '$rootPath/databases',
  );
  final database = PersonalNotesDatabase.instance;
  var ownsNormalizer = false;
  try {
    PersonalNotesSearchNormalizer.debugLibraryPath = libraryPath;
    ownsNormalizer = await PersonalNotesSearchNormalizer.initializeInWorker(
      libraryPath,
    );
    return await database.getNote(id);
  } finally {
    await database.close();
    if (ownsNormalizer) PersonalNotesSearchNormalizer.disposeInWorker();
  }
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final database = PersonalNotesDatabase.instance;
  late Directory root;

  setUp(() async {
    await database.close();
    await Settings.init(cacheProvider: MemoryCacheProvider());
    root = await Directory.systemTemp.createTemp('personal_note_tags_');
    AppPaths.debugOverrideDataRootPath(root.path);
    await Settings.setValue(
      SettingsRepository.keyDatabasesPath,
      '${root.path}/databases',
    );
  });

  tearDown(() async {
    await database.close();
    AppPaths.debugOverrideDataRootPath(null);
    await Settings.setValue(SettingsRepository.keyDatabasesPath, '');
    await root.delete(recursive: true);
  });

  test('מסד ישן מקבל תגיות ריקות בלי שינוי תוכן, עוגן או תאריכים', () async {
    final legacy = _note('legacy');
    await database.insertNote(legacy);
    final db = await database.database;
    db.execute('ALTER TABLE personal_notes DROP COLUMN tags');
    db.execute('DROP TRIGGER IF EXISTS notes_invalidate_cached_search');
    db.execute('ALTER TABLE personal_notes DROP COLUMN content_search');
    await database.close();

    // null: each worker loads the engine's native asset itself
    final libraryPath = PersonalNotesSearchNormalizer.workerLibraryPath;
    final opened = await Future.wait([
      for (var i = 0; i < 4; i++)
        _readNoteInIsolate(root.path, legacy.id, libraryPath),
    ]);
    expect(opened, everyElement(legacy));
    final migrated = await database.database;
    expect(
      migrated.select(
        'SELECT content_search FROM personal_notes WHERE id = ?',
        [legacy.id],
      ).single['content_search'],
      'תוכן ההערה',
    );
    final column = migrated
        .select('PRAGMA table_info(personal_notes)')
        .singleWhere((row) => row['name'] == 'tags');
    expect(column['notnull'], 1);
    expect(column['dflt_value'], "'[]'");

    final tagged = legacy.copyWith(tags: ['הלכה', 'נושא, משנה']);
    await database.updateNote(tagged);
    await database.close();
    expect(await database.getNote(legacy.id), tagged);
  });

  for (final kind in ['text', 'pdf', 'book', 'general']) {
    test('יצירה, עריכת תגיות ופתיחה מחדש של הערת $kind', () async {
      final service = PersonalNotesService(database: database);
      final isBookNote = kind == 'book' || kind == 'general';
      final pdfAnchor = kind == 'pdf'
          ? const PdfNoteAnchor(
              pageNumber: 4,
              x: 0.2,
              y: 0.4,
              documentId: 'pdf',
            )
          : null;
      final created = await service.createNote(
        bookId: kind == 'general' ? PersonalNote.generalBookId : 'ספר',
        bookContent: kind == 'text' ? 'לפני מילה אחרי' : '',
        lineNumber: isBookNote ? null : (pdfAnchor?.pageNumber ?? 1),
        selectedText: kind == 'text' ? 'מילה' : null,
        pdfAnchor: pdfAnchor,
        content: 'תוכן ההערה',
        contentPlain: 'תוכן ההערה',
        contentFormat: PersonalNoteContentFormat.plain,
        tags: ['  הלכה  ', 'הלכה', 'לימוד   יומי'],
      );
      expect(created.tags, ['הלכה', 'לימוד יומי']);
      expect(created.isBookNote, isBookNote);
      expect(created.pdfAnchor, pdfAnchor);
      if (kind == 'text') expect(created.anchorText, 'מילה');
      final original = created.copyWith(updatedAt: DateTime(2025, 1, 1));
      await database.updateNote(original);

      final saved = await service.persistNote(
        bookId: original.bookId,
        bookContent: kind == 'text' ? 'לפני מילה אחרי' : '',
        noteId: original.id,
        tags: ['אגדה'],
      );
      expect(saved.tags, ['אגדה']);
      expect(saved.updatedAt.isAfter(original.updatedAt), isTrue);
      expect(
        saved.copyWith(tags: original.tags, updatedAt: original.updatedAt),
        original,
      );
      await database.close();
      expect(await database.getNote(saved.id), saved);
    });
  }

  test('שמירה ללא תגיות משמרת אותן, ורשימה ריקה מסירה במפורש', () async {
    final original = _note('keep', tags: ['הלכה', 'לימוד יומי']);
    await database.insertNote(original);
    final service = PersonalNotesService(database: database);
    Future<PersonalNote> save([List<String>? tags]) => service.persistNote(
      bookId: original.bookId,
      bookContent: '',
      noteId: original.id,
      tags: tags,
    );

    final unchanged = await save([' הלכה ', 'לימוד  יומי', 'הלכה']);
    expect(unchanged.tags, original.tags);
    expect(unchanged.updatedAt, original.updatedAt);
    expect((await save()).tags, original.tags);
    expect((await save([])).tags, isEmpty);
    await database.close();
    expect((await database.getNote(original.id))!.tags, isEmpty);
  });

  test('שינוי תגיות בלבד משמר את גוף ההערה ואת עוגן המקור', () async {
    final service = PersonalNotesService(database: database);
    final created = await service.createNote(
      bookId: 'ספר',
      bookContent: 'לפני מילה אחרי',
      lineNumber: 1,
      selectedText: 'מילה',
      content: 'גוף ההערה',
      contentPlain: 'גוף ההערה',
      contentFormat: PersonalNoteContentFormat.plain,
    );
    final original = created.copyWith(
      content: 'גוף ההערה  \n',
      contentPlain: 'גוף ההערה  \n',
    );
    await database.updateNote(original);

    final saved = await service.persistNote(
      bookId: original.bookId,
      bookContent: 'שורה חדשה\nלפני מילה אחרי',
      noteId: original.id,
      content: original.content,
      contentPlain: original.contentPlain,
      contentFormat: original.contentFormat,
      tags: ['הלכה'],
    );
    expect(
      saved,
      original.copyWith(tags: ['הלכה'], updatedAt: saved.updatedAt),
    );
    expect(await database.getNote(original.id), saved);

    final edited = await service.persistNote(
      bookId: original.bookId,
      bookContent: 'שורה חדשה\nלפני מילה אחרי',
      noteId: original.id,
      content: 'גוף שונה  ',
      contentPlain: 'גוף שונה  ',
      contentFormat: original.contentFormat,
      tags: ['הלכה', 'אגדה'],
    );
    expect(edited.content, 'גוף שונה');
    expect(edited.lineNumber, 2);
    expect(edited.anchorText, original.anchorText);
    expect(edited.tags, ['הלכה', 'אגדה']);
  });

  test('גיבוי וייבוא keepBoth משמרים תגיות במקור ובעותק', () async {
    final note = _note('copy', tags: ['הלכה', 'Topic']);
    await database.insertNote(note);
    final service = PersonalNotesImportExportService(database: database);
    final file = File('${root.path}/tagged-notes.json');
    await file.writeAsString(jsonEncode(service.buildExport(notes: [note])));
    final summary = await service.importFromFile(
      path: file.path,
      strategy: NotesImportConflictStrategy.keepBoth,
    );

    expect(summary.duplicated, 1);
    final stored = await database.loadNotes(note.bookId);
    expect(stored, hasLength(2));
    expect(stored.singleWhere((value) => value.id == note.id), note);
    expect(
      stored.singleWhere((value) => value.id != note.id).copyWith(id: note.id),
      note,
    );
  });

  test('עורכים שנפתחו במקביל שומרים רק תגיות או גוף שנערכו בהם', () async {
    final original = _note(
      'same-note',
      bookId: PersonalNote.generalBookId,
      tags: ['נושא קודם'],
    );
    await database.insertNote(original);
    final repository = PersonalNotesRepository(database: database);
    Future<PersonalNote> save(String content, List<String> tags) =>
        repository.persistNote(
          bookId: original.bookId,
          noteId: original.id,
          originalNote: original,
          content: content,
          contentPlain: content,
          contentFormat: original.contentFormat,
          tags: tags,
        );

    await save(original.content, ['נושא חדש']);
    final editedBody = await save('גוף חדש', original.tags);
    expect(editedBody.tags, ['נושא חדש']);

    final editedTags = await save(original.content, []);
    expect(editedTags.content, 'גוף חדש');
    expect(editedTags.tags, isEmpty);
    expect(await database.getNote(original.id), editedTags);
  });

  for (final strategy in [
    NotesImportConflictStrategy.merge,
    NotesImportConflictStrategy.overwrite,
  ]) {
    test('ייבוא ${strategy.name}: שדה חסר משמר תגיות, [] מפורש מסיר', () async {
      final note = _note('existing', tags: ['הלכה']);
      await database.insertNote(note);
      final service = PersonalNotesImportExportService(database: database);
      final file = File('${root.path}/legacy-notes.json');
      final incoming = note.copyWith(updatedAt: DateTime(2026, 1, 1)).toJson()
        ..remove('tags');
      await file.writeAsString(
        jsonEncode({
          'version': '2.0',
          'notes': [incoming],
        }),
      );
      await service.importFromFile(path: file.path, strategy: strategy);
      expect((await database.getNote(note.id))!.tags, ['הלכה']);

      incoming['tags'] = <String>[];
      incoming['updatedAt'] = DateTime(2026, 1, 2).toIso8601String();
      await file.writeAsString(
        jsonEncode({
          'version': '2.0',
          'notes': [incoming],
        }),
      );
      await service.importFromFile(path: file.path, strategy: strategy);
      expect((await database.getNote(note.id))!.tags, isEmpty);
    });
  }

  test('ייבוא הערה ישנה לפי מזהה שומר תגיות ששויכו לספר אחר', () async {
    final original = _note('moved', tags: ['הלכה']);
    await database.insertNote(original);
    expect(await database.moveNotesToBook([original], 'שם הספר החדש'), isTrue);
    final service = PersonalNotesImportExportService(database: database);
    final file = File('${root.path}/before-book-rename.json');
    await file.writeAsString(
      jsonEncode({
        'version': '2.0',
        'notes': [original.toJson()..remove('tags')],
      }),
    );

    final summary = await service.importFromFile(
      path: file.path,
      strategy: NotesImportConflictStrategy.overwrite,
    );
    expect(summary.updated, 1);
    expect(await database.getNote(original.id), original);
  });

  test('טיוטה משמרת תגיות ומבחינה בין גיבוי ישן להסרה מפורשת', () async {
    final draft = PersonalNoteDraft(
      content: 'תוכן',
      contentPlain: 'תוכן',
      contentFormat: PersonalNoteContentFormat.plain,
      tags: [' הלכה ', 'הלכה', 'Topic'],
      updatedAt: DateTime(2026),
    );
    final service = PersonalNoteDraftService();
    await service.saveDraft(bookId: 'ספר', noteId: 'note', draft: draft);
    expect((await service.loadDraft(bookId: 'ספר', noteId: 'note'))!.tags, [
      'הלכה',
      'Topic',
    ]);
    final json = draft.toJson()..remove('tags');
    expect(PersonalNoteDraft.fromJson(json).tags, isNull);
    json['tags'] = <String>[];
    expect(PersonalNoteDraft.fromJson(json).tags, isEmpty);
  });
}
