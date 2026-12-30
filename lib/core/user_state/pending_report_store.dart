import 'dart:async';
import 'dart:convert';

import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';

/// רשומה אחת בתור דיווחים.
class PendingReport {
  const PendingReport({
    required this.id,
    required this.kind,
    required this.payload,
    required this.createdAt,
  });

  final int id;
  final String kind;
  final Map<String, dynamic> payload;
  final DateTime createdAt;
}

/// תורי הדיווחים (שגיאות, תוספים) — שורה לכל דיווח.
///
/// הוספה היא `INSERT` ומחיקה היא לפי מזהה, ולכן שני חלונות שמדווחים
/// באותו רגע אינם דורסים זה את זה — בשונה מ"כתוב את כל הרשימה".
class PendingReportStore {
  PendingReportStore({UserStateDatabase? database})
    : _database = database ?? UserStateDatabase.instance;

  static final PendingReportStore instance = PendingReportStore();

  final UserStateDatabase _database;

  UserStateDatabase get database => _database;

  final StreamController<void> _changes = StreamController<void>.broadcast();

  /// אחרי כל כתיבה לתורים ולהיסטוריית הנשלחים, כדי שמונה הדיווחים בהגדרות
  /// יתעדכן גם כשהדיווח נשלח מתוך ספר (issue #8421).
  Stream<void> get changes => _changes.stream;

  static String _kindPredicate(String? additionalKind) =>
      additionalKind == null ? 'kind = ?' : 'kind IN (?, ?)';

  /// שומר תמונת מצב של מפה לפני הכניסה לתור הכתיבה. רשומה שלא משתנה עם
  /// `toJson` מקודדת בחיבור הכתיבה ב-isolate, בלי לקודד מצורפים ב-UI.
  Future<int> add(String kind, Object payload) async {
    final encode = _encodeForWrite(payload);
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = await _database.runInWriteQueue(
      (_) => _database.runOnWriteConnection(_inserter(kind, encode, now)),
    );
    _changes.add(null);
    return id;
  }

  static String Function() _encodeForWrite(Object payload) => payload is Map
      ? _encodedSnapshot(jsonEncode(payload))
      : () => jsonEncode(payload);

  static String Function() _encodedSnapshot(String payload) =>
      () => payload;

  static int Function(Database) _inserter(
    String kind,
    String Function() encode,
    int now,
  ) => (db) {
    db.execute(
      'INSERT INTO pending_reports (kind, payload_json, created_at) '
      'VALUES (?, ?, ?)',
      [kind, encode(), now],
    );
    return db.lastInsertRowId;
  };

  Future<Map<String, dynamic>> addIfAbsent(
    String kind,
    Map<String, dynamic> payload,
  ) async {
    final encoded = jsonEncode(payload);
    final now = DateTime.now().millisecondsSinceEpoch;
    final stored = await _database.runInWriteQueue(
      (_) => _database.runOnWriteConnection(
        _insertIfAbsent(kind, payload['id'], encoded, now),
      ),
    );
    if (stored == null) _changes.add(null);
    return stored == null
        ? payload
        : jsonDecode(stored) as Map<String, dynamic>;
  }

