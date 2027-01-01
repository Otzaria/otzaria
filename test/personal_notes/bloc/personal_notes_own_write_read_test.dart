import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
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
/// כותבת את המחיקה ואז נכשלת, כמו קריאה שנכשלה אחרי שהכתיבה כבר נשמרה.
class _FailingAfterWriteRepository extends PersonalNotesRepository {
  _FailingAfterWriteRepository() : super(fileSystemData: _Files());

  @override
  Future<List<PersonalNote>> deleteNote({
    required String bookId,
    required String noteId,
    int? categoryId,
    bool requireOwner = false,
    int? ownerBookDbId,
  }) async {
    await PersonalNotesDatabase.instance.deleteNote(noteId);
    throw StateError('כשל אחרי הכתיבה');
  }
}

class _CountingRepository extends PersonalNotesRepository {
  _CountingRepository() : super(fileSystemData: _Files());

  int storedReads = 0;

  @override
  Future<List<PersonalNote>> loadStoredNotes(String bookId) {
    storedReads++;
    return super.loadStoredNotes(bookId);
  }
}

PersonalNote _note(String id, {int line = 1, String book = _bookId}) =>
    PersonalNote(
      id: id,
      bookId: book,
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

/// ממתין לתנאי ולא למספר סבבים קבוע: זמן הקריאה מהדיסק תלוי במכונה. אחריו עוד
/// סבב, כדי שגם קריאה מיותרת תספיק לקרות.
Future<void> _until(FutureOr<bool> Function() done) async {
  final watch = Stopwatch()..start();
  while (!await done() && watch.elapsed < const Duration(seconds: 10)) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  await _settle();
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

  Iterable<String> idsOf(PersonalNotesBloc bloc) => [
    ...bloc.state.locatedNotes,
    ...bloc.state.missingNotes,
  ].map((note) => note.id);
  Iterable<String> ids() => idsOf(bloc);

  /// ההערות המוצגות הן בדיוק [expected], והטעינה הסתיימה.
  Future<void> untilShown(Set<String> expected, [PersonalNotesBloc? of]) =>
      _until(
        () =>
            !(of ?? bloc).state.isLoading &&
            setEquals(idsOf(of ?? bloc).toSet(), expected),
      );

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
    await untilShown({'a', 'b'});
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

  test('מחיקה דרך החלונית אינה קוראת שוב את כל הערות הספר', () async {
    bloc.add(const DeletePersonalNote(bookId: _bookId, noteId: 'a'));
    await untilShown({'b'});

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
    await _until(() => !bloc.state.isLoading && ids().length == 3);

    expect(ids(), hasLength(3));
    expect(repository.storedReads, 0);
  });

  test('כתיבה ממקום אחר מיד אחרי מחיקה מהחלונית עדיין מופיעה', () async {
    bloc.add(const DeletePersonalNote(bookId: _bookId, noteId: 'a'));
    await database.insertNote(_note('c', line: 3));
    await untilShown({'b', 'c'});

    expect(ids(), unorderedEquals(['b', 'c']));
  });

  test('כתיבה ממקום אחר אחרי שהמחיקה הסתיימה מופיעה', () async {
    bloc.add(const DeletePersonalNote(bookId: _bookId, noteId: 'a'));
    await untilShown({'b'});
    await database.insertNote(_note('c', line: 3));
    await untilShown({'b', 'c'});

    expect(ids(), unorderedEquals(['b', 'c']));
  });
  test('ייבוא בקבוצה שנכתב לפני המחיקה ומתפרסם אחריה מופיע', () async {
    final deleted = database.batchNotifications((batch) async {
      await batch.insertNote(_note('c', line: 3));
      bloc.add(const DeletePersonalNote(bookId: _bookId, noteId: 'a'));
      await _until(
        () async =>
            (await database.loadNotes(_bookId)).every((n) => n.id != 'a'),
      );
      await batch.insertNote(_note('d', line: 3));
    });
    await deleted;
    await untilShown({'b', 'c', 'd'});

    expect(ids(), unorderedEquals(['b', 'c', 'd']));
  });

  test('מחיקה בחלונית אחרת של אותו ספר מתעדכנת כאן', () async {
    final other = PersonalNotesBloc(repository: _CountingRepository());
    addTearDown(other.close);
    other.add(const LoadPersonalNotes(_bookId));
    await untilShown({'a', 'b'}, other);

    other.add(const DeletePersonalNote(bookId: _bookId, noteId: 'a'));
    await untilShown({'b'}, other);
    await untilShown({'b'});

    expect(ids(), ['b']);
    expect(other.state.locatedNotes.map((n) => n.id), ['b']);
  });

  test('עריכה בחלונית ואחריה כתיבה ממקום אחר: שתיהן מופיעות', () async {
    bloc.add(
      const UpdatePersonalNote(
        bookId: _bookId,
        noteId: 'a',
        content: 'נערך',
        contentPlain: 'נערך',
        contentFormat: PersonalNoteContentFormat.plain,
      ),
    );
    await _until(
      () => bloc.state.locatedNotes.any((n) => n.contentPlain == 'נערך'),
    );
    await database.insertNote(_note('c', line: 3));
    await untilShown({'a', 'b', 'c'});

    expect(ids(), unorderedEquals(['a', 'b', 'c']));
    expect(
      bloc.state.locatedNotes.firstWhere((n) => n.id == 'a').contentPlain,
      'נערך',
    );
  });

  test('מחיקה שנכתבה ואז נכשלה: החלונית מציגה את המסד', () async {
    final failing = PersonalNotesBloc(
      repository: _FailingAfterWriteRepository(),
    );
    addTearDown(failing.close);
    failing.add(const LoadPersonalNotes(_bookId));
    await untilShown({'a', 'b'}, failing);

    failing.add(const DeletePersonalNote(bookId: _bookId, noteId: 'a'));
    await untilShown({'b'}, failing);

    expect(idsOf(failing), ['b']);
  });

  test('מעבר לספר אחר בזמן מחיקה אינו מחזיר הערות של הספר הקודם', () async {
    await database.insertNote(
      _note('x', book: 'ספר אחר'),
    );
    await _settle();
    bloc.add(const DeletePersonalNote(bookId: _bookId, noteId: 'a'));
    bloc.add(const LoadPersonalNotes('ספר אחר'));
    await untilShown({'x'});
    await _until(
      () async => (await database.loadNotes(_bookId)).every((n) => n.id != 'a'),
    );

    expect(bloc.state.bookId, 'ספר אחר');
    expect(ids(), ['x']);
    expect(
      (await database.loadNotes(_bookId)).map((n) => n.id),
      ['b'],
    );
  });
}
