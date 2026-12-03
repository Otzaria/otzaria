// dart run tool/personal_notes_search_benchmark.dart
// Synthetic, already-normalized text only; never opens a user's notes database.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:sqlite3/sqlite3.dart';

const _count = 10000;
const _pageSize = 50;
const _rounds = 25;

String _content(int id) {
  const sentence =
      'הערה בלימוד תורה ובירור הסוגיה מתוך דברי הראשונים והאחרונים ';
  final text = StringBuffer();
  for (var i = 0; i < (id % 20 == 0 ? 200 : 8); i++) {
    text.write(sentence);
  }
  if (id % 97 == 0) text.write(' בירור נדיר בסוגיה ');
  text.write(' סוף ההערה מספר $id');
  return text.toString();
}

double _time(void Function() action) {
  final watch = Stopwatch()..start();
  action();
  return watch.elapsedMicroseconds / 1000;
}

void _insert(Database db, int first, int count) {
  final statement = db.prepare('''
    INSERT INTO personal_notes (id, book_id, content_search, tags, updated_at)
    VALUES (?, ?, ?, ?, ?)
  ''');
  db.execute('BEGIN');
  try {
    for (var id = first; id < first + count; id++) {
      statement.execute([
        id,
        'book-${id % 50}',
        _content(id),
        jsonEncode(['tag-${id % 7}']),
        id,
      ]);
    }
    db.execute('COMMIT');
  } catch (_) {
    db.execute('ROLLBACK');
    rethrow;
  } finally {
    statement.close();
  }
}

({int count, List<int> ids, int snippetCharacters}) _query(
  Database db,
  bool fts,
  String text, {
  String? book,
  String? tag,
  int minUpdated = 0,
  int offset = 0,
}) {
  final predicates = <String>[
    if (fts) 'personal_notes_fts MATCH ?' else 'n.content_search LIKE ?',
    if (book != null) 'n.book_id = ?',
    if (tag != null) 'EXISTS (SELECT 1 FROM json_each(n.tags) WHERE value = ?)',
    'n.updated_at >= ?',
  ];
  final args = <Object?>[
    fts ? '"${text.replaceAll('"', '""')}"' : '%$text%',
    ?book,
    ?tag,
    minUpdated,
  ];
  final from = fts
      ? 'personal_notes n JOIN personal_notes_fts ON n.id = personal_notes_fts.rowid'
      : 'personal_notes n';
  final where = predicates.join(' AND ');
  final total =
      db
              .select('SELECT COUNT(*) FROM $from WHERE $where', args)
              .single
              .values
              .single
          as int;
  final snippet = fts
      ? "snippet(personal_notes_fts, 0, '', '', '…', 32)"
      : 'substr(page.content_search, MAX(1, instr(page.content_search, ?) - 80), 200)';
  final rows = db.select(
    '''
    WITH page AS MATERIALIZED (
      SELECT n.id, n.content_search, n.updated_at FROM $from WHERE $where
      ORDER BY n.updated_at DESC, n.id LIMIT ? OFFSET ?
    )
    SELECT page.id, $snippet AS excerpt FROM page
    ${fts ? 'JOIN personal_notes_fts ON page.id = personal_notes_fts.rowid WHERE personal_notes_fts MATCH ?' : ''}
    ORDER BY page.updated_at DESC, page.id
  ''',
    [...args, _pageSize, offset, fts ? args.first : text],
  );
  return (
    count: total,
    ids: [for (final row in rows) row['id'] as int],
    snippetCharacters: rows.fold<int>(
      0,
      (sum, row) => sum + (row['excerpt'] as String).length,
    ),
  );
}

Map<String, Object?> _measure(Database db, bool fts) {
  final cases = [
    (name: 'common', text: 'תורה', book: null, tag: null, after: 0, offset: 0),
    (
      name: 'rare_phrase',
      text: 'בירור נדיר',
      book: null,
      tag: null,
      after: 0,
      offset: 0,
    ),
    (
      name: 'absent',
      text: 'מילהשאינהבאוסף',
      book: null,
      tag: null,
      after: 0,
      offset: 0,
    ),
    (
      name: 'combined_filters',
      text: 'תורה',
      book: 'book-7',
      tag: 'tag-0',
      after: 4000,
      offset: 0,
    ),
    (
      name: 'later_page',
      text: 'תורה',
      book: null,
      tag: null,
      after: 0,
      offset: 5000,
    ),
  ];
  final result = <String, Object?>{};
  for (final c in cases) {
    ({int count, List<int> ids, int snippetCharacters})? sample;
    void run() {
      sample = _query(
        db,
        fts,
        c.text,
        book: c.book,
        tag: c.tag,
        minUpdated: c.after,
        offset: c.offset,
      );
    }

    final first = _time(run);
    for (var i = 0; i < 3; i++) {
      run();
    }
    final times = [for (var i = 0; i < _rounds; i++) _time(run)]..sort();
    result[c.name] = {
      'firstMs': first,
      'medianMs': times[times.length ~/ 2],
      'p95Ms':
          times[math.min(times.length - 1, (times.length * .95).ceil() - 1)],
      'count': sample!.count,
      'ids': sample!.ids,
      'snippetCharacters': sample!.snippetCharacters,
    };
  }
  return result;
}