  /// מחזיר את התוכן שכבר היה בתור, או null כשהשורה נוספה עכשיו.
  static String? Function(Database) _insertIfAbsent(
    String kind,
    Object? id,
    String encoded,
    int now,
  ) => (db) {
    db.execute('BEGIN IMMEDIATE');
    try {
      final rows = db.select(
        "SELECT payload_json FROM pending_reports "
        r"WHERE kind = ? AND json_extract(payload_json, '$.id') = ? LIMIT 1",
        [kind, id],
      );
      if (rows.isEmpty) {
        db.execute(
          'INSERT INTO pending_reports (kind, payload_json, created_at) '
          'VALUES (?, ?, ?)',
          [kind, encoded, now],
        );
      }
      db.execute('COMMIT');
      return rows.isEmpty ? null : rows.single['payload_json'] as String;
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  };

  /// [whereField] מסנן ב-SQL לפי שדה בתוכן ששווה ל-[equals], כך ששורות
  /// שאינן מתאימות (או מעבר ל-[limit]) אינן מפוענחות כלל.
  Future<List<PendingReport>> listByKind(
    String kind, {
    String? additionalKind,
    String? whereField,
    Object? equals,
    int? limit,
    int? afterId,
  }) async {
    if (afterId != null && afterId < 0) {
      throw ArgumentError('Invalid queue cursor');
    }
    return _select(
      'SELECT id, kind, payload_json, created_at FROM pending_reports '
      'WHERE ${_kindPredicate(additionalKind)}'
      '${whereField == null ? '' : ' AND json_extract(payload_json, ?) = ?'}'
      '${afterId == null ? '' : ' AND id > ?'}'
      ' ORDER BY id LIMIT ?',
      [
        kind,
        ?additionalKind,
        if (whereField != null) ...['\$.$whereField', equals],
        ?afterId,
        limit ?? -1,
      ],
      _decodeRows,
    );
  }

  /// SELECT בחיבור קריאה ב-isolate, אחרי הכתיבות שבתור: קובץ איטי תקע את
  /// ה-UI (#7517). [map] רץ שם, ולכן חייב להיות סטטי.
  Future<R> _select<R>(
    String sql,
    List<Object?> args,
    R Function(ResultSet rows) map,
  ) async {
    await _database.database;
    return _database.runOnReadConnection(_query(sql, args, map));
  }

  static R Function(Database) _query<R>(
    String sql,
    List<Object?> args,
    R Function(ResultSet rows) map,
  ) =>
      (db) => map(db.select(sql, args));

  static List<PendingReport> _decodeRows(ResultSet rows) =>
      rows.map(_decodeRow).toList();

  static PendingReport? _decodeFirst(ResultSet rows) =>
      rows.isEmpty ? null : _decodeRow(rows.first);

  static List<int> _ids(ResultSet rows) => [
    for (final row in rows) row['id'] as int,
  ];

  /// Selects only row IDs. A bounded sender can load one attachment payload at
  /// a time instead of decoding a whole page of large reports into memory.
  Future<List<int>> listRowIds(
    String kind, {
    String? additionalKind,
    required int afterId,
    required int limit,
  }) async {
    if (afterId < 0 || limit < 1) throw ArgumentError('Invalid queue page');
    return _select(
      'SELECT id FROM pending_reports WHERE ${_kindPredicate(additionalKind)} AND id>? '
      'ORDER BY id LIMIT ?',
      [kind, ?additionalKind, afterId, limit],
      _ids,
    );
  }

  /// Reads the report identity before acquiring its application-level lock,
  /// without bringing the report's attachments into the Dart heap.
  Future<String?> stringFieldForRow(
    String kind,
    int rowId,
    String field, {
    String? additionalKind,
  }) async {
    return _select(
      'SELECT json_extract(payload_json, ?) AS value FROM pending_reports '
      'WHERE ${_kindPredicate(additionalKind)} AND id=?',
      ['\$.$field', kind, ?additionalKind, rowId],
      _stringValue,
    );
  }

  static String? _stringValue(ResultSet rows) {
    final value = rows.isEmpty ? null : rows.single['value'];
    return value is String ? value : null;
  }

  /// מפעיל את [map] על השורה ב-isolate הקריאה, כך שרק התוצאה חוזרת.
  /// [map] חייב להיות סטטי; null כשהשורה כבר אינה בתור.
  Future<R?> mapRow<R>(
    String kind,
    int rowId,
    R Function(PendingReport row) map, {
    String? additionalKind,
    List<String> omitFields = const [],
  }) {
    final payload = omitFields.isEmpty
        ? 'payload_json'
        : 'json_remove(payload_json, ${List.filled(omitFields.length, '?').join(',')})';
    return _select(
      'SELECT id,kind,$payload AS payload_json,created_at FROM pending_reports '
      'WHERE ${_kindPredicate(additionalKind)} AND id=?',
      [
        for (final field in omitFields) '\$.$field',
        kind,
        ?additionalKind,
        rowId,
      ],
      _rowMapper(map),
    );
  }

  static R? Function(ResultSet) _rowMapper<R>(
    R Function(PendingReport row) map,
  ) =>
      (rows) => rows.isEmpty ? null : map(_decodeRow(rows.first));

  /// כמו [listByKind], בלי הרשימה [field] שבתוכן: במקומה חוזר אורכה.
  /// SQLite משמיט אותה, ולכן מצורפים אינם נטענים לזיכרון של Dart.
  Future<List<({PendingReport row, int count})>> listWithoutArray(
    String kind,
    String field, {
    String? additionalKind,
  }) => _select(
    'SELECT id, kind, created_at, json_remove(payload_json, ?) AS payload_json, '
    'COALESCE(json_array_length(payload_json, ?), 0) AS array_length '
    'FROM pending_reports WHERE ${_kindPredicate(additionalKind)} ORDER BY id',
    ['\$.$field', '\$.$field', kind, ?additionalKind],
    _decodeRowsWithCount,
  );

  static List<({PendingReport row, int count})> _decodeRowsWithCount(
    ResultSet rows,
  ) => [
    for (final row in rows)
      (row: _decodeRow(row), count: row['array_length'] as int),
  ];

  Future<PendingReport?> findByRowId(
    String kind,
    int rowId, {
    String? additionalKind,
  }) async {
    return _select(
      'SELECT id,kind,payload_json,created_at FROM pending_reports '
      'WHERE ${_kindPredicate(additionalKind)} AND id=?',
      [kind, ?additionalKind, rowId],
      _decodeFirst,
    );
  }

  static const _flushCursorBox = 'report_queue_flush_progress';

  /// Local scheduling metadata, separate from every exported report payload.
  Future<int> readFlushCursor(String kind) => _select(
    'SELECT payload_json FROM lists WHERE box=? AND key=?',
    [_flushCursorBox, kind],
    _flushCursor,
  );

  static int _flushCursor(ResultSet rows) {
    if (rows.isEmpty) return 0;
    try {
      final value = jsonDecode(rows.single['payload_json'] as String);
      return value is int && value >= 0 ? value : 0;
    } on FormatException {
      // A bad scheduling marker may repeat a page, never discard reports.
      return 0;
    }
  }

  Future<void> writeFlushCursor(
    String kind,
    int rowId,
  ) => _database.enqueueWrite([
    (
      'INSERT INTO lists (box,key,payload_json,updated_at) VALUES (?,?,?,?) '
          'ON CONFLICT(box,key) DO UPDATE SET '
          'payload_json=excluded.payload_json,updated_at=excluded.updated_at',
      [
        _flushCursorBox,
        kind,
        jsonEncode(rowId),
        DateTime.now().millisecondsSinceEpoch,
      ],
    ),
  ]);

  /// מזהי השורות מסוג [kind] שהשדה [field] בתוכן שלהן שווה ל-[value].
  Future<List<int>> idsWhere(
    String kind,
    String field,
    Object? value, {
    String? additionalKind,
  }) async {
    final path = '\$.$field';
    // JSON booleans and numbers both extract as SQLite numbers; keep Dart's
    // equality rules, including absent fields comparing equal to null.
    final (predicate, arguments) = switch (value) {
      null => ('json_extract(payload_json, ?) IS NULL', [path]),
      String() => (
        "json_type(payload_json, ?) = 'text' AND "
            'json_extract(payload_json, ?) = ?',
        [path, path, value],
      ),
      bool() => (
        'json_type(payload_json, ?) = ?',
        [path, value ? 'true' : 'false'],
      ),
      num() => (
        "json_type(payload_json, ?) IN ('integer', 'real') AND "
            'json_extract(payload_json, ?) = ?',
        [path, path, value],
      ),
      _ => (null, const <Object?>[]),
    };
    if (predicate == null) return [];
    return _select(
      'SELECT id FROM pending_reports WHERE ${_kindPredicate(additionalKind)} AND ($predicate) '
      'ORDER BY id',
      [kind, ?additionalKind, ...arguments],
      _ids,
    );
  }

  /// מחפש את הרשומה הראשונה מסוג [kind] שמזהה התוכן שלה הוא [reportId].
  Future<PendingReport?> findByPayloadId(
    String kind,
    String reportId, {
    String idField = 'id',
    String? additionalKind,
  }) async {
    final path = '\$.$idField';
    return _select(
      'SELECT id, kind, payload_json, created_at FROM pending_reports '
      "WHERE ${_kindPredicate(additionalKind)} AND json_type(payload_json, ?) = 'text' "
      'AND json_extract(payload_json, ?) = ? ORDER BY id LIMIT 1',
      [kind, ?additionalKind, path, path, reportId],
      _decodeFirst,
    );
  }

  static PendingReport _decodeRow(Map<String, Object?> row) {
    final decoded = jsonDecode(row['payload_json'] as String);
    return PendingReport(
      id: row['id'] as int,
      kind: row['kind'] as String,
      payload: decoded is Map
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{},
      createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
    );
  }

  /// מעדכן את התוכן של שורה קיימת, בלי לשנות את מקומה בתור. מחזיר false
  /// כשהשורה הוסרה, או שהמזהה בשדה [idField] כבר אינו [expectedPayloadId].
  Future<bool> updatePayload(
    int id,
    Object payload, {
    String? kind,
    String? expectedPayloadId,
    String idField = 'id',
  }) async =>
      await _execute(
        'UPDATE pending_reports SET payload_json = ?'
        '${kind == null ? '' : ', kind = ?'} WHERE id = ?'
        '${expectedPayloadId == null ? '' : _payloadIdPredicate}',
        [
          ?kind,
          id,
          if (expectedPayloadId != null) ...['\$.$idField', expectedPayloadId],
        ],
        encodePayload: _encodeForWrite(payload),
      ) >
      0;

  /// כתיבה בתור הכתיבות ב-isolate, כמו [add]: על החיבור הראשי היא תקעה את
  /// ה-UI כשהדיסק איטי (#7517).
  Future<int> _execute(
    String sql,
    List<Object?> args, {
    String Function()? encodePayload,
  }) async {
    final rows = await _database.runInWriteQueue(
      (_) =>
          _database.runOnWriteConnection(_executor(sql, args, encodePayload)),
    );
    if (rows > 0) _changes.add(null);
    return rows;
  }

  static int Function(Database) _executor(
    String sql,
    List<Object?> args,
    String Function()? encodePayload,
  ) => (db) {
    db.execute(sql, encodePayload == null ? args : [encodePayload(), ...args]);
    return db.updatedRows;
  };

  Future<int> countByKind(String kind, {String? additionalKind}) => _select(
    'SELECT COUNT(*) FROM pending_reports WHERE ${_kindPredicate(additionalKind)}',
    [kind, ?additionalKind],
    _count,
  );

  static int _count(ResultSet rows) => rows.first.values.first as int;

  /// סופר את הדיווחים ומאתר רשומות להחלפה מאותה תמונת מצב, בלי להעביר תוכן.
  Future<({int keptCount, List<int> matchingIds})> readHistorySummary(
    String kind, {
    ({String field, String value})? matchId,
    String? rejectionField,
  }) async {
    final counted = rejectionField == null
        ? 'COUNT(*)'
        : 'COUNT(*) FILTER (WHERE json_extract(payload_json, ?) IS NULL)';
    final matching = matchId == null
        ? 'NULL'
        : '''json_group_array(id) FILTER (
          WHERE json_type(payload_json, ?) = 'text'
            AND json_extract(payload_json, ?) = ?
        )''';
    return _select(
      'SELECT $counted AS kept_count, $matching AS matching_ids '
      'FROM pending_reports WHERE kind = ?',
      [
        if (rejectionField != null) '\$.$rejectionField',
        if (matchId != null) ...[
          '\$.${matchId.field}',
          '\$.${matchId.field}',
          matchId.value,
        ],
        kind,
      ],
      _historySummary,
    );
  }

  static ({int keptCount, List<int> matchingIds}) _historySummary(
    ResultSet rows,
  ) {
    final row = rows.single;
    final ids = row['matching_ids'] as String?;
    return (
      keptCount: row['kept_count'] as int,
      matchingIds: ids == null
          ? const <int>[]
          : (jsonDecode(ids) as List).cast<int>(),
    );
  }

  static const _payloadIdPredicate = ' AND json_extract(payload_json, ?) = ?';

  Future<int> deleteIds(
    Iterable<int> ids, {
    String? expectedPayloadId,
    String idField = 'id',
  }) async {
    final list = ids.toList();
    if (list.isEmpty) return 0;
    final placeholders = List.filled(list.length, '?').join(',');
    return _execute(
      'DELETE FROM pending_reports WHERE id IN ($placeholders)'
      '${expectedPayloadId == null ? '' : _payloadIdPredicate}',
      [
        ...list,
        if (expectedPayloadId != null) ...['\$.$idField', expectedPayloadId],
      ],
    );
  }

  Future<void> deleteAllOfKind(String kind, {String? additionalKind}) =>
      _execute(
        'DELETE FROM pending_reports WHERE ${_kindPredicate(additionalKind)}',
        [kind, ?additionalKind],
      );

  /// משאיר רק את [keep] הרשומות האחרונות מסוג [kind].
  Future<void> trimKind(String kind, int keep) => _execute(
    '''
      DELETE FROM pending_reports WHERE kind = ? AND id NOT IN (
        SELECT id FROM pending_reports WHERE kind = ?
        ORDER BY id DESC LIMIT ?
      )
      ''',
    [kind, kind, keep],
  );
}
