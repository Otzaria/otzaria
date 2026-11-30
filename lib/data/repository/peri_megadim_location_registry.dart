import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/migration/database/db_capabilities.dart';
import 'package:otzaria/models/books.dart';

const periMegadimSplitMetadataKey = 'otzaria.book_split.peri_megadim_oc.v1';
const periMegadimRecoveryKey = 'periMegadimSplitRecovery';
const periMegadimOriginalTitle = 'פרי מגדים על אורח חיים';
const periMegadimMishbezotTitle = 'פרי מגדים משבצות זהב על אורח חיים';
const periMegadimEshelTitle = 'פרי מגדים אשל אברהם על אורח חיים';

/// A catalog-bound migration for the reviewed Peri Megadim split only.
///
/// The official provider installs this before publishing its repository and clears
/// it when closing that repository. No lookup, I/O or guessed boundary occurs while
/// decoding a saved tab, bookmark or history record.
class PeriMegadimLocationRegistry {
  const PeriMegadimLocationRegistry.empty() : _split = null, _legacy = null;
  const PeriMegadimLocationRegistry._(this._split, this._legacy);

  static PeriMegadimLocationRegistry current =
      const PeriMegadimLocationRegistry.empty();

  final _SplitMap? _split;
  final _CatalogBook? _legacy;

  /// Reads IDs for this one work, never the text or all books in the library.
  /// Invalid split metadata fails before a repository with wrong locations opens.
  factory PeriMegadimLocationRegistry.fromDatabase(Database database) {
    final capabilities = DbCapabilities.probe(database);
    bool hasColumns(String table, List<String> columns) =>
        columns.every((column) => capabilities.hasColumn(table, column));
    final advertisesSplit =
        capabilities.hasColumn('schema_meta', 'key') &&
        database.select('SELECT 1 FROM schema_meta WHERE key=?', [
          periMegadimSplitMetadataKey,
        ]).isNotEmpty;
    final supportsIdentity =
        hasColumns('book', [
          'id',
          'title',
          'categoryId',
          'totalLines',
          'heRef',
          'sourceId',
        ]) &&
        hasColumns('source', ['id', 'name']) &&
        hasColumns('line', ['id', 'bookId', 'lineIndex']) &&
        (!capabilities.has('book_version') ||
            hasColumns('book_version', ['bookId', 'versionTitle']));
    if (!supportsIdentity ||
        (advertisesSplit && !capabilities.hasColumn('schema_meta', 'value'))) {
      if (advertisesSplit) {
        throw const FormatException('Book split schema is incomplete');
      }
      return const PeriMegadimLocationRegistry.empty();
    }
    final metadata = advertisesSplit
        ? database.select('SELECT value FROM schema_meta WHERE key=?', [
            periMegadimSplitMetadataKey,
          ])
        : null;
    if (metadata == null || metadata.isEmpty) {
      final originals = database.select(
        'SELECT b.id FROM book b JOIN source s ON s.id=b.sourceId '
        'WHERE s.name=\'Sefaria\' AND b.title=? AND b.heRef=?',
        [periMegadimOriginalTitle, periMegadimOriginalTitle],
      );
      if (originals.length != 1) {
        return const PeriMegadimLocationRegistry.empty();
      }
      return PeriMegadimLocationRegistry._(
        null,
        _CatalogBook.read(
          database,
          originals.single['id'] as int,
          capabilities,
        ),
      );
    }
    if (metadata.length != 1) {
      throw const FormatException('Ambiguous book split');
    }
    final split = _SplitMap.parse(
      jsonDecode(metadata.single['value'] as String),
    );
    final allIds = <int>[];
    for (final part in split.parts) {
      final book = _CatalogBook.read(database, part.id, capabilities);
      if (book.title != part.title ||
          book.count != part.count ||
          book.lineIdsHash != part.lineIdsHash ||
          book.reference !=
              (part.start == 0
                  ? periMegadimOriginalTitle
                  : '$periMegadimOriginalTitle, אשל אברהם')) {
        throw const FormatException('Book split does not match its catalog');
      }
      part.catalog = book;
      allIds.addAll(book.lineIds);
    }
    if (_idsHash(allIds) != split.sourceLineIdsHash) {
      throw const FormatException('Book split lost its original line identity');
    }
    return PeriMegadimLocationRegistry._(split, null);
  }