void main() {
  final temp = Directory.systemTemp.createTempSync(
    'personal_notes_search_bench_',
  );
  final report = <String, Object?>{
    'capturedAt': DateTime.now().toUtc().toIso8601String(),
    'os': Platform.operatingSystem,
    'dart': Platform.version,
    'sqlite': sqlite3.version.toString(),
    'notes': _count,
    'pageSize': _pageSize,
    'rounds': _rounds,
    'corpusUtf8Bytes': List.generate(
      _count,
      _content,
    ).fold<int>(0, (sum, text) => sum + utf8.encode(text).length),
    'notesAboutMeasurement': [
      'Already-normalized synthetic text; normalization is not measured.',
      'Real temporary SQLite files, WAL, one transaction per import.',
      'Each query includes total count, sorted page and matching excerpts.',
      'Excerpts are evaluated only after materializing the selected page.',
      'LIKE preserves infix matches; unicode61 FTS matches words. These cases deliberately have equal results.',
      'First query has no explicit warm-up, but the imported database is in the OS cache.',
    ],
  };
  try {
    for (final fts in [false, true]) {
      final db = sqlite3.open('${temp.path}/${fts ? 'fts' : 'like'}.db');
      try {
        db.execute('PRAGMA journal_mode = WAL');
        db.execute('''
          CREATE TABLE personal_notes (
            id INTEGER PRIMARY KEY, book_id TEXT NOT NULL,
            content_search TEXT NOT NULL, tags TEXT NOT NULL,
            updated_at INTEGER NOT NULL
          );
          CREATE INDEX book_id ON personal_notes(book_id);
        ''');
        if (fts) {
          db.execute('''
            CREATE VIRTUAL TABLE personal_notes_fts USING fts5(
              content_search, content='personal_notes', content_rowid='id'
            );
            CREATE TRIGGER notes_ai AFTER INSERT ON personal_notes BEGIN
              INSERT INTO personal_notes_fts(rowid, content_search)
              VALUES (new.id, new.content_search);
            END;
            CREATE TRIGGER notes_ad AFTER DELETE ON personal_notes BEGIN
              INSERT INTO personal_notes_fts(personal_notes_fts, rowid, content_search)
              VALUES ('delete', old.id, old.content_search);
            END;
            CREATE TRIGGER notes_au AFTER UPDATE ON personal_notes BEGIN
              INSERT INTO personal_notes_fts(personal_notes_fts, rowid, content_search)
              VALUES ('delete', old.id, old.content_search);
              INSERT INTO personal_notes_fts(rowid, content_search)
              VALUES (new.id, new.content_search);
            END;
          ''');
        }
        final importMs = _time(() => _insert(db, 0, _count));
        final queries = _measure(db, fts);
        // Outside the timed comparison: the current manager accepts substrings.
        // unicode61 is not an interchangeable replacement for that contract.
        final meaningChecks = {
          'wholeWord': _query(db, fts, 'תורה').count,
          'wordPrefixWithoutWildcard': _query(db, fts, 'תור').count,
          'insideWord': _query(db, fts, 'ורה').count,
        };
        final batchMs = _time(() => _insert(db, _count, 1000));
        final updateMs = _time(
          () => db.execute(
            "UPDATE personal_notes SET content_search = content_search || ' תוספת' WHERE id < 1000",
          ),
        );
        final deleteMs = _time(
          () =>
              db.execute('DELETE FROM personal_notes WHERE id >= ?', [_count]),
        );
        db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
        report[fts ? 'fts5' : 'like'] = {
          'import10000Ms': importMs,
          'additionalBatch1000Ms': batchMs,
          'update1000Ms': updateMs,
          'delete1000Ms': deleteMs,
          'databaseBytes': File('${temp.path}/${fts ? 'fts' : 'like'}.db')
              .lengthSync(),
          'queries': queries,
          'meaningChecks': meaningChecks,
        };
      } finally {
        db.close();
      }
    }
    final like = (report['like'] as Map)['queries'] as Map;
    final fts = (report['fts5'] as Map)['queries'] as Map;
    for (final key in like.keys) {
      if (like[key]['count'] != fts[key]['count'] ||
          jsonEncode(like[key]['ids']) != jsonEncode(fts[key]['ids'])) {
        throw StateError('Query result mismatch: $key');
      }
    }
    final likeMeaning = (report['like'] as Map)['meaningChecks'] as Map;
    final ftsMeaning = (report['fts5'] as Map)['meaningChecks'] as Map;
    if (likeMeaning['wholeWord'] != _count ||
        ftsMeaning['wholeWord'] != _count ||
        likeMeaning['insideWord'] != _count ||
        ftsMeaning['insideWord'] != 0) {
      throw StateError('Unexpected substring/tokenization semantics');
    }
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(report));
  } finally {
    temp.deleteSync(recursive: true);
  }
}
