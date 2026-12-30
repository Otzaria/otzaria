import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/models/personal_notes_sort_order.dart';
import 'package:otzaria/personal_notes/search/personal_notes_search.dart';
import 'package:otzaria/personal_notes/search/personal_notes_search_normalizer.dart';
import 'package:otzaria/personal_notes/search/personal_notes_sql_read.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

import '../test_helpers/memory_cache_provider.dart';

PersonalNote _note(
  String id, {
  String book = 'ספר א',
  String text = 'תוכן ההערה',
  int? line = 1,
  PersonalNoteStatus status = PersonalNoteStatus.located,
  List<String> tags = const [],
  DateTime? created,
  DateTime? updated,
}) => PersonalNote(
  id: id,
  bookId: book,
  lineNumber: line,
  lastKnownLineNumber: null,
  status: status,
  content: text,
  contentPlain: text,
  contentFormat: PersonalNoteContentFormat.plain,
  tags: tags,
  createdAt: created ?? DateTime.utc(2025),
  updatedAt: updated ?? DateTime.utc(2026, 11, 1),
);

List<String> _ids(PersonalNotesSearchPage page) =>
    page.hits.map((hit) => hit.note.id).toList();

/// שולח אות מתוך sqlite3_step עצמו. ביטול שמגיע אחריו חייב להפסיק SQL פעיל,
/// ולא רק בקשה שטרם התחילה או לולאת פענוח בצד Dart.
class _SlowRead implements PersonalNotesSqlRead<int> {
  const _SlowRead(this.started);
  final SendPort started;