  /// Returns [state] unchanged when this exact official source is not eligible.
  /// Other fields (including user labels, edition and history slot) are untouched.
  Map<String, dynamic> normalize(
    Map<String, dynamic> state, {
    required String indexKey,
  }) {
    if (state['isSearch'] == true) return state;
    final rawBook = _map(state['book']);
    if (rawBook == null || rawBook['type'] != 'TextBook') return state;
    final book = TextBook.fromJson(rawBook);
    if (!book.isOfficialLibraryBook || (book.filePath?.isNotEmpty ?? false)) {
      return state;
    }
    final rawAnchor = _map(state['readingAnchor']);
    final index = rawAnchor?['line'] ?? state[indexKey];
    if (index is! int || index < 0) return state;
    final split = _split;
    if (split != null &&
        book.id == split.sourceId &&
        book.title == periMegadimOriginalTitle) {
      final part = split.parts.firstWhereOrNull((part) => part.contains(index));
      if (part == null || !part.catalog!.supportsVersion(book.versionTitle)) {
        return state;
      }
      final before = _location(state, indexKey);
      final projected = _project(
        state,
        indexKey,
        part.catalog!,
        from: part.start,
        count: part.count,
        delta: -part.start,
      );
      final previous = _map(state[periMegadimRecoveryKey]);
      projected[periMegadimRecoveryKey] = {
        'version': 1,
        'map': split.json,
        // Keep the first before-image even after split -> rollback -> split.
        'original':
            previous?['version'] == 1 &&
                const DeepCollectionEquality().equals(
                  previous?['map'],
                  split.json,
                )
            ? previous!['original']
            : before,
        'before': before,
        'after': _location(projected, indexKey),
      };
      return projected;
    }

    final legacy = _legacy;
    final recovery = _map(state[periMegadimRecoveryKey]);
    if (legacy == null || recovery?['version'] != 1) return state;
    _SplitMap saved;
    try {
      saved = _SplitMap.parse(recovery!['map']);
    } on FormatException {
      return state;
    }
    if (saved.sourceId != legacy.id ||
        saved.sourceCount != legacy.count ||
        saved.sourceLineIdsHash != legacy.lineIdsHash ||
        !legacy.supportsVersion(book.versionTitle)) {
      return state;
    }
    final part = saved.parts.firstWhereOrNull(
      (part) => part.id == book.id && part.title == book.title,
    );
    if (part == null || index >= part.count) return state;
    final restored = _project(
      state,
      indexKey,
      legacy,
      from: 0,
      count: part.count,
      delta: part.start,
    );
    // A newer position/history is lifted back to original coordinates. Only an
    // unchanged after-image can restore the old cross-part navigation stacks.
    if (const DeepCollectionEquality().equals(
      _location(state, indexKey),
      recovery['after'],
    )) {
      final before = _map(recovery['before']);
      if (before != null) {
        for (final key in _locationKeys) {
          if (key == 'book') continue;
          final target = key == 'index' ? indexKey : key;
          if (before.containsKey(key)) {
            restored[target] = before[key];
          } else {
            restored.remove(target);
          }
        }
      }
    }
    // Even after navigation, the original cross-book anchors remain recoverable.
    restored[periMegadimRecoveryKey] = recovery;
    return restored;
  }

  bool needsRefresh(Map<String, dynamic> state) =>
      !identical(normalize(state, indexKey: 'initalIndex'), state);
}

