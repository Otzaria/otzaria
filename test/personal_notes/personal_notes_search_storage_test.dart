import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/search/personal_notes_search_normalizer.dart';
import 'package:otzaria/personal_notes/services/personal_notes_import_export_service.dart';
import 'package:otzaria/personal_notes/services/personal_notes_service.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

import '../test_helpers/memory_cache_provider.dart';

PersonalNote _note(String id, {String text = 'בֵּירוּר־הַסּוּגְיָה, תורה!'}) =>
    PersonalNote(
      id: id,
      bookId: PersonalNote.generalBookId,
      lineNumber: null,
      lastKnownLineNumber: null,
      status: PersonalNoteStatus.book,
      content: jsonEncode([
        {
          'insert': '$text\n',
          'attributes': {'bold': true},
        },
      ]),
      contentPlain: text,
      contentFormat: PersonalNoteContentFormat.quillDelta,
      tags: const ['הלכה', 'Topic'],
      createdAt: DateTime.utc(2025, 1, 1),
      updatedAt: DateTime.utc(2025, 1, 2),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final database = PersonalNotesDatabase.instance;
  late Directory root;

  setUp(() async {
    await database.close();
    await Settings.init(cacheProvider: MemoryCacheProvider());
    root = await Directory.systemTemp.createTemp('notes_search_storage_');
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

  Future<String> derived(String id) async {
    final db = await database.database;
    // זהו assertion של חוזה הסכמה גם על הבסיס הישן, לפני SELECT בעמודה החדשה.
    expect(
      db.select('PRAGMA table_info(personal_notes)').map((row) => row['name']),
      contains('content_search'),
    );
    return db.select('SELECT content_search FROM personal_notes WHERE id = ?', [
          id,
        ]).single['content_search']
        as String;
  }

  test(
    'legacy rows are backfilled without changing rich text, tags or dates',
    () async {
      final original = _note('legacy');
      await database.insertNote(original);
      final db = await database.database;
      if (db
          .select('PRAGMA table_info(personal_notes)')
          .any((row) => row['name'] == 'content_search')) {
        db.execute('DROP TRIGGER IF EXISTS notes_invalidate_cached_search');
        db.execute('ALTER TABLE personal_notes DROP COLUMN content_search');
      }
      db.execute(
        "DELETE FROM personal_notes_meta WHERE key = 'content_search_version'",
      );
      await database.close();

      expect(await database.getNote(original.id), original);
      expect(await derived(original.id), 'בירור הסוגיה תורה');
      await database.close();
      expect(await database.getNote(original.id), original);
      expect(await derived(original.id), 'בירור הסוגיה תורה');
    },
  );

  test(
    'insert, update and both batch paths maintain the same derived text',
    () async {
      final first = _note('first');
      await database.insertNote(first);
      expect(
        await derived(first.id),
        normalizePersonalNotesSearchText(first.contentPlain),
      );
      final changed = first.copyWith(contentPlain: 'הַעֲרָה חדשה');
      await database.updateNote(changed);
      expect(await derived(first.id), 'הערה חדשה');

      final second = _note('second', text: 'בֵּית\u200f־מִדְרָשׁ');
      expect(await database.batchInsertNotes([second]), 1);
      expect(await derived(second.id), 'בית מדרש');
      await database.batchUpdateNotes([
        second.copyWith(contentPlain: 'הַטֶּקְסְט השתנה'),
      ]);
      expect(await derived(second.id), 'הטקסט השתנה');
      expect((await database.getNote(second.id))!.content, second.content);
    },
  );

  test('opening a version-one database rebuilds stale search text', () async {
    final old = _note('stale', text: 'תורה ישנה');
    await database.insertNote(old);
    final db = await database.database;
    db.execute('DROP TRIGGER IF EXISTS notes_invalidate_cached_search');
    db.execute(
      "UPDATE personal_notes_meta SET value = '1' WHERE key = 'content_search_version'",
    );
    const pointed = 'הֲלָכָה חֲדָשָׁה';
    db.execute(
      'UPDATE personal_notes SET content = ?, content_plain = ? WHERE id = ?',
      [pointed, pointed, old.id],
    );
    await database.close();

    expect(await derived(old.id), 'הלכה חדשה');
    expect(
      await database.getNote(old.id),
      old.copyWith(content: pointed, contentPlain: pointed),
    );
  });

  test(
    'a tags-only save preserves rich content and its derived search field',
    () async {
      final original = _note('tag-only');
      await database.insertNote(original);
      final before = await derived(original.id);
      final updated = await PersonalNotesService(database: database)
          .persistNote(
            bookId: original.bookId,
            bookContent: '',
            noteId: original.id,
            tags: ['לימוד'],
          );
      expect(updated.tags, ['לימוד']);
      expect(updated.content, original.content);
      expect(updated.contentPlain, original.contentPlain);
      expect(await derived(original.id), before);
    },
  );

  test(
    'import derives text locally and export never includes the search column',
    () async {
      final original = _note('import');
      final service = PersonalNotesImportExportService(database: database);
      final file = File('${root.path}/notes.json');
      final imported = original.toJson()
        ..['content_search'] = 'untrusted imported index';
      await file.writeAsString(
        jsonEncode({
          'version': '2.0',
          'notes': [imported],
        }),
      );
      await service.importFromFile(
        path: file.path,
        strategy: NotesImportConflictStrategy.merge,
      );
      expect(await derived(original.id), 'בירור הסוגיה תורה');
      expect(await database.getNote(original.id), original);
      expect(
        jsonEncode(service.buildExport(notes: [original])),
        isNot(contains('content_search')),
      );

      await service.importFromFile(
        path: file.path,
        strategy: NotesImportConflictStrategy.keepBoth,
      );
      final copies = await database.loadNotes(original.bookId);
      expect(copies, hasLength(2));
      for (final note in copies) {
        expect(await derived(note.id), 'בירור הסוגיה תורה');
        expect(note.tags, original.tags);
      }
    },
  );

  test(
    'failed legacy backfill rolls back both schema and version, then retries',
    () async {
      await database.insertNote(_note('legacy'));
      final db = await database.database;
      expect(
        db
            .select('PRAGMA table_info(personal_notes)')
            .map((row) => row['name']),
        contains('content_search'),
      );
      db.execute('DROP TRIGGER IF EXISTS notes_invalidate_cached_search');
      db.execute('ALTER TABLE personal_notes DROP COLUMN content_search');
      db.execute(
        "DELETE FROM personal_notes_meta WHERE key = 'content_search_version'",
      );
      db.execute("""
      CREATE TRIGGER reject_search_backfill BEFORE UPDATE OF content_search ON personal_notes
      BEGIN SELECT RAISE(ABORT, 'fixture backfill failure'); END
    """);
      final path = await AppPaths.resolveNotesDbPath('personal_notes.db');
      await database.close();
      await expectLater(database.database, throwsA(isA<SqliteException>()));

      final raw = sqlite3.open(path);
      try {
        expect(
          raw
              .select('PRAGMA table_info(personal_notes)')
              .map((row) => row['name']),
          isNot(contains('content_search')),
        );
        expect(
          raw.select(
            "SELECT * FROM personal_notes_meta WHERE key = 'content_search_version'",
          ),
          isEmpty,
        );
        raw.execute('DROP TRIGGER reject_search_backfill');
      } finally {
        raw.close();
      }
      expect(await derived('legacy'), 'בירור הסוגיה תורה');
    },
  );
}
