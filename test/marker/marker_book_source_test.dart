import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/marker/models/marker_book_uid.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_book_index.dart';
import 'package:otzaria/marker/services/marker_selection.dart';
import 'package:otzaria/marker/storage/marker_changes.dart';
import 'package:otzaria/marker/storage/marker_database.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';

import '../test_helpers/memory_cache_provider.dart';
import 'marker_test_helpers.dart';

const _line = 'בראשית ברא אלהים את השמים ואת הארץ';

/// הסכמה של גרסה 2, לפני שהיה מקור לספר.
void _createVersion2(Database db) {
  db
    ..execute('''
      CREATE TABLE marker_highlights (
        id TEXT PRIMARY KEY,
        book_title TEXT NOT NULL,
        book_uid TEXT,
        section_start INTEGER NOT NULL,
        section_end INTEGER NOT NULL,
        anchor_type TEXT NOT NULL,
        segments_json TEXT NOT NULL,
        text TEXT NOT NULL,
        ref TEXT,
        color_id TEXT NOT NULL,
        color_hex TEXT NOT NULL,
        note_content TEXT,
        note_plain TEXT NOT NULL DEFAULT '',
        note_format TEXT,
        favorite INTEGER NOT NULL DEFAULT 0,
        status TEXT NOT NULL,
        search_text TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        version INTEGER NOT NULL DEFAULT 1
      )
    ''')
    ..execute('''
      CREATE TABLE marker_highlight_tags (
        highlight_id TEXT NOT NULL,
        tag TEXT NOT NULL,
        tag_key TEXT NOT NULL,
        position INTEGER NOT NULL,
        PRIMARY KEY (highlight_id, tag_key)
      )
    ''')
    ..execute('''
      CREATE TABLE marker_imported_legacy (
        legacy_id TEXT PRIMARY KEY,
        book_title TEXT NOT NULL
      )
    ''')
    ..execute('PRAGMA user_version = 2');
}

void _insertVersion2(Database db, String id, String? uid) {
  final segment = segmentFor(0, _line, 'ברא').toJson();
  db.execute(
    'INSERT INTO marker_highlights (id, book_title, book_uid, section_start, '
    'section_end, anchor_type, segments_json, text, color_id, color_hex, '
    "status, search_text, created_at, updated_at) VALUES (?, 'בראשית', ?, 0, "
    "0, 'text-range-v1', ?, 'ברא', 'yellow', '#F1E784', 'active', 'ברא', 1, 1)",
    [
      id,
      uid,
      jsonEncode([segment]),
    ],
  );
}