const _locationKeys = [
  'book',
  'index',
  'readingAnchor',
  'navigationHistory',
  'highlightRange',
  'permanentHighlightLine',
  'initialSearchResultLines',
  'pinpointHighlight',
  'pinpointHighlightSectionIndex',
  'linkSelectedLine',
];

Map<String, dynamic> _location(Map<String, dynamic> state, String indexKey) {
  final location = _copy({
    for (final key in _locationKeys)
      key: state[key == 'index' ? indexKey : key],
  });
  final history = _map(location['navigationHistory']);
  if (history != null &&
      (history['back'] is! List || (history['back'] as List).isEmpty) &&
      (history['forward'] is! List || (history['forward'] as List).isEmpty)) {
    location['navigationHistory'] = null;
  }
  return location;
}

Map<String, dynamic> _project(
  Map<String, dynamic> state,
  String indexKey,
  _CatalogBook destination, {
  required int from,
  required int count,
  required int delta,
}) {
  int? line(Object? value) =>
      value is int && value >= from && value < from + count
      ? value + delta
      : null;
  Map<String, dynamic>? anchor(Object? value) {
    final map = _map(value);
    final target = line(map?['line']);
    return map == null || target == null ? null : {...map, 'line': target};
  }

  final result = Map<String, dynamic>.of(state);
  result['book'] = {
    ..._map(state['book'])!,
    'id': destination.id,
    'title': destination.title,
    'categoryId': destination.categoryId,
  };
  result[indexKey] =
      line(_map(state['readingAnchor'])?['line']) ?? line(state[indexKey]);
  if (state.containsKey('readingAnchor')) {
    result['readingAnchor'] = anchor(state['readingAnchor']);
  }
  for (final key in [
    'permanentHighlightLine',
    'pinpointHighlightSectionIndex',
    'linkSelectedLine',
  ]) {
    if (state.containsKey(key)) result[key] = line(state[key]);
  }
  if (state['pinpointHighlightSectionIndex'] != null &&
      result['pinpointHighlightSectionIndex'] == null) {
    result['pinpointHighlight'] = null;
  }
  final range = _map(state['highlightRange']);
  if (range != null) {
    final start = line(range['startLine']);
    final end = line(range['endLine']);
    result['highlightRange'] = start == null || end == null
        ? null
        : {
            ...range,
            'startLine': start,
            'endLine': end,
          };
  }
  final matches = state['initialSearchResultLines'];
  if (matches is List) {
    result['initialSearchResultLines'] = [
      for (final value in matches) ?line(value),
    ];
  }
  final history = _map(state['navigationHistory']);
  if (history != null) {
    result['navigationHistory'] = {
      for (final key in ['back', 'forward'])
        key: [
          if (history[key] is List)
            for (final value in history[key] as List) ?anchor(value),
        ],
      'at': ?anchor(history['at']),
    };
  }
  return result;
}

class _CatalogBook {
  _CatalogBook(
    this.id,
    this.title,
    this.categoryId,
    this.count,
    this.reference,
    this.lineIds,
    this.versions,
  ) : lineIdsHash = _idsHash(lineIds);
  final int id;
  final String title;
  final int? categoryId;
  final int count;
  final String reference;
  final List<int> lineIds;
  final String lineIdsHash;
  final Set<String> versions;
  bool supportsVersion(String? title) =>
      title == null || versions.contains(title);