  @override
  Future<int> run(Database db, Future<void> Function() checkpoint) async {
    var signalled = false;
    db.createFunction(
      functionName: 'started',
      argumentCount: const AllowedArgumentCount(0),
      function: (_) {
        if (!signalled) {
          signalled = true;
          started.send(true);
        }
        return 0;
      },
    );
    return db
            .select("""
      WITH RECURSIVE sequence(n) AS (
        SELECT 0 UNION ALL SELECT n + 1 FROM sequence WHERE n < 100000000
      ) SELECT SUM(n + started()) FROM sequence
    """)
            .single
            .values
            .single
        as int;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final database = PersonalNotesDatabase.instance;
  late Directory root;
  late PersonalNotesSearch search;

  setUp(() async {
    await database.close();
    await Settings.init(cacheProvider: MemoryCacheProvider());
    root = await Directory.systemTemp.createTemp('notes_search_');
    AppPaths.debugOverrideDataRootPath(root.path);
    await Settings.setValue(
      SettingsRepository.keyDatabasesPath,
      '${root.path}/databases',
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

  test(
    'normalization matches pointed text and preserves infix search',
    () async {
      await database.batchInsertNotes([
        _note('pointed', text: 'בֵּירוּר־הַסּוּגְיָה, תּוֹרָה'),
        _note('other', text: 'עניין אחר'),
      ]);
      expect(_ids(await search.query('בירור הסוגיה')), ['pointed']);
      expect(_ids(await search.query('תור')), ['pointed']);
      expect(_ids(await search.query('ורה')), ['pointed']);
      expect(_ids(await search.query('בֵּירוּר־הַסּוּגְיָה')), ['pointed']);
    },
  );

  test(
    'wildcards in book names remain literal and line lookup remains available',
    () async {
      await database.batchInsertNotes([
        _note('literal', book: 'Book_100%', line: 417),
        _note('wildcard', book: 'Bookx100y', line: 418),
      ]);
      expect(_ids(await search.query('Book_100%')), ['literal']);
      expect(_ids(await search.query('417')), ['literal']);
    },
  );

  test(
    'manager keeps literal matches removed from punctuation-only queries',
    () async {
      await database.batchInsertNotes([
        _note('punctuation', text: 'דברי פתיחה!'),
        _note('symbols', text: '100%_verified'),
        _note('other', text: '100XaVerified'),
      ]);
      expect(_ids(await search.query('!')), ['punctuation']);
      expect(_ids(await search.query('%_')), ['symbols']);
    },
  );

  test(
    'manager keeps literal matches removed from a ketiv-qere pair',
    () async {
      await database.insertNote(_note('paired-reading', text: '(כתיב) [קרי]'));
      expect(_ids(await search.query('כתיב')), ['paired-reading']);
      expect(_ids(await search.query('קרי')), ['paired-reading']);
    },
  );

  test(
    'literal search accepts a query above SQLite LIKE pattern limits',
    () async {
      final query = 'א' * 26000;
      await database.batchInsertNotes([
        _note('long', text: 'תחילית $query סוף'),
        _note('short', text: 'א'),
      ]);
      expect(_ids(await search.query(query)), ['long']);
    },
  );

  test(
    'text, book, tag and date all apply before count and pagination',
    () async {
      await database.batchInsertNotes([
        for (var i = 0; i < 80; i++)
          _note('decoy-$i', line: i + 1, text: 'needle', tags: ['other']),
        _note('outside-book', book: 'ספר ב', text: 'needle', tags: ['Topic X']),
        _note(
          'outside-date',
          text: 'needle',
          tags: ['Topic X'],
          updated: DateTime.utc(2026, 10, 31),
        ),
        _note('outside-text', tags: ['Topic X']),
        _note('first', line: 100, text: 'needle', tags: ['Topic X']),
        _note('second', line: 101, text: 'needle', tags: ['topic  x']),
      ]);
      final options = PersonalNotesSearchOptions(
        tag: '  TOPIC   X ',
        updatedFrom: DateTime(2026, 11, 1),
        updatedThrough: DateTime(2026, 11, 1),
      );
      final first = await search.query(
        'needle',
        options: options,
        bookFilter: {'ספר א'},
        limit: 1,
      );
      expect(first.total, 2);
      expect(_ids(first), ['first']);
      final second = await search.query(
        'needle',
        options: options,
        bookFilter: {'ספר א'},
        limit: 1,
        offset: first.nextOffset,
        expectedRevision: first.revision,
      );
      expect(second.total, 2);
      expect(_ids(second), ['second']);
      expect(second.hasMore, isFalse);
    },
  );

  for (final order in PersonalNotesSortOrder.values) {
    test(
      'SQL ordering matches ${order.name} including ties and UTC/local dates',
      () async {
        final notes = [
          _note(
            'z',
            line: 4,
            created: DateTime.parse('2025-01-02T00:00:00+02:00'),
          ),
          _note('a', line: 4, created: DateTime.parse('2025-01-01T22:00:00Z')),
          _note(
            'b',
            book: 'ספר ב',
            line: 2,
            created: DateTime(2024),
            updated: DateTime(2026, 10, 1),
          ),
          _note(
            'c',
            line: null,
            status: PersonalNoteStatus.book,
            created: DateTime(2026),
          ),
        ];
        await database.batchInsertNotes(notes);
        final expected = [...notes]..sort(order.compare);
        final ids = <String>[];
        PersonalNotesSearchRevision? revision;
        for (var offset = 0; offset < notes.length; offset += 2) {
          final page = await search.query(
            '',
            options: PersonalNotesSearchOptions(sortOrder: order),
            limit: 2,
            offset: offset,
            expectedRevision: revision,
          );
          revision = page.revision;
          ids.addAll(_ids(page));
        }
        expect(ids, expected.map((note) => note.id));
        expect(ids.toSet().length, notes.length);
      },
    );
  }

  test(
    'missing, book and general scope retain their distinct filters',
    () async {
      await database.batchInsertNotes([
        _note('located'),
        _note('missing', line: null, status: PersonalNoteStatus.missing),
        _note('book', line: null, status: PersonalNoteStatus.book),
        _note(
          'general',
          book: PersonalNote.generalBookId,
          line: null,
          status: PersonalNoteStatus.book,
        ),
      ]);
      expect(
        _ids(
          await search.query(
            '',
            options: const PersonalNotesSearchOptions(missingOnly: true),
          ),
        ),
        ['missing'],
      );
      expect(
        _ids(
          await search.query(
            '',
            bookFilter: {'ספר א'},
            options: const PersonalNotesSearchOptions(includeMissing: false),
          ),
        ),
        ['book', 'located'],
      );
      expect(
        (await search.query(
          '',
          bookFilter: {PersonalNote.generalBookId},
        )).total,
        0,
      );
      expect(
        _ids(
          await search.query(
            '',
            bookFilter: {PersonalNote.generalBookId},
            options: const PersonalNotesSearchOptions(
              allowGeneralBookFilter: true,
            ),
          ),
        ),
        ['general'],
      );
      expect((await search.query('', bookFilter: {})).total, 0);
    },
  );

  test(
    'catalog and full snapshot include notes outside the displayed page',
    () async {
      final notes = [
        _note('book', tags: ['Topic']),
        _note(
          'missing',
          line: null,
          status: PersonalNoteStatus.missing,
          tags: ['topic'],
        ),
        _note(
          'general',
          book: PersonalNote.generalBookId,
          line: null,
          status: PersonalNoteStatus.book,
          tags: ['לימוד'],
        ),
      ];
      await database.batchInsertNotes(notes);
      final token = PersonalNotesSearchCancellation();
      final catalog = await search.catalog(cancellation: token);
      expect(
        catalog.books.fold<int>(0, (sum, book) => sum + book.noteCount),
        3,
      );
      expect(catalog.missingCount, 1);
      expect(catalog.tags.map(personalNoteTagKey).toSet(), {'topic', 'לימוד'});
      final page = await search.query(
        'תוכן',
        bookFilter: {'ספר א'},
        limit: 1,
        expectedRevision: catalog.revision,
        cancellation: token,
      );
      expect(page.hits, hasLength(1));
      expect(token.isCancelled, isFalse);
      expect(
        (await search.snapshot()).map((note) => note.id).toSet(),
        notes.map((note) => note.id).toSet(),
      );
    },
  );

  test(
    'snippet finds a late normalized match without replacing original content',
    () async {
      final text =
          '${List.filled(180, 'פתיחה').join(' ')} בֵּירוּר־הַסּוּגְיָה 😀 סיום';
      final note = _note('long', text: text);
      await database.insertNote(note);
      final hit = (await search.query('בירור הסוגיה')).hits.single;
      expect(hit.note, note);
      expect(
        normalizePersonalNotesSearchText(hit.snippet),
        contains('בירור הסוגיה'),
      );
      expect(hit.snippet, startsWith('…'));
      expect(hit.snippet.length, lessThanOrEqualTo(224));
      expect(
        hit.snippet.runes.any((rune) => rune >= 0xD800 && rune <= 0xDFFF),
        isFalse,
      );
    },
  );

  test('an exclusive database lock does not block the UI isolate', () async {
    final note = _note('changed');
    await database.insertNote(note);
    final writer = await database.database;
    expect(
      writer.select('PRAGMA journal_mode=DELETE').single.values.single,
      'delete',
    );
    final first = await search.query('');
    final external = sqlite3.open(
      await AppPaths.resolveNotesDbPath('personal_notes.db'),
    );
    addTearDown(external.close);
    external.execute('BEGIN');
    external.execute('UPDATE personal_notes SET line_number = 12');
    external.execute('ROLLBACK');
    expect((await search.query('')).revision, first.revision);

    var uiTriedToWait = false;
    writer.busyHandler = (_) {
      uiTriedToWait = true;
      return false;
    };
    external.execute('BEGIN EXCLUSIVE');
    external.execute('UPDATE personal_notes SET line_number = 12');
    final pending = search.query('12');
    final tick = Future<void>(() => external.execute('COMMIT'));
    try {
      final page = await pending;
      expect(_ids(page), [note.id]);
      expect(page.revision, isNot(first.revision));
      expect(uiTriedToWait, isFalse);
    } finally {
      await tick;
      writer.busyHandler = null;
    }
  });

  test(
    'legacy writers can change note content without stale matches',
    () async {
      final original = _note('changed', text: 'תורה ישנה');
      await database.insertNote(original);
      final first = await search.query('תורה');
      expect(_ids(first), [original.id]);
      final legacy = sqlite3.open(
        await AppPaths.resolveNotesDbPath('personal_notes.db'),
      );
      addTearDown(legacy.close);
      const pointed = 'הֲלָכָה חֲדָשָׁה';
      void updateFromLegacy() => legacy.execute(
        'UPDATE personal_notes SET content = ?, content_plain = ? WHERE id = ?',
        [pointed, pointed, original.id],
      );

      legacy.execute('BEGIN');
      updateFromLegacy();
      legacy.execute('ROLLBACK');
      expect((await search.query('תורה')).revision, first.revision);

      updateFromLegacy();
      await expectLater(
        search.query('תורה', expectedRevision: first.revision),
        throwsA(isA<PersonalNotesSearchStale>()),
      );
      final outdated = await search.query('תורה');
      final updated = await search.query('הלכה חדשה');
      expect(_ids(outdated), isEmpty);
      expect(_ids(updated), [original.id]);
      expect(updated.hits.single.note.contentPlain, pointed);

      await database.updateNote(
        original.copyWith(content: pointed, contentPlain: pointed),
      );
      const changedPointing = 'הַלָכָה חֲדָשָׁה';
      await database.updateNote(
        original.copyWith(
          content: changedPointing,
          contentPlain: changedPointing,
        ),
      );
      final sameNormalized = await search.query('הלכה חדשה');
      expect(sameNormalized.hits.single.note.contentPlain, changedPointing);
    },
  );

  test(
    'legacy inserts match normalized text before counting and paging',
    () async {
      await database.insertNote(_note('decoy'));
      final legacy = sqlite3.open(
        await AppPaths.resolveNotesDbPath('personal_notes.db'),
      );
      addTearDown(legacy.close);
      const pointed = 'הֲלָכָה חֲדָשָׁה';
      for (final line in [2, 3]) {
        legacy.execute(
          '''
        INSERT INTO personal_notes
          (id, book_id, line_number, status, content, content_plain, created_at, updated_at)
        VALUES (?, 'ספר א', ?, 'located', ?, ?, '2025-01-01', '2025-01-01')
        ''',
          ['legacy-$line', line, pointed, pointed],
        );
      }

      final first = await search.query('הלכה חדשה', limit: 1);
      expect(first.total, 2);
      expect(_ids(first), ['legacy-2']);
      final second = await search.query(
        'הלכה חדשה',
        limit: 1,
        offset: first.nextOffset,
        expectedRevision: first.revision,
      );
      expect(_ids(second), ['legacy-3']);
      expect(second.hasMore, isFalse);
      expect(second.hits.single.snippet, contains(pointed));
    },
  );

  for (final mutation in [
    'update',
    'silent-reanchor',
    'deferred-notification',
    'external',
    'reopen',
  ]) {
    test('pagination rejects a stale snapshot after $mutation', () async {
      final note = _note('first');
      await database.batchInsertNotes([note, _note('second', line: 2)]);
      final page = await search.query('', limit: 1);
      Future<void> reject() => expectLater(
        search.query('', offset: 1, limit: 1, expectedRevision: page.revision),
        throwsA(isA<PersonalNotesSearchStale>()),
      );
      switch (mutation) {
        case 'update':
          await database.updateNote(note.copyWith(tags: ['changed']));
        case 'silent-reanchor':
          final publicRevision = database.revision.value;
          await database.updateNoteLocations([
            (was: note, now: note.copyWith(lineNumber: 99)),
          ]);
          expect(database.revision.value, publicRevision);
        case 'deferred-notification':
          await database.batchNotifications((batch) async {
            await batch.updateNote(note.copyWith(tags: ['changed']));
            await reject();
          });
        case 'external':
          final raw = sqlite3.open(
            await AppPaths.resolveNotesDbPath('personal_notes.db'),
          );
          try {
            raw.execute(
              "UPDATE personal_notes SET line_number = 99 WHERE id = 'first'",
            );
          } finally {
            raw.close();
          }
        case 'reopen':
          await database.close();
      }
      await reject();
    });
  }

  test(
    'obsolete normalization cannot cancel the newer empty request',
    () async {
      await database.insertNote(_note('current'));
      final entered = Completer<void>();
      final release = Completer<void>();
      final controlled = PersonalNotesSearch(
        database: database,
        initializeNormalizer: () async {
          entered.complete();
          await release.future;
        },
      );
      final old = controlled.query('ישן');
      final oldRejected = expectLater(
        old,
        throwsA(isA<PersonalNotesSearchCancelled>()),
      );
      await entered.future;
      final current = controlled.query('');
      release.complete();
      try {
        await oldRejected;
        expect(_ids(await current), ['current']);
      } finally {
        await controlled.dispose();
      }
    },
  );

  for (final closeDatabase in [false, true]) {
    test(
      '${closeDatabase ? 'database close' : 'cancellation'} interrupts active SQL and releases its lease',
      () async {
        await database.insertNote(_note('kept'));
        final started = ReceivePort();
        final cancellation = PersonalNotesSearchCancellation();
        final pending = database.readForSearch(
          cancellation,
          _SlowRead(started.sendPort),
        );
        final rejected = expectLater(
          pending,
          throwsA(isA<PersonalNotesSearchCancelled>()),
        );
        try {
          await started.first.timeout(const Duration(seconds: 5));
          // The worker is inside synchronous SQLite; this isolate must still run.
          await Future<void>.delayed(Duration.zero);
          if (closeDatabase) {
            await database.close().timeout(const Duration(seconds: 5));
          } else {
            cancellation.cancel();
          }
          await rejected.timeout(const Duration(seconds: 5));
          expect(_ids(await search.query('')), ['kept']);
        } finally {
          cancellation.cancel();
          started.close();
          await rejected;
        }
      },
    );
  }
}