void main() {
  group('book source', () {
    test('the uid tells the source of stable and PDF keys only', () {
      expect(markerBookSourceOfUid('id:1'), 'o');
      expect(markerBookSourceOfUid('uid:1|version:וילנא'), 'u');
      expect(markerBookSourceOfUid('db:lib-a:3'), 'd:lib-a');
      expect(markerBookSourceOfUid('ext:hb:5'), markerExternalBookSource);
      expect(markerBookSourceOfUid('doc:u|v2:library:a.pdf'), 'u');
      expect(markerBookSourceOfUid('d:lib-a|%2Ftmp%2Fa.pdf'), 'd:lib-a');
      expect(markerBookSourceOfUid('בראשית|תורה|txt|/a.txt'), isNull);
      expect(markerBookSourceOfUid(null), isNull);
    });

    test('a book gives the same source as its uid', () {
      final user = TextBook(title: 'בראשית', source: BookSource.user);
      expect(markerBookSourceOf(user), 'u');
      expect(markerBookSourceOf(user.copyWith(id: 4)), 'u');
      expect(
        markerBookSourceOf(
          TextBook(title: 'בראשית', source: BookSource.attached('lib-a')),
        ),
        'd:lib-a',
      );
      expect(
        markerBookSourceOf(
          ExternalLibraryBook(
            title: 'בראשית',
            id: 3,
            link: 'https://example.invalid',
            externalLibraryId: 'hb:3',
          ),
        ),
        markerExternalBookSource,
      );
      expect(markerBookSourceOf(TextBook(title: 'בראשית')), 'o');
    });

    test('different sources make another book even without stable uids', () {
      const unstable = 'בראשית|תורה|txt|/a.txt';
      expect(markerOtherBook(unstable, unstable), isFalse);
      expect(markerOtherBook(null, 'uid:3', markSource: 'o'), isTrue);
      expect(markerOtherBook(unstable, 'uid:3', markSource: 'o'), isTrue);
      expect(markerOtherBook(unstable, 'id:3', markSource: 'o'), isFalse);
      expect(
        markerOtherBook(unstable, unstable, markSource: 'o', bookSource: 'u'),
        isTrue,
      );
      expect(markerOtherBook('ext:hb:5', 'id:5'), isTrue);
      // מקור לא ידוע: הכותרת מכריעה כמו קודם.
      expect(markerOtherBook(null, 'uid:3'), isFalse);
      expect(markerOtherBook(unstable, 'uid:3'), isFalse);
    });

    test('the book index finds a same-titled book only in the source', () {
      final official = TextBook(title: 'בראשית', filePath: '/lib/a.txt');
      final user = TextBook(
        title: 'בראשית',
        filePath: '/user/a.txt',
        source: BookSource.user,
      );
      final attached = TextBook(
        title: 'בראשית',
        filePath: '/db/a.txt',
        source: BookSource.attached('lib-a'),
      );
      final index = MarkerBookIndex([official, user, attached]);
      expect(index.find('בראשית', null, bookSource: 'u'), same(user));
      expect(index.find('בראשית', null, bookSource: 'd:lib-a'), same(attached));
      expect(
        index.find('בראשית', 'stale|path', bookSource: 'o'),
        same(official),
      );
      expect(index.find('בראשית', null, bookSource: 'd:other'), isNull);
      expect(index.find('בראשית', null), same(official));

      // המקור של הסימון גובר על מה שהמזהה מעיד.
      final personal = MarkerHighlight.fromJson(
        highlightFor('a', [
          segmentFor(0, _line, 'ברא'),
        ], uid: '/user/a.txt').toJson()..['bookSource'] = 'u',
      );
      expect(
        index.find(
          personal.bookTitle,
          personal.bookUid,
          bookSource: personal.bookSource,
        ),
        same(user),
      );
    });
  });

  group('schema 2 → 3', () {
    test('adds the source and fills it from the uid where it can', () async {
      final raw = sqlite3.openInMemory();
      addTearDown(raw.close);
      _createVersion2(raw);
      for (final (id, uid) in [
        ('official', 'id:1'),
        ('user', 'uid:2|version:וילנא'),
        ('attached', 'db:lib-a:3'),
        ('external', 'ext:hb:5'),
        ('pdf', 'doc:u|v2:library:a.pdf'),
        ('path', 'בראשית|תורה|txt|/a.txt'),
        ('title', null),
      ]) {
        _insertVersion2(raw, id, uid);
      }

      final db = MarkerDatabase.withDatabase(raw);
      expect(
        raw.select('PRAGMA user_version').first.values.first,
        MarkerDatabase.schemaVersion,
      );
      final repository = MarkerRepository(
        database: db,
        changes: MarkerChanges(),
      );
      final sources = {
        for (final mark in await repository.all()) mark.id: mark.bookSource,
      };
      expect(sources, {
        'official': 'o',
        'user': 'u',
        'attached': 'd:lib-a',
        'external': markerExternalBookSource,
        'pdf': 'u',
        'path': null,
        'title': null,
      });
    });

    test('a database that already has the column is migrated again safely', () {
      final raw = sqlite3.openInMemory();
      addTearDown(raw.close);
      _createVersion2(raw);
      raw.execute('ALTER TABLE marker_highlights ADD COLUMN book_source TEXT');
      _insertVersion2(raw, 'a', 'uid:2');

      MarkerDatabase.withDatabase(raw);
      MarkerDatabase.withDatabase(raw);
      expect(
        raw.select('PRAGMA user_version').first.values.first,
        MarkerDatabase.schemaVersion,
      );
      expect(
        raw.select('SELECT book_source FROM marker_highlights').single.values,
        ['u'],
      );
    });

    test('a newer schema is still left untouched and read-only', () async {
      final raw = sqlite3.openInMemory();
      addTearDown(raw.close);
      _createVersion2(raw);
      raw.execute('PRAGMA user_version = 9');
      final repository = MarkerRepository(
        database: MarkerDatabase.withDatabase(raw),
        changes: MarkerChanges(),
      );
      expect(
        raw
            .select('PRAGMA table_info(marker_highlights)')
            .map((row) => row['name']),
        isNot(contains('book_source')),
      );
      await expectLater(
        repository.create(
          draftFor([segmentFor(0, _line, 'ברא')]),
          colorOf('yellow'),
        ),
        throwsA(isA<MarkerNewerSchemaException>()),
      );
    });
  });

  group('same title, other source', () {
    late MarkerDatabase db;
    late MarkerRepository repository;

    MarkerRepository repositoryOn(MarkerDatabase db) => MarkerRepository(
      database: db,
      changes: MarkerChanges(),
      resolveBookUid: (_) async => null,
    );

    setUp(() {
      db = MarkerDatabase.withDatabase(sqlite3.openInMemory());
      repository = repositoryOn(db);
    });
    tearDown(() => db.close());

    MarkerDraft draftIn(Book book, {String? uid}) => MarkerDraft(
      bookTitle: book.title,
      bookUid: uid,
      segments: [segmentFor(0, _line, 'אלהים')],
      text: 'אלהים',
      book: book,
    );

    test('marks without a stable uid never mix between sources', () async {
      final official = TextBook(title: 'בראשית', filePath: '/lib/a.txt');
      final user = TextBook(
        title: 'בראשית',
        filePath: '/user/a.txt',
        source: BookSource.user,
      );
      // מפרש בלי id נשמר לפי הכותרת בלבד; המקור נשמר בכל זאת.
      final first = await repository.create(
        draftIn(official),
        colorOf('yellow'),
      );
      final second = await repository.create(draftIn(user), colorOf('green'));
      expect(first.highlight.bookSource, 'o');
      expect(second.outcome, MarkerCreateOutcome.created);
      expect(second.highlight.bookSource, 'u');
      expect((await repository.get(first.highlight.id))!.colorId, 'yellow');

      Future<Set<String>> idsFor(String uid) async => {
        for (final mark in await repository.loadBook(
          bookTitle: 'בראשית',
          bookUid: uid,
        ))
          mark.id,
      };
      expect(await idsFor('id:7'), {first.highlight.id});
      expect(await idsFor('uid:7'), {second.highlight.id});
    });

    test('a path uid of one source is not another source\'s book', () async {
      final official = TextBook(title: 'בראשית', filePath: '/lib/a.txt');
      final mark = await repository.create(
        draftIn(official, uid: BookIdentity.keyOf(official)),
        colorOf('yellow'),
      );
      expect(
        await repository.loadBook(bookTitle: 'בראשית', bookUid: 'uid:3'),
        isEmpty,
      );
      // הספרייה עברה מקום וקיבלה id: אותו ספר רשמי.
      expect(
        (await repository.loadBook(
          bookTitle: 'בראשית',
          bookUid: 'id:3',
        )).single.id,
        mark.highlight.id,
      );
    });

    test('the backup keeps the source', () async {
      final user = TextBook(title: 'בראשית', source: BookSource.user);
      final saved = (await repository.create(
        draftIn(user),
        colorOf('yellow'),
      )).highlight;
      final section = await repository.backupSection({'format': 'x'});
      final rows = (section['highlights']! as List)
          .cast<Map<String, dynamic>>();
      expect(rows.single['bookSource'], 'u');

      final restoredDb = MarkerDatabase.withDatabase(sqlite3.openInMemory());
      addTearDown(restoredDb.close);
      final restored = repositoryOn(restoredDb);
      await restored.restoreBackup([
        for (final row in rows) MarkerHighlight.fromJson(row),
      ], keepNewerLocal: false);
      final back = await restored.get(saved.id);
      expect(back!.bookSource, 'u');
      expect(back, saved);
    });

    test('an old backup without a source takes it from the uid', () {
      final json = highlightFor('a', [
        segmentFor(0, _line, 'ברא'),
      ], uid: 'db:lib-a:3').toJson()..remove('bookSource');
      expect(MarkerHighlight.fromJson(json).bookSource, 'd:lib-a');
      json['bookSource'] = 'not a source';
      expect(MarkerHighlight.fromJson(json).bookSource, 'd:lib-a');
    });
  });

  group('a reader book opened without an id', () {
    late MarkerDatabase db;

    setUp(() => db = MarkerDatabase.withDatabase(sqlite3.openInMemory()));
    tearDown(() => db.close());

    MarkerDraft draftIn(TextBook book) => MarkerDraft(
      bookTitle: book.title,
      bookUid: markerBookUidOf(book),
      segments: [segmentFor(0, _line, 'אלהים')],
      text: 'אלהים',
      book: book,
    );

    test('saves under the id the catalog resolves', () async {
      final requested = <TextBook>[];
      final repository = MarkerRepository(
        database: db,
        changes: MarkerChanges(),
        resolveBookUid: (book) async {
          requested.add(book);
          return 'id:42';
        },
      );
      final reader = TextBook(title: 'בראשית');
      final saved = await repository.create(draftIn(reader), colorOf('yellow'));
      expect(requested, [same(reader)]);
      expect(saved.highlight.bookUid, 'id:42');
      expect(saved.highlight.bookSource, 'o');

      // אותו טווח שוב מאותו קורא: אותו סימון, לא כפילות.
      final again = await repository.create(draftIn(reader), colorOf('green'));
      expect(again.outcome, MarkerCreateOutcome.recolored);
      expect(again.highlight.id, saved.highlight.id);
    });

    test('a selection in the reader is saved under the catalog id', () async {
      final repository = MarkerRepository(
        database: db,
        changes: MarkerChanges(),
        resolveBookUid: (_) async => 'id:42',
      );
      final reader = TextBook(title: 'בראשית', filePath: '/lib/a.txt');
      final draft = markerDraftFromSelection(
        state: TextBookLoaded.initial(
          book: reader,
          index: 0,
          showLeftPane: false,
          splitView: false,
        ).copyWith(content: const [_line], visibleIndices: const [0]),
        lines: const [_line],
        paragraphIndex: 0,
        selectedText: 'אלהים',
        anchor: (
          lineStart: 0,
          lineEnd: 0,
          startColumn: 11,
          pointerColumn: null,
        ),
        settings: const RenderSettings(formatParentheses: false),
      )!;
      expect(draft.bookUid, BookIdentity.keyOf(reader));
      final saved = await repository.create(draft, colorOf('yellow'));
      expect(saved.highlight.bookUid, 'id:42');
      expect(saved.highlight.bookSource, 'o');
    });

    test(
      'a book with an id or without a catalog match is not resolved',
      () async {
        var asked = 0;
        final repository = MarkerRepository(
          database: db,
          changes: MarkerChanges(),
          resolveBookUid: (_) async {
            asked++;
            return null;
          },
        );
        final withId = await repository.create(
          draftIn(TextBook(title: 'שמות', id: 5)),
          colorOf('yellow'),
        );
        expect(withId.highlight.bookUid, 'id:5');
        expect(asked, 0);

        final reader = TextBook(title: 'בראשית', filePath: '/lib/a.txt');
        final unresolved = await repository.create(
          draftIn(reader),
          colorOf('yellow'),
        );
        expect(asked, 1);
        expect(unresolved.highlight.bookUid, BookIdentity.keyOf(reader));
      },
    );

    group('with the reader resolver of dev', () {
      late DataRepository data;

      setUp(() async {
        TestWidgetsFlutterBinding.ensureInitialized();
        await Settings.init(cacheProvider: MemoryCacheProvider());
        data = DataRepository.instance..invalidateLibraryCache();
      });
      tearDown(() => data.invalidateLibraryCache());

      Future<void> catalog(List<Book> books) async {
        final library = Library(categories: [])..books = books;
        data.library = Future.value(library);
        await data.library;
      }

      test(
        'the reader uid of plugins is the one marks are saved under',
        () async {
          await catalog([
            TextBook(title: 'בראשית', id: 42, source: BookSource.official),
            TextBook(title: 'בראשית', id: 42, source: BookSource.user),
          ]);
          final repository = MarkerRepository(
            database: db,
            changes: MarkerChanges(),
          );
          final reader = TextBook(
            title: 'בראשית',
            source: BookSource.user,
            versionTitle: 'וילנא',
          );
          final saved = await repository.create(
            draftIn(reader),
            colorOf('yellow'),
          );
          expect(saved.highlight.bookUid, 'uid:42|version:וילנא');
          expect(saved.highlight.bookSource, 'u');
          expect(
            await markerResolvedBookUidOf(reader),
            saved.highlight.bookUid,
          );
          expect(
            await markerResolvedBookUidOf(TextBook(title: 'שמות')),
            isNull,
          );
        },
      );
    });
  });
}
