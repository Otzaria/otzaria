// seforim.db (and lexical.db) for the seforim engine through the APP's own
// sqlite layer: its sqlite library (package:sqlite3 via sqlite3_api), its
// read-only open (openReadOnlyTarget) and its line-content codec
// (LineContentCodec). The queries are the engine package's (SeforimSqlDb /
// LexicalDictionary); no second sqlite library, no second zstd decoder.
// No flutter import: dart-run tools use it too.
import 'dart:typed_data';

import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;
import 'package:otzaria/migration/database/line_content_codec.dart';
import 'package:otzaria/migration/database/untrusted_database.dart';
import 'package:otzaria_search/seforim_db.dart';

/// An app sqlite connection as the engine package reads it. [owned]: [close]
/// closes it; otherwise it is the app's own connection and stays open.
class AppSqlConnection implements SeforimSqlConnection {
  AppSqlConnection(this.db, {required this.owned});

  final sqlite3.Database db;
  final bool owned;
  final _statements = <String, sqlite3.PreparedStatement>{};
  bool _closed = false;

  @override
  List<List<Object?>> select(String sql, [List<Object?> params = const []]) {
    if (_closed) throw StateError('connection released');
    if (_statements.length >= 64 && !_statements.containsKey(sql)) {
      _dropStatements(); // IN-lists of every remainder size: bound the cache
    }
    final stmt = _statements[sql] ??= db.prepare(sql);
    return stmt.select(params).rows;
  }

  @override
  void execute(String sql) {
    if (_closed) throw StateError('connection released');
    // the app's own connection may already be inside its transaction: the
    // package's read snapshot then rides on it
    if (!owned && sql == 'BEGIN' && !db.autocommit) {
      _skippedBegin = true;
      return;
    }
    if (sql == 'COMMIT' && _skippedBegin) {
      _skippedBegin = false;
      return;
    }
    db.execute(sql);
  }

  bool _skippedBegin = false;

  /// The app's codec (its libzstd, the DB's `zstd_dict`, reload on a new
  /// dictionary).
  @override
  Uint8List decodeFrame(Uint8List frame) =>
      LineContentCodec.of(db).bytes(frame);

  void _dropStatements() {
    for (final s in _statements.values) {
      s.close();
    }
    _statements.clear();
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _dropStatements();
    if (owned) db.close();
  }
}

/// Opens seforim.db read-only as the app opens it on a worker isolate.
SeforimSqlConnection openAppSeforimConnection(String path) =>
    AppSqlConnection(openReadOnlyTarget(trustedDbTarget(path)), owned: true);

/// The data source for an index build: runs on the build isolate, opens its
/// own read-only connection through the app's layer (a top-level function:
/// sendable).
SeforimDataSourceOpener appSeforimOpener(String path) =>
    () => SeforimSqlDb(path, openAppSeforimConnection);

/// Otzaria's lexical.db (the magic dictionary) through the app's sqlite
/// library, read-only; null when missing or not a lexical.db.
LexicalDictionary? openAppLexicalDictionary(String path) {
  try {
    final c = AppSqlConnection(
      openReadOnlyTarget(trustedDbTarget(path)),
      owned: true,
    );
    return LexicalDictionary(c);
  } catch (_) {
    return null;
  }
}