  factory _CatalogBook.read(
    Database db,
    int id,
    DbCapabilities capabilities,
  ) {
    final rows = db.select(
      'SELECT b.title,b.categoryId,b.totalLines,b.heRef FROM book b '
      'JOIN source s ON s.id=b.sourceId WHERE b.id=? AND s.name=\'Sefaria\'',
      [id],
    );
    if (rows.length != 1) throw const FormatException('Missing split source');
    final row = rows.single;
    final lines = db.select(
      'SELECT id,lineIndex FROM line WHERE bookId=? ORDER BY lineIndex',
      [id],
    );
    if (lines.isEmpty || lines.length != row['totalLines']) {
      throw const FormatException('Invalid split line count');
    }
    for (var index = 0; index < lines.length; index++) {
      if (lines[index]['lineIndex'] != index) {
        throw const FormatException('Invalid split line order');
      }
    }
    final hasVersions = capabilities.has('book_version');
    return _CatalogBook(
      id,
      row['title'] as String,
      row['categoryId'] as int?,
      lines.length,
      row['heRef'] as String,
      [for (final line in lines) line['id'] as int],
      {
        if (hasVersions)
          for (final version in db.select(
            'SELECT versionTitle FROM book_version WHERE bookId=?',
            [id],
          ))
            version['versionTitle'] as String,
      },
    );
  }
}

class _Part {
  _Part(this.id, this.title, this.start, this.count, this.lineIdsHash);
  final int id;
  final String title;
  final int start;
  final int count;
  final String lineIdsHash;
  _CatalogBook? catalog;
  bool contains(int index) => index >= start && index < start + count;
}

class _SplitMap {
  _SplitMap(
    this.json,
    this.sourceId,
    this.sourceCount,
    this.sourceLineIdsHash,
    this.parts,
  );
  final Map<String, dynamic> json;
  final int sourceId;
  final int sourceCount;
  final String sourceLineIdsHash;
  final List<_Part> parts;

  factory _SplitMap.parse(Object? raw) {
    final json = _map(raw);
    if (json == null ||
        json['version'] != 1 ||
        json['source'] != 'Sefaria' ||
        json['sourceTitle'] != periMegadimOriginalTitle ||
        json['sourceBookId'] is! int ||
        json['sourceLineCount'] is! int ||
        !_validHash(json['sourceLineIdsSha256']) ||
        json['parts'] is! List ||
        (json['parts'] as List).length != 2) {
      throw const FormatException('Unknown Peri Megadim split metadata');
    }
    final parts = <_Part>[];
    for (final rawPart in json['parts'] as List) {
      final part = _map(rawPart);
      if (part == null ||
          part['bookId'] is! int ||
          part['title'] is! String ||
          part['sourceStart'] is! int ||
          part['lineCount'] is! int ||
          !_validHash(part['lineIdsSha256'])) {
        throw const FormatException('Invalid Peri Megadim split part');
      }
      parts.add(
        _Part(
          part['bookId'],
          part['title'],
          part['sourceStart'],
          part['lineCount'],
          part['lineIdsSha256'],
        ),
      );
    }
    if (parts[0].id != json['sourceBookId'] ||
        parts[1].id == parts[0].id ||
        parts[0].title != periMegadimMishbezotTitle ||
        parts[1].title != periMegadimEshelTitle ||
        parts[0].start != 0 ||
        parts[0].count <= 0 ||
        parts[1].count <= 0 ||
        parts[1].start != parts[0].count ||
        parts[0].count + parts[1].count != json['sourceLineCount']) {
      throw const FormatException('Invalid Peri Megadim split boundary');
    }
    return _SplitMap(
      _copy(json),
      json['sourceBookId'],
      json['sourceLineCount'],
      json['sourceLineIdsSha256'],
      parts,
    );
  }
}

bool _validHash(Object? value) =>
    value is String && RegExp(r'^[0-9a-f]{64}$').hasMatch(value);
String _idsHash(Iterable<int> ids) => sha256
    .convert(
      utf8.encode(
        ids.map((id) => '$id\n').join(),
      ),
    )
    .toString();
Map<String, dynamic>? _map(Object? value) =>
    value is Map && value.keys.every((key) => key is String)
    ? Map<String, dynamic>.from(value)
    : null;
Map<String, dynamic> _copy(Map<String, dynamic> value) =>
    Map<String, dynamic>.from(jsonDecode(jsonEncode(value)) as Map);
