import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/search/personal_notes_search.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:path/path.dart' as p;

import '../test_helpers/memory_cache_provider.dart';

PersonalNote _note(
  String id,
  String text, {
  String book = 'ספר א',
  int? line = 1,
}) => PersonalNote(
  id: id,
  bookId: book,
  lineNumber: line,
  lastKnownLineNumber: null,
  status: line == null
      ? PersonalNoteStatus.missing
      : PersonalNoteStatus.located,
  content: text,
  contentPlain: text,
  contentFormat: PersonalNoteContentFormat.plain,
  createdAt: DateTime.utc(2025),
  updatedAt: DateTime.utc(2026),
);

Set<String> _ids(PersonalNotesSearchPage page) =>
    page.hits.map((hit) => hit.note.id).toSet();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final database = PersonalNotesDatabase.instance;
  late Directory root;
  late PersonalNotesSearch search;

  setUp(() async {
    expect(
      AppPaths.debugProfileDataRootPath,
      startsWith(p.join(Directory.systemTemp.path, 'otzaria_test_data_')),
    );
    await database.close();
    await Settings.init(cacheProvider: MemoryCacheProvider());
    root = await Directory.systemTemp.createTemp('notes_global_query_');
    AppPaths.debugOverrideDataRootPath(root.path);
    final databases = p.join(root.path, 'databases');
    await Settings.setValue(SettingsRepository.keyDatabasesPath, databases);
    expect(await AppPaths.getDataRootPath(), root.path);
    expect(
      await AppPaths.resolveNotesDbPath('personal_notes.db'),
      p.join(databases, 'personal_notes.db'),
    );
    search = PersonalNotesSearch(database: database);
  });

  tearDown(() async {
    await search.dispose();
    await database.close();
    AppPaths.debugOverrideDataRootPath(null);
    await Settings.setValue(SettingsRepository.keyDatabasesPath, '');
    await root.delete(recursive: true);
  });

  Future<PersonalNotesSearchPage> query(
    String text, {
    PersonalNotesTextPolicy policy = const PersonalNotesTextPolicy(),
    String negative = '',
    Set<String>? books,
    int limit = 50,
    int offset = 0,
    PersonalNotesSearchRevision? revision,
  }) => search.query(
    text,
    textQuery: PersonalNotesTextQuery(policy: policy, negativeText: negative),
    bookFilter: books,
    limit: limit,
    offset: offset,
    expectedRevision: revision,
  );

  test('ordinary global search uses whole words and content only', () async {
    await database.batchInsertNotes([
      _note('whole', 'תורה'),
      _note('prefix', 'בתורה'),
      _note('metadata', 'עניין אחר', book: 'תורה'),
    ]);
    expect(_ids(await query('תורה')), {'whole'});
    expect(_ids(await search.query('תורה')), {'whole', 'prefix', 'metadata'});
  });

  test('pointed phrase and Hebrew maqaf use shared normalization', () async {
    await database.batchInsertNotes([
      _note('phrase', 'בֵּירוּר־הַסּוּגְיָה, תּוֹרָה'),
      _note('separated', 'בירור ארוך הסוגיה'),
      _note('reverse', 'הסוגיה בירור'),
    ]);
    final page = await query('בֵּירוּר הסוגיה');
    expect(_ids(page), {'phrase'});
    expect(page.hits.single.snippet, contains('בֵּירוּר־הַסּוּגְיָה'));
    expect(page.hits.single.highlights, isNotEmpty);
  });

  test(
    'global matches use the current content after an older writer',
    () async {
      await database.insertNote(_note('existing', 'תורה ישנה'));
      final db = await database.database;
      db.execute(
        'UPDATE personal_notes SET content = ?, content_plain = ? WHERE id = ?',
        ['הלכה חדשה', 'הלכה חדשה', 'existing'],
      );
      expect(_ids(await query('תורה')), isEmpty);
      expect(_ids(await query('הלכה')), {'existing'});
    },
  );

  test('distance is enforced for each adjacent pair', () async {
    await database.batchInsertNotes([
      _note('each-pair', 'תורה כאן הלכה שם מצוה'),
      _note('too-far', 'תורה כאן ושם הלכה מצוה'),
      _note('wrong-order', 'הלכה תורה מצוה'),
    ]);
    expect(
      _ids(
        await query(
          'תורה הלכה מצוה',
          policy: const PersonalNotesTextPolicy(distance: 1),
        ),
      ),
      {'each-pair'},
    );
  });

  test(
    'any order changes the match while retaining the distance limit',
    () async {
      await database.batchInsertNotes([
        _note('reverse', 'הלכה תורה'),
        _note('far', 'הלכה כאן שם תורה'),
      ]);
      expect(_ids(await query('תורה הלכה')), isEmpty);
      expect(
        _ids(
          await query(
            'תורה הלכה',
            policy: const PersonalNotesTextPolicy(anyOrder: true),
          ),
        ),
        {'reverse'},
      );
    },
  );

  test('all words never combine separate notes', () async {
    await database.batchInsertNotes([
      _note('first', 'תורה'),
      _note('second', 'הלכה'),
      _note('both', 'הלכה ארוכה\nתורה'),
    ]);
    expect(
      _ids(
        await query(
          'תורה הלכה',
          policy: const PersonalNotesTextPolicy(
            mode: PersonalNotesWordMatch.all,
          ),
        ),
      ),
      {'both'},
    );
  });

  test('paragraph matching preserves original line boundaries', () async {
    await database.batchInsertNotes([
      _note('split', 'תורה\nהלכה'),
      _note('paragraph', 'פתיח\nהלכה ארוכה תורה\nסיום'),
    ]);
    final page = await query(
      'תורה הלכה',
      policy: const PersonalNotesTextPolicy(
        mode: PersonalNotesWordMatch.all,
        scope: PersonalNotesTextScope.paragraph,
      ),
    );
    expect(_ids(page), {'paragraph'});
    expect(page.hits.single.snippet, 'הלכה ארוכה תורה');
  });

  test('any word uses OR without an order requirement', () async {
    await database.batchInsertNotes([
      _note('first', 'תורה'),
      _note('second', 'הלכה'),
      _note('none', 'מצוה'),
    ]);
    expect(
      _ids(
        await query(
          'תורה הלכה',
          policy: const PersonalNotesTextPolicy(
            mode: PersonalNotesWordMatch.any,
          ),
        ),
      ),
      {'first', 'second'},
    );
  });

  test('most words counts distinct query terms', () async {
    await database.batchInsertNotes([
      _note('one', 'תורה תורה'),
      _note('two', 'מצוה תורה'),
    ]);
    expect(
      _ids(
        await query(
          'תורה תורה הלכה מצוה',
          policy: const PersonalNotesTextPolicy(
            mode: PersonalNotesWordMatch.most,
          ),
        ),
      ),
      {'two'},
    );
  });

  test('at least clamps the threshold to the distinct query size', () async {
    await database.batchInsertNotes([
      _note('one', 'תורה'),
      _note('both', 'הלכה תורה'),
    ]);
    expect(
      _ids(
        await query(
          'תורה הלכה',
          policy: const PersonalNotesTextPolicy(
            mode: PersonalNotesWordMatch.atLeast,
            minimumWords: 99,
          ),
        ),
      ),
      {'both'},
    );
  });

  test('negative phrase excludes only matching note content', () async {
    await database.batchInsertNotes([
      _note('keep', 'תורה הלכה'),
      _note('exclude', 'תורה הלכה למעשה'),
      _note('metadata', 'תורה', book: 'הלכה למעשה'),
    ]);
    expect(_ids(await query('תורה', negative: 'הלכה למעשה')), {
      'keep',
      'metadata',
    });
  });

  test(
    'book filtering happens before count and paging, excluding general notes',
    () async {
      await database.batchInsertNotes([
        for (var i = 0; i < 25; i++) _note('outside-$i', 'תורה', book: 'אחר'),
        _note('first', 'תורה', line: 1),
        _note('second', 'תורה', line: 2),
        _note('general', 'תורה', book: PersonalNote.generalBookId, line: null),
        _note('missing', 'תורה', book: 'מקור חסר', line: null),
      ]);
      final first = await query('תורה', books: {'ספר א'}, limit: 1);
      expect(first.total, 2);
      expect(_ids(first), {'first'});
      final second = await query(
        'תורה',
        books: {'ספר א'},
        limit: 1,
        offset: first.nextOffset,
        revision: first.revision,
      );
      expect(_ids(second), {'second'});
      final all = await query('תורה');
      expect(_ids(all), containsAll(['general', 'missing']));
    },
  );

  test('a write invalidates a global continuation snapshot', () async {
    await database.batchInsertNotes([
      _note('one', 'תורה'),
      _note('two', 'תורה'),
    ]);
    final first = await query('תורה', limit: 1);
    await database.batchInsertNotes([_note('new', 'תורה')]);
    await expectLater(
      query('תורה', offset: first.nextOffset, revision: first.revision),
      throwsA(isA<PersonalNotesSearchStale>()),
    );
  });

  test(
    'separate sections, manager, and editor snapshot own their cancellation',
    () async {
      await database.batchInsertNotes([
        _note('one', 'תורה'),
        _note('two', 'הלכה'),
      ]);
      final entered = Completer<void>();
      final release = Completer<void>();
      final firstSection = PersonalNotesSearch(
        database: database,
        initializeNormalizer: () {
          if (!entered.isCompleted) entered.complete();
          return release.future;
        },
      );
      final secondSection = PersonalNotesSearch(database: database);
      final editor = PersonalNotesSearch(database: database);
      try {
        final obsolete = firstSection.query(
          'תורה',
          textQuery: const PersonalNotesTextQuery(),
        );
        final cancelled = expectLater(
          obsolete,
          throwsA(isA<PersonalNotesSearchCancelled>()),
        );
        await entered.future;
        final disposed = firstSection.dispose();
        final other = secondSection.query(
          'הלכה',
          textQuery: const PersonalNotesTextQuery(),
        );
        final manager = search.query('תור');
        final snapshot = editor.snapshot();
        release.complete();
        await cancelled;
        await disposed;
        expect(_ids(await other), {'two'});
        expect(_ids(await manager), {'one'});
        expect((await snapshot).map((note) => note.id).toSet(), {'one', 'two'});
      } finally {
        if (!release.isCompleted) release.complete();
        await firstSection.dispose();
        await secondSection.dispose();
        await editor.dispose();
      }
    },
  );
}
