// The seforim backend's seforim.db access on the app's own connection
// (SqliteDataProvider); see app_sql_connection.dart for the shared pieces.
import 'dart:async';

import 'package:collection/collection.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria_search/seforim_db.dart';

import 'app_sql_connection.dart';
import 'seforim_line_readers.dart';

export 'app_sql_connection.dart';

/// The data source for searches on this isolate: the app's OWN seforim.db
/// connection (SqliteDataProvider), never a second one. The library must be
/// closed before the app closes that connection (SeforimBackend hooks the
/// provider's close / reopen).
Future<AppSeforimDb> openAppSeforimDataSource() async {
  // never (re)opens seforim.db itself: the app opens it (and keeps it
  // closed during an external write; then this fails and a later search
  // retries)
  if (SqliteDataProvider.instance.repository == null &&
      !SqliteDataProvider.instance.libraryReplacing) {
    await SqliteDataProvider.instance.initialize();
  }
  final myDb = SqliteDataProvider.instance.repository?.database;
  if (myDb == null) throw StateError('seforim.db is not open');
  final db = await myDb.database;
  return AppSeforimDb(myDb.path, (_) => AppSqlConnection(db, owned: false));
}

/// seforim.db without the notes as books of their own: the index holds them
/// with their lines, and asking for them would read every note of the library.
class _LinesDb extends SeforimSqlDb {
  _LinesDb(super.path, super.opener);

  @override
  Set<int> booksWithNotes() => const {};
}

/// seforim.db as the results show it: a line's reference is its heading path
/// (the app's table of contents), not the line's own `heRef`. A read of many
/// lines (every hit of a grouped search, the lines a `/regex/` checks) goes to
/// [SeforimLineReaders].
class AppSeforimDb implements SeforimDataSource, LineNotesSource {
  AppSeforimDb(String path, SeforimSqlOpener opener)
    : sql = _LinesDb(path, opener);

  /// The same database, every read on the calling isolate.
  final SeforimSqlDb sql;

  String get path => sql.path;

  /// What one frame has time for.
  static const _linesHere = 100;

  late final _readers = SeforimLineReaders(path);

  @override
  FutureOr<Map<int, String>> lineTexts(Iterable<int> ids) {
    final list = ids.toList();
    return list.length <= _linesHere
        ? sql.lineTexts(list)
        : _readers.texts(list);
  }

  @override
  FutureOr<Map<int, List<LineNote>>> lineNoteRows(Iterable<int> lineIds) {
    final list = lineIds.toList();
    return list.length <= _linesHere
        ? sql.lineNoteRows(list)
        : _readers.notes(list);
  }

  @override
  FutureOr<Map<int, int>> sectionsOf(Iterable<int> ids) {
    final list = ids.toList();
    return list.length <= _linesHere
        ? sql.sectionsOf(list)
        : _readers.sections(list);
  }

  /// Heading path by TOC entry; a few hundred entries serve a results page.
  final _headings = <int, String>{};
  static const _maxHeadings = 50000;

  @override
  Map<int, String> heRefs(Iterable<int> ids) {
    int source(int id) => isVirtualId(id) ? noteSourceOf(id)!.sourceLineId : id;
    final list = ids.toList();
    final entries = sql.sectionsOf({for (final id in list) source(id)});
    _loadHeadings(entries.values.toSet());
    return {
      for (final id in list) id: _headings[entries[source(id)]] ?? '',
    };
  }

  /// A result shows, copies and exports its own line: no neighbour lines.
  @override
  Map<int, SnippetText> snippetTexts(
    Iterable<int> lineIds,
    Iterable<int> shortLineIds,
  ) => sql.snippetTexts(lineIds, const []);

  void _loadHeadings(Set<int> entries) {
    if (_headings.length > _maxHeadings) _headings.clear();
    final own = <int, ({int? parent, String text})>{};
    var missing = {
      for (final e in entries)
        if (!_headings.containsKey(e)) e,
    };
    while (missing.isNotEmpty) {
      final parents = <int>{};
      for (final chunk in missing.slices(900)) {
        final rows = sql.connection.select(
          'SELECT e.id, e.parentId, t.text FROM tocEntry e '
          'JOIN tocText t ON t.id = e.textId '
          'WHERE e.id IN (${List.filled(chunk.length, '?').join(',')})',
          chunk,
        );
        for (final row in rows) {
          final parent = row[1] as int?;
          own[row[0] as int] = (parent: parent, text: row[2] as String);
          if (parent != null) parents.add(parent);
        }
      }
      missing = {
        for (final e in parents)
          if (!_headings.containsKey(e) && !own.containsKey(e)) e,
      };
    }
    for (final e in entries) {
      if (_headings.containsKey(e)) continue;
      final path = <String>[];
      for (int? at = e; at != null; at = own[at]?.parent) {
        if (_headings[at] case final known?) {
          path.add(known);
          break;
        }
        if (own[at]?.text case final text?) path.add(text);
      }
      _headings[e] = path.reversed.join(', ');
    }
  }

  int? firstLineId(int bookId) =>
      sql.connection
              .select(
                'SELECT id FROM line WHERE bookId = ? '
                'ORDER BY lineIndex LIMIT 1',
                [bookId],
              )
              .firstOrNull
              ?.first
          as int?;

  Set<int> baseBooks() => sql.baseBooks();

  @override
  Map<int, LineLocation> lineLocations(Iterable<int> ids) =>
      sql.lineLocations(ids);
  @override
  Map<int, String> bookTitles() => sql.bookTitles();
  @override
  List<int> catalogBookOrder() => sql.catalogBookOrder();
  @override
  int bookLineCount(int bookId) => sql.bookLineCount(bookId);
  @override
  Map<int, int> bookLineCounts() => sql.bookLineCounts();
  @override
  Iterable<DbLine> bookLines(int bookId) => sql.bookLines(bookId);
  @override
  bool get hasNotes => sql.hasNotes;
  @override
  void checkNoteIds() => sql.checkNoteIds();
  @override
  String fingerprint() => sql.fingerprint();
  @override
  Map<int, int>? bookContentHashes() => sql.bookContentHashes();
  @override
  void close() {
    _readers.close();
    sql.close();
  }
}
