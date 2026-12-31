import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_event.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

import '../../test_helpers/memory_cache_provider.dart';

const _bookId = 'ספר בדיקה';

class _Files extends Fake implements FileSystemData {
  @override
  Future<String> getBookText(
    String title, {
    int? categoryId,
    String? fileType,
  }) async => 'שורה ראשונה\nשורה שנייה\nשורה שלישית';
}

/// סופר קריאות של כל הערות הספר מהמסד לצורך השוואה עם ה-state.
class _CountingRepository extends PersonalNotesRepository {
  _CountingRepository() : super(fileSystemData: _Files());

  int storedReads = 0;

  @override
  Future<List<PersonalNote>> loadStoredNotes(String bookId) {
    storedReads++;
    return super.loadStoredNotes(bookId);
  }
}

PersonalNote _note(String id, {int line = 1}) => PersonalNote(
  id: id,
  bookId: _bookId,
  lineNumber: line,
  displayTitle: 'שורה',
  lastKnownLineNumber: null,
  status: PersonalNoteStatus.located,
  content: 'תוכן $id',
  contentPlain: 'תוכן $id',
  contentFormat: PersonalNoteContentFormat.plain,
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

Future<void> _settle() async {
  for (var i = 0; i < 20; i++) {
    await pumpEventQueue();
  }
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final database = PersonalNotesDatabase.instance;
  late Directory root;
  late _CountingRepository repository;
  late PersonalNotesBloc bloc;

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() async {
    await database.close();
    root = await Directory.systemTemp.createTemp('notes_own_write_read_');
    AppPaths.debugOverrideDataRootPath(root.path);
    await Settings.setValue(
      SettingsRepository.keyDatabasesPath,
      '${root.path}/databases',
    );
    await database.batchInsertNotes([_note('a'), _note('b', line: 2)]);
    repository = _CountingRepository();
    bloc = PersonalNotesBloc(repository: repository);
    bloc.add(const LoadPersonalNotes(_bookId));
    await _settle();
    expect(bloc.state.isLoading, isFalse);
    repository.storedReads = 0;
  });

  tearDown(() async {
    await bloc.close();
    await database.close();
    AppPaths.debugOverrideDataRootPath(null);
    await Settings.setValue(SettingsRepository.keyDatabasesPath, '');
    await root.delete(recursive: true);
  });

  Iterable<String> ids() => [
    ...bloc.state.locatedNotes,
    ...bloc.state.missingNotes,
  ].map((note) => note.id);

  test('מחיקה דרך החלונית אינה קוראת שוב את כל הערות הספר', () async {
    bloc.add(const DeletePersonalNote(bookId: _bookId, noteId: 'a'));
    await _settle();

    expect(ids(), ['b']);
    expect(
      repository.storedReads,
      0,
      reason: 'הרשימה שנקראה אחרי המחיקה כבר כוללת אותה',
    );
  });

  test('הוספה דרך החלונית אינה קוראת שוב את כל הערות הספר', () async {
    bloc.add(
      const AddPersonalNote(
        bookId: _bookId,
        lineNumber: 3,
        content: 'חדשה',
        contentPlain: 'חדשה',
        contentFormat: PersonalNoteContentFormat.plain,
      ),
    );
    await _settle();

    expect(ids(), hasLength(3));
    expect(repository.storedReads, 0);
  });

  test('כתיבה ממקום אחר מיד אחרי מחיקה מהחלונית עדיין מופיעה', () async {
    bloc.add(const DeletePersonalNote(bookId: _bookId, noteId: 'a'));
    await database.insertNote(_note('c', line: 3));
    await _settle();

    expect(ids(), unorderedEquals(['b', 'c']));
  });

  test('כתיבה ממקום אחר אחרי שהמחיקה הסתיימה מופיעה', () async {
    bloc.add(const DeletePersonalNote(bookId: _bookId, noteId: 'a'));
    await _settle();
    await database.insertNote(_note('c', line: 3));
    await _settle();

    expect(ids(), unorderedEquals(['b', 'c']));
  });
}
