import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/backup/backup_import_merge.dart';
import 'package:otzaria/settings/services/backup_service.dart';
import 'package:path/path.dart' as p;

import '../../test_helpers/memory_cache_provider.dart';

PersonalNote _note() => PersonalNote(
  id: 'note',
  bookId: 'ספר',
  lineNumber: 5,
  endLineNumber: 6,
  displayTitle: 'מקור ההערה',
  anchorText: 'מילה',
  anchorPrefix: 'לפני ',
  anchorSuffix: ' אחרי',
  anchorStart: 5,
  anchorEnd: 9,
  lastKnownLineNumber: null,
  status: PersonalNoteStatus.located,
  content: 'תוכן מקורי',
  contentPlain: 'תוכן מקורי',
  contentFormat: PersonalNoteContentFormat.plain,
  tags: const ['מקומית'],
  createdAt: DateTime.utc(2026, 1, 1),
  updatedAt: DateTime.utc(2026, 1, 2),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final database = PersonalNotesDatabase.instance;
  late Directory root;
  late PersonalNote local;

  setUp(() async {
    await database.close();
    await Settings.init(cacheProvider: MemoryCacheProvider());
    root = await Directory.systemTemp.createTemp('backup_note_tags_');
    AppPaths.debugOverrideDataRootPath(root.path);
    await Settings.setValue(
      SettingsRepository.keyDatabasesPath,
      p.join(root.path, 'databases'),
    );
    await Settings.setValue(
      SettingsRepository.keyBackupPath,
      p.join(root.path, 'backups'),
    );
    local = _note();
    await database.insertNote(local);
  });

  tearDown(() async {
    await database.close();
    AppPaths.debugOverrideDataRootPath(null);
    await Settings.setValue(SettingsRepository.keyDatabasesPath, '');
    await Settings.setValue(SettingsRepository.keyBackupPath, '');
    await root.delete(recursive: true);
  });

  Future<BackupRestoreResult> restore(
    List<Map<String, dynamic>> notes,
    BackupImportMode mode,
  ) async {
    final file = File(p.join(root.path, 'notes_backup.json'));
    await file.writeAsString(
      jsonEncode({
        'version': '2.0',
        'includes': {'notes': true},
        'notes': [
          {'bookId': local.bookId, 'notes': notes},
        ],
      }),
    );
    final result = await BackupService.restoreFromBackup(file.path, mode: mode);
    expect(result.skippedSections, isEmpty);
    expect(result.notesWithoutAnchor, 0);
    return result;
  }

  Future<PersonalNote> readAfterReload() async {
    await database.close();
    final restored = await database.getNote(local.id);
    expect(restored, isNotNull);
    return restored!;
  }

  for (final mode in [BackupImportMode.replace, BackupImportMode.merge]) {
    test('שדה תגיות חסר משמר תגיות מקומיות (${mode.name})', () async {
      final incoming = local.copyWith(
        content: 'תוכן מהגיבוי',
        contentPlain: 'תוכן מהגיבוי',
        updatedAt: DateTime.utc(2027),
      );
      final payload = incoming.toJson()..remove('tags');

      await restore([payload], mode);

      final restored = await readAfterReload();
      expect(restored.tags, local.tags);
      expect(restored.toJson(), incoming.toJson());
    });

    test('רשימת תגיות ריקה מפורשת מוחקת תגיות (${mode.name})', () async {
      final incoming = local.copyWith(
        tags: [],
        content: 'תוכן ללא תגיות',
        contentPlain: 'תוכן ללא תגיות',
        updatedAt: DateTime.utc(2027),
      );

      await restore([incoming.toJson()], mode);

      expect((await readAfterReload()).toJson(), incoming.toJson());
    });

    for (final pendingTags in [
      <String>['חדשה'],
      <String>[],
    ]) {
      final label = pendingTags.isEmpty ? 'ריקות' : 'חדשות';
      test('כפילות בגיבוי משמרת תגיות ממתינות $label (${mode.name})', () async {
        final first = local.copyWith(
          tags: pendingTags,
          content: 'גרסה ראשונה בגיבוי',
          contentPlain: 'גרסה ראשונה בגיבוי',
          updatedAt: DateTime.utc(2027),
        );
        final second = first.copyWith(
          content: 'הגרסה האחרונה בגיבוי',
          contentPlain: 'הגרסה האחרונה בגיבוי',
          updatedAt: DateTime.utc(2028),
        );
        final lastPayload = second.toJson()..remove('tags');

        final result = await restore([first.toJson(), lastPayload], mode);

        final restored = await readAfterReload();
        expect(restored.tags, pendingTags);
        expect(restored.toJson(), second.toJson());
        if (mode == BackupImportMode.merge) {
          expect(result.added!.notes, 0);
          expect(result.added!.notesUpdated, 1);
        }
      });
    }
  }

  test('מיזוג אינו מחליף הערה מקומית חדשה יותר או את תגיותיה', () async {
    final newerLocal = local.copyWith(updatedAt: DateTime.utc(2028));
    await database.updateNote(newerLocal);
    final older = local.copyWith(
      tags: [],
      content: 'תוכן ישן בגיבוי',
      contentPlain: 'תוכן ישן בגיבוי',
      updatedAt: DateTime.utc(2027),
    );

    final result = await restore([older.toJson()], BackupImportMode.merge);

    expect((await readAfterReload()).toJson(), newerLocal.toJson());
    expect(result.added!.notes, 0);
    expect(result.added!.notesUpdated, 0);
  });
}
