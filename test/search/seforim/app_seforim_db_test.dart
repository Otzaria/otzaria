// Searches that read thousands of lines from seforim.db: grouping every hit by
// its section, and a `/regex/` that checks the lines themselves.
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/seforim/app_seforim_db.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria_search/note_layout.dart' show LineNote;

import '../../support/search_engine_test_init.dart';
import '../../support/small_seforim_library.dart';

const _books = 3, _lines = 900, _sectionLines = 30, _tocLines = 10;

/// Every line has the word "חכמה"; one in ten says so before "ובינה", and
/// one in fifty has a footnote. A section (heading) has several entries in the
/// table of contents.
void _fill(SmallSeforimLibrary library) => library.edit((db) {
  db.execute('''
CREATE TABLE line_note (lineId INTEGER NOT NULL, noteIndex INTEGER NOT NULL,
  charPos INTEGER NOT NULL, hasMarker INTEGER NOT NULL, body TEXT NOT NULL,
  PRIMARY KEY (lineId, noteIndex)) WITHOUT ROWID;
CREATE TABLE tocText (id INTEGER PRIMARY KEY NOT NULL, text TEXT NOT NULL);
CREATE TABLE tocEntry (id INTEGER PRIMARY KEY NOT NULL, bookId INTEGER NOT NULL,
  parentId INTEGER, textId INTEGER NOT NULL, level INTEGER NOT NULL,
  lineId INTEGER, isLastChild INTEGER NOT NULL DEFAULT 0,
  hasChildren INTEGER NOT NULL DEFAULT 0);
CREATE TABLE line_toc (lineId INTEGER PRIMARY KEY, tocEntryId INTEGER NOT NULL);
''');
  for (var book = 1; book <= _books; book++) {
    SmallSeforimLibrary.writeBook(db, book, [
      for (var i = 0; i < _lines; i++)
        i % _sectionLines == 0
            ? '<h2>חכמה $i ובינה</h2>'
            : i % 10 == 0
            ? 'חכמה $i ובינה'
            : 'חכמה בשורה $i',
    ]);
    for (var i = 0; i < _lines; i++) {
      final section = book * 100 + i ~/ _tocLines;
      if (i % _tocLines == 0) {
        db
          ..execute('INSERT INTO tocText VALUES (?, ?)', [
            section,
            'סי $section',
          ])
          ..execute(
            'INSERT INTO tocEntry (id, bookId, textId, level) '
            'VALUES (?, ?, ?, 1)',
            [section, book, section],
          );
      }
      final line = SmallSeforimLibrary.lineId(book, i);
      db.execute('INSERT INTO line_toc VALUES (?, ?)', [line, section]);
      if (i % 50 == 0) {
        db.execute('INSERT INTO line_note VALUES (?, 0, 4, 1, ?)', [
          line,
          'הערה $i',
        ]);
      }
    }
  }
});

SearchEngineRequest _request(String query, {ResultGrouping? grouping}) =>
    SearchEngineRequest(
      query: query,
      facets: const ['/'],
      limit: 1000,
      order: ResultsOrder.catalogue,
      searchMode: SearchMode.exact,
      grouping: grouping,
    );

void main() {
  late bool engine;
  late SmallSeforimLibrary library;

  setUpAll(() async {
    engine = await tryInitSearchEngine();
    if (!engine) return;
    library = await SmallSeforimLibrary.create(books: 0);
    _fill(library);
    await library.loadLibrary();
    await library.buildIndex();
  });
  tearDownAll(() async {
    if (engine) await library.dispose();
  });

  test('a read of many lines leaves this isolate free', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    final db = await openAppSeforimDataSource();
    final ids = [
      for (var book = 1; book <= _books; book++)
        for (var i = 0; i < _lines; i++) SmallSeforimLibrary.lineId(book, i),
    ];
    final page = ids.sublist(0, 50);

    final many = db.lineTexts(ids);
    expect(many, isA<Future<Object?>>());
    expect(await many, db.sql.lineTexts(ids));
    // what the engine asks for at once
    expect(
      await (db.lineTexts(ids.sublist(0, 1024)) as Future),
      hasLength(1024),
    );
    expect(db.lineTexts(page), db.sql.lineTexts(page));
    final notes = db.lineNoteRows(ids);
    expect(notes, isA<Future<Object?>>());
    Map<int, List<String>> bodies(Map<int, List<LineNote>> notes) => {
      for (final e in notes.entries) e.key: [for (final n in e.value) n.body],
    };
    expect(bodies(await notes), bodies(db.sql.lineNoteRows(ids)));
    expect(bodies(await notes), hasLength(_books * _lines ~/ 50));
  });

  test('seforim.db is free for a write once its reads ended', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    final db = await openAppSeforimDataSource();
    final ids = [
      for (var i = 0; i < _lines; i++) SmallSeforimLibrary.lineId(1, i),
    ];
    final running = db.lineTexts(ids);
    db.close();
    expect(await running, hasLength(_lines));
    await expectLater(db.lineTexts(ids), throwsStateError);

    // a search that goes on while seforim.db is asked for
    final other = await openAppSeforimDataSource();
    addTearDown(other.close);
    final last = other.lineTexts(ids);
    addTearDown(DbReadWorker.resumeAfterExternalWrite);
    final released = DbReadWorker.suspendForExternalWrite();
    await (last as Future).then((_) {}, onError: (_) {});
    await expectLater(
      other.lineTexts(ids),
      throwsA(isA<DbReadWorkerSuspended>()),
    );
    expect(await released, isTrue);
  });

  test('every hit is grouped by its section', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    final operations = await SeforimBackend.instance.operations();
    final page = await operations.searchAndCountExact(
      _request('חכמה', grouping: ResultGrouping.sameSection),
    );
    expect(page.totalCount, _books * _lines);
    expect(page.results, hasLength(_books * _lines ~/ _sectionLines));
    expect(page.results.map((r) => r.mergedCount).toSet(), {_sectionLines});
    expect(page.results[1].reference, 'סי 103');
  });

  test('a regex across words finds every line that has it', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    final operations = await SeforimBackend.instance.operations();
    final found = <SearchResult>[];
    int? total;
    await for (final update in operations.searchUserRegexStream(
      _request(r'/חכמה \d+ ובינה/'),
      chunkSize: 50,
    )) {
      found.addAll(update.results);
      total = update.totalCount ?? total;
    }
    expect(total, _books * _lines ~/ 10);
    expect(
      [for (final r in found) r.id.toInt()],
      [
        for (var book = 1; book <= _books; book++)
          for (var i = 0; i < _lines; i += 10)
            SmallSeforimLibrary.lineId(book, i),
      ],
    );
  });
}
